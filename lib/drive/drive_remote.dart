/// [Remote] on the Google Drive v3 REST API.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/drive_pdf.dart';
import '../core/fingerprint.dart';
import '../core/remote.dart';
import '../platform/platform.dart';

/// Returns an access token; with [renew], one newer than the last (Google just refused that one).
typedef TokenSource = Future<String> Function({bool renew});

class DriveRemote implements Remote, RemotePdfs {
  DriveRemote(this._client, this._token, {Uri? base, this.chunkSize = 8 << 20, this.inChunks = true})
    : _base = base ?? Uri.parse('https://www.googleapis.com'),
      // Drive takes resumable uploads only in multiples of 256 KiB.
      assert(chunkSize % (256 << 10) == 0);

  final http.Client _client;
  final TokenSource _token;
  final Uri _base;
  final int chunkSize;

  /// False in a browser, which may hide how much of an upload arrived: there a PDF goes up in one piece, and after a
  /// dropped connection from the start.
  final bool inChunks;

  static const _timeout = Duration(seconds: 30);
  static const _folderType = 'application/vnd.google-apps.folder';

  /// What the user sees in Drive. The app itself knows its folder by [_kind], so it may be renamed there.
  static const _folderName = 'Paperdesk';
  static const _fileFields = 'id,name,version,md5Checksum,size,trashed,mimeType,appProperties,headRevisionId';

  // How our files are told apart in Drive. appProperties are visible to this app only.
  static const _kind = 'pdKind', _pdf = 'pdPdf', _device = 'pdDevice';

  /// `<size>-<MD5>-<MD5 of the whole file>`: the paper in a PDF that has Paperdesk's marks in it, see [RemoteFile.base]. The last part
  /// ties it to the bytes: another program that puts new ones there leaves this as it is.
  static const _paper = 'pdBase';

  /// `<which marks are in it>-<MD5 of the whole file>`, see [RemoteFile.marks].
  static const _marks = 'pdMarks';

  Uri _uri(String path, [Map<String, String> query = const {}]) =>
      _base.replace(path: path, queryParameters: query.isEmpty ? null : query);

  // Requests

  /// Sends the request [make] builds, once more with a fresh token if Google rejects the current one.
  Future<http.StreamedResponse> _open(
    http.BaseRequest Function() make, {
    Set<int> accept = const {},
    Duration timeout = _timeout,
  }) async {
    for (var attempt = 0; ; attempt++) {
      final http.StreamedResponse res;
      try {
        final req = make()..headers['Authorization'] = 'Bearer ${await _token(renew: attempt > 0)}';
        res = await _client.send(req).timeout(timeout);
      } on TimeoutException {
        throw const RemoteUnavailable('Google Drive did not answer');
      } on SocketException catch (e) {
        throw RemoteUnavailable(e.message);
      } on http.ClientException catch (e) {
        throw RemoteUnavailable(e.message);
      }
      final code = res.statusCode;
      if (code >= 200 && code < 300 || accept.contains(code)) return res;
      final body = await _text(res);
      if (code == 401 && attempt == 0) continue;
      throw _error(code, body);
    }
  }

  static RemoteException _error(int code, String body) {
    var message = 'HTTP $code', reason = '';
    try {
      final e = (jsonDecode(body) as Map)['error'] as Map;
      message = '${e['message']}';
      reason = '${((e['errors'] as List?)?.firstOrNull as Map?)?['reason'] ?? ''}';
    } catch (_) {
      // Not Drive's usual error shape, e.g. a proxy's page: the status code has to do.
    }
    return switch (code) {
      404 => RemoteNotFound(message),
      409 => RemoteAlreadyExists(message),
      429 || >= 500 => RemoteUnavailable(message),
      403 when reason.toLowerCase().contains('ratelimit') => RemoteUnavailable(message),
      // Signed out or access withdrawn: nothing else will work either.
      401 => const RemoteSignedOut('Sign in to Google again'),
      _ => RemoteException(message),
    };
  }

