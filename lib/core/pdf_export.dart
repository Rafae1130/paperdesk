/// Writes a copy of a PDF with the marks added as standard PDF annotations, which other PDF apps show
/// and can edit. The page content is not touched, and neither is the source file.
///
/// The PDFium calls follow paperlet 0.4.0's annotation writer (MIT, see vendor/paperlet_LICENSE).
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../vendor/paperlet_fonts.dart';
import 'annotation.dart';
import 'pdf_marks.dart';

export 'pdf_marks.dart' show ExportResult;

Future<ExportResult> exportPdf({
  required String source,
  required String target,
  required List<Annotation> annotations,
}) async {
  if (File(source).absolute.path == File(target).absolute.path) {
    throw ArgumentError('The original PDF must not be overwritten');
  }
  final Map<int, List<Annotation>> byPage;
  final doc = await PdfDocument.openFile(source);
  try {
    byPage = marksByPage(annotations, doc.pages.length);
    final address = await doc.useNativeDocumentHandle((h) => h);
    await _onWorker(address, byPage);
    final bytes = addFonts(await doc.encodePdf());
    final part = File('$target.part');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(target);
  } finally {
    await doc.dispose();
  }
  return ExportResult(byPage.values.expand((l) => l));
}

// PDFium may only be used from pdfrx's worker isolate. Top-level, so the closure sent there captures
// nothing but its arguments.
Future<void> _onWorker(int address, Map<int, List<Annotation>> byPage) =>
    PdfrxEntryFunctions.instance.compute((int a) => _writeAll(p.FPDF_DOCUMENT.fromAddress(a), byPage), address);

p.PDFium? _lib;
p.PDFium get _pdfium => _lib ??= p.getPdfium(modulePath: Pdfrx.pdfiumModulePath);

void _writeAll(p.FPDF_DOCUMENT doc, Map<int, List<Annotation>> byPage) {
  for (final MapEntry(key: number, value: list) in byPage.entries) {
    final page = _pdfium.FPDF_LoadPage(doc, number - 1);
    if (page == nullptr) throw StateError('Cannot read page $number');
    try {
      final (dx, dy) = using((arena) {
        final r = arena<p.FS_RECTF>();
        return _pdfium.FPDF_GetPageBoundingBox(page, r) != 0 ? (r.ref.left, r.ref.bottom) : (0.0, 0.0);
      });
      final turns = _pdfium.FPDFPage_GetRotation(page);
      for (final a in list) {
        _write(page, PdfMark.of(a, dx: dx, dy: dy, turns: turns));
      }
      // PDFium makes the appearance of highlights only when it draws them, and some apps show nothing
      // without one.
      final bmp = _pdfium.FPDFBitmap_Create(1, 1, 0);
      _pdfium.FPDF_RenderPageBitmap(bmp, page, 0, 0, 1, 1, 0, p.FPDF_ANNOT);
      _pdfium.FPDFBitmap_Destroy(bmp);
    } finally {
      _pdfium.FPDF_ClosePage(page);
    }
  }
}

void _write(p.FPDF_PAGE page, PdfMark m) {
  final annot = _pdfium.FPDFPage_CreateAnnot(page, switch (m.type) {
    PdfMarkType.highlight => p.FPDF_ANNOT_HIGHLIGHT,
    PdfMarkType.ink => p.FPDF_ANNOT_INK,
    PdfMarkType.text => p.FPDF_ANNOT_TEXT,
    PdfMarkType.freeText => p.FPDF_ANNOT_FREETEXT,
  });
  if (annot == nullptr) throw StateError('Cannot add an annotation');
  try {
    using((arena) {
      void string(String key, String? value) {
        if (value != null) _string(arena, annot, key, value);
      }

      string('NM', m.id);
      _pdfium.FPDFAnnot_SetFlags(annot, p.FPDF_ANNOT_FLAG_PRINT);
      if (m.colour case final c?) _color(annot, c);
      for (final l in m.lines) {
        _quad(arena, annot, l);
      }
      for (final s in m.strokes) {
        final buf = arena<p.FS_POINTF>(s.length);
        for (final (i, pt) in s.indexed) {
          buf[i]
            ..x = pt.x
            ..y = pt.y;
        }
        if (_pdfium.FPDFAnnot_AddInkStroke(annot, buf, s.length) < 0) throw StateError('AddInkStroke failed');
      }
      if (m.width case final w?) _pdfium.FPDFAnnot_SetBorder(annot, 0, 0, w);
      _rect(arena, annot, m.rect);
      string('Contents', m.contents);
      string('DA', m.font);
      if (m.appearance case final a?) _appearance(arena, annot, a);
    });
  } finally {
    _pdfium.FPDFPage_CloseAnnot(annot);
  }
}

void _quad(Arena arena, p.FPDF_ANNOTATION a, Box l) {
  final q = arena<p.FS_QUADPOINTSF>();
  q.ref
    ..x1 = l.l
    ..y1 = l.t
    ..x2 = l.r
    ..y2 = l.t
    ..x3 = l.l
    ..y3 = l.b
    ..x4 = l.r
    ..y4 = l.b;
  _check(_pdfium.FPDFAnnot_AppendAttachmentPoints(a, q), 'AppendAttachmentPoints');
}

void _color(p.FPDF_ANNOTATION a, int c) => _check(
  _pdfium.FPDFAnnot_SetColor(
    a,
    p.FPDFANNOT_COLORTYPE.FPDFANNOT_COLORTYPE_Color,
    c >> 16 & 0xFF,
    c >> 8 & 0xFF,
    c & 0xFF,
    c >> 24 & 0xFF,
  ),
  'SetColor',
);

void _rect(Arena arena, p.FPDF_ANNOTATION a, Box b) {
  final r = arena<p.FS_RECTF>();
  r.ref
    ..left = b.l
    ..top = b.t
    ..right = b.r
    ..bottom = b.b;
  _check(_pdfium.FPDFAnnot_SetRect(a, r), 'SetRect');
}

void _string(Arena arena, p.FPDF_ANNOTATION a, String key, String value) => _check(
  _pdfium.FPDFAnnot_SetStringValue(a, key.toNativeUtf8(allocator: arena).cast<Char>(), _utf16(arena, value)),
  'SetStringValue',
);

void _appearance(Arena arena, p.FPDF_ANNOTATION a, String content) =>
    _check(_pdfium.FPDFAnnot_SetAP(a, p.FPDF_ANNOT_APPEARANCEMODE_NORMAL, _utf16(arena, content)), 'SetAP');

Pointer<UnsignedShort> _utf16(Arena arena, String s) {
  final units = s.codeUnits;
  final out = arena<UnsignedShort>(units.length + 1);
  for (final (i, u) in units.indexed) {
    out[i] = u;
  }
  out[units.length] = 0;
  return out;
}

void _check(int ok, String what) {
  if (ok == 0) throw StateError('PDFium $what failed');
}
