import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:web/web.dart' as web;

import '../../core/timings.dart';
import '../../platform/platform_web.dart' show keyboardSteps;
import 'page_stack.dart';

/// How long things take on this device, in a corner of the pages: for reading off or a photo. Nothing of it is kept or sent.
class TimingBox {
  TimingBox(this.stack) {
    element.style.cssText =
        'position: absolute; right: 8px; top: 8px; z-index: 3; pointer-events: none; white-space: pre-line; max-width: 340px; '
        'padding: 8px 10px; border-radius: 6px; background: rgba(0, 0, 0, 0.78); color: white; '
        'font: 13px/1.4 ui-monospace, Menlo, Consolas, monospace';
    if (Timings.on) _show();
    Timings.onTrip = _showSoon;
  }

  final PageStack stack;
  final element = web.HTMLDivElement();

  double get now => Timings.now;

  /// The moment of an event, which the browser counts from the start of the web page.
  double _when(web.Event e) {
    final ago = web.window.performance.now() - e.timeStamp;
    return now - (ago >= 0 && ago < 10000 ? ago : 0);
  }

  void toggle() {
    Timings.on = !Timings.on;
    _scroll = _finger = _pen = '';
    Timings.trips.clear();
    Timings.on ? _show() : element.remove();
  }

  String _scroll = '', _finger = '', _pen = '';

  void _show() {
    element.textContent = [
      'TIMINGS. Hold the title to hide.',
      _scroll.isEmpty ? 'Scroll with a finger, write with the pen.' : _scroll,
      _finger,
      _pen,
      _line(),
      if (keyboardSteps.isNotEmpty) 'Keyboard:\n ${keyboardSteps.join('\n ')}',
    ].where((s) => s.isNotEmpty).join('\n');
    if (element.parentNode == null) stack.root.append(element);
  }

  static String _line() {
    final t = [...Timings.trips]..sort();
    if (t.isEmpty) return '';
    return 'To the other device and back: ${_ms(t[t.length ~/ 2])}\n slowest of the last ${t.length}: ${_ms(t.last)}';
  }

  static String _ms(double v) => '${v.round()} ms';

  static String _busy(double from, double to) {
    final b = Timings.during(from, to);
    if (b == null) return 'busy with: nothing of the app';
    return 'busy with: ${b.what} (${_ms(b.ms)})';
  }

  // Scrolling

  double _began = 0, _last = -1e9, _blank = 0, _blurred = 0;
  bool _running = false;
  final _gaps = <({double from, double to})>[];

  void scrolled(double at) {
    if (!Timings.on) return;
    if (_down case final d?) {
      _down = null;
      final still = _movedAt == null ? '' : ' (it lay still for ${_ms(_movedAt! - d)})';
      _finger = 'Finger down to first movement: ${_ms(at - d)}$still';
    }
    _last = at;
    if (_running) return;
    _running = true;
    _began = at;
    _blank = _blurred = 0;
    _gaps.clear();
    var before = now;
    void picture(JSNumber _) {
      final t = now;
      _gaps.add((from: before, to: t));
      final state = stack.pictures.state();
      if (state.blank) _blank += t - before;
      if (!state.sharp) _blurred += t - before;
      before = t;
      if (t - _last < 150) {
        web.window.requestAnimationFrame(picture.toJS);
      } else {
        _ended();
      }
    }

    web.window.requestAnimationFrame(picture.toJS);
  }

  void _ended() {
    _running = false;
    if (_gaps.isEmpty) return;
    // What followed the last movement is not part of it.
    final own = _gaps.where((g) => g.from <= _last).toList()..sort((a, b) => (b.to - b.from).compareTo(a.to - a.from));
    if (own.isEmpty) return;
    final worst = own.first;
    _scroll = [
      'Last scroll: ${((_last - _began) / 1000).toStringAsFixed(1)} s, ${own.length} pictures',
      ' slowest: ${own.take(3).map((g) => (g.to - g.from).round()).join(', ')} ms',
      ' ${_busy(worst.from, worst.to)}',
      ' page still blank: ${_ms(_blank)}, not yet sharp: ${_ms(_blurred)}',
    ].join('\n');
    _show();
  }

  // Finger

  double? _down, _movedAt;
  Offset _downAt = Offset.zero;

  void fingerDown(web.PointerEvent e, Offset at) {
    if (!Timings.on) return;
    _down = _when(e);
    _downAt = at;
    _movedAt = null;
  }

  void fingerMoved(web.PointerEvent e, Offset at) {
    if (!Timings.on || _down == null || _movedAt != null) return;
    if ((at - _downAt).distance >= 3) _movedAt = _when(e);
  }

  // Pen

  double? _penDown;
  final _inks = <double>[];

  void penDown(web.PointerEvent e) {
    _down = null;
    if (Timings.on) _penDown = _when(e);
  }

  /// The first ink of a stroke is drawn; it is on the screen with the next picture.
  void inked() {
    final from = _penDown;
    if (from == null) return;
    _penDown = null;
    afterPicture(() {
      final to = now;
      _inks.add(to - from);
      if (_inks.length > 20) _inks.removeAt(0);
      _pen =
          'Pen down to first ink: ${_ms(to - from)}\n'
          ' slowest of the last ${_inks.length}: ${_ms(_inks.reduce(math.max))}\n ${_busy(from, to)}';
      _showSoon();
    });
  }

  Timer? _later;

  /// Not while writing: the box itself would take part.
  void _showSoon() {
    _later?.cancel();
    _later = Timer(const Duration(milliseconds: 400), () => Timings.on ? _show() : null);
  }

  void close() {
    _later?.cancel();
    if (Timings.onTrip == _showSoon) Timings.onTrip = null;
  }
}
