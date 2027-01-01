import 'dart:async';
import 'dart:js_interop';
import 'dart:ui' show Offset, Rect;

import 'package:web/web.dart' as web;

import '../../core/annotation.dart';
import '../page_map.dart';
import 'hand.dart' show ExactPlace;
import 'page_stack.dart';

/// Lets the user draw a box around a figure, for the chat. A layer over the pages that is there only as long as that takes.
class AreaPicker {
  AreaPicker(this.stack);
  final PageStack stack;

  Completer<({int page, Box box})?>? _wanted;
  web.HTMLElement? _layer;

  Future<({int page, Box box})?> pick() {
    stop();
    final wanted = _wanted = Completer<({int page, Box box})?>();
    final layer = _layer = web.HTMLDivElement()
      ..className = 'paper-area'
      ..style.cssText =
          'position: absolute; inset: 0; z-index: 4; cursor: crosshair; touch-action: none; background: rgba(53,97,142,.06)';
    final box = web.HTMLDivElement()
      ..style.cssText =
          'position: absolute; display: none; box-sizing: border-box; border: 2px solid #35618E; background: rgba(53,97,142,.12)';
    layer.append(box);
    int? by;
    var from = Offset.zero;
    Offset at(web.PointerEvent e) {
      final r = stack.root.getBoundingClientRect();
      return Offset(e.exactX - r.left, e.exactY - r.top);
    }

    void on(String event, void Function(web.PointerEvent e) f) => layer.addEventListener(
      event,
      ((web.PointerEvent e) {
        e
          ..stopPropagation()
          ..preventDefault();
        f(e);
      }).toJS,
    );
    on('pointerdown', (e) {
      if (by != null || e.pointerType == 'mouse' && e.button != 0) return;
      by = e.pointerId;
      from = at(e);
      try {
        layer.setPointerCapture(e.pointerId);
      } catch (_) {
        // An event made by a test has no pointer behind it.
      }
    });
    on('pointermove', (e) {
      if (e.pointerId != by) return;
      final r = Rect.fromPoints(from, at(e));
      box.style
        ..display = 'block'
        ..left = '${r.left}px'
        ..top = '${r.top}px'
        ..width = '${r.width}px'
        ..height = '${r.height}px';
    });
    on('pointercancel', (e) {
      if (e.pointerId != by) return;
      by = null;
      box.style.display = 'none';
    });
    on('pointerup', (e) {
      if (e.pointerId != by) return;
      by = null;
      box.style.display = 'none';
      final to = at(e);
      if ((to - from).distance < 12) return; // a tap is not an area yet
      _done(_area(from, to));
    });
    layer.addEventListener(
      'wheel',
      ((web.WheelEvent e) {
        e.preventDefault();
        stack.scroller.scrollTop += e.deltaY;
      }).toJS,
      web.AddEventListenerOptions(passive: false),
    );
    for (final e in ['touchstart', 'touchmove']) {
      layer.addEventListener(
        e,
        ((web.Event e) => e.preventDefault()).toJS,
        web.AddEventListenerOptions(passive: false),
      );
    }
    stack.root.append(layer);
    return wanted.future;
  }

  /// On the page nearest to where it began; what lies beside that page is left out.
  ({int page, Box box})? _area(Offset from, Offset to) {
    final s = stack.nearest(from)?.$1;
    if (s == null) return null;
    final page = Rect.fromLTWH(0, 0, s.page.width, s.page.height);
    final on = Rect.fromPoints(stack.onSheet(s, from), stack.onSheet(s, to)).intersect(page);
    if (on.width <= 2 || on.height <= 2) return null;
    return (page: s.number, box: PageMap.points(s.page).pageBox(on));
  }

  void _done(({int page, Box box})? got) {
    _layer?.remove();
    _layer = null;
    final w = _wanted;
    _wanted = null;
    w?.complete(got);
  }

  void stop() => _done(null);
}
