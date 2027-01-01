/// Signing in with ChatGPT, so that questions are paid by the user's ChatGPT plan (developers.openai.com/siwc/token-sharing-open-source).
///
/// The first sign-in registers Paperdesk for this account; OpenAI gives it a number of its own (`client_id`), used from then on.
/// OpenAI sends the browser back to an address on the same computer. An installed app listens there. On an iPad nobody does, so the
/// user copies the address of the page that cannot be opened.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../core/store.dart';
import 'ai.dart';
import 'id_token.dart';

const _issuer = 'https://auth.openai.com', _resource = 'https://api.openai.com/v1';
const _plan = 'chatgpt.tokens.use.direct', _firstClient = 'dynamic_agent_client';
const _callback = '/auth/callback', _port = 1455;

String _random() {
  final r = Random.secure();
  return base64Url.encode([for (var i = 0; i < 32; i++) r.nextInt(256)]).replaceAll('=', '');
}

/// What went wrong with a sign-in, in plain words.
class SignInProblem implements Exception {
  const SignInProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One try to sign in. Useless to anybody without the address that OpenAI sends back.
class Attempt {
  Attempt({required this.client, required this.back, String? state, String? nonce, String? verifier, DateTime? until})
    : state = state ?? _random(),
      nonce = nonce ?? _random(),
      verifier = verifier ?? _random(),
      until = until ?? DateTime.now().add(const Duration(minutes: 30));

  static Attempt? fromJson(String? text) {
    try {
      final j = (jsonDecode(text!) as Map).cast<String, Object?>();
      final a = Attempt(
        client: j['client'] as String?,
        back: j['back']! as String,
        state: j['state']! as String,
        nonce: j['nonce']! as String,
        verifier: j['verifier']! as String,
        until: DateTime.fromMillisecondsSinceEpoch(j['until']! as int),
      );
      return a.over ? null : a;
    } catch (_) {
      return null;
    }
  }

  /// Paperdesk's number from an earlier sign-in; null for the first.
  final String? client;
  final String back, state, nonce, verifier;
  final DateTime until;
  bool get over => DateTime.now().isAfter(until);

  String toJson() => jsonEncode({
    'client': client,
    'back': back,
    'state': state,
    'nonce': nonce,
    'verifier': verifier,
    'until': until.millisecondsSinceEpoch,
  });

  Uri page(Uri auth, String host) => auth.replace(
    path: '/api/accounts/authorize',
    queryParameters: {
      'client_id': client ?? _firstClient,
      if (client == null) 'agent_name_hint': 'Paperdesk',
      'ext_agent_host_id': host,
      'response_type': 'code',
      'redirect_uri': back,
      'scope': 'openid profile email offline_access resource.invoke $_plan',
      'resource': _resource,
      'state': state,
      'nonce': nonce,
      'code_challenge': base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', ''),
      'code_challenge_method': 'S256',
    },
  );

