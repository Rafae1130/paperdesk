import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:web/web.dart' as web;

import '../springy.dart' show ButtonSprings;

final _less = web.window.matchMedia('(prefers-reduced-motion: reduce)');

/// The steps in which the browser gets a movement, in seconds.
const picture = 1 / 60;

/// Makes [e] a button that gives way under the finger, like the app's own ones (Springy). It has the class `pressed` while it is held, and
/// `hovered` while a mouse or a pen is over it (the browser's own way to ask says no on an iPad, whose pen can hover all the same), and
/// [f] runs when it is let go on it. One that has a place to keep by `translate` itself [stays].
void springyElement(web.HTMLElement e, void Function() f, {bool stays = false}) {
  final springs = ButtonSprings();
  int? by;
  var pulled = Offset.zero;
  web.Animation? runs;
  double? since;
  e.setAttribute('role', 'button');

  /// Brings the springs to where the button is now. It was sent off by [go].
  void catchUp() {
    final from = since;
    if (from == null) return;
    var left = math.min((web.window.performance.now() - from) / 1000, 3.0);
    for (; left > picture; left -= picture) {
      springs.step(picture);
    }
    springs.step(left);
    since = null;
  }

  /// The browser gets the whole movement at once: it goes on evenly while the app is busy with what the button does.
  void go() {
    final shapes = springs.ahead(e.offsetWidth.toDouble(), picture), before = runs;
    final now = runs = e.animate(
      <String, Object>{
            'scale': [for (final s in shapes) '${s.wide} ${s.high}'],
            if (!stays) 'translate': [for (final s in shapes) '${s.by.dx}px ${s.by.dy}px'],
          }.jsify()!
          as JSObject,
      web.KeyframeAnimationOptions(duration: ((shapes.length - 1) * picture * 1000).toJS, fill: 'forwards'),
    );
    before?.cancel();
    since = web.window.performance.now();
    now.onfinish = ((web.Event _) {
      if (runs != now || by != null) return;
      springs.stop();
      since = null;
      if (springs.plain) {
        now.cancel();
        runs = null;
      }
    }).toJS;
  }

  void change(void Function() f) {
    catchUp();
    f();
    go();
  }

  void on(String event, void Function(web.PointerEvent p) f) => e.addEventListener(event, f.toJS);
  Offset from(web.PointerEvent p) {
    final r = e.getBoundingClientRect();
    return Offset(p.clientX - r.left - r.width / 2, p.clientY - r.top - r.height / 2);
  }

  void done() {
    by = null;
    e.classList.remove('pressed');
    if (!_less.matches) change(springs.up);
  }

  on('pointerenter', (p) {
    if (p.pointerType == 'touch') return;
    e.classList.add('hovered');
    if (_less.matches) return;
    change(() => springs.hover(true));
  });
  on('pointerleave', (_) {
    e.classList.remove('hovered');
    if (!_less.matches) change(() => springs.hover(false));
  });
  on('pointerdown', (p) {
    if (by != null || p.pointerType == 'mouse' && p.button != 0) return;
    by = p.pointerId;
    e.classList.add('pressed');
    try {
      e.setPointerCapture(p.pointerId);
    } catch (_) {
      // An event made by a test has no pointer behind it.
    }
    if (_less.matches) return;
    final at = from(p);
    change(
      () => springs
        ..down()
        ..pull(pulled = at),
    );
  });
  on('pointermove', (p) {
    if (by != p.pointerId || _less.matches) return;
    final at = from(p);
    if ((at - pulled).distance > 2) change(() => springs.pull(pulled = at));
  });
  on('pointercancel', (p) {
    if (by == p.pointerId) done();
  });
  on('pointerup', (p) {
    if (by != p.pointerId) return;
    final at = from(p);
    done();
    const slack = 8;
    if (at.dx.abs() <= e.offsetWidth / 2 + slack && at.dy.abs() <= e.offsetHeight / 2 + slack) f();
  });
}
