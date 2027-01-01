// Two devices change the same note before they hear of each other: nobody's words are lost.
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/annotation.dart';
import 'package:paperdesk/core/records.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/core/text_layout.dart';
import 'package:paperdesk/core/words.dart';
import 'package:paperdesk/ui/page_map.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:sqlite3/sqlite3.dart';

class _Device {
  _Device(this.now) : db = sqlite3.openInMemory() {
    store = Store(db, now: now);
    doc = store.addPdf(name: 'a.pdf', path: 'a.pdf', size: 1, md5: 'x');
  }
  final int Function() now;
  final Database db;
  late Store store;
  late final String doc;

  /// All is in the cloud.
  void sent() => store.markPushed(doc, store.doc(doc)!.editSeq, store.lastClock);

  /// Everything here is as the version before this one left it, and now this one is installed.
  void upgraded() {
    db.execute('UPDATE recs SET seen = NULL; ALTER TABLE docs DROP COLUMN pushed_clock;');
    store = Store(db, now: now);
  }

  /// As its file in the cloud has it.
  List<Rec> get file => [
    for (final r in (jsonDecode(utf8.decode(store.notesFile(doc))) as Map)['records'] as List)
      Rec.fromJson((r as Map).cast()),
  ];
  void hears(_Device other, {bool live = false}) => live
      ? store.mergeLive(doc, [
          for (final r in other.store.recs(other.doc))
            if (r.author == other.store.device && !Meta.isMeta(r.id)) r,
        ])
      : store.merge(doc, store.newer(doc, other.file));

  Annotation? mark(String id) => switch (store.rec(doc, id)) {
    final r? when !r.deleted => Annotation.fromJson(id, r.data!),
    _ => null,
  };
  void write(String id, String words) {
    final old = mark(id);
    final now = old is Note ? old.withText(words) : Note(id: id, page: 1, color: 1, at: (x: 100, y: 100), text: words);
    store.put(doc, id, now.toJson());
  }

  void move(String id) => store.put(doc, id, mark(id)!.moved(5, 5).toJson());
  void delete(String id) => store.put(doc, id, null);

  List<String> get words => [
    for (final r in store.recs(doc))
      if (!r.deleted && !Meta.isMeta(r.id)) r.data!['t']! as String,
  ]..sort();
  String get all => (store.recs(doc)..sort((a, b) => a.id.compareTo(b.id)))
      .where((r) => !Meta.isMeta(r.id))
      .map((r) => '${r.toJson()..remove('s')}')
      .join('\n');
}

class _Page extends Fake implements PdfPage {
  _Page(double wide, double high, this.rotation)
    : width = rotation.index.isOdd ? high : wide,
      height = rotation.index.isOdd ? wide : high;
  @override
  final double width, height;
  @override
  final PdfPageRotation rotation;
}

