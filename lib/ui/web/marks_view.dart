import 'dart:js_interop';
import 'dart:ui' show Offset, Rect;

import 'package:web/web.dart' as web;

import '../../core/annotation.dart';
import '../../core/ink_path.dart';
import '../../core/text_layout.dart';
import '../page_colours.dart';
import '../page_map.dart';

const _svg = 'http://www.w3.org/2000/svg';

/// The app's own font for the browser itself, so that text on a page breaks and looks as in the app's other versions.
const _textFont = 'Paperdesk Text';
bool _fontKnown = false;

void _learnFont() {
  if (_fontKnown) return;
  _fontKnown = true;
  final style = web.HTMLStyleElement()
    ..textContent =
        '@font-face { font-family: "$_textFont"; src: url("assets/assets/fonts/LiberationSans-Regular.ttf"); }';
  web.document.head!.append(style);
}

web.SVGElement _el(String name, Map<String, Object> attributes) {
  final e = web.document.createElementNS(_svg, name) as web.SVGElement;
  attributes.forEach((k, v) => e.setAttribute(k, '$v'));
  return e;
}

Map<String, Object> _paint(String what, int colour) => {
  what: '#${(colour & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
  if (colour >>> 24 != 0xFF) '$what-opacity': ((colour >>> 24) / 255).toStringAsFixed(3),
};

String _n(double v) => v.toStringAsFixed(2);

/// The course of a stroke. Kept with it: working it out again for a page full of handwriting would take long.
final _paths = Expando<String>();

String _pathOf(PageMap map, List<Pt> stroke) {
  String at(Pt p) {
    final o = map.toView(p);
    return '${_n(o.dx)} ${_n(o.dy)}';
  }

  final d = StringBuffer('M${at(stroke.first)}');
  traceStroke(stroke, line: (p) => d.write('L${at(p)}'), curve: (c, p) => d.write('Q${at(c)} ${at(p)}'));
  return '$d';
}

/// One mark as a drawing at one unit per point. Looks as in `page_layer.dart`.
web.SVGElement drawMark(PageMap map, Annotation a, PageColours colours) {
  web.SVGElement group(Iterable<web.SVGElement> parts, [Map<String, Object> attributes = const {}]) {
    final g = _el('g', attributes);
    for (final p in parts) {
      g.append(p);
    }
    return g;
  }

  final colour = a is Note ? a.color : colours.shown(a.color);
  switch (a) {
    case Highlight(:final lines):
      return group([for (final l in lines) _rect(map.viewRect(l))], _paint('fill', colour));
    case Ink(:final strokes, :final width):
      final parts = [
        for (final s in strokes)
          if (s.length == 1)
            _el('circle', {
              'cx': _n(map.toView(s.single).dx),
              'cy': _n(map.toView(s.single).dy),
              'r': width / 2,
              ..._paint('fill', colour),
            })
          else if (s.isNotEmpty)
            _el('path', {
              'd': _paths[s] ??= _pathOf(map, s),
              'fill': 'none',
              'stroke-width': width,
              'stroke-linecap': 'round',
              'stroke-linejoin': 'round',
              ..._paint('stroke', colour),
            }),
      ];
      return parts.length == 1 ? parts.single : group(parts);
    case Note():
      final r = map.viewRect(a.bounds);
      return group([
        _rect(r, {'rx': r.width * Note.corner, ..._paint('fill', colour)}),
        for (final (:at, :to) in Note.writing)
          _el('line', {
            'x1': r.left + r.width * Note.writingFrom,
            'x2': r.left + r.width * to,
            'y1': r.top + r.height * at,
            'y2': r.top + r.height * at,
            'stroke-width': r.width * Note.writingWidth,
            ..._paint('stroke', Note.writingColour),
          }),
      ]);
    case TextBox(:final fontSize):
      _learnFont();
      final r = map.viewRect(a.box);
      final text = _el('text', {
        'font-family': '"$_textFont", sans-serif',
        'font-size': fontSize,
        'style': 'white-space: pre; text-rendering: geometricPrecision',
        ..._paint('fill', colour),
      });
      // Where the app's other versions put the line on which the letters stand: the font's height, stretched to [lineHeight].
      const rise = lineHeight * 0.905 / (0.905 + 0.212);
      for (final (i, line) in wrapText(a.text, fontSize, r.width).indexed) {
        text.append(
          _el('tspan', {'x': r.left + textMargin, 'y': r.top + textMargin + (rise + i * lineHeight) * fontSize})
            ..textContent = line,
        );
      }
      return text;
  }
}

