import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:paperdesk/core/drive_pdf.dart';
import 'package:paperdesk/core/fingerprint.dart';
import 'package:paperdesk/core/remote.dart';

class _File {
  _File(this.kind, this.name, List<int> bytes, {this.pdfId}) {
    this.bytes = bytes;
  }
  final RemoteKind kind;
  String name;

  /// Every contents the file has had, as Drive keeps them.
  final revisions = <List<int>>[];
  List<int> get bytes => revisions.last;
  set bytes(List<int> b) => revisions.add(b);

  /// What Paperdesk last said about the PDF: base, marks, checksum.
  (Fingerprint, String, String)? said;
  final String? pdfId;
  bool trashed = false;
  Fingerprint? base;
  int version = 1;
}

/// The shared cloud. Each device talks to it through its own [FakeRemote].
class FakeCloud {
  final _files = <String, _File>{};
  final _log = <String>[];
  int _nextId = 0;

  /// Change-list positions before this no longer work.
  int oldestToken = 0;

  int get logLength => _log.length;
  int count(RemoteKind kind) => _files.values.where((f) => f.kind == kind).length;
  String nameOf(String id) => _files[id]!.name;
  bool trashedOf(String id) => _files[id]!.trashed;
  List<String> get pdfs => [
    for (final e in _files.entries)
      if (e.value.kind == RemoteKind.pdf) e.key,
  ];

  /// What the user does in Drive itself.
  void trash(String id, bool on) {
    _files[id]!.trashed = on;
    _touch(id);
  }

  void deleteForever(String id) {
    _files.remove(id);
    _log.add(id);
  }

  void corrupt(RemoteKind kind) {
    for (final e in _files.entries.where((e) => e.value.kind == kind)) {
      e.value.bytes = [123, 1, 2];
      _touch(e.key);
    }
  }

  /// Another PDF in the place of the only one, by another program or a later version of the app; that one also says what the [base] is.
  void replacePdf(List<int> bytes, {Fingerprint? base}) {
    final MapEntry(:key, :value) = _files.entries.singleWhere((e) => e.value.kind == RemoteKind.pdf);
    value
      ..bytes = bytes
      ..base = base;
    _touch(key);
  }

  int pdfsRead = 0;

  /// What the notes files say, put together by hand as another version of the app might.
  void rewriteNotes(Map<String, Object?> Function(Map<String, Object?> file) change) {
    for (final e in _files.entries.where((e) => e.value.kind == RemoteKind.notes)) {
      e.value.bytes = utf8.encode(jsonEncode(change((jsonDecode(utf8.decode(e.value.bytes)) as Map).cast())));
      _touch(e.key);
    }
  }

  List<Map<String, Object?>> get notes => [
    for (final f in _files.values.where((f) => f.kind == RemoteKind.notes))
      (jsonDecode(utf8.decode(f.bytes)) as Map).cast(),
  ];

  /// Drive also counts a file's version up without any change of its contents.
  void restless() => _files.keys.toList().forEach(_touch);
  int notesRead = 0;

  void _touch(String id) {
    _files[id]!.version++;
    _log.add(id);
  }

  List<List<int>> revisionsOf(String id) => _files[id]!.revisions;

  /// Called in the middle of the next replacement of a PDF, when nothing has changed yet.
  void Function()? during;

  RemoteFile _view(String id) {
    final f = _files[id]!, sum = '${md5.convert(f.bytes)}', said = f.said, own = said?.$3 == sum;
    return RemoteFile(
      id: id,
      name: f.name,
      kind: f.kind,
      version: '${f.version}',
      pdfId: f.pdfId,
      md5: sum,
      size: f.bytes.length,
      base: f.base ?? (own ? said!.$1 : null),
      marks: own ? said!.$2 : null,
      changed: said != null && !own,
      head: '${f.revisions.length - 1}',
      trashed: f.trashed,
    );
  }
}

/// One device's connection. With [faults], calls fail at random, half of them after the cloud has
/// already done the work: the case where the reply is lost.
class FakeRemote implements Remote, RemotePdfs {
  FakeRemote(this.cloud, {this.faults, this.faultRate = 0});

  final FakeCloud cloud;
  final Random? faults;
  double faultRate;
  bool online = true;

  /// Files of this kind cannot be read, whatever is tried.
  RemoteKind? refused;

  /// Downloads lose their last bytes.
  bool damaged = false;

