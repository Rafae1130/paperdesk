/// What went wrong on this device: crashes, errors and lags, for the user to look at and to hand on. It is kept on this device and sent
/// nowhere. Nothing of the user can get into it: what the app was doing is one of the phrases below, and of an error only its kind and its
/// place in the program are kept (see [harmless]).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../platform/watch.dart';

/// What the app does, or did last.
enum Doing {
  starts('started'),
  comesBack('came back to the front'),
  opensPaper('opened a paper'),
  closesPaper('closed a paper'),
  scrolls('scrolled or zoomed'),
  marks('marked or wrote on a page'),
  opensChat('opened the chat'),
  closesChat('closed the chat'),
  movesChat('moved the chat or changed its size'),
  opensList('opened the list of marks'),
  closesList('closed the list of marks'),
  types('typed a question'),
  asks('sent a question'),
  answers('got an answer'),
  listens('listened'),
  reads('read an answer aloud'),
  themes('changed the theme'),
  syncs('synced'),
  sends('wrote marks into a PDF in Drive');

  const Doing(this.did);
  final String did;
}

enum ProblemKind { crash, error, still, jerk }

/// One entry, or [times] of the same right after each other.
class Problem {
  Problem(this.kind, this.at, this.build, this.before, {this.what = '', this.ms = 0, this.late = 0, this.all = 0});

  final ProblemKind kind;
  DateTime at;

  /// Which version of the app it was.
  final String build;

  /// What the app did last, and how many seconds earlier, the latest first.
  final List<(Doing, double)> before;

  /// Of an error: its kind, and where in the program.
  final String what;

  /// How long it stood still, or the longest time between two pictures; and how many of them came too late.
  int ms;
  final int late, all;
  int times = 1;

  String get title => switch (kind) {
    ProblemKind.crash => 'Paperdesk was ended while it was in use',
    ProblemKind.error => what.split('\n').first,
    ProblemKind.still => 'Stood still for ${_seconds(ms)}',
    ProblemKind.jerk => 'Not smooth: ${_seconds(ms)} for one picture, $late of $all too late',
  };

  static String _seconds(int ms) => '${(ms / 1000).toStringAsFixed(ms < 1000 ? 2 : 1)} s';

  /// "closed the chat, got an answer"
  String get did => [for (final (d, _) in before.take(3)) d.did].join(', ');

  String get line => [
    '${at.toIso8601String().substring(0, 19).replaceFirst('T', ' ')}  $title${times > 1 ? ' ($times times)' : ''}',
    if (before.isNotEmpty)
      '  before: ${[for (final (d, s) in before) '${d.did} ${s.toStringAsFixed(1)} s'].join(', ')}',
    if (kind == ProblemKind.error)
      for (final l in what.split('\n').skip(1)) '  $l',
    '  version $build',
  ].join('\n');

  Map<String, Object> toJson() => {
    'k': kind.name,
    't': at.millisecondsSinceEpoch,
    'b': build,
    'd': [
      for (final (d, s) in before) [d.name, s],
    ],
    if (what.isNotEmpty) 'w': what,
    if (ms > 0) 'm': ms,
    if (all > 0) 'l': [late, all],
    if (times > 1) 'n': times,
  };

  static Problem? from(Object? json) {
    if (json case {'k': final String k, 't': final int t, 'b': final String b, 'd': final List<Object?> d}) {
      final kind = ProblemKind.values.asNameMap()[k];
      if (kind == null) return null;
      final l = json['l'];
      return Problem(
        kind,
        DateTime.fromMillisecondsSinceEpoch(t),
        b,
        steps(d),
        what: json['w'] as String? ?? '',
        ms: json['m'] as int? ?? 0,
        late: l is List ? l[0] as int : 0,
        all: l is List ? l[1] as int : 0,
      )..times = json['n'] as int? ?? 1;
    }
    return null;
  }

  static List<(Doing, double)> steps(List<Object?> json) => [
    for (final s in json)
      if (s case [final String name, final num seconds])
        if (Doing.values.asNameMap()[name] case final d?) (d, seconds.toDouble()),
  ];
}

