/// Line breaking for overlay text. The screen and the exported PDF both use this, so they break alike.
library;

import 'annotation.dart';

/// Helvetica advance widths (1/1000 em) for ASCII 32..126; Arial and Liberation Sans match them.
const _widths = [
  278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556, 556, 556, 556, //
  556, 556, 556, 278, 278, 584, 584, 584, 556, 1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833,
  722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556, 333, 556, 556, 500, 556,
  556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556, 556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334,
  260, 334, 584,
];

const textMargin = 2.0;
const lineHeight = 1.2;

/// Dashes, curly quotes and the like: their byte in the encoding of the PDF's standard fonts, and their width.
const _extra = <int, (int byte, int width)>{
  0x20AC: (0x80, 556), 0x201A: (0x82, 222), 0x0192: (0x83, 556), 0x201E: (0x84, 333), 0x2026: (0x85, 1000), //
  0x2020: (0x86, 556), 0x2021: (0x87, 556), 0x02C6: (0x88, 333), 0x2030: (0x89, 1000), 0x0160: (0x8A, 667),
  0x2039: (0x8B, 333), 0x0152: (0x8C, 1000), 0x017D: (0x8E, 611), 0x2018: (0x91, 222), 0x2019: (0x92, 222),
  0x201C: (0x93, 333), 0x201D: (0x94, 333), 0x2022: (0x95, 350), 0x2013: (0x96, 556), 0x2014: (0x97, 1000),
  0x02DC: (0x98, 333), 0x2122: (0x99, 1000), 0x0161: (0x9A, 500), 0x203A: (0x9B, 333), 0x0153: (0x9C, 944),
  0x017E: (0x9E, 500), 0x0178: (0x9F, 667),
};

/// The byte for character [c] in the standard fonts' encoding, or null if they lack it.
int? pdfByte(int c) => (c >= 0x20 && c <= 0x7E) || (c >= 0xA0 && c <= 0xFF) ? c : _extra[c]?.$1;

double textWidth(String s, double size) =>
    s.runes.fold(0.0, (w, c) => w + (c >= 32 && c <= 126 ? _widths[c - 32] : _extra[c]?.$2 ?? _other(c))) * size / 1000;

/// Chinese, Japanese and Korean letters are as wide as they are high, and emoji are wider.
int _other(int c) => c < 0x1100
    ? 556
    : c >= 0x1F000 && c < 0x20000
    ? 1400
    : c <= 0x115F ||
          c >= 0x2E80 && c <= 0xD7A3 ||
          c >= 0xF900 && c <= 0xFAFF ||
          c >= 0xFE30 && c <= 0xFF60 ||
          c >= 0x20000
    ? 1000
    : 556;

/// [text] as drawn in a box [width] wide: its own line breaks, then words wrapped, then words too long
/// for a line cut.
List<String> wrapText(String text, double size, double width) {
  final room = width - 2 * textMargin + 0.01;
  final out = <String>[];
  for (final para in text.split(RegExp(r'\r\n|\r|\n'))) {
    var line = '';
    for (var word in para.split(' ')) {
      final joined = line.isEmpty ? word : '$line $word';
      if (textWidth(joined, size) <= room) {
        line = joined;
        continue;
      }
      if (line.isNotEmpty) out.add(line);
      while (textWidth(word, size) > room && word.runes.length > 1) {
        final chars = word.runes.toList();
        var n = 1;
        while (n < chars.length && textWidth(String.fromCharCodes(chars.take(n + 1)), size) <= room) {
          n++;
        }
        out.add(String.fromCharCodes(chars.take(n)));
        word = String.fromCharCodes(chars.skip(n));
      }
      line = word;
    }
    out.add(line);
  }
  return out;
}

/// Width and height of the box [text] needs when it may be at most [maxWidth] wide.
({double width, double height}) measureText(String text, double size, double maxWidth) {
  final lines = wrapText(text, size, maxWidth);
  final widest = lines.map((l) => textWidth(l, size)).fold(0.0, (a, b) => a > b ? a : b);
  return (width: widest + 2 * textMargin, height: lines.length * size * lineHeight + 2 * textMargin);
}

