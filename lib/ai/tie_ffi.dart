import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Makes Windows end the program [pid] when Paperdesk ends, also after a crash. Elsewhere the closed input has to do: the program stops
/// when nobody can write to it any more.
void endWithApp(int pid) {
  if (!Platform.isWindows) return;
  try {
    final system = DynamicLibrary.open('kernel32.dll');
    final open = system.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>(
      'OpenProcess',
    );
    final close = system.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
    final assign = system.lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
      'AssignProcessToJobObject',
    );
    const setQuota = 0x100, terminate = 1;
    final process = open(setQuota | terminate, 0, pid);
    if (process == 0) return;
    assign(_job ??= _makeJob(system), process);
    close(process);
  } catch (_) {
    // Then it ends with its input.
  }
}

/// Never closed by the app itself: that happens when it ends, and then everything in it ends too.
int? _job;

int _makeJob(DynamicLibrary system) {
  final create = system.lookupFunction<IntPtr Function(Pointer, Pointer), int Function(Pointer, Pointer)>(
    'CreateJobObjectW',
  );
  final set = system
      .lookupFunction<Int32 Function(IntPtr, Int32, Pointer, Uint32), int Function(int, int, Pointer, int)>(
        'SetInformationJobObject',
      );
  // JOBOBJECT_EXTENDED_LIMIT_INFORMATION; LimitFlags is at byte 16.
  const size = 144, extendedLimits = 9, killOnClose = 0x2000;
  final job = create(nullptr, nullptr), limits = calloc<Uint8>(size);
  (limits + 16).cast<Uint32>().value = killOnClose;
  set(job, extendedLimits, limits, size);
  calloc.free(limits);
  return job;
}
