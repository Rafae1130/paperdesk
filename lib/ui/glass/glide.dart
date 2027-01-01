import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import 'glass_look.dart';

/// Moves a panel in from the right and out again. [at] is 0 when it is away and 1 when it is in its place.
abstract class PanelGlide {
  double get at;
  bool get moving;

  /// Puts it somewhere at once.
  void place(double at);

  /// Lets it go to [target] from where it is now. Without a [speed] it keeps the one that it has. With [into] it does not go out over the
  /// edge but into that place, like a window into the Dock (see [genie]).
  void to(double target, {double? speed, Rect? into});

  /// The panel with its ground. [place] is where it lies on the screen with the free room [margin] around it, [away] the way from there
  /// over the right edge.
  ///
  /// While [held] has a value, the panel is there instead: a finger has it, or it is on its way to its next place. That is for every
  /// step of the finger, and so [build] is not called for it.
  Widget build(
    BuildContext context, {
    required Rect place,
    required ValueListenable<Rect?> held,
    required double away,
    required EdgeInsets margin,
    required GlassSurface surface,
    required PanelCorner? corner,
    required Widget child,
  });

  /// It is no longer on the screen.
  void gone();
  void dispose();
}

/// The sign at the lower corner by which the panel is made larger.
typedef PanelCorner = ({bool left, Color colour});

/// Where the sign is, from the corner, and its line: an arc along the panel's own rounded corner.
const cornerInset = 6.0, cornerRadius = 18.0, cornerLine = 3.5;

/// From 1 to 0 in [time], evenly.
class EvenOut extends Simulation {
  EvenOut(Duration time) : _time = time.inMicroseconds / 1e6;
  final double _time;
  @override
  double x(double time) => time >= _time ? 0 : 1 - time / _time;
  @override
  double dx(double time) => time >= _time ? 0 : -1 / _time;
  @override
  bool isDone(double time) => time >= _time;
}
