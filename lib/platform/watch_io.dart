import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Without the name of the device, which often is that of its user.
String system() => Platform.operatingSystem;

/// Where the mark is; there is none before the library is open, nor in tests.
String? markFile;

void markAt(String file) {
  markFile = file;
  if (!Platform.isWindows) return;
  // For the program around the app, which takes the mark away at the end: see flutter_window.cpp.
  using((a) {
    DynamicLibrary.open('kernel32.dll')
        .lookupFunction<Int32 Function(Pointer<Utf16>, Pointer<Utf16>), int Function(Pointer<Utf16>, Pointer<Utf16>)>(
          'SetEnvironmentVariableW',
        )('PAPERDESK_IN_USE'.toNativeUtf16(allocator: a), file.toNativeUtf16(allocator: a));
  });
}

/// There as long as the app is in use.
String? readMark() {
  final file = markFile == null ? null : File(markFile!);
  return file != null && file.existsSync() ? file.readAsStringSync() : null;
}

bool _writes = false;
(String?,)? _next;

void setMark(String? mark) {
  if (markFile == null) return;
  // The app may be gone in a moment.
  if (mark == null) {
    _next = null;
    try {
      File(markFile!).deleteSync();
    } catch (_) {
      // Not there.
    }
    if (_writes) _next = (null,);
    return;
  }
  _next = (mark,);
  if (!_writes) unawaited(_write());
}

Future<void> _write() async {
  _writes = true;
  while (_next != null) {
    final mark = _next!.$1, file = File(markFile!);
    _next = null;
    try {
      mark == null ? await file.delete() : await file.writeAsString(mark);
    } catch (_) {
      // It is only for the log.
    }
  }
  _writes = false;
}

/// Tells how long each picture took, once what it gives back is called.
VoidCallback pictures(void Function(List<double> ms) tell) {
  final all = <double>[];
  void add(List<FrameTiming> some) {
    for (final f in some) {
      all.add(math.max(f.buildDuration.inMicroseconds, f.rasterDuration.inMicroseconds) / 1000);
    }
  }

  SchedulerBinding.instance.addTimingsCallback(add);
  // They come once a second.
  return () => Timer(const Duration(milliseconds: 1200), () {
    SchedulerBinding.instance.removeTimingsCallback(add);
    tell(all);
  });
}

/// Errors that nothing in the app has caught.
void watchErrors(void Function(String type, String text, String? trace) tell) {
  final before = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (e, s) {
    tell('${e.runtimeType}', '$e', '$s');
    return before?.call(e, s) ?? false;
  };
}
