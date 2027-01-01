import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/drive/drive_remote.dart';

/// A local server standing in for Drive's documented behaviour. It shows the client handles those
/// replies; it cannot show that Google really sends them.
class DriveStub {
  late final HttpServer _server;
  final requests = <String>[];
  final received = <int>[];
  int total = 0;

  /// Drop the connection while receiving these upload requests (0 = first chunk).
  Set<int> dropChunks = {};
  int _chunk = 0;
  int folders = 0;
  String? folderName;

  /// Next replies to give instead of the normal ones.
  final canned = <(int, Object)>[];

  /// Told what files are searched for.
  void Function(String question)? seen;

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> start() async {
    _server = await HttpServer.bind('127.0.0.1', 0);
    _server.listen((r) => _handle(r).catchError((Object _) {}));
  }

  Future<void> stop() => _server.close(force: true);

  static Map<String, Object?> file(String id, {String kind = 'pdf', Map<String, String> more = const {}}) => {
    'id': id,
    'name': 'name-$id',
    'version': '7',
    'size': '10',
    'trashed': false,
    'appProperties': {'pdKind': kind, ...more},
  };

  Future<void> _reply(HttpRequest r, int code, Object? body) async {
    r.response.statusCode = code;
    if (body != null) r.response.write(jsonEncode(body));
    await r.response.close();
  }

  Future<void> _handle(HttpRequest r) async {
    final path = r.uri.path, q = r.uri.queryParameters;
    requests.add('${r.method} $path ${r.headers.value('authorization')}');
    if (path == '/session') return _upload(r);
    if (q['q'] case final question?) seen?.call(question);
    final body = await utf8.decodeStream(r);
    if (canned.isNotEmpty) {
      final (code, reply) = canned.removeAt(0);
      return _reply(r, code, reply);
    }
    switch ((r.method, path)) {
      case ('GET', '/drive/v3/files') when q['q']!.contains('folder'):
        return _reply(r, 200, {
          'files': [
            for (var i = 0; i < folders; i++) {'id': 'folder'},
          ],
        });
      case ('POST', '/drive/v3/files'):
        folders++;
        folderName = (jsonDecode(body) as Map)['name'] as String;
        return _reply(r, 200, {'id': 'folder'});
      case ('POST', '/upload/drive/v3/files') when q['uploadType'] == 'resumable':
        total = int.parse(r.headers.value('x-upload-content-length')!);
        expect((jsonDecode(body) as Map)['parents'], ['folder']);
        r.response.headers.set('location', '$base/session');
        return _reply(r, 200, null);
      case ('POST', '/upload/drive/v3/files'):
        expect(body, contains('"records":[]'));
        return _reply(r, 200, file('n1', kind: 'notes', more: {'pdPdf': 'p1'}));
    }
    return _reply(r, 500, {});
  }

  Future<void> _upload(HttpRequest r) async {
    final range = r.headers.value('content-range')!;
    if (!range.startsWith('bytes */')) {
      final from = int.parse(RegExp(r'bytes (\d+)-').firstMatch(range)![1]!);
      expect(from, received.length, reason: 'chunks must continue where the server stopped');
      final drop = dropChunks.contains(_chunk++);
      final data = [for (final part in await r.toList()) ...part];
      if (drop) {
        // Drive keeps what it got in multiples of 256 KiB, then the connection dies.
        received.addAll(data.take((256 << 10) * 1));
        final socket = await r.response.detachSocket(writeHeaders: false);
        return socket.destroy();
      }
      received.addAll(data);
    } else {
      await r.drain<void>();
    }
    if (received.length == total) return _reply(r, 200, file('p1'));
    if (received.isNotEmpty) r.response.headers.set('range', 'bytes=0-${received.length - 1}');
    return _reply(r, 308, null);
  }
}

