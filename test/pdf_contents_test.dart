import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/annotation.dart';
import 'package:paperdesk/core/fingerprint.dart';
import 'package:paperdesk/core/pdf_contents.dart';
import 'package:paperdesk/core/pdf_export.dart';
import 'package:pdfrx/pdfrx.dart';

import '../tool/marked_pdf.dart';

/// PDFs with Paperdesk's marks in them: what the app recognises, and what it does not take for one.
void main() {
  const one = '0123456789abcdef0123456789abcdef', two = 'fedcba9876543210fedcba9876543210';
  const clock = '1800000000000-000001-tablet';
  final marks = [
    (
      one,
      clock,
      {
        'k': 'ink',
        'p': 1,
        'c': 0xFFD32F2F,
        'w': 3.0,
        's': [
          [100, 500, 300, 520],
        ],
      },
    ),
    (
      two,
      clock,
      {
        'k': 'note',
        'p': 2,
        'c': 0xFFFFC107,
        'a': [200, 300],
        't': 'Look',
      },
    ),
  ];
  final paper = makePaper();

  test('a file as Paperdesk will write it: the paper in it and the marks', () async {
    final it = await PdfContents.of(withMarks(paper, marks));
    expect(it.base, fingerprintOf(paper));
    expect(it.marks, {one: clock, two: clock});
    expect(it.unsure, isFalse);
  });

  test('a paper without marks', () async {
    final it = await PdfContents.of(paper);
    expect((it.whole, it.base, it.unsure), (fingerprintOf(paper), null, false));
    expect(it.marks, isEmpty);
  });

  for (final kind in ['other-digest', 'other-length', 'other-format', 'no-list', 'added', 'plain']) {
    test('$kind: nothing is taken out, but the marks in it are known', () async {
      final it = await PdfContents.of(withMarks(paper, marks, kind: kind));
      expect(it.base, isNull);
      expect(it.marks.keys, unorderedEquals([one, two]));
    });
  }

  test('marks of which not even the IDs can be read', () async {
    final it = await PdfContents.of(withMarks(paper, [('strange', clock, marks.first.$3)], kind: 'no-list'));
    expect((it.base, it.unsure), (null, true));
    expect(it.marks, isEmpty);
  });

  test('a file cut off or damaged anywhere is never taken for a good one', () async {
    final good = withMarks(paper, marks);
    for (final cut in [2, 10, 60, 200, 400]) {
      expect((await PdfContents.of(Uint8List.sublistView(good, 0, good.length - cut))).base, isNull, reason: '$cut');
    }
    for (var at = 9; at < paper.length; at += 97) {
      final bad = Uint8List.fromList(good)..[at] ^= 1;
      expect((await PdfContents.of(bad)).base, isNull, reason: 'byte $at');
    }
  });

  test('IDs written in the other ways that PDF allows', () async {
    String hex(List<int> b) => [for (final c in b) c.toRadixString(16).padLeft(2, '0')].join().toUpperCase();
    for (final name in [
      '<${hex(ascii.encode(one))}>',
      '<FEFF${hex([
        for (final c in ascii.encode(one)) ...[0, c],
      ])}>',
      '($one)',
    ]) {
      final it = await PdfContents.of(ascii.encode('%PDF-1.4\n5 0 obj\n<</Type/Annot/NM $name/F 4>>\nendobj\n'));
      expect(it.marks.keys, [one], reason: name);
    }
  });

  test('packed away by another program that saved the file anew', () async {
    // Made with PyMuPDF from withMarks(...): objects in packed streams, unused ones thrown away.
    final it = await PdfContents.of(File('test/pdfs/resaved.pdf').readAsBytesSync());
    expect(it.base, isNull);
    expect(it.marks.keys, unorderedEquals([one, two]));
  });

  test('a copy exported by the app', () async {
    final tmp = Directory.systemTemp.createTempSync('paperdesk_contents');
    addTearDown(() => tmp.deleteSync(recursive: true));
    TestWidgetsFlutterBinding.ensureInitialized();
    Pdfrx.cacheDirectoryPath = tmp.path;
    await pdfrxFlutterInitialize();
    final source = '${tmp.path}/a.pdf', target = '${tmp.path}/b.pdf';
    File(source).writeAsBytesSync(paper);
    await exportPdf(
      source: source,
      target: target,
      annotations: [for (final (id, _, m) in marks) Annotation.fromJson(id, m)!],
    );
    expect((await PdfContents.read(target)).marks.keys, unorderedEquals([one, two]));
    // And a file with marks is one that PDF programs open.
    File(target).writeAsBytesSync(withMarks(paper, marks));
    final doc = await PdfDocument.openFile(target);
    expect(doc.pages.length, 3);
    await doc.dispose();
  });
}
