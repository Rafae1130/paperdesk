/// Claude through the Claude Code program that the user has installed and signed in to by themselves. Paperdesk starts it as it is and talks to it
/// over its input and output. It never touches its sign-in, and the program gets no tools, no settings and no files.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import 'ai.dart';
import 'tie_none.dart' if (dart.library.ffi) 'tie_ffi.dart';

class ClaudeCode implements Ai {
  /// [folder] is an empty one for the program to run in. [program] is for tests: what to start in its place.
  ClaudeCode(this.folder, {List<String>? program, Map<String, String>? environment})
    : _given = program,
      _environment = environment ?? Platform.environment;

  final String folder;
  final List<String>? _given;
  final Map<String, String> _environment;

  @override
  String get id => 'claude';
  @override
  String get name => 'Claude';

  static bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Looked for again each time it was not there, so that it is found once the user has installed it.
  List<String>? _found;
  List<String>? get _program =>
      _given ??
      (_found ??= switch (find(_environment)) {
        final f? => [f],
        null => null,
      });

  @override
  String? get missing => !_desktop
      ? 'Claude works only in the installed app on a computer, because it needs the Claude Code program there.'
      : _program == null
      ? 'Claude needs the Claude Code program on this computer, and it was not found. Install it from claude.com/claude-code, start it once and '
            'sign in with your Claude subscription.'
      : null;

  @override
  bool get signedIn => missing == null; // only the program itself knows

  /// Those that a Claude subscription pays for. Fable is charged by use in the smallest one, so it is not here.
  @override
  List<AiModel> get models => const [
    AiModel('sonnet', 'Sonnet', strengths: _strengths, usual: _usual),
    AiModel('opus', 'Opus', strengths: _strengths, usual: _usual),
    AiModel('haiku', 'Haiku', strengths: _strengths, usual: _usual),
  ];
  static const _strengths = ['low', 'medium', 'high', 'xhigh', 'max'], _usual = 'low';

  /// A normal installation first; then the one inside the extension for VS Code, the newest.
  static String? find(Map<String, String> env) {
    final windows = Platform.isWindows, name = windows ? 'claude.exe' : 'claude';
    String? at(Iterable<String> places) => places.where((p) => File(p).existsSync()).firstOrNull;
    String? variable(String key) =>
        env.entries.where((e) => e.key.toUpperCase() == key).map((e) => e.value).where((v) => v.isNotEmpty).firstOrNull;
    final home = variable(windows ? 'USERPROFILE' : 'HOME');
    final normal = at([
      // Only whole paths: a program of that name in the folder that the app was started in must not be taken.
      for (final dir in (variable('PATH') ?? '').split(windows ? ';' : ':'))
        if (path.isAbsolute(dir)) path.join(dir, name),
      if (home != null) path.join(home, '.local', 'bin', name),
    ]);
    if (normal != null || home == null) return normal;
    final extensions = Directory(path.join(home, '.vscode', 'extensions'));
    const begins = 'anthropic.claude-code-';
    try {
      final dirs = [
        for (final d in extensions.listSync().whereType<Directory>())
          if (path.basename(d.path).startsWith(begins)) d.path,
      ];
      List<int> version(String dir) => [
        for (final m in RegExp(r'\d+').allMatches(path.basename(dir).substring(begins.length).split('-').first))
          int.parse(m[0]!),
      ];
      dirs.sort((a, b) {
        final x = version(a), y = version(b);
        for (var i = 0; i < x.length && i < y.length; i++) {
          if (x[i] != y[i]) return y[i] - x[i];
        }
        return y.length - x.length;
      });
      return at([for (final d in dirs) path.join(d, 'resources', 'native-binary', name)]);
    } on FileSystemException {
      return null;
    }
  }

  /// Without anything that could make the program charge a key, or take settings from the one that started Paperdesk.
  static Map<String, String> cleaned(Map<String, String> env) => {
    for (final e in env.entries)
      if (!e.key.toUpperCase().startsWith('CLAUDE') && !e.key.toUpperCase().startsWith('ANTHROPIC')) e.key: e.value,
  };

  _Run? _run;

  /// How much of the allowance is used, from 0 to 1, as the program said last.
  double? used;

  Future<_Run> _start(Talk t, String model, String strength) async {
    final p = _program;
    if (p == null) throw AiProblem(Trouble.missing, missing!);
    await Directory(folder).create(recursive: true);
    try {
      final process = await Process.start(
        p.first,
        [
          ...p.skip(1),
          '-p',
          '--model',
          model,
          '--effort',
          strength,
          '--tools',
          '',
          '--strict-mcp-config',
          '--setting-sources',
          '', //
          '--disable-slash-commands', '--no-session-persistence', '--system-prompt', t.instructions, //
          '--input-format', 'stream-json', '--output-format', 'stream-json', '--include-partial-messages', '--verbose',
        ],
        workingDirectory: folder,
        environment: cleaned(_environment),
        includeParentEnvironment: false,
      );
      endWithApp(process.pid);
      return _Run(process, t.chat, model, strength);
    } on ProcessException {
      _found = null;
      throw const AiProblem(
        Trouble.missing,
        'The Claude Code program could not be started. Start it once by itself to see what is wrong.',
      );
    }
  }

