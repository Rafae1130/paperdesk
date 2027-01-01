import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:paperdesk/ai/ai.dart';
import 'package:paperdesk/ai/gpt.dart';
import 'package:paperdesk/ai/gpt_access.dart';
import 'package:paperdesk/core/store.dart';
import 'package:sqlite3/sqlite3.dart';

/// Against the stand-in for OpenAI (tool/fake_openai.mjs), which needs Node, as tool/check.sh has it. Nothing goes to the real one.
void main() {
  final node = Platform.isWindows ? 'node.exe' : 'node';
  final there = (Platform.environment['PATH'] ?? '')
      .split(Platform.isWindows ? ';' : ':')
      .any((d) => File('$d/$node').existsSync());
  late Process server;
  late Uri base;
  setUpAll(() async {
    if (!there) return;
    final port = 20000 + Random().nextInt(20000);
    base = Uri.parse('http://127.0.0.1:$port');
    server = await Process.start(node, ['tool/fake_openai.mjs', '--port=$port']);
    await server.stdout.first;
  });
  tearDownAll(() => there ? server.kill() : false);

  late Directory dir;
  late Store store;
  late GptDeskAccess access;
  late Gpt gpt;
  late File file;
  Future<Map<String, Object?>> debug([String? what]) async {
    final at = base.replace(path: what == null ? '/debug' : '/debug/$what');
    return (jsonDecode((await (what == null ? http.get(at) : http.post(at))).body) as Map).cast();
  }

  setUp(() async {
    if (!there) return;
    HttpOverrides.global = null;
    dir = Directory.systemTemp.createTempSync('paperdesk_gpt');
    store = Store(sqlite3.openInMemory());
    final net = http.Client();
    file = File('${dir.path}/chatgpt_signin.json');
    access = GptDeskAccess(store, net, file, auth: base, api: base);
    gpt = Gpt(access);
    await debug('mode/ok');
    await debug('signin/ok');
    addTearDown(() {
      net.close();
      store.close();
      dir.deleteSync(recursive: true);
    });
  });

  /// The user's browser, which agrees and is sent back to the app.
  Future<void> signIn() => access.signIn((page) async => http.get(page).ignore());
  Talk talk([String text = 'The reader asks: Why?', String? model, String? strength]) => Talk(
    model: model,
    strength: strength,
    chat: 'c',
    answer: 'a',
    instructions: 'Be brief.',
    paper: '<paper title="T">\n[Page 1]\n${[for (var i = 0; i < 40; i++) 'word$i'].join(' ')}\n</paper>',
    before: const [
      Said('q0', byReader: true, text: 'Earlier?'),
      Said('a0', byReader: false, text: 'Yes.'),
    ],
    question: Said('q', byReader: true, text: text),
    check: () {},
  );
  Future<AiProblem> problem() async {
    try {
      await gpt.answer(talk()).drain<void>();
    } on AiProblem catch (e) {
      return e;
    }
    fail('no problem');
  }

  group('GPT', skip: there ? null : 'needs Node', () {
    test('signs in through the browser, lists the models, answers', () async {
      expect((await problem()).trouble, Trouble.signIn);
      await signIn();
      expect(access.signedIn, true);
      expect((await gpt.look()).first.id, 'gpt-6.2-sol');
      final words = await gpt.answer(talk()).toList();
      expect(words.length, greaterThan(3));
      expect(words.join(), allOf(contains('answer 2 of the chat'), contains('[[p1|word')));
      final asked = ((await debug())['questions']! as List).last as Map;
      expect(jsonEncode(asked), isNot(contains('previous_response_id')));
    });

    test('offers the strengths that OpenAI lists for a model, and sends one only if it was chosen', () async {
      await signIn();
      final all = await gpt.look();
      expect(all.first.strengths, ['low', 'medium', 'high', 'xhigh', 'max'], reason: 'without "ultra"');
      expect(all.last.strengths, ['low', 'medium']);
      expect(gpt.outdated, false);
      Future<Object?> sent(Talk t) async {
        await gpt.answer(t).drain<void>();
        return (((await debug())['questions']! as List).last as Map)['strength'];
      }

      expect(await sent(talk()), null);
      expect(await sent(talk('Why?', null, 'xhigh')), 'xhigh');
      await expectLater(
        gpt.answer(talk('Why?', 'gpt-6.2-mini', 'max')).drain<void>(),
        throwsA(isA<AiProblem>().having((e) => e.message, 'says', contains('strength'))),
      );
    });

    test('a list without strengths, from before or because OpenAI says nothing, offers those that all models have', () {
      for (final (more, outdated) in [('', true), (',"strengths":null', false)]) {
        store.setKv('gpt_models', '[{"id":"a","name":"A"$more}]');
        expect(gpt.outdated, outdated);
        expect(gpt.models.single.strengths, ['low', 'medium', 'high']);
      }
      store.setKv('gpt_models', '[{"id":"a","name":"A","strengths":[]}]');
      expect(gpt.models.single.strengths, isEmpty);
    });

    test('renews the pass when it has run out, once for all questions; the new sign-in is saved', () async {
      await signIn();
      final old = file.readAsStringSync(), before = (await debug())['renewals']! as int;
      await debug('expire');
      await gpt.answer(talk()).drain<void>();
      expect((await debug())['renewals'], before + 1);
      expect(file.readAsStringSync(), isNot(old));
      // As after starting the app anew: the saved one works.
      final again = Gpt(GptDeskAccess(store, access.net, file, auth: base, api: base));
      await Future.wait([again.answer(talk()).drain<void>(), again.answer(talk()).drain<void>()]);
      expect((await debug())['renewals'], before + 2);
    });

    test('a sign-in that is not verified changes nothing', () async {
      await signIn();
      final old = file.readAsStringSync();
      for (final how in ['badkey', 'badnonce', 'badaud', 'expired', 'noplan', 'other']) {
        await debug('signin/$how');
        await expectLater(signIn(), throwsA(isA<SignInProblem>()), reason: how);
        expect((file.readAsStringSync(), access.signedIn), (old, true), reason: how);
      }
    });

    test('no connection does not end the sign-in, OpenAI ending it does', () async {
      await signIn();
      final cut = Gpt(GptDeskAccess(store, access.net, file, auth: Uri.parse('http://127.0.0.1:9'), api: base));
      await expectLater(
        cut.answer(talk()).drain<void>(),
        throwsA(isA<AiProblem>().having((e) => e.trouble, 'why', Trouble.offline)),
      );
      expect(access.signedIn, true);
      await debug('revoke');
      expect((await problem()).trouble, Trouble.signIn);
      expect(file.existsSync(), false);
    });

    test('says in plain words what is wrong, and never takes half an answer for a whole one', () async {
      await signIn();
      final got = <String, Trouble>{};
      for (final mode in ['limit', 'limitlater', 'refuse', 'break', 'down', 'empty']) {
        await debug('mode/$mode');
        final p = await problem();
        got[mode] = p.trouble;
        expect(p.message, isNot(matches(RegExp(r'subscription_|[{}]|null|Exception'))));
      }
      expect(got, {
        'limit': Trouble.limit,
        'limitlater': Trouble.limit,
        'refuse': Trouble.refused,
        'break': Trouble.broken,
        'down': Trouble.offline,
        'empty': Trouble.broken,
      });
    });

    test('stopping ends the question at OpenAI', () async {
      await signIn();
      await debug('mode/long');
      final before = (await debug())['stopped']! as int;
      await gpt.answer(talk()).first;
      for (var i = 0; i < 30 && (await debug())['stopped'] == before; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect((await debug())['stopped'], before + 1);
    });

    test('signing out withdraws the access', () async {
      await signIn();
      final before = (await debug())['revoked']! as int;
      expect((await access.signOut(), access.signedIn, file.existsSync()), (true, false, false));
      expect((await debug())['revoked'], before + 1);
    });
  });

  group('the address that is pasted', () {
    final a = Attempt(client: null, back: 'http://127.0.0.1:1455/auth/callback', state: 'S');
    String why(String text) {
      try {
        a.read(text);
      } on SignInProblem catch (e) {
        return e.message;
      }
      return 'taken';
    }

    test('is taken with blanks in it and without its beginning', () {
      const q = '127.0.0.1:1455/auth/callback?code=CODE&state=S&client_id=oaiapp_1';
      expect(
        [
          a.read('http://$q').code,
          a.read(' $q\n').client,
          a.read('http://127.0.0.1:1455/auth/call\nback?code=CO DE&state=S&client_id=x').code,
        ],
        ['CODE', 'oaiapp_1', 'CODE'],
      );
    });

    test('otherwise says what is wrong', () {
      expect(why(''), startsWith('Nothing arrived'));
      expect(why('https://auth.openai.com/log-in'), contains('Finish signing in there'));
      expect(why('https://example.com/?code=1&state=S'), contains('begins with 127.0.0.1'));
      expect(why('http://127.0.0.1:1455/auth/callback'), contains('Only the beginning'));
      expect(why('http://127.0.0.1:1455/auth/callback?code=CODE'), contains('end of the address'));
      expect(why('http://127.0.0.1:1455/auth/callback?code=CODE&state=T'), contains('earlier try'));
      expect(why('http://127.0.0.1:1455/auth/callback?error=access_denied&state=S'), contains('refused'));
    });
  });
}
