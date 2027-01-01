/// What the sync engine needs from cloud storage. Google Drive implements it in the app; tests use a fake.
library;

import 'fingerprint.dart';

/// [folders]: one device's file about all folders, see folders.dart. [live]: how to reach a device, see live_papers.dart. Earlier
/// versions do not see these.
enum RemoteKind { pdf, notes, folders, live }

class RemoteFile {
  const RemoteFile({
    required this.id,
    required this.name,
    required this.kind,
    required this.version,
    this.pdfId,
    this.md5,
    this.size,
    this.base,
    this.marks,
    this.changed = false,
    this.head,
    this.trashed = false,
  });

  final String id, name;
  final RemoteKind kind;

  /// Changes whenever the file does.
  final String version;

  /// For [RemoteKind.notes]: the PDF the notes belong to.
  final String? pdfId;
  final String? md5;
  final int? size;

  /// Of a PDF with Paperdesk's marks in it: the paper without them, if the cloud can tell without the file being read. Only spares
  /// downloads; what counts is what the file itself says.
  final Fingerprint? base;

  /// With [base]: which marks are in it, see DrivePdfs.digest.
  final String? marks;

  /// Paperdesk wrote this PDF, but these are not the bytes it wrote.
  final bool changed;

  /// The revision that is the current one.
  final String? head;
  final bool trashed;
}

/// [file] is null when the file is gone for good.
class RemoteChange {
  const RemoteChange(this.id, this.file);
  final String id;
  final RemoteFile? file;
}

class ChangePage {
  const ChangePage(this.changes, this.nextToken, {required this.more});
  final List<RemoteChange> changes;
  final String nextToken;
  final bool more;
}

class RemoteException implements Exception {
  const RemoteException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// No connection, timeout or server trouble: stop and try again later.
class RemoteUnavailable extends RemoteException {
  const RemoteUnavailable(super.message);
}

/// Google wants the user to sign in again.
class RemoteSignedOut extends RemoteUnavailable {
  const RemoteSignedOut(super.message);
}

class RemoteNotFound extends RemoteException {
  const RemoteNotFound(super.message);
}

/// A create used an ID that is already taken, i.e. an earlier attempt did get through.
class RemoteAlreadyExists extends RemoteException {
  const RemoteAlreadyExists(super.message);
}

/// The saved position in the change list is no longer valid: list everything again.
class RemoteTokenExpired extends RemoteException {
  const RemoteTokenExpired(super.message);
}

typedef Progress = void Function(int done, int total);

abstract interface class Remote {
  Future<String> startToken();
  Future<List<RemoteFile>> listAll();
  Future<ChangePage> changes(String token);

  /// An ID for a file to be created later. Saving it before the upload makes a retry safe.
  Future<String> reserveId();

  Future<RemoteFile> createPdf(String id, String name, String path);
  Future<RemoteFile> createNotes(String id, String pdfId, String device, List<int> bytes);
  Future<RemoteFile> createFolders(String id, String device, List<int> bytes);
  Future<RemoteFile> createLive(String id, String device, List<int> bytes);

  /// New contents for a file made by [createNotes], [createFolders] or [createLive].
  Future<RemoteFile> updateNotes(String id, List<int> bytes);
  Future<RemoteFile> setMeta(String id, {String? name, bool? trashed});
  Future<List<int>> readNotes(String id);
  Future<void> downloadPdf(String id, String toPath, {Progress? onProgress});
}
