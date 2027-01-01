import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/annotation.dart';
import 'package:paperdesk/core/pdf_marks.dart';
import 'package:paperdesk/core/text_layout.dart';

void main() {
  test('every kind survives being saved and read', () {
    final all = <Annotation>[
      const Highlight(
        id: 'h',
        page: 1,
        color: 0x66FFD600,
        lines: [Box(1, 2, 30, 14), Box(1, 16, 9, 28)],
        text: 'words',
      ),
      Ink(
        id: 'i',
        page: 2,
        color: 0xFFD32F2F,
        width: 1.5,
        strokes: [
          [(x: 1, y: 2), (x: 3.25, y: 4)],
          [(x: 9, y: 9)],
        ],
      ),
      const Note(id: 'n', page: 3, color: 0xFFFFC107, at: (x: 5, y: 6), text: 'ä 漢字\nline 2'),
      const TextBox(id: 't', page: 4, color: 0xFF000000, box: Box(0, 0, 50, 20), text: 'over (x)', fontSize: 12),
    ];
    for (final a in all) {
      final json = jsonEncode(a.toJson());
      final back = Annotation.fromJson(a.id, (jsonDecode(json) as Map).cast())!;
      expect(back.runtimeType, a.runtimeType);
      expect(jsonEncode(back.toJson()), json);
    }
  });

  test('an unknown kind from a newer version is skipped, not a crash', () {
    expect(Annotation.fromJson('x', {'k': 'stamp', 'p': 1, 'c': 0}), isNull);
    expect(Annotation.fromJson('x', {}), isNull);
  });

  test('ink is hit on the line, not anywhere in its box', () {
    final a = Ink(
      id: 'i',
      page: 1,
      color: 0,
      width: 2,
      strokes: [
        [(x: 0, y: 0), (x: 100, y: 100)],
      ],
    );
    expect(a.hit((x: 50, y: 52), 3), isTrue);
    expect(a.hit((x: 90, y: 10), 3), isFalse);
  });

  // Two columns of three lines, ten characters each, in reading order, with a space after each line.
  final chars = [
    for (final x0 in [0.0, 200.0])
      for (final y in [100.0, 85.0, 70.0]) ...[
        for (var i = 0; i < 10; i++) Box(x0 + i * 6, y, x0 + i * 6 + 6, y + 10),
        const Box(0, 0, 0, 0),
      ],
  ];

  test('a passage over several lines gives one box per line', () {
    final lines = linesOf(chars, 5, 26);
    expect(lines.map((l) => l.toJson()), [
      [30, 100, 60, 110],
      [0, 85, 60, 95],
      [0, 70, 24, 80],
    ]);
  });

  test('a passage from one column to the next does not join across the gap', () {
    final lines = linesOf(chars, 22, 44);
    expect(lines.map((l) => l.toJson()), [
      [0, 70, 60, 80],
      [200, 100, 260, 110],
    ]);
  });

  test('superscripts stay on their line', () {
    const word = [Box(0, 0, 6, 10), Box(6, 6, 9, 13), Box(9, 0, 15, 10)];
    expect(linesOf(word, 0, 3).map((l) => l.toJson()), [
      [0, 0, 15, 13],
    ]);
  });

  test('nearest character respects reach', () {
    expect(nearestChar(chars, (x: 31, y: 105), 20), 5);
    expect(nearestChar(chars, (x: 206, y: 82), 20), isNotNull);
    expect(nearestChar(chars, (x: 130, y: 90), 20), isNull);
  });

  test('wrapping keeps every character and fits the box', () {
    const text = 'Overlay text that is long enough to wrap\n\nand aVeryLongWordWithoutAnySpacesInItAtAll end';
    final lines = wrapText(text, 12, 90);
    expect(lines.every((l) => textWidth(l, 12) <= 90 - 2 * textMargin + 0.01), isTrue);
    expect(lines.join().replaceAll(' ', ''), text.replaceAll(RegExp(r'\s'), ''));
    expect(lines, contains(''));
  });

  test('a box measured for its text does not wrap it again', () {
    for (final t in ['short', 'two words', 'WWW iii mmm', 'a longer line of text here']) {
      final m = measureText(t, 12, 500);
      expect(wrapText(t, 12, m.width), [t]);
    }
  });

  test('text stays whole on the page wherever it is put', () {
    const long =
        'Long overlay [alpha] (beta) with enough words to wrap across the page and to see that all of it '
        'stays readable. averyveryveryveryveryverylongwordwithoutanyspaces\nSecond line [x+y] café.';
    for (final text in ['ok', long, List.filled(8, long).join(' ')]) {
      for (final x in [-50.0, 0.0, 80.0, 400.0, 600.0, 700.0]) {
        for (final y in [-50.0, 0.0, 300.0, 780.0, 900.0]) {
          final b = placeText(text, 12, x, y, 612, 792);
          expect(b.x >= 0 && b.y >= 0 && b.x + b.width <= 612 && b.y + b.height <= 792, isTrue, reason: '$x $y $b');
          final lines = wrapText(text, 12, b.width);
          expect(lines.length * 12 * lineHeight, lessThanOrEqualTo(b.height));
        }
      }
    }
    // Where there is room it goes exactly where it was wanted.
    final b = placeText('ok', 12, 80, 300, 612, 792);
    expect((b.x, b.y), (80, 300));
  });

  test('a tap between two marked lines takes the highlight, one beside it does not', () {
    const a = Highlight(id: 'h', page: 1, color: 0, lines: [Box(176, 611.6, 212, 618.7), Box(140, 597.5, 226, 606.7)]);
    for (final margin in [0.5, 2.0, 4.0]) {
      expect(a.hit((x: 188, y: 609.2), margin), isTrue);
      expect(a.hit((x: 188, y: 630), margin), isFalse);
      expect(a.hit((x: 240, y: 602), margin), isFalse);
    }
  });

  test('dashes and curly quotes are exported, not turned into question marks', () {
    expect(pdfString('é — “a” (b)'), r'(\351 \227 \223a\224 \(b\))');
    expect(pdfString('漢'), '(?)');
    expect(textWidth('—', 1000), 1000);
  });
}