web.SVGElement _rect(Rect r, [Map<String, Object> attributes = const {}]) =>
    _el('rect', {'x': _n(r.left), 'y': _n(r.top), 'width': _n(r.width), 'height': _n(r.height), ...attributes});

/// The marks of one page, over its picture. The browser keeps the drawing and moves it together with the page.
class MarksView {
  MarksView(this.map, this._colours) {
    element = _sheet();
    element
      ..append(_hits)
      ..append(_marks)
      ..append(_now);
  }

  web.SVGElement _sheet([String style = '']) => _el('svg', {
    'viewBox': '0 0 ${map.size.width} ${map.size.height}',
    'preserveAspectRatio': 'none',
    'style': 'position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none$style',
  });

  /// At one pixel per point.
  final PageMap map;
  late final web.SVGElement element;

  /// Places found by a search; the marks; and what is being marked, moved or selected right now.
  final _hits = _el('g', const {}), _marks = _el('g', const {}), _now = _el('g', const {});

  final _shown = <String, ({Annotation mark, web.SVGElement element})>{};
  List<Annotation>? _done;

  PageColours _colours;

  /// What was drawn must then be drawn anew, with [show].
  set colours(PageColours c) {
    _colours = c;
    _marks.textContent = '';
    _shown.clear();
    _done = null;
    _drawComing();
  }

  /// The same with what is there only in other colours, at once. Nothing is drawn anew for it.
  void recolour(PageColours c) {
    _colours = c;
    for (final (:mark, :element) in _shown.values) {
      if (mark is Note) continue;
      final to = _paint('x', c.shown(mark.color))['x']! as String;
      for (final e in [element, for (var k = element.firstElementChild; k != null; k = k.nextElementSibling) k]) {
        for (final what in const ['fill', 'stroke']) {
          if (e.getAttribute(what) case final was? when was != 'none' && was != to) e.setAttribute(what, to);
        }
      }
    }
    _drawComing();
  }

  /// Brings the drawing in line with [marks]. False if [enough] said stop before the end; call it again then.
  bool show(List<Annotation> marks, [bool Function()? enough]) {
    if (identical(marks, _done)) return true;
    var at = _marks.firstElementChild;
    for (final (i, a) in marks.indexed) {
      final old = _shown[a.id];
      if (old != null && identical(old.mark, a)) {
        if (old.element == at) {
          at = at!.nextElementSibling;
        } else {
          _marks.insertBefore(old.element, at);
        }
        continue;
      }
      if (i % 8 == 0 && (enough?.call() ?? false)) return false;
      if (old != null) {
        if (old.element == at) at = at!.nextElementSibling;
        old.element.remove();
      }
      _marks.insertBefore(_draw(a), at);
    }
    if (_shown.length > marks.length) {
      final here = {for (final a in marks) a.id};
      _shown.removeWhere((id, old) {
        if (here.contains(id)) return false;
        old.element.remove();
        return true;
      });
    }
    _done = marks;
    return true;
  }

  web.SVGElement _draw(Annotation a) {
    final e = drawMark(map, a, _colours);
    if (_gone.contains(a.id)) _setGone(e, true);
    _shown[a.id] = (mark: a, element: e);
    return e;
  }

  /// A new mark, shown before it is saved.
  void ahead(Annotation a) {
    _marks.append(_draw(a));
    _done = null;
  }

  void hide(String id, bool hidden) {
    if (_shown[id] case final s?) s.element.setAttribute('visibility', hidden ? 'hidden' : 'visible');
  }

  // What is being drawn on the user's other devices

  /// On a sheet of its own above the marks, and only for as long as there is something: so the browser need not draw a page full of
  /// handwriting anew for every step of a line.
  web.SVGElement? _over;
  List<Annotation> _coming = const [];
  Set<String> _gone = const {};

  /// Whether one of them is over when [now] are left.
  bool losesComing(List<Annotation> now) => _coming.length > now.length;

  /// Shows [marks], and not those that an eraser has touched and are as good as [gone].
  void showComing(List<Annotation> marks, Set<String> gone) {
    if (!identical(gone, _gone)) {
      for (final id in {..._gone, ...gone}) {
        if (_shown[id] case final s?) _setGone(s.element, gone.contains(id));
      }
      _gone = gone;
    }
    if (identical(marks, _coming)) return;
    _coming = marks;
    _drawComing();
  }

  // Not by its visibility, which is for the eraser here.
  static void _setGone(web.SVGElement e, bool gone) =>
      gone ? e.setAttribute('display', 'none') : e.removeAttribute('display');