/// Of an error's [text] only what can hold nothing of the user: a text may name a file, or quote what could not be read. Otherwise [type].
String harmless(String type, String text) {
  final line = text.split('\n').first.trim();
  for (final known in const [
    'Null check operator used on a null value',
    'Concurrent modification during iteration',
    'Out of memory',
    'Out of Memory',
    'Stack Overflow',
    'Maximum call stack size exceeded',
    'ResizeObserver loop',
    'Bad state: No element',
    'Bad state: Too many elements',
    'Bad state: Future already completed',
    'Bad state: Stream has already been listened to',
    'Bad state: Cannot add event after closing',
    'Bad state: Cannot add new events after calling close',
    'Bad state: The paper was closed',
    'Bad state: Not on the page',
    'Bad state: Not drawn',
    'Bad state: No pages',
    'Bad state: This PDF is no longer on this device',
    'Load failed',
    'Failed to fetch',
  ]) {
    if (line.contains(known)) return known;
  }
  // Numbers, and names of the program itself.
  for (final known in [
    RegExp(r"type '[\w<>?:., ]+' is not a subtype of type '[\w<>?:., ]+'"),
    RegExp(r'RangeError[\w ()]*: [A-Za-z ]+(?:: [\w .,:\[\]-]*\d+)?'),
    RegExp(r"^(?:Uncaught )?TypeError: [\w .$()\[\]']{1,90}$"),
    RegExp(r"NoSuchMethodError: [\w ]+: '[\w.=<>\[\]-]+'"),
  ]) {
    final found = known.firstMatch(line)?[0];
    if (found != null && !RegExp(r'\.pdf|@', caseSensitive: false).hasMatch(found)) return found;
  }
  return RegExp(r'^[A-Za-z_]\w*$').hasMatch(type) ? type : 'Error of another kind';
}

/// Where in the program: files of the app and lines, nothing of the computer that it runs on.
List<String> places(String? trace) => [
  for (final m in RegExp(
    r'((?:package:[\w/]+/)?[\w.-]+\.(?:dart\.js|m?js|dart)):(\d+)(?::(\d+))?',
  ).allMatches(trace ?? '').take(8))
    '${m[1]}:${m[2]}${m[3] == null ? '' : ':${m[3]}'}',
];

/// The app has one, as the places that tell it something are everywhere. Until [begin] it only remembers.
final problems = ProblemLog();

