import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/ui/web/page_places.dart';

/// Where the browser version puts the pages, without a browser.
void main() {
  const a4 = Size(595, 842), wide = Size(842, 595), slip = Size(200, 100);

  PagePlaces places(List<Size> pages, {Size view = const Size(1180, 764), double dpr = 2}) {
    final p = PagePlaces(pages)
      ..view = view
      ..dpr = dpr;
    return p..scale = p.fit;
  }

  test('pages lie below each other, in the middle, with the same gap everywhere', () {
    final p = places([a4, wide, slip, a4]);
    for (var i = 0; i < 4; i++) {
      final r = p.place(i);
      expect(r.center.dx, closeTo(1180 / 2, 0.5));
      expect(r.width / r.height, closeTo(p.pages[i].aspectRatio, 0.01));
      if (i > 0) expect(r.top - p.place(i - 1).bottom, closeTo(PagePlaces.gap * p.scale, 1));
    }
    expect(p.place(1).left, closeTo(PagePlaces.gap * p.scale, 0.5), reason: 'the widest fills the screen');
    expect(p.area.width, closeTo(1180, 0.001));
    expect(p.area.height, closeTo(p.place(3).bottom + PagePlaces.gap * p.scale, 1));
  });

  test('pages begin and end on whole pixels of the screen', () {
    for (final dpr in [1.0, 1.5, 2.0, 3.0]) {
      final p = places([a4, slip, wide], dpr: dpr)..scale = 1.2345;
      for (var i = 0; i < 3; i++) {
        final r = p.place(i);
        for (final v in [r.left, r.top, r.width, r.height]) {
          expect(v * dpr, closeTo((v * dpr).roundToDouble(), 1e-6));
        }
      }
    }
  });

  test('a paper smaller than the screen lies in the middle of it', () {
    final p = places([slip])..scale = 1;
    expect(p.place(0).center, within(distance: 1, from: const Offset(590, 382)));
    expect(p.area, const Size(1180, 764));
  });

  test('what lies under a panel can be pushed out from under it, and a place there is brought beside it', () {
    final p = places([a4, a4]), usual = p.area, first = p.place(0);
    p.beside = 400;
    expect(p.area, Size(usual.width + 400, usual.height));
    expect(
      (p.place(0), p.fit),
      (first, 1180 / (595 + 2 * PagePlaces.gap)),
      reason: 'the pages keep their place and size',
    );
    final free = 1180.0 - 400;
    expect(p.across(0, 100, 500), 0, reason: 'seen already');
    for (final (from, to) in [(620.0, 1080.0), (700.0, 780.1), (1000.0, 1100.0)]) {
      final x = min(p.across(0, from, to), p.area.width - 1180); // farther the browser does not go
      expect(from - x, greaterThanOrEqualTo(0));
      expect(to - x, lessThanOrEqualTo(free));
      expect(p.across(x, from, to), x, reason: 'then it is seen');
    }
    expect(p.across(300, 20, 400), lessThan(20), reason: 'back again');
    expect(p.across(0, 50, 1100), closeTo(50 - PagePlaces.gap * p.scale, 1e-6), reason: 'too wide: its beginning');
    // And while zooming.
    final z = p.zoomFrom(const Offset(600, 300), const Offset(400, 0));
    expect(p.zoomTo(z, 1, const Offset(600, 300)).scroll.dx, closeTo(400, 1e-6));
  });

  test('the page at a height is the last one that begins above it', () {
    final r = Random(1);
    final p = places([for (var i = 0; i < 400; i++) Size(100 + r.nextDouble() * 500, 50 + r.nextDouble() * 900)]);
    for (var n = 0; n < 500; n++) {
      p.scale = 0.2 + r.nextDouble() * 3;
      final y = r.nextDouble() * p.area.height;
      var last = 0;
      for (var i = 0; i < 400; i++) {
        if (p.place(i).top <= y) last = i;
      }
      final at = p.pageAt(y);
      // Places are rounded to whole pixels, so right at the edge either is fine.
      if (at != last) expect((p.place(max(at, last)).top - y).abs(), lessThan(1));
    }
    expect(p.pageAt(-100), 0);
    expect(p.pageAt(1e9), 399);
  });

  test('the page that counts is the one of which most can be seen, and it does not change without need', () {
    final p = places([a4, a4, a4], view: const Size(611, 842))..scale = 1;
    expect(p.mostVisible(0, 0), 0);
    expect(p.mostVisible(850 * 0.4, 0), 0);
    expect(p.mostVisible(850 * 0.6, 0), 1);
    expect(p.mostVisible(850 * 0.4, 1), 0);
    expect(p.mostVisible(1e9, 0), 0, reason: 'nothing is there');
    final small = places([slip, slip, slip])..scale = 1;
    for (var i = 0; i < 3; i++) {
      expect(small.mostVisible(0, i), i, reason: 'all are wholly there');
    }
  });

  group('zooming', () {
    test('keeps the point under the fingers, unless an edge of the paper is in the way', () {
      final p = places([for (var i = 0; i < 20; i++) a4]), r = Random(2);
      var free = 0;
      for (var n = 0; n < 300; n++) {
        p.scale = p.fit * (1 + r.nextDouble() * 2);
        final scroll = Offset(
          r.nextDouble() * (p.area.width - p.view.width),
          r.nextDouble() * (p.area.height - p.view.height),
        );
        final from = Offset(r.nextDouble() * 1180, r.nextDouble() * 764);
        final to = from + Offset(r.nextDouble() * 80 - 40, r.nextDouble() * 80 - 40);
        final z = p.zoomFrom(from, scroll), now = p.zoomTo(z, 0.5 + r.nextDouble() * 2, to);
        // What was drawn before is stretched and moved as the pages will lie afterwards.
        final held = (scroll + from) * now.stretch + now.shift - scroll;
        p.scale = now.scale;
        expect(held, within(distance: 0.01, from: z.paper * now.scale + p.room() - now.scroll));
        expect(now.scroll.dx, inInclusiveRange(0, max(0, p.area.width - 1180) + 0.001));
        expect(now.scroll.dy, inInclusiveRange(0, max(0, p.area.height - 764) + 0.001));
        final atEdge =
            now.scroll.dx <= 0 ||
            now.scroll.dy <= 0 ||
            now.scroll.dx >= p.area.width - 1180.001 ||
            now.scroll.dy >= p.area.height - 764.001;
        if (atEdge) continue;
        free++;
        expect(held, within(distance: 0.01, from: to));
      }
      expect(free, greaterThan(50));
    });

    test('ends at a whole page and at eight times the size', () {
      final p = places([a4, a4]), z = p.zoomFrom(const Offset(500, 300), Offset.zero);
      expect(p.zoomTo(z, 100, const Offset(500, 300)).scale, PagePlaces.mostScale);
      final least = p.zoomTo(z, 0.001, const Offset(500, 300)).scale;
      expect(least, closeTo(764 / (842 + 2 * PagePlaces.gap), 1e-9));
      // A small paper never gets smaller than it is.
      final q = places([slip]);
      expect(q.zoomTo(q.zoomFrom(Offset.zero, Offset.zero), 0.001, Offset.zero).scale, 1);
    });
  });
}
