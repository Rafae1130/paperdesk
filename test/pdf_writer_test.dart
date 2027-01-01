import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/annotation.dart';
import 'package:paperdesk/core/fingerprint.dart';
import 'package:paperdesk/core/md5_sum.dart';
import 'package:paperdesk/core/pdf_contents.dart';
import 'package:paperdesk/core/pdf_file.dart';
import 'package:paperdesk/core/pdf_writer.dart';
import 'package:pdfrx/pdfrx.dart';

import '../tool/marked_pdf.dart' show makePaper;
import 'export_test.dart' show Shot, makePdf;

const _clock = '1800000000000-000001-a';
String _id(int n) => '$n'.padLeft(32, '0');

final _marks = <Annotation>[
  Ink(
    id: _id(1),
    page: 1,
    color: 0xFF0000FF,
    width: 4,
    strokes: const [
      [(x: 100, y: 300), (x: 200, y: 300)],
    ],
  ),
  Highlight(id: _id(2), page: 1, color: 0x80FFEB3B, lines: const [Box(60, 200, 160, 215)], text: 'Wörter (ü) 中文'),
  Note(id: _id(3), page: 1, color: 0xFFFFC107, at: (x: 300, y: 400), text: 'Notiz: αβγ 中文 \u{1F600}'),
  TextBox(
    id: _id(4),
    page: 1,
    color: 0xFFD32F2F,
    box: const Box(60, 100, 260, 130),
    text: 'Plain (text) — ü',
    fontSize: 14,
  ),
  TextBox(
    id: _id(5),
    page: 1,
    color: 0xFF00A000,
    box: const Box(60, 150, 260, 180),
    text: 'α ≤ β, Привет',
    fontSize: 14,
  ),
];

Future<Uint8List> write(Uint8List paper, [List<Annotation>? marks]) async {
  final made = await writeMarks(paper, fingerprintOf(paper), [
    for (final m in marks ?? _marks) (mark: m, clock: _clock),
  ]);
  final whole = Uint8List.fromList([...paper, ...made.tail]);
  expect(made.whole, fingerprintOf(whole));
  return whole;
}

List<String> _page(String more) => [
  '<</Type/Catalog/Pages 2 0 R>>',
  '<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 500 600]>>',
  '<</Type/Page/Parent 2 0 R/Contents 4 0 R $more/Resources<</Font<</F 5 0 R>>>>>>',
  '<</Length 44>>stream\nBT /F 14 Tf 100 300 Td (Hello page) Tj ET     \nendstream',
  '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>',
];

/// A PDF of these objects. With [firstTable], the objects up to that one are in a second table, to which the first one points.
Uint8List build(List<String> objects, {int firstTable = 0}) {
  final out = StringBuffer('%PDF-1.4\n'), at = <int>[];
  for (final (i, o) in objects.indexed) {
    at.add(out.length);
    out.write('${i + 1} 0 obj\n$o\nendobj\n');
  }
  String rows(int from, int to) => [for (var i = from; i < to; i++) '${'${at[i]}'.padLeft(10, '0')} 00000 n \n'].join();
  final n = objects.length, old = out.length;
  out.write('xref\n0 ${(firstTable == 0 ? n : firstTable) + 1}\n0000000000 65535 f \n');
  out.write('${rows(0, firstTable == 0 ? n : firstTable)}trailer\n<</Size ${n + 1}/Root 1 0 R>>\n');
  var last = old;
  if (firstTable > 0) {
    last = out.length;
    out.write('xref\n${firstTable + 1} ${n - firstTable}\n${rows(firstTable, n)}');
    out.write('trailer\n<</Size ${n + 1}/Root 1 0 R/Prev $old>>\n');
  }
  out.write('startxref\n$last\n%%EOF');
  return latin1.encode('$out');
}