  static Future<String> _text(http.StreamedResponse res) async => utf8.decode(await _bytes(res));

  static Future<Uint8List> _bytes(http.StreamedResponse res) async {
    try {
      return await res.stream.toBytes().timeout(_timeout);
    } on TimeoutException {
      throw const RemoteUnavailable('The connection stalled');
    } on http.ClientException catch (e) {
      throw RemoteUnavailable(e.message);
    }
  }

  Future<Map<String, Object?>> _json(http.BaseRequest Function() make) async =>
      (jsonDecode(await _text(await _open(make))) as Map).cast();

  Future<Map<String, Object?>> _get(String path, [Map<String, String> query = const {}]) =>
      _json(() => http.Request('GET', _uri(path, query)));

  http.Request _jsonRequest(String method, Uri uri, Map<String, Object?> body) => http.Request(method, uri)
    ..headers['Content-Type'] = 'application/json; charset=UTF-8'
    ..body = jsonEncode(body);

  /// Null for files that are not ours, such as the folder.
  static RemoteFile? _file(Map<String, Object?> j) {
    final props = (j['appProperties'] as Map?)?.cast<String, Object?>() ?? const {};
    final kind = switch (props[_kind]) {
      'pdf' => RemoteKind.pdf,
      'notes' => RemoteKind.notes,
      'tree' => RemoteKind.folders,
      'live' => RemoteKind.live,
      _ => null,
    };
    if (kind == null) return null;
    final paper = '${props[_paper] ?? ''}'.split('-'), written = paper.length == 3 && paper[2] == j['md5Checksum'];
    return RemoteFile(
      id: j['id']! as String,
      name: j['name']! as String,
      kind: kind,
      version: '${j['version']}',
      pdfId: props[_pdf] as String?,
      md5: j['md5Checksum'] as String?,
      size: int.tryParse('${j['size']}'),
      base: written && int.tryParse(paper[0]) != null ? (size: int.parse(paper[0]), md5: paper[1]) : null,
      marks: switch ('${props[_marks] ?? ''}'.split('-')) {
        [final marks, final whole] when written && whole == paper[2] => marks,
        _ => null,
      },
      changed: paper.length == 3 && !written && j['md5Checksum'] != null,
      head: j['headRevisionId'] as String?,
      trashed: j['trashed'] == true,
    );
  }

  // Listing

  @override
  Future<String> startToken() async => (await _get('/drive/v3/changes/startPageToken'))['startPageToken']! as String;

  @override
  Future<List<RemoteFile>> listAll() async {
    final out = <RemoteFile>[];
    String? page;
    do {
      final j = await _get('/drive/v3/files', {
        'q':
            "appProperties has { key='$_kind' and value='pdf' } or appProperties has { key='$_kind' and value='notes' } "
            "or appProperties has { key='$_kind' and value='tree' } or appProperties has { key='$_kind' and value='live' }",
        'pageSize': '1000',
        'spaces': 'drive',
        'fields': 'nextPageToken,files($_fileFields)',
        'pageToken': ?page,
      });
      for (final f in j['files']! as List) {
        if (_file((f as Map).cast()) case final file?) out.add(file);
      }
      page = j['nextPageToken'] as String?;
    } while (page != null);
    return out;
  }

  @override
  Future<ChangePage> changes(String token) async {
    final Map<String, Object?> j;
    try {
      j = await _get('/drive/v3/changes', {
        'pageToken': token,
        'pageSize': '1000',
        'spaces': 'drive',
        'includeRemoved': 'true',
        'restrictToMyDrive': 'true',
        'fields': 'nextPageToken,newStartPageToken,changes(fileId,removed,file($_fileFields))',
      });
    } on RemoteUnavailable {
      rethrow;
    } on RemoteException catch (e) {
      // Drive refused the position itself; a full listing puts it right.
      throw RemoteTokenExpired(e.message);
    }
    final next = j['nextPageToken'] as String?;
    return ChangePage(
      [
        for (final c in (j['changes']! as List).cast<Map>())
          if (c['removed'] == true || c['file'] == null)
            RemoteChange(c['fileId'] as String, null)
          else if (_file((c['file'] as Map).cast()) case final f?)
            RemoteChange(f.id, f),
      ],
      next ?? j['newStartPageToken']! as String,
      more: next != null,
    );
  }

