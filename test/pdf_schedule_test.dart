import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/drive_pdf.dart';
import 'package:paperdesk/core/fingerprint.dart';
import 'package:paperdesk/core/pdf_contents.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/pdf_schedule.dart';
import 'package:paperdesk/sync_schedule.dart';

import '../tool/marked_pdf.dart' show makePaper;
import 'fake_remote.dart';
import 'sync_support.dart';

/// When the PDF in Drive is written, and what the sign in front of a paper says.
void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('paperdesk_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  const idle = Duration(milliseconds: 600);
  final paper = makePaper();
  const stroke = {
    'k': 'ink',
    'p': 1,
    'c': 0xFFD32F2F,
    'w': 3.0,
    's': [
      [100, 500, 300, 520],
    ],
  };

  late FakeCloud cloud;
  late Device a;
  late SyncSchedule sync;
  late PdfSchedule pdfs;
  late String doc;
  Doc d() => a.store.doc(doc)!;
  PaperSign sign() => pdfs.sign(d());
  Future<int> marksInDrive() async =>
      (await PdfContents.of(Uint8List.fromList(cloud.revisionsOf(d().remoteId!).last))).marks.length;

  Future<void> until(PaperSign want) async {
    for (var i = 0; i < 400 && sign() != want; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(sign(), want);
  }

  void start() {
    sync = SyncSchedule(a.store);
    pdfs = PdfSchedule(a.store, sync, idle: idle);
    addTearDown(() {
      pdfs.close();
      sync.close();
    });
    pdfs.begin(DrivePdfs(a.store, a.remote, a.engine, tmp.path, isOpen: pdfs.isOpen));
  }

  void begin() {
    cloud = FakeCloud();
    a = Device('a', cloud);
    final file = File('${tmp.path}/paper.pdf')..writeAsBytesSync(paper);
    doc = a.store.addPdf(name: 'paper.pdf', path: file.path, size: paper.length, md5: fingerprintOf(paper).md5);
    start();
  }

  test('from a mark to the green sign, offline and back, and what was left over at the next start', () async {
    begin();
    expect(sign(), PaperSign.off);
    sync.begin(a.engine);
    await until(PaperSign.done);
    a.store.put(doc, Store.newId(), stroke);
    expect(sign(), PaperSign.waiting, reason: 'at once');
    await sync.atOnce();
    expect((d().state, sign(), await marksInDrive()), (DocState.synced, PaperSign.waiting, 0));
    await until(PaperSign.done);
    expect(await marksInDrive(), 1);

    a.remote.online = false;
    a.store.put(doc, Store.newId(), stroke);
    await sync.now();
    expect(sign(), PaperSign.offline);
    await Future<void>.delayed(idle * 2);
    expect(sign(), PaperSign.offline);
    a.remote.online = true;
    await sync.atOnce();
    await until(PaperSign.done);
    expect(await marksInDrive(), 2);

    a.store.put(doc, Store.newId(), stroke);
    await sync.now();
    pdfs.close();
    sync.close();
    await Future<void>.delayed(
      const Duration(milliseconds: 50),
    ); // messages about the last changes are still on their way
    a.crash();
    start();
    sync.begin(a.engine);
    await until(PaperSign.done);
    expect(await marksInDrive(), 3);
  });

  test('a device with an earlier version is waited for, but not for ever', () async {
    begin();
    final old = Device('old', cloud);
    await a.engine.sync();
    await old.engine.sync();
    old.store.put(old.store.docs().single.id, Store.newId(), stroke);
    await old.engine.sync();
    cloud.rewriteNotes((f) => {...f}..remove('reads')); // as the version online writes them
    sync.begin(a.engine);
    await until(PaperSign.otherDevice);
    expect(pdfs.oldDevices, hasLength(1));
    pdfs.closed(doc);
    await Future<void>.delayed(idle * 6);
    expect(await marksInDrive(), 0);
    pdfs.leaveOut();
    await until(PaperSign.done);
    expect(await marksInDrive(), 1);
  });

  test('not used for 30 days, it is no longer waited for', () async {
    begin();
    final old = Device('old', cloud);
    await a.engine.sync();
    await old.engine.sync();
    old.store.put(old.store.docs().single.id, Store.newId(), stroke);
    await old.engine.sync();
    cloud.rewriteNotes((f) => {...f}..remove('reads'));
    Device.time += PdfSchedule.forgotten.inMilliseconds;
    sync.begin(a.engine);
    await sync.atOnce();
    expect(sign(), PaperSign.waiting);
    await until(PaperSign.done);
    expect(cloud.count(RemoteKind.pdf), 1);
    expect(await marksInDrive(), 1);
  });
}
