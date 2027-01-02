import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core/problem_log.dart';
import 'core/remote.dart';
import 'core/store.dart';
import 'core/sync_engine.dart';

enum SyncState { off, idle, syncing, offline, signedOut, problem }

/// Decides when to sync, and says how it went. Nothing else starts the engine: whoever wants a round asks here.
class SyncSchedule {
  SyncSchedule(this._store);

  final Store _store;
  SyncEngine? _engine;

  final state = ValueNotifier(SyncState.off);
  String? problem;

  /// When everything was last in line with the cloud.
  DateTime? last;

  Timer? _next;
  bool _running = false, _closed = false;
  int _failures = 0;
  DateTime _active = DateTime.now();

  static const _whileActive = Duration(seconds: 5);
  static const _whileIdle = Duration(minutes: 1);
  static const _pause = Duration(milliseconds: 700);
  static const _whileExpecting = Duration(seconds: 1);

  /// Starts; also after signing in again.
  void begin(SyncEngine engine) {
    _failures = 0;
    if (_engine == null) {
      _store.changes.listen((id) {
        // Changes that came from the cloud are not waiting, so they do not cause another round.
        if (_store.doc(id)?.pending ?? _store.folders.pending) soon();
      });
    }
    _engine = engine;
    atOnce();
  }

  /// Call on input: the cloud is asked for changes more often while the app is in use.
  void touched() {
    final wasIdle = _idle;
    _active = DateTime.now();
    if (wasIdle) now();
  }

  /// Whether another device may look for this one, which it can only hear from the cloud: then an open paper that nobody touches for a
  /// while counts as in use.
  bool Function() awaited = () => false;

  bool get _idle =>
      DateTime.now().difference(_active) > (awaited() ? const Duration(hours: 1) : const Duration(minutes: 3));

  DateTime? _expecting;

  /// Another device is about to answer through the cloud: for a moment it is asked every second.
  void hurry() {
    _expecting = DateTime.now().add(const Duration(seconds: 20));
    if (_engine != null && _failures == 0 && !_running) _plan(_whileExpecting);
  }

  /// Shortly after an edit, so a burst of edits goes up together.
  void soon() {
    // While offline, keep to the waiting time: trying at every pen stroke would not help.
    if (_engine == null || _failures > 0) return;
    // [now] calls this again once it is done. Going round again at once would send the paper's marks anew at every stroke, all the
    // time while someone writes, and each time that is work which the next stroke or swipe can feel.
    if (_running) return;
    _plan(_pause);
  }

  /// When the next round was first meant to begin.
  DateTime? _due;

  /// Syncing is work for the same thread that answers the pen and the finger. So it waits until both have rested for a moment, but not
  /// for ever: someone may write for an hour.
  void _plan(Duration d) {
    if (_closed) return;
    final from = DateTime.now(), at = from.add(d);
    if (_due == null || at.isBefore(_due!)) _due = at;
    final latest = _due!.add(const Duration(seconds: 10)), left = latest.difference(from);
    _next?.cancel();
    _next = Timer(d < left ? d : left, () {
      final time = DateTime.now(), rested = time.difference(_active);
      rested < _pause && time.isBefore(latest) ? _plan(_pause - rested) : now();
    });
  }

  /// For the "Sync now" button: whatever is going on, everything up to this moment is sent and fetched.
  Future<void> atOnce() async {
    if (!_running) return now();
    try {
      await _engine!.sync(); // makes the current run go round again
    } catch (_) {
      // That run may have been stuck on a connection that is long gone.
      return now();
    }
  }

  /// Before something is decided that another device may have decided already. Gives up soon, and does not try while offline.
  Future<void> look() async {
    if (_engine == null || _failures > 0) return;
    await atOnce().timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  /// One round, unless one is going on. Then plans the next.
  Future<void> now() async {
    if (_engine == null || _running || _closed) return;
    _running = true;
    _next?.cancel();
    _due = null;
    state.value = SyncState.syncing;
    problems.doing(Doing.syncs);
    problem = null;
    try {
      await _engine!.sync();
      _failures = 0;
      last = DateTime.now();
      state.value = problem == null ? SyncState.idle : SyncState.problem;
    } on RemoteSignedOut catch (e) {
      _failures++;
      problem = e.message;
      state.value = SyncState.signedOut;
    } on RemoteUnavailable catch (e) {
      _failures++;
      problem = e.message;
      state.value = SyncState.offline;
    } catch (e, s) {
      _failures++;
      problem = '$e';
      state.value = SyncState.problem;
      problems.error(e, s);
      debugPrint('Sync failed: $e\n$s');
    } finally {
      _running = false;
    }
    if (_closed) return;
    if (state.value == SyncState.signedOut) {
      _plan(_whileIdle);
    } else if (_failures > 0) {
      // In use: as often as when all is well, so that it catches up soon after the connection is back.
      _plan(_idle ? Duration(seconds: 2 << _failures.clamp(1, 6)) : _whileActive);
    } else if (problem == null && (_store.folders.pending || _store.allDocs().any((d) => d.canSend))) {
      soon();
    } else {
      _plan(
        _expecting?.isAfter(DateTime.now()) ?? false
            ? _whileExpecting
            : _idle
            ? _whileIdle
            : _whileActive,
      );
    }
  }

  void close() {
    _closed = true;
    _next?.cancel();
  }
}