  Future<T> _call<T>(T Function() work) async {
    await Future<void>.delayed(Duration.zero); // lets other work interleave, as a real request would
    if (!online) throw const RemoteUnavailable('offline');
    final fail = faults != null && faults!.nextDouble() < faultRate;
    if (fail && faults!.nextBool()) throw const RemoteUnavailable('request lost');
    final result = work();
    if (fail) throw const RemoteUnavailable('reply lost');
    return result;
  }

  _File _get(String id) => cloud._files[id] ?? (throw RemoteNotFound(id));

  @override
  Future<String> startToken() => _call(() => '${cloud._log.length}');

  @override
  Future<List<RemoteFile>> listAll() => _call(() => [for (final id in cloud._files.keys) cloud._view(id)]);

  @override
  Future<ChangePage> changes(String token) => _call(() {
    final from = int.parse(token);
    if (from < cloud.oldestToken) throw const RemoteTokenExpired('too old');
    const pageSize = 3; // small, so paging is exercised
    final to = min(from + pageSize, cloud._log.length);
    return ChangePage(
      [
        for (final id in cloud._log.sublist(from, to).toSet())
          RemoteChange(id, cloud._files.containsKey(id) ? cloud._view(id) : null),
      ],
      '$to',
      more: to < cloud._log.length,
    );
  });

  @override
  Future<String> reserveId() => _call(() => 'r${cloud._nextId++}');

  RemoteFile _create(String id, _File f) {
    if (cloud._files.containsKey(id)) throw RemoteAlreadyExists(id);
    cloud._files[id] = f;
    cloud._log.add(id);
    return cloud._view(id);
  }

  @override
  Future<RemoteFile> createPdf(String id, String name, String path) {
    final bytes = File(path).readAsBytesSync();
    return _call(() => _create(id, _File(RemoteKind.pdf, name, bytes)));
  }

  @override
  Future<RemoteFile> createNotes(String id, String pdfId, String device, List<int> bytes) =>
      _call(() => _create(id, _File(RemoteKind.notes, '$pdfId.$device.json', bytes, pdfId: pdfId)));

  @override
  Future<RemoteFile> createLive(String id, String device, List<int> bytes) =>
      _call(() => _create(id, _File(RemoteKind.live, 'live.$device.json', bytes)));

  @override
  Future<RemoteFile> createFolders(String id, String device, List<int> bytes) =>
      _call(() => _create(id, _File(RemoteKind.folders, 'folders.$device.json', bytes)));

  @override
  Future<RemoteFile> updateNotes(String id, List<int> bytes) => _call(() {
    _get(id).bytes = bytes;
    cloud._touch(id);
    return cloud._view(id);
  });

  @override
  Future<RemoteFile> setMeta(String id, {String? name, bool? trashed}) => _call(() {
    final f = _get(id);
    f.name = name ?? f.name;
    f.trashed = trashed ?? f.trashed;
    cloud._touch(id);
    return cloud._view(id);
  });

  @override
  Future<RemoteFile> look(String id) => _call(() {
    _get(id);
    return cloud._view(id);
  });

  @override
  Future<RemoteFile> replacePdf(
    String id,
    String path,
    Uint8List tail, {
    required Fingerprint base,
    required Fingerprint whole,
    required String marks,
  }) async {
    final bytes = [...File(path).readAsBytesSync().sublist(0, base.size), ...tail];
    return _call(() {
      final during = cloud.during;
      cloud.during = null;
      during?.call();
      _get(id)
        ..bytes = bytes
        ..said = (base, marks, whole.md5);
      cloud._touch(id);
      return cloud._view(id);
    });
  }

  @override
  Future<RemoteFile> putBack(String id, String path) => _call(() {
    _get(id).bytes = File(path).readAsBytesSync();
    cloud._touch(id);
    return cloud._view(id);
  });

  @override
  Future<List<({String id, String? md5})>> revisions(String id) =>
      _call(() => [for (final (i, b) in _get(id).revisions.indexed) (id: '$i', md5: '${md5.convert(b)}')]);

  @override
  Future<void> downloadRevision(String id, String revision, String toPath) async =>
      File(toPath).writeAsBytesSync(await _call(() => _get(id).revisions[int.parse(revision)]));

  @override
  Future<List<int>> readNotes(String id) => _call(() {
    if (_get(id).kind == refused) throw const RemoteException('refused');
    cloud.notesRead++;
    return _get(id).bytes;
  });

  @override
  Future<void> downloadPdf(String id, String toPath, {Progress? onProgress}) async {
    cloud.pdfsRead++;
    final bytes = await _call(() => _get(id).bytes);
    onProgress?.call(bytes.length, bytes.length);
    await File(toPath).writeAsBytes(damaged ? bytes.sublist(0, bytes.length - 5) : bytes);
  }
}
