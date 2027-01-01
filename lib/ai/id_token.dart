/// Checks the ID token that comes with a sign-in (OpenID Connect, RS256). In the browser version the helper does it (web/_worker.js).
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

List<int> _unpack(String s) => base64Url.decode(base64Url.normalize(s));
String _hex(List<int> bytes) => [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();
BigInt _number(String s) => BigInt.parse(_hex(_unpack(s)), radix: 16);

/// Who signed in (`sub`). Throws if anything about the token is not as it must be. [keys] is the issuer's published key set.
String checkIdToken(
  String token,
  Map<String, Object?> keys, {
  required String issuer,
  required String client,
  required String nonce,
  DateTime? now,
}) {
  Never wrong(String what) => throw FormatException('The sign-in could not be verified ($what)');
  final parts = token.split('.');
  if (parts.length != 3) wrong('form');
  final Map<String, Object?> head, claims;
  try {
    head = (jsonDecode(utf8.decode(_unpack(parts[0]))) as Map).cast();
    claims = (jsonDecode(utf8.decode(_unpack(parts[1]))) as Map).cast();
  } catch (_) {
    wrong('form');
  }
  if (head['alg'] != 'RS256') wrong('signature');
  final key = (keys['keys'] as List? ?? const [])
      .cast<Map>()
      .where((k) => k['kty'] == 'RSA' && k['kid'] == head['kid'] && (k['use'] ?? 'sig') == 'sig')
      .firstOrNull;
  if (key == null || !_signed(parts, key)) wrong('signature');

  if (claims['iss'] != issuer) wrong('issuer');
  final aud = claims['aud'];
  if (!(aud is List ? aud : [aud]).contains(client)) wrong('audience');
  if (aud is List && aud.length > 1 && claims['azp'] != client) wrong('audience');
  final exp = claims['exp'], time = (now ?? DateTime.now()).millisecondsSinceEpoch / 1000;
  // A minute for clocks that differ.
  if (exp is! num || exp < time - 60) wrong('time');
  if (claims['nonce'] != nonce) wrong('number of the attempt');
  final sub = claims['sub'];
  if (sub is! String || sub.isEmpty) wrong('account');
  return sub;
}

/// RSASSA-PKCS1-v1_5 with SHA-256: what the signature unpacks to must be exactly the one right filling, compared as a whole.
bool _signed(List<String> parts, Map key) {
  try {
    final n = _number('${key['n']}'), e = _number('${key['e']}'), length = (n.bitLength + 7) >> 3;
    final signature = _unpack(parts[2]);
    if (signature.length != length || length < 256) return false;
    final opened = BigInt.parse(_hex(signature), radix: 16).modPow(e, n).toRadixString(16).padLeft(length * 2, '0');
    final sum = _hex(sha256.convert(ascii.encode('${parts[0]}.${parts[1]}')).bytes);
    return opened == '0001${'ff' * (length - 54)}003031300d060960864801650304020105000420$sum';
  } catch (_) {
    return false;
  }
}
