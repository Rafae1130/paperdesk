/// Takes every mark straight to the user's other devices on the same network, in a few thousandths of a second.
///
/// The cloud stays what counts: marks go there as before, and the same rules merge them, so that it does not matter which way one
/// arrives first, or whether it does over the line at all. The cloud is also how the devices find each other: each has a small file there
/// that says how to reach it (a "note" below). Of two devices the one with the smaller ID calls.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/pdf_contents.dart';
import '../core/records.dart';
import '../core/remote.dart';
import '../core/store.dart';
import '../core/timings.dart';
import 'wire.dart';

enum LiveState { connected, connecting, away }

typedef LiveDevice = ({String id, String name, LiveState state});

/// [what] a device says of a mark that is being drawn there on an open paper; null once there is no line to it any more.
typedef DrawnNews = ({String device, String? docId, Map<String, Object?>? what});

/// What one device says to another in its note: an offer, or the answer to the offer with the same [call].
typedef _Word = ({String session, String call, String? offer, String? answer});

class _Note {
  _Note(Map<String, Object?> j)
    : device = j['device']! as String,
      name = j['name']! as String,
      session = j['session']! as String,
      at = j['at']! as int,
      reads = j['reads'] as int?,
      to = {
        for (final MapEntry(:key, :value) in (j['to']! as Map).cast<String, Map>().entries)
          key: (
            session: value['session'] as String,
            call: value['call'] as String,
            offer: value['offer'] as String?,
            answer: value['answer'] as String?,
          ),
      };

  /// [session] is new whenever the device starts to wait for the others anew. Nobody answers under an old one.
  final String device, name, session;
  final int at;

  /// What it understands of the marks in a PDF, as in its other files.
  final int? reads;
  final Map<String, _Word> to;
}

class _Peer {
  _Peer(this.session, this.call, this.wire);
  String session;
  final String call;
  final Wire wire;
  String? offer, answer;
  bool accepted = false, open = false, failed = false;

  /// It is open, but nothing comes from the other device at the moment.
  bool quiet = false;
  Timer? patience;
  Completer<void>? pong;

  /// When the pings were sent that have no answer yet. Each gets one, in the same order.
  final asked = Queue<double>();
  int pings = 0;

  /// Once this ping is answered, everything that was sent is there.
  int last = 0;
  Timer? next;
  final parts = StringBuffer();

  /// The papers of which it has told what marks it has, and whether it is being given the others.
  final wants = <String, Map<String, String>>{};
  bool given = false;
}

class LivePapers extends ChangeNotifier {
  LivePapers(
    this._store, {
    required this.wire,
    required this.name,
    required this.hurry,
    DateTime Function()? now,
    this.carryAfter = const Duration(seconds: 30),
  }) : _now = now ?? DateTime.now {
    _store.carrying.forEach(_store.sendCarried);
    for (final e in _store.kvWith(_prefix).entries) {
      if (_read(e.value) case final n?) _notes[n.device] = n;
    }
    _sub = _store.changes.listen((docId) {
      _named.remove(docId);
      _changed(docId);
    });
  }

  final Store _store;
  final Wire Function() wire;

  /// What the other devices call this one.
  final String name;

  /// How long the device that wrote a mark has to send it to the cloud before this one does.
  final Duration carryAfter;

  /// Asks to look into the cloud more often for a moment: an answer is expected.
  final void Function() hurry;
  final DateTime Function() _now;
  late final StreamSubscription<String> _sub;

  static const _prefix = 'live:', _fileKey = 'live_file';

  Remote? _remote;
  String? _session;
  final _notes = <String, _Note>{};
  final _peers = <String, _Peer>{};
  final _papers = <String>{};

  /// Sessions of others whose line broke.
  final _over = <String>{};
  bool _disposed = false;

  String get _me => _store.device;

  // For the user

  /// The user's other devices, the connected ones first.
  List<LiveDevice> get devices => [
    for (final n in _notes.values)
      if (_age(n) < const Duration(days: 30)) (id: n.device, name: n.name, state: _stateOf(n.device)),
  ]..sort((a, b) => a.state != b.state ? a.state.index - b.state.index : a.name.compareTo(b.name));

  int get connected => _peers.values.where((p) => p.open && !p.quiet).length;

  LiveState _stateOf(String device) => switch (_peers[device]) {
    _Peer(open: true, quiet: false) => LiveState.connected,
    _Peer(failed: false) => LiveState.connecting,
    _ => LiveState.away,
  };

