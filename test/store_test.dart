import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/records.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/core/store.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('the notes file holds what this device wrote, whatever characters it has', () {
    final store = Store(sqlite3.openInMemory());
    addTearDown(store.close);
    final doc = store.addPdf(name: 'a.pdf', path: 'a.pdf', size: 1, md5: 'x');
    expect(jsonDecode(utf8.decode(store.notesFile(doc))), {
      'v': 1,
      'device': store.device,
      'reads': 1,
      'records': <Object>[],
    });
    store
      ..put(doc, 'plain', {
        't': 'x',
        'n': 1.5,
        'l': [1, 2],
      })
      ..put(doc, 'odd "id" \\ ü', {'t': 'Zeile 1\nZeile 2 "quoted" \\ 漢字 🙂 \u0001 \' \u2028'})
      ..put(doc, 'gone', null)
      ..merge(doc, [
        Rec('theirs', store.put(doc, 'mine', {'a': 1}).clock.replaceFirst(store.device, 'other'), {'b': 2}),
      ]);
    final file = jsonDecode(utf8.decode(store.notesFile(doc))) as Map;
    expect((file['v'], file['device']), (1, store.device));
    final got = {for (final r in file['records'] as List) (r as Map)['id']: jsonEncode(r)};
    expect(got, {
      for (final r in store.recs(doc))
        if (r.author == store.device) r.id: jsonEncode(r.toJson()),
    });
    expect(got.keys, containsAll(['plain', 'odd "id" \\ ü', 'gone', 'mine']));
    expect(got.keys, isNot(contains('theirs')));
  });

  test('where a paper stands', () {
    final store = Store(sqlite3.openInMemory());
    addTearDown(store.close);
    final id = store.addPdf(name: 'a.pdf', path: 'a.pdf', size: 1, md5: 'x');
    (DocState, bool, bool) now() => (store.doc(id)!.state, store.doc(id)!.isHere, store.doc(id)!.canSend);
    expect(now(), (DocState.waiting, true, true));
    store
      ..setRemoteId(id, 'r1')
      ..applyRemotePdf(const RemoteFile(id: 'r1', name: 'a.pdf', kind: RemoteKind.pdf, version: '1'));
    expect(now(), (DocState.synced, true, false));
    store.put(id, 'x', {'k': 'a'});
    expect(now(), (DocState.waiting, true, true));
    store.markRemoteGone(id);
    expect(now(), (DocState.gone, true, false), reason: 'there is nowhere to send it');
    // One that another device has added: its marks can be sent without the PDF.
    final other = store.docForNotes('r2');
    store.put(other, 'x', {'k': 'a'});
    expect((store.doc(other)!.isHere, store.doc(other)!.canSend), (false, true));
  });

  test('a library from before the checksums opens, and keeps what it knows', () {
    final db = sqlite3.openInMemory()
      ..execute('CREATE TABLE notes_files(remote_id TEXT PRIMARY KEY, version TEXT NOT NULL) STRICT')
      ..execute("INSERT INTO notes_files VALUES('r1', '7')");
    final store = Store(db);
    addTearDown(store.close);
    expect((store.notesVersion('r1'), store.notesMd5('r1')), ('7', null));
    store.setNotesVersion('r1', '8', 'abc');
    expect((store.notesVersion('r1'), store.notesMd5('r1')), ('8', 'abc'));
  });

  test('only newer records are taken', () {
    final store = Store(sqlite3.openInMemory());
    addTearDown(store.close);
    final doc = store.addPdf(name: 'a.pdf', path: 'a.pdf', size: 1, md5: 'x');
    final old = store.put(doc, 'a', {'n': 1}), now = store.put(doc, 'a', {'n': 2});
    final later = Rec('b', now.clock, {'n': 3});
    expect(store.newer(doc, [old, now, later]).map((r) => r.id), ['b']);
    final before = store.revision(doc);
    store.merge(doc, [old, later]);
    expect(store.revision(doc), before + 1);
    expect(store.writtenSince(doc, before), {'b'});
    store.setMeta(doc, Meta.lastPage, 7);
    expect(store.revision(doc), before + 1, reason: 'the page last read is not a mark');
  });
}