void main() {
  late List<_Device> devices;
  late _Device a, b, c;
  setUp(() {
    var t = 1700000000000;
    devices = [for (var i = 0; i < 3; i++) _Device(() => t += 1000)];
    [a, b, c] = devices;
  });
  tearDown(() {
    for (final d in devices) {
      d.store.close();
    }
  });
  void meet({int rounds = 3}) {
    for (var i = 0; i < rounds; i++) {
      for (final d in devices) {
        for (final o in devices) {
          if (d != o) d.hears(o);
        }
      }
    }
    expect(a.all, b.all);
    expect(a.all, c.all);
  }

  void both(String what, void Function(_Device first, _Device second) then) {
    test(what, () => then(a, b));
    test('$what, the other way round', () => then(b, a));
  }

  both('both write other words: the note has both', (first, second) {
    a.write('n', 'old');
    meet();
    first.write('n', 'one');
    second.write('n', 'two');
    meet();
    expect(a.words, ['two\n\none'], reason: 'the newer ones first');
    meet();
    expect(a.words, ['two\n\none'], reason: 'it stays at that');
    c.write('n', 'one and two');
    meet();
    expect(a.words, ['one and two'], reason: 'and can be put in order');
  });

  for (final live in [false, true]) {
    both('the one with the lost words is the only one to hear of it${live ? ', over the line' : ''}', (first, second) {
      a.write('n', 'old');
      meet();
      first.write('n', 'one');
      second.write('n', 'two');
      first.hears(second, live: live);
      expect(first.words, ['two\n\none']);
      c.hears(first);
      c.hears(second);
      expect(c.words, ['two\n\none']);
    });
  }

  test('words that were heard of only as the older ones, and whose writer is gone for good', () {
    a.write('n', 'old');
    meet();
    b.write('n', 'one');
    a.write('n', 'two');
    a.hears(b, live: true); // and never again
    c.hears(a);
    expect(c.words, ['two\n\none']);
  });

  test('what was seen is replaced', () {
    a.write('n', 'one');
    b.hears(a);
    b.write('n', 'two');
    c.hears(b); // has never seen "one"
    c.write('n', 'three');
    c.move('n');
    a.hears(c);
    expect(a.words, ['three']);
    a.write('n', 'four');
    meet();
    expect(a.words, ['four']);
  });

  both('one writes, the other one moves: new words at the new place', (first, second) {
    a.write('n', 'old');
    meet();
    first.write('n', 'new');
    second.move('n');
    meet();
    expect(a.words, ['new']);
    meet();
    final x = (a.mark('n')! as Note).at.x;
    expect(x, 105, reason: 'moved after the words were written');
  });

  test('moved before the other one wrote: the place of the newer version, and no old words', () {
    a.write('n', 'old');
    meet();
    a.move('n');
    b.write('n', 'new');
    meet();
    expect(a.words, ['new']);
  });

  both('one writes, the other one deletes: the words stay', (first, second) {
    a.write('n', 'old');
    meet();
    first.write('n', 'new');
    second.delete('n');
    meet();
    expect(a.words, ['new']);
  });

  both('one deletes, the other one moves: it stays deleted', (first, second) {
    a.write('n', 'old');
    meet();
    first.delete('n');
    second.move('n');
    meet();
    expect(a.words, isEmpty);
  });

  test('what was put together is changed here while the lost words are moved there', () {
    a.write('n', 'old');
    meet();
    a.write('n', 'red');
    b.write('n', 'blue');
    c.hears(a);
    c.hears(b);
    expect(c.words, ['blue\n\nred']);
    c.write('n', 'blue, and red with several more sentences');
    a.move('n'); // knows nothing of all that
    c.hears(a);
    expect(c.words, ['blue, and red with several more sentences']);
    meet();
    expect(a.words, ['blue, and red with several more sentences']);
  });

  test('what was put together and then deleted does not come back with an old file', () {
    a.write('n', 'old');
    meet();
    a.write('n', 'one');
    b.write('n', 'two');
    final late = a.file;
    meet();
    c.delete('n');
    meet();
    b.store.merge(b.doc, b.store.newer(b.doc, late));
    meet();
    expect(b.words, isEmpty);
  });

  test('a device that comes late, and reads files one after the other that are behind, brings nothing old back', () {
    a.write('n', 'old');
    a.hears(b);
    b.hears(a);
    a.write('n', 'one');
    b.write('n', 'two');
    final behind = [...a.file, ...b.file];
    a.hears(b);
    a.write('n', 'put in order');
    c.store.merge(c.doc, behind);
    meet();
    expect(c.words, ['put in order']);
  });

  test('the lost words are added to before the other device is heard of', () {
    a.write('n', 'old');
    meet();
    a.write('n', 'red');
    b.write('n', 'blue');
    b.hears(a);
    expect(b.words, ['blue\n\nred']);
    a.write('n', 'red and green');
    meet();
    expect(a.words, ['red and green\n\nblue\n\nred']);
  });

  both('a passage counts as there only if all of it is: no number or "not" is lost', (first, second) {
    a.write('n', 'old');
    meet();
    first.write('n', '5 mg\n\nThe same');
    second.write('n', '0.5 mg\n\n The  same ');
    meet();
    expect(a.words, ['0.5 mg\n\n The  same \n\n5 mg']);
  });

  test('a word within another word is not there yet', () {
    a.write('n', 'old');
    meet();
    a.write('n', 'red');
    b.write('n', 'reddish');
    meet();
    expect(a.words, ['reddish\n\nred']);
  });

  test('two paragraphs, of which each device changes one', () {
    a.write('n', 'First\n\nSecond');
    meet();
    a.write('n', 'First, more\n\nSecond');
    b.write('n', 'First\n\nSecond, more');
    meet();
    expect(a.words, ['First\n\nSecond, more\n\nFirst, more\n\nSecond']);
  });

  test('what is saved from an open window does not double what has come meanwhile', () {
    expect(
      bothWords('One\n\nTwo\n\nThree', 'There\n\nOne\n\nTwo', known: 'One\n\nTwo'),
      'One\n\nTwo\n\nThree\n\nThere',
    );
    expect(
      bothWords('One, better', 'There\n\nOne', known: 'One'),
      'One, better\n\nThere',
      reason: 'replaced on purpose',
    );
    expect(bothWords('One', 'Two\n\n\n\nThree'), 'One\n\nTwo\n\nThree');
    expect(bothWords('One\n\n', ' One'), 'One\n\n', reason: 'left as it is');
  });

  test('a text on the page is measured anew where the page is known', () {
    TextBox box(String text) =>
        TextBox(id: 't', page: 1, color: 1, box: const Box(500, 20, 580, 50), text: text, fontSize: 12);
    a.store.put(a.doc, 't', box('old').toJson());
    meet();
    a.store.put(a.doc, 't', box('a much longer explanation than that, with many words in it').toJson());
    b.store.put(b.doc, 't', box('two').toJson());
    meet();
    final now = a.mark('t')! as TextBox;
    expect((now.text.length, now.measured), (63, false));
    expect(now.box.toJson(), box('').box.toJson());
    expect(now.recoloured(2).measured, isFalse);
    final there = measured(now, 600, 800, 0);
    expect((there.measured, there.toJson().containsKey('u')), (true, false));
    expect(there.box.r, lessThanOrEqualTo(600));
    expect(there.box.b, greaterThanOrEqualTo(0));
    expect(there.box.height, greaterThan(4 * 12 * 1.2));
  });

  for (var turns = 0; turns < 4; turns++) {
    test('measured for the PDF it is as on the screen, turned $turns times', () {
      final page = _Page(600, 800, PdfPageRotation.values[turns]), map = PageMap.points(page), r = Random(turns);
      for (var n = 0; n < 50; n++) {
        final l = r.nextDouble() * 590, b = r.nextDouble() * 790;
        final text = [for (var i = 0; i <= r.nextInt(30); i++) 'word' * (1 + r.nextInt(4))].join(' ');
        final a = TextBox(id: 't', page: 1, color: 1, box: Box(l, b, l + 9, b + 9), text: text, fontSize: 12);
        expect(measured(a, 600, 800, turns).box.toJson(), [
          for (final v in map.boxFor(map.viewRect(a.box).topLeft, text, 12).toJson()) closeTo(v, 0.02),
        ]);
      }
    });
  }

  group('a device with an earlier version, which does not say what it knew,', () {
    Rec old(Rec r, Map<String, Object?>? data) {
      // Its clock is later than all it has heard of.
      final clock = b.store.put(b.doc, 'x', null).clock;
      return Rec(r.id, clock, data);
    }

    test('changed what it had got', () {
      a
        ..write('n', 'one')
        ..sent();
      final r = a.store.rec(a.doc, 'n')!;
      a.store.merge(a.doc, [
        old(r, {...r.data!, 't': 'two'}),
      ]);
      expect(a.words, ['two']);
      a.delete('n');
      a.store.merge(a.doc, a.store.newer(a.doc, [r]));
      expect(a.words, isEmpty, reason: 'and the one before stays away');
    });

    for (final gone in [false, true]) {
      test('cannot have known what has not been sent: ${gone ? 'deleted' : 'changed'}', () {
        a.write('n', 'old');
        final before = a.store.rec(a.doc, 'n')!;
        a
          ..sent()
          ..write('n', 'new words');
        a.store.merge(a.doc, [
          old(before, gone ? null : {...before.data!, 't': 'other words'}),
        ]);
        expect(a.words, [gone ? 'new words' : 'other words\n\nnew words']);
        expect(a.store.doc(a.doc)!.editSeq, greaterThan(2), reason: 'and is sent');
      });
    }
  });

  group('after the update', () {
    test('a note that was deleted elsewhere before it stays away, and one never sent is kept', () {
      a
        ..write('sent', 'one')
        ..write('m', 'two')
        ..sent();
      b.hears(a);
      b
        ..delete('sent')
        ..upgraded();
      a
        ..upgraded()
        ..hears(b);
      expect(a.words, ['two']);
      a.write('mine', 'never sent');
      a.store.merge(a.doc, [Rec('mine', b.store.put(b.doc, 'x', null).clock, null)]);
      expect(a.words, ['never sent', 'two'], reason: 'nobody can have known it');
    });

    for (final what in ['deleted', 'replaced', 'moved']) {
      test('words corrected before it do not come back when the correction is $what after it', () {
        a
          ..write('n', 'First')
          ..sent();
        b.hears(a);
        b
          ..write('n', 'Corrected')
          ..sent()
          ..upgraded();
        a.upgraded();
        switch (what) {
          case 'deleted':
            b.delete('n');
          case 'replaced':
            b.write('n', 'Again');
          case _:
            b.move('n');
        }
        final now = [if (what != 'deleted') what == 'moved' ? 'Corrected' : 'Again'];
        c.hears(a);
        c.hears(b);
        meet();
        expect(a.words, now);
        a.store.merge(a.doc, a.store.newer(a.doc, c.file));
        expect(a.words, now);
      });
    }

    both('notes from before it, changed on two devices after it, have both words', (first, second) {
      a
        ..write('n', 'old')
        ..sent();
      meet();
      for (final d in devices) {
        d.upgraded();
      }
      first.write('n', 'one');
      second.write('n', 'two');
      meet();
      expect(a.words, ['two\n\none']);
    });

    test('over the line also an older note is offered', () {
      a
        ..write('n', 'one')
        ..store.put(a.doc, 'h', const Highlight(id: 'h', page: 1, color: 1, lines: [Box(1, 1, 2, 2)]).toJson())
        ..upgraded();
      expect(a.store.wordClocks(a.doc).map((w) => w.id), ['n']);
    });
  });

  test('hearing of an older version again is no change of the note', () {
    a.write('n', 'one');
    b.hears(a);
    final old = a.file;
    b.write('n', 'two');
    final n = b.store.revision(b.doc);
    b.store.mergeLive(b.doc, old);
    expect(b.words, ['two']);
    expect(b.store.revision(b.doc), n, reason: 'so that it can still be undone');
  });

  for (var seed = 0; seed < 40; seed++) {
    test('whatever three devices write, every word that nobody has replaced is there in the end, $seed', () {
      final r = Random(seed);
      // The words that nobody has changed or deleted while they were on that screen.
      final alive = <String>{};
      List<String> seen(_Device d, String id) => (d.mark(id)! as Note).text.split('\n\n');
      for (var n = 0; n < 60; n++) {
        final d = devices[r.nextInt(3)];
        final on = [
          for (final x in d.store.recs(d.doc))
            if (!x.deleted && !Meta.isMeta(x.id)) x.id,
        ];
        switch (r.nextInt(7)) {
          case 0:
            d.write('n$n', 'w$n');
            alive.add('w$n');
          case 1 || 2 when on.isNotEmpty:
            final id = on[r.nextInt(on.length)];
            alive.removeAll(seen(d, id));
            d.write(id, 'w$n');
            alive.add('w$n');
          case 3 when on.isNotEmpty:
            d.move(on[r.nextInt(on.length)]);
          case 4 when on.isNotEmpty && r.nextBool():
            final id = on[r.nextInt(on.length)];
            alive.removeAll(seen(d, id));
            d.delete(id);
          case _:
            final o = devices[r.nextInt(3)];
            if (o != d) d.hears(o, live: r.nextBool());
        }
      }
      meet(rounds: 4);
      final words = a.words.expand((w) => w.split('\n\n')).toList();
      expect(words.toSet(), containsAll(alive));
    });
  }
}