  /// The user asked for it: whatever was tried before is tried again.
  void search() {
    for (final MapEntry(key: device, value: p) in _peers.entries.toList()) {
      p.open ? _check(device, p) : _drop(device, p);
    }
    _over.clear();
    _begin();
  }

  /// Someone may look for this device any moment, so the cloud should be asked often although nobody touches the screen.
  bool get awaited => _papers.isNotEmpty && _notes.values.any((n) => _age(n) < _recent);

  // From the app

  void begin(Remote remote) {
    _remote = remote;
    if (_papers.isNotEmpty) _begin();
  }

  /// A paper was opened on this device.
  void opened(String docId) {
    _papers.add(docId);
    // Once more if nobody was found before: the devices may be on the same network by now.
    final alone =
        _peers.values.every((p) => p.failed) &&
        (_notes.values.any((n) => _age(n) < _recent) || _notes.isNotEmpty && _passedOver);
    if (_session == null || alone) _begin();
    _peers.values.where((p) => p.open).forEach((p) => _sayWhatIsHere(p, docId));
  }

  void closed(String docId) => _papers.remove(docId);

  /// The app is in front again. A tablet cuts all lines of an app that is not, and the app may not have noticed yet.
  Future<void> woken() async {
    if (_session == null) return;
    final open = _peers.entries.where((e) => e.value.open).toList();
    if (open.isEmpty) return _notes.isEmpty ? null : _begin();
    await Future.wait([for (final e in open) _check(e.key, e.value, patience: _afterSleep)]);
  }

  /// Another device's note, or this one's own, as it is in the cloud now.
  void heard(List<int> bytes) {
    final text = utf8.decode(bytes, allowMalformed: true), n = _read(text);
    if (n == null || n.device == _me) return;
    _notes[n.device] = n;
    _store.setKv('$_prefix${n.device}', text);
    if (n.reads case final r?) _store.setReads(n.device, r);
    _meet(n.device).then((news) => news ? _publish() : null).ignore();
    _tell();
  }

  @override
  void dispose() {
    _disposed = true;
    _sub.cancel();
    _drawn.close();
    _later?.cancel();
    _retry?.cancel();
    for (final t in _carrying.values) {
      t.cancel();
    }
    for (final p in _peers.values) {
      p.patience?.cancel();
      p.next?.cancel();
      p.wire.close();
    }
    super.dispose();
  }

  // Finding each other

  /// How long after a device's last sign of life it may still be waiting.
  static const _recent = Duration(hours: 12);

  /// How old the note of a device may be that is answered although no paper is open here.
  static const _justNow = Duration(minutes: 10);
  static const _patience = Duration(seconds: 90);

  /// What was written while this device slept is sent again every three seconds, and an answer comes only after it.
  static const _afterSleep = Duration(milliseconds: 3200);

  static _Note? _read(String text) {
    try {
      final j = (jsonDecode(text) as Map).cast<String, Object?>();
      return j['v'] == 1 ? _Note(j) : null;
    } catch (_) {
      return null; // of a later version, or damaged: as if that device were not there
    }
  }

  Duration _age(_Note n) => _now().difference(DateTime.fromMillisecondsSinceEpoch(n.at));

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  DateTime? _begun;
  Timer? _later;

  /// Waits for the others under a new session, and calls those that this device is to call.
  void _begin() {
    if (_remote == null || _disposed) return;
    final wait = _begun == null ? Duration.zero : const Duration(seconds: 3) - _now().difference(_begun!);
    _later?.cancel();
    if (wait > Duration.zero) {
      _later = Timer(wait, _begin);
      return;
    }
    _begun = _now();
    _session = Store.newId();
    // Nobody can answer under the old one any more.
    for (final MapEntry(key: device, value: p) in _peers.entries.toList()) {
      if (!p.open) _drop(device, p);
    }
    // The offers go into the same note.
    Future.wait(_notes.keys.toList().map(_meet)).then((_) => _publish()).ignore();
  }