/// Where text goes when its top left corner is wanted at ([x], [y]), counted from the top left of the page.
/// It may run up to the right edge and wraps there; close to an edge it shifts so that all of it stays on the page.
({double x, double y, double width, double height}) placeText(
  String text,
  double size,
  double x,
  double y,
  double pageWidth,
  double pageHeight,
) {
  const gap = 6.0;
  final most = pageWidth - 2 * gap;
  var room = (pageWidth - gap - x).clamp(most < 60 ? most : 60.0, most);
  var m = measureText(text, size, room);
  while (m.height > pageHeight - 2 * gap && room < most) {
    room = room * 1.2 < most ? room * 1.2 : most;
    m = measureText(text, size, room);
  }
  double within(double at, double length, double page) => at + length > page - gap ? page - gap - length : at;
  final left = within(x, m.width, pageWidth), top = within(y, m.height, pageHeight);
  return (x: left < 0 ? 0 : left, y: top < 0 ? 0 : top, width: m.width, height: m.height);
}

/// [a] with the box that its words need, its corner where it was, on a page that is stored [wide] and [high] and shown turned to the right
/// [turns] times by 90 degrees.
TextBox measured(TextBox a, double wide, double high, int turns) {
  final Box(:l, :b, :r, :t) = a.box;
  // As the reader sees the page: from its left, and from its top.
  final (x, y) = switch (turns % 4) {
    1 => (b, l),
    2 => (wide - r, b),
    3 => (high - t, wide - r),
    _ => (l, high - t),
  };
  final p = turns.isOdd
      ? placeText(a.text, a.fontSize, x, y, high, wide)
      : placeText(a.text, a.fontSize, x, y, wide, high);
  final right = p.x + p.width, low = p.y + p.height;
  return a.withText(a.text, switch (turns % 4) {
    1 => Box(p.y, p.x, low, right),
    2 => Box(wide - right, p.y, wide - p.x, low),
    3 => Box(wide - low, high - right, wide - p.y, high - p.x),
    _ => Box(p.x, high - low, right, high - p.y),
  });
}

/// The boxes to mark for characters [start]..[end] (exclusive), one per line of text.
List<Box> linesOf(List<Box> chars, int start, int end) {
  final out = <Box>[];
  Box? line;
  for (var i = start; i < end; i++) {
    final c = chars[i];
    if (c.width <= 0 || c.height <= 0) continue; // spaces and line ends
    final l = line;
    if (l == null) {
      line = c;
      continue;
    }
    final shared = (l.t < c.t ? l.t : c.t) - (l.b > c.b ? l.b : c.b);
    final lower = l.height < c.height ? l.height : c.height;
    // 0.3: superscripts and accents still belong to their line.
    final sameLine = shared > 0.3 * lower && c.l > l.l - c.width && c.l - l.r < 4 * l.height;
    if (sameLine) {
      line = l.join(c);
    } else {
      out.add(l);
      line = c;
    }
  }
  if (line != null) out.add(line);
  return out;
}

/// Index of the character nearest to [p], or null if none is within [reach] points.
int? nearestChar(List<Box> chars, Pt p, double reach) {
  int? best;
  var bestD = reach * reach;
  for (var i = 0; i < chars.length; i++) {
    final c = chars[i];
    if (c.width <= 0 || c.height <= 0) continue;
    final dx = p.x < c.l ? c.l - p.x : (p.x > c.r ? p.x - c.r : 0.0);
    final dy = p.y < c.b ? c.b - p.y : (p.y > c.t ? p.y - c.t : 0.0);
    final d = dx * dx + dy * dy;
    if (d < bestD || (d == 0 && best == null)) {
      best = i;
      bestD = d;
      if (d == 0) break;
    }
  }
  return best;
}
