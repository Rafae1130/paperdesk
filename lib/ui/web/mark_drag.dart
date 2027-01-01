import 'dart:js_interop';
import 'dart:ui' show Offset;

import 'package:web/web.dart' as web;

import '../../core/annotation.dart';
import '../reader_controller.dart';
import 'page_stack.dart';

/// Moves the selected mark with a finger, the pen or the mouse.
class MarkDrag {
  MarkDrag(this.stack, this.reader);

  final PageStack stack;
  final ReaderController reader;

  ({Annotation mark, Offset from, Offset by, int pointer})? _now;
  bool get on => _now != null;
  bool isBy(int pointer) => _now?.pointer == pointer;

  /// The mark that can be dragged: the selected one, unless that is a highlight, which belongs to its words.
  Annotation? movable;

  /// Lies over [movable]: a finger there may not scroll. Only there the browser asks.
  late final _grip = () {
    final grip = web.HTMLDivElement()..style.cssText = 'position: absolute; z-index: 1'; // above the words
    final still = ((web.Event e) {
      if (on && e.cancelable) e.preventDefault();
    }).toJS;
    for (final event in ['touchstart', 'touchmove']) {
      grip.addEventListener(event, still, web.AddEventListenerOptions(passive: false));
    }
    return grip;
  }();

  /// Call when another mark is selected, or none.
  void choose(Annotation? mark) {
    if (identical(mark, movable)) return;
    movable = mark;
    stack.sheets.values.forEach(placeGrip);
  }

  /// Call also for a sheet that is new.
  void placeGrip(Sheet s) {
    final a = movable;
    if (a == null || a.page != s.number) {
      if (_grip.parentElement == s.element) _grip.remove();
      return;
    }
    // In parts of the page, so that it fits at every size; and as far around the mark as a finger may miss it.
    final r = s.marks.map.viewRect(a.bounds), w = s.page.width / 100, h = s.page.height / 100;
    _grip.style
      ..left = 'calc(${r.left / w}% - 8px)'
      ..top = 'calc(${r.top / h}% - 8px)'
      ..width = 'calc(${r.width / w}% + 16px)'
      ..height = 'calc(${r.height / h}% + 16px)';
    if (_grip.parentElement != s.element) s.element.append(_grip);
  }

  void begin(Annotation mark, Offset at, int pointer) =>
      _now = (mark: mark, from: at, by: Offset.zero, pointer: pointer);

  void go(Offset to) {
    final d = _now!, s = stack.sheets[d.mark.page];
    if (s == null) return;
    _now = (mark: d.mark, from: d.from, by: to - d.from, pointer: d.pointer);
    if ((to - d.from).distance < 3) return;
    final a = s.marks.map.shifted(d.mark, (to - d.from) / stack.scale);
    s.marks
      ..hide(a.id, true)
      ..showNow(a, framed: a, scale: stack.scale);
  }

  /// Saves where the mark is now. False if it has not really been moved: then it was a tap.
  bool end({required bool Function(Sheet s, Annotation a) isLow}) {
    final d = _now!, s = stack.sheets[d.mark.page];
    if (d.by.distance < 3) {
      cancel();
      return false;
    }
    // Another device may have changed or deleted it while it was under the finger.
    final now = reader.current(d.mark);
    if (s == null || now == null) {
      cancel();
      return true;
    }
    _now = null;
    final a = s.marks.map.shifted(now, d.by / stack.scale);
    reader.selectionLow = isLow(s, a);
    reader.update(a);
    return true;
  }

  void cancel() {
    final d = _now;
    if (d == null) return;
    _now = null;
    stack.sheets[d.mark.page]?.marks
      ?..hide(d.mark.id, false)
      ..showNow(null, framed: d.mark, scale: stack.scale);
  }
}
