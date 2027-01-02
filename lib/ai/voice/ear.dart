import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'onnx.dart';

/// Turns speech into text, as web/speech/hear.js does in a browser, with the same models: it gets sound, 16000 values a second, finds out when
/// somebody speaks (Silero VAD), and writes down what was said (Moonshine, English).
class Ear {
  Ear(
    this._onnx, {
    required Uint8List vad,
    required Uint8List encoder,
    required Uint8List decoder,
    required this.words,
    required int threads,
    required this.onSpeaks,
    required this.onText,
  }) : _vad = _onnx.model(vad),
       _encoder = _onnx.model(encoder, threads: threads),
       _decoder = _onnx.model(decoder, threads: threads) {
    _forget();
  }

  final Onnx _onnx;
  final Model _vad, _encoder, _decoder;
  final List<String?> words;
  final void Function(bool on) onSpeaks;
  final void Function(String text) onText;

  static const rate = 16000, _step = 512, _layers = 8, _heads = 8, _wide = 52;

  // In seconds: after so much quiet it begins to write, and after so much somebody has finished; the least and the most of speech, and how
  // much is kept from before it.
  static const _pause = 0.4, _quiet = 1.1, _least = 0.25, _most = 40.0, _before = 0.3;
  static int _steps(double seconds) => (seconds * rate / _step).round();

  /// What a model's file with its words ("tokenizer.json") says, by number. Null for signs that are not words.
  static List<String?> wordsOf(String tokenizer) {
    final all = jsonDecode(tokenizer) as Map, vocab = ((all['model'] as Map)['vocab'] as Map).cast<String, int>();
    final added = (all['added_tokens'] as List).cast<Map<dynamic, dynamic>>();
    final words = List<String?>.filled(
      [...vocab.values, for (final a in added) a['id'] as int].reduce(math.max) + 1,
      null,
    );
    vocab.forEach((word, n) => words[n] = word);
    for (final a in added) {
      words[a['id'] as int] = a['special'] as bool ? null : a['content'] as String;
    }
    return words;
  }

  /// The first time takes longer.
  Future<void> warm() => _write(Float32List(rate), () async => true);

  /// Null if [wanted] says in between that there is more to come.
  Future<String?> _write(Float32List sound, Future<bool> Function() wanted) async {
    final input = _onnx.floats(sound, [1, sound.length]);
    final heard = _encoder.run({'input_values': input}, const ['last_hidden_state'])['last_hidden_state']!;
    input.free();
    final past = <String, Value>{
      for (var i = 0; i < _layers; i++)
        for (final side in const ['decoder', 'encoder'])
          for (final what in const ['key', 'value'])
            '$i.$side.$what': _onnx.floats(Float32List(0), const [0, _heads, 1, _wide]),
    };
    final own = [
      for (final k in past.keys)
        if (k.contains('.decoder.')) k,
    ];
    final out = <int>[], most = (sound.length / rate * 6.5).ceil() + 2;
    try {
      for (var next = 1; out.length < most;) {
        if (!await wanted()) return null;
        final ids = _onnx.ints([next], const [1, 1]), cached = _onnx.flag(out.isNotEmpty);
        // Those of the encoder stay as they were after the first word.
        final news = out.isEmpty ? past.keys.toList() : own;
        final got = _decoder.run(
          {
            'input_ids': ids, 'encoder_hidden_states': heard, 'use_cache_branch': cached, //
            for (final MapEntry(:key, :value) in past.entries) 'past_key_values.$key': value,
          },
          ['logits', for (final k in news) 'present.$k'],
        );
        ids.free();
        cached.free();
        for (final k in news) {
          past[k]!.free();
          past[k] = got['present.$k']!;
        }
        final likely = got['logits']!.floats;
        next = 0;
        for (var i = 1; i < likely.length; i++) {
          if (likely[i] > likely[next]) next = i;
        }
        got['logits']!.free();
        if (next == 2) break;
        out.add(next);
      }
    } finally {
      heard.free();
      for (final v in past.values) {
        v.free();
      }
    }
    return _read(out);
  }

