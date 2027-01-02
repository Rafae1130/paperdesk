/// The local library. Every edit is committed here first; the network is never waited for.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:sqlite3/common.dart';

import 'drive_pdf.dart';
import 'fingerprint.dart';
import 'folders.dart';
import 'pdf_contents.dart';
import 'records.dart';
import 'remote.dart';
import 'words.dart';

/// Record IDs for facts about the paper itself; any other ID is an annotation.
abstract final class Meta {
  static const title = 'meta:title';

  /// The paper's folder: its name for the versions that know nothing else, and its number. See [Folders].
  static const folder = 'meta:folder';
  static const tags = 'meta:tags';
  static const favourite = 'meta:fav';
  static const lastPage = 'meta:page';
  static const trashed = 'meta:trashed';

  /// Deleted from the Trash. Holds only for a paper that has been in it since: see [Doc.deleted].
  static const deleted = 'meta:deleted';

  static bool isMeta(String recId) => recId.startsWith('meta:');
}

/// Where a paper stands between this device and the cloud.
enum DocState {
  /// Deleted in the cloud, and kept here.
  gone,

  /// Something of it, or all, has not been sent yet.
  waiting,
  synced,
}

class Doc {
  Doc._(Row r)
    : id = r['id'] as String,
      remoteId = r['remote_id'] as String?,
      fileName = r['name'] as String,
      size = r['size'] as int?,
      driveMd5 = r['md5'] as String?,
      base = _digest(r['base_size'], r['base_md5']),
      file = _digest(r['file_size'], r['file_md5']),
      gotMd5 = r['got_md5'] as String?,
      refusedMd5 = r['refused_md5'] as String?,
      printed = r['printed'] == null ? const {} : (jsonDecode(r['printed'] as String) as Map).cast(),
      path = r['path'] as String?,
      uploaded = r['uploaded'] == 1,
      remoteTrashed = r['remote_trashed'] == 1,
      remoteGone = r['remote_gone'] == 1,
      deleted = r['deleted'] == 1,
      remoteName = r['remote_name'] as String?,
      editSeq = r['edit_seq'] as int,
      pushedSeq = r['pushed_seq'] as int,
      notesId = r['notes_id'] as String?;

  final String id, fileName;
  final String? remoteId, remoteName, notesId;

  /// The PDF on this device, or null when only its entry is known here.
  final String? path;

  // Three things that may differ: the paper itself, what this device has stored, and what lies in Drive now.

  /// The paper without marks of Paperdesk that are in the file (see pdf_contents.dart). Which paper this is goes by it. Null until this
  /// device has seen the PDF, or the cloud has told.
  final Fingerprint? base;

  /// What lies at [path]: the base, or the whole file where nothing can be taken out of it. Null if a version from before 2027 put it
  /// there, until it is opened again.
  final Fingerprint? file;

  /// The PDF in Drive; before it is uploaded, the one that will be.
  final String? driveMd5;
  final int? size;

  /// The PDF in Drive that [file] came from.
  final String? gotMd5;

  /// One in Drive that cannot be opened.
  final String? refusedMd5;

  /// Marks that are in the pages of [file] already, so they must not be drawn again; with their clocks where the file tells them.
  final Map<String, String?> printed;
  final bool uploaded, remoteTrashed, remoteGone;

  /// It was in the Trash of this app and has been deleted from there. Nothing shows it any more, and its PDF belongs into the Trash of
  /// Google Drive, which keeps it for a while. Whoever takes it out there has it back with its marks: so the entry stays.
  final bool deleted;
  final int editSeq, pushedSeq;

  DocState get state => remoteGone
      ? DocState.gone
      : uploaded && editSeq <= pushedSeq
      ? DocState.synced
      : DocState.waiting;

  bool get pending => state == DocState.waiting;

  /// Which paper this is, by what is in it: the same on all devices, which each have IDs of their own.
  String get content => base?.md5 ?? file?.md5 ?? driveMd5 ?? id;

  /// Its PDF is on this device.
  bool get isHere => path != null;

  /// Drive has another PDF than the one this device has stored.
  bool get outdated => isHere && file != null && driveMd5 != null && driveMd5 != gotMd5;

  static Fingerprint? _digest(Object? size, Object? md5) =>
      size is int && md5 is String ? (size: size, md5: md5) : null;

  /// Something waits, and this device has what it takes to send it.
  bool get canSend => pending && (uploaded || isHere);
}

