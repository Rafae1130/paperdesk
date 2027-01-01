import 'package:pdfrx/pdfrx.dart';

import '../core/annotation.dart';
import '../core/text_layout.dart';

/// Page text in the app's own coordinates.
class PageText {
  PageText(PdfPageText t)
    : text = t.fullText,
      chars = [for (final r in t.charRects) Box(r.left, r.bottom, r.right, r.top)];

  final String text;
  final List<Box> chars;

  /// Marks from character [a] to [b], both included, in either order.
  ({List<Box> lines, String text}) between(int a, int b) {
    final (from, to) = a <= b ? (a, b + 1) : (b, a + 1);
    final words = text
        .substring(from, to)
        // How PDFium reports a hyphen at the end of a line.
        .replaceAll(RegExp('\u0002\\s*'), '-')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return (lines: linesOf(chars, from, to), text: words);
  }
}
