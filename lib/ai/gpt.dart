/// GPT through the user's ChatGPT plan. OpenAI keeps nothing of a talk, so each question takes all of it along.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:http/http.dart' as http;

import 'ai.dart';
import 'gpt_access.dart';

class Gpt implements Ai {
  Gpt(this.access);
  final GptAccess access;

  @override
  String get id => 'gpt';
  @override
  String get name => 'GPT';
  @override
  String? get missing => null;
  @override
  bool get signedIn => access.signedIn;

  // Models

  static const _list = 'gpt_models', _preset = 'gpt-6.2-sol';

  /// As OpenAI listed them last, with the preset one first.
  @override
  List<AiModel> get models {
    try {
      return [
        for (final m in _kept)
          AiModel(
            m['id'] as String,
            m['name'] as String,
            strengths: (m['strengths'] as List?)?.cast<String>() ?? const ['low', 'medium', 'high'],
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  List<Map> get _kept => (jsonDecode(access.store.kv(_list) ?? '[]') as List).cast();

  /// Whether there is no list yet, or one from a version of Paperdesk that did not ask for the strengths.
  bool get outdated {
    try {
      return _kept.isEmpty || _kept.any((m) => !m.containsKey('strengths'));
    } catch (_) {
      return true;
    }
  }

  /// What OpenAI says that a model can do; null if it says nothing about it.
  static List<String>? _strengths(Object? levels) => levels is List
      ? [
          for (final l in levels)
            if ((l is Map ? l['effort'] : l) case final String s when strengthNames.containsKey(s)) s,
        ]
      : null;

  /// Asks for the models that this account can use.
  Future<List<AiModel>> look() async {
    final res = await _send(
      (pass) => http.Request(access.modelMethod, access.modelList)
        ..followRedirects = false
        ..headers.addAll({...access.headers, 'Authorization': 'Bearer $pass'}),
      () {},
    );
    final text = await _all(res);
    if (res.statusCode != 200) throw _problem(res.statusCode, text);
    try {
      final all = [
        for (final m in (jsonDecode(text) as Map)['models'] as List)
          if (m['visibility'] == 'list')
            {
              'id': m['slug'] as String,
              'name': m['display_name'] as String? ?? m['slug'] as String,
              'strengths': _strengths(m['supported_reasoning_levels']),
            },
      ];
      access.store.setKv(
        _list,
        jsonEncode([...all.where((m) => m['id'] == _preset), ...all.where((m) => m['id'] != _preset)]),
      );
      return models;
    } catch (_) {
      throw const AiProblem(Trouble.broken, 'OpenAI\'s list of models could not be read. Try again later.');
    }
  }

  // Asking

  Map<String, Object?> _body(Talk t, String model) {
    Map<String, Object?> line(Said s) => s.byReader
        ? {
            'role': 'user',
            'content': [
              for (final p in s.pictures)
                {'type': 'input_image', 'image_url': 'data:image/png;base64,${base64Encode(p)}'},
              {'type': 'input_text', 'text': s.text},
            ],
          }
        : {'role': 'assistant', 'content': s.text};
    return {
      'model': model,
      'instructions': t.instructions,
      // The paper comes first and always looks the same, so that OpenAI need not read it anew for each question.
      'input': [
        if (t.paper case final p?)
          {
            'role': 'user',
            'content': [
              {'type': 'input_text', 'text': p},
            ],
          },
        ...t.before.map(line),
        line(t.question),
      ],
      if (t.strength case final s?) 'reasoning': {'effort': s},
      'store': false,
      'stream': true,
    };
  }

  @override
  Stream<String> answer(Talk talk) {
    final stop = Completer<void>();
    late final StreamController<String> out;
    StreamSubscription<String>? lines;
    void fail(Object e) {
      if (out.isClosed) return;
      out.addError(e is AiProblem ? e : const AiProblem(Trouble.broken, 'The answer broke off. Try again.'));
      out.close();
    }

    Future<void> go() async {
      try {
        final model = talk.model ?? models.firstOrNull?.id ?? (await look()).firstOrNull?.id;
        if (model == null) throw const AiProblem(Trouble.refused, 'OpenAI offers no model to this ChatGPT account.');
        final body = utf8.encode(jsonEncode(_body(talk, model)));
        final res = await _send(
          (pass) => http.AbortableRequest('POST', access.questions, abortTrigger: stop.future)
            ..followRedirects = false
            ..headers.addAll({...access.headers, 'Authorization': 'Bearer $pass', 'Content-Type': 'application/json'})
            ..bodyBytes = body,
          talk.check,
        );
        if (out.isClosed) return;
        if (res.statusCode != 200) throw _problem(res.statusCode, await _all(res));
        var said = false, complete = false;
        lines = res.stream
            .timeout(patience(talk.strength))
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .listen(
              (line) {
                if (complete || !line.startsWith('data:')) return;
                final Map<String, Object?> e;
                try {
                  e = (jsonDecode(line.substring(5)) as Map).cast();
                } catch (_) {
                  return; // "[DONE]"
                }
                switch (e['type']) {
                  case 'response.output_text.delta' || 'response.refusal.delta':
                    if (e['delta'] case final String d when d.isNotEmpty) {
                      said = true;
                      out.add(d);
                    }
                  case 'response.completed':
                    complete = true;
                    said
                        ? out.close()
                        : fail(const AiProblem(Trouble.broken, 'The answer came back empty. Try again.'));
                  case 'response.failed' || 'error':
                    final r = e['response'];
                    fail(_coded(_code((r is Map ? r['error'] : e['error']) ?? e), null));
                    lines?.cancel();
                  case 'response.incomplete':
                    final r = e['response'], d = r is Map ? r['incomplete_details'] : null;
                    fail(
                      d is Map && d['reason'] == 'content_filter'
                          ? const AiProblem(
                              Trouble.refused,
                              'OpenAI stopped this answer because of its rules. Ask in another way.',
                            )
                          : const AiProblem(
                              Trouble.broken,
                              'The answer was cut off because it became too long. Ask for a shorter one.',
                            ),
                    );
                    lines?.cancel();
                }
              },
              onError: (Object _) =>
                  fail(const AiProblem(Trouble.broken, 'The connection broke while the answer came in.')),
              // Only "response.completed" says that the answer is whole.
              onDone: () => fail(const AiProblem(Trouble.broken, 'The connection broke while the answer came in.')),
              cancelOnError: true,
            );
      } catch (e) {
        fail(e);
      }
    }

    out = StreamController(
      onListen: go,
      onPause: () => lines?.pause(),
      onResume: () => lines?.resume(),
      onCancel: () {
        if (!stop.isCompleted) stop.complete();
        lines?.cancel().ignore();
        if (!out.isClosed) out.close();
      },
    );
    return out.stream;
  }

  /// Sends what [make] builds, and once more with a new pass if OpenAI turns this one down.
  Future<http.StreamedResponse> _send(http.BaseRequest Function(String pass) make, void Function() check) async {
    String? refused;
    while (true) {
      final pass = await access.pass(refused: refused);
      check(); // the last moment: getting the pass may have taken a while
      final http.StreamedResponse res;
      try {
        res = await access.net.send(make(pass)).timeout(const Duration(minutes: 2));
      } on TimeoutException {
        throw GptAccess.offline;
      } on SocketException {
        throw GptAccess.offline;
      } on http.ClientException {
        throw GptAccess.offline;
      }
      if (res.statusCode != 401 || refused != null) return res;
      res.stream.drain<void>().ignore();
      refused = pass;
    }
  }

  static Future<String> _all(http.StreamedResponse res) async {
    try {
      return await res.stream.bytesToString().timeout(const Duration(seconds: 30));
    } catch (_) {
      return '';
    }
  }

  static String? _code(Object? error) => error is! Map
      ? null
      : '${error['param']}'.startsWith('reasoning')
      ? 'strength'
      : (error['code'] ?? error['type'])?.toString();

  static AiProblem _problem(int status, String body) {
    String? code;
    try {
      code = _code((jsonDecode(body) as Map)['error']);
    } catch (_) {
      // Not OpenAI's usual shape: the number has to do. What it says is not shown.
    }
    return _coded(code, status);
  }

  static AiProblem _coded(String? code, int? status) => switch (code) {
    'subscription_sharing_usage_limit_exceeded' || 'rate_limit_exceeded' || 'insufficient_quota' => const AiProblem(
      Trouble.limit,
      'The allowance of your ChatGPT plan for this app is used up for now. OpenAI does not say here until when; '
      'chatgpt.com/settings/usage shows it.',
    ),
    'subscription_sharing_user_not_eligible' => const AiProblem(
      Trouble.refused,
      'OpenAI does not allow this ChatGPT account to be used in other apps.',
    ),
    'subscription_sharing_usage_unavailable' ||
    'subscription_sharing_user_unavailable' ||
    'server_error' => const AiProblem(Trouble.offline, 'OpenAI has a problem at the moment. Try again in a minute.'),
    'strength' => const AiProblem(
      Trouble.refused,
      'This model does not take this strength. Choose another one under the question, or "Default".',
    ),
    'subscription_sharing_unsupported_capability' || 'model_not_found' => const AiProblem(
      Trouble.refused,
      'This model cannot take this question. Choose another model or strength under the question.',
    ),
    'context_length_exceeded' || 'too large' => const AiProblem(
      Trouble.refused,
      'This is too much for one question. Turn off "Whole paper", or begin a new chat.',
    ),
    'subscription_sharing_invalid_user' => GptAccess.ended,
    _ => switch (status) {
      401 => GptAccess.ended,
      429 => const AiProblem(
        Trouble.limit,
        'OpenAI takes no more questions for the moment. Try again in a few minutes.',
      ),
      413 => const AiProblem(
        Trouble.refused,
        'This is too much for one question. Turn off "Whole paper", or begin a new chat.',
      ),
      403 => const AiProblem(Trouble.refused, 'OpenAI does not allow this question from here.'),
      final s? when s >= 500 => const AiProblem(
        Trouble.offline,
        'OpenAI has a problem at the moment. Try again in a minute.',
      ),
      null => const AiProblem(Trouble.broken, 'OpenAI broke the answer off. Try again.'),
      _ => const AiProblem(Trouble.refused, 'OpenAI refused this question. Try again, or ask in another way.'),
    },
  };

  @override
  void leave(String chat) {}
  @override
  void close() {}
}
