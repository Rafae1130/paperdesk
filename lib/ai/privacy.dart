/// "Never send to an AI": for papers, and for folders with all that is in them.
library;

import '../core/folders.dart';
import '../core/store.dart';

/// A folder's record says whether it is closed. Its papers carry the word too, so that a paper stays closed when it is moved out, when
/// the folder is deleted, or when it reaches another device before the folder does; until someone opens it.
class AiPrivacy {
  AiPrivacy(this.store);
  final Store store;

  static const _paper = 'meta:noai', _folder = Folders.carried;

  FolderTree get _tree => store.folders.tree;

  /// The closed folder that [folder] is or lies in.
  Folder? closedAbove(Folder? folder) {
    for (var f = folder; f != null; f = f.parent) {
      if (_tree.noAi(f.id) ?? false) return f;
    }
    return null;
  }

  bool _own(String doc) => store.meta(doc, _paper) == true;

  /// The numbers of the folders that closed this paper.
  List<String> _carried(String doc) => [
    for (final r in store.recsWith(_folder, docId: doc))
      if (r.rec.data?['v'] == true) r.rec.id.substring(_folder.length),
  ];

  /// Why nothing of this paper may go to an AI; null if it may.
  String? why(String doc) {
    if (_own(doc)) return 'This paper is marked "Never send to an AI".';
    if (closedAbove(_tree.of(doc)) case final f?) return 'The folder "${f.name}" is marked "Never send to an AI".';
    // A paper that has just arrived does not carry the word of a deleted folder yet.
    final was = store.folders.closing(doc).followedBy(_carried(doc).where((id) => _tree.noAi(id) ?? true));
    if (was.firstOrNull case final id?) {
      final name = _tree[id]?.name;
      return 'This paper was in ${name == null ? 'a folder' : 'the folder "$name"'}, which is marked "Never send to an AI".';
    }
    return null;
  }

  bool closed(String doc) => why(doc) != null;

  /// For one paper. Opening it does not help while it lies in a closed folder; then [why] still says so.
  void setPaper(String doc, bool closed) => store.atomically(() {
    store.setMeta(doc, _paper, closed);
    if (closed) return;
    store.folders.carry(); // also what is to be taken back now
    final around = {for (Folder? f = _tree.of(doc); f != null; f = f.parent) f.id};
    for (final id in _carried(doc)) {
      if (!around.contains(id)) store.put(doc, _folder + id, null);
    }
  });

  void setFolder(Folder folder, bool closed) => store.atomically(() {
    store.folders.closeToAi(folder.id, closed);
    if (closed) return;
    for (final r in store.recsWith(_folder + folder.id).toList()) {
      store.put(r.doc, r.rec.id, null);
    }
  });

  /// For papers that came into a closed folder by the syncing of papers and not of folders.
  void spread() => store.atomically(store.folders.carry);
}