  /// What OpenAI sent back, from the address of the page that could not be opened. Says what is wrong with anything else.
  ({String code, String client}) read(String pasted) {
    // An address copied from a page may come with blanks and line ends in it.
    final text = pasted.replaceAll(RegExp(r'\s+'), '');
    if (text.isEmpty) throw const SignInProblem('Nothing arrived. Copy the address once more, then paste it here.');
    final Uri? uri;
    final Map<String, String> q;
    try {
      uri = Uri.tryParse(text.contains('://') ? text : 'http://$text');
      q = uri?.queryParameters ?? const {};
    } catch (_) {
      throw const SignInProblem(
        'That is not a whole address. Copy the address of the page that cannot be opened once more.',
      );
    }
    if (uri == null || uri.host != '127.0.0.1') {
      throw SignInProblem(
        uri != null && uri.host.endsWith('openai.com') || uri != null && uri.host.endsWith('chatgpt.com')
            ? 'This is the address of ChatGPT\'s own page. Finish signing in there first. The page after it cannot be opened: its '
                  'address is the right one. It begins with 127.0.0.1.'
            : 'That is not the address of the page that cannot be opened. The right one begins with 127.0.0.1.',
      );
    }
    if (q['error'] == null && q['code'] == null) {
      throw SignInProblem(
        'Only the beginning of the address arrived (${text.length} characters). Copy all of it: it is several hundred characters long.',
      );
    }
    if (q['state'] != state) {
      throw SignInProblem(
        q['state'] == null
            ? 'The end of the address is missing. Copy all of it.'
            : 'This address belongs to an earlier try. Begin again with step 1.',
      );
    }
    if (over) throw const SignInProblem('This try has expired. Begin again with step 1.');
    if (q['error'] case final e?) {
      throw SignInProblem(
        e == 'access_denied'
            ? 'The sign-in was refused on ChatGPT\'s page.'
            : 'ChatGPT did not complete the sign-in. Try again.',
      );
    }
    final given = q['client_id'];
    if (client != null && given != null && given != client || (client ?? given) == null || given == _firstClient) {
      throw const SignInProblem('ChatGPT did not register Paperdesk. Try again.');
    }
    return (code: q['code']!, client: client ?? given!);
  }
}

/// Access to OpenAI for this device. [pass] is valid for an hour and never stored where a web page's scripts can read it.
abstract class GptAccess {
  GptAccess(this.store, this.net, {Uri? auth}) : auth = auth ?? Uri.parse(_issuer);
  final Store store;
  final http.Client net;
  final Uri auth;

  /// Where questions and the list of models go.
  Uri get questions;
  Uri get modelList;
  Map<String, String> get headers => const {};
  String get modelMethod => 'GET';

  bool get signedIn => store.kv(_signed) != null;
  static const _signed = 'gpt_signed_in',
      _client = 'gpt_client',
      _sub = 'gpt_account',
      _host = 'gpt_host',
      _try = 'gpt_attempt';

  /// This device, for OpenAI: made up once, says nothing about it or the user.
  String get host {
    if (store.kv(_host) case final h?) return h;
    final r = Random.secure(), b = [for (var i = 0; i < 16; i++) r.nextInt(256)];
    b[6] = b[6] & 0x0F | 0x40;
    b[8] = b[8] & 0x3F | 0x80;
    final x = [for (final v in b) v.toRadixString(16).padLeft(2, '0')].join();
    final h =
        'urn:uuid:${x.substring(0, 8)}-${x.substring(8, 12)}-${x.substring(12, 16)}-${x.substring(16, 20)}-${x.substring(20)}';
    store.setKv(_host, h);
    return h;
  }

  /// The try that is going on, also after the app has started anew.
  Attempt? get attempt => Attempt.fromJson(store.kv(_try));

  Attempt newAttempt(String back) {
    final a = Attempt(client: store.kv(_client), back: back);
    store.setKv(_try, a.toJson());
    return a;
  }

  void dropAttempt() => store.dropKv(_try);

  String? _pass;
  DateTime _passUntil = DateTime(0);

  void keepPass(Object? pass, Object? seconds) {
    if (pass is! String || pass.isEmpty) throw const SignInProblem('OpenAI did not give access. Try again.');
    _pass = pass;
    // A little early, so that it does not run out on its way.
    _passUntil = DateTime.now().add(Duration(seconds: (seconds is num ? seconds.toInt() : 3600) - 60));
  }

  void signedInAs(String sub, String client) => store.atomically(() {
    store
      ..setKv(_client, client)
      ..setKv(_sub, sub)
      ..setKv(_signed, '1')
      ..dropKv(_try);
  });

  void signedOut() {
    _pass = null;
    store.dropKv(_signed);
  }

  String? get knownClient => store.kv(_client);
  String? get knownAccount => store.kv(_sub);

  /// For another account, or if OpenAI no longer knows Paperdesk's number.
  void forgetClient() => store.atomically(() {
    store
      ..dropKv(_client)
      ..dropKv(_sub);
  });

