/// Moves changes between the local [Store] and a [Remote].
///
/// Safe to interrupt anywhere: each step is saved before the next begins, and repeating a step that
/// already got through does no harm.
library;

import 'dart:convert';
import 'dart:io' show FileSystemException;

import 'package:path/path.dart' as p;

import '../platform/platform.dart';
import 'folder_sync.dart';
import 'pdf_contents.dart';
import 'pdf_shelf.dart';
import 'records.dart';
import 'remote.dart';
import 'store.dart';
import 'timings.dart';

class SyncEngine {
  SyncEngine(this.store, this.remote, {this.onProblem});

  static const _tokenKey = 'changes_token';

  final Store store;
  final Remote remote;

  /// Told about problems with a single file, which do not stop the rest from syncing.
  final void Function(String message)? onProblem;

  /// Told what a device says about how to reach it. Nothing of that is kept here.
  void Function(List<int> note)? onLive;

  late final _folders = FolderSync(store, remote, (m) => onProblem?.call(m));

  Future<void>? _running;
  bool _again = false;

  /// Fetches, then sends. A call during a run makes that run go round once more, so an edit made
  /// meanwhile is not left waiting.
  Future<void> sync() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _loop().whenComplete(() => _running = null);
  }

  Future<void> _loop() async {
    do {
      _again = false;
      await pull();
      store
        ..followTrash()
        ..clearTrash(connected: true)
        ..folders.settle();
      await push();
      store.clearTrash(connected: true);
    } while (_again);
  }

  // Fetching

  /// Set when this device listens to what the others say they read.
  static const _listensKey = 'listens_reads';

  Future<void> pull() async {
    // An earlier version of the app passed over it, and it is said only once: so after the update all notes files are read once more.
    if (store.kv(_listensKey) == null) {
      store.atomically(() {
        store
          ..forgetNotesRead()
          ..setKv(_tokenKey, null)
          ..setKv(_listensKey, '1');
      });
    }
    store.atomically(() {
      if (_folders.isNew) store.setKv(_tokenKey, null);
    });
    var token = store.kv(_tokenKey);
    while (token != null) {
      final ChangePage page;
      try {
        page = await remote.changes(token);
      } on RemoteTokenExpired {
        token = null;
        break;
      }
      await _take(page.changes);
      // Only now: if anything above failed, the same page is fetched again.
      store.setKv(_tokenKey, page.nextToken);
      if (!page.more) return;
      token = page.nextToken;
    }

    // First run, or the change list no longer reaches back far enough. The new position is taken before
    // listing, so a change made during the listing is seen twice rather than missed.
    final start = await remote.startToken();
    final files = await remote.listAll();
    await _take([for (final f in files) RemoteChange(f.id, f)]);
    final present = {for (final f in files) f.id};
    for (final d in store.allDocs()) {
      if (d.uploaded && d.state != DocState.gone && !present.contains(d.remoteId)) store.markRemoteGone(d.id);
    }
    _folders.listed(present);
    store.setKv(_tokenKey, start);
  }

  Future<void> _take(List<RemoteChange> changes) async {
    // Folders first, so that the papers find theirs.
    for (final c in changes) {
      if (c.file == null) _folders.lost(c.id);
      if (c.file case final f? when f.kind == RemoteKind.folders) await _folders.take(f);
    }
    for (final c in changes) {
      final f = c.file;
      if (f == null) {
        if (store.docByRemote(c.id) case final d? when d.uploaded) store.markRemoteGone(d.id);
      } else if (f.kind == RemoteKind.pdf) {
        store.atomically(() => store.applyRemotePdf(f));
      }
    }
    for (final c in changes) {
      if (c.file case final f? when f.kind == RemoteKind.live && !f.trashed) await _takeLive(f);
    }
    final notes = [
      for (final c in changes)
        if (c.file case final f? when f.kind == RemoteKind.notes && f.pdfId != null) f,
    ];
    // A few at a time: a first run may have hundreds of these small files.
    const lanes = 6;
    for (var i = 0; i < notes.length; i += lanes) {
      await Future.wait(notes.skip(i).take(lanes).map(_takeNotes));
    }
  }

  Future<void> _takeLive(RemoteFile f) async {
    if (onLive == null) return;
    try {
      onLive!(await remote.readNotes(f.id));
    } on RemoteUnavailable {
      rethrow; // no connection, or signed out: that holds for everything
    } catch (_) {
      // Without it two devices do not find each other until it is written anew. The marks must not wait for that.
    }
  }

  Future<void> _takeNotes(RemoteFile f) async {
    if (store.notesVersion(f.id) == f.version) return;
    // Drive counts versions up for its own reasons too, also of the file just sent. The same contents need no reading.
    if (f.md5 != null && f.md5 == store.notesMd5(f.id)) return store.setNotesVersion(f.id, f.version, f.md5);
    final List<int> bytes;
    try {
      bytes = await remote.readNotes(f.id);
    } on RemoteNotFound {
      return;
    }
    final List<Rec> recs;
    String? by;
    try {
      recs = Timings.busy('reading marks from Drive', () {
        final json = jsonDecode(utf8.decode(bytes)) as Map;
        if (json['v'] != 1) throw FormatException('Unknown version ${json['v']}');
        by = json['device'] as String?;
        if (by != null) store.setReads(by!, json['reads'] is int ? json['reads'] as int : 0);
        return [for (final r in json['records'] as List) Rec.fromJson((r as Map).cast())];
      });
    } catch (e) {
      // Not marked as read, so an app version that understands it can still pick it up on a full listing.
      onProblem?.call('Cannot read notes file ${f.name}: $e');
      return;
    }
    // In small portions, with room in between for the pen. Taking a portion twice does no harm, so an interruption does not either.
    const portion = 40;
    final docId = store.atomically(() => store.docForNotes(f.pdfId!));
    if (by != null) store.seenInCloud(docId, by!, recs);
    final news = Timings.busy('reading marks from Drive', () => store.newer(docId, recs));
    if (news.isNotEmpty && !store.knowsSent(docId)) await _askSent(docId);
    for (var i = 0; i < news.length; i += portion) {
      Timings.busy('taking in marks from Drive', () => store.merge(docId, news.skip(i).take(portion)));
      await Future<void>.delayed(Duration.zero);
    }
    store.setNotesVersion(f.id, f.version, f.md5);
  }

  /// Reads in this device's own file what of a paper has been sent, before anything of another device is weighed against it.
  Future<void> _askSent(String docId) async {
    final own = store.doc(docId)!.notesId!;
    var last = '';
    try {
      for (final r in (jsonDecode(utf8.decode(await remote.readNotes(own))) as Map)['records'] as List) {
        final clock = (r as Map)['c'] as String;
        if (Rec.authorOf(clock) == store.device && clock.compareTo(last) > 0) last = clock;
      }
    } on RemoteNotFound {
      // Then nothing is there.
    }
    store.markPushed(docId, 0, last);
  }

  // Sending

  Future<void> push() async {
    await _folders.push();
    // Notes first: they are tiny, and must not wait behind a 50 MB book.
    final docs = store.allDocs().where((d) => d.state != DocState.gone).toList();
    // A new version of the app tells the other devices once what it reads, even if nothing is written here.
    final tell = _said
        ? null
        : docs.where((d) => d.uploaded && store.notesVersion(d.notesId ?? '') != null).firstOrNull;
    for (final d in [...docs.where((d) => d.uploaded), ...docs.where((d) => !d.uploaded)]) {
      try {
        await _pushDoc(d.id, tell: d.id == tell?.id);
      } on RemoteUnavailable {
        rethrow;
      } on RemoteNotFound {
        store.markRemoteGone(d.id);
      } on RemoteException catch (e) {
        onProblem?.call('${store.title(d)}: ${e.message}');
      } on FileSystemException catch (e) {
        onProblem?.call('${store.title(d)}: ${e.message}');
      }
    }
  }

  static const _saidKey = 'said_reads';
  bool get _said => store.kv(_saidKey) == '${PdfContents.reads}';

  Future<void> _pushDoc(String docId, {bool tell = false}) async {
    var d = store.doc(docId)!;
    if (!d.uploaded) {
      if (!d.isHere) return;
      if (d.remoteId == null) store.setRemoteId(docId, await remote.reserveId());
      d = store.doc(docId)!;
      try {
        await remote.createPdf(d.remoteId!, store.title(d), d.path!);
      } on RemoteAlreadyExists {
        // An earlier attempt got through, but the answer was lost.
      }
      store.atomically(
        () => store.applyRemotePdf(
          RemoteFile(
            id: d.remoteId!,
            name: store.title(d),
            kind: RemoteKind.pdf,
            version: '',
            md5: d.driveMd5,
            size: d.size,
          ),
        ),
      );
    }

    d = store.doc(docId)!;
    if (d.editSeq > d.pushedSeq || tell && !_said) await _pushNotes(d);

    // Keep the file's own name and trash state in Drive matching. Only the device whose edit won does
    // this; otherwise two devices could keep undoing each other.
    d = store.doc(docId)!;
    bool mine(String key) => store.rec(docId, key)?.author == store.device;
    final name = mine(Meta.title) && store.title(d) != d.remoteName ? store.title(d) : null;
    // In the Trash of this app its file stays where it is. That of Drive is for what was deleted from there.
    final trashed = d.deleted
        ? (mine(Meta.deleted) && !d.remoteTrashed ? true : null)
        : mine(Meta.trashed) && store.belongsBack(d)
        ? false
        : null;
    if (name != null || trashed != null) {
      final f = await remote.setMeta(d.remoteId!, name: name, trashed: trashed);
      store.atomically(() {
        store
          ..applyRemotePdf(f)
          ..followTrash(only: docId);
      });
    }
  }

  Future<void> _pushNotes(Doc d) async {
    if (d.notesId == null) store.setNotesId(d.id, await remote.reserveId());
    final notesId = store.doc(d.id)!.notesId!;
    // Read together, with no await between them: the count must describe exactly these bytes.
    final seq = store.doc(d.id)!.editSeq, clock = store.lastClock;
    final bytes = Timings.busy('putting marks together for Drive', () => store.notesFile(d.id));
    RemoteFile f;
    if (store.notesVersion(notesId) != null) {
      f = await remote.updateNotes(notesId, bytes);
    } else {
      try {
        f = await remote.createNotes(notesId, d.remoteId!, store.device, bytes);
      } on RemoteAlreadyExists {
        f = await remote.updateNotes(notesId, bytes);
      }
    }
    store.atomically(() {
      store.setNotesVersion(notesId, f.version, f.md5);
      store.markPushed(d.id, seq, clock);
      store.setKv(_saidKey, '${PdfContents.reads}');
    });
  }

  // PDF contents, fetched when a paper is opened

  final _fetches = <String, Future<String>>{};

  /// Brings the PDF that is in the cloud now into [dir] and returns its path. The one from before stays until the new one is complete,
  /// checked and [opens]; if it does not get that far, this fails and nothing has changed.
  Future<String> fetchPdf(
    String docId,
    String dir, {
    Progress? onProgress,
    Future<void> Function(String file)? opens,
  }) => _fetches[docId] ??= _fetch(docId, PdfShelf(store, dir), onProgress, opens).whenComplete(() {
    _fetches.remove(docId);
  });

  Future<String> _fetch(
    String docId,
    PdfShelf shelf,
    Progress? onProgress,
    Future<void> Function(String)? opens,
  ) async {
    final here = await shelf.find(docId);
    if (here != null && !store.doc(docId)!.outdated) return here;
    final part = p.join(shelf.dir, '$docId.part');
    await remote.downloadPdf(store.doc(docId)!.remoteId!, part, onProgress: onProgress);
    try {
      final got = await PdfContents.read(part);
      bool expected() => got.whole.md5 == (store.doc(docId)!.driveMd5 ?? got.whole.md5);
      // Perhaps it has just been changed there, and this device has not heard of it.
      if (!expected()) await pull();
      if (!expected()) throw const RemoteUnavailable('The download was damaged; try again');
      if (here != null && opens != null) {
        try {
          await opens(part);
        } catch (_) {
          store.refuse(docId, got.whole.md5);
          throw const RemoteException('The PDF cannot be opened');
        }
      }
      return await shelf.keep(docId, part, got);
    } finally {
      if (await fileExists(part)) await deleteFile(part);
    }
  }
}
