/// Keeps the PDF in Drive up to date with the marks: it is always made anew from the paper itself and all marks of all devices.
/// When this happens is decided in pdf_schedule.dart.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5;
import 'package:path/path.dart' as p;

import '../platform/platform.dart';
import 'annotation.dart';
import 'fingerprint.dart';
import 'pdf_contents.dart';
import 'pdf_file.dart';
import 'pdf_shelf.dart';
import 'pdf_writer.dart';
import 'remote.dart';
import 'store.dart';
import 'sync_engine.dart';

/// What cloud storage must be able to do for this, besides [Remote].
abstract interface class RemotePdfs {
  /// What is there now.
  Future<RemoteFile> look(String id);

  /// Puts the first [base] bytes of the file [path], followed by [tail], in the place of the PDF, all at once or not at all.
  Future<RemoteFile> replacePdf(
    String id,
    String path,
    Uint8List tail, {
    required Fingerprint base,
    required Fingerprint whole,
    required String marks,
  });

  /// From the oldest to the newest.
  Future<List<({String id, String? md5})>> revisions(String id);
  Future<void> downloadRevision(String id, String revision, String toPath);

  /// Makes another program's PDF the current one again.
  Future<RemoteFile> putBack(String id, String path);
}

/// Why the marks are not put into a PDF.
enum PdfStop {
  encrypted,
  signed,
  damaged,

  /// Another program has changed the PDF in Drive.
  changed,

  /// Marks of Paperdesk are in the paper and cannot be taken out, so they would be there twice.
  inside,

  /// Made by a later version of the app, which this one does not know how to draw.
  newer,
}

enum PdfStand { upToDate, toWrite, stopped }

/// What this device knows about the PDF of one paper in Drive. Kept with the library.
class PdfNote {
  PdfNote._(this._json);
  final Map<String, Object?> _json;

  static PdfNote of(Store store, String docId) => PdfNote._((jsonDecode(store.kv('pdf:$docId') ?? '{}') as Map).cast());
  void save(Store store, String docId) => store.setKv('pdf:$docId', jsonEncode(_json));

  /// The PDF this speaks of, and which marks are in it: '' for none, null if that is not known.
  String? get md5 => _json['md5'] as String?;
  String? get marks => md5 == null ? '' : _json['marks'] as String?;
  int get _version => _json['version'] as int? ?? 0;
  bool get changed => _json['changed'] == true;

  /// An upload after which nobody has looked yet whether another program came in between: the revision before, and what was sent.
  ({String? head, String md5})? get unchecked => switch (_json['unchecked']) {
    {'head': final String? head, 'md5': final String md5} => (head: head, md5: md5),
    _ => null,
  };
  set unchecked(({String? head, String md5})? v) =>
      _json['unchecked'] = v == null ? null : {'head': v.head, 'md5': v.md5};

  /// Why nothing is written, and for which paper or marks that holds.
  (PdfStop, String)? get stop => switch (_json['stop']) {
    [final String why, final String what] => (PdfStop.values.byName(why), what),
    _ => null,
  };
  set stop((PdfStop, String)? v) => _json['stop'] = v == null ? null : [v.$1.name, v.$2];

  /// Marks that are on no page of this PDF.
  int get left => _json['left'] as int? ?? 0;
  set left(int v) => _json['left'] = v;

  /// What was replaced by what the last time, when, and how often already.
  (String, int, int) get wrote => switch (_json['wrote']) {
    [final String what, final int at, final int times] => (what, at, times),
    _ => ('', 0, 0),
  };
  set wrote((String, int, int) v) => _json['wrote'] = [v.$1, v.$2, v.$3];

  /// Whether this is older than what is known already: an answer may come late.
  static bool isPast(Store store, String docId, RemoteFile f) =>
      (int.tryParse(f.version) ?? 1 << 52) < of(store, docId)._version;

  /// Takes in what Drive says about a PDF.
  static void take(Store store, String docId, RemoteFile f) {
    final n = of(store, docId), had = n.md5, d = store.doc(docId)!;
    if (int.tryParse(f.version) case final v?) n._json['version'] = v;
    if (f.md5 == null) return;
    final clean = f.md5 == d.base?.md5 && f.base == null;
    void now(String? marks, {bool changed = false}) => n._json
      ..['md5'] = f.md5
      ..['marks'] = marks
      ..['changed'] = changed;
    if (f.base != null) {
      now(f.marks);
    } else if (clean || had == null && !f.changed) {
      now(''); // the paper as it was added
    } else if (f.changed || had != f.md5) {
      // Without any marks there is nothing to protect it from, and nothing to say.
      now('', changed: n._json['accepted'] != f.md5 && store.markClocks(docId).isNotEmpty);
    }
    n.save(store, docId);
  }

