import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'mic.dart' show voiceChannel;

typedef VoidNews = void Function();

/// Reads aloud with the voice of the operating system, one sentence after the other, and tells when it has read them all.
class Mouth {
  Mouth(this._speak, this._stop, this._silent);

  factory Mouth.of(VoidNews silent, {bool muted = false}) {
    if (Platform.isWindows) {
      final voice = _WindowsVoice(muted);
      return Mouth(voice.speak, voice.stop, silent);
    }
    if (Platform.isAndroid) {
      return Mouth(
        (text) => voiceChannel.invokeMethod<void>('say', text),
        () => voiceChannel.invokeMethod<void>('hush').ignore(),
        silent,
      );
    }
    Process? now;
    return Mouth(
      (text) async {
        final p = now = await Process.start('spd-say', [
          '--wait',
          if (muted) ...['--volume', '-100'],
          '--language',
          'en',
          '--application-name',
          'paperdesk',
          '--',
          text,
        ]);
        unawaited(p.stdout.drain<void>());
        unawaited(p.stderr.drain<void>());
        await p.exitCode;
      },
      () {
        now?.kill();
        Process.run('spd-say', ['--cancel']).ignore();
      },
      silent,
    );
  }

  /// Done when the text has been read, or cannot be.
  final Future<void> Function(String text) _speak;
  final VoidNews _stop, _silent;

  final _texts = Queue<String>();
  int _turn = 0;
  bool _busy = false;

  void say(String text) {
    _texts.add(text);
    if (!_busy) unawaited(_read());
  }

  Future<void> _read() async {
    _busy = true;
    final turn = _turn;
    while (_texts.isNotEmpty) {
      final text = _texts.removeFirst();
      try {
        // A system that never tells the end must not keep the talk waiting for ever.
        await _speak(text).timeout(Duration(milliseconds: 6000 + text.length * 110));
      } catch (e) {
        stderr.writeln('reading aloud: $e');
      }
      if (turn != _turn) return;
    }
    _busy = false;
    _silent();
  }

  void hush() {
    if (!_busy) return;
    _turn++;
    _busy = false;
    _texts.clear();
    _stop();
  }
}

/// The speech interface of Windows (SAPI, ISpVoice), beside the app.
class _WindowsVoice {
  _WindowsVoice(this._muted);
  final bool _muted;
  SendPort? _to;
  final _done = <int, Completer<void>>{};
  int _n = 0;
  Future<void>? _begun;

  Future<void> _begin() async {
    final news = ReceivePort(), ready = Completer<void>();
    news.listen((m) {
      if (m is SendPort) {
        _to = m;
        ready.complete();
      } else if (m is int) {
        _done.remove(m)?.complete();
      } else {
        if (!ready.isCompleted) ready.completeError('$m');
        for (final d in _done.values) {
          d.completeError('$m');
        }
        _done.clear();
      }
    });
    await Isolate.spawn(_work, (news.sendPort, _muted), onError: news.sendPort, debugName: 'mouth');
    await ready.future;
  }

  Future<void> speak(String text) async {
    await (_begun ??= _begin());
    final n = _n++, done = _done[n] = Completer<void>();
    _to!.send((n, text));
    await done.future;
  }

  void stop() => _to?.send(null);

  static Pointer<GUID> _guid(String text) {
    final hex = text.replaceAll('-', ''), to = calloc<Uint8>(16);
    int at(int i) => int.parse(hex.substring(2 * i, 2 * i + 2), radix: 16);
    // The first three numbers stand with their lowest byte first.
    for (final (i, from) in const [3, 2, 1, 0, 5, 4, 7, 6, 8, 9, 10, 11, 12, 13, 14, 15].indexed) {
      to[i] = at(from);
    }
    return to.cast();
  }

  static void _work((SendPort, bool) from) {
    final (news, muted) = from;
    final ole = DynamicLibrary.open('ole32.dll');
    final cookie = calloc<IntPtr>(), to = calloc<Pointer<Pointer<Pointer<Void>>>>();
    // Not bound to a thread, as an isolate may go on in another one.
    ole.lookupFunction<Int32 Function(Pointer<IntPtr>), int Function(Pointer<IntPtr>)>('CoIncrementMTAUsage')(cookie);
    final made =
        ole.lookupFunction<
          Int32 Function(Pointer<GUID>, Pointer<Void>, Uint32, Pointer<GUID>, Pointer<Pointer<Pointer<Pointer<Void>>>>),
          int Function(Pointer<GUID>, Pointer<Void>, int, Pointer<GUID>, Pointer<Pointer<Pointer<Pointer<Void>>>>)
        >('CoCreateInstance')(
          _guid('96749377-3391-11D2-9EE3-00C04F797396'),
          nullptr,
          23,
          _guid('6C44DF74-72B9-4992-A1EC-EF996E0422D4'),
          to,
        );
    if (made != 0) throw StateError('no voice: ${made.toUnsigned(32).toRadixString(16)}');
    final it = to.value, table = it.value;
    final speak = (table + 20).value
        .cast<NativeFunction<Int32 Function(Pointer<Void>, Pointer<Utf16>, Uint32, Pointer<Uint32>)>>()
        .asFunction<int Function(Pointer<Void>, Pointer<Utf16>, int, Pointer<Uint32>)>();
    final wait = (table + 32).value
        .cast<NativeFunction<Int32 Function(Pointer<Void>, Uint32)>>()
        .asFunction<int Function(Pointer<Void>, int)>();
    if (muted) {
      (table + 30).value
          .cast<NativeFunction<Int32 Function(Pointer<Void>, Uint16)>>()
          .asFunction<int Function(Pointer<Void>, int)>()(it.cast(), 0);
    }
    final asked = ReceivePort();
    var turn = 0;
    asked.listen((m) async {
      if (m == null) {
        turn++;
        speak(it.cast(), nullptr, 1 | 2, nullptr); // ends what is being read
        return;
      }
      final (n, text) = m as (int, String);
      final now = turn, words = text.toNativeUtf16();
      final no = speak(it.cast(), words, 1 | 16, nullptr);
      calloc.free(words);
      // 1: still reading.
      while (no == 0 && now == turn && wait(it.cast(), 30) == 1) {
        await Future<void>.delayed(Duration.zero);
      }
      news.send(n);
    });
    news.send(asked.sendPort);
  }
}

final class GUID extends Opaque {}
