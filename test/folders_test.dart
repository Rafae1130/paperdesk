import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/folders.dart';
import 'package:paperdesk/core/records.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/core/store.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_remote.dart';
import 'sync_support.dart';

/// Every folder by its path, with the papers in it by title; '' has those in no folder.
Map<String, List<String>> shown(Store s) {
  final out = <String, List<String>>{'': []};
  void add(List<Folder> folders) {
    for (final f in folders) {
      expect(out.containsKey(f.path), isFalse, reason: 'twice: ${f.path}');
      out[f.path] = [];
      add(f.children);
    }
  }

  add(s.folders.tree.top);
  for (final d in s.docs()) {
    // A paper in a folder that is not in the tree could not be reached: this fails then.
    out[s.folders.tree.of(d.id)?.path ?? '']!.add(s.title(d));
  }
  return {for (final k in out.keys.toList()..sort()) k: out[k]!..sort()};
}

/// The same with the folders' numbers.
Map<String, Object?> numbered(Store s) => {
  ...shown(s),
  for (final r in s.folders.recs()) r.id: '${r.clock} ${r.data}',
  for (final d in s.docs()) d.remoteId ?? d.id: '${s.rec(d.id, Meta.folder)?.toJson()}',
};

/// As an earlier version does when a name is typed for a paper, or emptied.
void typed(Store s, String doc, String name) => s.setMeta(doc, Meta.folder, name);

/// What an earlier version shows as the paper's folder.
String? old(Store s, String doc) => s.meta(doc, Meta.folder) as String?;

Folder at(Store s, String path) {
  Folder? find(List<Folder> l) {
    for (final f in l) {
      if (f.path == path) return f;
      if (find(f.children) case final g?) return g;
    }
    return null;
  }

  return find(s.folders.tree.top) ?? (throw StateError('no folder $path in ${shown(s).keys}'));
}

Future<void> both(Device a, Device b) async {
  for (var i = 0; i < 3; i++) {
    await a.engine.sync();
    await b.engine.sync();
  }
  expect(numbered(b.store), numbered(a.store));
  expect(a.store.folders.pending || b.store.folders.pending, isFalse);
  expect([...a.problems, ...b.problems], isEmpty);
}

