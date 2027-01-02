import 'package:file_selector/file_selector.dart' show XFile;
import 'package:path/path.dart' as p;

import '../platform/platform.dart';
import 'fingerprint.dart';
import 'pdf_contents.dart';
import 'store.dart';

/// The PDFs on this device, in the folder [dir].
///
/// Of a file that has Paperdesk's marks in it, only the paper itself is stored, and the marks are drawn from the records. That needs two
/// things: the file says what the paper is and that is unharmed, and all marks in it are known here. Otherwise it is stored as it is, and
/// the marks in it are not drawn a second time.
class PdfShelf {
  PdfShelf(this.store, this.dir);
  final Store store;
  final String dir;

  /// The name tells what is in the file: a new PDF gets a new one, as the old one may still be on the screen.
  String _place(String docId, Fingerprint file) => p.join(dir, '$docId-${file.md5.substring(0, 8)}.pdf');

  /// Where a paper's PDF lies on this device; null if it does not.
  Future<String?> find(String docId) async {
    final d = store.doc(docId)!, path = d.path;
    if (path == null || !await fileExists(path)) return null;
    if (d.file == null) {
      // Stored by a version that did not note what it was.
      final it = await PdfContents.read(path);
      return _settle(docId, path, it, from: it.whole.md5);
    }
    // The marks in it may have come from the other devices by now.
    if (d.printed.isNotEmpty && d.file != d.base && store.hasAll(docId, d.printed)) {
      return _settle(docId, path, await PdfContents.read(path), from: d.gotMd5);
    }
    return path;
  }

  /// Puts the file [part] in the place of what is stored of this paper.
  Future<String> keep(String docId, String part, PdfContents it) => _settle(docId, part, it, from: it.whole.md5);

  Future<String> _settle(String docId, String at, PdfContents it, {required String? from}) async {
    final d = store.doc(docId)!, cut = it.base != null && store.hasAll(docId, it.marks);
    final file = cut ? it.base! : it.whole;
    var path = d.path;
    final stays = path == at ? !cut : path != null && file == d.file && await fileExists(path);
    if (path == null || !stays) {
      path = _place(docId, file);
      if (cut) {
        await writeFile(path, readPart(at, 0, file.size));
      } else {
        await moveFile(at, path);
      }
    }
    store.setStored(
      docId,
      path,
      file: file,
      base: it.base ?? it.whole,
      from: from,
      printed: cut
          ? const {}
          : it.unsure
          ? {
              for (final r in store.recs(docId))
                if (!r.deleted && !Meta.isMeta(r.id)) r.id: null,
            }
          : it.marks,
    );
    return path;
  }

  /// The paper of which [file] is a copy, with or without marks in it.
  Doc? _known(PdfContents file) => store.docByBase(file.base ?? file.whole);

  /// Copies a PDF into the library and returns the paper's ID. A paper that is there already is not added twice. [look] is asked first
  /// whether another device has just added it.
  Future<String> add(XFile source, {required Future<void> Function() look}) async {
    final it = await PdfContents.of(await source.readAsBytes());
    if (_known(it) == null) await look();
    if (_known(it) case final d?) {
      if (d.deleted && d.state == DocState.gone) store.sendAnew(d.id);
      if (store.isTrashed(d)) store.setMeta(d.id, Meta.trashed, false);
      if (d.path != null && await fileExists(d.path!)) return d.id;
      final part = p.join(dir, '${d.id}.part');
      await keepCopy(source, part);
      // Made of what this device had before, or of what is in Drive now.
      final from = d.path != null && d.base == (it.base ?? it.whole) ? d.gotMd5 : d.driveMd5;
      await _settle(d.id, part, it, from: from);
      if (await fileExists(part)) await deleteFile(part);
      return d.id;
    }
    // Marks that only this file has must not get lost: then it stays as it is.
    final cut = it.base != null && it.marks.isEmpty, file = cut ? it.base! : it.whole;
    final id = Store.newId(), path = _place(id, file);
    if (cut) {
      await writeFile(path, source.openRead(0, file.size));
    } else {
      await keepCopy(source, path);
    }
    return store.addPdf(
      id: id,
      name: p.basename(source.name),
      path: path,
      size: file.size,
      md5: file.md5,
      base: it.base,
      printed: cut ? const {} : it.marks,
    );
  }
}
