import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:web/web.dart' as web;

import '../../core/annotation.dart';
import '../reader_controller.dart';
import 'drawing.dart';
import 'hover_end.dart';
import 'mark_drag.dart';
import 'page_stack.dart';
import 'pinch.dart';
import 'timing_box.dart';

extension ExactPlace on web.MouseEvent {
  // Fractions of a pixel, which a pen reports, and a mouse on some screens. The usual names promise whole numbers.
  @JS('clientX')
  external double get exactX;
  @JS('clientY')
  external double get exactY;
}

/// Pen, fingers and mouse on the pages.
///
/// Fingers scroll; the browser does that by itself. The pen writes from the moment it touches the screen: it stops whatever
/// moves, and no time has to pass between the two.
class Hand {
  Hand(this.stack, this.reader, this.times, {required this.onTouched, required this.onPlace, required this.onEdit}) {
    void on(String event, void Function(web.PointerEvent e) f) => stack.scroller.addEventListener(
      event,
      ((web.PointerEvent e) {
        e.stopPropagation(); // the app itself must not take part
        f(e);
      }).toJS,
    );
    stack.scroller.addEventListener('pointerenter', hoverEnded.toJS);
    on('pointerdown', _down);
    on('pointermove', _move);
    on('pointerup', _up);
    on('pointercancel', _cancelled);
    void quiet(String event, bool Function() unwanted) => stack.scroller.addEventListener(
      event,
      ((web.Event e) {
        if (unwanted()) e.preventDefault();
      }).toJS,
    );
    quiet('contextmenu', () => marking);
    quiet('selectstart', () => marking || _drag.on);
    quiet('gesturestart', () => true); // Safari's own zoom
    hearWheel(stack.scroller);
    web.document.addEventListener('visibilitychange', _saveNow);
    stack.onScrolled = _scrolled;
    toolChanged();
  }

  final PageStack stack;
  final ReaderController reader;
  final TimingBox times;
  final void Function() onTouched;
  final void Function(Sheet sheet, Offset at, Annotation? there, bool Function(Annotation a) isLow) onPlace;
  final void Function(Annotation a) onEdit;

  late final _drawing = Drawing(stack, reader, onOver: toolChanged);
  late final _drag = MarkDrag(stack, reader);
  late final _pinch = Pinch(stack);

  /// Of the stroke that is being made, or for the next.
  Tool get _tool => _drawing.tool;
  bool get marking => _tool != Tool.browse;

  /// Call for a sheet that is new.
  void placeGrip(Sheet s) => _drag.placeGrip(s);

  late final JSExportedDartFunction _saveNow = ((web.Event _) {
    _settle(); // a stroke that stopped a glide may still be waiting
    _drawing.save();
  }).toJS;

  void close() {
    _settle();
    _glideOver?.cancel();
    _drawing.save();
    web.document.removeEventListener('visibilitychange', _saveNow);
  }

  // Touches as the browser scrolls with them

  bool? _asked;
  late final JSExportedDartFunction _touchStart = _onPages(_touched),
      _touchMove = _onPages(_touchMoved),
      _touchEnd = _onPages(_lifted);

  /// The bar of the tools also lies in the pages' area, and sees to its own touches.
  JSExportedDartFunction _onPages(void Function(web.TouchEvent e) f) => ((web.TouchEvent e) {
    if (stack.scroller.contains(e.target as web.Node?)) f(e);
  }).toJS;

  /// Call when the tool or the selected mark changes.
  void toolChanged() {
    stack.root.classList.toggle('paper-marking', marking);
    stack.wordsWanted = !marking;
    stack.ink.shown = _tool == Tool.pen;
    _drag.choose(_tool == Tool.browse && reader.selected is! Highlight ? reader.selected : null);
    // Where some touches must not scroll, the browser asks this program at the beginning of each one, and waits for the answer. So it
    // is only asked with the tools that draw: Safari has no other way to let a finger scroll and a pen not. With the others
    // nothing here makes it wait.
    //
    // It is asked by the whole area, not by what scrolls in it: the canvas for the stroke that is being drawn lies above that, and Edge
    // looks only at the topmost layer. That one would allow scrolling to all, the pen too, and nobody would be asked.
    final draws = _tool.draws;
    if (draws == _asked) return;
    _asked = draws;
    for (final (event, f) in [
      ('touchstart', _touchStart),
      ('touchmove', _touchMove),
      ('touchend', _touchEnd),
      ('touchcancel', _touchEnd),
    ]) {
      stack.root
        ..removeEventListener(event, f)
        ..addEventListener(event, f, web.AddEventListenerOptions(passive: !draws));
    }
  }

