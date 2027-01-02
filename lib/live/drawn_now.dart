/// A mark travels to the user's other devices while it is still being drawn, so that it grows there along with the pen. Nothing of this is
/// kept: the mark itself follows once it is saved, under the same ID, and takes the place of what was shown until then.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/annotation.dart';
import '../core/ink_path.dart';
import '../core/timings.dart';
import 'live_papers.dart';

/// Where a line lies at the moment: the page, what tells this place on it from others, and how its points get there.
typedef Place = ({int page, Object at, Pt Function(Pt p) onPage});

/// Tells the other devices what is being drawn here. Costs nothing while none is there.
class DrawnHere {
  DrawnHere(this._live, this._docId);
  final LivePapers? _live;
  final String _docId;

  /// The first point goes right after the pen's own event, which has to put ink on this screen, and then no more than this often what is new.
  static const _step = Duration(milliseconds: 25);

  /// A pen that rests says so, or the others would take it for gone.
  static const _sign = Duration(seconds: 4);

  bool get _heard => (_live?.connected ?? 0) > 0;

  /// The mark that is being drawn, what there is to say of it now, and whether anything was said yet.
  String? _id;
  Map<String, Object?>? Function() _say = () => null;
  bool _told = false;

  Timer? _timer;
  bool _waits = false, _news = false;

  /// How many points of the line have been sent, and for which place and devices.
  int _sent = 0;
  (int, Object, int)? _for;

  /// More of a line: [line] is all of it so far, and [place] where it would be kept now, or null if nowhere.
  void line(String id, List<Pt> line, Place? Function() place, {required int colour, required double width}) =>
      _tell(id, () {
        final on = place();
        if (on == null) return null;
        // In another place all of it is another one, and a device that has just come has nothing yet.
        final now = (on.page, on.at, _live!.newcomers);
        if (now != _for) _sent = 0;
        _for = now;
        final from = _sent;
        _sent = line.length;
        return {
          'page': on.page,
          'c': colour,
          'w': width,
          'n': from,
          'p': [
            for (final p in line.skip(from).map(on.onPage)) ...[_tenth(p.x), _tenth(p.y)],
          ],
        };
      });

  static double _tenth(double v) => (v * 10).roundToDouble() / 10;

  /// What the highlighter marks [now], if anything.
  void highlight(String id, Highlight? Function() now) => _tell(id, () {
    final a = now();
    if (a == null) return null;
    return {
      'page': a.page,
      'c': a.color,
      'h': [for (final l in a.lines) l.toJson()],
    };
  });

  /// The marks that the eraser has touched so far.
  void erase(String id, Iterable<String> gone) => _tell(
    id,
    () => {
      'gone': [...gone],
    },
  );

  void _tell(String id, Map<String, Object?>? Function() say) {
    if (!_heard) return;
    if (id != _id) {
      _forget();
      _id = id;
    }
    _say = say;
    _news = true;
    if (!_waits) _wait(Duration.zero);
  }

  void _wait(Duration time) {
    _waits = true;
    _timer?.cancel();
    _timer = Timer(time, () {
      _waits = false;
      if (_news) return _send();
      _timer = Timer(_sign, _send);
    });
  }

  void _send() => Timings.busy('telling the other devices', () {
    _news = false;
    final what = _say();
    if (what != null) {
      _live!.draw(_docId, {'id': _id, ...what});
    } else if (_told) {
      _live!.draw(_docId, {'id': _id, 'off': true});
      _for = null; // should it come back, all of it is news
    }
    _told = what != null;
    _wait(_step);
  });

  void _forget() {
    _timer?.cancel();
    _timer = _id = _for = null;
    _waits = _news = _told = false;
  }

  /// The pen was lifted, and the mark is about to be saved.
  void end() {
    if (_news) _send();
    _forget();
  }

  /// The mark comes to nothing; or it is the eraser's, and what it took is deleted now.
  void off(String id) {
    if (id == _id) _forget();
    if (_heard) _live!.draw(_docId, {'id': id, 'off': true});
  }

  /// The paper is being closed, perhaps under the pen.
  void close() {
    if (_id case final id?) off(id);
  }
}

class _Drawing {
  _Drawing(this.device);
  final String device;
  int page = 0;

  /// The points that have come, and how many before them have not.
  final line = <Pt>[];
  int missing = 0;

  Annotation? mark;
  Set<String> gone = const {};
  Timer? patience;
}

/// What is being drawn in an open paper on the user's other devices right now.
class DrawnThere extends ChangeNotifier {
  final _all = <String, _Drawing>{};

  /// A device that says nothing for so long has lost its pen, or its line.
  static const _patience = Duration(seconds: 10);

  final _byPage = <int, List<Annotation>>{};

  /// The same list as before as long as nothing changed there.
  List<Annotation> onPage(int page) => _byPage[page] ?? const [];

  /// Marks that an eraser has touched: not to be shown, though they are still there. Another set after each change.
  Set<String> get gone => _gone;
  Set<String> _gone = const {};

  /// [what] as [DrawnHere] says it on [device].
  void take(String device, Map<String, Object?> what) {
    final id = what['id']! as String;
    if (what['off'] == true) return drop({id});
    final d = _all[id] ??= _Drawing(device), before = d.page;
    d.patience?.cancel();
    d.patience = Timer(_patience, () => drop({id}));
    if (what['gone'] case final List<Object?> ids) {
      if (ids.length == d.gone.length) return;
      d.gone = {...ids.cast()};
    } else {
      final page = what['page']! as int, colour = what['c']! as int;
      if (what['h'] case final List<Object?> lines) {
        d.mark = Highlight(id: id, page: page, color: colour, lines: [for (final l in lines) Box.fromJson(l)]);
      } else {
        final n = what['n']! as int, p = (what['p']! as List).cast<num>(), width = (what['w']! as num).toDouble();
        if (page != d.page || n < d.missing || n > d.missing + d.line.length) {
          // Its beginning is not known here. It is shown from there on; all of it comes with the mark.
          d.line.clear();
          d.missing = n;
        }
        d.line
          ..removeRange(n - d.missing, d.line.length)
          ..addAll([for (var i = 0; i + 1 < p.length; i += 2) (x: p[i].toDouble(), y: p[i + 1].toDouble())]);
        d.mark = d.line.isEmpty
            ? null
            : Ink(
                id: id,
                page: page,
                color: colour,
                width: width,
                strokes: [
                  steady([...d.line]),
                ],
              );
      }
      d.page = page;
    }
    _changed({before, d.page});
  }

  /// These are over, or the marks that they became are here.
  void drop(Iterable<String> ids) {
    final pages = {
      for (final id in ids)
        if (_all.remove(id) case final d?) (d..patience?.cancel()).page,
    };
    if (pages.isNotEmpty) _changed(pages);
  }

  /// There is no line to [device] any more.
  void dropAllOf(String device) => drop([
    for (final MapEntry(key: id, value: d) in _all.entries)
      if (d.device == device) id,
  ]);

  void _changed(Set<int> pages) {
    for (final page in pages) {
      final marks = [
        for (final d in _all.values)
          if (d.page == page) ?d.mark,
      ];
      marks.isEmpty ? _byPage.remove(page) : _byPage[page] = marks;
    }
    final gone = {for (final d in _all.values) ...d.gone};
    if (!setEquals(gone, _gone)) _gone = gone;
    notifyListeners();
  }

  @override
  void dispose() {
    for (final d in _all.values) {
      d.patience?.cancel();
    }
    _all.clear();
    super.dispose();
  }
}
