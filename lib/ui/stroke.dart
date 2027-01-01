import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../core/annotation.dart';
import 'reader_controller.dart';

/// One go of the pen, the highlighter or the eraser, from coming down until it is lifted. It keeps the tool, the colour and the width it
/// began with: whoever chooses another meanwhile means the next stroke.
class Stroke {
  Stroke(ReaderController r, this.from)
    : at = from,
      tool = r.tool,
      colour = r.tool == Tool.highlight ? r.highlightColour : r.inkColour,
      width = r.penWidth;

  final Tool tool;
  final int colour;
  final double width;

  /// Where it began and where it is now, in pixels.
  final Offset from;
  Offset at;

  /// Too short to be meant as a highlight.
  bool get isTap => (at - from).distance < 3;

  /// The way of the pen, in points.
  final line = <Pt>[];

  /// False for a point so close to the last one that it would add size to the notes file but nothing visible.
  bool write(Pt p) {
    if (line.lastOrNull case final last? when (p.x - last.x).abs() + (p.y - last.y).abs() < 0.25) return false;
    line.add(p);
    return true;
  }

  Ink ink(List<Pt> line, {required int page, String id = ''}) =>
      Ink(id: id, page: page, color: colour, width: width, strokes: [line]);

  Highlight highlight(List<Box> lines, {required int page}) =>
      Highlight(id: '', page: page, color: colour, lines: lines);

  /// The page's text once it has come, for the highlighter.
  PageText? text;

  /// The way from where it is now to [to], for the eraser: quick moves are reported far apart, and what lies in between is meant too.
  List<Offset> way(Offset to) {
    final from = at, steps = math.max(1, ((to - from).distance / 6).ceil());
    at = to;
    return [for (var i = 1; i <= steps; i++) Offset.lerp(from, to, i / steps)!];
  }

  /// Marks that the eraser has touched.
  final erased = <String, Annotation>{};

  /// Takes those of [marks] that lie at [p], and says which are new.
  List<Annotation> erase(Iterable<Annotation> marks, Pt p, double reach) {
    final hit = [
      for (final a in marks)
        if (!erased.containsKey(a.id) && a.hit(p, reach)) a,
    ];
    erased.addAll({for (final a in hit) a.id: a});
    return hit;
  }
}

/// With these tools the pen, or whatever draws, never scrolls.
extension Draws on Tool {
  bool get draws => switch (this) {
    Tool.pen || Tool.highlight || Tool.eraser => true,
    Tool.browse || Tool.text || Tool.note => false,
  };
}
