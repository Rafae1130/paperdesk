/// A small stand-in for Google Drive, for testing sync between computers without a Google account:
///
///   dart run tool/fake_drive.dart [--host=127.0.0.1] [--port=8099] [--slow=MILLISECONDS] [--restless]
///   paperdesk --data-dir=/tmp/a --drive-server=http://127.0.0.1:8099
///
/// A PDF can be replaced in one step or in parts ("resumable"); the file stays as it was until all parts are there. Every replacement is a
/// revision, which can be listed and read, as in Drive. Nothing can be refused on account of somebody else's change: version 3 of Drive's
/// interface has no such condition. POST /debug/lose makes the next replacement of a PDF arrive, but its answer get lost; POST /debug/cut
/// breaks the next one off half way.
///
/// Everything is kept in memory. There is no password: only listen on an address you trust.
/// GET /debug lists the files; POST /debug/down and /debug/up make it refuse and accept requests.
///
/// It also stands in for Google's sign-in with a code, as the browser version uses it: enter the code at /device. The installed
/// apps need no sign-in here. POST /debug/expire ends all access tokens, as Google does after an hour; POST /debug/revoke ends
/// the sign-ins themselves.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class _File {
  _File(this.meta, List<int> bytes) {
    this.bytes = bytes;
  }
  final Map<String, Object?> meta;
  final revisions = <({String id, String md5, String time, List<int> bytes})>[];
  List<int> get bytes => revisions.last.bytes;
  set bytes(List<int> b) => revisions.add((
    id: 'rev${_next++}',
    md5: '${md5.convert(b)}',
    time: DateTime.now().toUtc().toIso8601String(),
    bytes: b,
  ));
  int version = 1;

  /// Of the properties only those given change, and null takes one away.
  void describe(Map<String, Object?> about) {
    final props = {...?meta['appProperties'] as Map?, ...?about['appProperties'] as Map?}
      ..removeWhere((_, v) => v == null);
    meta
      ..addAll(about)
      ..['appProperties'] = props;
  }
}

/// What happens to the next replacement of a PDF: 'lose' or 'cut'.
String? _accident;

final _files = <String, _File>{};
final _log = <String>[];
final _sessions = <String, ({String? replaces, Map<String, Object?> meta, int total, BytesBuilder got})>{};
int _next = 0;
bool _down = false;

/// How long every answer takes, as over a real connection.
Duration _slow = Duration.zero;

/// Counts a file's version up once more a little after it was written, as the real Drive may.
bool _restless = false;

/// Sign-in codes by the device's own long code: null while waiting for the user, then whether they agreed.
final _codes = <String, ({String user, bool? agreed})>{};
final _access = <String>{}, _refresh = <String>{};

Map<String, Object?> _view(String id) {
  final f = _files[id]!;
  return {
    'trashed': false,
    ...f.meta,
    'id': id,
    'version': '${f.version}',
    'md5Checksum': f.revisions.last.md5,
    'headRevisionId': f.revisions.last.id,
    'size': '${f.bytes.length}',
  };
}

void _touch(String id) {
  _files[id]!.version++;
  _log.add(id);
}

Future<void> main(List<String> args) async {
  String option(String name, String fallback) =>
      args.where((a) => a.startsWith('--$name=')).firstOrNull?.substring(name.length + 3) ?? fallback;
  _slow = Duration(milliseconds: int.parse(option('slow', '0')));
  _restless = args.contains('--restless');
  final server = await HttpServer.bind(option('host', '127.0.0.1'), int.parse(option('port', '8099')));
  stdout.writeln('Fake Drive on http://${server.address.address}:${server.port}');
  await for (final r in server) {
    _handle(r).catchError((Object e) => stderr.writeln('${r.method} ${r.uri}: $e')).ignore();
  }
}