class ProblemLog extends ChangeNotifier {
  ProblemLog({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  final DateTime Function() _clock;

  static const build = String.fromEnvironment('BUILD', defaultValue: 'unknown'), _most = 150;

  /// The latest last.
  final all = <Problem>[];

  void Function(String saved)? _save;
  Timer? _later, _first, _beat;
  final _steps = <(Doing, DateTime)>[];

  /// [saved]: what was kept by [save] before.
  void begin({String? saved, required void Function(String saved) save}) {
    final earlier = <Problem>[];
    try {
      earlier.addAll((jsonDecode(saved ?? '[]') as List).map(Problem.from).nonNulls);
    } catch (_) {
      // It is only a log.
    }
    all.insertAll(0, earlier);
    _save = save;
    // It is taken away when the app is closed or goes to the back. Still there: the app was ended, by a crash or by the system.
    if (readMark() case final mark?) {
      try {
        if (jsonDecode(mark) case {'t': final int t, 'b': final String b, 'd': final List<Object?> d}) {
          _add(Problem(ProblemKind.crash, DateTime.fromMillisecondsSinceEpoch(t), b, Problem.steps(d)));
        }
      } catch (_) {
        // Not one of ours.
      }
    }
    if (all.isNotEmpty && all.length > earlier.length) _keep();
    doing(Doing.starts);
    // Something is always being loaded at first.
    _first = Timer(const Duration(seconds: 4), _follow);
  }

  /// The app is in front, or not: then nothing is watched, as a system lets such an app stand still.
  void shown(bool now) {
    if (_save == null) return;
    _first?.cancel();
    if (now) {
      doing(Doing.comesBack);
      _follow();
      return;
    }
    _beat?.cancel();
    _beat = null;
    setMark(null);
    if (_later?.isActive ?? false) _write();
  }

  void doing(Doing what) {
    final now = _clock();
    if (_steps.lastOrNull?.$1 == what) {
      _steps.last = (what, now);
      return;
    }
    _steps
      ..removeWhere((s) => s.$1 == what)
      ..add((what, now));
    if (_steps.length > 6) _steps.removeAt(0);
    if (_save != null && (_beat != null || (_first?.isActive ?? what == Doing.starts))) _mark(now);
  }

  void _mark(DateTime now) => setMark(
    jsonEncode({
      't': now.millisecondsSinceEpoch,
      'b': build,
      'd': [
        for (final (d, s) in _before(now)) [d.name, s],
      ],
    }),
  );

  List<(Doing, double)> _before(DateTime now) => [
    for (final (d, at) in _steps.reversed) (d, (now.difference(at).inMilliseconds / 100).round() / 10),
  ];

  // Errors

  void error(Object e, [StackTrace? trace]) => errorText('${e.runtimeType}', '$e', '$trace');

  void errorText(String type, String text, String? trace) {
    final where = places(trace);
    _new(ProblemKind.error, what: [harmless(type, text), if (where.isNotEmpty) where.join(' ')].join('\n'));
  }

  // Lags

  static const _every = Duration(milliseconds: 250);

  /// Longer than that the device slept.
  static const _asleep = Duration(minutes: 1);

  /// The app answers nothing while this timer does not come.
  void _follow() {
    _beat?.cancel();
    final since = Stopwatch()..start();
    _beat = Timer.periodic(_every, (_) {
      final late = since.elapsed - _every;
      since.reset();
      if (late.inMilliseconds >= 500 && late < _asleep) stoodStill(late.inMilliseconds);
    });
  }

  @visibleForTesting
  void stoodStill(int ms) => _new(ProblemKind.still, ms: ms);

  /// Something begins to move for [time]: whether it does so smoothly.
  void watch(Doing what, Duration time) {
    doing(what);
    if (_beat == null) return;
    final stop = pictures(moved);
    Timer(time, stop);
  }

  /// The milliseconds between the pictures of something that moved.
  @visibleForTesting
  void moved(List<double> pictures) {
    if (pictures.isEmpty) return;
    final late = pictures.where((p) => p > 50).length, longest = pictures.reduce((a, b) => a > b ? a : b);
    if (longest < 120 && late < 5) return;
    _new(ProblemKind.jerk, ms: longest.round(), late: late, all: pictures.length);
  }

  void _new(ProblemKind kind, {String what = '', int ms = 0, int late = 0, int all = 0}) {
    final now = _clock(), last = this.all.lastOrNull;
    // The same over and over.
    if (last != null && last.kind == kind && last.what == what && what.isNotEmpty && last.build == build) {
      last
        ..times += 1
        ..at = now;
      return _keep();
    }
    _add(Problem(kind, now, build, _before(now), what: what, ms: ms, late: late, all: all));
    _keep();
  }

  void _add(Problem p) {
    all.add(p);
    if (all.length > _most) all.removeRange(0, all.length - _most);
  }

  // Not at once: that would be work in the middle of a lag.
  void _keep() {
    notifyListeners();
    if (!(_later?.isActive ?? false)) _later = Timer(const Duration(seconds: 2), _write);
  }

  void _write() {
    _later?.cancel();
    _save?.call(jsonEncode([for (final p in all) p.toJson()]));
  }

  void clear() {
    all.clear();
    notifyListeners();
    _write();
  }

  /// To hand on.
  String get text => ['Paperdesk on ${system()}, version $build', for (final p in all.reversed) p.line].join('\n');

  void end() {
    shown(false);
    _save = null;
  }
}
