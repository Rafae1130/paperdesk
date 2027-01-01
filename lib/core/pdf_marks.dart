/// What each mark becomes in a PDF: the rules, the same for every program that writes one. pdf_export.dart writes them with PDFium.
library;

import 'annotation.dart';
import 'ink_path.dart';
import 'text_layout.dart';

class ExportResult {
  ExportResult(Iterable<Annotation> marks)
    : written = marks.length,
      unsupportedText = marks
          .whereType<TextBox>()
          .where((t) => t.text.runes.any((c) => c >= 0x20 && pdfByte(c) == null))
          .length;

  final int written;

  /// Overlay texts with characters the PDF's standard font lacks; those characters became "?".
  final int unsupportedText;
}

/// The marks of each page that a paper of [pages] pages has.
Map<int, List<Annotation>> marksByPage(Iterable<Annotation> marks, int pages) {
  final out = <int, List<Annotation>>{};
  for (final a in marks) {
    if (a.page >= 1 && a.page <= pages) (out[a.page] ??= []).add(a);
  }
  return out;
}

enum PdfMarkType { highlight, ink, text, freeText }

/// A standard PDF annotation. All places are in the page's own coordinates.
class PdfMark {
  /// Marks are stored relative to the visible page; the file counts from its own origin, from where the visible page is [dx] and [dy]
  /// away. [turns] is how often the page is shown turned to the right by 90 degrees.
  factory PdfMark.of(Annotation a, {double dx = 0, double dy = 0, int turns = 0}) {
    final b = a.bounds.shift(dx, dy);
    Pt moved(Pt p) => (x: p.x + dx, y: p.y + dy);
    return switch (a) {
      Highlight(:final lines, :final text) => PdfMark._(
        PdfMarkType.highlight,
        a.id,
        b,
        colour: a.color,
        lines: [for (final l in lines) l.shift(dx, dy)],
        contents: text.isEmpty ? null : text,
      ),
      Ink(:final strokes, :final width) => PdfMark._(
        PdfMarkType.ink,
        a.id,
        Box(b.l - width, b.b - width, b.r + width, b.t + width),
        colour: a.color,
        width: width,
        strokes: [
          for (final s in strokes)
            if (s.isNotEmpty)
              // A dot is a line too short to see, drawn with round ends.
              [
                for (final p in s.length == 1 ? [s.first, (x: s.first.x + 0.1, y: s.first.y)] : s) moved(p),
              ],
        ],
        // PDFium's own appearance has flat line ends, which makes a dot all but vanish.
        appearance: _inkLines(strokes, width, a.color, dx, dy),
      ),
      Note(:final text) => PdfMark._(
        PdfMarkType.text,
        a.id,
        b,
        colour: a.color,
        contents: text,
        appearance: _noteIcon(b, a.color),
      ),
      TextBox(:final text) => PdfMark._(
        PdfMarkType.freeText,
        a.id,
        b,
        contents: text,
        font: '/Helv ${_n(a.fontSize)} Tf ${_rgb(a.color)} rg',
        appearance: _textBox(a, b, turns),
      ),
    };
  }

  const PdfMark._(
    this.type,
    this.id,
    this.rect, {
    this.colour,
    this.lines = const [],
    this.strokes = const [],
    this.width,
    this.contents,
    this.font,
    this.appearance,
  });

  final PdfMarkType type;

  /// For /NM.
  final String id;

  /// For /Rect.
  final Box rect;

  /// With opacity in the upper byte, for /C and /CA. Null for overlay text, where it would fill the box: its colour is in [font].
  final int? colour;

  /// For /QuadPoints, one box each.
  final List<Box> lines;

  /// For /InkList.
  final List<List<Pt>> strokes;

  /// Of the border, which is the line of a stroke.
  final double? width;
  final String? contents;

  /// For /DA.
  final String? font;

  /// The drawing commands for /AP, or null where PDFium's own are good.
  final String? appearance;
}

