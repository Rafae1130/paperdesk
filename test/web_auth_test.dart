import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/drive/google_auth.dart' show SignInException;
import 'package:paperdesk/drive/web_auth.dart';

/// The browser's side of signing in with a code. The website's side is tested in web_worker_test.mjs.
void main() {
  late List<http.Request> asked;
  late List<Object> replies; // (status, body), or an exception to throw
  late WebAuth auth;

  setUp(() {
    asked = [];
    replies = [];
    auth = WebAuth(
      MockClient((r) async {
        asked.add(r);
        final next = replies.removeAt(0);
        if (next is! (int, Object)) throw next;
        final (status, body) = next;
        return http.Response(body is String ? body : jsonEncode(body), status);
      }),
      Uri.parse('https://paperdesk.example/some/page?x=1'),
    );
  });

  const code = (
    200,
    {
      'device_code': 'long',
      'user_code': 'ABCD-EFGH',
      'verification_url': 'https://www.google.com/device',
      'expires_in': 1800,
      'interval': 0,
    },
  );
  const token = (200, {'access_token': 'a1', 'expires_in': 3599});

  test('shows the code, waits for the user, then has a token', () async {
    replies = [
      code,
      (202, {'wait': 'authorization_pending'}),
      http.ClientException('dropped'), // as a tablet does while Google's page is in front
      token,
    ];
    final c = await auth.begin();
    expect((c.code, '${c.page}'), ('ABCD-EFGH', 'https://www.google.com/device'));
    expect(await auth.finish(c, () => false), isTrue);
    expect(await auth.accessToken(), 'a1');
    expect(
      [for (final r in asked) r.url.toString()],
      ['https://paperdesk.example/api/device', for (var i = 0; i < 3; i++) 'https://paperdesk.example/api/poll'],
    );
    // Without this header the helper refuses; it keeps other websites out.
    expect(asked.every((r) => r.headers['X-Paperdesk'] == '1'), isTrue);
  });

  test('stops asking once the dialog is closed', () async {
    replies = [code];
    expect(await auth.finish(await auth.begin(), () => true), isFalse);
    expect(asked, hasLength(1));
  });

  test('a refusal ends the wait with its reason', () async {
    replies = [
      code,
      (400, {'error': 'Sign-in was cancelled'}),
    ];
    final c = await auth.begin();
    await expectLater(
      auth.finish(c, () => false),
      throwsA(isA<SignInException>().having((e) => e.message, 'message', 'Sign-in was cancelled')),
    );
  });

  test('a token is renewed when Drive refuses it, once for all requests that wait', () async {
    replies = [
      token,
      (200, {'access_token': 'a2', 'expires_in': 3599}),
    ];
    expect(await Future.wait([auth.accessToken(), auth.accessToken()]), ['a1', 'a1']);
    expect(await auth.accessToken(), 'a1');
    expect(await auth.accessToken(renew: true), 'a2');
    expect(asked, hasLength(2));
  });

  test('only a refused sign-in counts as signed out, not trouble on the way', () async {
    replies = [
      (401, {'error': 'Google ended this sign-in; connect again'}),
      (502, {'error': 'Google did not answer'}),
      (200, '<html>not the helper</html>'),
      http.ClientException('no connection'),
    ];
    await expectLater(auth.accessToken(), throwsA(isA<RemoteSignedOut>()));
    for (var i = 0; i < 3; i++) {
      await expectLater(
        auth.accessToken(),
        throwsA(isA<RemoteUnavailable>().having((e) => e is RemoteSignedOut, 'signed out', false)),
      );
    }
  });
}