  /// One after the other: signing in, renewing and signing out all replace the same sign-in.
  Future<void> _turn = Future.value();
  Future<T> inTurn<T>(Future<T> Function() work) {
    final mine = _turn.then((_) => work());
    _turn = mine.then<void>((_) {}, onError: (Object _) {});
    return mine;
  }

  static const _needed = AiProblem(Trouble.signIn, 'Sign in to ChatGPT first.');
  static const ended = AiProblem(
    Trouble.signIn,
    'ChatGPT has ended this sign-in. Sign in again; the chat stays as it is.',
  );
  static const offline = AiProblem(
    Trouble.offline,
    'OpenAI cannot be reached. Look at the connection, then try again.',
  );

  /// [refused]: one that OpenAI has just turned down.
  Future<String> pass({String? refused}) => inTurn(() async {
    if (_pass case final p? when p != refused && DateTime.now().isBefore(_passUntil)) return p;
    if (!signedIn) throw _needed;
    _pass = null;
    await renew(refused: refused != null);
    return _pass!;
  });

  /// Gets a new pass; throws [ended] if the sign-in is over. [refused]: the last one does not work, though it should.
  Future<void> renew({required bool refused});

  /// Exchanges what OpenAI sent back. What was there before is replaced only once the new sign-in has been checked.
  Future<void> exchange(Attempt a, ({String code, String client}) got);

  Future<void> finish(Attempt a, String address) async {
    final got = a.read(address);
    await inTurn(() async {
      try {
        await exchange(a, got);
      } on AiProblem {
        rethrow; // nobody was reached: the same address can be tried again
      } catch (_) {
        dropAttempt(); // it works once
        rethrow;
      }
    });
  }

  /// Also withdraws the access at OpenAI; false if that could not be confirmed.
  Future<bool> signOut();

  static const otherAccount = SignInProblem(
    'That was another ChatGPT account than before. To use it instead, sign in once more.',
  );
}

/// In an installed app, straight to OpenAI. The sign-in lies in the app's own folder, as the one for Google does.
class GptDeskAccess extends GptAccess {
  GptDeskAccess(super.store, super.net, this._file, {super.auth, Uri? api})
    : _api = api ?? Uri.parse('https://api.openai.com');
  final File _file;
  final Uri _api;

  @override
  Uri get questions => _api.replace(path: '/v1/responses');
  @override
  Uri get modelList => _api.replace(path: '/v1/models');

  @override
  bool get signedIn => _file.existsSync();

  HttpServer? _listener;

