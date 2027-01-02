import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A [Column] in a scroll view that draws only those of its children that are in view. All are laid out, so that the length of the whole is
/// exact and nothing has to be laid out while it scrolls.
class SeenColumn extends Column {
  const SeenColumn({super.key, super.crossAxisAlignment, super.children});

  @override
  RenderFlex createRenderObject(BuildContext context) {
    final column = _RenderSeen();
    updateRenderObject(context, column);
    return column;
  }
}

class _RenderSeen extends RenderFlex {
  @override
  void paint(PaintingContext context, Offset offset) {
    final seen = context.estimatedBounds;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      final at = offset + (c.parentData! as FlexParentData).offset;
      if ((at & c.size).overlaps(seen)) context.paintChild(c, at);
    }
  }
}
