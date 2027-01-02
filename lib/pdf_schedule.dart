import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'core/drive_pdf.dart';
import 'core/problem_log.dart';
import 'core/remote.dart';
import 'core/store.dart';
import 'sync_schedule.dart';

/// Where a paper stands, for the sign in front of it.
enum PaperSign {
  /// Drive has confirmed the marks, and the PDF there has them.
  done,

  /// Something still has to be sent.
  waiting,
  sending,

  /// The same, and nothing can be sent now.
  offline,
  signedOut,
  off,

  /// The marks are in Drive, but not in the PDF, and will not get there by themselves.
  stopped,

  /// The marks are in Drive; the PDF has to wait until another device has a newer version of the app.
  otherDevice,
  gone,
}

/// Decides when the PDFs in Drive are brought up to date: shortly after a paper is closed, or once it has been left alone for a while, and
/// later if that was not possible. In the background, one at a time, beside the syncing of marks.
class PdfSchedule extends ChangeNotifier {
  PdfSchedule(this._store, this._sync, {this.idle = const Duration(minutes: 1)}) {
    _store.changes.listen((id) {
      // Only marks put it off. Who reads on for an hour, which also changes the page last read, should not have to wait so long.
      final marks = _store.revision(id);
      if (_due.containsKey(id) && _marks[id] == marks) return;
      _marks[id] = marks;
      _plan(id, idle);
    });
    _sync.state.addListener(_synced);
  }

  final Store _store;
  final SyncSchedule _sync;

  /// How long a paper must be left alone.
  final Duration idle;
  Duration get _soon => idle < const Duration(seconds: 2) ? idle : const Duration(seconds: 2);

  /// Marks from another device are that one's to write. If it does not, because it was switched off, this one does.
  Duration get _others => idle * 4;

  /// A device that was not used for so long is no longer waited for. If it comes back, it updates itself when it starts (browser), or shows
  /// the marks twice until it is updated. It cannot damage anything: only versions that know how to write PDFs do so.
  static const forgotten = Duration(days: 30);

  DrivePdfs? _pdfs;
  final _due = <String, DateTime>{};
  final _marks = <String, int>{};
  final _failures = <String, int>{};
  Timer? _next;
  String? _writing;
  final _open = <String>{};
  bool _closed = false, _looked = false;

  /// Nothing waits or counts time before Drive is connected.
  void begin(DrivePdfs pdfs) {
    _pdfs = pdfs;
    _arm();
  }

  bool isOpen(String docId) => _open.contains(docId);
  void opened(String docId) => _open.add(docId);
  void closed(String docId) {
    _open.remove(docId);
    _plan(docId, _soon, sooner: true);
  }

  /// The app goes out of sight: a tablet may soon end it.
  void hidden() {
    for (final id in _due.keys.toList()) {
      _plan(id, Duration.zero, sooner: true);
    }
  }

  void tryNow(String docId) {
    PdfNote.of(_store, docId)
      ..stop = null
      ..save(_store, docId);
    _failures.remove(docId);
    _plan(docId, Duration.zero, sooner: true);
    notifyListeners();
  }

  /// Only notes the time, because this happens at every stroke.
  void _plan(String docId, Duration wait, {bool sooner = false}) {
    if (_closed) return;
    final at = DateTime.now().add(wait), before = _due[docId];
    if (sooner && before != null && before.isBefore(at)) return;
    _due[docId] = at;
    if (_next == null || at.isBefore(_nextAt)) _arm();
  }

  DateTime _nextAt = DateTime(0);
  void _arm() {
    _next?.cancel();
    _next = null;
    if (_due.isEmpty || _closed || _pdfs == null || _writing != null) return;
    _nextAt = _due.values.reduce((a, b) => a.isBefore(b) ? a : b);
    final wait = _nextAt.difference(DateTime.now());
    _next = Timer(wait.isNegative ? Duration.zero : wait, _turn);
  }

  SyncState _was = SyncState.off;
  void _synced() {
    final now = _sync.state.value, before = _was;
    _was = now;
    if (now == before) return;
    // Every few seconds it asks Drive and is done again. That changes no sign.
    const well = {SyncState.idle, SyncState.syncing, SyncState.problem};
    if (!well.contains(now) || !well.contains(before)) notifyListeners();
    if (now != SyncState.idle) return;
    if (_oldDevices?.isNotEmpty ?? false) {
      _oldDevices = null;
      if (oldDevices.isEmpty) {
        unawaited(_lookThrough());
        notifyListeners();
      }
    }
    if (!_looked) {
      // What was left over when the app ended the last time.
      _looked = true;
      unawaited(_lookThrough());
    }
    // Connected again.
    for (final id in _failures.keys.toList()) {
      _plan(id, _soon, sooner: true);
    }
  }

  Future<void> _lookThrough() async {
    for (final d in _store.docs()) {
      if (_closed) return;
      if (_wants(d)) _plan(d.id, _soon, sooner: true);
      await Future<void>.delayed(Duration.zero);
    }
  }

