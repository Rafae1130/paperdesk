/// Folders and subfolders for papers. They are Paperdesk's own, not folders in Google Drive.
///
/// Three records for each folder, each with its own clock, so that a new name on one device and a move on another both count:
/// `<number>:name`, `<number>:in` (the number of the folder it is in, '' at the top) and `<number>:gone`. A fourth, `<number>:noai`,
/// says whether its papers may go to an AI. A paper's record
/// [Meta.folder] has the folder's number as `f`, and as `v` its name for the versions before this one, which know only names.
///
/// What is shown is worked out from the records alone ([FolderTree]), so every device that has the same records shows the same,
/// whatever order they came in:
/// - What is in a deleted folder is shown in the one above. So is what other devices put there without knowing.
/// - A folder whose parent is not known is at the top; so is a paper whose folder is not known.
/// - If folders are in each other in a circle, the last of these moves does not count, and that folder is at the top.
/// - Of two with the same name in one place, the one with the smaller number keeps it, the other is shown as "Name (2)".
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' show md5;
import 'package:sqlite3/common.dart';

import 'pdf_contents.dart';
import 'records.dart';
import 'store.dart';

class Folder {
  Folder._(this.id, this._given);

  /// Stays the same for ever, whatever the folder is called and wherever it is.
  final String id;
  final String _given;

  /// As shown: never the same twice in one place.
  late final String name;
  Folder? parent;

  /// In the order of their names.
  final List<Folder> children = [];

  /// With the folders it is in. That is also what earlier versions show.
  late final String path = parent == null ? name : '${parent!.path} / $name';

  int get depth => parent == null ? 0 : parent!.depth + 1;

  /// Whether it is [other], or somewhere in it.
  bool isIn(Folder other) => id == other.id || (parent?.isIn(other) ?? false);
}

/// All folders, and where the papers are, as they follow from the records.
class FolderTree {
  FolderTree._(Iterable<Rec> recs, Store store) {
    for (final r in recs) {
      final at = r.id.lastIndexOf(':');
      if (at < 0) continue;
      final id = r.id.substring(0, at);
      switch (r.id.substring(at + 1)) {
        case 'name':
          _names[id] = r;
        case 'in':
          _parents[id] = r;
        case 'gone':
          _gone[id] = r;
        case 'noai':
          _noAi[id] = r;
          continue;
        default:
          continue; // of a later version
      }
      _known.add(id);
    }
    _place();
    for (final d in store.docs()) {
      final r = store.rec(d.id, Meta.folder);
      if (r == null) continue;
      if (_numberOf(r) case final id?) {
        final name = _textOf(r);
        if (!_known.contains(id) && r.data?['f'] == null && !store.isTrashed(d)) {
          unwritten[id] ??= Folder._(id, name)..name = name;
        }
        _papers[d.id] = id;
        _since[d.id] = r.clock;
      }
    }
    top.addAll(unwritten.values);
    _all.addAll(unwritten);
    _sort(top);
  }

  final _names = <String, Rec>{}, _parents = <String, Rec>{}, _gone = <String, Rec>{};
  final _known = <String>{};
  final _noAi = <String, Rec>{};
  final _all = <String, Folder>{};
  final _byPath = <String, Folder>{};

  /// By paper, the number of the folder it was put in, also if that is deleted or not known.
  final _papers = <String, String>{};
  final _since = <String, String>{};

  /// The folders that are in no other.
  final List<Folder> top = [];

  /// Folders that so far exist only as a name that an earlier version gave to a paper.
  final unwritten = <String, Folder>{};

  /// Folders that are at the top only because they would be in themselves.
  final cut = <String>[];

  Folder? operator [](String id) => _all[id];

  /// Also of a deleted one.
  String nameOf(String id) => _all[id]?.name ?? '${_string(_names[id], 'v') ?? 'Folder'} (deleted)';

  /// Whether the folder with this number was closed to AIs, also if it is deleted; null if nothing is known of that.
  bool? noAi(String id) {
    final r = _noAi[id];
    return r == null ? null : r.data?['v'] == true;
  }

  /// The numbers of the folders closed to AIs that a paper is in. Deleted ones count too, unless the paper came after that into a folder
  /// that was left of it.
  Iterable<String> _closedAround(String docId) sync* {
    final first = _papers[docId], seen = <String>{};
    for (var id = first; id != null && seen.add(id); id = cut.contains(id) ? null : _string(_parents[id], 'v')) {
      if (!(noAi(id) ?? false)) continue;
      if (id == first || !_isGone(id) || _gone[id]!.clock.compareTo(_since[docId]!) > 0) yield id;
    }
  }