/// Google's sign-in, as far as the browser version's helper uses it.
Future<void> _signIn(HttpRequest r, String path, Map<String, String> form) async {
  if (path == '/device/code') {
    final n = _codes.length + 1, device = 'device-$n';
    _codes[device] = (user: 'TEST-${'$n'.padLeft(4, '0')}', agreed: null);
    return _reply(r, {
      'device_code': device,
      'user_code': _codes[device]!.user,
      'verification_url': 'http://localhost:${r.connectionInfo!.localPort}/device',
      'expires_in': 1800,
      'interval': 1,
    });
  }
  if (path == '/device') {
    var says = '';
    if (r.method == 'POST') {
      final code = _codes.keys.where((d) => _codes[d]!.user == form['code']?.trim().toUpperCase()).firstOrNull;
      says = code == null ? 'There is no such code.' : 'Done. Go back to Paperdesk.';
      if (code != null) _codes[code] = (user: _codes[code]!.user, agreed: form['do'] != 'Refuse');
    }
    r.response
      ..headers.contentType = ContentType.html
      ..write(
        '<!DOCTYPE html><title>Stand-in for Google</title><body style="font: 20px sans-serif; margin: 2em">'
        '<h1>Stand-in for Google\'s sign-in</h1><p>$says</p><form method="post">Code: <input name="code" autofocus> '
        '<button name="do" value="Allow">Allow</button> <button name="do" value="Refuse">Refuse</button></form>',
      );
    return r.response.close();
  }
  Map<String, Object?> tokens() {
    final access = 'access-${_next++}';
    _access.add(access);
    return {'access_token': access, 'expires_in': 3599, 'scope': 'https://www.googleapis.com/auth/drive.file'};
  }

  if (form['client_secret'] == null) return _reply(r, {'error': 'invalid_client'}, 401);
  if (form['grant_type'] == 'refresh_token') {
    return _refresh.contains(form['refresh_token'])
        ? _reply(r, tokens())
        : _reply(r, {'error': 'invalid_grant', 'error_description': 'Token has been expired or revoked.'}, 400);
  }
  final code = _codes[form['device_code']];
  if (code == null) return _reply(r, {'error': 'expired_token'}, 400);
  if (code.agreed == null) return _reply(r, {'error': 'authorization_pending'}, 428);
  _codes.remove(form['device_code']);
  if (!code.agreed!) return _reply(r, {'error': 'access_denied'}, 403);
  final refresh = 'refresh-${_next++}';
  _refresh.add(refresh);
  return _reply(r, {...tokens(), 'refresh_token': refresh});
}

/// Lets the browser version on this computer ask, as Google lets any page.
void _allowPages(HttpRequest r) {
  final page = r.headers.value('origin');
  if (page == null || !const {'localhost', '127.0.0.1'}.contains(Uri.tryParse(page)?.host)) return;
  r.response.headers
    ..set('access-control-allow-origin', page)
    ..set('access-control-expose-headers', 'location, range, content-length')
    ..set('access-control-allow-methods', 'GET, POST, PUT, PATCH')
    ..set('access-control-allow-headers', r.headers.value('access-control-request-headers') ?? '');
}

Future<void> _reply(HttpRequest r, Object? body, [int code = 200]) async {
  r.response
    ..statusCode = code
    ..headers.contentType = ContentType.json;
  if (body != null) r.response.write(jsonEncode(body));
  await r.response.close();
}

Future<void> _error(HttpRequest r, int code, String reason) => _reply(r, {
  'error': {
    'message': reason,
    'errors': [
      {'reason': reason},
    ],
  },
}, code);

