import 'package:flutter/widgets.dart';

import 'glass_look.dart';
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

  Listenable get step => _at;

  @override
  double get at => _at.value;
  @override
  bool get moving => _at.isAnimating;
  @override
  void place(double at) => _at.value = at;
  @override
  void to(double target, {double? speed}) => _at.springTo(target, GlassSprings.panel, speed: speed);

  @override
  Widget build(
    BuildContext context, {
    required double width,
    required EdgeInsets margin,
    required GlassSurface surface,
    required Widget child,
  }) => AnimatedBuilder(
    animation: _at,
    builder: (context, child) => Transform.translate(offset: Offset((1 - _at.value) * width, 0), child: child),
    child: RepaintBoundary(child: child),
  );

  @override
  void gone() {}
  @override
  void dispose() => _at.dispose();
}
