import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/records.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/core/sync_engine.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_remote.dart';

late Directory tmp;
int _files = 0;

/// One device: a database on disk, so a "crash" can throw away everything held in memory.
class Device {
  Device(this.name, FakeCloud cloud, {Random? faults, this.skewMs = 0}) : remote = FakeRemote(cloud, faults: faults) {
    start();
  }

  final String name;
  final FakeRemote remote;
  final int skewMs;
  final problems = <String>[];
  late Store store;
  late SyncEngine engine;

  static int time = 1800000000000;

  void start() {
    final db = sqlite3.open('${tmp.path}/$name.db');
    store = Store(db, now: () => time++ + skewMs);
    // The app waits until the disk has each edit, for a power cut. A crash here only ends the program, which that does not change.
    db.execute('PRAGMA synchronous = OFF');
    addTearDown(store.close); // Windows cannot delete the folder of an open database
    engine = SyncEngine(store, remote, onProblem: problems.add);
  }

  void crash() {
    store.close();
    start();
  }

  /// All that is here is as the version before notes were put together left it, and now this one is installed.
  void upgraded() {
    store.close();
    sqlite3.open('${tmp.path}/$name.db')
      ..execute('UPDATE recs SET seen = NULL; ALTER TABLE docs DROP COLUMN pushed_clock;')
      ..close();
    start();
  }

  String add(String title) {
    final f = File('${tmp.path}/${_files++}.pdf')..writeAsStringSync('pdf $title $_files');
    final bytes = f.readAsBytesSync();
    return store.addPdf(name: title, path: f.path, size: bytes.length, md5: '${md5.convert(bytes)}');
  }

  String idOf(String remoteId) => store.docByRemote(remoteId)!.id;

  /// Everything a user would see, by cloud ID.
  Map<String, Object?> visible() => {
    for (final d in store.allDocs())
      d.remoteId!: {
        'title': store.title(d),
        'trashed': store.isTrashed(d),
        'deleted': d.deleted,
        for (final r in store.recs(d.id)) r.id: '${r.clock} ${r.data}',
      },
  };
}

/// Three devices edit at random while going offline, losing requests and crashing. Afterwards all must
/// show the same thing, and it must be the newest version of every record anyone ever wrote.
///
/// [byHand]: meanwhile the user puts files into Drive's own Trash there, and takes them out.
Future<void> randomDay(int seed, {bool byHand = false}) async {
  final rnd = Random(seed);
  final cloud = FakeCloud();
  final devices = [
    for (final (i, skew) in [0, -90000, 45000].indexed)
      Device('d$seed-$i', cloud, faults: Random(seed * 10 + i), skewMs: skew),
  ];
  // Newest version of each record, by (device-local paper resolved to its cloud ID later).
  final written = <(Device, String, Rec)>[];

  void write(Device d, String doc, String rec, Map<String, Object?>? data) =>
      written.add((d, doc, d.store.put(doc, rec, data)));

  for (var step = 0; step < 120; step++) {
    final d = devices[rnd.nextInt(3)];
    final docs = d.store.docs();
    final doc = docs.isEmpty ? null : docs[rnd.nextInt(docs.length)].id;
    switch (rnd.nextInt(byHand ? 14 : 13)) {
      case 0 when docs.length < 5:
        d.add('s$seed-$step.pdf');
      case 1 || 2 || 3 || 4 when doc != null:
        write(d, doc, 'ann${rnd.nextInt(6)}', rnd.nextInt(4) == 0 ? null : {'step': step});
      case 5 when doc != null:
        write(d, doc, Meta.title, {'v': 'renamed $step'});
      case 6 when doc != null:
        write(d, doc, Meta.trashed, {'v': rnd.nextBool()});
      case 12 when doc != null && d.store.isTrashed(d.store.doc(doc)!):
        write(d, doc, Meta.deleted, {'v': true});
      case 13 when cloud.pdfs.isNotEmpty:
        final id = cloud.pdfs[rnd.nextInt(cloud.pdfs.length)];
        cloud.trash(id, !cloud.trashedOf(id));
      case 7:
        d.remote.online = !d.remote.online;
      case 8:
        d.crash();
      case 9 when rnd.nextInt(6) == 0:
        cloud.oldestToken = cloud.logLength;
      default:
        d.remote.faultRate = rnd.nextDouble() * 0.4;
        try {
          if (rnd.nextBool()) {
            await d.engine.sync();
          } else {
            await Future.wait([for (final x in devices) x.engine.sync().catchError((Object _) {})]);
          }
        } on RemoteUnavailable {
          // expected; a later round retries
        }
    }
  }

  for (final d in devices) {
    d.remote
      ..online = true
      ..faultRate = 0;
  }
  for (var round = 0; round < 3; round++) {
    for (final d in devices) {
      await d.engine.sync();
    }
  }

  final reason = 'seed $seed';
  final expected = <(String, String), Rec>{};
  for (final (d, doc, r) in written) {
    final key = (d.store.doc(doc)!.remoteId!, r.id);
    final best = expected[key];
    if (best == null || r.clock.compareTo(best.clock) > 0) expected[key] = r;
  }
  final seen = devices.first.visible();
  expect(devices[1].visible(), seen, reason: reason);
  expect(devices[2].visible(), seen, reason: reason);
  expect(seen.length, cloud.count(RemoteKind.pdf), reason: reason);
  for (final MapEntry(key: (remoteId, recId), value: r) in expected.entries) {
    if (byHand && recId == Meta.trashed) continue; // the app has written that too
    expect((seen[remoteId]! as Map)[recId], '${r.clock} ${r.data}', reason: reason);
  }
  for (final d in devices) {
    expect(d.store.allDocs().where((x) => x.pending), isEmpty, reason: reason);
    expect(d.problems, isEmpty, reason: reason);
  }
  for (final d in devices.first.store.allDocs()) {
    expect(cloud.nameOf(d.remoteId!), devices.first.store.title(d), reason: reason);
    final there = cloud.trashedOf(d.remoteId!);
    // In the Trash of the app the file stays where it is, if the user did not move it.
    if (!byHand || d.deleted || !devices.first.store.isTrashed(d)) {
      expect(there, d.deleted, reason: '$reason ${d.fileName}');
    }
  }
  for (final d in devices) {
    d.store.close();
  }
}