  /// Opens the browser and waits for it to come back.
  Future<void> signIn(
    Future<void> Function(Uri page) openBrowser, {
    Duration patience = const Duration(minutes: 10),
  }) async {
    await cancel();
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
    } on SocketException {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0); // taken; only the port may differ
    }
    _listener = server;
    try {
      final a = newAttempt('http://127.0.0.1:${server.port}$_callback');
      await openBrowser(a.page(auth, host));
      final address = await _answer(server, a.state).timeout(
        patience,
        onTimeout: () => throw const SignInProblem('The sign-in was not completed in time. Try again.'),
      );
      await finish(a, address);
    } finally {
      await server.close(force: true);
      if (_listener == server) _listener = null;
    }
  }

  Future<void> cancel() async => _listener?.close(force: true);

  /// Requests that do not carry the number of this try are not from this sign-in.
  static Future<String> _answer(HttpServer server, String state) async {
    await for (final r in server) {
      final ours = r.method == 'GET' && r.uri.path == _callback && r.uri.queryParameters['state'] == state;
      r.response
        ..statusCode = ours ? 200 : 404
        ..headers.contentType = ContentType.html
        ..headers.set('Cache-Control', 'no-store')
        ..headers.set('Referrer-Policy', 'no-referrer')
        ..write(
          !ours
              ? 'Not found'
              // The address has the code in it: it need not stay in the browser's list of visited pages.
              : '<!doctype html><title>Paperdesk</title><script>history.replaceState(null, "", "/")</script>'
                    '${r.uri.queryParameters['code'] == null ? 'The sign-in was not completed.' : 'You can close this page and go back to Paperdesk.'}',
        );
      await r.response.close();
      if (ours) return 'http://127.0.0.1:${server.port}${r.uri}';
    }
    throw const SignInProblem('The sign-in was stopped.');
  }

  Future<(int, Map<String, Object?>)> _post(String path, Map<String, String> fields) async {
    try {
      final req = http.Request('POST', auth.replace(path: path))
        ..followRedirects = false
        ..bodyFields = fields;
      final res = await http.Response.fromStream(await net.send(req)).timeout(const Duration(seconds: 30));
      if (res.statusCode >= 500 || res.statusCode == 429) throw GptAccess.offline;
      Object? j;
      try {
        j = jsonDecode(res.body);
      } catch (_) {
        // The answer to signing out is empty.
      }
      return (res.statusCode, j is Map ? j.cast<String, Object?>() : <String, Object?>{});
    } on TimeoutException {
      throw GptAccess.offline;
    } on SocketException {
      throw GptAccess.offline;
    } on http.ClientException {
      throw GptAccess.offline;
    }
  }

  Future<Map<String, Object?>> _keys() async {
    try {
      final res = await net.get(auth.replace(path: '/.well-known/jwks.json')).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw GptAccess.offline;
      return (jsonDecode(res.body) as Map).cast();
    } on AiProblem {
      rethrow;
    } catch (_) {
      throw GptAccess.offline;
    }
  }

  @override
  Future<void> exchange(Attempt a, ({String code, String client}) got) async {
    final keys = await _keys(); // first, because the code works only once
    final (status, j) = await _post('/api/accounts/oauth/token', {
      'grant_type': 'authorization_code',
      'client_id': got.client,
      'code': got.code,
      'code_verifier': a.verifier,
      'redirect_uri': a.back,
      'resource': _resource,
    });
    if (status != 200) throw const SignInProblem('OpenAI did not accept this sign-in. Begin again with step 1.');
    final String sub;
    try {
      sub = checkIdToken('${j['id_token']}', keys, issuer: _issuer, client: got.client, nonce: a.nonce);
    } on FormatException catch (e) {
      throw SignInProblem(e.message);
    }
    if (!'${j['scope']}'.split(' ').contains(_plan)) {
      throw const SignInProblem(
        'The use of your ChatGPT plan was not allowed on OpenAI\'s page. Sign in once more and allow it.',
      );
    }
    final refresh = j['refresh_token'];
    if (refresh is! String) throw const SignInProblem('OpenAI did not allow staying signed in. Try again.');
    if (a.client != null && knownAccount != null && knownAccount != sub) {
      forgetClient();
      throw GptAccess.otherAccount;
    }
    await _save(refresh, got.client);
    keepPass(j['access_token'], j['expires_in']);
    signedInAs(sub, got.client);
  }

  Future<void> _save(String refresh, String client) async {
    final part = File('${_file.path}.part');
    await part.create(recursive: true);
    // Closed to other users before the token goes in. On Windows the app's folder already is.
    if (Platform.isLinux || Platform.isMacOS) await Process.run('chmod', ['600', part.path]);
    await part.writeAsString(jsonEncode({'refresh_token': refresh, 'client_id': client}), flush: true);
    await part.rename(_file.path);
  }

  Future<({String refresh, String client})?> _saved() async {
    try {
      final j = jsonDecode(await _file.readAsString()) as Map;
      return (refresh: j['refresh_token'] as String, client: j['client_id'] as String);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> renew({required bool refused}) async {
    final s = await _saved();
    if (s == null) return _over();
    final (status, j) = await _post('/api/accounts/oauth/token', {
      'grant_type': 'refresh_token',
      'client_id': s.client,
      'refresh_token': s.refresh,
      'resource': _resource,
    });
    if (status != 200) {
      final e = j['error'], code = e is Map ? e['code'] : e;
      // Anything else, such as trouble on the way, must not end the sign-in.
      if (!_dead.contains(code)) throw GptAccess.offline;
      if (code == 'invalid_client') forgetClient();
      return _over();
    }
    // First of all: the old one no longer works.
    await _save(j['refresh_token'] as String? ?? s.refresh, s.client);
    keepPass(j['access_token'], j['expires_in']);
  }

  /// How OpenAI says that a sign-in is over.
  static const _dead = {
    'invalid_grant',
    'invalid_refresh_token',
    'token_expired',
    'refresh_token_expired',
    'refresh_token_invalidated',
    'refresh_token_reused',
    'invalid_client',
  };

  Future<void> _over() async {
    if (_file.existsSync()) await _file.delete();
    signedOut();
    throw GptAccess.ended;
  }

  @override
  Future<bool> signOut() => inTurn(() async {
    final s = await _saved();
    var confirmed = s == null;
    for (var i = 0; i < 2 && !confirmed; i++) {
      try {
        final (status, _) = await _post('/api/accounts/oauth/revoke', {
          'token': s!.refresh,
          'token_type_hint': 'refresh_token',
          'client_id': s.client,
        });
        confirmed = status == 200;
        if (!confirmed) break;
      } on AiProblem {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    if (_file.existsSync()) await _file.delete();
    signedOut();
    return confirmed;
  });
}

/// In the browser version, through the website's helper: it keeps the lasting sign-in in a cookie that no script can read.
class GptWebAccess extends GptAccess {
  GptWebAccess(super.store, super.net, this._site, {super.auth});
  final Uri _site;

  static const back = 'http://127.0.0.1:$_port$_callback';

  @override
  Uri get questions => _site.resolve('/api/gpt/ask');
  @override
  Uri get modelList => _site.resolve('/api/gpt/models');
  @override
  String get modelMethod => 'POST';
  @override
  Map<String, String> get headers => const {'X-Paperdesk': '1'};

  Future<(int, Map<String, Object?>)> _ask(String what, [Map<String, Object?> body = const {}]) async {
    try {
      final res = await net
          .post(
            _site.resolve('/api/gpt/$what'),
            headers: {'Content-Type': 'application/json', ...headers},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 40));
      final j = (jsonDecode(res.body) as Map).cast<String, Object?>();
      if (res.statusCode >= 500) throw GptAccess.offline;
      return (res.statusCode, j);
    } on AiProblem {
      rethrow;
    } catch (_) {
      throw GptAccess.offline;
    }
  }

  @override
  Future<void> exchange(Attempt a, ({String code, String client}) got) async {
    final (status, j) = await _ask('signin', {
      'code': got.code,
      'client_id': got.client,
      'verifier': a.verifier,
      'nonce': a.nonce,
      'redirect_uri': a.back,
      if (a.client != null) 'account': ?knownAccount,
    });
    if (j['error'] == 'other account') {
      forgetClient();
      throw GptAccess.otherAccount;
    }
    if (status != 200) throw SignInProblem('${j['error']}');
    keepPass(j['access_token'], j['expires_in']);
    signedInAs('${j['account']}', got.client);
  }

  @override
  Future<void> renew({required bool refused}) async {
    var (status, j) = await _ask('token', {'fresh': refused});
    if (status == 409) {
      // Perhaps another window has just renewed it, and its new sign-in is there by now.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      (status, j) = await _ask('token', {'again': true});
    }
    if (status == 401) {
      if (j['client'] == false) forgetClient();
      signedOut();
      throw GptAccess.ended;
    }
    if (status != 200) throw GptAccess.offline;
    keepPass(j['access_token'], j['expires_in']);
  }

  @override
  Future<bool> signOut() => inTurn(() async {
    final (status, j) = await _ask('signout');
    if (status == 200) signedOut();
    return status == 200 && j['withdrawn'] == true;
  });
}