  // Writing

  final _ids = <String>[];

  @override
  Future<String> reserveId() async {
    if (_ids.isEmpty) {
      final j = await _get('/drive/v3/files/generateIds', {'count': '50', 'space': 'drive', 'type': 'files'});
      _ids.addAll((j['ids']! as List).cast());
    }
    return _ids.removeLast();
  }

  Future<String>? _folderId;

  /// The app's folder, made on first use. A failed attempt is not remembered.
  Future<String> _folder() => _folderId ??= _findFolder().onError<Object>((e, s) {
    _folderId = null;
    Error.throwWithStackTrace(e, s);
  });

  Future<String> _findFolder() async {
    // Oldest first: should two devices each make one on first use, all settle on the same folder.
    final j = await _get('/drive/v3/files', {
      'q': "mimeType='$_folderType' and trashed=false and appProperties has { key='$_kind' and value='folder' }",
      'orderBy': 'createdTime',
      'pageSize': '1',
      'fields': 'files(id)',
    });
    if ((j['files']! as List).firstOrNull case final Map f) return f['id'] as String;
    final made = await _json(
      () => _jsonRequest('POST', _uri('/drive/v3/files', {'fields': 'id'}), {
        'name': _folderName,
        'mimeType': _folderType,
        'appProperties': {_kind: 'folder'},
      }),
    );
    return made['id']! as String;
  }

  @override
  Future<RemoteFile> createPdf(String id, String name, String path) async {
    final total = await fileLength(path);
    final folder = await _folder();
    final start = await _open(
      () => _jsonRequest('POST', _uri('/upload/drive/v3/files', {'uploadType': 'resumable', 'fields': _fileFields}), {
        'id': id,
        'name': name,
        'parents': [folder],
        'mimeType': 'application/pdf',
        'appProperties': {_kind: 'pdf'},
      })..headers.addAll({'X-Upload-Content-Type': 'application/pdf', 'X-Upload-Content-Length': '$total'}),
    );
    await _text(start);
    return _send(_session(start, '/upload/drive/v3/files'), path, total, Uint8List(0));
  }

  static const _inBrowser = bool.fromEnvironment('dart.library.js_interop');