  void _drawComing() {
    if (_coming.isEmpty) {
      _over?.remove();
      _over = null;
      return;
    }
    final over = _over ??= _sheet('; will-change: transform');
    over.textContent = '';
    for (final a in _coming) {
      over.append(drawMark(map, a, _colours));
    }
    if (over.parentNode == null) element.after(over);
  }

  void clearNow() => _now.textContent = '';

  /// What is being marked or moved, on top of the marks.
  void showNow(Annotation? a, {Annotation? framed, double scale = 1, double rim = 4}) {
    clearNow();
    if (a != null) _now.append(drawMark(map, a, _colours));
    if (framed != null) {
      _now.append(
        _rect(map.viewRect(framed.bounds).inflate(rim / scale), {
          'fill': 'none',
          'stroke': '#1E88E5',
          'stroke-width': 1.5 / scale,
        }),
      );
    }
  }

  void showHits(Iterable<({List<Box> lines, bool current})> hits) {
    _hits.textContent = '';
    for (final h in hits) {
      for (final l in h.lines) {
        _hits.append(_rect(map.viewRect(l), _paint('fill', h.current ? 0x7FFF9800 : 0x7FFFEB3B)));
      }
    }
  }
}

/// A stroke while it is written, on a sheet of its own over the pages: nothing else has to be drawn for it.
class LiveInk {
  LiveInk() {
    element.style.cssText = 'position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none';
    _pen = element.getContext('2d') as web.CanvasRenderingContext2D;
  }

  final element = web.HTMLCanvasElement();
  late final web.CanvasRenderingContext2D _pen;

  /// Only with the pen. A canvas that was drawn on lies above the pages as a layer of its own, also when it is empty again, and
  /// though it takes no touches, Edge then no longer sees by itself what a finger scrolls there: each swipe waited for the program.
  set shown(bool on) => element.style.visibility = on ? 'visible' : 'hidden';
  double _dpr = 1;
  Rect? _used;

  void size(double width, double height, double dpr) {
    final w = (width * dpr).round(), h = (height * dpr).round();
    if (element.width == w && element.height == h) return;
    _dpr = dpr;
    element
      ..width = w
      ..height = h;
    _used = null;
  }

  void clear() {
    final r = _used;
    if (r == null) return;
    _pen
      ..setTransform(1.toJS, 0, 0, 1, 0, 0)
      ..clearRect(r.left, r.top, r.width, r.height);
    _used = null;
  }

  /// [stroke] in points from the top left corner of the pages' area, [scale] pixels to a point. It is drawn [by] pixels away from there,
  /// and only [within] this part of the area.
  void draw(
    List<Pt> stroke, {
    required int colour,
    required double width,
    required double scale,
    required Offset by,
    required Rect within,
  }) {
    clear();
    if (stroke.isEmpty) return;
    final k = scale * _dpr, box = Box.around(stroke), rim = width + 2, x = by.dx * _dpr, y = by.dy * _dpr;
    final all = Rect.fromLTRB(
      ((box.l - rim) * k + x).floorToDouble(),
      ((box.b - rim) * k + y).floorToDouble(),
      ((box.r + rim) * k + x).ceilToDouble(),
      ((box.t + rim) * k + y).ceilToDouble(),
    );
    final page = Rect.fromLTRB(within.left * _dpr, within.top * _dpr, within.right * _dpr, within.bottom * _dpr);
    if (!all.overlaps(page)) return;
    _used = all;
    final ink = '#${(colour & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'.toJS;
    final whole = page.expandToInclude(all) == page;
    if (!whole) {
      _pen
        ..save()
        ..setTransform(1.toJS, 0, 0, 1, 0, 0)
        ..beginPath()
        ..rect(page.left, page.top, page.width, page.height)
        ..clip();
    }
    _pen
      ..setTransform(k.toJS, 0, 0, k, x, y)
      ..beginPath();
    if (stroke.length == 1) {
      _pen
        ..fillStyle = ink
        ..arc(stroke.single.x, stroke.single.y, width / 2, 0, 7)
        ..fill();
    } else {
      _pen
        ..strokeStyle = ink
        ..lineWidth = width
        ..lineCap = 'round'
        ..lineJoin = 'round'
        ..moveTo(stroke.first.x, stroke.first.y);
      traceStroke(
        stroke,
        line: (p) => _pen.lineTo(p.x, p.y),
        curve: (c, p) => _pen.quadraticCurveTo(c.x, c.y, p.x, p.y),
      );
      _pen.stroke();
    }
    if (!whole) _pen.restore();
  }
}

extension PtOffset on Offset {
  Pt get pt => (x: dx, y: dy);
}