  static final _byte = RegExp(r'^<0x([0-9A-F]{2})>$');
  String _read(List<int> tokens) => utf8.decode([
    for (final t in tokens)
      if (_byte.firstMatch(words[t] ?? '') case final one?)
        int.parse(one[1]!, radix: 16)
      else
        ...utf8.encode((words[t] ?? '').replaceAll('\u2581', ' ')),
  ], allowMalformed: true).trim();

  // Who speaks when. All in steps of 32 ms.

  bool _on = false, _speaks = false, _busy = false, _closed = false, _finished = false;
  final _waiting = <Float32List>[];
  Float32List _rest = Float32List(0), _context = Float32List(64), _state = Float32List(256);
  List<Float32List> _kept = [];
  int _silent = 0, _spoken = 0;
  ({int at, String text})? _draft;

  void _forget() {
    _state = Float32List(256);
    _rest = Float32List(0);
    _context = Float32List(64);
    _kept = [];
    _speaks = _finished = false;
    _silent = _spoken = 0;
    _draft = null;
  }

  /// Whether what is said now counts.
  void listen(bool on) {
    if (on == _on) return;
    _on = on;
    _waiting.clear();
    _forget();
  }

  void hear(Float32List sound) {
    if (!_on || _closed || _finished) return;
    _waiting.add(sound);
    if (!_busy) unawaited(_work());
  }

  /// What was said so far becomes text at once, and what comes before it is done does not count.
  void finish() {
    if (!_on || _closed || _finished) return;
    _finished = true;
    if (_spoken < _steps(_least)) _draft = null; // it does count
    if (!_busy) unawaited(_work());
  }

  void _listen() {
    while (_on && _waiting.isNotEmpty) {
      final more = _waiting.removeAt(0),
          all = Float32List(_rest.length + more.length)
            ..setAll(0, _rest)
            ..setAll(_rest.length, more);
      var at = 0;
      for (; at + _step <= all.length; at += _step) {
        final step = all.sublist(at, at + _step);
        final input = _onnx.floats(
          Float32List(64 + _step)
            ..setAll(0, _context)
            ..setAll(64, step),
          const [1, 64 + _step],
        );
        final state = _onnx.floats(_state, const [2, 1, 128]), sr = _onnx.ints(const [rate], const []);
        final got = _vad.run({'input': input, 'state': state, 'sr': sr}, const ['output', 'stateN']);
        final likely = got['output']!.floats[0];
        _state = Float32List.fromList(got['stateN']!.floats);
        for (final v in [input, state, sr, ...got.values]) {
          v.free();
        }
        _context = step.sublist(_step - 64);
        _kept.add(step);
        if (likely > (_speaks ? 0.35 : 0.5)) {
          if (!_speaks) onSpeaks(_speaks = true);
          _spoken++;
          _silent = 0;
        } else if (_speaks) {
          _silent++;
        } else if (_kept.length > _steps(_before)) {
          _kept.removeAt(0);
        }
      }
      _rest = all.sublist(at);
    }
  }

  Future<void> _work() async {
    _busy = true;
    while (!_closed) {
      _listen();
      final full = _finished || _kept.length >= _steps(_most);
      if (!_on || !_speaks) {
        if (_waiting.isEmpty || !_on) {
          _finished = false;
          break;
        }
      } else if ((_silent >= _steps(_pause) || full) && _draft?.at != _spoken) {
        final at = _spoken, sound = Float32List(_kept.length * _step);
        for (final (i, k) in _kept.indexed) {
          sound.setAll(i * _step, k);
        }
        final text = _spoken < _steps(_least) && !_finished
            ? ''
            : await _write(sound, () async {
                await Future<void>.delayed(Duration.zero); // what was said meanwhile comes in
                if (!full) _listen();
                return !_closed && _on && _spoken == at;
              });
        if (_on && text != null && _spoken == at) _draft = (at: at, text: text);
      } else if (_draft?.at == _spoken && (_silent >= _steps(_quiet) || full)) {
        final text = _draft!.text;
        _forget();
        onSpeaks(false);
        if (text.isNotEmpty) onText(text);
      } else if (_waiting.isEmpty) {
        break;
      }
    }
    _busy = false;
    if (_closed) _free();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    if (!_busy) _free();
  }

  void _free() {
    for (final m in [_vad, _encoder, _decoder]) {
      m.free();
    }
  }
}
