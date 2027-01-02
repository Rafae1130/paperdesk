import 'dart:math' as math;

/// The bar at the right edge of the pages: what the web version (`web/page_bar.dart`) and the installed apps (`page_bar.dart`) have in
/// common. Only arithmetic and measures.
class BarThumb {
  /// [view] of the paper, which is [all] high, is on the screen, and the bar has a [track] that long. All in pixels of the screen.
  const BarThumb({required this.track, required this.view, required this.all});
  final double track, view, all;

  /// How wide it is, and with a mouse or a pen near it; its place from the edge, and from the upper and the lower end of the pages.
  static const wide = 6.0, wider = 10.0, fromEdge = 3.0, fromEnds = 6.0;

  /// What takes a touch, which a finger could not put on so thin a bar. Only as high as the thumb, so that the pages keep their edge.
  static const reach = 24.0;

  /// From the edge: where a mouse makes it come, where the pen does, which may want to write beside it, and where a click goes to a place.
  static const near = 28.0, nearPen = 14.0, clicks = 14.0;

  static const least = 44.0;

  /// Stays so long after the pages have come to rest.
  static const rest = Duration(milliseconds: 1500);
  static const comes = Duration(milliseconds: 120), goes = Duration(milliseconds: 250);

  /// A finger moves the pages only after this way: a hand that lies down to write also touches the edge.
  static const slack = 4.0;

  /// None for a paper that fits on the screen, nor in a window too low for one.
  bool get needed => most > 1 && track > least + 8;

  double get length => math.max(least, track * view / all);

  /// How far the pages can be scrolled.
  double get most => all - view;

  /// Where the thumb begins, from the upper end of the track, when the pages are scrolled to [top].
  double at(double top) => (track - length) * (top / most).clamp(0, 1);

  /// How far to scroll to bring the thumb there.
  double topFor(double at) => most * (at / (track - length)).clamp(0, 1);
}
