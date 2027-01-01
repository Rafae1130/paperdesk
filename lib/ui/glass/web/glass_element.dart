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

String cssColour(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'
    '${(c.toARGB32() >>> 24).toRadixString(16).padLeft(2, '0')}';

bool _styled = false;

/// Makes [e] a piece of glass; it must have a place of its own (position and z-index). The class `plain` takes the blur away, and the
/// property `--shown` fades the glass.
///
/// The glass is a part of its own below the content: a faded element shows its children nothing of what is behind it, and then there would
/// be nothing to blur.
void asGlass(web.HTMLElement e, GlassSurface s, {double? radius}) {
  if (!_styled) {
    _styled = true;
    web.document.head!.append(web.HTMLStyleElement()..textContent = _css);
  }
  final shadows = [
    'inset 0 1.5px 1px ${cssColour(s.shine)}',
    'inset 0 -1.5px 1px ${cssColour(s.shine)}',
    'inset 1px 0 1px ${cssColour(s.side)}',
    'inset -1px 0 1px ${cssColour(s.side)}',
    '0 0 0 .7px ${cssColour(s.outline)}',
    for (final b in s.shadows) '${b.offset.dx}px ${b.offset.dy}px ${b.blurRadius}px ${cssColour(b.color)}',
  ];
  e.classList.add('paper-glass');
  e.style
    ..borderRadius = '${radius ?? s.radius}px'
    ..color = cssColour(s.ink)
    ..setProperty('--tint', 'linear-gradient(${cssColour(s.top)}, ${cssColour(s.bottom)})')
    ..setProperty('--solid', cssColour(s.solid))
    ..setProperty('--light', shadows.join(', '))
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
.paper-glass.plain::before { -webkit-backdrop-filter: none; backdrop-filter: none }
.paper-glass.plain::after { opacity: var(--shown, 1); transition: none }
''';
