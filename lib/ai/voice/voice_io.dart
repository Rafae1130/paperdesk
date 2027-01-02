import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as path;

import 'ears.dart';
import 'mic.dart';
import 'mouth.dart';
import 'voice.dart';

/// [root]: where the library is.
Voice? makeVoice(String root, {String? sound}) => DeviceVoice(
  path.join(root, 'speech-1'),
  () => sound == null ? Mic() : RecordedMic(sound),
  (silent) => Mouth.of(silent, muted: sound != null),
);

/// The microphone and the voice of the operating system, and an [Ears] between them and the app.
class DeviceVoice implements Voice {
  DeviceVoice(this._folder, this._newMic, this._newMouth, {this.engine});
  final String _folder;

  /// Where ONNX Runtime is, if not where the app has it.
  final String? engine;
  final Mic Function() _newMic;
  final Mouth Function(VoidNews silent) _newMouth;

  VoiceNews? _news;
  Ears? _ears;
  Mic? _mic;
  late final Mouth _mouth = _newMouth(() => _news?.silent());
  bool _hears = false, _on = false;
  Timer? _later;

  @override
  void open(VoiceNews news) {
    close();
    _news = news;
    _later?.cancel();
    final mic = _mic = _newMic();
    mic
        .open(_heard, () {
          if (_mic == mic) _fail('The microphone was taken away.');
        })
        .then(
          (_) {
            if (_mic != mic) return;
            _hears ? _news?.ready() : _listenIn();
          },
          onError: (Object e) {
            if (_mic == mic) _fail(e is MicTrouble ? e.why : 'The microphone could not be opened.');
          },
        );
  }

  void _listenIn() {
    late final Ears ears;
    ears = _ears ??= Ears(_folder, (n) {
      final news = _news;
      switch (n) {
        case (kind: 'error', :final value):
          stderr.writeln('ears: $value');
          ears.close();
          if (_ears == ears) _ears = null;
          _hears = false;
          _fail('What turns speech into text could not be loaded. The first time it needs the internet.');
        case (kind: 'ready', value: _):
          _hears = true;
          news?.ready();
        case (kind: 'got', :final double value):
          news?.getting(value);
        case (kind: 'speaks', :final bool value):
          news?.speaks(value);
        case (kind: 'text', :final String value):
          news?.said(value);
      }
    }, engine: engine)..listen(_on);
  }

  void _heard(Float32List sound) {
    if (!_on) return;
    _news?.loud(math.sqrt(sound.fold(0.0, (s, v) => s + v * v) / math.max(1, sound.length)));
    _ears?.hear(sound);
  }

  @override
  void listen(bool on) {
    _on = on;
    _ears?.listen(on);
  }

  @override
  void say(String text) => _mouth.say(text);

  @override
  void hush() => _mouth.hush();

  void _fail(String why) {
    final news = _news;
    close();
    news?.failed(why);
  }

  @override
  void close() {
    if (_news == null) return;
    _news = null;
    listen(false);
    hush();
    _mic?.close();
    _mic = null;
    // It needs some memory, and getting it ready takes a few seconds: so it stays for a while.
    _later?.cancel();
    _later = Timer(const Duration(minutes: 2), () {
      _ears?.close();
      _ears = null;
      _hears = false;
    });
  }
}
