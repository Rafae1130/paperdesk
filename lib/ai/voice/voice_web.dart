import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'voice.dart';

Voice? makeVoice(String root, {String? sound}) => WebVoice();

/// The microphone goes through web/speech/mic.js to web/speech/hear.js, which writes down what is said. The browser reads aloud by itself.
class WebVoice implements Voice {
  VoiceNews? _news;
  web.Worker? _ears;
  bool _hears = false, _on = false;
  Timer? _later;
  web.AudioContext? _sound;
  web.MediaStream? _mic;

  @override
  void open(VoiceNews news) {
    close();
    _news = news;
    _later?.cancel();
    final web.AudioContext sound;
    try {
      // Nothing to be heard: an iPad lets a page speak later on only if it has done so at a press.
      web.window.speechSynthesis
        ..cancel()
        ..speak(web.SpeechSynthesisUtterance(' ')..volume = 0);
      sound = _sound = web.AudioContext()..resume();
    } catch (_) {
      // Only once the button has done its work.
      scheduleMicrotask(() => _fail('Talking does not work in this browser.'));
      return;
    }
    _start(sound).catchError((Object e) {
      if (_sound != sound) return;
      final name = e.isA<web.DOMException>() ? (e as web.DOMException).name : '';
      _fail(switch (name) {
        'NotAllowedError' =>
          'Paperdesk may not use the microphone. Allow it in the settings of this browser, then try again.',
        'NotFoundError' => 'This device has no microphone.',
        _ => 'The microphone could not be opened.',
      });
    });
  }

  Future<void> _start(web.AudioContext sound) async {
    final devices = web.window.navigator.getProperty<web.MediaDevices?>('mediaDevices'.toJS);
    if (devices == null) return _fail('This browser gives no access to the microphone.');
    final mic = await devices
        .getUserMedia(
          web.MediaStreamConstraints(
            audio: web.MediaTrackConstraints(
              echoCancellation: true.toJS,
              noiseSuppression: true.toJS,
              autoGainControl: true.toJS,
            ),
          ),
        )
        .toDart;
    if (_sound != sound) return _stop(mic);
    _mic = mic;
    await sound.audioWorklet.addModule('speech/mic.js').toDart;
    if (_sound != sound) return;
    final node = web.AudioWorkletNode(sound, 'mic');
    node.port.onmessage = _heard.toJS;
    sound.createMediaStreamSource(mic).connect(node);
    // Silent, but without a way to the loudspeaker some browsers do not ask it for anything.
    node.connect(sound.destination);
    for (final t in mic.getAudioTracks().toDart) {
      t.onended = ((web.Event _) => _fail('The microphone was taken away.')).toJS;
    }
    _hears ? _news?.ready() : _listenIn();
  }

  void _listenIn() {
    final ears = _ears ??= web.Worker('speech/hear.js'.toJS, web.WorkerOptions(type: 'module'));
    void broken() {
      ears.terminate();
      if (_ears == ears) _ears = null;
      _hears = false;
      _fail('What turns speech into text could not be loaded. The first time it needs the internet.');
    }

    ears
      ..onerror = ((web.Event _) => broken()).toJS
      ..onmessage = ((web.MessageEvent e) {
        final m = e.data as _FromEars;
        if (m.error != null) return broken();
        if (m.ready ?? false) _hears = true;
        final news = _news;
        if (news == null) return;
        if (m.ready ?? false) news.ready();
        if (m.got case final got?) news.getting(got / m.of!);
        if (m.speaks case final on?) news.speaks(on);
        if (m.text case final text?) news.said(text);
      }).toJS;
  }

  void _heard(web.MessageEvent e) {
    final m = e.data as _FromMic;
    if (!_on) return;
    _news?.loud(m.loud);
    _ears?.postMessage(_ToEars(sound: m.sound));
  }

  @override
  void listen(bool on) {
    _on = on;
    for (final t in _mic?.getAudioTracks().toDart ?? const <web.MediaStreamTrack>[]) {
      t.enabled = on;
    }
    _ears?.postMessage(_ToEars(on: on));
  }

  // Reading aloud

  /// Kept until they are over: Safari forgets to tell the end of one that nothing points to any more.
  final _words = <web.SpeechSynthesisUtterance>[];
  Timer? _watch;

  @override
  void say(String text) {
    final voices = web.window.speechSynthesis.getVoices().toDart;
    final english = voices.where((v) => v.lang.startsWith('en')).toList();
    int good(web.SpeechSynthesisVoice v) =>
        (RegExp('premium|natural|enhanced', caseSensitive: false).hasMatch('${v.name} ${v.voiceURI}') ? 4 : 0) +
        (v.default_ ? 2 : 0) +
        (v.lang.replaceAll('_', '-') == web.window.navigator.language ? 1 : 0);
    english.sort((a, b) => good(b) - good(a));
    final u = web.SpeechSynthesisUtterance(text)..lang = english.firstOrNull?.lang ?? 'en-US';
    if (english.firstOrNull case final v?) u.voice = v;
    void over([web.Event? _]) {
      if (_words.remove(u) && _words.isEmpty) _quiet();
    }

    u
      ..onend = over.toJS
      ..onerror = over.toJS;
    _words.add(u);
    web.window.speechSynthesis
      ..resume()
      ..speak(u);
    _wait();
  }

  /// A browser that never tells the end must not keep the talk waiting for ever.
  void _wait() {
    _watch?.cancel();
    final letters = _words.fold(0, (n, u) => n + u.text.length);
    _watch = Timer(Duration(milliseconds: 6000 + letters * 110), () {
      _words.clear();
      web.window.speechSynthesis.cancel();
      _quiet();
    });
  }

  void _quiet() {
    _watch?.cancel();
    _news?.silent();
  }

  @override
  void hush() {
    _watch?.cancel();
    if (_words.isEmpty) return;
    _words.clear();
    web.window.speechSynthesis.cancel();
  }

  void _fail(String why) {
    final news = _news;
    close();
    news?.failed(why);
  }

  static void _stop(web.MediaStream mic) {
    for (final t in mic.getTracks().toDart) {
      t
        ..onended = null
        ..stop();
    }
  }

  @override
  void close() {
    if (_news == null) return;
    _news = null;
    listen(false);
    hush();
    if (_mic case final mic?) _stop(mic);
    _mic = null;
    _sound?.close();
    _sound = null;
    // It needs some memory, and getting it ready takes a few seconds: so it stays for a while.
    _later?.cancel();
    _later = Timer(const Duration(minutes: 2), () {
      _ears?.terminate();
      _ears = null;
      _hears = false;
    });
  }
}

extension type _FromMic._(JSObject _) implements JSObject {
  external JSFloat32Array get sound;
  external double get loud;
}

extension type _FromEars._(JSObject _) implements JSObject {
  external bool? get ready;
  external bool? get speaks;
  external String? get text;
  external String? get error;
  external double? get got;
  external double? get of;
}

extension type _ToEars._(JSObject _) implements JSObject {
  external factory _ToEars({JSFloat32Array? sound, bool? on});
}