  bool _wants(Doc d) =>
      d.uploaded &&
      d.state != DocState.gone &&
      !d.deleted &&
      !d.remoteTrashed &&
      (DrivePdfs.stand(_store, d).$1 == PdfStand.toWrite || PdfNote.of(_store, d.id).unchecked != null);

  Future<void> _turn() async {
    _next = null;
    final now = DateTime.now(), id = _due.entries.where((e) => !e.value.isAfter(now)).firstOrNull?.key;
    if (id == null) return _arm();
    _due.remove(id);
    final d = _store.doc(id);
    _oldDevices = null;
    if (d == null || !_wants(d) || d.state == DocState.synced && oldDevices.isNotEmpty && _hasMarks(id)) return _arm();
    if (_sync.state.value case SyncState.off || SyncState.signedOut || SyncState.offline) {
      _failures[id] ??= 0; // [_synced] plans it again
      return _arm();
    }
    if (!_isMine(id)) {
      // The clock of the other device may be ahead: then it is waited for once.
      final since = now.difference(_newestMark(id));
      if (since.isNegative ? _ahead.add(id) : since < _others) {
        _plan(id, since.isNegative ? _others : _others - since);
        return _arm();
      }
    }
    _ahead.remove(id);
    _writing = id;
    problems.doing(Doing.sends);
    notifyListeners();
    try {
      final more = await _pdfs!.write(id);
      _failures.remove(id);
      if (more && !_closed) _plan(id, idle);
    } on RemoteUnavailable catch (_) {
      _later(id);
    } catch (e, s) {
      problems.error(e, s);
      debugPrint('The PDF in Drive was not written: $e\n$s');
      _later(id);
    } finally {
      _writing = null;
    }
    if (_closed) return;
    notifyListeners();
    _arm();
  }

  /// Papers with marks from a device whose clock is ahead, that have waited for it.
  final _ahead = <String>{};

  void _later(String id) {
    if (_closed) return;
    final n = _failures[id] = (_failures[id] ?? 0) + 1;
    _plan(id, Duration(seconds: 5 << n.clamp(0, 6)));
  }

  bool _hasMarks(String id) => DrivePdfs.digest(_store, id).isNotEmpty;

  /// Whether the newest mark was made on this device.
  bool _isMine(String id) {
    final clocks = _store.markClocks(id).map((m) => m.clock);
    return clocks.isEmpty || clocks.reduce((a, b) => a.compareTo(b) > 0 ? a : b).endsWith('-${_store.device}');
  }

  DateTime _newestMark(String id) => DateTime.fromMillisecondsSinceEpoch(
    _store.markClocks(id).map((m) => int.parse(m.clock.substring(0, 13))).fold(0, (a, b) => a > b ? a : b),
  );

  // Devices with a version from before there were marks in PDFs. They would draw every mark a second time.

  List<DateTime>? _oldDevices;

  /// When each of them was last used.
  List<DateTime> get oldDevices => _oldDevices ??= _findOld();

  static const _leftOutKey = 'left_out_devices';
  Set<String> get _leftOut => (jsonDecode(_store.kv(_leftOutKey) ?? '[]') as List).cast<String>().toSet();

  Map<String, int> _old() {
    final cannot = [
      for (final MapEntry(:key, :value) in _store.devices().entries)
        if (value < 1) key,
    ];
    if (cannot.isEmpty) return const {};
    final seen = _store.lastSeen(), out = _leftOut;
    return {
      for (final id in cannot)
        if (!out.contains(id) && _store.now - (seen[id] ?? 0) < forgotten.inMilliseconds) id: seen[id]!,
    };
  }

  List<DateTime> _findOld() => [for (final t in _old().values) DateTime.fromMillisecondsSinceEpoch(t)]..sort();

  /// The user does not want to wait for these.
  void leaveOut() {
    _store.setKv(_leftOutKey, jsonEncode([..._leftOut, ..._old().keys]));
    _oldDevices = null;
    unawaited(_lookThrough());
    notifyListeners();
  }

  // The sign

  PaperSign sign(Doc d) {
    if (d.state == DocState.gone) return PaperSign.gone;
    final state = _sync.state.value;
    final (stand, _) = d.remoteTrashed ? (PdfStand.upToDate, null) : DrivePdfs.stand(_store, d);
    final sent = d.state == DocState.synced;
    if (sent && stand == PdfStand.upToDate && d.remoteId != null) {
      return state == SyncState.off ? PaperSign.off : PaperSign.done;
    }
    if (state == SyncState.off) return PaperSign.off;
    if (state == SyncState.signedOut) return PaperSign.signedOut;
    if (sent && stand == PdfStand.stopped) return PaperSign.stopped;
    if (state == SyncState.offline) return PaperSign.offline;
    if (sent && _hasMarks(d.id) && oldDevices.isNotEmpty) return PaperSign.otherDevice;
    return _writing == d.id ? PaperSign.sending : PaperSign.waiting;
  }

  void close() {
    _closed = true;
    _next?.cancel();
    _sync.state.removeListener(_synced);
  }
}
