import 'dart:math' as math;
import 'dart:ui' show Rect, lerpDouble;

import 'package:flutter/widgets.dart' show Curves, Matrix4;

/// A window on its way into [to], a button or the row of a list, as into the Dock of a Mac: the edge that is nearer to it goes ahead and
/// narrows, and the rest is drawn in after it. [t] is 0 where the window was, [from], and 1 when it is in there.
Matrix4 genie(Rect from, Rect to, double t) {
  final up = to.center.dy < from.center.dy;
  final first = Curves.easeInOutCubic.transform((t / 0.62).clamp(0, 1));
  final last = Curves.easeInOutCubic.transform(((t - 0.2) / 0.8).clamp(0, 1));
  final (top, bottom) = up ? (first, last) : (last, first);
  double way(double a, double b, double t) => lerpDouble(a, b, t)!;
  final l0 = way(from.left, to.left, top), r0 = way(from.right, to.right, top), y0 = way(from.top, to.top, top);
  final l1 = way(from.left, to.left, bottom), r1 = way(from.right, to.right, bottom);
  final y1 = math.max(y0 + 1, way(from.bottom, to.bottom, bottom));
  // The one projection that puts the upper edge there and the lower edge there.
  final w0 = math.max(1.0, r0 - l0), w1 = math.max(1.0, r1 - l1), far = w0 / w1, h = from.height;
  final out = Matrix4(
    w0 / from.width,
    0,
    0,
    0,
    (l1 * far - l0) / h,
    (y1 * far - y0) / h,
    0,
    (far - 1) / h,
    0,
    0,
    1,
    0,
    l0,
    y0,
    0,
    1,
  );
  return out..translateByDouble(-from.left, -from.top, 0, 1);
}

/// How much of it can still be seen on that way.
double genieShown(double t) => (1 - (t - 0.7) / 0.3).clamp(0, 1);

/// How long that takes.
const genieTime = Duration(milliseconds: 420);
