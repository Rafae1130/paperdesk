import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/ai/ai.dart';
import 'package:paperdesk/ai/claude.dart';

/// Against the stand-in for the program (tool/fake_claude.dart). The real one is never started.
void main() {
  late Directory dir;
  late File log;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('paperdesk_claude');
    log = File('${dir.path}/log');
    addTearDown(() async {
      for (var i = 0; i < 20 && dir.existsSync(); i++) {
        try {
          dir.deleteSync(recursive: true);
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 200)); // the program is still ending
        }
      }
    });
  });

  final dart =
      '${File(Platform.resolvedExecutable).parent.parent.parent.parent.path}/dart-sdk/bin/dart${Platform.isWindows ? '.exe' : ''}';
  final program = File('tool/fake_claude.dart').absolute.path;
  ClaudeCode claude(String mode) {
    final c = ClaudeCode(
      '${dir.path}/empty',
      program: [File(dart).existsSync() ? dart : 'dart', program, 'mode=$mode', 'log=${log.path}'],
      environment: {...Platform.environment, 'ANTHROPIC_API_KEY': 'k', 'Anthropic_Base_Url': 'u', 'CLAUDE_CODE_X': 'x'},
    );
    addTearDown(c.close);
    return c;
  }

  List<Map<String, Object?>> lines() => [for (final l in log.readAsLinesSync()) (jsonDecode(l) as Map).cast()];
  Talk talk(
    String question,
    String answer, {
    List<Said> before = const [],
    void Function()? check,
    String? model,
    String? strength,
  }) => Talk(
    model: model,
    strength: strength,
    chat: 'c',
    answer: answer,
    instructions: 'Be brief.',
    paper: '<paper title="T">\n[Page 1]\nOne two three four five six\n</paper>',
    before: before,
    question: Said(question, byReader: true, text: 'The reader asks: $question'),
    check: check ?? () {},
  );
  Said said(String id, bool reader) => Said(id, byReader: reader, text: 'text of $id');

  test('answers, goes on in the same program, and begins anew when it does not know the talk', () async {
    final c = claude('ok');
    final first = await c.answer(talk('q1', 'a1')).join();
    expect(first, contains('You asked: "q1"'));
    await c.answer(talk('q2', 'a2', before: [said('q1', true), said('a1', false)])).join();
    var l = lines();
    expect([for (final x in l) x.keys.first], ['started', 'texts', 'texts']);
    expect(l[2]['texts'], ['The reader asks: q2'], reason: 'it knows the paper and the talk');
    expect(l[0]['env'], isEmpty, reason: 'nothing that could make it charge a key');
    final args = (l[0]['started']! as List).cast<String>();
    expect(args[args.indexOf('--tools') + 1], '');
    expect(args[args.indexOf('--setting-sources') + 1], '');
    expect(args, containsAll(['--strict-mcp-config', '--no-session-persistence', '--disable-slash-commands']));
    expect(args.join(' '), isNot(contains('One two')), reason: 'other programs can see how it was started');

    // Meanwhile another device, or GPT, has said something.
    await c
        .answer(
          talk(
            'q4',
            'a4',
            before: [
              for (final i in ['q1', 'a1', 'q2', 'a2', 'q3', 'a3']) said(i, i[0] == 'q'),
            ],
          ),
        )
        .join();
    l = lines();
    expect([for (final x in l.skip(3)) x.keys.first], ['started', 'texts']);
    expect((l.last['texts']! as List)[1], allOf(contains('text of q1'), contains('text of a3')));
  });

  test('starts with the model and the strength, and anew when one of them changes', () async {
    final c = claude('ok');
    await c.answer(talk('q1', 'a1')).join();
    await c.answer(talk('q2', 'a2', before: [said('q1', true), said('a1', false)], strength: 'max')).join();
    final before = [
      for (final i in ['q1', 'a1', 'q2', 'a2']) said(i, i[0] == 'q'),
    ];
    await c.answer(talk('q3', 'a3', before: before, strength: 'max', model: 'opus')).join();
    final started = [
      for (final l in lines())
        if (l['started'] case final List a) (a[a.indexOf('--model') + 1], a[a.indexOf('--effort') + 1]),
    ];
    expect(started, [('sonnet', 'low'), ('sonnet', 'max'), ('opus', 'max')]);
    expect((lines().last['texts']! as List)[1], contains('text of a2'), reason: 'the new one is told everything');
  });

  test('stopping ends the program', () async {
    final c = claude('slow');
    final words = c.answer(talk('q1', 'a1')).listen(null);
    final came = expectLater(
      Stream.periodic(const Duration(milliseconds: 100), (_) => log.existsSync() && lines().length == 2),
      emitsThrough(true),
    );
    await came;
    await words.cancel();
    final pid = lines().first['pid']! as int;
    Future<bool> there() async => Platform.isWindows
        ? '${(await Process.run('tasklist', ['/FI', 'PID eq $pid', '/NH'])).stdout}'.contains('$pid')
        : Directory('/proc/$pid').existsSync();
    for (var i = 0; i < 20 && await there(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect(await there(), false);
  });

  Future<AiProblem> problem(String mode) async {
    final words = StringBuffer();
    try {
      await claude(mode).answer(talk('q1', 'a1')).forEach(words.write);
    } on AiProblem catch (e) {
      if (mode == 'crash') expect('$words', startsWith('This is'), reason: 'what came is there');
      return e;
    }
    fail('no problem for $mode: $words');
  }

  test('says in plain words what is wrong', () async {
    final all = Map.fromEntries(
      await Future.wait([
        for (final m in ['limit', 'signin', 'key', 'crash', 'empty']) problem(m).then((p) => MapEntry(m, p)),
      ]),
    );
    expect(all.map((m, p) => MapEntry(m, p.trouble)), {
      'limit': Trouble.limit,
      'signin': Trouble.signIn,
      'key': Trouble.signIn,
      'crash': Trouble.broken,
      'empty': Trouble.broken,
    });
    expect(all['limit']!.until!.difference(DateTime.now()).inMinutes, closeTo(120, 2));
  });

  test('nothing is sent if the paper was closed meanwhile', () async {
    final c = claude('ok');
    final asked = c.answer(talk('q1', 'a1', check: () => throw const AiProblem(Trouble.closed, 'Closed.'))).join();
    await expectLater(asked, throwsA(isA<AiProblem>()));
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(log.existsSync() ? lines().where((l) => l.containsKey('texts')) : const <Object>[], isEmpty);
  });

  test('finds a normal installation first, then the newest in VS Code', () {
    final exe = Platform.isWindows ? 'claude.exe' : 'claude';
    String make(String at) => (File('${dir.path}/$at/$exe')..createSync(recursive: true)).path;
    String? found([String path = '']) => ClaudeCode.find({
      'Path': path,
      'PATH': path,
      'UserProfile': dir.path,
      'HOME': dir.path,
      'USERPROFILE': dir.path,
    })?.replaceAll('\\', '/');
    expect(found(), null);
    make('.vscode/extensions/anthropic.claude-code-2.1.9-win32-x64/resources/native-binary');
    final newest = make('.vscode/extensions/anthropic.claude-code-2.1.100-win32-x64/resources/native-binary');
    expect(found(), newest.replaceAll('\\', '/'));
    final own = make('.local/bin');
    expect(found(), own.replaceAll('\\', '/'));
    final onPath = make('tools');
    expect(found('.${Platform.isWindows ? ';' : ':'}${dir.path}/tools'), onPath.replaceAll('\\', '/'));
  });
}
