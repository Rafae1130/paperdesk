import 'dart:async';
import 'dart:js_interop';

import 'package:material_ui/material_ui.dart' show EdgeInsets;
import 'package:web/web.dart' as web;

import '../../core/timings.dart';
import '../bar_thumb.dart';
import '../glass/glass_look.dart';
import '../glass/glass_scope.dart';
import '../glass/web/glass_element.dart' show asGlass, cssColour;
import 'hand.dart' show ExactPlace;
import 'page_stack.dart';

bool _styled = false;

/// The scroll bar at the right edge of the pages, as a part of the web page like them (why: see OptionsBar). The browser's own one takes
/// room beside the pages on a PC, and on a tablet nobody can take hold of it.
///
/// While the pages scroll it is only moved, to where the browser has just told that they are. It measures nothing then: what it needs to know
/// of their size it hears when that changes. Hidden, it does not exist for a touch, so that one can write and scroll at the edge of a page.
class PageBar {
  PageBar(this.stack, this.motion) {
    if (!_styled) {
      _styled = true;
      web.document.head!.append(web.HTMLStyleElement()..textContent = _css);
    }
    element
      ..className = 'paper-scroll'
      ..setAttribute('aria-hidden', 'true') // the keys scroll too
      ..append(
        _thumb
          ..className = 'paper-scroll-thumb'
          ..append(_label..className = 'paper-scroll-page plain'),
      );
    // A press here leaves the selected words and the keyboard where they are, and the browser scrolls nothing with it.
    for (final e in ['mousedown', 'touchstart']) {
      _thumb.addEventListener(
        e,
        ((web.Event e) => e.preventDefault()).toJS,
        web.AddEventListenerOptions(passive: false),
      );
    }
    void on(web.HTMLElement to, String event, void Function(web.PointerEvent e) f, {bool first = false}) =>
        to.addEventListener(event, f.toJS, web.AddEventListenerOptions(passive: true, capture: first));
    on(_thumb, 'pointerdown', (e) {
      e.stopPropagation(); // the app itself must not take part, as with the pages
      if (_by == null && (e.pointerType != 'mouse' || e.button == 0)) _take(e, at: _at);
    });
    on(_thumb, 'pointermove', _drag);
    for (final end in ['pointerup', 'pointercancel', 'lostpointercapture']) {
      on(_thumb, end, _let);
    }
    // What comes near on the pages is heard before they hear of it.
    on(stack.root, 'pointerdown', _pressed, first: true);
    on(stack.root, 'pointermove', _hovered, first: true);
    on(stack.root, 'pointerleave', (_) => _leave());
    stack.root.addEventListener(
      'mousedown',
      ((web.Event e) {
        if (_by == null || _thumb.contains(e.target as web.Node?)) return;
        e.preventDefault(); // or words would be selected from here on
      }).toJS,
      true.toJS,
    );
    stack.onLaid = _fit;
  }

  final PageStack stack;
  final PageMotion motion;
  final element = web.HTMLDivElement();
  final _thumb = web.HTMLDivElement(), _label = web.HTMLDivElement();

  void close() {
    _fade?.cancel();
    if (_by != null) motion.dragged = false;
    _by = null;
  }

  // Where it is

  BarThumb _bar = const BarThumb(track: 0, view: 0, all: 0);
  double _above = BarThumb.fromEnds, _below = BarThumb.fromEnds, _beside = 0;

  /// How far the pages are scrolled, as far as this has heard, and where the thumb is for that.
  double? _top;
  double _at = 0;

  /// [room] is what the device needs for itself at the edges of the screen; [beside] is under a panel at the right.
  void look(GlassLook look, EdgeInsets room, {required double beside}) {
    asGlass(_label, look.bar, radius: 16);
    _thumb.style
      ..setProperty('--thumb', cssColour(look.thumb))
      ..setProperty('--thumb-rim', cssColour(look.thumbRim));
    _beside = beside;
    final above = BarThumb.fromEnds + room.top, below = BarThumb.fromEnds + room.bottom;
    if (above == _above && below == _below) return;
    _above = above;
    _below = below;
    if (stack.ready) _fit();
  }

  /// The pages or the screen have another size.
  void _fit() {
    _bar = BarThumb(track: stack.view.height - _above - _below, view: stack.view.height, all: stack.height);
    if (!_bar.needed) return hide();
    _thumb.style.height = '${_bar.length}px';
    final top = stack.top, moved = _top != null && (top - _top!).abs() > 1;
    _put(top);
    if (moved) _show();
  }

  void _put(double top) {
    _top = top;
    _at = _bar.at(top);
    _thumb.style.transform = 'translateY(${_above + _at}px)';
  }

  void scrolled(double top) {
    if (!_bar.needed || top == _top) return;
    _put(top);
    _show();
  }

  // When it is there

  bool _shown = false, _near = false;
  double _since = 0;
  Timer? _fade;

  void _show() {
    _since = Timings.now;
    _fade ??= Timer(BarThumb.rest, _rested);
    if (_shown) return;
    _shown = true;
    element.classList.add('shown');
  }

  void _rested() {
    _fade = null;
    if (_near || _by != null) return; // it is asked again when that is over
    final left = BarThumb.rest - Duration(milliseconds: (Timings.now - _since).round());
    left > Duration.zero ? _fade = Timer(left, _rested) : hide();
  }

