/// Marks laid over a page. The PDF's own content is never changed.
///
/// Coordinates are PDF points on the unrotated page, origin bottom-left, so they mean the same on every
/// device whatever its screen or zoom.
library;

import 'dart:math' as math;

typedef Pt = ({double x, double y});

/// Left, bottom, right, top.
class Box {
  const Box(this.l, this.b, this.r, this.t);

  factory Box.around(Iterable<Pt> pts) {
    var l = double.infinity, b = double.infinity, r = -double.infinity, t = -double.infinity;
    for (final p in pts) {
      l = math.min(l, p.x);
      r = math.max(r, p.x);
      b = math.min(b, p.y);
      t = math.max(t, p.y);
    }
    return Box(l, b, r, t);
  }

  final double l, b, r, t;
  double get width => r - l;
  double get height => t - b;

  bool contains(Pt p, [double margin = 0]) =>
      p.x >= l - margin && p.x <= r + margin && p.y >= b - margin && p.y <= t + margin;
  Box shift(double dx, double dy) => Box(l + dx, b + dy, r + dx, t + dy);
  Box join(Box o) => Box(math.min(l, o.l), math.min(b, o.b), math.max(r, o.r), math.max(t, o.t));

  List<double> toJson() => [_round(l), _round(b), _round(r), _round(t)];
  static Box fromJson(Object? j) {
    final v = _numbers(j);
    return Box(v[0], v[1], v[2], v[3]);
  }
}

// 1/100 pt is far finer than any screen shows, and keeps the notes files small.
double _round(double v) => (v * 100).roundToDouble() / 100;
List<double> _numbers(Object? j) => [for (final v in j! as List) (v as num).toDouble()];

sealed class Annotation {
  const Annotation({required this.id, required this.page, required this.color});

  final String id;

  /// 1-based.
  final int page;

  /// 0xAARRGGBB.
  final int color;

  Box get bounds;
  String get kind;
  Annotation moved(double dx, double dy);
  Annotation recoloured(int color);
  Map<String, Object?> _fields();

  /// Whether a tap or the eraser at [p] touches the mark itself, not just its bounding box.
  bool hit(Pt p, double margin) => bounds.contains(p, margin);

  Map<String, Object?> toJson() => {'k': kind, 'p': page, 'c': color, ..._fields()};

  /// Null for a kind this version does not know: it is kept and synced, just not shown.
  static Annotation? fromJson(String id, Map<String, Object?> j) {
    final page = j['p'], color = j['c'];
    if (page is! int || color is! int) return null;
    return switch (j['k']) {
      'highlight' => Highlight(
        id: id,
        page: page,
        color: color,
        lines: [for (final l in j['l']! as List) Box.fromJson(l)],
        text: j['t'] as String? ?? '',
      ),
      'ink' => Ink(
        id: id,
        page: page,
        color: color,
        width: (j['w']! as num).toDouble(),
        strokes: [for (final s in j['s']! as List) _unflatten(_numbers(s))],
      ),
      'note' => Note(
        id: id,
        page: page,
        color: color,
        at: _unflatten(_numbers(j['a'])).single,
        text: j['t']! as String,
      ),
      'text' => TextBox(
        id: id,
        page: page,
        color: color,
        box: Box.fromJson(j['b']),
        text: j['t']! as String,
        fontSize: (j['f']! as num).toDouble(),
        measured: j['u'] != true,
      ),
      _ => null,
    };
  }

  static List<Pt> _unflatten(List<double> v) => [for (var i = 0; i + 1 < v.length; i += 2) (x: v[i], y: v[i + 1])];
}

/// Highlighted text: one box per line, so a passage over several lines marks only its words.
class Highlight extends Annotation {
  const Highlight({required super.id, required super.page, required super.color, required this.lines, this.text = ''});

  final List<Box> lines;

  /// The words marked, for lists and search.
  final String text;

  @override
  String get kind => 'highlight';
  @override
  Box get bounds => lines.reduce((a, b) => a.join(b));
  @override
  bool hit(Pt p, double margin) =>
      // Part of the line's height, so that the gap between two marked lines counts as marked at any zoom.
      lines.any((l) => l.contains(p, math.max(margin / 2, 0.35 * l.height)));

