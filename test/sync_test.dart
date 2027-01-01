import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/remote.dart';

import 'fake_remote.dart';
import 'sync_support.dart';

void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('paperdesk_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a paper and its notes reach a second device', () async {
    final cloud = FakeCloud();
    final a = Device('a', cloud), b = Device('b', cloud);
    final id = a.add('paper.pdf');
    a.store.put(id, 'h1', {'k': 'highlight'});
    await a.engine.sync();
    await b.engine.sync();

    final remoteId = a.store.doc(id)!.remoteId!;
    expect(b.visible(), a.visible());
    expect(a.store.doc(id)!.pending, isFalse);

    final path = await b.engine.fetchPdf(b.idOf(remoteId), tmp.path);
    expect(File(path).readAsStringSync(), File(a.store.doc(id)!.path!).readAsStringSync());
    expect(File('$path.part').existsSync(), isFalse);
  });

  test('offline edits on two devices both survive', () async {
    final cloud = FakeCloud();
    final a = Device('a', cloud), b = Device('b', cloud);
    final id = a.add('paper.pdf');
    await a.engine.sync();
    await b.engine.sync();
    final onB = b.idOf(a.store.doc(id)!.remoteId!);

    a.store.put(id, 'from-a', {'t': 'A'});
    b.store.put(onB, 'from-b', {'t': 'B'});
    await Future.wait([a.engine.sync(), b.engine.sync()]);
    await a.engine.sync();
    await b.engine.sync();

    expect(a.store.recs(id).map((r) => r.id), containsAll(['from-a', 'from-b']));
    expect(b.visible(), a.visible());
  });

  test('an edit made after seeing another one wins, even with a slow clock', () async {
    final cloud = FakeCloud();
    final a = Device('a', cloud), slow = Device('b', cloud, skewMs: -3600000);
    final id = a.add('paper.pdf');
    a.store.put(id, 'n', {'t': 'first'});
    await a.engine.sync();
    await slow.engine.sync();
    slow.store.put(slow.idOf(a.store.doc(id)!.remoteId!), 'n', {'t': 'second'});
    await slow.engine.sync();
    await a.engine.sync();
    expect(a.store.rec(id, 'n')!.data, {'t': 'second'});
  });

  test('a lost reply does not create a second copy', () async {
    final cloud = FakeCloud();
    // Seeds are tried until the PDF upload itself was hit, so the test cannot pass without the fault.
    var hit = false;
    for (var seed = 0; seed < 200 && !hit; seed++) {
      final c = FakeCloud();
      final d = Device('lost$seed', c, faults: Random(seed));
      d.add('paper.pdf');
      d.remote.faultRate = 0.5;
      try {
        await d.engine.sync();
      } on RemoteUnavailable {
        hit = c.count(RemoteKind.pdf) == 1 && d.store.docs().single.uploaded == false;
      }
      d.remote.faultRate = 0;
      d.crash();
      await d.engine.sync();
      expect(c.count(RemoteKind.pdf), 1);
      expect(d.store.docs(), hasLength(1));
    }
    expect(hit, isTrue);
    expect(cloud.count(RemoteKind.pdf), 0);
  });

  test('an edit made during an upload is sent too', () async {
    final cloud = FakeCloud();
    final a = Device('a', cloud), b = Device('b', cloud);
    final id = a.add('paper.pdf');
    a.store.put(id, 'n1', {'t': '1'});
    final running = a.engine.sync();
    for (var i = 2; i < 12; i++) {
      await Future<void>.delayed(Duration.zero);
      a.store.put(id, 'n$i', {'t': '$i'});
      a.engine.sync().ignore();
    }
    await running;
    expect(a.store.doc(id)!.pending, isFalse);
    await b.engine.sync();
    expect(b.visible(), a.visible());
  });

  test('an expired change list falls back to a full listing and keeps unsent edits', () async {
    final cloud = FakeCloud();
    final a = Device('a', cloud), b = Device('b', cloud);
    final id = a.add('one.pdf');
    await a.engine.sync();
    await b.engine.sync();
    final remoteId = a.store.doc(id)!.remoteId!;
    b.store.put(b.idOf(remoteId), 'unsent', {'t': 'x'});
    a.add('two.pdf');
    a.store.put(id, 'n', {'t': 'y'});
    await a.engine.sync();
    cloud.oldestToken = cloud.logLength;
    await b.engine.sync();
    await a.engine.sync();
    expect(b.store.docs(), hasLength(2));
    expect(b.store.rec(b.idOf(remoteId), 'unsent')!.data, {'t': 'x'});
    expect(b.visible(), a.visible());
  });

  test('a PDF deleted for good in Drive stays on the device', () async {
    final cloud = FakeCloud();
    final a = Device('a', cloud);
    final id = a.add('paper.pdf');
    a.store.put(id, 'n', {'t': 'x'});
    await a.engine.sync();
    cloud.deleteForever(a.store.doc(id)!.remoteId!);
    a.store.put(id, 'n2', {'t': 'y'});
    await a.engine.sync();
    final d = a.store.doc(id)!;
    expect(d.remoteGone, isTrue);
    expect(File(d.path!).existsSync(), isTrue);
    expect(a.store.recs(id), hasLength(2));
  });

  test('notes that did not change are not read again', () async {
    final cloud = FakeCloud();
    final a = Device('a', cloud), b = Device('b', cloud);
    final id = a.add('paper.pdf');
    for (var i = 0; i < 130; i++) {
      a.store.put(id, 'n$i', {'t': 'x'}); // more than one portion
    }
    await a.engine.sync();
    await b.engine.sync();
    expect(cloud.notesRead, 1);
    expect(b.visible(), a.visible());
    // Its own file, and one that Drive only counted up.
    a.store.put(id, 'n0', {'t': 'y'});
    await a.engine.sync();
    await a.engine.sync();
    expect(cloud.notesRead, 1);
    await b.engine.sync();
    cloud.restless();
    await a.engine.sync();
    await b.engine.sync();
    expect(cloud.notesRead, 2);
    expect(b.visible(), a.visible());
  });

  test('a file for finding each other that cannot be read does not hold up the marks', () async {
    final cloud = FakeCloud(), a = Device('a', cloud), b = Device('b', cloud);
    var heard = 0;
    b.engine.onLive = (_) => heard++;
    await a.remote.createLive('live', 'a', [1]);
    b.remote.refused = RemoteKind.live;
    final id = a.add('paper.pdf');
    a.store.put(id, 'n', {'k': 'x'});
    await a.engine.sync();
    await b.engine.sync();
    expect(heard, 0);
    expect(b.store.docs(), hasLength(1));
    expect(b.store.recs(b.store.docs().single.id).map((r) => r.id), contains('n'));
  });

  for (final waiting in [false, true]) {
    test('after the update a note deleted elsewhere stays away${waiting ? ', though edits wait here' : ''}', () async {
      final cloud = FakeCloud(), a = Device('a', cloud), b = Device('b', cloud);
      Map<String, Object?> note(String text) => {'k': 'note', 'p': 1, 'c': 1, 't': text};
      final id = a.add('paper.pdf');
      a.store
        ..put(id, 'old', note('old'))
        ..put(id, 'other', note('other'));
      await a.engine.sync();
      await b.engine.sync();
      final onB = b.store.docs().single.id;
      b.store
        ..put(onB, 'old', null)
        ..put(onB, 'other', note('corrected'));
      b.upgraded();
      await b.engine.sync();
      if (waiting) {
        a.store
          ..put(id, 'new', note('a'))
          ..put(id, 'new', note('ab'))
          ..put(id, 'new', note('abc'));
      }
      a.upgraded();
      expect(a.store.knowsSent(id), !waiting);
      // The other device is on the line before Drive has been asked. A stroke need not wait.
      final stroke = b.store.put(onB, 'stroke', {'k': 'ink'});
      a.store.mergeLive(id, [?b.store.rec(onB, 'old'), ?b.store.rec(onB, 'other'), stroke]);
      expect(a.store.rec(id, 'stroke'), isNotNull);
      expect(a.store.rec(id, 'old')!.deleted, !waiting);
      await a.engine.sync();
      await b.engine.sync();
      await a.engine.sync();
      expect(a.store.knowsSent(id), isTrue);
      expect(
        [
          for (final r in a.store.recs(id))
            if (r.data case {'t': final words}) '${r.id} $words',
        ]..sort(),
        [if (waiting) 'new abc', 'other corrected'],
      );
      expect(a.visible(), b.visible());
    });
  }

  test('a damaged notes file is reported and does not block other changes', () async {
    final cloud = FakeCloud();
    final a = Device('a', cloud), b = Device('b', cloud);
    a.store.put(a.add('one.pdf'), 'n', {'t': 'x'});
    await a.engine.sync();
    cloud.corrupt(RemoteKind.notes);
    a.add('two.pdf');
    await a.engine.sync();
    await b.engine.sync();
    expect(b.problems, isNotEmpty);
    expect(b.store.docs(), hasLength(2));
  });
}