  /// The user wants the PDF that another program has changed.
  static void accept(Store store, String docId) {
    final n = of(store, docId);
    n._json
      ..['accepted'] = n.md5
      ..['changed'] = false
      ..['stop'] = null;
    n.save(store, docId);
  }
}

class DrivePdfs {
  DrivePdfs(this.store, this.remote, this.engine, this.dir, {required this.isOpen, this.opens});

  final Store store;
  final RemotePdfs remote;
  final SyncEngine engine;
  final String dir;

  /// Whether a paper is on the screen: its PDF is then not exchanged for another one.
  final bool Function(String docId) isOpen;
  final Future<void> Function(String file)? opens;

  late final _shelf = PdfShelf(store, dir);

  static final _digests = Expando<Map<String, (int, String)>>();

  /// Names the marks that a paper has now, '' for none.
  static String digest(Store store, String docId) {
    final known = _digests[store] ??= {}, revision = store.revision(docId);
    if (known[docId] case (final r, final d) when r == revision) return d;
    final list = [
      for (final m in store.markClocks(docId))
        if (!m.gone) '${m.id} ${m.clock}\n',
    ];
    final d = list.isEmpty ? '' : '${md5.convert(utf8.encode(list.join()))}';
    known[docId] = (revision, d);
    return d;
  }

  /// How the PDF in Drive stands to the marks that are known here. Does not ask Drive.
  static (PdfStand, PdfStop?) stand(Store store, Doc d) {
    final n = PdfNote.of(store, d.id), now = digest(store, d.id);
    if (n.changed && !_own(d, n.md5)) return (PdfStand.stopped, PdfStop.changed);
    if (n.marks == now && n.unchecked == null && (n.md5 == null || n.md5 == d.driveMd5)) {
      return (PdfStand.upToDate, null);
    }
    if (n.stop case (final why, final what) when what == d.base?.md5 || what == now) return (PdfStand.stopped, why);
    return (PdfStand.toWrite, null);
  }

  /// Whether the PDF with this checksum was read here and is one that Paperdesk wrote, with the paper unharmed in it: an earlier version that
  /// the user has brought back in Drive, for example. Drive's properties then speak of another one.
  static bool _own(Doc d, String? md5) => d.gotMd5 == md5 && d.file == d.base && d.base?.md5 != md5;

