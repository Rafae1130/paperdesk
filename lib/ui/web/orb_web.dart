import 'dart:js_interop';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../glass/glass_scope.dart';
import '../glass/web/glass_element.dart' show cssColour;
import '../glass/web/springy_element.dart';
import '../orb.dart';

/// The round picture of the talk as an element of the web page. The browser turns its layers without drawing anything anew, and without
/// the app: so the pages scroll as smoothly as without it.
class _OrbElement {
  _OrbElement() {
    if (!_styled) {
      _styled = true;
      web.document.head!.append(web.HTMLStyleElement()..textContent = _css);
    }
    element.className = 'paper-orb';
    String part(double x) => '${(x * 100).toStringAsFixed(2)}%';
    String way(Iterable<(double, Color)> colours) =>
        [for (final (at, c) in colours) '${cssColour(c)} ${part(at)}'].join(', ');
    // A gradient without its own size ends at the farthest corner.
    final ground = [for (final (at, c) in orbGround) (at / math.sqrt2, c)];
    final ball = web.HTMLElement.s()
      ..style.cssText = 'inset: ${part(orbRoom)}; background: radial-gradient(circle, ${way(ground)})';
    // The parts of the ball are parts of a little less than the whole.
    double of(double x) => x / (1 - 2 * orbRoom);
    for (final l in orbLights) {
      final wide = of(l.wide), high = of(l.high), x = of(l.at.dx), y = of(l.at.dy);
      ball.append(
        web.HTMLElement.i()
          ..style.cssText =
              'left: ${part(0.5 + x - wide)}; top: ${part(0.5 + y - high)}; width: ${part(2 * wide)}; height: ${part(2 * high)}; '
              'transform-origin: ${part((wide - x) / (2 * wide))} ${part((high - y) / (2 * high))}; '
              'animation-duration: ${l.seconds.abs()}s; animation-direction: ${l.seconds < 0 ? 'reverse' : 'normal'}; '
              'background: radial-gradient(closest-side, ${way([for (final (at, much) in orbFade) (at, l.colour.withValues(alpha: l.colour.a * much))])})',
      );
    }
    ball.append(
      web.HTMLElement.b()
        ..style.background =
            'radial-gradient(${part(orbShine.wide)} ${part(orbShine.high)} at ${part(orbShine.at.dx)} ${part(orbShine.at.dy)}, '
            '${way(orbShine.colours)})',
    );
    _inner
      ..append(web.HTMLElement.u())
      ..append(ball);
    element.append(_inner);
  }

  final element = web.HTMLDivElement();
  final _inner = web.HTMLDivElement();
  static bool _styled = false;

  void look(OrbMood mood, {required bool less}) {
    element
      ..classList.toggle('speaks', mood == OrbMood.speaks && !less)
      ..classList.toggle('still', less);
    for (final a in element.getAnimations(web.GetAnimationsOptions(subtree: true)).toDart) {
      a.updatePlaybackRate(mood.pace);
    }
  }

  void loud(double level) => _inner.style.scale = '${0.92 + 0.13 * level}';
}

const _css = '''
.paper-orb { position: absolute; inset: 0 }
.paper-orb > div { position: absolute; inset: 0; scale: .92; transition: scale 90ms linear }
.paper-orb u, .paper-orb s, .paper-orb i, .paper-orb b { position: absolute; pointer-events: none }
.paper-orb-button u { inset: 4%; border-radius: 50%; box-shadow: 0 6px 14px #1a1c5c66 }
/* Its outline is a mask that fades within a pixel: cut out as a circle, each layer in it would make the steps of the rim darker. */
.paper-orb s { isolation: isolate; mask-image: radial-gradient(closest-side, #000 calc(100% - 1.4px), #0000 calc(100% - .1px)) }
.paper-orb b { inset: 0; border-radius: 50%; box-shadow: inset 0 0 5px #1b1a8c59, inset 0 1px 3px #ffffff80 }
.paper-orb i { animation: paper-orb linear infinite; will-change: transform }
.paper-orb.speaks { animation: paper-orb-speaks 1.1s ease-in-out infinite }
.paper-orb.still i { animation-play-state: paused }
@keyframes paper-orb { to { transform: rotate(1turn) } }
@keyframes paper-orb-speaks { 0%, 100% { transform: scale(.97) } 20% { transform: scale(1.06) } 40% { transform: scale(.99) }
  62% { transform: scale(1.08) } 80% { transform: scale(1) } }
.paper-orb-button { position: fixed; z-index: 20; touch-action: none; cursor: pointer;
  transition: opacity 180ms }
''';

