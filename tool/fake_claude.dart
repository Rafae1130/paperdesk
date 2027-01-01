// Stands in for the Claude Code program in tests: reads and writes the same lines, and asks nobody anything.
//
//   dart tool/fake_claude.dart [mode=ok|slow|limit|signin|key|crash|empty|silent] [log=FILE]
//
// Paperdesk starts it in the program's place with  --claude=C:/…/dart.exe|tool/fake_claude.dart|mode=slow . The answer names a passage of the
// paper that is there and one that is not. Into the log go how it was started and each question, for tests to look at.
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  String option(String name, String otherwise) =>
      args.where((a) => a.startsWith('$name=')).map((a) => a.substring(name.length + 1)).firstOrNull ?? otherwise;
  final mode = option('mode', 'ok'), file = option('log', '');
  void log(Map<String, Object?> what) {
    if (file.isNotEmpty) File(file).writeAsStringSync('${jsonEncode(what)}\n', mode: FileMode.append, flush: true);
  }

  Future<void> say(Map<String, Object?> line) async {
    stdout.writeln(jsonEncode(line));
    await stdout.flush();
  }

  log({
    'started': args,
    'pid': pid,
    'env': [
      for (final k in Platform.environment.keys)
        if (k.toUpperCase().startsWith('ANTHROPIC') || k.toUpperCase().startsWith('CLAUDE')) k,
    ],
  });
  await for (final line in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final content = ((jsonDecode(line) as Map)['message'] as Map)['content'] as List;
    final texts = [
      for (final c in content)
        if (c['type'] == 'text') c['text'] as String,
    ];
    log({'texts': texts, 'pictures': content.where((c) => c['type'] == 'image').length});
    await say({
      'type': 'system',
      'subtype': 'init',
      'apiKeySource': mode == 'key' ? 'ANTHROPIC_API_KEY' : 'none',
      'tools': <Object>[],
    });
    Future<void> end(String subtype, bool error, String result) =>
        say({'type': 'result', 'subtype': subtype, 'is_error': error, 'result': result});
    switch (mode) {
      case 'limit':
        final at = DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000;
        await say({
          'type': 'rate_limit_event',
          'rate_limit_info': {'status': 'rejected', 'resetsAt': at, 'utilization': 1},
        });
        await end('success', true, "You've hit your limit");
        continue;
      case 'signin':
        await end('success', true, 'Not logged in · Please run /login');
        continue;
      case 'empty':
        await end('success', false, '');
        continue;
      case 'silent':
        continue;
    }
    final paper = texts.where((t) => t.startsWith('<paper')).firstOrNull;
    final first = paper == null
        ? null
        : RegExp(r'\[Page 1\]\n(.*)').firstMatch(paper)?[1]?.split(RegExp(r'\s+')).take(8).join(' ');
    final words = [
      'This', ' is', ' **Claude**', ' (stand-in).', ' You', ' asked:', ' "${texts.last.split('asks: ').last}".',
      if (first != null) ' It begins so [[p1|$first]] and not so [[p2|words that stand nowhere in it]].', //
      if (mode == 'slow')
        for (var i = 0; i < 60; i++) ' word$i',
    ];
    for (final (i, w) in words.indexed) {
      await say({
        'type': 'stream_event',
        'event': {
          'type': 'content_block_delta',
          'delta': {'type': 'text_delta', 'text': w},
        },
      });
      if (mode == 'crash' && i == 3) exit(1);
      await Future<void>.delayed(Duration(milliseconds: mode == 'slow' ? 100 : 5));
    }
    await end('success', false, words.join());
  }
}
