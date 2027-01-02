import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium_bindings;

// Paperdesk: dark pages. The library gave words and lines other colours one by one before drawing; whatever it could not reach that way,
// such as figures without a ground of their own, patterns, shades and the colours of a marker, became black on black. Here the page is drawn
// as it is, and then the finished picture gets dark: what can be told apart on white can be told apart afterwards. Photos stay as they are.
// The same in JavaScript: packages/pdfrx/assets/pdfium_worker.js.

/// Makes pixels dark, other than those that the photos cover. They are BGRA, and no ground shows through.
class DarkPixels {
  DarkPixels(List<int> samples) : paper = samples[510] / 510, _range = (samples[0] - samples[510]) / 510 {
    _keys[0] = 1; // no colour that is seen has it in this place
  }

  /// How light white becomes, from 0 to 1.
  final double paper;
  final double _range;
  final _keys = Uint32List(4096), _values = Uint32List(4096);

  void apply(Uint32List pixels, Uint32List? kept, int from, int to) {
    var last = 0, lastValue = 0;
    for (var i = from; i < to; i++) {
      if (kept != null && kept[i] >>> 24 > 127) continue;
      final c = pixels[i];
      if (c != last) {
        final at = (c ^ (c >>> 9) ^ (c >>> 17)) & 4095;
        if (_keys[at] != c) {
          _keys[at] = c;
          _values[at] = colour(c);
        }
        last = c;
        lastValue = _values[at];
      }
      pixels[i] = lastValue;
    }
  }

  /// Light becomes dark and the other way round, and the hue stays. Strong colours get a little less light, as they pale otherwise.
  int colour(int c) {
    final b = (c & 255) / 255, g = (c >>> 8 & 255) / 255, r = (c >>> 16 & 255) / 255;
    final light = 0.299 * r + 0.587 * g + 0.114 * b;
    final strong = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
    final move = math.pow(math.max(0, 1 - light), 0.85) * (1 - 0.35 * strong * (1 - light)) - light;
    int one(double x) => (255 * (paper + _range * (x + move).clamp(0, 1))).round();
    return 0xFF000000 | one(r) << 16 | one(g) << 8 | one(b);
  }
}

typedef _Matrix = (double, double, double, double, double, double);

