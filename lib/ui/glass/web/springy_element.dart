import 'dart:js_interop';
import 'dart:ui' show Offset;

import 'package:web/web.dart' as web;

import '../springy.dart' show ButtonSprings;

final _less = web.window.matchMedia('(prefers-reduced-motion: reduce)');

/// Makes [e] a button that gives way under the finger, like the app's own ones (Springy). It has the class `pressed` while it is held, and
/// `hovered` while a mouse or a pen is over it (the browser's own way to ask says no on an iPad, whose pen can hover all the same), and
/// [f] runs when it is let go on it. One that has a place to keep by `translate` itself [stays].
void springyElement(web.HTMLElement e, void Function() f, {bool stays = false}) {
  final springs = ButtonSprings();
  int? by, next;
  double last = 0;
  e.setAttribute('role', 'button');

  void draw() {
    final now = springs.at(e.offsetWidth.toDouble());
    e.style.setProperty('scale', '${now.wide} ${now.high}');
    if (!stays) e.style.translate = '${now.by.dx}px ${now.by.dy}px';
  }

  void step(JSNumber at) {
    next = null;
    final now = at.toDartDouble, more = springs.step(last == 0 ? 1 / 60 : (now - last) / 1000);
    last = now;
    if (more) {
      draw();
      next = web.window.requestAnimationFrame(step.toJS);
    } else {
      springs.stop();
      if (!springs.plain) return draw();
      e.style.removeProperty('scale');
      if (!stays) e.style.removeProperty('translate');
    }
  }

  void go() {
    if (next != null) return;
    last = 0;
    next = web.window.requestAnimationFrame(step.toJS);
  }

  void on(String event, void Function(web.PointerEvent p) f) => e.addEventListener(event, f.toJS);
  Offset from(web.PointerEvent p) {
    final r = e.getBoundingClientRect();
    return Offset(p.clientX - r.left - r.width / 2, p.clientY - r.top - r.height / 2);
  }

  void done() {
    by = null;
    springs.up();
    e.classList.remove('pressed');
  }

  on('pointerenter', (p) {
    if (p.pointerType == 'touch') return;
    e.classList.add('hovered');
    if (_less.matches) return;
    springs.hover(true);
    go();
  });
  on('pointerleave', (_) {
    e.classList.remove('hovered');
    springs.hover(false);
    go();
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
    springs
      ..down()
      ..pull(from(p));
    go();
  });
  on('pointermove', (p) {
    if (by == p.pointerId && next != null) springs.pull(from(p));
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
