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
  web.MediaStreamAudioSourceNode? _source;
  web.AudioWorkletNode? _node;
  Timer? _check;
  int _turn = 0, _attempt = 0;
  bool _reading = false, _checkingSoon = false;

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
      sound = _sound = web.AudioContext();
      sound.onstatechange = _changed.toJS;
      _resume(sound);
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

  Future<web.MediaStream> _ask(web.MediaDevices devices) => devices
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

  Future<void> _start(web.AudioContext sound) async {
    final devices = web.window.navigator.getProperty<web.MediaDevices?>('mediaDevices'.toJS);
    if (devices == null) return _fail('This browser gives no access to the microphone.');
    final mic = await _ask(devices);
    if (_sound != sound) return _stop(mic);
    _mic = mic;
    await sound.audioWorklet.addModule('speech/mic.js').toDart;
    if (_sound != sound) return;
    _connect(sound, mic);
    _hears ? _news?.ready() : _listenIn();
  }

  void _connect(web.AudioContext sound, web.MediaStream mic) {
    _disconnect();
    final node = _node = web.AudioWorkletNode(sound, 'mic');
    node.port.onmessage = _heard.toJS;
    final source = _source = sound.createMediaStreamSource(mic);
    source.connect(node);
    // Silent, but without a way to the loudspeaker some browsers do not ask it for anything.
    node.connect(sound.destination);
    for (final t in mic.getAudioTracks().toDart) {
      t
        ..onmute = _changed.toJS
        ..onunmute = _changed.toJS
        ..onended = _changed.toJS;
    }
    if (_on) node.port.postMessage(_turn.toJS);
  }

  void _disconnect() {
    _source?.disconnect();
    _source = null;
    if (_node case final node?) {
      node.port.onmessage = null;
      node.port.close();
      node.disconnect();
      _node = null;
    }
  }

  void _listenIn() {
    final ears = _ears ??= web.Worker('speech/hear.js'.toJS, web.WorkerOptions(type: 'module'));
    void broken(String? why) {
      ears.terminate();
      if (_ears == ears) _ears = null;
      _hears = false;
      _fail(noEars(why));
    }

    ears
      ..onerror = ((web.Event e) => broken(e.isA<web.ErrorEvent>() ? (e as web.ErrorEvent).message : null)).toJS
      ..onmessage = ((web.MessageEvent e) {
        final m = e.data as _FromEars;
        if (m.error case final why?) return broken(why);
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
    if (!_on || m.turn != _turn) return;
    if (m.loud > 0) {
      _attempt = 0;
      _waitForSound();
    }
    _news?.loud(m.loud);
    _ears?.postMessage(_ToEars(sound: m.sound));
  }

  @override
  void listen(bool on) {
    if (_on == on) return;
    _on = on;
    _check?.cancel();
    _attempt = 0;
    // Keep the track live. Stop both the worklet and the listener while reading aloud.
    _ears?.postMessage(_ToEars(on: on));
    if (!on) {
      _node?.port.postMessage(0.toJS);
      return;
    }
    _turn++;
    if (_reading) {
      // Give the last sound from the speaker time to die away.
      _check = Timer(const Duration(milliseconds: 200), _begin);
    } else {
      _begin();
    }
  }

  @override
  void finish() => _ears?.postMessage(_ToEars(done: true));

  void _begin() {
    _reading = false;
    _node?.port.postMessage(_turn.toJS);
    _waitForSound();
    if (_mic == null) {
      _attempt = 2;
      _recover();
    } else if (_sound?.state != 'running') {
      _recover();
    }
  }

  void _changed(web.Event e) {
    // Even a running context and an unmuted track may give nothing. Check what comes through.
    if (_on && !_reading && _attempt == 0 && !_checkingSoon) _waitForSound(soon: true);
  }

  void _waitForSound({bool soon = false}) {
    _check?.cancel();
    _checkingSoon = soon;
    _check = Timer(Duration(milliseconds: soon ? 500 : 3000), _recover);
  }

  Future<void> _resume(web.AudioContext sound) async {
    try {
      await sound.resume().toDart;
    } catch (_) {
      // It may also never finish. Only sound counts.
    }
  }

  void _recover() {
    final sound = _sound;
    if (!_on || sound == null) return;
    _check?.cancel();
    switch (++_attempt) {
      case 1:
        _waitForSound(soon: true);
        _resume(sound);
      case 2:
        _waitForSound();
        try {
          _connect(sound, _mic!);
        } catch (_) {
          _recover();
        }
      case 3:
        _disconnect();
        if (_mic case final mic?) _stop(mic);
        _mic = null;
        _check = Timer(const Duration(seconds: 10), _recover);
        _replace(sound, _turn);
      default:
        _news?.needsTap();
    }
  }

  Future<void> _replace(web.AudioContext sound, int turn) async {
    try {
      final mic = await _ask(web.window.navigator.mediaDevices);
      if (_sound != sound || !_on || turn != _turn) return _stop(mic);
      _mic = mic;
      _connect(sound, mic);
      _resume(sound);
      _waitForSound();
    } catch (_) {
      if (_sound == sound && _on && turn == _turn) _news?.needsTap();
    }
  }

  // Reading aloud

  /// Kept until they are over: Safari forgets to tell the end of one that nothing points to any more.
  final _words = <web.SpeechSynthesisUtterance>[];
  Timer? _watch;

  @override
  void say(String text) {
    _reading = true;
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
        ..onmute = null
        ..onunmute = null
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
    _reading = false;
    _sound?.onstatechange = null;
    _disconnect();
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
  external int get turn;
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
  external factory _ToEars({JSFloat32Array? sound, bool? on, bool? done});
}
