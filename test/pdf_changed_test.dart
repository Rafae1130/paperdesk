import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/fingerprint.dart';
import 'package:paperdesk/core/pdf_shelf.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/core/store.dart';
import 'package:sqlite3/sqlite3.dart';

import '../tool/marked_pdf.dart';
import 'fake_remote.dart';
import 'sync_support.dart';

/// Another PDF in Drive than the one a device has, with or without Paperdesk's marks in it.
void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('paperdesk_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  final paper = makePaper(), newer = makePaper(word: 'Second edition');
  const stroke = {
    'k': 'ink',
    'p': 1,
    'c': 0xFFD32F2F,
    'w': 3.0,
    's': [
      [100, 500, 300, 520],
    ],
  };

  /// Two devices with the same paper, both with its PDF, and with a mark of the first one. [strokeId] is that of the mark.
  late FakeCloud cloud;
  late Device a, b;
  late String idA, idB, strokeId;

  String folder(Device d) => (Directory('${tmp.path}/pdfs-${d.name}')..createSync()).path;
  Future<String> open(Device d, String id) => d.engine.fetchPdf(id, folder(d));
  Uint8List bytes(String path) => File(path).readAsBytesSync();
  Uint8List marked([String kind = 'good', Uint8List? of]) =>
      withMarks(of ?? paper, marksOf([for (final n in cloud.notes) jsonEncode(n)]), kind: kind);

  Future<void> begin() async {
    cloud = FakeCloud();
    a = Device('a', cloud);
    b = Device('b', cloud);
    final file = File('${tmp.path}/paper.pdf')..writeAsBytesSync(paper);
    idA = a.store.addPdf(name: 'paper.pdf', path: file.path, size: paper.length, md5: fingerprintOf(paper).md5);
    a.store.put(idA, strokeId = Store.newId(), stroke);
    await a.engine.sync();
    await b.engine.sync();
    idB = b.store.docs().single.id;
    await open(b, idB);
  }

  test('a PDF changed in Drive is shown anew where the old one was, and no unsent mark is lost', () async {
    await begin();
    final old = await open(b, idB);
    expect(bytes(old), paper);
    b.remote.online = false;
    b.store.put(idB, 'unsent', stroke);
    cloud.replacePdf(newer);
    expect(await open(b, idB), old, reason: 'nobody has told this device');
    b.remote.online = true;
    await b.engine.pull();
    final now = await open(b, idB);
    expect(bytes(now), newer);
    expect(b.store.doc(idB)!.pending, isTrue);
    expect(b.store.recs(idB).map((r) => r.id), containsAll([strokeId, 'unsent']));
    await b.engine.push();
    await a.engine.sync();
    expect(a.store.rec(idA, 'unsent'), isNotNull);
    expect(bytes(await open(a, idA)), newer, reason: 'also where it was added');
    expect(cloud.pdfsRead, 3);
    // The old one may still be on the screen. It goes when the app starts the next time.
    expect(now, isNot(old));
    expect(b.store.oldFiles, [old]);
    expect(await open(b, idB), now);
    expect(cloud.pdfsRead, 3, reason: 'nothing is fetched twice');
  });

  test('the old PDF stays when the new one does not come, is damaged or cannot be opened', () async {
    await begin();
    final old = await open(b, idB);
    cloud.replacePdf(newer);
    await b.engine.pull();
    b.remote.online = false;
    await expectLater(open(b, idB), throwsA(isA<RemoteUnavailable>()));
    b.remote
      ..online = true
      ..damaged = true;
    await expectLater(open(b, idB), throwsA(isA<RemoteUnavailable>()));
    b.remote.damaged = false;
    await expectLater(
      b.engine.fetchPdf(idB, folder(b), opens: (_) => throw StateError('no PDF')),
      throwsA(isA<RemoteException>()),
    );
    final d = b.store.doc(idB)!;
    expect((d.path, d.outdated, d.refusedMd5), (old, true, fingerprintOf(newer).md5));
    expect(bytes(old), paper);
    expect(Directory(folder(b)).listSync().map((f) => f.path.replaceAll(r'\', '/')), [old.replaceAll(r'\', '/')]);
    expect(bytes(await open(b, idB)), newer);
  });

  test('changed in Drive while this device has not heard of it: a first download takes what is there', () async {
    await begin();
    final c = Device('c', cloud);
    await c.engine.sync();
    cloud.replacePdf(newer);
    expect(bytes(await open(c, c.store.docs().single.id)), newer);
  });

  group('with marks in it:', () {
    test('the paper is taken out and the marks come from the notes files', () async {
      await begin();
      cloud.replacePdf(marked());
      await b.engine.pull();
      final before = b.store.doc(idB)!.path, now = await open(b, idB), d = b.store.doc(idB)!;
      expect(bytes(now), paper);
      expect(now, before, reason: 'the same bytes stay where they are');
      expect((d.base, d.file, d.driveMd5), (fingerprintOf(paper), fingerprintOf(paper), fingerprintOf(marked()).md5));
      expect((d.printed.length, d.outdated), (0, false));
      // And on a device that has nothing yet.
      final c = Device('c', cloud);
      await c.engine.sync();
      expect(bytes(await open(c, c.store.docs().single.id)), paper);
    });

    test('over another edition of the paper', () async {
      await begin();
      cloud.replacePdf(marked('good', newer));
      await b.engine.pull();
      expect(bytes(await open(b, idB)), newer);
      expect(b.store.doc(idB)!.base, fingerprintOf(newer));
    });

    for (final kind in kinds.where((k) => k != 'good')) {
      test('$kind: shown as it is, without its marks a second time', () async {
        await begin();
        cloud.replacePdf(marked(kind));
        await b.engine.pull();
        b.store.put(idB, 'newer', stroke);
        expect(bytes(await open(b, idB)), marked(kind));
        final d = b.store.doc(idB)!;
        expect(d.printed.keys, [strokeId]);
        expect((d.base, d.file), (fingerprintOf(marked(kind)), fingerprintOf(marked(kind))));
      });
    }

    test('marks that cannot be told apart: all that are known by then', () async {
      await begin();
      b.store.put(idB, 'gone', null);
      cloud.replacePdf(withMarks(paper, [('strange', '1', stroke)], kind: 'no-list'));
      await b.engine.pull();
      await open(b, idB);
      expect(b.store.doc(idB)!.printed.keys, [strokeId]);
    });

    test('marks that have not come yet: shown as it is until they have', () async {
      await begin();
      b.remote.online = false;
      a.store.put(idA, 'late', stroke);
      await a.engine.sync();
      final file = marked();
      cloud.replacePdf(file);
      // The PDF comes before the notes file.
      b.remote.online = true;
      b.store.applyRemotePdf((await b.remote.listAll()).firstWhere((f) => f.kind == RemoteKind.pdf));
      expect(bytes(await open(b, idB)), file);
      expect(b.store.doc(idB)!.printed.keys, unorderedEquals([strokeId, 'late']));
      expect(b.store.doc(idB)!.base, fingerprintOf(paper));
      await b.engine.pull();
      final read = cloud.pdfsRead;
      expect(bytes(await open(b, idB)), paper);
      expect(b.store.doc(idB)!.printed, isEmpty);
      expect(cloud.pdfsRead, read, reason: 'it was all there');
    });

    test('nothing is fetched when Drive says that only the marks are other ones', () async {
      await begin();
      final read = cloud.pdfsRead;
      cloud.replacePdf(marked(), base: fingerprintOf(paper));
      await b.engine.pull();
      expect(bytes(await open(b, idB)), paper);
      expect(cloud.pdfsRead, read);
    });

    test('a copy of it, or the bare paper, is not added a second time', () async {
      await begin();
      Future<String> add(Device d, List<int> bytes) {
        final f = File('${tmp.path}/again.pdf')..writeAsBytesSync(bytes);
        return PdfShelf(d.store, folder(d)).add(XFile(f.path), look: d.engine.sync);
      }

      expect(await add(b, marked()), idB);
      cloud.replacePdf(marked(), base: fingerprintOf(paper));
      expect(await add(b, marked()), idB);
      expect(await add(b, paper), idB);
      // A device without the PDF knows only what Drive tells.
      final c = Device('c', cloud);
      final id = await add(c, paper);
      expect(c.store.docs().single.id, id);
      expect(bytes(await open(c, id)), paper);
      expect(c.store.doc(id)!.outdated, isFalse);
      expect(cloud.pdfsRead, 1);
      // Without the paper in the library, its marks are nowhere else: it stays as it is.
      final d = Device('d', FakeCloud()), own = await add(d, marked());
      expect(bytes(d.store.doc(own)!.path!), marked());
      expect(d.store.doc(own)!.printed.keys, [strokeId]);
      expect(await add(d, paper), own);
      await d.engine.sync();
      expect((await d.remote.listAll()).first.md5, fingerprintOf(marked()).md5);
    });
  });

  test('a library from the version before: papers are looked at once, and a change missed then is found', () async {
    await begin();
    // As that version left it: Drive's new checksum, the old PDF, and no word about what is stored.
    cloud.replacePdf(newer);
    await b.engine.pull();
    b.store.close();
    final db = sqlite3.open('${tmp.path}/b.db');
    for (final c in ['base_size', 'base_md5', 'file_size', 'file_md5', 'got_md5', 'refused_md5', 'printed']) {
      db.execute('ALTER TABLE docs DROP COLUMN $c');
    }
    db
      ..execute('DROP TABLE devices')
      ..close();
    b.start();
    expect(await PdfShelf(b.store, folder(b)).find(idB), b.store.doc(idB)!.path);
    expect((b.store.doc(idB)!.file, b.store.doc(idB)!.outdated), (fingerprintOf(paper), true));
    expect(bytes(await open(b, idB)), newer);
  });

  test('each device says which marked PDFs it reads, once more after an update of the app', () async {
    await begin();
    expect(cloud.notes.map((n) => n['reads']), [1]);
    expect(b.store.devices(), {a.store.device: 1, b.store.device: 1});
    // The first device still has the version from before.
    cloud.rewriteNotes((n) => {...n}..remove('reads'));
    a.store.setKv('said_reads', null);
    final c = Device('c', cloud);
    await c.engine.sync();
    expect(c.store.devices(), {a.store.device: 0, c.store.device: 1});
    await a.engine.sync(); // now it has the new one, and nothing was written on it
    await c.engine.sync();
    expect(c.store.devices(), {a.store.device: 1, c.store.device: 1});
    final files = cloud.logLength;
    await a.engine.sync();
    expect(cloud.logLength, files, reason: 'once is enough');
  });

  test(
    'a device that is updated later still learns what the others read, and reads the notes files only once more',
    () async {
      await begin();
      b.store.put(idB, 'mine', stroke);
      await b.engine.sync();
      // The second device still has the version from before: it says nothing, and passes over what the first one says.
      cloud.rewriteNotes((n) => n['device'] == b.store.device ? ({...n}..remove('reads')) : n);
      await a.engine.sync();
      await b.engine.sync();
      b.store.close();
      sqlite3.open('${tmp.path}/b.db')
        ..execute('DROP TABLE devices')
        ..execute("DELETE FROM kv WHERE k IN ('said_reads', 'listens_reads')")
        ..close();
      b.start();
      expect(a.store.devices(), {a.store.device: 1, b.store.device: 0});
      expect(b.store.devices(), {a.store.device: 0, b.store.device: 1});
      b.store.put(idB, 'unsent', stroke);
      await b.engine.sync();
      expect(b.store.devices(), {a.store.device: 1, b.store.device: 1});
      expect(b.store.recs(idB).map((r) => r.id), containsAll([strokeId, 'mine', 'unsent']));
      await a.engine.sync();
      expect(a.store.devices(), {a.store.device: 1, b.store.device: 1});
      expect(a.store.rec(idA, 'unsent'), isNotNull);
      await b.engine.sync();
      final files = cloud.logLength, read = cloud.notesRead;
      for (final d in [a, b, a, b]) {
        await d.engine.sync();
      }
      expect((cloud.logLength, cloud.notesRead), (files, read), reason: 'and then it is quiet');
    },
  );

  test('what a later version writes is kept, and never written back changed', () async {
    await begin();
    const strange = {
          'k': 'sticker',
          'p': 1,
          'c': 1,
          'deep': {
            'a': [1, null, 'ü'],
          },
        },
        about = {
          'v': ['x', 2],
        };
    a.store
      ..put(idA, 'other', strange)
      ..put(idA, 'meta:chat:1', about);
    await a.engine.sync();
    cloud.rewriteNotes((n) => {...n, 'later': true});
    final file = cloud.notes.first;
    await b.engine.sync();
    expect(b.store.rec(idB, 'other')!.data, strange);
    expect(b.store.rec(idB, 'meta:chat:1')!.data, about);
    b.store.put(idB, 'mine', stroke);
    await b.engine.sync();
    expect(cloud.notes.first, file, reason: 'the file of the other device is not touched');
    expect(b.store.rec(idB, 'other')!.data, strange);
    expect(b.problems, isEmpty);
  });
}