  /// Brings the PDF of a paper up to date, if it is not and that is possible. True if there is more to do soon.
  Future<bool> write(String docId) async {
    await engine.sync(); // the marks of the others, and the own ones sent
    var d = store.doc(docId)!;
    if (d.state != DocState.synced) return d.state == DocState.waiting;
    await _look(docId);
    await _settle(docId);
    d = store.doc(docId)!;
    if (stand(store, d).$1 != PdfStand.toWrite) return false;
    final seen = await _look(docId);
    d = store.doc(docId)!;
    if (stand(store, d).$1 != PdfStand.toWrite) return false;

    // The paper that the one in Drive was made of must be the one here.
    final of = seen.base ?? (size: seen.size!, md5: seen.md5!);
    var path = await _shelf.find(docId);
    d = store.doc(docId)!;
    if (path == null) return false; // another device has it
    bool fits() => d.base == of && d.file == d.base || _own(d, seen.md5);
    if (!fits()) {
      if (isOpen(docId)) return true;
      try {
        path = await engine.fetchPdf(docId, dir, opens: opens);
      } on RemoteException {
        d = store.doc(docId)!;
        if (d.refusedMd5 == null || d.refusedMd5 != d.driveMd5) rethrow;
        PdfNote.of(store, docId)
          ..stop = (PdfStop.damaged, digest(store, docId))
          ..save(store, docId);
        return false;
      }
      d = store.doc(docId)!;
      if (d.driveMd5 != seen.md5) return true; // changed again meanwhile
    }

    // Read together, with no await between them.
    final now = digest(store, docId), marks = <DatedMark>[];
    void stop(PdfStop why, String what) => PdfNote.of(store, docId)
      ..stop = (why, what)
      ..save(store, docId);
    for (final r in store.recs(docId)) {
      if (Meta.isMeta(r.id)) continue;
      if (!fits() || d.printed.containsKey(r.id)) {
        stop(PdfStop.inside, now);
        return false;
      }
      if (r.deleted) continue;
      Annotation? a;
      try {
        a = Annotation.fromJson(r.id, r.data!);
      } catch (_) {
        // Not as this version knows it.
      }
      if (a == null) {
        stop(PdfStop.newer, now);
        return false;
      }
      marks.add((mark: a, clock: r.clock));
    }

    // Two devices that do not know the same marks, for whatever reason, must not go on replacing each other's file.
    final n = PdfNote.of(store, docId), step = '${n.marks}>$now';
    final (last, at, times) = n.wrote;
    final again = last == step;
    if (again && store.now - at < const Duration(minutes: 10).inMilliseconds << times.clamp(0, 8)) return true;

    final MarkedPdf made;
    try {
      made = await writeMarks(await readFile(path), d.base!, marks);
    } on PdfRefused catch (e) {
      stop(switch (e.why) {
        PdfRefusal.encrypted => PdfStop.encrypted,
        PdfRefusal.signed => PdfStop.signed,
        PdfRefusal.damaged => PdfStop.damaged,
      }, d.base!.md5);
      return false;
    }

    // That took a while, and so may the upload. What comes in between from now on is found afterwards, by [_settle].
    final before = await _look(docId);
    if (before.md5 != seen.md5) return true;
    PdfNote.of(store, docId)
      ..unchecked = (head: before.head, md5: made.whole.md5)
      ..save(store, docId);
    final done = await remote.replacePdf(d.remoteId!, path, made.tail, base: made.base, whole: made.whole, marks: now);
    if (done.md5 != made.whole.md5) throw const RemoteUnavailable('The PDF did not arrive as it was sent');
    store.atomically(() {
      store.applyRemotePdf(done);
      // Only now: an upload that broke off may be tried again at once.
      PdfNote.of(store, docId)
        ..wrote = (step, store.now, again ? times + 1 : 0)
        ..left = made.left
        ..save(store, docId);
    });
    await _settle(docId);
    // The others may have written marks meanwhile.
    await engine.sync();
    return stand(store, store.doc(docId)!).$1 == PdfStand.toWrite;
  }

  Future<RemoteFile> _look(String docId) async {
    final f = await remote.look(store.doc(docId)!.remoteId!);
    store.atomically(() => store.applyRemotePdf(f));
    return f;
  }

  /// Looks whether another program has put a PDF into Drive between the look before an upload and its end: Drive cannot refuse to replace
  /// it. If so, that one becomes the current one again. Noted before the upload, so this also happens if the app ended meanwhile.
  Future<void> _settle(String docId) async {
    final u = PdfNote.of(store, docId).unchecked;
    if (u == null) return;
    final d = store.doc(docId)!, id = d.remoteId!, list = await remote.revisions(id);
    final own = list.lastIndexWhere((r) => r.md5 == u.md5);
    if (own < 0 && PdfNote.of(store, docId).md5 == u.md5) {
      throw const RemoteUnavailable('Google Drive does not list the new revision yet');
    }
    if (own >= 0) {
      final seen = list.indexWhere((r) => r.id == u.head);
      final from = seen >= 0 && seen < own ? seen + 1 : (own > 0 && seen < 0 ? own - 1 : own);
      for (final r in list.sublist(from, own).reversed) {
        if (r.md5 == u.md5 || r.md5 == d.base?.md5) continue;
        final part = p.join(dir, '$docId.revision');
        try {
          await remote.downloadRevision(id, r.id, part);
          if (d.base != null && (await PdfContents.read(part)).base == d.base) continue; // by another Paperdesk
          final now = await remote.look(id);
          final f = now.changed ? now : await remote.putBack(id, part);
          store.atomically(() => store.applyRemotePdf(f));
          break;
        } finally {
          if (await fileExists(part)) await deleteFile(part);
        }
      }
    }
    PdfNote.of(store, docId)
      ..unchecked = null
      ..save(store, docId);
  }
}