void main() {
  late DriveStub stub;
  late DriveRemote drive;
  late http.Client client;
  late Directory tmp;
  final renewals = <bool>[];

  setUp(() async {
    // flutter_test blocks real sockets by default; this one never leaves the computer.
    HttpOverrides.global = null;
    tmp = Directory.systemTemp.createTempSync('paperdesk_drive');
    stub = DriveStub();
    await stub.start();
    client = http.Client();
    renewals.clear();
    drive = DriveRemote(
      client,
      ({renew = false}) async {
        renewals.add(renew);
        return renew ? 'fresh' : 'old';
      },
      base: stub.base,
      chunkSize: 512 << 10,
    );
  });

  tearDown(() async {
    client.close();
    await stub.stop();
    tmp.deleteSync(recursive: true);
  });

  File pdf(int size) {
    final r = Random(1);
    return File('${tmp.path}/a.pdf')..writeAsBytesSync([for (var i = 0; i < size; i++) r.nextInt(256)]);
  }

  test('uploads in chunks', () async {
    final f = pdf((1 << 20) + 12345);
    final made = await drive.createPdf('p1', 'a.pdf', f.path);
    expect(made.id, 'p1');
    expect(stub.received, f.readAsBytesSync());
    expect(stub.requests.where((r) => r.startsWith('PUT ')), hasLength(3));
  });

  test('a dropped connection resumes and the file arrives intact', () async {
    final f = pdf((1 << 20) + 12345);
    stub.dropChunks = {1, 2};
    await drive.createPdf('p1', 'a.pdf', f.path);
    expect(stub.received, f.readAsBytesSync());
  });

  test('the folder is looked up once and made only if missing', () async {
    await Future.wait([
      for (var i = 0; i < 3; i++) drive.createNotes('n$i', 'p1', 'dev', utf8.encode('{"records":[]}')),
    ]);
    expect(stub.folders, 1);
    expect(stub.folderName, 'Paperdesk', reason: 'the user sees it in Drive');
    expect(stub.requests.where((r) => r.startsWith('GET /drive/v3/files ')), hasLength(1));
  });

  test('a refused token is renewed once', () async {
    stub.canned
      ..add((
        401,
        {
          'error': {'message': 'expired'},
        },
      ))
      ..add((200, {'startPageToken': '42'}));
    expect(await drive.startToken(), '42');
    expect(renewals, [false, true]);
    expect(stub.requests.last, endsWith('Bearer fresh'));
  });

  Object error(String message, [String? reason]) => {
    'error': {
      'message': message,
      'errors': [
        {'reason': ?reason},
      ],
    },
  };

  test('errors are sorted into retry, gone and duplicate', () async {
    for (final (code, reason, matcher) in [
      (404, 'notFound', isA<RemoteNotFound>()),
      (409, 'fileIdInUse', isA<RemoteAlreadyExists>()),
      (429, 'rateLimitExceeded', isA<RemoteUnavailable>()),
      (403, 'userRateLimitExceeded', isA<RemoteUnavailable>()),
      (503, 'backendError', isA<RemoteUnavailable>()),
      (403, 'insufficientFilePermissions', isNot(isA<RemoteUnavailable>())),
    ]) {
      stub.canned.add((code, error('m', reason)));
      await expectLater(drive.setMeta('x', name: 'y'), throwsA(matcher), reason: '$code $reason');
    }
  });

  test('a refused change position asks for a full listing, but being busy does not', () async {
    stub.canned.add((400, error('Invalid Value', 'invalid')));
    await expectLater(drive.changes('1'), throwsA(isA<RemoteTokenExpired>()));
    stub.canned.add((503, error('busy')));
    await expectLater(drive.changes('1'), throwsA(isA<RemoteUnavailable>()));
  });

  test('changes: keeps our files, skips others, reports removals and paging', () async {
    stub.canned.add((
      200,
      {
        'newStartPageToken': '9',
        'changes': [
          {'fileId': 'p1', 'removed': false, 'file': DriveStub.file('p1')},
          {
            'fileId': 'n1',
            'removed': false,
            'file': DriveStub.file('n1', kind: 'notes', more: {'pdPdf': 'p1'}),
          },
          {'fileId': 'f', 'removed': false, 'file': DriveStub.file('f', kind: 'folder')},
          {'fileId': 'gone', 'removed': true},
        ],
      },
    ));
    final page = await drive.changes('1');
    expect(page.changes.map((c) => c.id), ['p1', 'n1', 'gone']);
    expect(page.changes[1].file!.pdfId, 'p1');
    expect(page.changes.last.file, isNull);
    expect((page.nextToken, page.more), ('9', false));
  });

  test('the file about the folders is asked for and recognised', () async {
    stub.canned.add((
      200,
      {
        'files': [DriveStub.file('t', kind: 'tree'), DriveStub.file('f', kind: 'folder')],
      },
    ));
    final asked = <String>[];
    stub.seen = asked.add;
    expect([for (final f in await drive.listAll()) (f.id, f.kind)], [('t', RemoteKind.folders)]);
    for (final kind in ['pdf', 'notes', 'tree']) {
      expect(asked.single, contains("value='$kind'"));
    }
  });

  test('no server at all counts as offline', () async {
    await stub.stop();
    await expectLater(drive.startToken(), throwsA(isA<RemoteUnavailable>()));
    await stub.start().catchError((Object _) {}); // so tearDown has something to stop
  });
}
