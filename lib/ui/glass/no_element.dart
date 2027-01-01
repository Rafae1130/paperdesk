import 'package:flutter/widgets.dart';

import 'app_glide.dart';
import 'glass_look.dart';
import 'glide.dart';

PanelGlide panelGlide(TickerProvider vsync, VoidCallback onRest) => AppGlide(vsync, onRest);

/// Never shown: only the web version has elements of a web page.
class GlassElement extends StatelessWidget {
  const GlassElement({
    super.key,
    required this.surface,
    required this.radius,
    required this.opacity,
    required this.solid,
  });
  final GlassSurface surface;
  final double radius, opacity;
  final bool solid;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