void main() {
  setUpAll(pdfrxInitialize);
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('paperdesk_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('MD5 in pieces, and taken in the middle', () {
    final rnd = Random(1);
    for (final n in [0, 1, 55, 56, 63, 64, 65, 127, 128, 1000, 70001]) {
      final b = Uint8List.fromList([for (var i = 0; i < n; i++) rnd.nextInt(256)]), sum = Md5Sum();
      for (var i = 0; i < n;) {
        final to = min(n, i + 1 + rnd.nextInt(200));
        sum.add(Uint8List.sublistView(b, i, to));
        i = to;
        expect(sum.copy().close(), '${md5.convert(b.sublist(0, i))}');
      }
      expect(sum.close(), '${md5.convert(b)}', reason: '$n');
    }
  });

  for (final turn in [0, 90, 180, 270]) {
    test('marks are in the right place on a cropped page turned by $turn', () async {
      // As the app makes it: as wide as the reader sees the page.
      final box = turn % 180 == 0 ? const Box(60, 150, 260, 180) : const Box(300, 100, 330, 300);
      final paper = File(makePdf('${tmp.path}/a.pdf', turn)).readAsBytesSync();
      final whole = await write(paper, [..._marks.take(4), (_marks.last as TextBox).withText('α ≤ β, Привет', box)]);
      final it = await PdfContents.of(whole);
      expect((it.base, it.marks.length), (fingerprintOf(paper), 5));
      final pdf = await PdfDocument.openData(whole);
      final shot = await Shot.of(pdf.pages.single);
      // Blue is only in the stroke. Its box, in the page's points from the visible corner, as it was made.
      final want = shot.map.viewRect(const Box(98, 298, 202, 302));
      final (l, t, r, b) = shot.area((c) => c.$3 > 200 && c.$1 < 60 && c.$2 < 60)!;
      expect(
        [l, t, r, b],
        [
          for (final v in [want.left, want.top, want.right, want.bottom]) closeTo(v, 3),
        ],
      );
      // The letters that the PDF's own font lacks.
      final green = shot.map.viewRect(box).inflate(2);
      final (gl, gt, gr, gb) = shot.area((c) => c.$2 > 140 && c.$1 < 60 && c.$3 < 60)!;
      expect(green.left <= gl && green.top <= gt && green.right >= gr && green.bottom >= gb, isTrue);
      expect((await pdf.pages.single.loadText())!.fullText, contains('Hello page'));
      await pdf.dispose();
    });
  }

  test('annotations that were there stay, in a list in the page or beside it', () async {
    for (final list in ['[6 0 R % odd\n]', '7 0 R']) {
      final paper = build([..._page('/Annots $list'), '<</Type/Annot/Subtype/Link/Rect[1 1 9 9]>>', '[6 0 R]']);
      final whole = latin1.decode(await write(paper));
      expect(RegExp(r'/Annots \[6 0 R[^\]]*\s9 0 R').hasMatch(whole), isTrue, reason: list);
      expect('/Annots'.allMatches(whole.substring(paper.length)).length, 1, reason: 'once in the new page');
      expect(whole.substring(paper.length), contains('/Contents 4 0 R'));
    }
  });

  test('tables in several parts, as in a linearized file, and objects that are gone', () async {
    final paper = build(_page(''), firstTable: 3), whole = await write(paper);
    final pdf = await PdfDocument.openData(whole);
    expect((await pdf.pages.single.loadText())!.fullText, contains('Hello page'));
    await pdf.dispose();
    expect((await PdfContents.of(whole)).base, fingerprintOf(paper));
  });

  test('encrypted, signed and damaged ones are refused', () async {
    final paper = latin1.decode(makePaper());
    Future<void> refused(String s, PdfRefusal why) =>
        expectLater(write(latin1.encode(s)), throwsA(isA<PdfRefused>().having((e) => e.why, 'why', why)));
    await refused(paper.replaceFirst('/Root 1 0 R', '/Root 1 0 R /Encrypt 3 0 R'), PdfRefusal.encrypted);
    await refused(paper.replaceFirst('%%EOF', '% /ByteRange [0 1 2 3]\n%%EOF'), PdfRefusal.signed);
    await refused(paper.substring(0, paper.length - 300), PdfRefusal.damaged);
    await refused(paper.replaceFirst('4 0 obj', '5 0 obj'), PdfRefusal.damaged);
    await refused(paper.replaceFirst('/Count 3', '/Count 4'), PdfRefusal.damaged);
    await refused('%PDF-1.4\nnothing', PdfRefusal.damaged);
  });

  test('without marks it is the paper again', () async {
    final paper = makePaper();
    expect(await write(paper, const []), paper);
  });

  // PDFS=folder: writes marks into every PDF there, and puts the results into PDFS/out for other programs to look at.
  final folder = Platform.environment['PDFS'];
  test('a collection of PDFs', () async {
    final out = Directory('$folder/out')..createSync();
    for (final f in Directory(folder!).listSync().whereType<File>().where((f) => f.path.endsWith('.pdf'))) {
      final name = f.uri.pathSegments.last, bytes = f.readAsBytesSync(), watch = Stopwatch()..start();
      try {
        final whole = await write(bytes);
        final ms = watch.elapsedMilliseconds, pdf = await PdfDocument.openData(whole);
        File('${out.path}/$name').writeAsBytesSync(whole);
        stdout.writeln('$name: ${bytes.length} + ${whole.length - bytes.length}, ${pdf.pages.length} pages, $ms ms');
        await pdf.dispose();
      } on PdfRefused catch (e) {
        stdout.writeln('$name: $e');
      }
    }
  }, skip: folder == null);
}