Future<void> _handle(HttpRequest r) async {
  final all = BytesBuilder(copy: false);
  await r.forEach(all.add);
  final body = all.takeBytes();
  final path = r.uri.path, q = r.uri.queryParameters;
  if (path == '/debug/down' || path == '/debug/up') {
    _down = path.endsWith('down');
    return _reply(r, {'down': _down});
  }
  if (path == '/debug/lose' || path == '/debug/cut') {
    _accident = path.split('/').last;
    return _reply(r, {'next': _accident});
  }
  if (path == '/debug/expire' || path == '/debug/revoke') {
    _access.clear();
    if (path.endsWith('revoke')) _refresh.clear();
    return _reply(r, {'signed in': _refresh.length});
  }
  if (path == '/debug') return _reply(r, [for (final id in _files.keys) _view(id)]);
  if (path == '/debug/codes') return _reply(r, [for (final c in _codes.values) c.user]);
  final google = const {'/device/code', '/device', '/token'}.contains(path);
  if (!google) _allowPages(r);
  if (r.method == 'OPTIONS') return _reply(r, null, 204);
  if (_slow > Duration.zero) await Future<void>.delayed(_slow);
  if (_down) return _error(r, 503, 'backendError');
  if (google) return _signIn(r, path, Uri.splitQueryString(utf8.decode(body)));
  // The installed apps say "test", without signing in.
  final token = r.headers.value('authorization')?.split(' ').last;
  if (!path.startsWith('/session/') && token != 'test' && !_access.contains(token)) {
    return _error(r, 401, 'authError');
  }

  Map<String, Object?> json() => (jsonDecode(utf8.decode(body)) as Map).cast();
  Future<void> create(Map<String, Object?> meta, List<int> bytes) {
    final id = meta['id'] as String? ?? 'fake${_next++}';
    if (_files.containsKey(id)) return _error(r, 409, 'fileIdInUse');
    _files[id] = _File({...meta}..remove('id'), bytes);
    _log.add(id);
    return _reply(r, _view(id));
  }

  final id = RegExp(r'/files/([^/]+)$').firstMatch(path)?[1];
  switch ((r.method, path)) {
    case ('GET', '/drive/v3/files/generateIds'):
      return _reply(r, {
        'ids': [for (var i = 0; i < int.parse(q['count'] ?? '10'); i++) 'fake${_next++}'],
      });
    case ('GET', '/drive/v3/changes/startPageToken'):
      return _reply(r, {'startPageToken': '${_log.length}'});
    case ('GET', '/drive/v3/changes'):
      final from = int.tryParse(q['pageToken'] ?? '');
      if (from == null || from > _log.length) return _error(r, 400, 'invalid');
      return _reply(r, {
        'newStartPageToken': '${_log.length}',
        'changes': [
          for (final id in _log.sublist(from).toSet())
            {'fileId': id, 'removed': !_files.containsKey(id), if (_files.containsKey(id)) 'file': _view(id)},
        ],
      });
    case ('GET', '/drive/v3/files'):
      final kinds = RegExp(r"value='(\w+)'").allMatches(q['q'] ?? '').map((m) => m[1]).toSet();
      return _reply(r, {
        'files': [
          for (final id in _files.keys)
            if (kinds.contains((_files[id]!.meta['appProperties'] as Map?)?['pdKind'])) _view(id),
        ],
      });
    case ('POST', '/drive/v3/files'):
      return create(json(), const []);
    case ('POST', '/upload/drive/v3/files') when q['uploadType'] == 'resumable':
      final meta = json();
      if (_files.containsKey(meta['id'])) return _error(r, 409, 'fileIdInUse');
      final s = 's${_sessions.length}';
      _sessions[s] = (
        replaces: null,
        meta: meta,
        total: int.parse(r.headers.value('x-upload-content-length')!),
        got: BytesBuilder(),
      );
      r.response.headers.set('location', '${r.requestedUri.origin}/session/$s');
      return _reply(r, null);
    case ('PATCH', _) when path.startsWith('/upload/') && q['uploadType'] == 'resumable':
      if (!_files.containsKey(id)) return _error(r, 404, 'notFound');
      final s = 's${_sessions.length}';
      _sessions[s] = (
        replaces: id,
        meta: body.isEmpty ? {} : json(),
        total: int.parse(r.headers.value('x-upload-content-length')!),
        got: BytesBuilder(),
      );
      r.response.headers.set('location', '${r.requestedUri.origin}/session/$s');
      return _reply(r, null);
    case ('POST', '/upload/drive/v3/files'):
      final text = utf8.decode(body);
      final parts = text.split('--${r.headers.contentType!.parameters['boundary']}');
      String content(String part) => part.substring(part.indexOf('\r\n\r\n') + 4, part.length - 2);
      return create((jsonDecode(content(parts[1])) as Map).cast(), utf8.encode(content(parts[2])));
    case ('PUT', _) when path.startsWith('/session/'):
      final s = _sessions[path.split('/').last]!;
      final from = RegExp(r'bytes (\d+)-').firstMatch(r.headers.value('content-range')!);
      final accident = s.replaces == null ? null : _accident;
      if (accident != null) _accident = null;
      if (accident == 'cut') return (await r.response.detachSocket(writeHeaders: false)).destroy();
      if (from != null && int.parse(from[1]!) == s.got.length) s.got.add(body);
      if (s.got.length == s.total) {
        final target = s.replaces;
        if (target == null) return create(s.meta, s.got.toBytes());
        _files[target]!
          ..bytes = s.got.toBytes()
          ..describe(s.meta);
        _touch(target);
        if (accident == 'lose') return (await r.response.detachSocket(writeHeaders: false)).destroy();
        return _reply(r, _view(target));
      }
      if (s.got.isNotEmpty) r.response.headers.set('range', 'bytes=0-${s.got.length - 1}');
      return _reply(r, null, 308);
  }
  if (RegExp(r'/files/([^/]+)/revisions(?:/([^/]+))?$').firstMatch(path) case final m? when r.method == 'GET') {
    final f = _files[m[1]];
    if (f == null) return _error(r, 404, 'notFound');
    if (m[2] == null) {
      return _reply(r, {
        'revisions': [
          for (final v in f.revisions)
            {'id': v.id, 'md5Checksum': v.md5, 'modifiedTime': v.time, 'size': '${v.bytes.length}'},
        ],
      });
    }
    final v = f.revisions.where((v) => v.id == m[2]).firstOrNull;
    if (v == null) return _error(r, 404, 'notFound');
    r.response
      ..contentLength = v.bytes.length
      ..add(v.bytes);
    return r.response.close();
  }
  final f = _files[id];
  if (f == null) return _error(r, 404, 'notFound');
  if (r.method == 'GET' && q['alt'] == 'media') {
    r.response
      ..contentLength = f.bytes.length
      ..add(f.bytes);
    return r.response.close();
  }
  if (r.method == 'PATCH') {
    path.startsWith('/upload/') ? f.bytes = body : f.describe(json());
    _touch(id!);
    if (_restless) Timer(const Duration(milliseconds: 900), () => _touch(id));
    return _reply(r, _view(id));
  }
  return _reply(r, _view(id!));
}