  /// Does what comes next between this device and that one. True if this device's note then has something new in it.
  Future<bool> _meet(String device) async {
    final note = _notes[device]!;
    if (_remote == null || _age(note) > _recent) return false;
    if (_session == null) {
      if (_age(note) < _justNow) _begin(); // comes back here
      return false;
    }
    final word = switch (note.to[_me]) {
      final w? when w.session == _session => w,
      _ => null,
    };
    // Unless it calls this very session: then it is there, whatever became of the line before.
    if (_over.contains(note.session) && word?.offer == null) return false;
    var p = _peers[device];
    if (_me.compareTo(device) < 0) {
      if (p != null && p.session == note.session) {
        if (word?.answer case final answer? when word!.call == p.call && !p.accepted) {
          p.accepted = true;
          await p.wire.accept(answer).catchError((Object _) => _fail(device, p!));
        }
        return false;
      }
      if (p != null && p.open) {
        // It began anew, perhaps because of a third device. The line between the two may be as good as ever, and belongs to the new session
        // then. Otherwise that is the one to call.
        final there = !p.quiet && await _answers(p);
        if (_peers[device] != p) return false;
        if (there) {
          p.session = note.session;
          return false;
        }
      }
      p = _start(device, note.session, Store.newId());
      try {
        p.offer = await p.wire.offer();
      } catch (e) {
        debugPrint('No offer: $e');
        _fail(device, p);
      }
    } else {
      if (word?.offer == null) {
        // It began anew and does not know a line any more that looks open here?
        if (p != null && p.open && p.session != note.session) {
          p.quiet ? _anew(device, p) : unawaited(_check(device, p, now: note.session));
        }
        return _passedOver;
      }
      if (word!.call == p?.call) return false;
      p = _start(device, note.session, word.call);
      try {
        p.answer = await p.wire.answer(word.offer!);
      } catch (e) {
        debugPrint('No answer: $e');
        _fail(device, p);
      }
    }
    return _peers[device] == p && !p.failed;
  }

  _Peer _start(String device, String session, String call) {
    if (_peers[device] case final old?) _drop(device, old);
    final p = _peers[device] = _Peer(session, call, wire());
    p.wire
      ..onOpen = () {
        if (_peers[device] != p || p.open) return;
        p
          ..open = true
          ..patience?.cancel();
        for (final docId in _papers) {
          _sayWhatIsHere(p, docId);
        }
        _tell();
      }
      ..onText = ((t) => _take(device, p, t))
      ..onQuiet = ((quiet) {
        if (p.quiet == quiet) return;
        p.quiet = quiet;
        newcomers++;
        _tell();
      })
      ..onClosed = (() => p.open ? _lost(device, p) : _fail(device, p));
    p.patience = Timer(_patience, () => _fail(device, p));
    _tell();
    return p;
  }

  void _drop(String device, _Peer p) {
    p.patience?.cancel();
    p.next?.cancel();
    p.wire.close();
    if (p.open && !_disposed) _drawn.add((device: device, docId: null, what: null));
    p.open = false;
    if (p.pong case final c? when !c.isCompleted) c.complete();
    if (_peers[device] == p) _peers.remove(device);
    _tell();
  }

  /// It was not there any more, or is on another network. Tried again when that device begins anew, or this one does.
  void _fail(String device, _Peer p) {
    if (_peers[device] != p || p.open) return;
    p
      ..failed = true
      ..patience?.cancel()
      ..wire.close();
    _tell();
  }

  void _lost(String device, _Peer p) {
    if (_peers[device] != p) return;
    _over.add(p.session);
    _anew(device, p);
  }

  void _anew(String device, _Peer p) {
    if (_peers[device] != p) return;
    _drop(device, p);
    _begin();
  }

  Future<bool> _answers(_Peer p, [Duration patience = const Duration(milliseconds: 1500)]) async {
    final pong = p.pong ??= Completer<void>();
    p.last = p.pings + 1;
    _ping(p);
    // It comes after all that is on its way already.
    for (var before = -1; !pong.isCompleted && before != p.wire.moved;) {
      before = p.wire.moved;
      await pong.future.timeout(patience, onTimeout: () {});
    }
    final there = pong.isCompleted && p.open;
    if (p.pong == pong) p.pong = null;
    return there;
  }

  /// Whether the line is as good as it looks. The other device's session may be another one [now].
  Future<void> _check(
    String device,
    _Peer p, {
    String? now,
    Duration patience = const Duration(milliseconds: 1500),
  }) async {
    // If not, this device may have slept, and the other one still waits under the same session.
    if (!await _answers(p, patience)) return _anew(device, p);
    if (now != null) p.session = now;
  }

  // This device's own note

  DateTime? _published;

  /// The others may take this device's note for one of a device that is no longer there: it is from long ago.
  bool get _passedOver => _published == null || _now().difference(_published!) > const Duration(hours: 1);
  Future<void>? _writing;
  bool _again = false;
  Timer? _retry;
  int _failures = 0;

