import 'package:flutter/widgets.dart';

import 'glass_look.dart';

/// Moves a panel in from the right and out again. [at] is 0 when it is away and 1 when it is in its place.
abstract class PanelGlide {
  double get at;
  bool get moving;

  /// Puts it somewhere at once.
  void place(double at);

  /// Lets it go to [target] from where it is now. Without a [speed] it keeps the one that it has.
  void to(double target, {double? speed});

  /// Its place on the screen changes, or has come to rest.
  void changing(bool on);

  /// Everything of the panel is in [child], with the free room [margin] around its [surface]. [place] is where it lies on the screen,
  /// [away] the way from there over the right edge.
  Widget build(
    BuildContext context, {
    required Rect place,
    required double away,
    required EdgeInsets margin,
    required GlassSurface surface,
    required Widget child,
  });

  /// It is no longer on the screen.
  void gone();
  void dispose();
}
