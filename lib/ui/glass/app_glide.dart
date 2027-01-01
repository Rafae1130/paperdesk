import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart' show BoxHitTestResult, RenderProxyBox;
import 'package:flutter/widgets.dart';

import 'genie.dart';
import 'glass.dart';
import 'glide.dart';
import 'spring.dart';

/// In an installed app, which draws the panel anew for every step.
class AppGlide implements PanelGlide {
  AppGlide(TickerProvider vsync, VoidCallback onRest) : _at = AnimationController.unbounded(vsync: vsync, value: 0) {
    _at.addStatusListener((_) {
      if (!_at.isAnimating) onRest();
    });
  }
  final AnimationController _at;
  Rect? _into;

  Listenable get step => _at;

  @override
  double get at => _at.value;
  @override
  bool get moving => _at.isAnimating;
  @override
  void place(double at) {
    _into = null;
    _at.value = at;
  }

  @override
  void to(double target, {double? speed, Rect? into}) {
    _into = at == 1 ? into : null;
    _into == null ? _at.springTo(target, GlassSprings.panel, speed: speed) : _at.animateWith(EvenOut(genieTime));
  }

  @override
  Widget build(
    BuildContext context, {
    required Rect place,
    required ValueListenable<Rect?> held,
    required double away,
    required EdgeInsets margin,
    required GlassSurface surface,
    required PanelCorner? corner,
    required Widget child,
  }) => AnimatedBuilder(
    animation: Listenable.merge([_at, held]),
    builder: (context, panel) {
      final now = held.value ?? place, into = _into;
      return Transform(
        transform: into == null
            ? Matrix4.translationValues((1 - _at.value) * away + now.left - place.left, now.top - place.top, 0)
            : (Matrix4.translationValues(-place.left, -place.top, 0)
                ..multiply(genie(place, into, 1 - _at.value))
                ..translateByDouble(place.left, place.top, 0, 1)),
        child: _AsLarge(
          now.size,
          child: Opacity(opacity: into == null ? 1 : genieShown(1 - _at.value), child: panel),
        ),
      );
    },
    child: RepaintBoundary(
      child: Stack(
        children: [
          Positioned.fill(
            child: Glass(
              margin: margin,
              surface: surface,
              behind: Behind.ground,
              child: corner == null ? const SizedBox.expand() : CustomPaint(painter: _Corner(corner)),
            ),
          ),
          Positioned.fill(child: child),
        ],
      ),
    ),
  );

  @override
  void gone() {}
  @override
  void dispose() => _at.dispose();
}

/// As large as a finger has made it, whatever room it has, and takes touches on all of that.
class _AsLarge extends SingleChildRenderObjectWidget {
  const _AsLarge(this.size, {required super.child});
  final Size size;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderAsLarge(size);
  @override
  void updateRenderObject(BuildContext context, _RenderAsLarge renderObject) => renderObject.wanted = size;
}

class _RenderAsLarge extends RenderProxyBox {
  _RenderAsLarge(this._wanted);
  Size _wanted;
  set wanted(Size size) {
    if (size == _wanted) return;
    _wanted = size;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    child!.layout(BoxConstraints.tight(_wanted));
    size = constraints.biggest;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => child!.hitTest(result, position: position);
}

class _Corner extends CustomPainter {
  _Corner(this.corner);
  final PanelCorner corner;

  @override
  void paint(Canvas canvas, Size size) {
    const r = cornerRadius, d = 2 * r;
    final y = size.height - cornerInset - d, x = corner.left ? cornerInset : size.width - cornerInset - d;
    canvas.drawArc(
      Rect.fromLTWH(x, y, d, d),
      (corner.left ? 0.5 : 0) * math.pi + 0.07 * math.pi,
      0.36 * math.pi,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = cornerLine
        ..color = corner.colour,
    );
  }

  @override
  bool shouldRepaint(_Corner old) => old.corner != corner;
}