  /// The folder a paper is shown in; null for none.
  Folder? of(String docId) => near(_papers[docId]);

  /// The folder with this number, or the nearest one above it that still exists.
  Folder? near(String? id) => _all[_alive(id) ?? id];

  bool _isGone(String id) => _gone[id]?.data?['v'] == true;

  static String? _string(Rec? r, String key) {
    final v = r?.data?[key];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  static String _textOf(Rec r) => _string(r, 'v') ?? '';

  String? _alive(String? id) {
    final seen = <String>{};
    while (id != null && _known.contains(id) && seen.add(id)) {
      if (!_isGone(id)) return id;
      id = _string(_parents[id], 'v');
    }
    return null;
  }

  void _place() {
    final live = [
      for (final id in _known)
        if (!_isGone(id)) id,
    ]..sort();
    final up = {for (final id in live) id: _alive(_string(_parents[id], 'v'))};
    for (final id in live) {
      final way = <String>[];
      String? at = id;
      for (; at != null && !way.contains(at); at = up[at]) {
        way.add(at);
      }
      if (at == null) continue;
      String moved(String id) => '${_parents[id]?.clock} $id';
      final last = way.sublist(way.indexOf(at)).reduce((a, b) => moved(a).compareTo(moved(b)) > 0 ? a : b);
      up[last] = null;
      cut.add(last);
    }
    for (final id in live) {
      _all[id] = Folder._(id, _string(_names[id], 'v') ?? 'Folder');
    }
    for (final id in live) {
      final f = _all[id]!, parent = _all[up[id]];
      f.parent = parent;
      (parent?.children ?? top).add(f);
    }
    for (final siblings in [top, for (final f in _all.values) f.children]) {
      // Still in the order of their numbers.
      final given = {for (final f in siblings) f._given}, used = <String>{};
      for (final f in siblings) {
        var name = f._given;
        for (var n = 2; used.contains(name) || name != f._given && given.contains(name); n++) {
          name = '${f._given} ($n)';
        }
        used.add(f.name = name);
      }
      _sort(siblings);
    }
    for (final id in live) {
      _byPath.putIfAbsent(_all[id]!.path, () => _all[id]!);
    }
  }

  static void _sort(List<Folder> folders) => folders.sort((a, b) {
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return byName != 0 ? byName : a.name.compareTo(b.name);
  });

  /// The number of the folder that a paper's record means; null for none.
  String? _numberOf(Rec r) {
    if (_string(r, 'f') case final id?) return id;
    final name = _textOf(r);
    if (name.isEmpty) return null;
    // Written by an earlier version, which knows only names. Every device gives the folder the same number. If the folder has got another
    // name since, or was moved or deleted, the paper goes with it. If that was before, the name means another folder.
    var id = Folders.numberFor('', name);
    for (String? since; (since = _renamed(id, name)) != null && since!.compareTo(r.clock) < 0;) {
      if (_byPath[name] case final f?) return f.id;
      id = Folders.numberFor(since, name);
    }
    return _known.contains(id) ? id : _byPath[name]?.id ?? id;
  }

  /// Since when the folder is no longer one called [name] at the top.
  String? _renamed(String id, String name) {
    final since = [
      if (_names[id] case final r? when _string(r, 'v') != name) r.clock,
      if (_parents[id] case final r? when _string(r, 'v') != null) r.clock,
      if (_isGone(id)) _gone[id]!.clock,
    ]..sort();
    return since.firstOrNull;
  }
}

class Folders {
  Folders(this._store, this._db) {
    _db.execute(
      'CREATE TABLE IF NOT EXISTS folders(id TEXT PRIMARY KEY, clock TEXT NOT NULL, data TEXT) STRICT, WITHOUT ROWID',
    );
  }

  final Store _store;
  final CommonDatabase _db;

  /// What [Store.changes] says when folders changed.
  static const changed = 'folders';

  /// The number that the same name in the same folder gets on every device. So two devices that make the same folder without knowing of
  /// each other have made one.
  static String numberFor(String parent, String name) => '0-${md5.convert(utf8.encode('$parent/$name'))}';

  List<Rec> recs({bool treeOnly = false}) => [
    for (final r in _db.select(
      treeOnly ? "SELECT * FROM folders WHERE id NOT LIKE 'chat:%' ORDER BY id" : 'SELECT * FROM folders ORDER BY id',
    ))
      Rec(
        r['id'] as String,
        r['clock'] as String,
        r['data'] == null ? null : (jsonDecode(r['data'] as String) as Map).cast(),
      ),
  ];

