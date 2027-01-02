import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/ui/glass/themes.dart';
import 'package:paperdesk/ui/page_colours.dart';
import 'package:pdfrx/pdfrx.dart';

/// Pages in the dark themes, as the installed apps draw them. The paper is made by tool/colours_pdf.py.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PdfDocument paper;
  const w = 1200, h = 1600;

  setUpAll(() async {
    Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
    await pdfrxFlutterInitialize();
    paper = await PdfDocument.openFile('test/pdfs/colours.pdf');
  });
  tearDownAll(() => paper.dispose());

  Future<Uint8List> draw(int flags, {PageColours? colours, int x = 0, int y = 0, int? width, int? height}) async {
    Future<PdfImage?> render() => paper.pages.first.render(
      x: x,
      y: y,
      width: width ?? w,
      height: height ?? h,
      fullWidth: w.toDouble(),
      fullHeight: h.toDouble(),
      backgroundColor: colours?.paper.toARGB32() ?? 0xFFFFFFFF,
      flags: flags,
    );
    final image = (await (colours == null ? render() : colours.curve.run(render)))!,
        all = Uint8List.fromList(image.pixels);
    image.dispose();
    return all;
  }

  /// How light a place is, from 0 to 1. The page is 600 x 800 points, from its lower left corner.
  double light(Uint8List p, int i) => (0.114 * p[i] + 0.587 * p[i + 1] + 0.299 * p[i + 2]) / 255;
  int at(num x, num y) => (((800 - y) * 2).round() * w + (x * 2).round()) * 4;

  final dark = AppTheme.all.where((t) => t.page.dark);

  test('there are dark themes', () => expect(dark, isNotEmpty));

  for (final t in dark) {
    test('on ${t.name} all can be told apart that can be on white', () async {
      final white = await draw(PdfPageRenderFlags.none);
      for (final flags in [
        PdfPageRenderFlags.darkMode,
        PdfPageRenderFlags.darkMode | PdfPageRenderFlags.invertColors,
      ]) {
        final shown = await draw(flags, colours: t.page);
        const n = 10;
        (double, double) range(Uint8List p, int bx, int by) {
          var low = 1.0, high = 0.0;
          for (var y = by; y < by + n; y++) {
            for (var x = bx; x < bx + n; x++) {
              final l = light(p, (y * w + x) * 4);
              (low, high) = (math.min(low, l), math.max(high, l));
            }
          }
          return (low, high);
        }

        // Where a photo meets the page: it keeps its colours, and may be as dark as the page is now.
        bool edge(int bx, int by) {
          var same = 0;
          for (var y = by; y < by + n; y++) {
            for (var x = bx; x < bx + n; x++) {
              final i = (y * w + x) * 4;
              if (white[i] == shown[i] && white[i + 1] == shown[i + 1] && white[i + 2] == shown[i + 2]) same++;
            }
          }
          return same >= n && same < n * n;
        }

        final all = (t.page.ink.r - t.page.paper.r).abs();
        for (var y = 0; y < h; y += n) {
          for (var x = 0; x < w; x += n) {
            final (a, b) = range(white, x, y);
            final (c, d) = range(shown, x, y);
            if (b - a < 0.3 || edge(x, y)) continue;
            expect(
              d - c,
              greaterThan(0.4 * all * (b - a)),
              reason: 'at ${x / 2}, ${800 - y / 2}: $a to $b is $c to $d',
            );
          }
        }
      }
    });

    test('on ${t.name} the paper has its colour, a photo keeps its own, and what has none follows', () async {
      final white = await draw(PdfPageRenderFlags.none);
      final shown = await draw(PdfPageRenderFlags.darkMode, colours: t.page);
      expect(light(shown, at(590, 790)), closeTo(t.page.paper.r, 0.01));
      for (final (what, x, y) in [
        ('a photo', 150, 100),
        ('in a group', 250, 100),
        ('cut off', 340, 130),
        ('on its side', 400, 130),
      ]) {
        for (var k = 0; k < 3; k++) {
          expect(shown[at(x, y) + k], closeTo(white[at(x, y) + k], 1), reason: what);
        }
      }
      // The upright line at the left edge of the drawing that has no ground of its own, and the ground beside it.
      expect(light(shown, at(311, 480)), closeTo(t.page.ink.r, 0.05));
      expect(light(shown, at(330, 510)), closeTo(t.page.paper.r, 0.05));
      // Under the words that another program marked in yellow.
      expect(light(shown, at(556, 744)), greaterThan(t.page.paper.r + 0.05));
    });

    test('on ${t.name} a part of a page looks as it does in the whole page', () async {
      final whole = await draw(PdfPageRenderFlags.darkMode, colours: t.page);
      final part = await draw(PdfPageRenderFlags.darkMode, colours: t.page, x: 500, y: 1200, width: 300, height: 300);
      for (var y = 0; y < 300; y += 3) {
        for (var x = 0; x < 300; x += 3) {
          final a = light(part, (y * 300 + x) * 4), b = light(whole, ((y + 1200) * w + x + 500) * 4);
          expect(a, closeTo(b, 0.02), reason: 'at $x, $y');
        }
      }
    });
  }
}