void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('paperdesk_folders'));
  tearDown(() => tmp.deleteSync(recursive: true));

  late FakeCloud cloud;
  late Device a, b;

  /// Two devices with the same papers p1 to p[n].
  Future<List<String>> two([int n = 3]) async {
    cloud = FakeCloud();
    a = Device('a', cloud);
    b = Device('b', cloud);
    final ids = [for (var i = 1; i <= n; i++) a.add('p$i')];
    await both(a, b);
    return ids;
  }

  String onB(String id) => b.idOf(a.store.doc(id)!.remoteId!);

  test('a library of the version before opens with all papers in their folders, and they stay when empty', () {
    // The tables and records as that version made them.
    final file = '${tmp.path}/old.db';
    final db = sqlite3.open(file)
      ..execute('''
        CREATE TABLE docs(id TEXT PRIMARY KEY, remote_id TEXT UNIQUE, name TEXT NOT NULL, size INTEGER, md5 TEXT, path TEXT,
          uploaded INTEGER NOT NULL DEFAULT 0, remote_trashed INTEGER NOT NULL DEFAULT 0, remote_gone INTEGER NOT NULL DEFAULT 0,
          remote_name TEXT, edit_seq INTEGER NOT NULL DEFAULT 0, pushed_seq INTEGER NOT NULL DEFAULT 0, notes_id TEXT) STRICT;
        CREATE TABLE recs(doc TEXT NOT NULL, id TEXT NOT NULL, clock TEXT NOT NULL, data TEXT, PRIMARY KEY(doc, id)) STRICT, WITHOUT ROWID;
        CREATE TABLE notes_files(remote_id TEXT PRIMARY KEY, version TEXT NOT NULL) STRICT;
        CREATE TABLE kv(k TEXT PRIMARY KEY, v TEXT) STRICT;
        INSERT INTO kv VALUES('device', 'pc'), ('clock', '1700000000009-000000');
      ''');
    for (final (i, folder) in ['Optics', 'Optics', 'A / B', 'Ünï "x"', null, ''].indexed) {
      db.execute('INSERT INTO docs(id, name) VALUES(?, ?)', ['d$i', 'p$i']);
      if (folder != null) {
        db.execute('INSERT INTO recs VALUES(?, ?, ?, ?)', [
          'd$i',
          'meta:folder',
          '170000000000$i-000000-pc',
          '{"v":"${folder.replaceAll('"', r'\"')}"}',
        ]);
      }
    }
    db.execute("INSERT INTO docs(id, name) VALUES('bin', 'deleted')");
    db.execute(
      "INSERT INTO recs VALUES('bin', 'meta:folder', '1700000000000-000000-pc', '{\"v\":\"Only in the bin\"}')",
    );
    db.execute("INSERT INTO recs VALUES('bin', 'meta:trashed', '1700000000000-000000-pc', '{\"v\":true}')");
    db.close();

    final store = Store(sqlite3.open(file));
    addTearDown(store.close);
    final want = {
      '': ['deleted', 'p4', 'p5'],
      'A / B': ['p2'],
      'Optics': ['p0', 'p1'],
      'Ünï "x"': ['p3'],
    };
    expect(shown(store), want, reason: 'at once');
    final before = [for (final d in store.docs()) store.rec(d.id, Meta.folder)?.toJson()];
    store.folders.settle();
    expect(shown(store), want);
    expect([for (final d in store.docs()) store.rec(d.id, Meta.folder)?.toJson()], before, reason: 'no paper written');

    store.folders
      ..place('d0', null)
      ..place('d1', at(store, 'A / B'));
    expect(shown(store)['Optics'], isEmpty, reason: 'an empty folder stays');
    store.setMeta('bin', Meta.trashed, false);
    expect(shown(store)['Only in the bin'], ['deleted']);
  });

  test('two devices with the same old names make the same folders without knowing of each other', () async {
    final [p1, p2, _] = await two();
    typed(a.store, p1, 'Optics');
    typed(b.store, onB(p2), 'Optics');
    a.store.folders.settle();
    b.store.folders.settle();
    await both(a, b);
    expect(shown(a.store), {
      '': ['p3'],
      'Optics': ['p1', 'p2'],
    });
  });

  test('folders and subfolders reach the other device, also empty ones and without any paper', () async {
    await two(0);
    final f = a.store.folders;
    final physics = f.create('Physics');
    f.create('Optics', parent: f.tree[physics]);
    await both(a, b);
    expect(shown(b.store).keys, ['', 'Physics', 'Physics / Optics']);
    b.store.folders
      ..rename(physics, 'Science')
      ..delete(at(b.store, 'Science / Optics').id);
    await both(a, b);
    expect(shown(a.store).keys, ['', 'Science']);
  });

  test('the same name twice: made on two devices it is one folder, renamed to it they are two', () async {
    final [p1, p2, _] = await two();
    a.store.folders.create('Optics');
    b.store.folders.create('Optics');
    a.store.folders.place(p1, at(a.store, 'Optics'));
    b.store.folders.place(onB(p2), at(b.store, 'Optics'));
    await both(a, b);
    expect(shown(a.store)['Optics'], ['p1', 'p2']);

    final x = a.store.folders.create('X'), y = a.store.folders.create('Y');
    await both(a, b);
    a.store.folders.rename(x, 'Same');
    b.store.folders.rename(y, 'Same');
    await both(a, b);
    expect(shown(a.store).keys, ['', 'Optics', 'Same', 'Same (2)']);
  });

  test('two folders moved into each other, and three in a ring', () async {
    final [p1, p2, p3] = await two();
    Folder fa(String id) => a.store.folders.tree[id]!;
    Folder fb(String id) => b.store.folders.tree[id]!;
    final [x, y, z] = [for (final n in 'XYZ'.split('')) a.store.folders.create(n)];
    a.store.folders
      ..place(p1, fa(x))
      ..place(p2, fa(y))
      ..place(p3, fa(z));
    await both(a, b);
    a.store.folders.move(x, fa(y));
    b.store.folders.move(y, fb(x));
    await both(a, b);
    expect(shown(a.store), {
      '': <String>[],
      'Y': ['p2'],
      'Y / X': ['p1'],
      'Z': ['p3'],
    }, reason: 'the move that closed the circle does not count');

    // Nothing else jumps when one is taken out of the circle.
    b.store.folders.move(x, null);
    await both(a, b);
    expect(shown(a.store).keys, ['', 'X', 'Y', 'Z']);

    a.store.folders
      ..move(x, fa(y))
      ..move(y, fa(z));
    b.store.folders.move(z, fb(x));
    await both(a, b);
    expect(shown(a.store), {
      '': <String>[],
      'Z': ['p3'],
      'Z / Y': ['p2'],
      'Z / Y / X': ['p1'],
    });
    a.store.folders.move(z, fa(x));
    expect(shown(a.store).keys, contains('Z / Y / X'), reason: 'into its own subfolder on one device: nothing happens');
  });

  test('what another device puts into a deleted folder goes to the folder above', () async {
    final [p1, p2, p3] = await two();
    final top = a.store.folders.create('Top');
    final mid = a.store.folders.create('Mid', parent: a.store.folders.tree[top]);
    a.store.folders.place(p1, a.store.folders.tree[mid]);
    await both(a, b);

    a.store.folders.delete(mid);
    expect(shown(a.store), {
      '': ['p2', 'p3'],
      'Top': ['p1'],
    });
    b.store.folders
      ..place(onB(p2), b.store.folders.tree[mid])
      ..create('New', parent: b.store.folders.tree[mid]);
    await both(a, b);
    expect(shown(a.store), {
      '': ['p3'],
      'Top': ['p1', 'p2'],
      'Top / New': <String>[],
    });
    expect(
      [
        for (final p in [p1, p2, p3]) old(a.store, p),
      ],
      ['Top', 'Top', null],
    );

    a.store.folders.delete(top);
    b.store.folders.place(onB(p3), b.store.folders.tree[top]);
    await both(a, b);
    expect(shown(a.store), {
      '': ['p1', 'p2', 'p3'],
      'New': <String>[],
    });
  });

  test('a new folder with the name of a deleted one does not get its papers', () async {
    final [p1, _, _] = await two();
    final f = a.store.folders;
    final first = f.create('Optics');
    f
      ..place(p1, f.tree[first])
      ..delete(first);
    final second = f.create('Optics');
    expect(second, isNot(first));
    expect(shown(a.store), {
      '': ['p1', 'p2', 'p3'],
      'Optics': <String>[],
    });
  });

  test('a new name reaches the old text, and never undoes what another device did meanwhile', () async {
    final [p1, p2, p3] = await two();
    final f = a.store.folders, x = f.create('X');
    for (final p in [p1, p2, p3]) {
      f.place(p, f.tree[x]);
    }
    f.create('Other');
    await both(a, b);

    // b is offline: one paper moved there, one changed by an earlier version, and only then the folder renamed on a.
    b.store.folders.place(onB(p1), at(b.store, 'Other'));
    typed(b.store, onB(p2), 'By hand');
    a.store.folders.rename(x, 'Better');
    expect(old(a.store, p1), 'Better');
    await both(a, b);
    expect(shown(a.store), {
      '': <String>[],
      'Better': ['p3'],
      'By hand': ['p2'],
      'Other': ['p1'],
    });
    expect(
      [
        for (final p in [p1, p2, p3]) old(b.store, onB(p)),
      ],
      ['Other', 'By hand', 'Better'],
    );
  });

  test('names typed in an earlier version', () async {
    final [p1, p2, p3] = await two();
    final f = a.store.folders;
    final physics = f.create('Physics'), optics = f.create('Optics', parent: f.tree[physics]);
    f.place(p1, f.tree[optics]);
    expect(old(a.store, p1), 'Physics / Optics');

    typed(a.store, p2, 'Physics / Optics');
    typed(a.store, p3, 'Physics');
    f.settle();
    expect(shown(a.store), {
      '': <String>[],
      'Physics': ['p3'],
      'Physics / Optics': ['p1', 'p2'],
    }, reason: 'what it shows as a name means that folder');
    f.rename(physics, 'Science');
    expect(shown(a.store)['Science / Optics'], ['p1', 'p2']);

    typed(a.store, p1, '');
    typed(a.store, p2, 'Physics');
    f.settle();
    expect(shown(a.store), {
      '': ['p1'],
      'Physics': ['p2'],
      'Science': ['p3'],
      'Science / Optics': <String>[],
    }, reason: 'the name from before means another folder by now');
    await both(a, b);
  });

  test('an old name that comes late goes with its folder', () async {
    final [p1, p2, _] = await two();
    typed(b.store, onB(p2), 'Optics');
    typed(a.store, p1, 'Optics');
    a.store.folders.settle();
    a.store.folders.rename(at(a.store, 'Optics').id, 'Light');
    await both(a, b);
    expect(shown(a.store), {
      '': ['p3'],
      'Light': ['p1', 'p2'],
    });
  });

  test('a device updated from a version that passed over the folders fetches them', () async {
    await two(1);
    a.store.folders.create('Before');
    await a.engine.sync();
    // As the version before would leave it: the position in the list of changes is past the file, and nothing was read.
    b.store
      ..setKv('knows_folders', null)
      ..setKv('changes_token', '${cloud.logLength}');
    await b.engine.sync();
    expect(shown(b.store).keys, contains('Before'));
  });

  test('the file deleted in Drive is written again', () async {
    await two(1);
    a.store.folders.create('Kept');
    await both(a, b);
    cloud.deleteForever(a.store.kv('folders_file')!);
    await both(a, b);
    expect(cloud.count(RemoteKind.folders), 1);
    final c = Device('c', cloud);
    await c.engine.sync();
    expect(shown(c.store).keys, contains('Kept'));
  });

  test('a paper whose folder has not arrived is not lost, and keeps its old name', () async {
    final [p1, _, _] = await two();
    a.store.merge(p1, [
      const Rec(Meta.folder, '1900000000000-000000-z', {'v': 'Far', 'f': 'unknown'}),
    ]);
    a.store.folders.settle();
    expect(shown(a.store)[''], contains('p1'));
    expect(old(a.store, p1), 'Far');
    a.store.folders.merge([
      const Rec('unknown:name', '1900000000000-000001-z', {'v': 'Far'}),
      const Rec('unknown:colour', '1900000000000-000001-z', {'v': 'of a later version'}),
      const Rec('odd', '1900000000000-000001-z', null),
    ]);
    expect(shown(a.store)['Far'], ['p1']);
  });

  // Two new devices and one that behaves like the version before, all offline most of the time.
  for (var seed = 0; seed < 40; seed++) {
    test('random days end the same everywhere, seed $seed', () async {
      final rnd = Random(seed), cloud = FakeCloud();
      final devices = [for (var i = 0; i < 3; i++) Device('r$seed-$i', cloud, faults: Random(seed * 7 + i))];
      for (var i = 0; i < 4; i++) {
        devices[0].add('p$i');
      }
      for (final d in devices) {
        await d.engine.sync();
      }
      for (var step = 0; step < 80; step++) {
        final d = devices[rnd.nextInt(3)], f = d.store.folders, docs = d.store.docs();
        final all = [for (final k in shown(d.store).keys) k == '' ? null : at(d.store, k)];
        Folder? any() => all[rnd.nextInt(all.length)];
        final doc = docs[rnd.nextInt(docs.length)].id, one = any(), name = 'N${rnd.nextInt(5)}';
        switch (rnd.nextInt(10)) {
          case 0 || 1 when !f.taken(name, one):
            f.create(name, parent: one);
          case 2 when one != null && !f.taken(name, one.parent, except: one.id):
            f.rename(one.id, name);
          case 3 || 4 when one != null:
            f.move(one.id, any());
          case 5 when one != null:
            f.delete(one.id);
          case 6:
            f.place(doc, one);
          case 7:
            typed(d.store, doc, rnd.nextInt(5) == 0 ? '' : one?.path ?? name);
          case 8:
            d.crash();
          default:
            d.remote.faultRate = rnd.nextDouble() * 0.3;
            await d.engine.sync().catchError((Object _) {});
        }
        final now = shown(d.store);
        expect(now.values.expand((p) => p), hasLength(4), reason: 'every paper is somewhere, once');
      }
      for (final d in devices) {
        d.remote.faultRate = 0;
      }
      for (var round = 0; round < 4; round++) {
        for (final d in devices) {
          await d.engine.sync();
        }
      }
      for (final d in devices) {
        expect(numbered(d.store), numbered(devices.first.store));
        expect(d.store.folders.pending || d.store.docs().any((x) => x.pending), isFalse);
        for (final x in d.store.docs()) {
          expect(
            old(d.store, x.id) ?? '',
            d.store.folders.tree.of(x.id)?.path ?? '',
            reason: 'what the version before shows',
          );
        }
      }
    });
  }
}
