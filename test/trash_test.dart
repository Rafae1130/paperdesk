import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/pdf_shelf.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/core/store.dart';

import 'fake_remote.dart';
import 'sync_support.dart';

/// A paper that is deleted is in the Trash of the app for 30 days, and its PDF stays in its place in Google Drive. Then, or when it is
/// deleted there as well, the PDF is in the Trash of Drive.
void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('paperdesk_trash'));
  tearDown(() => tmp.deleteSync(recursive: true));

  const day = Duration.millisecondsPerDay;
  late FakeCloud cloud;
  late Device a, b;
  late String onA, onB, there;
  Doc docOf(Device d) => d.store.doc(d == a ? onA : onB)!;

  /// What each device shows: the paper, the paper in the Trash, or nothing.
  String shown(Device d) {
    final now = d.store.docs().where((x) => x.remoteId == there).firstOrNull;
    return now == null
        ? 'nothing'
        : d.store.isTrashed(now)
        ? 'in the Trash'
        : 'the paper';
  }

  Future<void> sync() async {
    for (final d in [a, b, a]) {
      await d.engine.sync();
    }
  }

  Future<void> begin() async {
    cloud = FakeCloud();
    (a, b) = (Device('a', cloud), Device('b', cloud));
    onA = a.add('paper.pdf');
    a.store.put(onA, 'note', {'k': 'note', 't': 'mine'});
    await sync();
    there = docOf(a).remoteId!;
    onB = b.idOf(there);
  }

  Future<void> trashed() async {
    await begin();
    a.store.setMeta(onA, Meta.trashed, true);
    await sync();
  }

  Future<void> deleted() async {
    await trashed();
    a.store.delete(docOf(a));
    await sync();
  }

  test('in the Trash of the app its PDF stays in its place in Drive, and it can be restored', () async {
    await trashed();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['in the Trash', 'in the Trash', false]);
    expect(b.store.daysLeft(docOf(b)), 30);
    Device.time += 12 * day;
    expect(b.store.daysLeft(docOf(b)), 18);
    b.store.setMeta(onB, Meta.trashed, false);
    await sync();
    Device.time += 40 * day;
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['the paper', 'the paper', false]);
  });

  test('after 30 days it is deleted, and in the Trash of Drive', () async {
    await trashed();
    Device.time += 30 * day - 60000;
    await sync();
    expect([shown(a), a.store.daysLeft(docOf(a)), cloud.trashedOf(there)], ['in the Trash', 1, false]);
    Device.time += 120000;
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['nothing', 'nothing', true]);
  });

  test('restored elsewhere meanwhile, it is not deleted by a device that comes back after 30 days', () async {
    await trashed();
    b.remote.online = false;
    a.store.setMeta(onA, Meta.trashed, false);
    Device.time += 31 * day;
    await a.engine.sync();
    await expectLater(b.engine.sync(), throwsA(isA<RemoteUnavailable>()));
    expect(shown(b), 'in the Trash', reason: 'it cannot know yet, and deletes nothing');
    b.remote.online = true;
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['the paper', 'the paper', false]);
  });

  test('deleted from the Trash it is gone on all devices, with its PDF there', () async {
    await trashed();
    final file = docOf(a).path!;
    a.store.delete(docOf(a));
    expect(shown(a), 'nothing', reason: 'at once');
    expect(docOf(a).isHere, isTrue, reason: 'as long as Drive has not heard of it');
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['nothing', 'nothing', true]);
    expect(
      [docOf(a).isHere, a.store.oldFiles],
      [
        false,
        [file],
      ],
      reason: 'it goes when the app starts the next time',
    );
    expect(a.store.docs(), isEmpty);
    expect(a.store.allDocs(), hasLength(1));
  });

  test('taken out of the Trash of Drive it is back, with its marks', () async {
    await deleted();
    cloud.trash(there, false);
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['the paper', 'the paper', false]);
    for (final d in [a, b]) {
      expect(d.store.rec(docOf(d).id, 'note')!.data!['t'], 'mine');
    }
    expect(File(await a.engine.fetchPdf(onA, tmp.path)).existsSync(), isTrue);
    // And it can be deleted once more.
    b.store.setMeta(onB, Meta.trashed, true);
    b.store.delete(docOf(b));
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['nothing', 'nothing', true]);
  });

  test('taken out there before the device that deleted it has looked again', () async {
    await trashed();
    a.store.delete(docOf(a));
    await a.engine.sync();
    cloud.trash(there, false);
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['the paper', 'the paper', false]);
  });

  test('put into the Trash of Drive by hand it is in the Trash here, and comes back with it', () async {
    await begin();
    cloud.trash(there, true);
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['in the Trash', 'in the Trash', true]);
    cloud.trash(there, false);
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['the paper', 'the paper', false]);
    cloud.trash(there, true);
    await sync();
    b.store.setMeta(onB, Meta.trashed, false);
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['the paper', 'the paper', false]);
  });

  test('deleted on one device and restored on the other at the same time, it stays', () async {
    await trashed();
    a.store.delete(docOf(a));
    b.store.setMeta(onB, Meta.trashed, false);
    await sync();
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['the paper', 'the paper', false]);
  });

  test('once Drive has removed it for good, it stays away; added again it is sent as a new one', () async {
    await deleted();
    final source = File('${tmp.path}/again.pdf')..writeAsBytesSync(File(a.store.oldFiles.single).readAsBytesSync());
    cloud.deleteForever(there);
    await sync();
    expect([a.store.docs(), b.store.docs()], [isEmpty, isEmpty]);
    final again = await PdfShelf(a.store, tmp.path).add(XFile(source.path), look: a.engine.pull);
    expect(again, onA);
    await sync();
    final now = a.store.docs().single;
    expect([now.remoteId == there, now.state, now.isHere], [false, DocState.synced, true]);
    expect(b.store.docs().single.remoteId, now.remoteId);
    expect(b.store.rec(b.store.docs().single.id, 'note')!.data!['t'], 'mine');
  });

  test('added again while it is in the Trash of Drive, it is taken out there', () async {
    await deleted();
    final source = File('${tmp.path}/again.pdf')..writeAsBytesSync(File(a.store.oldFiles.single).readAsBytesSync());
    await PdfShelf(a.store, tmp.path).add(XFile(source.path), look: a.engine.pull);
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['the paper', 'the paper', false]);
    expect(docOf(a).isHere, isTrue);
  });

  test('deleted before it was sent, it is sent first', () async {
    cloud = FakeCloud();
    a = Device('a', cloud);
    onA = a.add('paper.pdf');
    a.store.delete(a.store.doc(onA)!);
    expect(a.store.docs(), isEmpty);
    await a.engine.sync();
    expect(cloud.trashedOf(a.store.doc(onA)!.remoteId!), isTrue);
  });

  test('without Drive nothing of it is left', () {
    cloud = FakeCloud();
    a = Device('a', cloud);
    onA = a.add('paper.pdf');
    final other = a.add('other.pdf'), file = a.store.doc(onA)!.path, kept = a.store.doc(other)!.path;
    a.store.put(onA, 'note', {'k': 'note', 't': 'mine'});
    a.store.delete(a.store.doc(onA)!, forGood: true);
    expect(
      [a.store.doc(onA), a.store.recs(onA), a.store.oldFiles],
      [
        isNull,
        isEmpty,
        [file],
      ],
    );

    a.store.setMeta(other, Meta.trashed, true);
    Device.time += 29 * day;
    a.store.clearTrash(connected: false);
    expect(a.store.docs(), hasLength(1));
    Device.time += 2 * day;
    a.store.clearTrash(connected: false);
    expect(
      [a.store.allDocs(), a.store.oldFiles],
      [
        isEmpty,
        [file, kept],
      ],
    );
  });

  test('an earlier version has put it into the Trash of Drive at once: restored, it is taken out', () async {
    await begin();
    a.store.setMeta(onA, Meta.trashed, true);
    cloud.trash(there, true);
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['in the Trash', 'in the Trash', true]);
    b.store.setMeta(onB, Meta.trashed, false);
    await sync();
    expect([shown(a), shown(b), cloud.trashedOf(there)], ['the paper', 'the paper', false]);
  });
}
