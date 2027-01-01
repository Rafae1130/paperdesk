/// Signing in to Google from a desktop app: the browser shows Google's own page, and the answer comes
/// back to a one-time address on this computer (OAuth 2.0 for installed apps, with PKCE).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../core/remote.dart';

class SignInException implements Exception {
  const SignInException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The "Desktop app" client made in the Google Cloud console. Google does not treat its secret as
/// confidential: it names the app, and gives no access by itself.
class GoogleClient {
  const GoogleClient(this.id, this.secret);

  /// Reads the JSON file the console offers for download.
  factory GoogleClient.fromJson(String text) {
    try {
      final j = (jsonDecode(text) as Map)['installed'] as Map;
      return GoogleClient(j['client_id'] as String, j['client_secret'] as String);
    } catch (_) {
      throw const SignInException('This is not the file of a Google "Desktop app" client');
    }
  }

  final String id, secret;
}

class GoogleAuth {
  GoogleAuth(this._client, this._http, this._file, {Uri? authUri, Uri? tokenUri})
    : _authUri = authUri ?? Uri.parse('https://accounts.google.com/o/oauth2/v2/auth'),
      _tokenUri = tokenUri ?? Uri.parse('https://oauth2.googleapis.com/token');

  /// Only files this app made or was given: it cannot see the rest of the user's Drive.
  static const scope = 'https://www.googleapis.com/auth/drive.file';

  final GoogleClient _client;
  final http.Client _http;

  /// Holds the long-lived token; readable by this user only.
  final File _file;
  final Uri _authUri, _tokenUri;

  String? _access;
  DateTime _expires = DateTime(0);
  Future<String>? _renewing;

  bool get signedIn => _file.existsSync();

  static String _random() {
    final r = Random.secure();
    return base64Url.encode([for (var i = 0; i < 32; i++) r.nextInt(256)]).replaceAll('=', '');
  }

  /// [openBrowser] shows the given address to the user.
  Future<void> signIn(
    Future<void> Function(Uri uri) openBrowser, {
    Duration timeout = const Duration(minutes: 5),
  }) async {
    final verifier = _random(), state = _random();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final back = 'http://127.0.0.1:${server.port}';
      await openBrowser(
        _authUri.replace(
          queryParameters: {
            'client_id': _client.id,
            'redirect_uri': back,
            'response_type': 'code',
            'scope': scope,
            'code_challenge': base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', ''),
            'code_challenge_method': 'S256',
            'state': state,
            // Without these Google may leave out the long-lived token.
            'access_type': 'offline',
            'prompt': 'consent',
          },
        ),
      );
      final code = await _answer(
        server,
        state,
      ).timeout(timeout, onTimeout: () => throw const SignInException('Sign-in was not completed in time'));
      final j = await _token({
        'grant_type': 'authorization_code',
        'code': code,
        'code_verifier': verifier,
        'redirect_uri': back,
      });
      final refresh = j['refresh_token'] as String?;
      if (refresh == null) throw const SignInException('Google did not allow staying signed in');
      if (!'${j['scope']}'.split(' ').contains(scope)) {
        throw const SignInException('Access to Drive was not ticked on Google\'s page');
      }
      await _save(refresh);
    } finally {
      await server.close(force: true);
    }
  }

  /// Waits for the browser to come back. Requests that do not carry our [state] are not from this sign-in.
  static Future<String> _answer(HttpServer server, String state) async {
    await for (final r in server) {
      final q = r.uri.queryParameters;
      final ours = q['state'] == state;
      final code = q['code'];
      r.response
        ..statusCode = ours ? 200 : 404
        ..headers.contentType = ContentType.html
        ..write(
          !ours
              ? 'Not found'
              : code == null
              ? 'Sign-in was cancelled. You can close this page.'
              : 'Paperdesk is connected. You can close this page.',
        );
      await r.response.close();
      if (!ours) continue;
      if (code == null) throw const SignInException('Sign-in was cancelled');
      return code;
    }
    throw const SignInException('Sign-in was interrupted');
  }

  Future<void> _save(String refresh) async {
    final part = File('${_file.path}.part');
    await part.create(recursive: true);
    // Closed to other users before the token goes in. Elsewhere the app's folder already is.
    if (Platform.isLinux || Platform.isMacOS) await Process.run('chmod', ['600', part.path]);
    await part.writeAsString(jsonEncode({'refresh_token': refresh}), flush: true);
    await part.rename(_file.path);
  }

  Future<Map<String, Object?>> _token(Map<String, String> fields) async {
    final http.Response res;
    try {
      res = await _http
          .post(_tokenUri, body: {'client_id': _client.id, 'client_secret': _client.secret, ...fields})
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const RemoteUnavailable('Google did not answer');
    } on SocketException catch (e) {
      throw RemoteUnavailable(e.message);
    } on http.ClientException catch (e) {
      throw RemoteUnavailable(e.message);
    }
    Map<String, Object?> j;
    try {
      j = (jsonDecode(res.body) as Map).cast();
    } catch (_) {
      throw RemoteUnavailable('Google answered with HTTP ${res.statusCode}');
    }
    if (res.statusCode == 200) {
      _access = j['access_token'] as String;
      // A minute early, so a token does not run out on its way.
      _expires = DateTime.now().add(Duration(seconds: (j['expires_in'] as num).toInt() - 60));
      return j;
    }
    if (j['error'] == 'invalid_grant') throw const SignInException('Google ended this sign-in; connect again');
    if (res.statusCode >= 500 || res.statusCode == 429) throw RemoteUnavailable('Google is busy (${res.statusCode})');
    throw SignInException('Google refused: ${j['error_description'] ?? j['error']}');
  }

  /// A token for the Drive API; a [TokenSource].
  Future<String> accessToken({bool renew = false}) {
    if (!renew && _access != null && DateTime.now().isBefore(_expires)) return Future.value(_access!);
    // Requests run side by side; they share one renewal.
    return _renewing ??= _renew().whenComplete(() => _renewing = null);
  }

  Future<String> _renew() async {
    if (!signedIn) throw const RemoteSignedOut('Not signed in to Google');
    final refresh = (jsonDecode(await _file.readAsString()) as Map)['refresh_token'] as String;
    try {
      await _token({'grant_type': 'refresh_token', 'refresh_token': refresh});
    } on SignInException catch (e) {
      // Edits stay queued on this device until the user connects again.
      throw RemoteSignedOut(e.message);
    }
    return _access!;
  }
}
