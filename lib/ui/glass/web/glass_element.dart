import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../glass_look.dart';

/// Glass as an element of the web page, which the browser blurs the pages behind. The app draws on a canvas above it.
class GlassElement extends StatefulWidget {
  const GlassElement({
    super.key,
    required this.surface,
    required this.radius,
    required this.opacity,
    required this.solid,
  });
  final GlassSurface surface;
  final double radius, opacity;
  final bool solid;

  @override
  State<GlassElement> createState() => _GlassElementState();
}

class _GlassElementState extends State<GlassElement> {
  final _pane = web.HTMLDivElement()..style.cssText = 'position: absolute; inset: 0';

  @override
  Widget build(BuildContext context) {
    asGlass(_pane, widget.surface, radius: widget.radius);
    _pane.style.setProperty('--shown', '${widget.opacity}');
    _pane.classList.toggle('plain', widget.solid);
    return HtmlElementView.fromTagName(
      tagName: 'div',
      hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      onElementCreated: (e) => (e as web.HTMLElement).append(_pane),
    );
  }
}

/// [m], which is for the whole screen, for an element with its upper left corner at [at] and its `transform-origin` there.
String cssMatrix(Matrix4 m, Offset at) {
  final own = Matrix4.translationValues(-at.dx, -at.dy, 0)
    ..multiply(m)
    ..translateByDouble(at.dx, at.dy, 0, 1);
  return 'matrix3d(${own.storage.map((v) => v.toStringAsFixed(6)).join(',')})';
}

String cssColour(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'
    '${(c.toARGB32() >>> 24).toRadixString(16).padLeft(2, '0')}';

bool _styled = false;

/// Makes [e] a piece of glass; it must have a place of its own (position and z-index). The class `plain` takes the blur away, and the
/// property `--shown` fades the glass.
///
/// The glass is a part of its own below the content: a faded element shows its children nothing of what is behind it, and then there would
/// be nothing to blur.
/// [shadowOn] is an element in it that has its shadow. Such a large piece that is moved and resized also has the light on its rim in strips:
/// the browser blurs all of the surface for a light inside it, and Safari's engine did that for every picture.
void asGlass(web.HTMLElement e, GlassSurface s, {double? radius, web.HTMLElement? shadowOn}) {
  if (!_styled) {
    _styled = true;
    web.document.head!.append(web.HTMLStyleElement()..textContent = _css);
  }
  final light = [
    'inset 0 1.5px 1px ${cssColour(s.shine)}',
    'inset 0 -1.5px 1px ${cssColour(s.shine)}',
    'inset 1px 0 1px ${cssColour(s.side)}',
    'inset -1px 0 1px ${cssColour(s.side)}',
  ];
  final line = '0 0 0 .7px ${cssColour(s.outline)}';
  final around = [
    for (final b in s.shadows) '${b.offset.dx}px ${b.offset.dy}px ${b.blurRadius}px ${cssColour(b.color)}',
  ];
  final round = '${radius ?? s.radius}px';
  e.classList.add('paper-glass');
  if (shadowOn != null) {
    shadowOn.style.boxShadow = around.join(', ');
    if (e.querySelector(':scope > .paper-rim') == null) {
      final rim = web.HTMLDivElement()..className = 'paper-rim';
      for (var i = 0; i < 4; i++) {
        rim.append(web.document.createElement('i')..append(web.document.createElement('b')));
      }
      e.prepend(rim);
    }
    e.style
      ..setProperty('--round', round)
      ..setProperty('--rim', light.join(', '));
  }
  e.style
    ..borderRadius = round
    ..color = cssColour(s.ink)
    ..setProperty('--tint', 'linear-gradient(${cssColour(s.top)}, ${cssColour(s.bottom)})')
    ..setProperty('--solid', cssColour(s.solid))
    ..setProperty('--light', [if (shadowOn == null) ...light, line, if (shadowOn == null) ...around].join(', '))
    ..setProperty(
      '--behind',
      s.clear ? 'blur(${s.blur}px) saturate(${s.saturation}) brightness(${s.brightness})' : 'none',
    );
}

const _css = '''
.paper-glass { isolation: isolate }
.paper-glass::before, .paper-glass::after { content: ''; position: absolute; inset: 0; z-index: -1; border-radius: inherit;
  pointer-events: none }
.paper-glass::before { background: var(--tint); box-shadow: var(--light); opacity: var(--shown, 1);
  -webkit-backdrop-filter: var(--behind); backdrop-filter: var(--behind) }
.paper-glass::after { background: var(--solid); opacity: 0; transition: opacity 250ms }
.paper-rim { position: absolute; inset: 0; z-index: -1; pointer-events: none; --end: calc(var(--round) + 4px); --out: calc(-1 * var(--end)) }
.paper-rim i { position: absolute; overflow: hidden }
.paper-rim b { position: absolute; box-shadow: var(--rim) }
.paper-rim i:nth-child(-n + 2) { left: 0; right: 0; height: var(--end) }
.paper-rim i:nth-child(n + 3) { top: var(--end); bottom: var(--end); width: 4px }
.paper-rim i:nth-child(1) { top: 0 }
.paper-rim i:nth-child(1) b { inset: 0 0 -8px; border-radius: var(--round) var(--round) 0 0 }
.paper-rim i:nth-child(2) { bottom: 0 }
.paper-rim i:nth-child(2) b { inset: -8px 0 0; border-radius: 0 0 var(--round) var(--round) }
.paper-rim i:nth-child(3) { left: 0 }
.paper-rim i:nth-child(3) b { inset: var(--out) -12px var(--out) 0 }
.paper-rim i:nth-child(4) { right: 0 }
.paper-rim i:nth-child(4) b { inset: var(--out) 0 var(--out) -12px }
.paper-glass.plain::before { -webkit-backdrop-filter: none; backdrop-filter: none }
.paper-glass.plain::after { opacity: var(--shown, 1); transition: none }
''';
