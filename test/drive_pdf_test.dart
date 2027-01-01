import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/drive_pdf.dart';
import 'package:paperdesk/core/fingerprint.dart';
import 'package:paperdesk/core/pdf_contents.dart';
import 'package:paperdesk/core/records.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/core/store.dart';

import '../tool/marked_pdf.dart' show makePaper, marksOf, withMarks;
import 'fake_remote.dart';
import 'sync_support.dart';

/// The PDF in Drive gets the marks: several devices, another program, and interruptions.
void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('paperdesk_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  final paper = makePaper(), newer = makePaper(word: 'Second edition');
  Map<String, Object?> stroke(int y) => {
    'k': 'ink',
    'p': 1,
    'c': 0xFFD32F2F,
    'w': 3.0,
    's': [
      [100, y, 300, y + 20],
    ],
  };

  late FakeCloud cloud;
  late Device a, b;
  late String remoteId;
  final open = <String>{};

  String folder(Device d) => (Directory('${tmp.path}/pdfs-${d.name}')..createSync()).path;
  DrivePdfs pdfs(Device d) => DrivePdfs(d.store, d.remote, d.engine, folder(d), isOpen: open.contains);
  String id(Device d) => d.idOf(remoteId);
  Future<bool> write(Device d) => pdfs(d).write(id(d));
  String mark(Device d, [int y = 500]) {
    final m = Store.newId();
    d.store.put(id(d), m, stroke(y));
    return m;
  }

  Uint8List inDrive() => Uint8List.fromList(cloud.revisionsOf(remoteId).last);
  Future<Set<String>> marksInDrive() async {
    final it = await PdfContents.of(inDrive());
    expect(it.base ?? it.whole, fingerprintOf(paper));
    return it.marks.keys.toSet();
  }

  (PdfStand, PdfStop?) stand(Device d) => DrivePdfs.stand(d.store, d.store.doc(id(d))!);
  bool green(Device d) => d.store.doc(id(d))!.state == DocState.synced && stand(d).$1 == PdfStand.upToDate;

  Future<void> begin({Uint8List? of}) async {
    open.clear();
    cloud = FakeCloud();
    a = Device('a', cloud);
    b = Device('b', cloud);
    final bytes = of ?? paper, file = File('${tmp.path}/paper.pdf')..writeAsBytesSync(bytes);
    final doc = a.store.addPdf(name: 'paper.pdf', path: file.path, size: bytes.length, md5: fingerprintOf(bytes).md5);
    await a.engine.sync();
    remoteId = a.store.doc(doc)!.remoteId!;
    await b.engine.sync();
    await b.engine.fetchPdf(id(b), folder(b));
  }

  test('marks get into the PDF, change and disappear there; the other device loads nothing', () async {
    await begin();
    expect((green(a), green(b)), (true, true));
    final one = mark(a), two = mark(a, 600);
    expect(green(a), isFalse);
    await a.engine.sync();
    expect(green(a), isFalse, reason: 'the marks are in Drive, but not in the PDF');
    expect(await write(a), isFalse);
    expect(await marksInDrive(), {one, two});
    expect(green(a), isTrue);
    final read = cloud.pdfsRead;
    await b.engine.sync();
    expect(green(b), isTrue);
    expect(File(await b.engine.fetchPdf(id(b), folder(b))).readAsBytesSync(), paper);
    expect(cloud.pdfsRead, read);

    b.store.put(id(b), one, null);
    b.store.put(id(b), two, stroke(650));
    expect(green(b), isFalse);
    await write(b);
    expect(await marksInDrive(), {two});
    expect(latin1.decode(inDrive()), isNot(contains(one)));
    b.store.put(id(b), two, null);
    await write(b);
    expect(inDrive(), paper, reason: 'without marks it is the paper as it was added');
    await a.engine.sync();
    expect((green(a), green(b)), (true, true));
    expect(cloud.count(RemoteKind.pdf), 1);
    // A device that has nothing yet.
    mark(a);
    await write(a);
    final c = Device('c', cloud);
    await c.engine.sync();
    expect(File(await c.engine.fetchPdf(id(c), folder(c))).readAsBytesSync(), paper);
    expect(c.store.doc(id(c))!.printed, isEmpty);
    expect(green(c), isTrue);
  });

  test('two devices at the same moment: the marks of both, and then it is quiet', () async {
    await begin();
    final one = mark(a), two = mark(b);
    await Future.wait([write(a), write(b)]);
    for (var i = 0; i < 2; i++) {
      await write(a);
      await write(b);
    }
    expect(await marksInDrive(), {one, two});
    expect((green(a), green(b)), (true, true));
    final n = cloud.revisionsOf(remoteId).length;
    await write(a);
    await write(b);
    expect(cloud.revisionsOf(remoteId).length, n);
  });

  test('devices that never agree do not go on replacing each other\'s file', () async {
    await begin();
    mark(a);
    await write(a);
    // A mark of a third device whose notes file is gone: only this one knows it, and it does not pass it on.
    a.store.merge(id(a), [Rec(Store.newId(), '1800000000000-000009-third', stroke(300))]);
    for (var i = 0; i < 8; i++) {
      await write(a);
      await write(b);
    }
    expect(cloud.revisionsOf(remoteId).length, lessThan(6));
  });

  test('another program between the look and the end of the upload: its PDF is the current one again', () async {
    await begin();
    mark(a);
    cloud.during = () => cloud.replacePdf(newer);
    await write(a);
    expect(inDrive(), newer);
    expect(stand(a), (PdfStand.stopped, PdfStop.changed));
    await b.engine.sync();
    expect(stand(b), (PdfStand.stopped, PdfStop.changed));
    final n = cloud.revisionsOf(remoteId).length;
    await write(a);
    await write(b);
    expect(cloud.revisionsOf(remoteId).length, n, reason: 'nobody writes any more');
  });

  test('the same, and the app ends before it has looked', () async {
    await begin();
    mark(a);
    await a.engine.sync();
    cloud.during = () {
      cloud.replacePdf(newer);
      // From here on nothing gets through, not even the answer.
      scheduleMicrotask(() => a.remote.online = false);
    };
    await write(a).catchError((Object _) => false);
    expect(green(a), isFalse);
    a.crash();
    expect(green(a), isFalse);
    a.remote.online = true;
    await write(a);
    expect(inDrive(), newer);
    expect(stand(a), (PdfStand.stopped, PdfStop.changed));
  });

  test('a PDF that another program has changed is not overwritten, until the user wants to go on with it', () async {
    await begin();
    mark(a);
    await write(a);
    cloud.replacePdf(newer);
    final two = mark(a, 600);
    await write(a);
    expect(inDrive(), newer);
    expect(stand(a), (PdfStand.stopped, PdfStop.changed));
    PdfNote.accept(a.store, id(a));
    open.add(id(a));
    expect(await write(a), isTrue, reason: 'not under the eyes of the reader');
    expect(inDrive(), newer);
    open.clear();
    await write(a);
    final it = await PdfContents.of(inDrive());
    expect(it.base, fingerprintOf(newer));
    expect(it.marks.keys, contains(two));
    expect(green(a), isTrue);
  });

  test('saved by another program with the marks in it: never twice', () async {
    await begin();
    mark(a);
    await write(a);
    final foreign = withMarks(paper, marksOf([for (final n in cloud.notes) jsonEncode(n)]), kind: 'added');
    cloud.replacePdf(foreign);
    await a.engine.sync();
    expect(stand(a), (PdfStand.stopped, PdfStop.changed));
    PdfNote.accept(a.store, id(a));
    await write(a);
    expect(inDrive(), foreign);
    expect(stand(a), (PdfStand.stopped, PdfStop.inside));
  });

  test('an upload that broke off is tried again at once', () async {
    await begin();
    final one = mark(a);
    for (var i = 0; i < 3; i++) {
      cloud.during = () => throw const RemoteUnavailable('broken off');
      await expectLater(write(a), throwsA(isA<RemoteUnavailable>()));
      expect(inDrive(), paper);
      expect(green(a), isFalse);
    }
    await write(a);
    expect(await marksInDrive(), {one});
    expect(green(a), isTrue);
  });

  test('an earlier version that the user brings back in Drive is one of Paperdesk\'s', () async {
    await begin();
    mark(a);
    await write(a);
    final old = inDrive(), two = mark(a, 600);
    await write(a);
    cloud.replacePdf(old);
    await a.engine.sync();
    expect(stand(a), (PdfStand.stopped, PdfStop.changed), reason: 'it has not been read yet');
    await a.engine.fetchPdf(id(a), folder(a));
    await write(a);
    expect(await marksInDrive(), contains(two));
    expect(green(a), isTrue);
  });

  test('changed before the first mark was made: the new one is the paper', () async {
    await begin();
    cloud.replacePdf(newer);
    await a.engine.sync();
    final one = mark(a);
    await write(a);
    final it = await PdfContents.of(inDrive());
    expect((it.base, it.marks.keys.single), (fingerprintOf(newer), one));
  });

  test('encrypted: stays as it is, and the marks sync', () async {
    final locked = latin1.encode(latin1.decode(paper).replaceFirst('/Root 1 0 R', '/Root 1 0 R /Encrypt 3 0 R'));
    await begin(of: locked);
    final one = mark(a);
    await write(a);
    expect(inDrive(), locked);
    expect(stand(a), (PdfStand.stopped, PdfStop.encrypted));
    await b.engine.sync();
    expect(b.store.rec(id(b), one), isNotNull);
  });

  test('marks of a kind that is not known: nothing is written without them', () async {
    await begin();
    mark(a);
    a.store.put(id(a), Store.newId(), {'k': 'sticker', 'p': 1, 'c': 1});
    await write(a);
    expect(inDrive(), paper);
    expect(stand(a), (PdfStand.stopped, PdfStop.newer));
  });

  test('a late answer from before the upload changes nothing', () async {
    await begin();
    mark(a);
    await a.engine.sync();
    final before = await a.remote.look(remoteId);
    await write(a);
    a.store.applyRemotePdf(before);
    expect(green(a), isTrue);
  });

  // Requests and answers get lost at every step, the app ends in between, and another device writes too. What is in Drive is whole at
  // every moment, a green sign is always true, and in the end every mark is there.
  for (var seed = 0; seed < 40; seed++) {
    test('interrupted anywhere, $seed', () async {
      await begin();
      final rnd = Random(seed), devices = [a, b];
      Device flaky(Device d) => Device(d.name, cloud, faults: Random(seed * 7 + d.name.codeUnitAt(0)));
      for (final d in devices) {
        d.store.close();
      }
      devices.setAll(0, [flaky(a), flaky(b)]);
      (a, b) = (devices[0], devices[1]);
      Future<void> check() async {
        final all = <String>{
          for (final n in cloud.notes)
            for (final r in (n['records'] as List).cast<Map>())
              if (!(r['id'] as String).startsWith('meta:')) r['id'] as String,
        };
        final got = await marksInDrive();
        expect(all.containsAll(got), isTrue);
        for (final d in devices) {
          if (!green(d)) continue;
          final own = {
            for (final m in d.store.markClocks(id(d)))
              if (!m.gone) m.id,
          };
          // Another device may have written since; it knew these marks or is still going to write them.
          if (d.store.doc(id(d))!.driveMd5 == fingerprintOf(inDrive()).md5) expect(got, own);
        }
      }

      for (var step = 0; step < 25; step++) {
        final d = devices[rnd.nextInt(2)];
        d.remote.faultRate = rnd.nextDouble() * 0.5;
        switch (rnd.nextInt(6)) {
          case 0 || 1:
            mark(d, 100 + rnd.nextInt(500));
          case 2:
            d.crash();
          case 3:
            final live = [
              for (final m in d.store.markClocks(id(d)))
                if (!m.gone) m.id,
            ];
            if (live.isNotEmpty) d.store.put(id(d), live[rnd.nextInt(live.length)], null);
          default:
            await Future.wait([
              write(d).catchError((Object e) => e is RemoteUnavailable ? true : throw e),
              if (rnd.nextBool())
                write(devices[0] == d ? b : a).catchError((Object e) => e is RemoteUnavailable ? true : throw e),
            ]);
        }
        await check();
      }
      Device.time += 1000 * 60 * 60 * 24 * 3;
      for (final d in devices) {
        d.remote.faultRate = 0;
      }
      for (var i = 0; i < 3; i++) {
        for (final d in devices) {
          await write(d);
        }
      }
      expect((green(a), green(b)), (true, true));
      await check();
      for (final v in cloud.revisionsOf(remoteId)) {
        final it = await PdfContents.of(Uint8List.fromList(v));
        expect(it.base ?? it.whole, fingerprintOf(paper));
      }
    });
  }
}
