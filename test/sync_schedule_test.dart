import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/sync_schedule.dart';

import 'fake_remote.dart';
import 'sync_support.dart';

/// When the app syncs. What a round does is in sync_test.dart.
void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('paperdesk');
    addTearDown(() => tmp.deleteSync(recursive: true));
  });

  (Device, SyncSchedule) device(String name, FakeCloud cloud) {
    final d = Device(name, cloud), s = SyncSchedule(d.store);
    addTearDown(s.close);
    return (d, s);
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  test('nothing happens before it begins; then it sends, and sends an edit by itself', () async {
    final (d, s) = device('a', FakeCloud());
    final id = d.add('one');
    s.soon();
    await s.now();
    await s.look();
    expect((s.state.value, d.store.doc(id)!.uploaded), (SyncState.off, false));
    s.begin(d.engine);
    await until(() => s.state.value == SyncState.idle);
    expect((d.store.doc(id)!.pending, s.problem, s.last == null), (false, null, false));
    d.store.put(id, 'x', {'k': 'a'});
    expect(d.store.doc(id)!.pending, isTrue);
    await until(() => !d.store.doc(id)!.pending);
  });

  test('offline it says so and does not run at every edit; "Sync now" sends as soon as it can', () async {
    final (d, s) = device('a', FakeCloud());
    d.remote.online = false;
    s.begin(d.engine);
    await until(() => s.state.value == SyncState.offline);
    expect(s.problem, isNotNull);
    final id = d.add('one');
    d.store.put(id, 'x', {'k': 'a'});
    d.remote.online = true;
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(d.store.doc(id)!.pending, isTrue);
    await s.look(); // does not try either
    expect(d.store.doc(id)!.pending, isTrue);
    await s.atOnce();
    expect((d.store.doc(id)!.pending, s.state.value, s.problem), (false, SyncState.idle, null));
  });

  test('a look finds what another device has just added, also while a round is going on', () async {
    final cloud = FakeCloud();
    final (a, sa) = device('a', cloud);
    final (b, sb) = device('b', cloud);
    sa.begin(a.engine);
    sb.begin(b.engine);
    await until(() => sa.state.value == SyncState.idle && sb.state.value == SyncState.idle);
    final id = a.add('one');
    await sa.atOnce();
    sb.now().ignore();
    await sb.look();
    expect(b.store.docByBase(a.store.doc(id)!.base!), isNotNull);
  });
}