String _n(double v) => v.toStringAsFixed(2);
String _rgb(int c) => [16, 8, 0].map((s) => ((c >> s & 0xFF) / 255).toStringAsFixed(4)).join(' ');

/// The text as seen on screen: upright for the reader even when the page is stored turned.
String _textBox(TextBox a, Box b, int turns) {
  // Where the reader's top-left corner, "right" and "down" lie in the page's own coordinates.
  final (x, y, rx, ry, dx, dy) = switch (turns % 4) {
    1 => (b.l, b.b, 0, 1, 1, 0),
    2 => (b.r, b.b, -1, 0, 0, 1),
    3 => (b.r, b.t, 0, -1, -1, 0),
    _ => (b.l, b.t, 1, 0, 0, -1),
  };
  final down = textMargin + a.fontSize * 0.9;
  final lines = wrapText(a.text, a.fontSize, turns.isOdd ? b.height : b.width);
  return 'q ${_n(b.l)} ${_n(b.b)} ${_n(b.width)} ${_n(b.height)} re W n '
      'BT /Helv ${_n(a.fontSize)} Tf ${_rgb(a.color)} rg ${_n(a.fontSize * lineHeight)} TL '
      '$rx $ry ${-dx} ${-dy} ${_n(x + rx * textMargin + dx * down)} ${_n(y + ry * textMargin + dy * down)} Tm '
      '${lines.map((l) => '${pdfString(l)} Tj').join(' T* ')} ET Q';
}

/// A PDF string in the standard font's encoding.
String pdfString(String s) {
  final o = StringBuffer('(');
  for (final c in s.runes) {
    if (c == 0x28 || c == 0x29 || c == 0x5C) {
      o.write('\\${String.fromCharCode(c)}');
    } else if (c >= 0x20 && c <= 0x7E) {
      o.writeCharCode(c);
    } else if (pdfByte(c) case final byte?) {
      o.write('\\${byte.toRadixString(8).padLeft(3, '0')}');
    } else {
      o.write(c == 0x09 ? ' ' : '?');
    }
  }
  o.write(')');
  return o.toString();
}

String _inkLines(List<List<Pt>> strokes, double width, int color, double dx, double dy) {
  final o = StringBuffer('${_rgb(color)} RG ${_n(width)} w 1 J 1 j');
  for (final s in strokes.where((s) => s.isNotEmpty)) {
    o.write(' ${_n(s.first.x + dx)} ${_n(s.first.y + dy)} m');
    // PDF only knows cubic curves; this is the same curve as the quadratic one.
    var at = s.first;
    void line(Pt to) {
      o.write(' ${_n(to.x + dx)} ${_n(to.y + dy)} l');
      at = to;
    }

    void curve(Pt c, Pt to) {
      double third(double end, double control) => end + (control - end) * 2 / 3;
      o.write(' ${_n(third(at.x, c.x) + dx)} ${_n(third(at.y, c.y) + dy)}');
      o.write(' ${_n(third(to.x, c.x) + dx)} ${_n(third(to.y, c.y) + dy)} ${_n(to.x + dx)} ${_n(to.y + dy)} c');
      at = to;
    }

    s.length == 1 ? line(s.first) : traceStroke(s, line: line, curve: curve);
    o.write(' S');
  }
  return o.toString();
}

String _noteIcon(Box b, int color) {
  final s = b.width / 18;
  String at(double x, double y) => '${_n(b.l + x * s)} ${_n(b.b + y * s)}';
  return '${_rgb(color)} rg 0.25 0.25 0.25 RG 0.7 w ${at(0.5, 0.5)} ${_n(17 * s)} ${_n(17 * s)} re B '
      '1.2 w ${at(4, 12.5)} m ${at(14, 12.5)} l S ${at(4, 9)} m ${at(14, 9)} l S ${at(4, 5.5)} m ${at(10, 5.5)} l S';
}
