import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

import 'glass_look.dart';
import 'glass_scope.dart';
import 'spring.dart' show Unhurried;

/// One number on a soft spring: [to] is where it wants to be. What pulls it goes there softly itself, so that nothing starts with a jerk.
class Springing {
  Springing(double swing, double damping) : _pull = _numbers(swing, damping);

  static ({double stiff, double loss}) _numbers(double swing, double damping) =>
      (stiff: math.pow(2 * math.pi / swing, 2).toDouble(), loss: 4 * math.pi * damping / swing);
  static final _soft = _numbers(0.11, 1);

  final ({double stiff, double loss}) _pull;
  double at = 0, speed = 0, to = 0, _aim = 0, _aimSpeed = 0;

  void step(double seconds) {
    // In small steps, or a slow picture would make it fly apart.
    final n = (seconds / 0.004).ceil(), t = seconds / math.max(n, 1);
    for (var i = 0; i < n; i++) {
      _aimSpeed += ((to - _aim) * _soft.stiff - _aimSpeed * _soft.loss) * t;
      _aim += _aimSpeed * t;
      speed += ((_aim - at) * _pull.stiff - speed * _pull.loss) * t;
      at += speed * t;
    }
  }

  void stop() {
    at = _aim = to;
    speed = _aimSpeed = 0;
  }

  void _like(Springing o) {
    at = o.at;
    speed = o.speed;
    to = o.to;
    _aim = o._aim;
    _aimSpeed = o._aimSpeed;
  }

  bool get rests => (to - at).abs() < 0.002 && speed.abs() < 0.03 && (to - _aim).abs() < 0.002;
}

/// How a button moves while it is pressed and after that, in the app and in the browser's own elements alike. It swells, is drawn a
/// little towards the finger, and swings out when it is let go, like a drop: the faster it grows, the higher and narrower it gets, and
/// wider and lower while it shrinks. So all of it is one movement.
class ButtonSprings {
  final press = Springing(0.44, 0.32), x = Springing(0.42, 0.4), y = Springing(0.42, 0.4);
  List<Springing> get _all => [press, x, y];

  /// At least so long, or a quick tap would hardly be seen.
  static const shortest = 0.09;
  double _held = 0;
  bool _down = false, _over = false;

  /// With a mouse or a pen over it, it comes a little towards it.
  double get _rest => _over ? 0.42 : 0;
  void hover(bool on) {
    if (on == _over) return;
    _over = on;
    if (!_down) press.to = _rest;
  }

  void down() {
    _down = true;
    _held = 0;
    press.to = 1;
  }

  /// [from]: of the finger, from the middle of the button. The further, the less it gives way.
  void pull(Offset from) {
    final far = from.distance, by = far < 1 ? Offset.zero : from * (9 / (far + 34));
    x.to = by.dx;
    y.to = by.dy;
  }

  void up() => _down = false;

  /// True while it moves.
  bool step(double seconds) {
    _held += seconds;
    if (!_down && press.to == 1 && _held >= shortest) {
      press.to = _rest;
      x.to = y.to = 0;
    }
    for (final s in _all) {
      s.step(seconds);
    }
    return _down || press.to != _rest || !_all.every((s) => s.rests);
  }

  void stop() {
    for (final s in _all) {
      s.stop();
    }
  }

  /// As if it had no springs.
  bool get plain => _all.every((s) => s.at == 0);

  /// What it looks like from now on, one for each [picture] in seconds until it rests, if nothing else happens to it.
  List<ButtonShape> ahead(double width, double picture) {
    final s = ButtonSprings()
      .._held = _held
      .._down = _down
      .._over = _over;
    for (var i = 0; i < _all.length; i++) {
      s._all[i]._like(_all[i]);
    }
    final all = [at(width)];
    while (all.length * picture < 3) {
      final more = s.step(picture) && !(_down && s._all.every((s) => s.rests));
      if (!more) s.stop();
      all.add(s.at(width));
      if (!more) break;
    }
    return all;
  }

  ButtonShape at(double width) {
    final swell = 1 + press.at * math.min(0.16, 9 / math.max(width, 1));
    final part = math.min(1.0, 70 / math.max(width, 1)); // a wide one would wobble by many pixels
    final j = -press.speed * 0.0065 * part, h = (x.at.abs() - y.at.abs()) * 0.016 * part;
    return (wide: swell * (1 + j + h), high: swell * (1 - j - h), by: Offset(x.at, y.at) * 0.55);
  }
}

