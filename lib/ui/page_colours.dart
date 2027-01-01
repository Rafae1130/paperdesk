import 'dart:math' as math;
import 'dart:ui' show Color, ColorFilter;

import 'package:pdfrx/pdfrx.dart';

/// The colours in which a theme shows pages and what was written on them. Only on the screen: a mark keeps the colour it was saved with,
/// and so does the PDF, so that both are right in every theme, in Google Drive and on paper.
class PageColours {
  const PageColours({required this.paper, required this.ink, this.dark = false});

  /// As the PDF has them.
  static const natural = PageColours(paper: Color(0xFFFFFFFF), ink: Color(0xFF000000));

  static const _night = PageColours(paper: Color(0xFF000000), ink: Color(0xFFFFFFFF), dark: true);

  /// What white and black become. In a [dark] theme both are greys: there the library gives text and drawings another lightness and
  /// leaves their hue, and photos as they are. Otherwise all colours go evenly from [ink] to [paper].
  final Color paper, ink;
  final bool dark;

  bool get isNatural => this == natural;

  static final _curves = <PageColours, PdfDarkModeToneCurve>{};

  /// From light to dark, with more light for what lies between: pure blue could hardly be read on black.
  PdfDarkModeToneCurve get curve => _curves[this] ??= PdfDarkModeToneCurve(
    (l) => (paper.r + (ink.r - paper.r) * math.pow(1 - l, 0.6)).clamp(0, 1).toDouble(),
  );

  /// How a mark with [colour] (0xAARRGGBB) looks. A highlight lets the page shine through, and so suits every theme as it is.
  int shown(int colour) {
    if (isNatural || colour >>> 24 != 0xFF) return colour;
    final r = colour >> 16 & 0xFF, g = colour >> 8 & 0xFF, b = colour & 0xFF;
    if (dark) return 0xFF000000 | curve.transformRgb(r, g, b);
    int mix(int c, double from, double to) => (255 * from + (to - from) * c).round().clamp(0, 255);
    return 0xFF000000 | mix(r, ink.r, paper.r) << 16 | mix(g, ink.g, paper.g) << 8 | mix(b, ink.b, paper.b);
  }

  /// The same for a page's picture; null where the library does it or nothing changes.
  ColorFilter? get filter => dark || isNatural
      ? null
      : ColorFilter.matrix([
          for (final (i, (from, to)) in [(ink.r, paper.r), (ink.g, paper.g), (ink.b, paper.b)].indexed) ...[
            for (var k = 0; k < 4; k++) k == i ? to - from : 0,
            from * 255,
          ],
          ...[0, 0, 0, 1, 0],
        ]);

  @override
  bool operator ==(Object other) =>
      other is PageColours && other.paper == paper && other.ink == ink && other.dark == dark;
  @override
  int get hashCode => Object.hash(paper, ink, dark);
}

/// How a page gets dark in a dark theme.
enum Darkening {
  /// Words and drawings get other colours, and pictures keep theirs.
  recolour,

  /// A scan, which is a picture of paper: turned as a whole.
  turn,

  /// Dark by itself, as some slides are.
  none;

  /// Seen from how the page looks, as scans may have words behind them, and a figure is no scan.
  static Future<Darkening> of(PdfPage page) async => (await PageLight.of(page)).darkening;
}

/// Whether most of a page is light, as it is and with other colours for words and drawings.
class PageLight {
  const PageLight({required this.asItIs, required this.recoloured});
  final bool asItIs, recoloured;

  Darkening get darkening => !recoloured
      ? Darkening.recolour
      : asItIs
      ? Darkening.turn
      : Darkening.none;

  /// Whether it is still light after this.
  bool after(Darkening d) => switch (d) {
    Darkening.recolour => recoloured,
    Darkening.turn => !asItIs,
    Darkening.none => asItIs,
  };

  static Future<PageLight> of(PdfPage page) async => PageLight(
    recoloured: await PageColours._night.curve.run(() => _isLight(page, 0xFF000000, PdfPageRenderFlags.darkMode)),
    asItIs: await _isLight(page, 0xFFFFFFFF, PdfPageRenderFlags.none),
  );

  /// Whether most of it is, drawn very small.
  static Future<bool> _isLight(PdfPage page, int paper, int flags) async {
    final image = await page.render(
      fullWidth: 60,
      fullHeight: 60 * page.height / page.width,
      backgroundColor: paper,
      flags: flags,
    );
    if (image == null) return false;
    try {
      final all = image.pixels;
      var light = 0;
      for (var i = 0; i < all.length; i += 4) {
        if (all[i] + all[i + 1] + all[i + 2] > 3 * 150) light++;
      }
      return light * 8 > all.length;
    } finally {
      image.dispose();
    }
  }
}
