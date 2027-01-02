import 'dart:io';
import 'dart:ui' show Offset, Size;

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/annotation.dart';
import 'package:paperdesk/core/pdf_export.dart';
import 'package:paperdesk/core/text_layout.dart';
import 'package:paperdesk/ui/page_map.dart';
import 'package:pdfrx/pdfrx.dart';

/// A real paper to test with as well: PAPER=/path/to.pdf flutter test test/export_test.dart
final paper = Platform.environment['PAPER'];

/// One page, cropped away from the origin and stored turned by [rotate] degrees.
String makePdf(String path, int rotate, {int pages = 1}) {
  const content = 'BT /F 14 Tf 100 300 Td (Hello page) Tj ET';
  final page =
      '<</Type/Page/Parent 2 0 R/MediaBox[0 0 500 600]/CropBox[50 80 450 580]/Rotate $rotate'
      '/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>';
  final objects = [
    '<</Type/Catalog/Pages 2 0 R>>',
    '<</Type/Pages/Kids[3 0 R${[for (var i = 1; i < pages; i++) ' ${5 + i} 0 R'].join()}]/Count $pages>>',
    page,
    '<</Length ${content.length}>>stream\n$content\nendstream',
    '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>',
    for (var i = 1; i < pages; i++) page,
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final at = <int>[];
  for (final (i, o) in objects.indexed) {
    at.add(out.length);
    out.write('${i + 1} 0 obj\n$o\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f\r\n');
  for (final a in at) {
    out.write('${'$a'.padLeft(10, '0')} 00000 n\r\n');
  }
  out.write('trailer\n<</Size ${objects.length + 1}/Root 1 0 R>>\nstartxref\n$xref\n%%EOF\n');
  File(path).writeAsStringSync(out.toString());
  return path;
}

typedef Rgb = (int r, int g, int b);

/// The page as any PDF viewer would show it, at two pixels per point.
class Shot {
  Shot(this.map, this._pixels, this._width);
  final PageMap map;
  final List<int> _pixels;
  final int _width;

  static Future<Shot> of(PdfPage page) async {
    final size = Size(page.width * 2, page.height * 2);
    final img = (await page.render(
      fullWidth: size.width,
      fullHeight: size.height,
      backgroundColor: 0xFFFFFFFF,
      annotationRenderingMode: PdfAnnotationRenderingMode.annotationAndForms,
    ))!;
    final shot = Shot(PageMap(page, size), List.of(img.pixels), img.width);
    img.dispose();
    return shot;
  }

  Rgb at(Offset o) {
    final i = (o.dy.floor() * _width + o.dx.floor()) * 4;
    return (_pixels[i + 2], _pixels[i + 1], _pixels[i]);
  }

  /// Where the pixels matching [test] lie, in view pixels: left, top, right, bottom.
  (int, int, int, int)? area(bool Function(Rgb c) test) {
    int? l, t, r, b;
    for (var i = 0; i < _pixels.length; i += 4) {
      if (!test((_pixels[i + 2], _pixels[i + 1], _pixels[i]))) continue;
      final x = (i ~/ 4) % _width, y = (i ~/ 4) ~/ _width;
      l = l == null || x < l ? x : l;
      r = r == null || x > r ? x : r;
      t ??= y;
      b = y;
    }
    return l == null ? null : (l, t!, r!, b!);
  }
}

void main() {
  late Directory tmp;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = Directory.systemTemp.createTempSync('paperdesk_export');
    Pdfrx.cacheDirectoryPath = tmp.path;
    await pdfrxFlutterInitialize();
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  for (final rotate in [0, 90, 180, 270]) {
    test('marks land where they were drawn on a cropped page turned by $rotate', () async {
      final source = makePdf('${tmp.path}/r$rotate.pdf', rotate);
      final before = md5.convert(File(source).readAsBytesSync());
      final doc = await PdfDocument.openFile(source);
      final page = doc.pages.single;
      final map = PageMap(page, Size(page.width * 2, page.height * 2));
      expect(page.width, rotate % 180 == 0 ? 400 : 500);

      // The highlight is placed from the page's text, as the app does it.
      final text = await page.loadStructuredText();
      final chars = [for (final r in text.charRects) Box(r.left, r.bottom, r.right, r.top)];
      final lines = linesOf(chars, 0, 5);
      final textBox = map.pageBox(const Offset(60, 60) & const Size(240, 80));
      final target = '${tmp.path}/r$rotate-out.pdf';
      final result = await exportPdf(
        source: source,
        target: target,
        annotations: [
          Highlight(id: 'h', page: 1, color: 0x66FFD600, lines: lines, text: 'Hello'),
          Ink(
            id: 'i',
            page: 1,
            color: 0xFF0000FF,
            width: 4,
            strokes: [
              [map.toPage(const Offset(100, 700)), map.toPage(const Offset(300, 700))],
              [map.toPage(const Offset(400, 700))],
            ],
          ),
          TextBox(id: 't', page: 1, color: 0xFFFF0000, box: textBox, text: 'HHHHHH', fontSize: 20),
          const Note(id: 'n', page: 1, color: 0xFF00FF00, at: (x: 300, y: 20), text: 'ä 漢'),
          const Note(id: 'off', page: 9, color: 0xFF00FF00, at: (x: 1, y: 1), text: 'no such page'),
        ],
      );
      expect(result.written, 4);
      expect(md5.convert(File(source).readAsBytesSync()), before);

      final out = await PdfDocument.openFile(target);
      final shot = await Shot.of(out.pages.single);
      final h = map.viewRect(lines.single);
      final (yl, yt, yr, yb) = shot.area((c) => c.$1 > 240 && c.$2 > 200 && c.$3 < 190)!;
      for (final (got, want) in [(yl, h.left), (yt, h.top), (yr + 1, h.right), (yb + 1, h.bottom)]) {
        expect(got, closeTo(want, 2), reason: 'highlight is at ($yl, $yt, $yr, $yb), not $h');
      }
      expect(shot.at(const Offset(200, 700)), (0, 0, 255));
      expect(shot.at(const Offset(400, 700)), (0, 0, 255), reason: 'a dot');
      expect(shot.at(const Offset(200, 720)), (255, 255, 255));
      final note = map.viewRect(const Box(300, 20, 318, 38));
      final (nr, ng, nb) = shot.at(note.topLeft + const Offset(4, 4));
      expect(ng > 200 && nr < 60 && nb < 60, isTrue, reason: 'note is ($nr, $ng, $nb)');

      // The overlay text reads left to right from the box's top-left corner, whichever way the page lies.
      final (l, t, r, b) = shot.area((c) => c.$1 > 200 && c.$2 < 90 && c.$3 < 90)!;
      expect(l, inInclusiveRange(62, 70));
      expect(t, inInclusiveRange(64, 78));
      expect(r - l, greaterThan(3 * (b - t)));
      await out.dispose();
      await doc.dispose();
    });
  }

  test('the original cannot be overwritten', () {
    final source = makePdf('${tmp.path}/same.pdf', 0);
    expect(exportPdf(source: source, target: source, annotations: const []), throwsArgumentError);
  });

  test('characters the font lacks are reported', () async {
    final source = makePdf('${tmp.path}/uni.pdf', 0);
    final r = await exportPdf(
      source: source,
      target: '${tmp.path}/uni-out.pdf',
      annotations: const [
        TextBox(id: 'a', page: 1, color: 0xFF000000, box: Box(10, 10, 90, 40), text: 'naïve (ok)', fontSize: 12),
        TextBox(id: 'b', page: 1, color: 0xFF000000, box: Box(10, 50, 90, 80), text: '漢字', fontSize: 12),
      ],
    );
    expect(r.unsupportedText, 1);
  });

  test('a real paper keeps all of its text on every page', () async {
    final before = md5.convert(File(paper!).readAsBytesSync());
    final target = '${tmp.path}/paper-out.pdf';
    final doc = await PdfDocument.openFile(paper!);
    final marks = <Annotation>[];
    for (final page in doc.pages) {
      final text = await page.loadStructuredText();
      final chars = [for (final r in text.charRects) Box(r.left, r.bottom, r.right, r.top)];
      if (chars.length < 200) continue;
      final lines = linesOf(chars, 50, 200);
      expect(lines, isNotEmpty);
      marks.add(Highlight(id: 'h${page.pageNumber}', page: page.pageNumber, color: 0x66FFD600, lines: lines));
    }
    expect(marks.length, greaterThan(3));
    await exportPdf(source: paper!, target: target, annotations: marks);
    final out = await PdfDocument.openFile(target);
    expect(out.pages.length, doc.pages.length);
    for (var i = 0; i < doc.pages.length; i++) {
      expect(
        (await out.pages[i].loadText())!.fullText,
        (await doc.pages[i].loadText())!.fullText,
        reason: 'page ${i + 1}',
      );
    }
    expect(md5.convert(File(paper!).readAsBytesSync()), before);
    await out.dispose();
    await doc.dispose();
  }, skip: paper == null ? 'set PAPER to run' : false);
}