  void _keepStill(web.Event e) {
    if (_asked! && e.cancelable) e.preventDefault();
  }

  /// Fingers that may scroll and zoom, and those of a hand that rests on the screen while its pen writes.
  final _fingers = <int, Offset>{};
  final _resting = <int>{};

  /// The pen among the touches, on an iPad.
  int? _stylus;

  static bool _isPen(web.Touch t) => (t as JSObject)['touchType'].dartify() == 'stylus';

  static Iterable<web.Touch> _each(web.TouchList l) sync* {
    for (var i = 0; i < l.length; i++) {
      yield l.item(i)!;
    }
  }

  /// Some may have been lifted unheard: the browser tells it to the element on which the touch began, and that can be gone by then.
  void _forgetLifted(web.TouchEvent e) {
    final here = {for (final t in _each(e.touches)) t.identifier};
    final before = _fingers.length;
    _fingers.removeWhere((id, _) => !here.contains(id));
    _resting.removeWhere((id) => !here.contains(id));
    if (_stylus != null && !here.contains(_stylus)) {
      _stylus = null;
      if (_byTouch) _finish();
    }
    if (_pinch.on && _fingers.length != before) _pinch.begin(_fingers.values);
  }

  void _touched(web.TouchEvent e) {
    e.stopPropagation();
    _forgetLifted(e);
    var newFinger = false;
    for (final t in _each(e.changedTouches)) {
      if (_isPen(t)) {
        _stylus = t.identifier;
      } else if (_by == 'pen') {
        _resting.add(t.identifier);
      } else {
        _fingers[t.identifier] = _on(t.clientX, t.clientY);
        newFinger = true;
      }
    }
    if (_active != null || _drag.on || _stylus != null && _tool.draws) _keepStill(e);
    if (_active != null && !e.defaultPrevented) _firm = true; // the browser may scroll with it
    if (newFinger && _by != 'pen') stack.release();
    if (_fingers.length >= 2 && _by != 'pen') {
      _keepStill(e);
      _twoFingers();
    }
  }

  void _touchMoved(web.TouchEvent e) {
    e.stopPropagation();
    for (final t in _each(e.changedTouches)) {
      final at = _on(t.clientX, t.clientY);
      if (_fingers.containsKey(t.identifier)) _fingers[t.identifier] = at;
      if (_byTouch && t.identifier == _stylus) _drawing.go([at]);
    }
    if (_active != null || _drag.on || _pinch.on) _keepStill(e);
    if (_pinch.on) _pinch.go(_fingers.values);
  }

  void _lifted(web.TouchEvent e) {
    e.stopPropagation();
    _forgetLifted(e);
    if (_fingers.isEmpty && _resting.isEmpty && _by == null) stack.release();
  }

  void _twoFingers() {
    if (!_pinch.on) {
      if (_by == 'touch') _drop();
      _drag.cancel();
      _press = null;
    }
    _pinch.begin(_fingers.values);
  }

  /// Also for what lies over the pages at their edge, where the browser would not scroll them.
  void hearWheel(web.HTMLElement e) =>
      e.addEventListener('wheel', _wheel.toJS, web.AddEventListenerOptions(passive: false));

  void _wheel(web.WheelEvent e) {
    e.stopPropagation();
    onTouched();
    _scrollsSince = times.now;
    if (!e.ctrlKey) {
      if (!stack.scroller.contains(e.target as web.Node?)) {
        // A notch of a wheel glides, and a touch pad moves the pages with the fingers.
        stack.scrollBy(e.deltaX, e.deltaY, glide: e.deltaY.abs() >= 50);
      }
      return;
    }
    e.preventDefault();
    stack.zoomBy(math.exp(-e.deltaY / (e.deltaY.abs() >= 50 ? 400 : 100)), _on(e.exactX, e.exactY));
  }

