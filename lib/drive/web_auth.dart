/// Signing in to Google from the browser version: Google's page takes a short code, on this or any other device.
/// The website's helper (web/_worker.js) keeps the lasting sign-in where no script can read it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/remote.dart';
import 'google_auth.dart' show SignInException;

class SignInCode {
  SignInCode._(this.code, this.page, this._device, this._every, this._until);

  /// What the user types on [page].
  final String code;
  final Uri page;
  final String _device;
  final Duration _every;
  final DateTime _until;
}

class WebAuth {
  WebAuth(this._http, this._site);
  final http.Client _http;
  final Uri _site;

  String? _access;
  DateTime _expires = DateTime(0);
  Future<String>? _renewing;

  Future<(int, Map<String, Object?>)> _ask(String what, [Object body = const {}]) async {
    try {
      final res = await _http
          .post(
            _site.resolve('/api/$what'),
            headers: {'Content-Type': 'application/json', 'X-Paperdesk': '1'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 30));
      final j = (jsonDecode(res.body) as Map).cast<String, Object?>();
      if (res.statusCode >= 500) throw RemoteUnavailable('${j['error']}');
      return (res.statusCode, j);
    } on TimeoutException {
      throw const RemoteUnavailable('No answer');
    } on FormatException {
      throw const RemoteUnavailable('The sign-in helper did not answer properly');
    } on http.ClientException {
      throw const RemoteUnavailable('No connection');
    }
  }

  void _keep(Map<String, Object?> j) {
    _access = j['access_token']! as String;
    // A minute early, so a token does not run out on its way.
    _expires = DateTime.now().add(Duration(seconds: (j['expires_in']! as num).toInt() - 60));
  }

  Future<SignInCode> begin() async {
    final (status, j) = await _ask('device');
    if (status != 200) throw SignInException('${j['error']}');
    return SignInCode._(
      j['user_code']! as String,
      Uri.parse(j['verification_url']! as String),
      j['device_code']! as String,
      Duration(seconds: (j['interval'] as num? ?? 5).toInt()),
      DateTime.now().add(Duration(seconds: (j['expires_in']! as num).toInt())),
    );
  }

  /// Completes once the user has entered [code] and agreed. Gives up when [cancelled] says so.
  Future<bool> finish(SignInCode code, bool Function() cancelled) async {
    var every = code._every;
    while (DateTime.now().isBefore(code._until)) {
      await Future<void>.delayed(every);
      if (cancelled()) return false;
      final (int, Map<String, Object?>) answer;
      try {
        answer = await _ask('poll', {'device_code': code._device});
      } on RemoteUnavailable {
        continue; // a tablet drops connections while another page is in front
      }
      final (status, j) = answer;
      if (status == 200) {
        _keep(j);
        return true;
      }
      if (status != 202) throw SignInException('${j['error']}');
      if (j['wait'] == 'slow_down') every += const Duration(seconds: 5);
    }
    throw const SignInException('The code ran out; try again');
  }

  /// A token for the Drive API; a [TokenSource].
  Future<String> accessToken({bool renew = false}) {
    if (!renew && _access != null && DateTime.now().isBefore(_expires)) return Future.value(_access!);
    return _renewing ??= _renew().whenComplete(() => _renewing = null);
  }

  Future<String> _renew() async {
    final (status, j) = await _ask('token');
    if (status == 401) throw RemoteSignedOut('${j['error']}');
    if (status != 200) throw RemoteUnavailable('${j['error']}');
    _keep(j);
    return _access!;
  }
}