  Future<void> _publish() {
    _again = true;
    return _writing ??= _write().whenComplete(() => _writing = null);
  }

  Future<void> _write() async {
    await null; // whoever asks for it in the same moment is in it
    while (_again && !_disposed) {
      _again = false;
      _retry?.cancel();
      final note = {
        'v': 1,
        'device': _me,
        'name': name,
        'session': _session,
        'reads': PdfContents.reads,
        'at': _now().millisecondsSinceEpoch,
        'to': {
          for (final MapEntry(key: device, value: p) in _peers.entries)
            if (!p.open && !p.failed && (p.offer ?? p.answer) != null)
              device: {'session': p.session, 'call': p.call, 'offer': ?p.offer, 'answer': ?p.answer},
        },
      };
      try {
        await _save(utf8.encode(jsonEncode(note)));
        _failures = 0;
        _published = _now();
      } catch (e) {
        // Without the cloud there is nobody to find.
        if (!_disposed) _retry = Timer(Duration(seconds: 5 << _failures.clamp(0, 6)), () => _publish().ignore());
        _failures++;
        return;
      }
      if (!_disposed && _notes.values.any((n) => _age(n) < _recent)) hurry();
    }
  }

  Future<void> _save(List<int> bytes) async {
    final remote = _remote!;
    for (var attempt = 0; ; attempt++) {
      if (_store.kv(_fileKey) == null) _store.setKv(_fileKey, await remote.reserveId());
      final id = _store.kv(_fileKey)!, made = _store.kv('${_fileKey}_made') == id;
      try {
        if (made) {
          await remote.updateNotes(id, bytes);
        } else {
          try {
            await remote.createLive(id, _me, bytes);
          } on RemoteAlreadyExists {
            await remote.updateNotes(id, bytes);
          }
          _store.setKv('${_fileKey}_made', id);
        }
        return;
      } on RemoteNotFound {
        if (attempt > 0) rethrow;
        _store.dropKv(_fileKey); // somebody deleted it
      }
    }
  }

  // Over the line

  /// A line takes only short messages, so a long one goes in parts: "+" before all but the last, "." before that.
  static const _part = 12000;

  void _say(_Peer p, Map<String, Object?> message) {
    _sayText(p, jsonEncode(message));
    _follow(p, 10);
  }

  void _sayText(_Peer p, String text) {
    for (var from = 0, to = 0; to < text.length; from = to) {
      to = math.min(from + _part, text.length);
      // An emoji is two units long, and half of one would arrive as something else.
      if (to < text.length && text.codeUnitAt(to - 1) & 0xFC00 == 0xD800) to--;
      p.wire.send('${to < text.length ? '+' : '.'}${text.substring(from, to)}');
    }
  }

  void _ping(_Peer p) {
    p.pings++;
    p.asked.add(Timings.now);
    _sayText(p, '{"t":"ping"}');
  }

  /// A lost message is sent again at once if others arrive after it, but only after 400 ms or more if it was the last one. So pings follow
  /// it after [wait] ms until one of them is answered, for about two seconds. Every further message does the same as a ping, and only puts
  /// them off.
  void _follow(_Peer p, int wait) {
    p.last = p.pings + 1;
    p.next?.cancel();
    void ask(int ms, int n) => p.next = Timer(Duration(milliseconds: ms), () {
      if (p.pings - p.asked.length >= p.last || p.asked.length >= 100 || p.quiet || !p.open) return;
      _ping(p);
      ask(n < 2 ? 10 : 20, n + 1);
    });
    ask(wait, 0);
  }

  void _take(String device, _Peer p, String text) {
    p.parts.write(text.substring(1));
    if (text.startsWith('+')) return;
    final whole = '${p.parts}';
    p.parts.clear();
    try {
      final m = (jsonDecode(whole) as Map).cast<String, Object?>();
      switch (m['t']) {
        case 'ping':
          _sayText(p, '{"t":"pong"}');
        case 'pong':
          if (p.asked.isEmpty) return;
          final sent = p.asked.removeFirst(), answered = p.pings - p.asked.length;
          if (p.pong case final c?) {
            if (answered >= p.last && !c.isCompleted) c.complete();
          } else if (answered == p.last) {
            Timings.trip(Timings.now - sent);
          }
        case 'have':
          newcomers++;
          p.wants[m['paper']! as String] = (m['marks']! as Map).cast();
          if (!p.given) _giveWanted(p).ignore();
        case 'marks':
          final d = _store.docByRemote(m['paper']! as String);
          if (d == null) return; // it has not heard of this paper yet; the cloud will tell
          final recs = [for (final r in m['marks']! as List) Rec.fromJson((r as Map).cast())];
          Timings.busy(
            'taking in marks of another device',
            () => _store.mergeLive(d.id, [...recs.where((r) => !Meta.isMeta(r.id))]),
          );
          _carrying[d.id]?.cancel();
          _carrying[d.id] = Timer(carryAfter, () => _store.sendCarried(d.id));
        case 'ink':
          for (final docId in _papers) {
            if (_nameOf(docId) == m['paper']) _drawn.add((device: device, docId: docId, what: m));
          }
      }
    } catch (e) {
      debugPrint('Not understood over the line: $e');
    }
  }

