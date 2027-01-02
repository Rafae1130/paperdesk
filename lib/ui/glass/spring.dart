import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// The springs of the app. [swing] is the time for one swing in seconds; [damping] 1 does not overshoot.
class GlassSprings {
  static SpringDescription _spring(double swing, double damping) => SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: math.pow(2 * math.pi / swing, 2).toDouble(),
    ratio: damping,
  );

  static final menu = _spring(0.34, 0.78), panel = _spring(0.42, 0.86), bar = _spring(0.40, 0.84);

  /// From where something is, at the speed that it has, to [target].
  static SpringSimulation towards(SpringDescription spring, double from, double target, double speed) =>
      SpringSimulation(
        spring,
        from,
        target,
        speed,
        tolerance: const Tolerance(distance: 5e-4, velocity: 5e-3),
        snapToEnd: true,
      );
}

/// [way], for which no picture comes late: after a pause, in which the app was busy, it goes on from where it was. By the clock it would
/// jump over what nobody has seen, or be over at once.
class Unhurried extends Simulation {
  Unhurried(this.way);
  final Simulation way;

  /// From one picture to the next, in seconds: what counts as a pause, and the step after one. All pauses together hold it up by [most]: on
  /// a device that is slow all the time a menu would crawl, and a finger would meet an entry that is still on its way.
  static const pause = 1 / 15, step = 1 / 60, most = 0.15;
  double _last = 0, _held = 0;

  double _at(double time) {
    if (time > _last) {
      if (time - _last > pause) _held += math.min(time - _last - step, most - _held);
      _last = time;
    }
    return _last - _held;
  }

  @override
  double x(double time) => way.x(_at(time));
  @override
  double dx(double time) => way.dx(_at(time));
  @override
  bool isDone(double time) => way.isDone(_at(time));
}

extension SpringTo on AnimationController {
  /// May be called at any time: position and speed are kept, so that a movement can turn round half-way. Needs a controller without
  /// bounds.
  TickerFuture springTo(double target, SpringDescription spring, {double? speed}) =>
      animateWith(GlassSprings.towards(spring, value, target, speed ?? velocity));
}

/// [x] on a line that is 0 at [from] and 1 at [to], not beyond.
double part(double x, double from, double to) => ((x - from) / (to - from)).clamp(0.0, 1.0);

/// What a bar looks like on its way into the button it belongs to, from 0 (all of it) to 1 (gone).
({double opacity, double scale}) foldedBar(double p) =>
    (opacity: ((1 - p) * 2.6).clamp(0.0, 1.0), scale: math.max(0.02, 1 - 0.86 * p));

/// What the shrinking bar looks like at [p], from 0 (all tools) to 1 (only the one in use). Two pieces of glass change places.
({double opacity, double scale}) fullBar(double p, {required bool less}) =>
    less ? (opacity: 1 - p.clamp(0.0, 1.0), scale: 1) : (opacity: (1 - p * 1.7).clamp(0.0, 1.0), scale: 1 - 0.46 * p);
({double opacity, double scale}) smallBar(double p, {required bool less}) =>
    less ? (opacity: p.clamp(0.0, 1.0), scale: 1) : (opacity: (p * 1.9 - 0.7).clamp(0.0, 1.0), scale: 1.5 - 0.5 * p);