/// In the app.
class Orb extends StatefulWidget {
  const Orb({super.key, required this.mood, required this.level});
  final OrbMood mood;
  final ValueNotifier<double> level;

  @override
  State<Orb> createState() => _OrbState();
}

class _OrbState extends State<Orb> {
  final _orb = _OrbElement();
  void _loud() => _orb.loud(widget.level.value);

  @override
  void initState() {
    super.initState();
    widget.level.addListener(_loud);
  }

  @override
  void dispose() {
    widget.level.removeListener(_loud);
    super.dispose();
  }

  void _look() => _orb.look(widget.mood, less: GlassScope.lessOf(context));

  @override
  Widget build(BuildContext context) {
    _look();
    return HtmlElementView.fromTagName(
      tagName: 'div',
      hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      onElementCreated: (e) {
        (e as web.HTMLElement).append(_orb.element);
        // Before it is on the page it has no animations whose pace could be set.
        WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _look() : null);
      },
    );
  }
}

/// The same over everything else, as a button that can be moved. Fills the place that it is given.
class FloatingOrb extends StatefulWidget {
  const FloatingOrb({
    super.key,
    required this.mood,
    required this.level,
    required this.label,
    required this.onTap,
    required this.onMove,
  });
  final OrbMood mood;
  final ValueNotifier<double> level;
  final String label;
  final VoidCallback onTap;
  final void Function(Offset by) onMove;

  @override
  State<FloatingOrb> createState() => _FloatingOrbState();
}

class _FloatingOrbState extends State<FloatingOrb> {
  final _orb = _OrbElement(), _button = web.HTMLDivElement();
  void _loud() => _orb.loud(widget.level.value);

  @override
  void initState() {
    super.initState();
    widget.level.addListener(_loud);
    _button
      ..className = 'paper-orb-button'
      ..append(_orb.element);
    var way = 0.0;
    Offset? last;
    springyElement(_button, () {
      if (way < 10) widget.onTap();
    });
    void on(String event, void Function(web.PointerEvent p) f) => _button.addEventListener(event, f.toJS);
    on('pointerdown', (p) {
      p.preventDefault();
      way = 0;
      last = Offset(p.clientX.toDouble(), p.clientY.toDouble());
    });
    on('pointermove', (p) {
      if (last == null) return;
      final at = Offset(p.clientX.toDouble(), p.clientY.toDouble()), by = at - last!;
      way += by.distance;
      last = at;
      if (way >= 10) widget.onMove(by);
    });
    for (final end in ['pointerup', 'pointercancel']) {
      on(end, (_) => last = null);
    }
    web.document.body!.append(_button);
  }

  @override
  void dispose() {
    widget.level.removeListener(_loud);
    _button.remove();
    super.dispose();
  }

  /// Where the app would have drawn it.
  void _place() {
    final box = context.findRenderObject() as RenderBox?;
    if (!mounted || box == null || !box.hasSize) return;
    final at = box.localToGlobal(Offset.zero);
    _button.style
      ..left = '${at.dx}px'
      ..top = '${at.dy}px'
      ..width = '${box.size.width}px'
      ..height = '${box.size.height}px';
    _orb.look(widget.mood, less: GlassScope.lessOf(context));
  }

  @override
  Widget build(BuildContext context) {
    // Not over a dialog, a menu or another screen.
    final front = ModalRoute.of(context)?.isCurrent ?? true;
    _button
      ..setAttribute('aria-label', widget.label)
      ..style.opacity = front ? '1' : '0'
      ..style.pointerEvents = front ? 'auto' : 'none';
    WidgetsBinding.instance.addPostFrameCallback((_) => _place());
    return const SizedBox.expand();
  }
}