  final _carrying = <String, Timer>{};
  final _sent = <String, int>{};

  /// What the cloud, and so every device, calls the papers. Kept, because what is being drawn asks for it again and again.
  final _named = <String, String?>{};
  String? _nameOf(String docId) => _named[docId] ??= _store.doc(docId)?.remoteId;

  // Marks that are still being drawn (drawn_now.dart). Nothing of them is kept here.

  final _drawn = StreamController<DrawnNews>.broadcast(sync: true);

  /// Of the papers that are open here.
  Stream<DrawnNews> get drawn => _drawn.stream;

  /// Goes up when a device may have missed the beginning of what is being drawn here.
  int newcomers = 0;

  /// Tells the others about a mark that is being drawn here. What was written to the paper before that goes first.
  void draw(String docId, Map<String, Object?> what) {
    _changed(docId);
    final paper = _nameOf(docId);
    if (paper == null) return;
    final text = jsonEncode({'t': 'ink', 'paper': paper, ...what});
    for (final p in _peers.values) {
      if (!p.open || p.quiet) continue;
      _sayText(p, text);
      // While the pen moves, the next of these comes earlier than that.
      _follow(p, 40);
    }
  }

  /// Something was written to the paper [docId]. What the user did here goes to the others; what came from one of them does not.
  void _changed(String docId) {
    final now = _store.revision(docId), before = _sent[docId] ?? 0;
    if (now == before) return;
    _sent[docId] = now;
    final open = _peers.values.where((p) => p.open).toList();
    if (open.isEmpty) return;
    final paper = _nameOf(docId);
    if (paper == null) return;
    final mine = [
      for (final id in _store.writtenSince(docId, before))
        if (_store.rec(docId, id) case final r? when r.author == _me) r,
    ];
    for (final p in open) {
      _give(p, paper, mine);
    }
  }

  void _give(_Peer p, String paper, List<Rec> recs) {
    if (recs.isNotEmpty) {
      _say(p, {
        't': 'marks',
        'paper': paper,
        'marks': [for (final r in recs) r.toJson()],
      });
    }
  }

  /// For what was written while there was no line.
  void _sayWhatIsHere(_Peer p, String docId) {
    if (_store.doc(docId)?.remoteId case final paper?) {
      _say(p, {
        't': 'have',
        'paper': paper,
        'marks': {for (final r in _store.markClocks(docId)) r.id: r.clock},
      });
    }
  }

  /// One paper after the other, also if it is asked for again meanwhile.
  Future<void> _giveWanted(_Peer p) async {
    p.given = true;
    try {
      while (p.wants.isNotEmpty && p.open) {
        final paper = p.wants.keys.first;
        await _giveMissing(p, paper, p.wants.remove(paper)!);
      }
    } finally {
      p.given = false;
    }
  }

  /// In small portions, with room in between for the pen.
  Future<void> _giveMissing(_Peer p, String paper, Map<String, String> there) async {
    final d = _store.docByRemote(paper);
    if (d == null) return;
    final ids = [
      for (final r in _store.markClocks(d.id))
        if ((there[r.id] ?? '').compareTo(r.clock) < 0) r.id,
      // Of a note also an older version: its words may not be known there.
      for (final r in _store.wordClocks(d.id))
        if (there[r.id] case final other? when other.compareTo(r.clock) > 0) r.id,
    ];
    const portion = 40;
    for (var i = 0; i < ids.length && p.open; i += portion) {
      _give(p, paper, [for (final id in ids.skip(i).take(portion)) ?_store.rec(d.id, id)]);
      await p.wire.room();
      await Future<void>.delayed(Duration.zero);
    }
  }
}
