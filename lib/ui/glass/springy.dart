import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

import 'glass_look.dart';
import 'glass_scope.dart';

/// One number on a spring: [to] is where it wants to be.
class Springing {
  Springing(double swing, double damping)
    : _stiff = math.pow(2 * math.pi / swing, 2).toDouble(),
      _loss = 4 * math.pi * damping / swing;
  final double _stiff, _loss;
  double at = 0, speed = 0, to = 0;

  void step(double seconds) {
    // In small steps, or a slow picture would make it fly apart.
    final n = (seconds / 0.004).ceil();
    for (var i = 0; i < n; i++) {
      speed += ((to - at) * _stiff - speed * _loss) * seconds / n;
      at += speed * seconds / n;
    }
  }

  bool get rests => (to - at).abs() < 0.002 && speed.abs() < 0.03;
}

/// How a button moves while it is pressed and after that, in the app and in the browser's own elements alike. It swells, is drawn a
/// little towards the finger, and swings out when it is let go, like a drop: wider and lower, then higher and narrower.
class ButtonSprings {
  final press = Springing(0.36, 0.42),
      jelly = Springing(0.27, 0.2),
      x = Springing(0.34, 0.38),
      y = Springing(0.34, 0.38);
  List<Springing> get _all => [press, jelly, x, y];

  /// At least so long, or a quick tap would hardly be seen.
  static const shortest = 0.09;
  double _held = 0;
  bool _down = false, _over = false;

  /// With a mouse or a pen over it, it comes a little towards it.
  double get _rest => _over ? 0.42 : 0;
  void hover(bool on) {
    if (on == _over) return;
    _over = on;
    if (_down) return;
    press.to = _rest;
    jelly.speed += on ? 1.9 : -1.1;
  }

  void down() {
    _down = true;
    _held = 0;
    press.to = 1;
    jelly.speed += 2.2;
  }

  /// [from]: of the finger, from the middle of the button. The further, the less it gives way.
  void pull(Offset from) {
    final far = from.distance, by = far < 1 ? Offset.zero : from * (9 / (far + 34));
    x.to = by.dx;
    y.to = by.dy;
  }

  void up() => _down = false;

  /// True while it moves.
  bool step(double seconds) {
    final t = math.min(seconds, 0.25); // where few pictures come it is not to take longer
    _held += t;
    if (!_down && press.to == 1 && _held >= shortest) {
      press.to = _rest;
      x.to = y.to = 0;
      jelly.speed -= 3.4;
    }
    for (final s in _all) {
      s.step(t);
    }
    return _down || !_all.every((s) => s.rests);
  }

  void stop() {
    for (final s in _all) {
      s
        ..at = s.to
        ..speed = 0;
    }
  }

  /// As if it had no springs.
  bool get plain => _all.every((s) => s.at == 0);

  /// The scale across and down and the way, for a button that is so wide.
  ({double wide, double high, Offset by}) at(double width) {
    final swell = 1 + press.at * math.min(0.16, 9 / math.max(width, 1));
    final part = math.min(1.0, 70 / math.max(width, 1)); // a wide one would wobble by many pixels
    final j = jelly.at * part, h = (x.at.abs() - y.at.abs()) * 0.016 * part;
    return (wide: swell * (1 + j + h), high: swell * (1 - j - h), by: Offset(x.at, y.at) * 0.55);
  }
}

/// A button that gives way like on an iPad. [light] shows under the finger; [above] a button that has a ground of its own, over it.
class Springy extends StatefulWidget {
  const Springy({super.key, this.on = true, this.light, this.above = false, this.round = 100, required this.child});
  final bool on, above;
  final Color? light;
  final double round;
  final Widget child;

  @override
  State<Springy> createState() => _SpringyState();
}

class _SpringyState extends State<Springy> with SingleTickerProviderStateMixin {
  final _springs = ButtonSprings(), _step = ValueNotifier(0);
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  Size _size = Size.zero;

  void _tick(Duration now) {
    final more = _springs.step((now - _last).inMicroseconds / 1e6);
    _last = now;
    if (!more) {
      _ticker.stop();
      _springs.stop();
    }
    _step.value++;
  }

  void _down(PointerDownEvent e) {
    if (!widget.on || GlassScope.lessOf(context)) return;
    _springs.down();
    _go();
    _pull(e);
  }

  void _hover(bool on) {
    if (on && (!widget.on || GlassScope.lessOf(context))) return;
    _springs.hover(on);
    _go();
  }

  void _go() {
    _size = context.size ?? Size.zero;
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _pull(PointerEvent e) => _springs.pull(e.localPosition - _size.center(Offset.zero));

  @override
  void dispose() {
    _ticker.dispose();
    _step.dispose();
    super.dispose();
  }

  /// The same widgets at rest and while it moves: a button in it would forget that it is pressed.
  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: (_) => _hover(true),
    onExit: (_) => _hover(false),
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerMove: _pull,
      onPointerUp: (_) => _springs.up(),
      onPointerCancel: (_) => _springs.up(),
      child: AnimatedBuilder(
        animation: _step,
        builder: (context, child) {
          final now = _springs.at(_size.width), light = widget.light;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.translationValues(now.by.dx, now.by.dy, 0)..scaleByDouble(now.wide, now.high, 1, 1),
            child: light == null
                ? child
                : DecoratedBox(
                    position: widget.above ? DecorationPosition.foreground : DecorationPosition.background,
                    decoration: BoxDecoration(
                      color: light.withValues(alpha: light.a * _springs.press.at.clamp(0, 1)),
                      borderRadius: BorderRadius.circular(widget.round),
                    ),
                    child: child,
                  ),
          );
        },
        child: widget.child,
      ),
    ),
  );

  /// For all buttons of the app. What shows that one is pressed is this, and no ring that spreads in it.
  static WidgetStateProperty<Color?> get _quiet =>
      WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.pressed) ? Colors.transparent : null);
}

/// Buttons without a ground of their own.
ButtonStyle springyButton(GlassLook look) => ButtonStyle(
  animationDuration: Duration.zero, // its colours change with the rest of a theme
  splashFactory: NoSplash.splashFactory,
  overlayColor: _SpringyState._quiet,
  backgroundBuilder: (_, states, child) =>
      Springy(on: !states.contains(WidgetState.disabled), light: look.line, child: child!),
);

/// Buttons with one: it must move as well, so it is drawn here instead of by the button.
ButtonStyle springyFilled(Color ground, Color off) => ButtonStyle(
  splashFactory: NoSplash.splashFactory,
  overlayColor: const WidgetStatePropertyAll(Colors.transparent),
  backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
  shadowColor: const WidgetStatePropertyAll(Colors.transparent),
  backgroundBuilder: (_, states, child) {
    final dead = states.contains(WidgetState.disabled), over = states.contains(WidgetState.hovered);
    return Springy(
      on: !dead,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: const StadiumBorder(),
          color: dead
              ? off
              : over
              ? Color.lerp(ground, Colors.white, 0.1)
              : ground,
        ),
        child: child,
      ),
    );
  },
);