  void hide() {
    if (!_shown || _by != null) return;
    _shown = _near = false;
    element.classList
      ..remove('shown')
      ..remove('near');
  }

  /// A mouse or a pen that is over the pages without touching them.
  void _hovered(web.PointerEvent e) {
    if (e.buttons != 0 || _by != null || e.pointerType == 'touch' || !_bar.needed) return;
    final pen = e.pointerType == 'pen', r = stack.root.getBoundingClientRect();
    final from = r.right - _beside - e.exactX;
    if (from < 0 || from > (pen ? BarThumb.nearPen : BarThumb.near)) return _leave();
    // A pen that is lifted away does not always say so; held still, it is not that still.
    _near = !pen;
    _show();
    element.classList.add('near');
  }

  void _leave() {
    if (!_shown || _by != null) return;
    if (_near) {
      _near = false;
      _show(); // for a moment more
    }
    element.classList.remove('near');
  }

  // Dragging it

  /// The pointer that has it, its place on the screen less that of the thumb, and whether that has begun to move.
  int? _by;
  double _from = 0, _down = 0;
  bool _goes = false;
  String _page = '';

  /// What the label says.
  set page(String text) {
    _page = text;
    if (_by != null) _label.textContent = text;
  }

  void _pressed(web.PointerEvent e) {
    if (_thumb.contains(e.target as web.Node?)) return;
    if (e.pointerType == 'pen') {
      // It writes, and a hand comes down with it, or already has: on the bar that means nothing.
      _end();
      return hide();
    }
    if (_by != null || e.pointerType != 'mouse' || e.button != 0 || !_shown) return;
    final r = stack.root.getBoundingClientRect(), from = r.right - _beside - e.exactX;
    if (from < 0 || from > BarThumb.clicks) return;
    e.stopPropagation();
    final at = e.exactY - r.top - _above - _bar.length / 2;
    _take(e, at: at);
    _slide(at);
  }

  /// The thumb is at [at], or is to come there.
  void _take(web.PointerEvent e, {required double at}) {
    _by = e.pointerId;
    _down = e.exactY;
    _from = _down - at;
    _goes = e.pointerType != 'touch';
    motion.dragged = true;
    if (stack.moving) stack.hold(); // a glide would go on against the finger
    try {
      _thumb.setPointerCapture(e.pointerId);
    } catch (_) {
      // An event made by a test has no pointer behind it.
    }
    _label.textContent = _page;
    _show();
    element.classList
      ..add('held')
      ..toggle('by-finger', e.pointerType == 'touch');
  }

  void _drag(web.PointerEvent e) {
    if (e.pointerId != _by) return;
    e.stopPropagation();
    if (!_goes) {
      final by = e.exactY - _down;
      if (by.abs() < BarThumb.slack) return;
      _goes = true;
      _from += BarThumb.slack * by.sign; // without a jump
    }
    _slide(e.exactY - _from);
  }

  void _slide(double at) {
    final top = _bar.topFor(at);
    _put(top);
    _show();
    stack.slideTo(top);
  }

  void _let(web.PointerEvent e) {
    if (e.pointerId != _by) return;
    e.stopPropagation();
    _end();
  }

  void _end() {
    if (_by == null) return;
    _by = null;
    motion.dragged = false;
    stack.release();
    _show();
    element.classList.remove('held');
  }
}

final _css =
    '''
/* The browser's own. Older ones know only the second way. */
.paper-pages > div { scrollbar-width: none }
.paper-pages > div::-webkit-scrollbar { display: none }
.paper-scroll { position: absolute; z-index: 1; top: 0; right: 0; width: 0; height: 0;
  translate: calc(-1 * var(--beside, 0px)); transition: var(--aside) }
/* What takes the touch. Hidden, it takes none. */
.paper-scroll-thumb { position: absolute; top: 0; right: 0; width: ${BarThumb.reach}px; will-change: transform; visibility: hidden; opacity: 0;
  transition: opacity ${BarThumb.goes.inMilliseconds}ms, visibility 0s ${BarThumb.goes.inMilliseconds}ms; touch-action: none; cursor: default;
  -webkit-tap-highlight-color: transparent; -webkit-touch-callout: none }
.paper-scroll.shown .paper-scroll-thumb { visibility: visible; opacity: 1; transition: opacity ${BarThumb.comes.inMilliseconds}ms }
.paper-scroll-thumb::before { content: ''; position: absolute; top: 0; bottom: 0; right: ${BarThumb.fromEdge}px; width: ${BarThumb.wide}px;
  border-radius: ${BarThumb.wider / 2}px; background: var(--thumb); box-shadow: 0 0 0 1px var(--thumb-rim); transition: width 120ms }
.paper-scroll.near .paper-scroll-thumb::before, .paper-scroll.held .paper-scroll-thumb::before { width: ${BarThumb.wider}px }
@media not all and (any-pointer: coarse) { .paper-scroll-thumb { width: 16px } }
.paper-scroll-page { position: absolute; z-index: 0; right: 24px; top: calc(50% - 17px); height: 34px; box-sizing: border-box; padding: 0 14px;
  display: none; align-items: center; white-space: nowrap; font: 700 14.5px/20px Arial, Helvetica, sans-serif;
  font-variant-numeric: tabular-nums; pointer-events: none }
.paper-scroll.held .paper-scroll-page { display: flex }
/* Beside the finger and not under it. */
.paper-scroll.by-finger .paper-scroll-page { right: 64px }
''';