  @override
  Stream<String> answer(Talk talk) {
    late final StreamController<String> out;
    _Run? mine;
    void fail(AiProblem p) {
      if (out.isClosed) return;
      out.addError(p);
      out.close();
    }

    Future<void> go() async {
      try {
        final model = talk.model ?? models.first.id, strength = talk.strength ?? _usual;
        // The running program knows the talk so far if it was part of all of it. Otherwise a new one is told everything.
        var run = _run;
        final known = run != null && run.knows(talk, model, strength);
        if (!known) {
          run?.end();
          run = _run = await _start(talk, model, strength);
        }
        mine = run;
        if (out.isClosed) return run.end();
        talk.check();
        run.ask(
          _message(talk, known: known, paperKnown: known && talk.paper == run.paper),
          onWords: (w) {
            if (!out.isClosed) out.add(w);
          },
          onUsed: (u) => used = u,
          onEnd: (problem) {
            if (problem != null) {
              run!.end();
              if (_run == run) _run = null;
              return fail(problem);
            }
            run!
              ..told = [for (final s in talk.before) s.id, talk.question.id, talk.answer]
              ..paper = talk.paper ?? run.paper;
            if (!out.isClosed) out.close();
          },
        );
      } on AiProblem catch (e) {
        fail(e);
      } catch (_) {
        fail(const AiProblem(Trouble.broken, 'The Claude Code program ended without an answer. Try again.'));
      }
    }

    out = StreamController(
      onListen: go,
      onCancel: () {
        if (out.isClosed) return; // it was complete
        mine?.end(); // stopping means ending the program; the next question begins a new one
        if (_run == mine) _run = null;
        out.close();
      },
    );
    return out.stream;
  }

  static Map<String, Object?> _message(Talk t, {required bool known, required bool paperKnown}) {
    final talk = [for (final s in t.before) s.byReader ? 'THE READER:\n${s.text}' : 'THE ANSWER:\n${s.text}']
        .join('\n\n');
    return {
      'type': 'user',
      'message': {
        'role': 'user',
        'content': [
          if (t.paper != null && !paperKnown) {'type': 'text', 'text': t.paper},
          if (!known && talk.isNotEmpty)
            {
              'type': 'text',
              'text': 'What was said so far in this chat; go on from there.\n\n$talk\n\nNow the next question follows.',
            },
          for (final s in known ? [t.question] : [...t.before, t.question])
            for (final p in s.pictures)
              {
                'type': 'image',
                'source': {'type': 'base64', 'media_type': 'image/png', 'data': base64Encode(p)},
              },
          {'type': 'text', 'text': t.question.text},
        ],
      },
    };
  }

  @override
  void leave(String chat) {
    if (_run case final r? when r.chat == chat && !r.busy) close();
  }

  @override
  void close() {
    _run?.end();
    _run = null;
  }
}

/// In a browser, which cannot start programs.
class NoClaude implements Ai {
  const NoClaude();
  @override
  String get id => 'claude';
  @override
  String get name => 'Claude';
  @override
  String get missing =>
      'Claude works only in the installed app on a computer, because it needs the Claude Code program there.';
  @override
  bool get signedIn => false;
  @override
  List<AiModel> get models => const [];
  @override
  Stream<String> answer(Talk talk) => Stream.error(AiProblem(Trouble.missing, missing));
  @override
  void leave(String chat) {}
  @override
  void close() {}
}

