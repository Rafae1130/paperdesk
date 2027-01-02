import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

/// What the user can do about it.
class MicTrouble implements Exception {
  const MicTrouble(this.why);
  final String why;
}

const _none = MicTrouble('This device has no microphone, or Paperdesk may not use it.');

/// The microphone of the device: 16000 values a second, in pieces of a tenth of a second.
abstract class Mic {
  factory Mic() => Platform.isWindows
      ? _WindowsMic()
      : Platform.isAndroid
      ? _AndroidMic()
      : _LinuxMic();

  static const rate = 16000, piece = 1600;

  Future<void> open(void Function(Float32List sound) heard, void Function() gone);
  void close();
}

/// For tests: a recorded question, and then silence.
class RecordedMic implements Mic {
  RecordedMic(this._file);
  final String _file;
  Timer? _next;

  @override
  Future<void> open(void Function(Float32List sound) heard, void Function() gone) async {
    final all = _floats(Int16List.sublistView((await File(_file).readAsBytes()).sublist(44)));
    var at = -Mic.rate * 2;
    _next = Timer.periodic(const Duration(milliseconds: 100), (_) {
      heard(Float32List.fromList([for (var i = at; i < at + Mic.piece; i++) i < 0 || i >= all.length ? 0 : all[i]]));
      at += Mic.piece;
    });
  }

  @override
  void close() => _next?.cancel();
}

Float32List _floats(Int16List from) => Float32List.fromList([for (final v in from) v / 32768]);

// Windows: waveIn of winmm.dll, which is there in every version and changes the rate by itself.

final class _Format extends Struct {
  @Uint16()
  external int kind, channels;
  @Uint32()
  external int rate, bytes;
  @Uint16()
  external int align, bits, more;
}

final class _Piece extends Struct {
  external Pointer<Int16> data;
  @Uint32()
  external int size, got;
  @IntPtr()
  external int user;
  @Uint32()
  external int flags, loops;
  external Pointer<Void> next;
  @IntPtr()
  external int reserved;
}

class _WindowsMic implements Mic {
  static final _dll = DynamicLibrary.open('winmm.dll');
  static final _open = _dll
      .lookupFunction<
        Uint32 Function(Pointer<IntPtr>, Uint32, Pointer<_Format>, IntPtr, IntPtr, Uint32),
        int Function(Pointer<IntPtr>, int, Pointer<_Format>, int, int, int)
      >('waveInOpen');
  static int Function(int, Pointer<_Piece>, int) _with(String name) => _dll
      .lookupFunction<Uint32 Function(IntPtr, Pointer<_Piece>, Uint32), int Function(int, Pointer<_Piece>, int)>(name);
  static int Function(int) _plain(String name) => _dll.lookupFunction<Uint32 Function(IntPtr), int Function(int)>(name);
  static final _prepare = _with('waveInPrepareHeader'), _add = _with('waveInAddBuffer');
  static final _unprepare = _with('waveInUnprepareHeader');
  static final _start = _plain('waveInStart'), _reset = _plain('waveInReset'), _close = _plain('waveInClose');

  static const _pieces = 10, _done = 1;
  int _mic = 0, _next = 0;
  Pointer<_Piece>? _all;
  Pointer<Int16>? _data;
  Timer? _look;

  @override
  Future<void> open(void Function(Float32List sound) heard, void Function() gone) async {
    final to = calloc<IntPtr>(), format = calloc<_Format>();
    format.ref
      ..kind = 1
      ..channels = 1
      ..rate = Mic.rate
      ..bytes = Mic.rate * 2
      ..align = 2
      ..bits = 16;
    final no = _open(to, 0xFFFFFFFF, format, 0, 0, 0);
    _mic = to.value;
    calloc
      ..free(to)
      ..free(format);
    if (no != 0) throw _none;
    final all = _all = calloc<_Piece>(_pieces), data = _data = calloc<Int16>(_pieces * Mic.piece);
    final size = sizeOf<_Piece>();
    for (var i = 0; i < _pieces; i++) {
      (all + i).ref
        ..data = data + i * Mic.piece
        ..size = Mic.piece * 2;
      _prepare(_mic, all + i, size);
      _add(_mic, all + i, size);
    }
    if (_start(_mic) != 0) {
      close();
      throw _none;
    }
    _look = Timer.periodic(const Duration(milliseconds: 30), (_) {
      while (_all != null && (all + _next).ref.flags & _done != 0) {
        final p = all + _next;
        final sound = _floats(p.ref.data.asTypedList(p.ref.got ~/ 2));
        // It was unplugged.
        if (_add(_mic, p, size) != 0) return gone();
        _next = (_next + 1) % _pieces;
        heard(sound);
      }
    });
  }

  @override
  void close() {
    _look?.cancel();
    final all = _all;
    if (all == null) return;
    _reset(_mic);
    for (var i = 0; i < _pieces; i++) {
      _unprepare(_mic, all + i, sizeOf<_Piece>());
    }
    _close(_mic);
    calloc
      ..free(all)
      ..free(_data!);
    _all = null;
  }
}

// Linux: the recorder that the system brings.

class _LinuxMic implements Mic {
  Process? _recorder;
  bool _closed = false;

  @override
  Future<void> open(void Function(Float32List sound) heard, void Function() gone) async {
    for (final (program, options) in const [
      ('parec', ['--rate=16000', '--channels=1', '--format=s16le', '--latency-msec=50']),
      ('arecord', ['-q', '-t', 'raw', '-f', 'S16_LE', '-r', '16000', '-c', '1']),
    ]) {
      final Process p;
      try {
        p = await Process.start(program, options);
      } on ProcessException {
        continue; // not installed
      }
      if (_closed) {
        p.kill();
        return;
      }
      _recorder = p;
      final first = Completer<bool>();
      var rest = Uint8List(0);
      p.stderr.listen((_) {});
      p.stdout.listen((b) {
        if (!first.isCompleted) first.complete(true);
        final all = Uint8List(rest.length + b.length)
          ..setAll(0, rest)
          ..setAll(rest.length, b);
        var at = 0;
        for (; at + Mic.piece * 2 <= all.length; at += Mic.piece * 2) {
          if (!_closed) heard(_floats(Int16List.sublistView(all.sublist(at, at + Mic.piece * 2))));
        }
        rest = all.sublist(at);
      });
      unawaited(
        p.exitCode.then((_) {
          if (!first.isCompleted) return first.complete(false);
          if (!_closed) gone();
        }),
      );
      if (await first.future.timeout(const Duration(seconds: 4), onTimeout: () => false)) return;
      p.kill();
      if (_closed) return;
    }
    throw _none;
  }

  @override
  void close() {
    _closed = true;
    _recorder?.kill();
  }
}

// Android: see Voice.kt.

const voiceChannel = MethodChannel('paperdesk/voice');

class _AndroidMic implements Mic {
  bool _closed = false;

  @override
  Future<void> open(void Function(Float32List sound) heard, void Function() gone) async {
    voiceChannel.setMethodCallHandler((call) async {
      if (_closed) return;
      call.method == 'sound' ? heard(call.arguments as Float32List) : gone();
    });
    try {
      await voiceChannel.invokeMethod<void>('listen');
    } on PlatformException catch (e) {
      throw e.code == 'denied'
          ? const MicTrouble(
              'Paperdesk may not use the microphone. Allow it in the settings of Android, then try again.',
            )
          : _none;
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    voiceChannel.invokeMethod<void>('deaf').ignore();
  }
}