  /// Sends the first [size] bytes of the file [path], and [tail] behind them. Drive puts them in place once all have arrived.
  Future<RemoteFile> _send(Uri session, String path, int size, Uint8List tail) async {
    final total = size + tail.length;
    if (_inBrowser) return _sendAtOnce(session, path, size, tail);
    Stream<List<int>> part(int from, int to) async* {
      if (from < size) yield* readPart(path, from, math.min(to, size));
      if (to > size) yield Uint8List.sublistView(tail, math.max(0, from - size), to - size);
    }

    var sent = 0, failures = 0;
    while (true) {
      final end = inChunks ? math.min(sent + chunkSize, total) : total;
      final from = sent;
      try {
        final res = await _open(
          () {
            final req = http.StreamedRequest('PUT', session)
              ..contentLength = end - from
              ..headers['Content-Range'] = total == 0 ? 'bytes */0' : 'bytes $from-${end - 1}/$total';
            part(from, end).listen(req.sink.add, onError: req.sink.addError, onDone: req.sink.close);
            return req;
          },
          accept: {308},
          // Slow connections get the time they need: at least 25 KB each second.
          timeout: _timeout + Duration(seconds: (end - from) ~/ 25000),
        );
        final body = await _text(res);
        if (res.statusCode != 308) return _file((jsonDecode(body) as Map).cast())!;
        sent = _received(res);
        if (sent > from) failures = 0;
      } on RemoteUnavailable {
        // Ask Drive how much arrived and carry on from there.
        if (!inChunks || ++failures > 4) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 250 << failures));
        final res = await _open(
          () => http.Request('PUT', session)..headers['Content-Range'] = 'bytes */$total',
          accept: {308},
        );
        final body = await _text(res);
        if (res.statusCode != 308) return _file((jsonDecode(body) as Map).cast())!;
        sent = _received(res);
      }
    }
  }

  Future<RemoteFile> _sendAtOnce(Uri session, String path, int size, Uint8List tail) async {
    final total = size + tail.length;
    final ({int status, String body}) res;
    try {
      res = await sendJoined(
        session,
        {
          'Authorization': 'Bearer ${await _token()}',
          'Content-Range': total == 0 ? 'bytes */0' : 'bytes 0-${total - 1}/$total',
        },
        path,
        size,
        tail,
      ).timeout(_timeout + Duration(seconds: total ~/ 25000));
    } on RemoteException {
      rethrow;
    } catch (e) {
      throw RemoteUnavailable('The upload was interrupted: $e');
    }
    if (res.status == 308) throw const RemoteUnavailable('The upload was interrupted');
    if (res.status < 200 || res.status >= 300) throw _error(res.status, res.body);
    return _file((jsonDecode(res.body) as Map).cast())!;
  }

  // The PDF with the marks in it

  @override
  Future<RemoteFile> look(String id) async =>
      _file(await _get('/drive/v3/files/$id', {'fields': _fileFields})) ?? (throw RemoteNotFound(id));

  /// Drive takes what belongs to the file's description and its bytes in one step, so they always fit each other.
  Future<RemoteFile> _replace(String id, String path, int size, Uint8List tail, Map<String, Object?> about) async {
    final at = '/upload/drive/v3/files/$id';
    final start = await _open(
      () => _jsonRequest('PATCH', _uri(at, {'uploadType': 'resumable', 'fields': _fileFields}), about)
        ..headers.addAll({
          'X-Upload-Content-Type': 'application/pdf',
          'X-Upload-Content-Length': '${size + tail.length}',
        }),
    );
    await _text(start);
    return _send(_session(start, at), path, size, tail);
  }

  @override
  Future<RemoteFile> replacePdf(
    String id,
    String path,
    Uint8List tail, {
    required Fingerprint base,
    required Fingerprint whole,
    required String marks,
  }) => _replace(id, path, base.size, tail, {
    'appProperties': {_paper: '${base.size}-${base.md5}-${whole.md5}', _marks: '$marks-${whole.md5}'},
  });

  @override
  Future<RemoteFile> putBack(String id, String path) async =>
      _replace(id, path, await fileLength(path), Uint8List(0), const {});

  @override
  Future<List<({String id, String? md5})>> revisions(String id) async {
    final all = <Map<String, Object?>>[];
    String? page;
    do {
      final j = await _get('/drive/v3/files/$id/revisions', {
        'pageSize': '1000',
        'fields': 'nextPageToken,revisions(id,md5Checksum,modifiedTime)',
        'pageToken': ?page,
      });
      all.addAll([for (final r in j['revisions']! as List) (r as Map).cast()]);
      page = j['nextPageToken'] as String?;
    } while (page != null);
    // The order is not promised. Of two at the same time the one listed first stays first.
    final order = [for (final (i, r) in all.indexed) ('${r['modifiedTime']}', i, r)]
      ..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    return [for (final (_, _, r) in order) (id: r['id']! as String, md5: r['md5Checksum'] as String?)];
  }

  @override
  Future<void> downloadRevision(String id, String revision, String toPath) =>
      _download('/drive/v3/files/$id/revisions/$revision', toPath);

  /// Where to send the PDF. A browser may hide the address itself, but then gives the number it is made of.
  Uri _session(http.StreamedResponse start, String path) {
    if (start.headers['location'] case final address?) return Uri.parse(address);
    if (start.headers['x-guploader-uploadid'] case final id?) {
      return _uri(path, {'uploadType': 'resumable', 'fields': _fileFields, 'upload_id': id});
    }
    throw const RemoteUnavailable('No upload address');
  }

  /// How many bytes Drive holds, from `Range: bytes=0-N`; no header means none.
  static int _received(http.StreamedResponse res) {
    final m = RegExp(r'-(\d+)$').firstMatch(res.headers['range'] ?? '');
    return m == null ? 0 : int.parse(m[1]!) + 1;
  }

  @override
  Future<RemoteFile> createNotes(String id, String pdfId, String device, List<int> bytes) =>
      _createJson(id, '$pdfId.$device.json', {_kind: 'notes', _pdf: pdfId, _device: device}, bytes);

  @override
  Future<RemoteFile> createFolders(String id, String device, List<int> bytes) =>
      _createJson(id, 'folders.$device.json', {_kind: 'tree', _device: device}, bytes);

  @override
  Future<RemoteFile> createLive(String id, String device, List<int> bytes) =>
      _createJson(id, 'live.$device.json', {_kind: 'live', _device: device}, bytes);

  Future<RemoteFile> _createJson(String id, String name, Map<String, String> props, List<int> bytes) async {
    final folder = await _folder();
    const boundary = 'paperdesk-part';
    final meta = jsonEncode({
      'id': id,
      'name': name,
      'parents': [folder],
      'mimeType': 'application/json',
      'appProperties': props,
    });
    final body =
        (BytesBuilder(copy: false)
              ..add(utf8.encode('--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$meta\r\n'))
              ..add(utf8.encode('--$boundary\r\nContent-Type: application/json\r\n\r\n'))
              ..add(bytes)
              ..add(utf8.encode('\r\n--$boundary--')))
            .takeBytes();
    return _file(
      await _json(
        () => http.Request('POST', _uri('/upload/drive/v3/files', {'uploadType': 'multipart', 'fields': _fileFields}))
          ..headers['Content-Type'] = 'multipart/related; boundary=$boundary'
          ..bodyBytes = body,
      ),
    )!;
  }

  @override
  Future<RemoteFile> updateNotes(String id, List<int> bytes) async => _file(
    await _json(
      () => http.Request('PATCH', _uri('/upload/drive/v3/files/$id', {'uploadType': 'media', 'fields': _fileFields}))
        ..headers['Content-Type'] = 'application/json'
        ..bodyBytes = bytes,
    ),
  )!;

  @override
  Future<RemoteFile> setMeta(String id, {String? name, bool? trashed}) async => _file(
    await _json(
      () => _jsonRequest('PATCH', _uri('/drive/v3/files/$id', {'fields': _fileFields}), {
        'name': ?name,
        'trashed': ?trashed,
      }),
    ),
  )!;

  // Reading

  Future<http.StreamedResponse> _media(String path) => _open(() => http.Request('GET', _uri(path, {'alt': 'media'})));

  @override
  Future<List<int>> readNotes(String id) async => _bytes(await _media('/drive/v3/files/$id'));

  @override
  Future<void> downloadPdf(String id, String toPath, {Progress? onProgress}) =>
      _download('/drive/v3/files/$id', toPath, onProgress: onProgress);

  Future<void> _download(String path, String toPath, {Progress? onProgress}) async {
    final res = await _media(path);
    final total = res.contentLength ?? 0;
    var done = 0;
    try {
      await writeFile(
        toPath,
        res.stream.timeout(_timeout).map((chunk) {
          onProgress?.call(done += chunk.length, total);
          return chunk;
        }),
      );
    } on TimeoutException {
      throw const RemoteUnavailable('The download stalled');
    } on http.ClientException catch (e) {
      throw RemoteUnavailable(e.message);
    }
  }
}