  FolderTree? _tree;
  FolderTree get tree => _tree ??= FolderTree._(recs(treeOnly: true), _store);

  // Chats about folders (lib/ai). A chat's records are those that it would have in a paper's notes, with `chat:<number>:` before them, so
  // they sync in the same files as the folders, and versions without these chats keep them and pass them on. What a chat is about is
  // called `folder:<number>` there.

  static const _chat = 'chat:', _subject = 'folder:';

  /// Goes up with every change of a chat.
  int chatEdits = 0;

  /// Those with IDs that begin with [prefix], of one folder or of all.
  List<({String doc, Rec rec})> chatRecords(String prefix, {String? doc}) => [
    for (final r in _db.select('SELECT * FROM folders WHERE id LIKE ? ORDER BY id', [
      '$_chat${doc == null ? '%' : doc.substring(_subject.length)}:$prefix%',
    ]))
      () {
        final id = r['id'] as String, at = id.indexOf(':meta:');
        return (
          doc: '$_subject${id.substring(_chat.length, at)}',
          rec: Rec(
            id.substring(at + 1),
            r['clock'] as String,
            r['data'] == null ? null : (jsonDecode(r['data'] as String) as Map).cast<String, Object?>(),
          ),
        );
      }(),
  ];

  void putChat(String doc, String id, Map<String, Object?>? data) {
    _store.atomically(() => _write(Rec('$_chat${doc.substring(_subject.length)}:$id', _store.stamp(), data)));
    _store.announce(changed);
  }

  /// Records that the tree is made of have changed.
  void stale() {
    chatEdits++;
    _tree = null;
    _settled = false;
  }

  // What the user does. Names must be free, see [taken].

  /// Whether a folder in [parent], other than [except], has this name already.
  bool taken(String name, Folder? parent, {String? except}) =>
      (parent == null ? tree.top : tree[parent.id]?.children ?? const []).any((f) => f.name == name && f.id != except);

  /// Makes a folder and returns its number.
  String create(String name, {Folder? parent}) => _edit(() {
    var id = numberFor(parent?.id ?? '', name);
    // One that had this number before may have papers that do not belong in the new one.
    if (tree._known.contains(id)) id = '${_store.stamp().substring(0, 13)}-${Store.newId()}';
    _put(id, 'name', name);
    _put(id, 'in', parent?.id ?? '');
    _put(id, 'gone', false);
    return id;
  });

  void rename(String id, String name) => _edit(() => _put(id, 'name', name));

  /// Into [parent], or to the top. Not into itself or a folder in it: then nothing happens.
  void move(String id, Folder? parent) => _edit(() {
    final to = parent == null ? null : tree[parent.id], it = tree[id];
    if (it == null || parent != null && (to == null || to.isIn(it))) return;
    // What the user saw is the truth now, or taking this one out of a circle would let another one jump.
    for (final other in tree.cut) {
      if (other != id) _put(other, 'in', '');
    }
    _put(id, 'in', to?.id ?? '');
  });

  /// What is in it moves up to the folder above. Nothing else is deleted.
  void delete(String id) => _edit(() => _put(id, 'gone', true));

  /// The folder and all its subfolders.
  void deleteAll(String id) {
    void go(Folder f) {
      for (final c in f.children.toList()) {
        go(c);
      }
      delete(f.id);
    }

    if (tree[id] case final f?) go(f);
  }

  void closeToAi(String id, bool closed) => _edit(() => _put(id, 'noai', closed));

  /// Puts a paper into a folder, or into none.
  void place(String docId, Folder? folder) => _edit(() {
    final to = tree.near(folder?.id);
    _store.put(docId, Meta.folder, to == null ? {'v': ''} : {'v': to.path, 'f': to.id});
  });

  /// Begins the record with which a paper says that it was in a folder closed to AIs; the folder's number follows.
  static const carried = 'meta:noaif:';

  /// The numbers of the folders, also deleted ones, that close this paper to AIs by what is in them.
  Iterable<String> closing(String docId) => tree._closedAround(docId).where((id) {
    if (tree[id] != null) return true;
    // Whoever opened the paper after the folder was closed and deleted has opened it for good.
    final said = _store.rec(docId, carried + id);
    return said == null || said.data != null || said.clock.compareTo(tree._noAi[id]!.clock) < 0;
  });