  /// Stays on its text.
  @override
  Highlight moved(double dx, double dy) => this;
  @override
  Highlight recoloured(int color) => Highlight(id: id, page: page, color: color, lines: lines, text: text);
  @override
  Map<String, Object?> _fields() => {
    'l': [for (final l in lines) l.toJson()],
    if (text.isNotEmpty) 't': text,
  };
}

class Ink extends Annotation {
  Ink({required super.id, required super.page, required super.color, required this.strokes, required this.width});

  final List<List<Pt>> strokes;
  final double width;

  @override
  String get kind => 'ink';
  @override
  late final Box bounds = Box.around(strokes.expand((s) => s));

  @override
  bool hit(Pt p, double margin) {
    if (!bounds.contains(p, margin + width)) return false;
    final reach = margin + width / 2;
    for (final s in strokes) {
      for (var i = 0; i < s.length; i++) {
        if (_distance(p, s[i], s[math.min(i + 1, s.length - 1)]) <= reach) return true;
      }
    }
    return false;
  }

  static double _distance(Pt p, Pt a, Pt b) {
    final dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy;
    final t = len == 0 ? 0.0 : (((p.x - a.x) * dx + (p.y - a.y) * dy) / len).clamp(0.0, 1.0);
    final ex = p.x - a.x - t * dx, ey = p.y - a.y - t * dy;
    return math.sqrt(ex * ex + ey * ey);
  }

  @override
  Ink moved(double dx, double dy) => Ink(
    id: id,
    page: page,
    color: color,
    width: width,
    strokes: [
      for (final s in strokes) [for (final p in s) (x: p.x + dx, y: p.y + dy)],
    ],
  );
  @override
  Ink recoloured(int color) => Ink(id: id, page: page, color: color, width: width, strokes: strokes);
  @override
  Map<String, Object?> _fields() => {
    'w': width,
    's': [
      for (final s in strokes)
        [
          for (final p in s) ...[_round(p.x), _round(p.y)],
        ],
    ],
  };
}

/// A sticky note; [at] is the icon's bottom-left corner.
class Note extends Annotation {
  const Note({required super.id, required super.page, required super.color, required this.at, required this.text});

  static const size = 18.0, colour = 0xFFFFC107;

  /// Its picture on the screen, in parts of its size: how round the corners are, and lines of writing, each at a height and up to a
  /// place on the right.
  static const corner = 0.1, writingFrom = 0.22, writingWidth = 0.06, writingColour = 0xFF404040;
  static const writing = [(at: 0.3, to: 0.78), (at: 0.5, to: 0.78), (at: 0.7, to: 0.55)];

  final Pt at;
  final String text;

  @override
  String get kind => 'note';
  @override
  Box get bounds => Box(at.x, at.y, at.x + size, at.y + size);
  @override
  Note moved(double dx, double dy) =>
      Note(id: id, page: page, color: color, at: (x: at.x + dx, y: at.y + dy), text: text);
  @override
  Note recoloured(int color) => Note(id: id, page: page, color: color, at: at, text: text);
  Note withText(String text) => Note(id: id, page: page, color: color, at: at, text: text);
  @override
  Map<String, Object?> _fields() => {
    'a': [_round(at.x), _round(at.y)],
    't': text,
  };
}

/// Text written over the page.
class TextBox extends Annotation {
  const TextBox({
    required super.id,
    required super.page,
    required super.color,
    required this.box,
    required this.text,
    required this.fontSize,
    this.measured = true,
  });

  final Box box;
  final String text;
  final double fontSize;

  /// Not when words came to it where nobody knew the page (words.dart). Then only the corner of [box] counts, until the page is known.
  final bool measured;

  @override
  String get kind => 'text';
  @override
  Box get bounds => box;
  TextBox _with({int? color, Box? box, String? text, bool? measured}) => TextBox(
    id: id,
    page: page,
    color: color ?? this.color,
    box: box ?? this.box,
    text: text ?? this.text,
    fontSize: fontSize,
    measured: measured ?? this.measured,
  );
  @override
  TextBox moved(double dx, double dy) => _with(box: box.shift(dx, dy));
  @override
  TextBox recoloured(int color) => _with(color: color);
  TextBox withText(String text, Box box) => _with(text: text, box: box, measured: true);
  @override
  Map<String, Object?> _fields() => {'b': box.toJson(), 't': text, 'f': fontSize, if (!measured) 'u': true};
}