  /// When a finger or the wheel last moved the pages, or the glide it began went on.
  double _scrollsSince = -1e9;

  void _scrolled(double now) {
    times.scrolled(now);
    if (_by == 'pen') {
      _stopPages(); // a glide, or the hand under the pen
    } else if (_fingers.isNotEmpty || now - _scrollsSince < 700) {
      _scrollsSince = now;
    } else if (_resting.isNotEmpty && now - stack.sentAt > 1500) {
      stack.hold(); // the hand that still rests on the screen after its pen was lifted
    }
  }

  // Whatever draws, taps or drags

  Offset _corner = Offset.zero;
  Offset _on(double x, double y) => Offset(x, y) - _corner;

  /// The pointer that draws, its kind, and whether its moves come as touches: Safari ends a pen's own events if it had
  /// already begun to scroll, but goes on to report the touch.
  int? _active;
  String? _by;
  bool _byTouch = false;

  /// The pages still moved after the pen came down.
  bool _slid = false;
  double _slidAt = 0;

  /// The pages were free again during this stroke, and whether they must be held until it ends.
  bool _freed = false, _firm = false;
  Timer? _glideOver;

  /// Stops the pages under the pen. Pages that are held need a moment before a finger can move them, and a finger may come right
  /// after the pen: so they are free again as soon as the glide is over, while the pen still writes. A glide reports itself with
  /// every picture of the screen; without one for a while, it is over.
  void _stopPages() {
    if (!_slid) _slidAt = times.now;
    _slid = true;
    stack.hold();
    _glideOver?.cancel();
    if (_freed) _firm = true; // not a glide: something on the screen moves them
    _glideOver = Timer(const Duration(milliseconds: 50), () {
      if (_by == null || _firm) return;
      _slid = false;
      _freed = true;
      stack.release();
    });
  }

  void _down(web.PointerEvent e) {
    if (_active == null && _drawing.isLeft) _settle();
    final r = stack.root.getBoundingClientRect();
    _corner = Offset(r.left, r.top);
    onTouched();
    final at = _on(e.exactX, e.exactY), kind = e.pointerType;
    if (kind == 'pen') ReaderController.stylusSeen = true;
    if (kind == 'touch' && _active == null) times.fingerDown(e, at);
    if (kind == 'mouse' && e.button != 0 || !stack.ready) return;

    if (reader.tool.draws || _active != null && _tool.draws) {
      if (_active != null && !(kind == 'pen' && _by != 'pen')) return;
      if (kind == 'touch' && (ReaderController.stylusSeen && !_tool.asks || _fingers.isNotEmpty)) return;
      if (kind == 'pen') _penComes(e);
      _settle();
      e.preventDefault(); // no text selection, no dragging
      _active = e.pointerId;
      _by = kind;
      _byTouch = false;
      _slid = _freed = _firm = false;
      if (stack.moving) _stopPages();
      if (kind != 'touch') _capture(e);
      _drawing.begin(at);
      if (kind == 'pen') times.inked();
      return;
    }

    if (_drag.movable case final a? when _hits(a, at)) {
      e.preventDefault();
      if (kind != 'touch') _capture(e);
      _drag.begin(a, at, e.pointerId);
    }
    // A hand that comes down beside the pen does not disturb its tap.
    if (kind == 'touch' && (_press?.byPen ?? false)) return;
    _press = !e.isPrimary
        ? null
        : (
            pointer: e.pointerId,
            byPen: kind == 'pen',
            at: at,
            on: stack.pageAt(at),
            since: times.now,
            // This touch only stops the pages.
            stops: stack.moving && !(kind == 'pen' && marking),
          );
  }

  /// A hand may already rest on the screen. From now on it has no say.
  void _penComes(web.PointerEvent e) {
    times.penDown(e);
    if (_by == 'touch') _drop();
    if (_pinch.on) {
      _fingers.clear();
      _pinch.end();
    }
    _resting.addAll(_fingers.keys);
    _fingers.clear();
  }

  void _capture(web.PointerEvent e) {
    try {
      stack.scroller.setPointerCapture(e.pointerId);
    } catch (_) {
      // An event made by a test has no pointer behind it.
    }
  }

