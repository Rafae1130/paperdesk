import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

/// How a zoom began: the size of the pages, the point on the screen that is held, how far the pages were scrolled, and the point of the
/// paper below the held one.
typedef ZoomStart = ({double scale, Offset from, Offset scroll, Offset paper, Offset room});

/// How far pages have to be scrolled to the right, if it is [now] so far, to show what lies between [from] and [to] in the [free] width:
/// not at all if it is there already, otherwise in the middle, but its beginning at least an [edge] from the left.
double besidePanel(double now, double from, double to, {required double free, required double edge}) =>
    from >= now && to <= now + free ? now : math.min((from + to - free) / 2, from - edge);

/// Where the pages of a paper lie: below each other in an area at least as large as the screen, and how large they are. Only
/// arithmetic, without anything of the browser. Pages count from 0 here.
class PagePlaces {
  /// [pages] are their sizes in points.
  PagePlaces(this.pages) {
    var y = gap;
    for (final p in pages) {
      _tops.add(y);
      y += p.height + gap;
      _width = math.max(_width, p.width + 2 * gap);
    }
    _length = y;
  }

  /// Between pages and beside them, in points.
  static const gap = 8.0;
  static const mostScale = 8.0;

  final List<Size> pages;
  final _tops = <double>[];
  double _width = 0, _length = 0;

  /// The browser's pixels per point, and the screen's pixels per pixel of the browser.
  double scale = 0, dpr = 1;

  /// The part of the screen for the pages.
  Size view = Size.zero;

  /// At the right, under a panel: the area is that much wider, so that everything can be scrolled out from under it.
  double beside = 0;

  /// The size at which the widest page fills the screen from left to right.
  double get fit => view.width / _width;
  late final _highest = pages.map((p) => p.height).reduce(math.max) + 2 * gap;

  /// The smallest size: a whole page is on the screen, or the whole width.
  double get least => math.min(fit, math.min(1, view.height / _highest));

  /// The area that is scrolled.
  Size get area => Size(math.max(view.width, _width * scale) + beside, math.max(view.height, _length * scale));

  /// On whole pixels of the screen, or the pictures would be blurred.
  double _whole(double v) => (v * dpr).roundToDouble() / dpr;

  /// Free room left and above when the paper is smaller than the screen.
  Offset room([double? at]) {
    final s = at ?? scale;
    return Offset(math.max(0, (view.width - _width * s) / 2), math.max(0, (view.height - _length * s) / 2));
  }

  /// Where a page lies on the area.
  Rect place(int page) {
    final p = pages[page], free = room(), w = p.width * scale;
    return Rect.fromLTWH(
      _whole(free.dx + (_width * scale - w) / 2),
      _whole(free.dy + _tops[page] * scale),
      _whole(w),
      _whole(p.height * scale),
    );
  }

  /// The last page that begins above [y] on the area, or the first one.
  int pageAt(double y) {
    final at = (y - room().dy) / scale;
    var low = 0, high = _tops.length - 1;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      _tops[mid] <= at ? low = mid : high = mid - 1;
    }
    return low;
  }

  /// The page of which most is on the screen when the area is scrolled to [top]; [now] as long as no other one has more.
  int mostVisible(double top, int now) {
    double part(int i) {
      final r = place(i);
      return math.max(0, math.min(r.bottom, top + view.height) - math.max(r.top, top)) / r.height;
    }

    var best = now, most = now < pages.length ? part(now) : 0.0;
    if (most >= 1) return now;
    for (var i = pageAt(top); i <= math.min(pages.length - 1, pageAt(top + view.height)); i++) {
      final p = part(i);
      if (p > most + 0.001) (best, most) = (i, p);
    }
    return best;
  }

  /// How far the area has to be scrolled to the right, if it is at [now], to show what is between [from] and [to] beside the panel.
  double across(double now, double from, double to) =>
      besidePanel(now, from, to, free: view.width - beside, edge: gap * scale);

  /// Begins to zoom around the point [at] of the screen, with the area scrolled to [scroll].
  ZoomStart zoomFrom(Offset at, Offset scroll) =>
      (scale: scale, from: at, scroll: scroll, paper: (scroll + at - room()) / scale, room: room());

  /// [by] times the size at the beginning, and the point that was held then is now [at], as far as the edges of the paper allow. Tells
  /// the new size and where the area is scrolled to then, and how the picture of before has to be stretched and moved until it is drawn
  /// anew.
  ({double scale, Offset scroll, double stretch, Offset shift}) zoomTo(ZoomStart z, double by, Offset at) {
    final to = (z.scale * by).clamp(least, mostScale), free = room(to);
    double within(double v, double most, [double more = 0]) => v.clamp(0, math.max(0, most) + more);
    final want = z.paper * to + free - at;
    final scroll = Offset(
      within(want.dx, _width * to - view.width, beside),
      within(want.dy, _length * to - view.height),
    );
    final k = to / z.scale;
    return (scale: to, scroll: scroll, stretch: k, shift: free - scroll + z.scroll - z.room * k);
  }
}
