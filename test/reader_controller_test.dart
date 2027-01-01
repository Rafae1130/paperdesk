import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/annotation.dart';
import 'package:paperdesk/core/records.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/ui/reader_controller.dart';
import 'package:sqlite3/sqlite3.dart';

/// The reader shows an edit without reading the paper's marks again. It must always look as if it had.
void main() {
  late Store store;
  late String doc;

  setUp(() {
    store = Store(sqlite3.openInMemory());
    doc = store.addPdf(name: 'a.pdf', path: 'a.pdf', size: 1, md5: 'x');
  });
  tearDown(() => store.close());

  Annotation mark(Random r, int n) {
    final id = 'm$n', page = 1 + r.nextInt(2), at = (x: r.nextDouble() * 500, y: r.nextDouble() * 700);
    final box = Box(at.x, at.y, at.x + 40, at.y + 12);
    return switch (r.nextInt(4)) {
      0 => Highlight(id: id, page: page, color: 0x66FFD600, lines: [box], text: 'words'),
      1 => Note(id: id, page: page, color: Note.colour, at: at, text: 'note'),
      2 => TextBox(id: id, page: page, color: 0xFF000000, text: 'text', fontSize: 12, box: box),
      _ => Ink(
        id: id,
        page: page,
        color: 0xFFD32F2F,
        width: 1.5,
        strokes: [
          [at, (x: at.x + 9, y: at.y)],
        ],
      ),
    };
  }

  String seen(ReaderController c) =>
      [for (var p = 1; p <= 2; p++) '$p: ${c.onPage(p).map((a) => '${a.id} ${a.toJson()}').join(' ')}'].join('\n');

  for (var seed = 0; seed < 20; seed++) {
    test('edits show as after reading everything anew, $seed', () async {
      final r = Random(seed), reader = ReaderController(store, doc);
      addTearDown(reader.dispose);
      for (var n = 0; n < 60; n++) {
        final all = reader.all, one = all.isEmpty ? null : all[r.nextInt(all.length)];
        switch (r.nextInt(8)) {
          case 0 || 1 || 2:
            reader.add(mark(r, n));
          case 3 when one != null:
            reader.remove([one]);
          case 4 when one != null:
            reader
              ..select(one)
              ..pickColour(ReaderController.inkColours[r.nextInt(5)]);
          case 5:
            reader.undo();
          case 6:
            reader.redo();
          case 7:
            // From another device; the reader hears of it a moment later, or with its own next edit.
            // Its marks can be older than what is here, and it can change or delete what was made here.
            // No two records of a device have the same clock.
            final times = [
              for (var i = 0; i < 3; i++) store.put(doc, 'x', null).clock.replaceFirst(store.device, 'other'),
            ];
            store.merge(doc, [
              for (var i = 0; i < 1 + r.nextInt(3); i++)
                switch (r.nextInt(4)) {
                  0 when one != null => Rec(one.id, times[i], null),
                  1 when one != null => Rec(one.id, times[i], mark(r, 0).toJson()),
                  2 => Rec('old$n-$i', '0000000000${100 + n}-00000$i-other', mark(r, 0).toJson()),
                  _ => Rec('new$n-$i', times[i], mark(r, 0).toJson()),
                },
            ]);
            if (r.nextBool()) await Future<void>.delayed(Duration.zero);
        }
        if (n % 7 == 0) await Future<void>.delayed(Duration.zero);
      }
      await Future<void>.delayed(Duration.zero);
      final fresh = ReaderController(store, doc);
      addTearDown(fresh.dispose);
      expect(seen(reader), seen(fresh));
    });
  }

  test('marks that are in the PDF itself are not drawn again, whatever becomes of them', () async {
    Ink ink(String id) => Ink(
      id: id,
      page: 1,
      color: 0xFF000000,
      width: 1,
      strokes: const [
        [(x: 1, y: 1), (x: 9, y: 9)],
      ],
    );
    for (final id in ['old', 'mine']) {
      store.put(doc, id, ink(id).toJson());
    }
    final reader = ReaderController(store, doc);
    addTearDown(reader.dispose);
    expect(reader.all.length, 2);
    reader.printed = {'old', 'late'};
    expect(reader.all.map((a) => a.id), ['mine']);
    expect(reader.markAt(1, (x: 5, y: 5), 1)!.id, 'mine');
    // The other devices go on writing.
    store.merge(doc, [
      Rec('late', '9000000000000-000001-other', ink('late').toJson()),
      Rec('old', '9000000000000-000002-other', ink('old').recoloured(0xFF112233).toJson()),
      Rec('new', '9000000000000-000003-other', ink('new').toJson()),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(reader.all.map((a) => a.id), ['mine', 'new']);
  });

  test('a stroke shows at once, and the page not touched keeps its list', () {
    final reader = ReaderController(store, doc);
    addTearDown(reader.dispose);
    Ink ink(String id, int page) => Ink(
      id: id,
      page: page,
      color: 0xFF000000,
      width: 1,
      strokes: const [
        [(x: 1, y: 1)],
      ],
    );
    reader
      ..add(ink('a', 1))
      ..add(ink('b', 2));
    final first = reader.onPage(1), second = reader.onPage(2), stroke = ink('c', 2);
    reader.add(stroke);
    expect(identical(reader.onPage(1), first), isTrue);
    expect(identical(reader.onPage(2), second), isFalse);
    expect(identical(reader.onPage(2).last, stroke), isTrue);
  });
}