/// One running program, for one chat.
class _Run {
  _Run(this.process, this.chat, this.model, this.strength) {
    process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_line, onDone: _over, onError: (Object _) => _over());
    // Read, so that it does not fill up, and thrown away: it could have parts of the paper in it.
    process.stderr.drain<void>().ignore();
    process.stdin.done.ignore(); // the program may have ended already
  }

  final Process process;
  final String chat, model, strength;

  /// The messages that this program has read, and its own answers.
  List<String> told = [];
  String? paper;

  bool _ended = false;
  bool get busy => _onEnd != null;
  void Function(String words)? _onWords;
  void Function(double used)? _onUsed;
  void Function(AiProblem? problem)? _onEnd;
  bool _said = false;
  String? _error;
  DateTime? _until;
  Timer? _patience;

  bool knows(Talk t, String model, String strength) {
    if (_ended || busy || t.chat != chat || model != this.model || strength != this.strength) return false;
    final before = [for (final s in t.before) s.id], mine = {...told};
    return before.isNotEmpty && before.last == told.lastOrNull && before.every(mine.contains);
  }

  void ask(
    Map<String, Object?> message, {
    required void Function(String words) onWords,
    required void Function(double used) onUsed,
    required void Function(AiProblem? problem) onEnd,
  }) {
    _onWords = onWords;
    _onUsed = onUsed;
    _onEnd = onEnd;
    _said = false;
    _error = null;
    process.stdin.writeln(jsonEncode(message));
    _wait();
  }

  void _wait() {
    _patience?.cancel();
    if (!busy) return;
    _patience = Timer(patience(strength), () => _finish(const AiProblem(Trouble.broken, 'No answer came. Try again.')));
  }

  void _finish(AiProblem? problem) {
    final f = _onEnd;
    _onEnd = null;
    _patience?.cancel();
    f?.call(problem);
  }

  void _over() {
    _ended = true;
    _finish(
      const AiProblem(Trouble.broken, 'The Claude Code program ended before the answer was complete. Try again.'),
    );
  }

  void end() {
    _ended = true;
    _onEnd = null;
    _patience?.cancel();
    process.stdin.close().ignore();
    process.kill();
  }

  void _line(String line) {
    if (_ended) return;
    final Map<String, Object?> e;
    try {
      e = (jsonDecode(line) as Map).cast();
    } catch (_) {
      return;
    }
    _wait();
    switch (e['type']) {
      case 'system' when e['subtype'] == 'init':
        // Only the subscription may pay. A key would be charged for each question.
        final key = e['apiKeySource'];
        if (key is String && key != 'none' && key != 'oauth') {
          _finish(
            const AiProblem(
              Trouble.signIn,
              'Claude Code on this computer is set up with a key that is charged for each question, so Paperdesk does not use it. '
              'Sign in there with your Claude subscription.',
            ),
          );
        }
      case 'rate_limit_event':
        if (e['rate_limit_info'] case final Map i) {
          if (i['resetsAt'] case final num at) _until = DateTime.fromMillisecondsSinceEpoch(at.toInt() * 1000);
          if (i['utilization'] case final num u) _onUsed?.call(u.toDouble());
          if (i['status'] == 'rejected') _error = 'rate_limit';
        }
      case 'stream_event':
        final event = e['event'], delta = event is Map ? event['delta'] : null;
        if (delta is Map && delta['type'] == 'text_delta' && '${delta['text']}'.isNotEmpty) {
          _said = true;
          _onWords?.call('${delta['text']}');
        }
      case 'assistant':
        if (e['error'] case final String problem) _error = problem;
      case 'result':
        if (e['is_error'] != true && e['subtype'] == 'success') {
          if (!_said && '${e['result'] ?? ''}'.isNotEmpty) _onWords?.call('${e['result']}');
          return _finish(
            _said || '${e['result'] ?? ''}'.isNotEmpty
                ? null
                : const AiProblem(Trouble.broken, 'The answer came back empty. Try again.'),
          );
        }
        _finish(_problem('${e['result'] ?? ''}'));
    }
  }

  /// What the program says is only looked at, never shown: it may have anything in it.
  AiProblem _problem(String said) {
    final low = said.toLowerCase();
    if (_error == 'rate_limit' ||
        low.contains('limit reached') ||
        low.contains('hit your') ||
        low.contains('usage limit')) {
      if (RegExp(r'\|(\d{10})\b').firstMatch(said) case final m?) {
        _until = DateTime.fromMillisecondsSinceEpoch(int.parse(m[1]!) * 1000);
      }
      return AiProblem(Trouble.limit, 'The allowance of your Claude subscription is used up for now.', until: _until);
    }
    if (_error == 'authentication_failed' ||
        low.contains('/login') ||
        low.contains('not logged in') ||
        low.contains('api key')) {
      return const AiProblem(
        Trouble.signIn,
        'Claude Code on this computer is not signed in. Start it once (in VS Code, or with "claude" in a terminal), sign in with your Claude '
        'subscription, then ask again.',
      );
    }
    if (_error == 'billing_error') {
      return const AiProblem(
        Trouble.refused,
        'Anthropic does not accept this subscription at the moment. Look at your account at claude.ai.',
      );
    }
    if (low.contains('too long') || low.contains('too large')) {
      return const AiProblem(
        Trouble.refused,
        'This is too much for one question. Turn off "Whole paper", or begin a new chat.',
      );
    }
    if (low.contains('connection') ||
        low.contains('network') ||
        low.contains('enotfound') ||
        low.contains('timed out')) {
      return const AiProblem(Trouble.offline, 'Claude cannot be reached. Look at the connection, then try again.');
    }
    return const AiProblem(Trouble.broken, 'Claude did not complete the answer. Try again.');
  }
}
