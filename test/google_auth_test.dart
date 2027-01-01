import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/drive/google_auth.dart';

void main() {
  late Directory tmp;
  late File saved;
  late Map<String, String> asked;
  final posts = <Map<String, String>>[];
  var reply = (200, <String, Object?>{});

  setUp(() {
    HttpOverrides.global = null; // the browser's answer comes over a real local socket
    tmp = Directory.systemTemp.createTempSync('paperdesk_auth');
    saved = File('${tmp.path}/google.json');
    posts.clear();
    reply = (200, {'access_token': 'a1', 'refresh_token': 'r1', 'expires_in': 3600, 'scope': GoogleAuth.scope});
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  GoogleAuth make() => GoogleAuth(
    const GoogleClient('id', 'secret'),
    MockClient((r) async {
      posts.add(r.bodyFields);
      return http.Response(jsonEncode(reply.$2), reply.$1);
    }),
    saved,
  );

  /// Plays the user's browser: Google sends it back to the app with [answer] added.
  Future<void> Function(Uri) browser(Map<String, String> Function(Map<String, String> asked) answer) => (uri) async {
    asked = uri.queryParameters;
    final back = Uri.parse(asked['redirect_uri']!).replace(queryParameters: answer(asked));
    http.get(back).ignore();
  };

  test('signs in, proves who asked, and stays signed in', () async {
    await make().signIn(browser((q) => {'code': 'c1', 'state': q['state']!}));
    expect(asked['scope'], GoogleAuth.scope);
    expect(Uri.parse(asked['redirect_uri']!).host, '127.0.0.1');
    expect(posts.single['code'], 'c1');
    final proof = base64Url.encode(sha256.convert(ascii.encode(posts.single['code_verifier']!)).bytes);
    expect(proof.replaceAll('=', ''), asked['code_challenge']);

    final later = make(); // the app started again
    expect(later.signedIn, isTrue);
    reply = (200, {'access_token': 'a2', 'expires_in': 3600});
    expect(await later.accessToken(), 'a2');
    expect(posts.last['refresh_token'], 'r1');
    if (!Platform.isWindows) expect(saved.statSync().modeString(), 'rw-------');
  });

  test('an answer from somewhere else is ignored', () async {
    final auth = make();
    await auth.signIn((uri) async {
      final back = Uri.parse(uri.queryParameters['redirect_uri']!);
      () async {
        final wrong = await http.get(back.replace(queryParameters: {'code': 'evil', 'state': 'guess'}));
        expect(wrong.statusCode, 404);
        await http.get(back.replace(queryParameters: {'code': 'good', 'state': uri.queryParameters['state']!}));
      }().ignore();
    });
    expect(posts.single['code'], 'good');
  });

  test('cancelling, or leaving Drive unticked, does not sign in', () async {
    await expectLater(
      make().signIn(browser((q) => {'error': 'access_denied', 'state': q['state']!})),
      throwsA(isA<SignInException>()),
    );
    reply = (200, {...reply.$2, 'scope': 'openid'});
    await expectLater(
      make().signIn(browser((q) => {'code': 'c', 'state': q['state']!})),
      throwsA(isA<SignInException>()),
    );
    expect(saved.existsSync(), isFalse);
  });

  test('gives up when nobody answers', () async {
    await expectLater(
      make().signIn((_) async {}, timeout: const Duration(milliseconds: 50)),
      throwsA(isA<SignInException>()),
    );
  });

  test('requests running together share one renewal, and a good token is reused', () async {
    saved.writeAsStringSync('{"refresh_token":"r"}');
    final auth = make();
    await Future.wait([for (var i = 0; i < 5; i++) auth.accessToken()]);
    await auth.accessToken();
    expect(posts, hasLength(1));
    await auth.accessToken(renew: true);
    expect(posts, hasLength(2));
  });

  test('a withdrawn sign-in pauses syncing instead of failing for good', () async {
    saved.writeAsStringSync('{"refresh_token":"r"}');
    reply = (400, {'error': 'invalid_grant'});
    await expectLater(make().accessToken(), throwsA(isA<RemoteUnavailable>()));
  });

  test('the wrong kind of client file is explained', () {
    expect(() => GoogleClient.fromJson('{"web":{}}'), throwsA(isA<SignInException>()));
    final c = GoogleClient.fromJson('{"installed":{"client_id":"i","client_secret":"s"}}');
    expect((c.id, c.secret), ('i', 's'));
  });
}