  /// Papers in a closed folder carry the word too. Written before and after every change, so that none gets out by being moved, or because
  /// its folder is.
  void carry() {
    final now = tree;
    if (!now._noAi.keys.any((id) => now.noAi(id)!)) return;
    for (final d in _store.docs()) {
      for (final id in closing(d.id).toList()) {
        if (_store.rec(d.id, carried + id)?.data == null) _store.setMeta(d.id, carried + id, true);
      }
    }
  }

  T _edit<T>(T Function() what) {
    final result = _store.atomically(() {
      settle();
      carry();
      final result = what();
      settle();
      carry();
      return result;
    });
    _store.announce(changed);
    return result;
  }

  void _put(String id, String field, Object value) => _write(Rec('$id:$field', _store.stamp(), {'v': value}));

  void _write(Rec r, {bool mine = true}) {
    _db.execute('INSERT OR REPLACE INTO folders(id, clock, data) VALUES(?, ?, ?)', [
      r.id,
      r.clock,
      r.data == null ? null : jsonEncode(r.data),
    ]);
    if (mine) _count(_seqKey, seq + 1);
    r.id.startsWith(_chat) ? chatEdits++ : stale();
  }

  // For and from earlier versions

  bool _settled = false;

  /// Older than any edit.
  static const _never = '0000000000000-000000';

  /// Makes real folders of the names that earlier versions gave to papers, and writes the folders' names into the papers' records for
  /// these versions. None of it is an edit of the user, and it must never win over one that another device made meanwhile: so a folder
  /// made here has the oldest possible clock, and a paper's record one that is only just above that of the record it replaces.
  void settle() {
    if (_settled) return;
    _store.atomically(() {
      for (final f in tree.unwritten.values.toList()) {
        _write(Rec('${f.id}:name', '$_never-${_store.device}', {'v': f.name}));
      }
      final now = tree;
      for (final MapEntry(key: docId, value: id) in now._papers.entries) {
        if (!now._known.contains(id)) continue; // its folder has not arrived yet
        final r = _store.rec(docId, Meta.folder)!, old = r.data!['v'], name = now.of(docId)?.path ?? '';
        if (old == name && (r.data!['f'] != null || id == numberFor('', name))) continue;
        final count = int.parse(r.clock.substring(14, HlcClock.prefixLength)) + 1;
        if (count > 999999) continue;
        final clock = '${r.clock.substring(0, 14)}${'$count'.padLeft(6, '0')}-${_store.device}';
        _store.restate(docId, Rec(Meta.folder, clock, {...r.data!, 'v': name, 'f': id}));
      }
    });
    _settled = true;
  }

  // Syncing. Each device writes one file, with the records that it wrote last.

  static const _seqKey = 'folders_seq', _sentKey = 'folders_sent';
  int _counted(String key) => int.parse(_store.kv(key) ?? '0');
  void _count(String key, int n) => _store.setKv(key, '$n');

  /// How many edits were made here.
  int get seq => _counted(_seqKey);

  /// Something has not been sent yet.
  bool get pending => seq > _counted(_sentKey);

  void sent(int seq) {
    _count(_sentKey, seq);
    _store.announce(changed);
  }

  /// This device's file is no longer in the cloud: everything has to be sent again.
  void unsent() => _count(_sentKey, -1);

  /// Empty if this device has never changed a folder.
  List<Rec> mine() => [
    for (final r in recs())
      if (r.author == _store.device) r,
  ];

  List<int> file() => utf8.encode(
    jsonEncode({
      'v': 1,
      'device': _store.device,
      'reads': PdfContents.reads,
      'records': [for (final r in mine()) r.toJson()],
    }),
  );

  /// Takes in another device's records, keeping the newer version of each.
  void merge(Iterable<Rec> incoming) {
    final mine = {for (final r in _db.select('SELECT id, clock FROM folders')) r['id'] as String: r['clock'] as String};
    final news = [
      for (final r in incoming)
        if ((mine[r.id] ?? '').compareTo(r.clock) < 0) r,
    ]..sort((a, b) => a.clock.compareTo(b.clock));
    if (news.isEmpty) return;
    _store.atomically(() {
      carry();
      var closed = false;
      for (final r in news) {
        // In the order in which it was done: what is moved out of a folder that was closed before takes the word along.
        if (closed && r.id.endsWith(':in')) {
          carry();
          closed = false;
        }
        _store.observe(r.clock);
        _write(r, mine: false);
        closed = closed || r.id.endsWith(':noai') && r.data?['v'] == true;
      }
      carry();
    });
    _store.announce(changed);
  }
}
