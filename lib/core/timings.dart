/// What the app is busy with, for the reader's timing display. Costs nothing while that is off, and is sent nowhere.
library;

typedef Task = ({double from, double to, String what});

abstract final class Timings {
  static bool on = false;

  static final _clock = Stopwatch()..start();

  /// In milliseconds.
  static double get now => _clock.elapsedMicroseconds / 1000;

  static const _kept = 500;
  static final _tasks = <Task>[];

  static T busy<T>(String what, T Function() task) {
    if (!on) return task();
    final from = now;
    try {
      return task();
    } finally {
      add(what, from, now);
    }
  }

  static void add(String what, double from, double to) {
    if (_tasks.length >= _kept) _tasks.removeRange(0, _kept ~/ 2);
    _tasks.add((from: from, to: to, what: what));
  }

  /// What took the most time between two moments, or null if nothing did that is known here.
  static ({String what, double ms})? during(double from, double to) {
    final sums = <String, double>{};
    for (final t in _tasks) {
      final shared = (t.to < to ? t.to : to) - (t.from > from ? t.from : from);
      if (shared > 0) sums[t.what] = (sums[t.what] ?? 0) + shared;
    }
    if (sums.isEmpty) return null;
    final most = sums.entries.reduce((a, b) => b.value > a.value ? b : a);
    return (what: most.key, ms: most.value);
  }
}
