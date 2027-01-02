import 'package:material_ui/material_ui.dart';

import '../bar_thumb.dart';
import '../list_glide.dart';
import 'glass_look.dart';

/// Gives the list in [child] a scroll bar that shows while it scrolls, on a tablet too, where the library has none. It looks like the one of the
/// pages. With a mouse it can be dragged; a finger goes through it to the buttons below. The list also glides as the pages do.
class ListBar extends StatelessWidget {
  const ListBar({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ScrollConfiguration(behavior: _WithBar(GlassLook.of(context).thumb), child: child);
}

class _WithBar extends MaterialScrollBehavior {
  const _WithBar(this.colour);
  final Color colour;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    final usual = super.getScrollPhysics(context);
    return getPlatform(context) == TargetPlatform.iOS ? AtOnce(parent: usual) : usual;
  }

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    // Only the list itself: words in it that can be selected count as something to scroll too.
    final within = context.findAncestorStateOfType<ScrollableState>() != null;
    if (within || axisDirectionToAxis(details.direction) == Axis.horizontal) {
      return super.buildScrollbar(context, child, details);
    }
    final touch = const {TargetPlatform.iOS, TargetPlatform.android}.contains(getPlatform(context));
    final bar = RawScrollbar(
      controller: details.controller,
      thumbColor: colour,
      radius: const Radius.circular(BarThumb.wide / 2),
      thickness: BarThumb.wide,
      minThumbLength: BarThumb.least,
      crossAxisMargin: BarThumb.fromEdge,
      mainAxisMargin: BarThumb.fromEnds,
      interactive: !touch,
      fadeDuration: BarThumb.goes,
      timeToFade: BarThumb.rest,
      child: child,
    );
    return switch (details.controller) {
      final list? => WheelGlide(list: list, child: bar),
      null => bar,
    };
  }

  @override
  bool shouldNotify(_WithBar old) => old.colour != colour;
}