class Store {
  Store(this._db, {int Function()? now}) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _db.execute('PRAGMA journal_mode = WAL');
    // An edit reported as saved must survive a power cut.
    _db.execute('PRAGMA synchronous = FULL');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS docs(
        id TEXT PRIMARY KEY, remote_id TEXT UNIQUE, name TEXT NOT NULL, size INTEGER, md5 TEXT, path TEXT,
        uploaded INTEGER NOT NULL DEFAULT 0, remote_trashed INTEGER NOT NULL DEFAULT 0,
        remote_gone INTEGER NOT NULL DEFAULT 0, remote_name TEXT,
        edit_seq INTEGER NOT NULL DEFAULT 0, pushed_seq INTEGER NOT NULL DEFAULT 0, notes_id TEXT) STRICT;
      CREATE TABLE IF NOT EXISTS recs(
        doc TEXT NOT NULL, id TEXT NOT NULL, clock TEXT NOT NULL, data TEXT,
        PRIMARY KEY(doc, id)) STRICT, WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS notes_files(remote_id TEXT PRIMARY KEY, version TEXT NOT NULL) STRICT;
      CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, v TEXT) STRICT;
      CREATE TABLE IF NOT EXISTS devices(id TEXT PRIMARY KEY, reads INTEGER NOT NULL) STRICT;
      CREATE TABLE IF NOT EXISTS carried(
        doc TEXT NOT NULL, id TEXT NOT NULL, clock TEXT NOT NULL, sent INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(doc, id)) STRICT, WITHOUT ROWID;
    ''');
    // Libraries made by earlier versions lack these. An earlier version can still use a library that has them.
    for (final (table, column, type) in const [
      ('notes_files', 'md5', 'TEXT'),
      ('docs', 'base_size', 'INTEGER'),
      ('docs', 'base_md5', 'TEXT'),
      ('docs', 'file_size', 'INTEGER'),
      ('docs', 'file_md5', 'TEXT'),
      ('docs', 'got_md5', 'TEXT'),
      ('docs', 'refused_md5', 'TEXT'),
      ('docs', 'printed', 'TEXT'),
      ('docs', 'pushed_clock', 'TEXT'),
      ('docs', 'trash', 'TEXT'),
      ('recs', 'seen', 'TEXT'),
    ]) {
      if (!_db.select('PRAGMA table_info($table)').any((c) => c['name'] == column)) {
        _db.execute('ALTER TABLE $table ADD COLUMN $column $type');
        // What of a paper with edits that wait is in the cloud, only its file there can tell: see [knowsSent].
        if (column == 'pushed_clock') {
          _db.execute(
            "UPDATE docs SET pushed_clock = (SELECT v FROM kv WHERE k = 'clock') WHERE pushed_seq >= edit_seq",
          );
        }
      }
    }
    var device = kv('device');
    if (device == null) setKv('device', device = newId());
    _clock = HlcClock(device);
    if (kv('clock') case final last?) _clock.last = last;
    folders = Folders(this, _db);
    _db.execute('CREATE TABLE IF NOT EXISTS ai_text(md5 TEXT PRIMARY KEY, pages TEXT NOT NULL) STRICT, WITHOUT ROWID');
  }

  late final Folders folders;

  // The text of papers for the chats, page by page, by [Doc.content]. Read once from the PDF. Stays on this device.

  List<String>? aiText(String content) {
    final row = _db.select('SELECT pages FROM ai_text WHERE md5 = ?', [content]).firstOrNull;
    return row == null ? null : (jsonDecode(row['pages'] as String) as List).cast<String>();
  }

  void cacheAiText(String content, List<String> pages) =>
      _db.execute('INSERT OR REPLACE INTO ai_text(md5, pages) VALUES(?, ?)', [content, jsonEncode(pages)]);

  /// Forgets that of papers whose PDF is gone.
  void tidyAiText() => _db.execute(
    'DELETE FROM ai_text WHERE md5 NOT IN (SELECT coalesce(base_md5, file_md5, md5, id) FROM docs WHERE path IS NOT NULL)',
  );

  final CommonDatabase _db;
  final int Function() _now;
  late final HlcClock _clock;
  final _changes = StreamController<String>.broadcast();

  String get device => _clock.device;

  /// IDs of papers whose entry or records changed.
  Stream<String> get changes => _changes.stream;

  static final _random = math.Random.secure();
  static String newId() => [for (var i = 0; i < 16; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

  String? kv(String key) => _db.select('SELECT v FROM kv WHERE k = ?', [key]).firstOrNull?['v'] as String?;
  void setKv(String key, String? value) => _db.execute('INSERT OR REPLACE INTO kv(k, v) VALUES(?, ?)', [key, value]);
  void dropKv(String key) => _db.execute('DELETE FROM kv WHERE k = ?', [key]);

  /// Everything kept under keys that begin with [prefix].
  Map<String, String> kvWith(String prefix) => {
    for (final r in _db.select('SELECT k, v FROM kv WHERE k >= ? AND k < ? AND v IS NOT NULL', [
      prefix,
      _after(prefix),
    ]))
      r['k'] as String: r['v'] as String,
  };
  static String _after(String prefix) =>
      prefix.substring(0, prefix.length - 1) + String.fromCharCode(prefix.codeUnitAt(prefix.length - 1) + 1);

  int _depth = 0;

  /// Runs [fn] so that all of its writes land or none do.
  T atomically<T>(T Function() fn) {
    if (_depth > 0) return fn();
    _db.execute('BEGIN IMMEDIATE');
    _depth++;
    try {
      final result = fn();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK');
      // The rolled-back clock must not stay ahead of the saved one.
      _clock.last = kv('clock') ?? _clock.last;
      folders.stale();
      rethrow;
    } finally {
      _depth--;
    }
  }

  // Papers

  static const _docs =
      "SELECT d.*, EXISTS(SELECT 1 FROM recs t JOIN recs x ON x.doc = t.doc AND x.id = '${Meta.deleted}' "
      "WHERE t.doc = d.id AND t.id = '${Meta.trashed}' AND t.data ->> 'v' = 1 AND x.data ->> 'v' = 1 AND x.clock > t.clock) "
      'AS deleted FROM docs d';

  List<Doc> docs() => [
    for (final d in allDocs())
      if (!d.deleted) d,
  ];

  /// With those that were deleted from the Trash.
  List<Doc> allDocs() => [for (final r in _db.select('$_docs ORDER BY rowid')) Doc._(r)];

  Doc? doc(String id) => _db.select('$_docs WHERE id = ?', [id]).map(Doc._).firstOrNull;

  /// Every entry of the paper with this [Doc.content]: it may be in the library twice.
  List<Doc> withContent(String content) => [
    for (final r in _db.select('$_docs WHERE ?1 IN (base_md5, file_md5, md5, id) ORDER BY rowid', [content])) Doc._(r),
  ];

  Doc? docByRemote(String remoteId) => _db.select('$_docs WHERE remote_id = ?', [remoteId]).map(Doc._).firstOrNull;

  /// The paper with this base; or the one whose PDF in Drive is this very file, if its base is not known here.
  Doc? docByBase(Fingerprint base) => _db
      .select('$_docs WHERE base_md5 = ?1 OR md5 = ?1 ORDER BY deleted, base_md5 IS ?1 DESC', [base.md5])
      .map(Doc._)
      .firstOrNull;

  /// [base] and [printed] as in [Doc]; without them there are no marks in the file.
  String addPdf({
    required String name,
    required String path,
    required int size,
    required String md5,
    String? id,
    Fingerprint? base,
    Map<String, String?> printed = const {},
  }) {
    final docId = id ?? newId(), file = (size: size, md5: md5);
    atomically(() {
      _db.execute('INSERT INTO docs(id, name, size, md5) VALUES(?, ?, ?, ?)', [docId, name, size, md5]);
      setStored(docId, path, file: file, base: base ?? file, from: md5, printed: printed);
    });
    return docId;
  }

  static const _leftKey = 'old_files';

  /// Notes what this device has stored of a paper, and where. [from] is the checksum of the PDF in Drive that it was made of.
  void setStored(
    String docId,
    String path, {
    required Fingerprint file,
    required Fingerprint base,
    required String? from,
    Map<String, String?> printed = const {},
  }) {
    atomically(() {
      if (doc(docId)?.path case final old? when old != path) setKv(_leftKey, jsonEncode([...oldFiles, old]));
      _db.execute(
        'UPDATE docs SET path = ?, file_size = ?, file_md5 = ?, base_size = ?, base_md5 = ?, got_md5 = ?, printed = ? WHERE id = ?',
        [path, file.size, file.md5, base.size, base.md5, from, printed.isEmpty ? null : jsonEncode(printed), docId],
      );
    });
    _changes.add(docId);
  }

  /// PDFs that newer ones have replaced. They may still be on the screen, so they go when the app starts the next time.
  List<String> get oldFiles =>
      ((jsonDecode(kv(_leftKey) ?? '[]') as List).cast<String>().toSet()
            ..removeAll([for (final d in allDocs()) ?d.path]))
          .toList();
  void forgetOldFiles() => setKv(_leftKey, null);

  /// The PDF in Drive with this checksum cannot be opened: the one stored here stays in use.
  void refuse(String docId, String? md5) => _db.execute('UPDATE docs SET refused_md5 = ? WHERE id = ?', [md5, docId]);

  String title(Doc d) => meta(d.id, Meta.title) as String? ?? d.fileName;
  bool isTrashed(Doc d) => meta(d.id, Meta.trashed) as bool? ?? d.remoteTrashed;

  // The Trash. A paper stays in it for [trashDays], and its PDF where it is in Drive. Then, or when the user deletes it there, it is gone from
  // the app, and the PDF is put into the Trash of Drive, which keeps it for as long again.

  static const trashDays = 30;

  /// When a paper came into the Trash; null if that is not written down.
  int? _trashedAt(String docId) => switch (rec(docId, Meta.trashed)) {
    final r? when r.data?['v'] == true => int.parse(r.clock.substring(0, 13)),
    _ => null,
  };

  /// For how many days a paper stays in the Trash, 1 on the last.
  int daysLeft(Doc d) {
    final at = _trashedAt(d.id);
    if (at == null) return trashDays;
    return (trashDays - (now - at) / Duration.millisecondsPerDay).ceil().clamp(1, trashDays);
  }

  /// Out of the app. [forGood]: nothing of it is in Drive, and nothing will be.
  void delete(Doc d, {bool forGood = false}) {
    atomically(() {
      if (meta(d.id, Meta.trashed) != true) setMeta(d.id, Meta.trashed, true);
      setMeta(d.id, Meta.deleted, true);
      if (forGood && !d.uploaded) _forget(d);
    });
    _changes.add(d.id);
  }

  void _forget(Doc d) {
    _leave(d);
    for (final table in ['recs', 'carried']) {
      _db.execute('DELETE FROM $table WHERE doc = ?', [d.id]);
    }
    _db.execute('DELETE FROM docs WHERE id = ?', [d.id]);
    folders.stale();
  }

  /// Its PDF on this device goes when the app starts the next time.
  void _leave(Doc d) {
    if (d.path case final path?) setKv(_leftKey, jsonEncode([...oldFiles, path]));
    _db.execute('UPDATE docs SET path = NULL WHERE id = ?', [d.id]);
  }

  /// Deletes what has been in the Trash long enough, and lets go of the PDFs that Drive has in its own Trash. Without Drive a paper that is
  /// deleted is gone at once.
  void clearTrash({required bool connected}) {
    for (final d in allDocs()) {
      if (d.deleted) {
        if (!connected && !d.uploaded) {
          atomically(() => _forget(d));
          _changes.add(d.id);
        } else if (d.isHere && (d.remoteTrashed || d.remoteGone)) {
          atomically(() => _leave(d));
        }
      } else if (isTrashed(d)) {
        final at = _trashedAt(d.id);
        // Put into the Trash of Drive by hand: from now on.
        if (at == null) {
          setMeta(d.id, Meta.trashed, true);
        } else if (now - at >= trashDays * Duration.millisecondsPerDay) {
          delete(d, forGood: !connected);
        }
      }
    }
  }

  /// Follows what the user does with Drive's own Trash in Drive itself: what is put there is in the Trash here too, and what is taken out is
  /// back. To be called when the notes that came with it have been read: a device says there that it deletes before it does. [only]: one.
  ///
  /// A device that did it, and one that has undone it since, must not be taken for the user. So `docs.trash` says for each paper whether it
  /// was in there when last looked at, by which record here, and the last deletion that was seen carried out.
  void followTrash({String? only}) {
    for (final row in _db.select(
      "SELECT id, trash FROM docs WHERE (remote_trashed = 1 OR trash IS NULL OR trash LIKE '1%') AND (?1 IS NULL OR id = ?1)",
      [only],
    )) {
      final d = doc(row['id'] as String)!, old = row['trash'] as String?;
      var [was, by, done] = old?.split('|') ?? ['', '', ''];
      atomically(() {
        final deletion = rec(d.id, Meta.deleted);
        String why() => d.deleted
            ? deletion!.clock
            : isTrashed(d)
            ? rec(d.id, Meta.trashed)?.clock ?? 'drive'
            : '';
        final there = d.remoteTrashed;
        if (there) {
          final carriedOut = deletion != null && deletion.clock != done;
          if (was == '0' && why() == '' && !carriedOut) setMeta(d.id, Meta.trashed, true); // by the user
          if (d.deleted || was != '1' && carriedOut) {
            by = deletion!.clock;
          } else if (by == '' || by != deletion?.clock) {
            by = why();
          }
          done = deletion?.clock ?? '';
        } else {
          if (was == '1' && by != '' && by == why()) setMeta(d.id, Meta.trashed, false); // by the user
          by = '';
        }
        final now = '${there ? 1 : 0}|$by|$done';
        if (now != old) _db.execute('UPDATE docs SET trash = ? WHERE id = ?', [now, d.id]);
      });
    }
  }

  /// A device put the PDF into Drive's own Trash, and the paper is no longer deleted: it has been restored, perhaps to be put into the
  /// Trash of this app once more, where its PDF stays in its place.
  bool belongsBack(Doc d) {
    if (!d.remoteTrashed || d.deleted) return false;
    if (!isTrashed(d)) return true;
    final by = (_db.select('SELECT trash FROM docs WHERE id = ?', [d.id]).single['trash'] as String?)?.split('|')[1];
    return by != null && by != '' && by == rec(d.id, Meta.deleted)?.clock;
  }

  /// Google Drive has removed it for good, and the user adds it again: it is sent as a new one.
  void sendAnew(String docId) => _db.execute(
    "UPDATE docs SET remote_id = NULL, uploaded = 0, remote_trashed = 0, trash = NULL, remote_gone = 0, remote_name = NULL, "
    "notes_id = NULL, edit_seq = edit_seq + 1, pushed_seq = 0, pushed_clock = '' WHERE id = ?",
    [docId],
  );

  // Records

  Object? meta(String docId, String key) => rec(docId, key)?.data?['v'];
  void setMeta(String docId, String key, Object value) => put(docId, key, {'v': value});

  Rec? rec(String docId, String recId) =>
      _db.select('SELECT * FROM recs WHERE doc = ? AND id = ?', [docId, recId]).map(_rec).firstOrNull;

  List<Rec> recs(String docId) => [
    for (final r in _db.select('SELECT * FROM recs WHERE doc = ?', [docId])) _rec(r),
  ];

  /// Records whose IDs begin with [prefix], deleted ones too, oldest first: of one paper, or of all.
  List<({String doc, Rec rec})> recsWith(String prefix, {String? docId}) => [
    for (final r in _db.select(
      'SELECT r.* FROM docs d CROSS JOIN recs r ON r.doc = d.id AND r.id >= ?1 AND r.id < ?2 WHERE ?3 IS NULL OR d.id = ?3 '
      'ORDER BY r.clock',
      [prefix, _after(prefix), docId],
    ))
      (doc: r['doc'] as String, rec: _rec(r)),
  ];

  /// Whether all of these marks are known here, as they are there or newer. A deleted one is known too.
  bool hasAll(String docId, Map<String, String?> marks) {
    for (final MapEntry(key: id, value: clock) in marks.entries) {
      final mine = _db.select('SELECT clock FROM recs WHERE doc = ? AND id = ?', [docId, id]).firstOrNull;
      if (mine == null || (mine['clock'] as String).compareTo(clock ?? '') < 0) return false;
    }
    return true;
  }

  /// How many annotations a paper has.
  int marks(String docId) =>
      _db.select("SELECT count(*) AS n FROM recs WHERE doc = ? AND data IS NOT NULL AND id NOT LIKE 'meta:%'", [
            docId,
          ]).single['n']
          as int;

  static Rec _rec(Row r) => Rec(
    r['id'] as String,
    r['clock'] as String,
    r['data'] == null ? null : (jsonDecode(r['data'] as String) as Map).cast<String, Object?>(),
    seen: r['seen'] == null ? null : (jsonDecode(r['seen'] as String) as Map).cast<String, String>(),
  );

  /// The marks of each paper written since the app was started, in order.
  final _written = <String, List<String>>{};

  /// Goes up by one with every mark written, but not with facts about the paper such as the last page read. Tells a reader whether
  /// anything but its own edits came in.
  int revision(String docId) => _written[docId]?.length ?? 0;

  /// Goes up with every fact about the paper that is written (`meta:`), and not with marks.
  int facts(String docId) => _facts[docId] ?? 0;
  final _facts = <String, int>{};

  /// The marks written after [revision] had this value.
  Set<String> writtenSince(String docId, int revision) => {...?_written[docId]?.skip(revision)};

  /// Saves a local edit; null [data] deletes. Returns the record as stored.
  Rec put(String docId, String recId, Map<String, Object?>? data) {
    final saved = atomically(() {
      final words = hasWords(data) || data == null && !Meta.isMeta(recId);
      final r = Rec(
        recId,
        _clock.next(_now()),
        data,
        seen: words ? seenIn(data, before: rec(docId, recId), device: device) : null,
      );
      setKv('clock', _clock.last);
      _writeRec(docId, r);
      _db.execute('UPDATE docs SET edit_seq = edit_seq + 1 WHERE id = ?', [docId]);
      return r;
    });
    _changes.add(docId);
    return saved;
  }

  /// No edit here is later than this.
  String get lastClock => _clock.last;

  /// The clock for an edit made now.
  String stamp() {
    final clock = _clock.next(_now());
    setKv('clock', _clock.last);
    return clock;
  }

  /// Notes the clock of another record, so that later edits here are newer.
  void observe(String clock) {
    _clock.observe(clock);
    setKv('clock', _clock.last);
  }

  /// Tells everybody that something changed that belongs to no single paper.
  void announce(String what) => _changes.add(what);

  /// Writes a record of this device with the clock that it has: for what follows from something else, and is no edit of the user.
  void restate(String docId, Rec r) {
    atomically(() {
      observe(r.clock);
      _writeRec(docId, r);
      _db.execute('UPDATE docs SET edit_seq = edit_seq + 1 WHERE id = ?', [docId]);
    });
    _changes.add(docId);
  }

  /// Takes in another device's records, keeping the newer version of each, and the words of both (words.dart).
  void merge(String docId, Iterable<Rec> incoming) {
    var changed = false;
    atomically(() {
      for (final r in incoming) {
        _clock.observe(r.clock);
        final mine = _db.select('SELECT clock FROM recs WHERE doc = ? AND id = ?', [docId, r.id]).firstOrNull;
        final order = (mine?['clock'] as String? ?? '').compareTo(r.clock);
        if (order == 0) continue;
        if (mine != null && (r.deleted || ofWords(r))) {
          if (rec(docId, r.id)! case final here when ofWords(here) || ofWords(r)) {
            if (_together(docId, here, r)) changed = true;
            continue;
          }
        }
        if (order > 0) continue;
        _writeRec(docId, r);
        changed = true;
      }
      setKv('clock', _clock.last);
    });
    if (changed) _changes.add(docId);
  }

  /// Writes what two versions of a note come to. False if there is nothing new.
  bool _together(String docId, Rec here, Rec there) {
    final (older, newer) = here.clock.compareTo(there.clock) < 0 ? (here, there) : (there, here);
    // An earlier version of the app does not say what it knew. It cannot know what never left this device.
    final sent =
        _db.select('SELECT pushed_clock FROM docs WHERE id = ?', [docId]).firstOrNull?['pushed_clock'] as String? ?? '';
    final now = together(older, newer, unsent: (c) => Rec.authorOf(c) == device && Rec.timeOf(c).compareTo(sent) > 0);
    if (now.same) {
      if (newer == there) {
        _writeRec(docId, Rec(newer.id, newer.clock, newer.data, seen: now.seen));
        return true;
      }
      // What is known from now on counts for the next edit here, but makes no new version, and nobody need look at the mark again.
      _db.execute('UPDATE recs SET seen = ? WHERE doc = ? AND id = ?', [jsonEncode(now.seen), docId, here.id]);
      return false;
    }
    _writeRec(docId, Rec(newer.id, _clock.next(_now()), now.data, seen: now.seen));
    _db.execute('UPDATE docs SET edit_seq = edit_seq + 1 WHERE id = ?', [docId]);
    return true;
  }

  // Marks that came straight from another device (live_papers.dart) are its own to send to the cloud. But it may be gone before it does
  // that, and for long. So they are "carried" here until they are seen in its file there.

  /// Takes in records that did not come from the cloud.
  void mergeLive(String docId, List<Rec> incoming) => atomically(() {
    // Right after the update from an earlier version it may not be known what of the notes here was sent. What came of them elsewhere
    // waits for the cloud then, which tells both.
    if (!knowsSent(docId)) incoming = incoming.where((r) => !r.deleted && !ofWords(r)).toList();
    for (final r in incoming) {
      // One by one: these are few, and going through all marks of a full page for each stroke would be felt.
      final mine = _db.select('SELECT clock FROM recs WHERE doc = ? AND id = ?', [docId, r.id]).firstOrNull;
      if (r.author == device || mine != null && (mine['clock'] as String).compareTo(r.clock) >= 0) continue;
      _db.execute('INSERT OR REPLACE INTO carried(doc, id, clock) VALUES(?, ?, ?)', [docId, r.id, r.clock]);
    }
    merge(docId, incoming);
  });

  /// [recs] are in the file that the device [by] has in the cloud.
  void seenInCloud(String docId, String by, List<Rec> recs) {
    final mine = {
      for (final r in _db.select('SELECT id, clock FROM carried WHERE doc = ? AND substr(clock, ?) = ?', [
        docId,
        HlcClock.prefixLength + 2,
        by,
      ]))
        r['id'] as String: r['clock'] as String,
    };
    final there = [
      for (final r in recs)
        if (mine[r.id] case final clock? when clock.compareTo(r.clock) <= 0) r.id,
    ];
    if (there.isEmpty) return;
    atomically(() {
      for (final id in there) {
        _db.execute('DELETE FROM carried WHERE doc = ? AND id = ?', [docId, id]);
      }
    });
  }

  /// Sends what is still carried of a paper to the cloud, in this device's own file.
  void sendCarried(String docId) {
    final any = atomically(() {
      _db.execute(
        'DELETE FROM carried WHERE doc = ?1 AND NOT EXISTS '
        '(SELECT 1 FROM recs r WHERE r.doc = carried.doc AND r.id = carried.id AND r.clock = carried.clock)',
        [docId],
      );
      _db.execute('UPDATE carried SET sent = 1 WHERE doc = ? AND sent = 0', [docId]);
      if (_db.updatedRows == 0) return false;
      _db.execute('UPDATE docs SET edit_seq = edit_seq + 1 WHERE id = ?', [docId]);
      return true;
    });
    if (any) _changes.add(docId);
  }

  /// Papers of which something is carried that this device has not sent either.
  List<String> get carrying => [
    for (final r in _db.select('SELECT DISTINCT doc FROM carried WHERE sent = 0')) r['doc'] as String,
  ];

  /// Those of [incoming] that [merge] would do anything with. Asks once for all, so that a big file with one new mark costs little.
  List<Rec> newer(String docId, List<Rec> incoming) {
    final mine = {
      for (final r in _db.select('SELECT id, clock FROM recs WHERE doc = ?', [docId]))
        r['id'] as String: r['clock'] as String,
    };
    return [
      for (final r in incoming)
        if ((mine[r.id] ?? '').compareTo(r.clock) case final order
            when order < 0 || order > 0 && (r.deleted || ofWords(r)))
          r,
    ];
  }

  void _writeRec(String docId, Rec r) {
    _db.execute('INSERT OR REPLACE INTO recs(doc, id, clock, data, seen) VALUES(?, ?, ?, ?, ?)', [
      docId,
      r.id,
      r.clock,
      r.data == null ? null : jsonEncode(r.data),
      r.seen == null ? null : jsonEncode(r.seen),
    ]);
    if (!Meta.isMeta(r.id)) (_written[docId] ??= []).add(r.id);
    if (r.id == Meta.folder || r.id == Meta.trashed || r.id == Meta.deleted) folders.stale();
    if (Meta.isMeta(r.id)) _facts[docId] = facts(docId) + 1;
  }

  /// This device's notes file for a paper: the current records it wrote. A record another device has
  /// since replaced is in that device's file instead. Put together by the database, from the text it holds: reading and
  /// writing out every mark here took long enough on a page full of handwriting to be felt under the pen.
  /// `reads` tells the other devices which PDFs with marks in them this one understands.
  List<int> notesFile(String docId) =>
      _db
              .select(
                '''
            SELECT CAST('{"v":1,"device":' || json_quote(?1) || ',"reads":' || ?4 || ',"records":[' || coalesce(group_concat(
              '{"id":' || json_quote(id) || ',"c":' || json_quote(clock) || ',"d":' || coalesce(data, 'null') || coalesce(',"s":' || seen, '') || '}'
            ), '') || ']}' AS BLOB) AS file
            FROM recs WHERE doc = ?2 AND (substr(clock, ?3) = ?1 OR EXISTS
              (SELECT 1 FROM carried c WHERE c.doc = recs.doc AND c.id = recs.id AND c.clock = recs.clock))''',
                [device, docId, HlcClock.prefixLength + 2, PdfContents.reads],
              )
              .single['file']
          as List<int>;

  // For the PDF in Drive (drive_pdf.dart)

  /// Every mark of a paper by ID, deleted ones too.
  List<({String id, String clock, bool gone})> markClocks(String docId) => [
    for (final r in _db.select(
      "SELECT id, clock, data IS NULL AS gone FROM recs WHERE doc = ? AND id NOT LIKE 'meta:%' ORDER BY id",
      [docId],
    ))
      (id: r['id'] as String, clock: r['clock'] as String, gone: r['gone'] == 1),
  ];

  /// Those with words, deleted ones too if they are not of an earlier version.
  List<({String id, String clock})> wordClocks(String docId) => [
    for (final r in _db.select(
      'SELECT id, clock FROM recs WHERE doc = ? AND (seen IS NOT NULL '
      '''OR instr(data, '"k":"note"') > 0 OR instr(data, '"k":"text"') > 0)''',
      [docId],
    ))
      (id: r['id'] as String, clock: r['clock'] as String),
  ];

  /// When each device last wrote anything that is known here, in milliseconds.
  Map<String, int> lastSeen() => {
    for (final r in _db.select('SELECT substr(clock, ?) AS id, max(clock) AS last FROM recs GROUP BY 1', [
      HlcClock.prefixLength + 2,
    ]))
      r['id'] as String: int.parse((r['last'] as String).substring(0, 13)),
  };

  int get now => _now();

  // Sync bookkeeping

  /// What another device says in a notes file about the PDFs it understands. An older file of its must not undo that.
  void setReads(String device, int reads) => _db.execute(
    'INSERT INTO devices(id, reads) VALUES(?1, ?2) ON CONFLICT(id) DO UPDATE SET reads = max(reads, ?2)',
    [device, reads],
  );

  /// Every device that is known here to have written anything, this one included, and which format of PDFs with marks in them it reads
  /// (see pdf_contents.dart); 0 for a version from before there was one. Nobody may put such PDFs into Drive while a 0 is left.
  Map<String, int> devices() => {
    for (final r in _db.select('SELECT DISTINCT substr(clock, ?) AS id FROM recs', [HlcClock.prefixLength + 2]))
      r['id'] as String: 0,
    for (final r in _db.select('SELECT id, reads FROM devices')) r['id'] as String: r['reads'] as int,
    device: PdfContents.reads,
  };

  /// Records what the cloud says about a PDF, adding the paper if it is new here.
  String applyRemotePdf(RemoteFile f) {
    final known = docByRemote(f.id);
    if (known != null && PdfNote.isPast(this, known.id, f)) return known.id;
    final id = known?.id ?? newId();
    if (known == null) {
      _db.execute('INSERT INTO docs(id, remote_id, name, uploaded) VALUES(?, ?, ?, 1)', [id, f.id, f.name]);
    }
    _db.execute(
      'UPDATE docs SET name = ?, remote_name = ?, size = coalesce(?, size), md5 = coalesce(?, md5), '
      'remote_trashed = ?, remote_gone = 0, uploaded = 1 WHERE id = ?',
      [f.name, f.name, f.size, f.md5, f.trashed ? 1 : 0, id],
    );
    if (known?.path == null) {
      _db.execute('UPDATE docs SET base_size = ?, base_md5 = ? WHERE id = ?', [f.base?.size, f.base?.md5, id]);
    } else if (f.base != null && f.base == known!.base && f.base == known.file) {
      // Only the marks in it are other ones, and those are not taken from there.
      _db.execute('UPDATE docs SET got_md5 = md5 WHERE id = ?', [id]);
    }
    PdfNote.take(this, id, f);
    _changes.add(id);
    return id;
  }

  /// The paper that notes for [pdfId] belong to; adds an entry when the notes arrive before the PDF does.
  String docForNotes(String pdfId) {
    if (docByRemote(pdfId) case final d?) return d.id;
    final id = newId();
    _db.execute('INSERT INTO docs(id, remote_id, name, uploaded) VALUES(?, ?, ?, 1)', [id, pdfId, 'Syncing…']);
    return id;
  }

  void setRemoteId(String docId, String remoteId) =>
      _db.execute('UPDATE docs SET remote_id = ? WHERE id = ?', [remoteId, docId]);

  void setNotesId(String docId, String notesId) =>
      _db.execute('UPDATE docs SET notes_id = ? WHERE id = ?', [notesId, docId]);

  /// [seq] is the paper's edit count when the upload was prepared; edits made since stay pending.
  /// The edits up to [seq], the last of them not after [clock], are in the cloud.
  void markPushed(String docId, int seq, String clock) {
    _db.execute(
      "UPDATE docs SET pushed_seq = max(pushed_seq, ?), pushed_clock = max(coalesce(pushed_clock, ''), ?) WHERE id = ?",
      [seq, clock, docId],
    );
    _changes.add(docId);
  }

  /// Whether it is known here which marks of this device are in the cloud. An earlier version did not write it down.
  bool knowsSent(String docId) => _db.select(
    'SELECT 1 FROM docs d JOIN notes_files n ON n.remote_id = d.notes_id WHERE d.id = ? AND d.pushed_clock IS NULL',
    [docId],
  ).isEmpty;

  void markRemoteGone(String docId) {
    _db.execute('UPDATE docs SET remote_gone = 1 WHERE id = ?', [docId]);
    _changes.add(docId);
  }

  String? notesVersion(String remoteId) =>
      _db.select('SELECT version FROM notes_files WHERE remote_id = ?', [remoteId]).firstOrNull?['version'] as String?;

  /// The checksum of the notes file as last read or written here.
  String? notesMd5(String remoteId) =>
      _db.select('SELECT md5 FROM notes_files WHERE remote_id = ?', [remoteId]).firstOrNull?['md5'] as String?;

  void setNotesVersion(String remoteId, String version, String? md5) => _db.execute(
    'INSERT OR REPLACE INTO notes_files(remote_id, version, md5) VALUES(?, ?, ?)',
    [remoteId, version, md5],
  );

  /// Every notes file counts as not read yet.
  void forgetNotesRead() => _db.execute("UPDATE notes_files SET version = '', md5 = NULL");

  void close() {
    _changes.close();
    _db.close();
  }
}