  void _move(web.PointerEvent e) {
    if (e.pointerType == 'touch') times.fingerMoved(e, _on(e.exactX, e.exactY));
    if (_drag.isBy(e.pointerId)) return _drag.go(_on(e.exactX, e.exactY));
    if (_active != e.pointerId || _byTouch) return;
    final all = (e as JSObject).has('getCoalescedEvents') ? e.getCoalescedEvents().toDart : const <web.PointerEvent>[];
    _drawing.go([
      for (final p in all.isEmpty ? [e] : all) _on(p.exactX, p.exactY),
    ]);
  }

  void _up(web.PointerEvent e) {
    if (_active == e.pointerId) {
      if (!_byTouch) _finish();
      return;
    }
    final press = _press;
    if (_drag.isBy(e.pointerId) && _drag.end(isLow: _isLow)) {
      _press = null;
      return;
    }
    if (press == null || press.pointer != e.pointerId) return;
    _press = null;
    final at = _on(e.exactX, e.exactY), slack = e.pointerType == 'mouse' ? 4 : 12;
    if (press.stops || (at - press.at).distance > slack) return;
    // Longer than a tap: the browser selects words then, or a hand has rested there. A pen with a tool means its place, however slow.
    if (marking && press.byPen || times.now - press.since < 700) _tap(press.on);
  }

  void _cancelled(web.PointerEvent e) {
    if (_press?.pointer == e.pointerId) _press = null;
    if (_drag.isBy(e.pointerId)) _drag.cancel();
    if (_active != e.pointerId || _byTouch) return;
    if (_by == 'pen' && _stylus != null) {
      _byTouch = true;
    } else if (_by == 'pen') {
      _finish(); // what is written is written
    } else {
      _drop();
    }
  }

  static final _apple = web.window.navigator.vendor.startsWith('Apple');

  // Drawing

  /// The pen or finger that draws has been lifted.
  void _finish() {
    final slid = _slid;
    _glideOver?.cancel();
    _active = _by = null;
    _byTouch = _slid = false;
    void done() {
      _drawing.end();
      // An iPad has forgotten a hand that it was told not to scroll with, and must be free again when the next finger comes.
      // Other browsers would go on scrolling with the hand; there the pages are held until it lifts or a new finger comes.
      if (_by == null && (_apple || _resting.isEmpty)) stack.release();
    }

    if (!slid) return done();
    if (!_firm && times.now - _slidAt > 50) stack.release(); // stopped long ago
    // Where a glide came to rest is only known a moment later.
    _waiting = done;
    web.window.requestAnimationFrame(
      ((JSNumber _) => web.window.requestAnimationFrame(((JSNumber _) => _settle()).toJS)).toJS,
    );
  }

  void Function()? _waiting;
  void _settle() {
    final w = _waiting;
    _waiting = null;
    w?.call();
  }

  /// Forgets what is being drawn.
  void _drop() {
    _glideOver?.cancel();
    _active = _by = null;
    _byTouch = _slid = false;
    _waiting = null;
    _drawing.drop();
  }

  // Tapping

  ({int pointer, bool byPen, Offset at, (Sheet, Offset)? on, double since, bool stops})? _press;

  bool _hits(Annotation a, Offset at) {
    final on = stack.pageAt(at);
    return on != null && on.$1.number == a.page && _hit(on.$1, on.$2)?.id == a.id;
  }

  Annotation? _hit(Sheet s, Offset at) => reader.markAt(s.number, s.marks.map.toPage(at), 8 / stack.scale);

  void _tap((Sheet, Offset)? on) {
    if (marking) {
      if (on != null) onPlace(on.$1, on.$2, _hit(on.$1, on.$2), (a) => _isLow(on.$1, a));
      return;
    }
    reader.tap(on == null ? null : _hit(on.$1, on.$2), isLow: (a) => _isLow(on!.$1, a), edit: onEdit);
  }

  /// Near the bottom of the screen, where the options would cover it.
  bool _isLow(Sheet s, Annotation a) {
    final r = s.marks.map.viewRect(a.bounds), up = s.place.top - stack.top;
    return up + r.bottom * stack.scale > stack.view.height - 90 && up + r.top * stack.scale > 100;
  }
}
