import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'page_stack.dart';

/// Two fingers zoom, and move the page with them.
class Pinch {
  Pinch(this.stack);

  final PageStack stack;

  /// Under way, and whether anything has moved yet.
  bool get on => _on;
  bool _on = false, _moved = false;
  Offset _middle0 = Offset.zero;
  double _spread0 = 1;

  static Offset _middle(Iterable<Offset> fingers) => fingers.reduce((a, b) => a + b) / fingers.length.toDouble();
  static double _spread(Iterable<Offset> fingers, Offset middle) =>
      fingers.length < 2 ? 1 : math.max(1, fingers.fold(0.0, (d, f) => d + (f - middle).distance) / fingers.length);

  /// Call when a finger has come or gone.
  void begin(Iterable<Offset> fingers) {
    if (fingers.isEmpty) return end();
    if (!_on) {
      stack.hold();
    } else if (_moved) {
      stack.endZoom();
    }
    _on = true;
    _moved = false;
    _middle0 = _middle(fingers);
    _spread0 = _spread(fingers, _middle0);
  }

  void go(Iterable<Offset> fingers) {
    final middle = _middle(fingers), spread = _spread(fingers, middle);
    if (!_moved) {
      if ((spread - _spread0).abs() < 4 && (middle - _middle0).distance < 6) return;
      _moved = true;
      _middle0 = middle;
      _spread0 = spread;
      stack.zoomFrom(middle);
    }
    stack.zoomTo(spread / _spread0, middle);
  }

  void end() {
    if (!_on) return;
    _on = false;
    if (_moved) stack.endZoom();
    stack.release();
  }
}
