/// Moves the folders between the [Store] and a [Remote]; a part of [SyncEngine].
///
/// Each device writes only its own file, as with the notes. Earlier versions do not see these files at all.
library;

import 'dart:convert';

import 'records.dart';
import 'remote.dart';
import 'store.dart';

class FolderSync {
  FolderSync(this._store, this._remote, this._problem);

  final Store _store;
  final Remote _remote;
  final void Function(String message) _problem;

  static const _knowsKey = 'knows_folders', _fileKey = 'folders_file';

  /// True once after the update from a version without folders: it passed over the other devices' files.
  bool get isNew {
    if (_store.kv(_knowsKey) != null) return false;
    _store.setKv(_knowsKey, '1');
    return true;
  }

  Future<void> take(RemoteFile f) async {
    if (_store.notesVersion(f.id) == f.version) return;
    if (f.md5 != null && f.md5 == _store.notesMd5(f.id)) return _store.setNotesVersion(f.id, f.version, f.md5);
    final List<int> bytes;
    try {
      bytes = await _remote.readNotes(f.id);
    } on RemoteNotFound {
      return;
    }
    final List<Rec> recs;
    try {
      final json = jsonDecode(utf8.decode(bytes)) as Map;
      if (json['v'] != 1) throw FormatException('Unknown version ${json['v']}');
      if (json['device'] case final String by) _store.setReads(by, json['reads'] is int ? json['reads'] as int : 0);
      recs = [for (final r in json['records'] as List) Rec.fromJson((r as Map).cast())];
    } catch (e) {
      _problem('Cannot read the folders in ${f.name}: $e');
      return;
    }
    _store.folders.merge(recs);
    _store.setNotesVersion(f.id, f.version, f.md5);
  }

  /// Somebody deleted this file in the cloud. If it was this device's own, it is written anew.
  void lost(String id) {
    if (id != _store.kv(_fileKey) || _store.notesVersion(id) == null) return;
    _store.setKv(_fileKey, null);
    if (_store.folders.mine().isNotEmpty) _store.folders.unsent();
  }

  /// The same after all files have been listed.
  void listed(Set<String> present) {
    if (_store.kv(_fileKey) case final id? when !present.contains(id)) lost(id);
  }

  Future<void> push() async {
    if (!_store.folders.pending) return;
    try {
      try {
        await _push();
      } on RemoteNotFound {
        lost(_store.kv(_fileKey)!);
        await _push();
      }
    } on RemoteUnavailable {
      rethrow;
    } on RemoteException catch (e) {
      _problem('Folders: ${e.message}');
    }
  }

  Future<void> _push() async {
    if (_store.kv(_fileKey) == null) _store.setKv(_fileKey, await _remote.reserveId());
    final id = _store.kv(_fileKey)!;
    // Read together, with no await between them: the count must describe exactly these bytes.
    final seq = _store.folders.seq, bytes = _store.folders.file();
    RemoteFile f;
    if (_store.notesVersion(id) != null) {
      f = await _remote.updateNotes(id, bytes);
    } else {
      try {
        f = await _remote.createFolders(id, _store.device, bytes);
      } on RemoteAlreadyExists {
        f = await _remote.updateNotes(id, bytes);
      }
    }
    _store.atomically(() {
      _store.setNotesVersion(id, f.version, f.md5);
      _store.folders.sent(seq);
    });
  }
}