/// Leaves on the page only the pictures that keep their colours, and tells whether there are any. That is a photo: a picture that covers all
/// of its place and is not mostly white. The page must have been drawn before.
bool onlyPhotos(pdfium_bindings.PDFium pdfium, pdfium_bindings.FPDF_PAGE page, int width, int height) => using((arena) {
  final pictures = <(pdfium_bindings.FPDF_PAGEOBJECT, _Matrix)>[];
  final matrix = arena<pdfium_bindings.FS_MATRIX>(), about = arena<pdfium_bindings.FPDF_IMAGEOBJ_METADATA>();
  void hide(pdfium_bindings.FPDF_PAGEOBJECT o) => pdfium.FPDFPageObj_SetIsActive(o, 0);

  void walk(pdfium_bindings.FPDF_PAGEOBJECT o, _Matrix outer) {
    if (o == nullptr) return;
    final type = pdfium.FPDFPageObj_GetType(o), group = type == pdfium_bindings.FPDF_PAGEOBJ_FORM;
    if (!group && type != pdfium_bindings.FPDF_PAGEOBJ_IMAGE) return hide(o);
    if (pdfium.FPDFPageObj_GetMatrix(o, matrix) == 0) return hide(o);
    final m = matrix.ref;
    final (a, b, c, d, e, f) = outer;
    final all = (
      m.a * a + m.b * c,
      m.a * b + m.b * d,
      m.c * a + m.d * c,
      m.c * b + m.d * d,
      m.e * a + m.f * c + e,
      m.e * b + m.f * d + f,
    );
    if (group) {
      for (var i = 0, n = pdfium.FPDFFormObj_CountObjects(o); i < n; i++) {
        walk(pdfium.FPDFFormObj_GetObject(o, i), all);
      }
      return;
    }
    // One bit for each pixel and no colours of its own: a stencil, such as the letters of a scan.
    final stencil =
        pdfium.FPDFImageObj_GetImageMetadata(o, page, about) != 0 &&
        about.ref.bits_per_pixel <= 1 &&
        about.ref.colorspace == pdfium_bindings.FPDF_COLORSPACE_UNKNOWN;
    double long(double x, double y) => math.sqrt(x * x + y * y);
    if (stencil || math.min(long(all.$1, all.$2), long(all.$3, all.$4)) < 4) return hide(o);
    pictures.add((o, all));
  }

  for (var i = 0, n = pdfium.FPDFPage_CountObjects(page); i < n; i++) {
    walk(pdfium.FPDFPage_GetObject(page, i), (1, 0, 0, 1, 0, 0));
  }
  if (pictures.isEmpty) return false;

  final scale = 500 / math.max(width, height);
  final w = math.max(1, (width * scale).round()), h = math.max(1, (height * scale).round());
  final pixels = arena<Uint32>(w * h);
  final small = pdfium.FPDFBitmap_CreateEx(w, h, pdfium_bindings.FPDFBitmap_BGRA, pixels.cast(), w * 4);
  if (small == nullptr) return false;
  final x = arena<Int>(), y = arena<Int>();
  void draw() {
    pdfium.FPDFBitmap_FillRect(small, 0, 0, w, h, 0);
    pdfium.FPDF_RenderPageBitmap(small, page, 0, 0, w, h, 0, 0);
  }

  ({bool all, bool photo}) look(_Matrix m) => lookAt((u, v) {
    final px = m.$1 * u + m.$3 * v + m.$5, py = m.$2 * u + m.$4 * v + m.$6;
    pdfium.FPDF_PageToDevice(page, 0, 0, w, h, 0, px, py, x, y);
    return x.value < 0 || y.value < 0 || x.value >= w || y.value >= h ? 0 : pixels[y.value * w + x.value];
  });

  draw();
  final photos = <pdfium_bindings.FPDF_PAGEOBJECT>[], cut = <(pdfium_bindings.FPDF_PAGEOBJECT, _Matrix)>[];
  for (final (o, m) in pictures) {
    final seen = look(m);
    if (!seen.all) {
      cut.add((o, m));
    } else if (seen.photo) {
      photos.add(o);
    }
    hide(o);
  }
  // Cut off, or without a ground: alone, as its neighbours show where nothing of it is. Many of them are the parts of a drawing.
  for (final (o, m) in cut.length > 12 ? const <(pdfium_bindings.FPDF_PAGEOBJECT, _Matrix)>[] : cut) {
    pdfium.FPDFPageObj_SetIsActive(o, 1);
    draw();
    if (look(m).photo) photos.add(o);
    hide(o);
  }
  pdfium.FPDFBitmap_Destroy(small);
  for (final o in photos) {
    pdfium.FPDFPageObj_SetIsActive(o, 1);
  }
  return photos.isNotEmpty;
});

/// Looks at a picture in 24 x 24 places; [at] tells the colour of one (0xAARRGGBB). Parts of it may be cut off. `all`: nothing is.
({bool all, bool photo}) lookAt(int Function(double u, double v) at) {
  const n = 24;
  var covered = 0, white = 0, left = n, right = -1, low = n, high = -1;
  for (var i = 0; i < n; i++) {
    for (var k = 0; k < n; k++) {
      final c = at((i + 0.5) / n, (k + 0.5) / n);
      if (c >>> 24 < 250) continue;
      covered++;
      if (math.min(c & 255, math.min(c >>> 8 & 255, c >>> 16 & 255)) >= 235) white++;
      (left, right) = (math.min(left, i), math.max(right, i));
      (low, high) = (math.min(low, k), math.max(high, k));
    }
  }
  final wide = right - left + 1, tall = high - low + 1;
  return (all: covered == n * n, photo: wide > 2 && tall > 2 && covered > 0.9 * wide * tall && white < 0.4 * covered);
}
