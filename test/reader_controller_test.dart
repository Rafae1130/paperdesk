import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/annotation.dart';
import 'package:paperdesk/core/records.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/ui/page_map.dart';
import 'package:paperdesk/ui/reader_controller.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:sqlite3/sqlite3.dart';

class _Page extends Fake implements PdfPage {
  @override
  double get width => 600;
  @override
  double get height => 800;
  @override
  PdfPageRotation get rotation => PdfPageRotation.none;
}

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

  test('a tool pressed again puts its colours away, any other begins with them', () {
    final reader = ReaderController(store, doc);
    addTearDown(reader.dispose);
    for (final tool in [Tool.highlight, Tool.pen, Tool.text]) {
      reader.press(tool);
      expect((reader.tool, reader.folded), (tool, false));
      reader.press(tool);
      expect((reader.tool, reader.folded), (tool, true));
      reader.press(tool);
      expect((reader.tool, reader.folded), (tool, false));
      reader.press(tool); // left so for the next one
    }
    for (final tool in [Tool.note, Tool.eraser, Tool.browse]) {
      for (var i = 0; i < 3; i++) {
        reader.press(tool);
        expect((reader.tool, reader.folded), (tool, false), reason: 'there is nothing to put away');
      }
    }
    // A question in between changes nothing of it.
    reader
      ..press(Tool.pen)
      ..press(Tool.pen)
      ..tool = Tool.askWords;
    expect(reader.folded, isFalse);
    reader.stopAsking();
    expect((reader.tool, reader.folded), (Tool.pen, true));
    // With a mark selected the bar is about that mark, and a press on the tool is only back to the tool.
    final a = mark(Random(1), 1);
    reader
      ..add(a)
      ..select(a)
      ..press(Tool.pen);
    expect((reader.selected, reader.folded), (null, false));
  });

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

  test('undo and redo leave alone what another device has made of a mark since', () async {
    final reader = ReaderController(store, doc);
    addTearDown(reader.dispose);
    var kept = 0;
    reader.onKept = () => kept++;
    Note note(String text) => Note(id: 'n', page: 1, color: 1, at: (x: 10, y: 10), text: text);
    String? words() => store.rec(doc, 'n')?.data?['t'] as String?;
    var n = 0;
    void there(Map<String, Object?>? data) => store.merge(doc, [
      Rec('n', '900000000000${n++}-000001-other', data, seen: {store.device: '99'}),
    ]);

    reader.add(note('here'));
    there(note('here, and much more from there').toJson());
    reader.undo();
    expect((words(), kept), ('here, and much more from there', 1));
    expect((reader.canUndo, reader.canRedo), (false, false));

    reader.update(note('changed'));
    reader.undo();
    expect((words(), kept), ('here, and much more from there', 1));
    there(note('once more').toJson());
    reader.redo();
    expect((words(), kept), ('once more', 2));

    // Also if it looks the same again.
    reader.update(note('mine'));
    there(note('theirs').toJson());
    there(note('mine').toJson());
    reader.undo();
    expect((words(), kept), ('mine', 3));

    // Of several marks at once, those that are free.
    reader.add(const Note(id: 'm', page: 1, color: 1, at: (x: 10, y: 10), text: 'x'));
    reader.remove([reader.current(note(''))!, const Note(id: 'm', page: 1, color: 1, at: (x: 10, y: 10), text: 'x')]);
    there(note('back again').toJson());
    reader.undo();
    expect((words(), store.rec(doc, 'm')!.data!['t'], kept), ('back again', 'x', 4));
    reader.redo();
    expect((words(), store.rec(doc, 'm')!.deleted, kept), ('back again', true, 4));
  });

  test('the eraser leaves what another device has changed since it went over it', () {
    final reader = ReaderController(store, doc);
    addTearDown(reader.dispose);
    Note note(String id, [String text = 'old']) => Note(id: id, page: 1, color: 1, at: (x: 10, y: 10), text: text);
    reader
      ..add(note('a'))
      ..add(note('b'));
    var kept = 0;
    reader.onKept = () => kept++;
    final gone = reader.onPage(1);
    store.merge(doc, [
      Rec('a', '9000000000000-000001-other', note('a', 'much more').toJson(), seen: {store.device: '99'}),
    ]);
    reader.erase(gone);
    expect((reader.all.map((a) => '${a.id} ${(a as Note).text}').join(), kept), ('a much more', 1));
  });

  test('a text with words from two devices is measured as soon as the page is known', () async {
    final reader = ReaderController(store, doc);
    addTearDown(reader.dispose);
    const text = TextBox(
      id: 't',
      page: 1,
      color: 1,
      box: Box(500, 20, 510, 30),
      text: 'many words in it',
      fontSize: 12,
    );
    store.put(doc, 't', {...text.toJson(), 'u': true});
    store.put(doc, 'u', {...text.toJson(), 'u': true});
    await pumpEventQueue();
    expect(reader.onPage(1).map((a) => a.bounds.r), [510, 510]);
    reader.mapOf = (_) => PageMap.points(_Page());
    expect(reader.all.map((a) => a.bounds.r), everyElement(allOf(greaterThan(510), lessThanOrEqualTo(600))));
    expect(identical(reader.onPage(1), reader.onPage(1)), isTrue);
    expect(identical(reader.current(text), reader.onPage(1).first), isTrue, reason: 'it is moved from where it shows');
    store.put(doc, 't', {...text.toJson(), 't': 'many more words in it', 'u': true}); // and nobody was told yet
    expect((reader.current(text)! as TextBox).measured, isTrue);
    store.put(doc, 't', null);
    await pumpEventQueue();
    expect(reader.onPage(1).map((a) => a.id), ['u'], reason: 'the deleted one is not measured back');
    final shown = reader.onPage(1).single as TextBox;
    reader.update(shown.recoloured(2));
    expect(store.rec(doc, 'u')!.data!.containsKey('u'), isFalse);
    reader.undo();
    expect((reader.onPage(1).single as TextBox).box.toJson(), shown.box.toJson());
  });

  test('a new colour keeps the words that have just come', () {
    final reader = ReaderController(store, doc);
    addTearDown(reader.dispose);
    const note = Note(id: 'n', page: 1, color: 1, at: (x: 10, y: 10), text: 'old');
    reader
      ..add(note)
      ..select(note);
    store.merge(doc, [
      Rec('n', '9000000000000-000001-other', note.withText('new').toJson(), seen: {store.device: '99'}),
    ]); // and nobody was told yet
    reader.pickColour(ReaderController.inkColours[2]);
    expect(store.rec(doc, 'n')!.data, {...note.withText('new').toJson(), 'c': ReaderController.inkColours[2]});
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