/// The scale across and down and the way, for a button that is so wide.
typedef ButtonShape = ({double wide, double high, Offset by});

/// A button that gives way like on an iPad. [light] shows under the finger; [above] a button that has a ground of its own, over it.
class Springy extends StatefulWidget {
  const Springy({super.key, this.on = true, this.light, this.above = false, this.round = 100, required this.child});
  final bool on, above;
  final Color? light;
  final double round;
  final Widget child;

  @override
  State<Springy> createState() => _SpringyState();
}

class _SpringyState extends State<Springy> with SingleTickerProviderStateMixin {
  final _springs = ButtonSprings(), _step = ValueNotifier(0);
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  double _late = 0;
  Size _size = Size.zero;

  void _tick(Duration now) {
    var by = (now - _last).inMicroseconds / 1e6;
    _last = now;
    // While the app was busy nobody saw it move: it goes on from there, as in [Unhurried].
    if (by > Unhurried.pause) {
      final late = math.min(by - Unhurried.step, Unhurried.most - _late);
      _late += late;
      by -= late;
    }
    final more = _springs.step(math.min(by, 0.25));
    if (!more) {
      _ticker.stop();
      _springs.stop();
    }
    _step.value++;
  }

  void _down(PointerDownEvent e) {
    if (!widget.on || GlassScope.lessOf(context)) return;
    _springs.down();
    _go();
    _pull(e);
  }

  void _hover(bool on) {
    if (on && (!widget.on || GlassScope.lessOf(context))) return;
    _springs.hover(on);
    _go();
  }

  void _go() {
    _size = context.size ?? Size.zero;
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _late = 0;
    _ticker.start();
  }

  void _pull(PointerEvent e) => _springs.pull(e.localPosition - _size.center(Offset.zero));

  @override
  void dispose() {
    _ticker.dispose();
    _step.dispose();
    super.dispose();
  }

  /// The same widgets at rest and while it moves: a button in it would forget that it is pressed.
  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: (_) => _hover(true),
    onExit: (_) => _hover(false),
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerMove: _pull,
      onPointerUp: (_) => _springs.up(),
      onPointerCancel: (_) => _springs.up(),
      child: AnimatedBuilder(
        animation: _step,
        builder: (context, child) {
          final now = _springs.at(_size.width), light = widget.light;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.translationValues(now.by.dx, now.by.dy, 0)..scaleByDouble(now.wide, now.high, 1, 1),
            child: light == null
                ? child
                : DecoratedBox(
                    position: widget.above ? DecorationPosition.foreground : DecorationPosition.background,
                    decoration: BoxDecoration(
                      color: light.withValues(alpha: light.a * _springs.press.at.clamp(0, 1)),
                      borderRadius: BorderRadius.circular(widget.round),
                    ),
                    child: child,
                  ),
          );
        },
        child: widget.child,
      ),
    ),
  );

  /// For all buttons of the app. What shows that one is pressed is this, and no ring that spreads in it.
  static WidgetStateProperty<Color?> get _quiet =>
      WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.pressed) ? Colors.transparent : null);
}

/// Buttons without a ground of their own.
ButtonStyle springyButton(GlassLook look) => ButtonStyle(
  animationDuration: Duration.zero, // its colours change with the rest of a theme
  splashFactory: NoSplash.splashFactory,
  overlayColor: _SpringyState._quiet,
  backgroundBuilder: (_, states, child) =>
      Springy(on: !states.contains(WidgetState.disabled), light: look.line, child: child!),
);

/// Buttons with one: it must move as well, so it is drawn here instead of by the button.
ButtonStyle springyFilled(Color ground, Color off) => ButtonStyle(
  splashFactory: NoSplash.splashFactory,
  overlayColor: const WidgetStatePropertyAll(Colors.transparent),
  backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
  shadowColor: const WidgetStatePropertyAll(Colors.transparent),
  backgroundBuilder: (_, states, child) {
    final dead = states.contains(WidgetState.disabled), over = states.contains(WidgetState.hovered);
    return Springy(
      on: !dead,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: const StadiumBorder(),
          color: dead
              ? off
              : over
              ? Color.lerp(ground, Colors.white, 0.1)
              : ground,
        ),
        child: child,
      ),
    );
  },
);
