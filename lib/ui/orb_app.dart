import 'package:material_ui/material_ui.dart';

import 'glass/springy.dart';
import 'orb.dart';

/// The round picture of the talk.
class Orb extends StatelessWidget {
  const Orb({super.key, required this.mood, required this.level});
  final OrbMood mood;
  final ValueNotifier<double> level;

  @override
  Widget build(BuildContext context) => DrawnOrb(mood: mood, level: level);
}

/// The same over everything else, as a button that can be moved. Fills the place that it is given.
class FloatingOrb extends StatelessWidget {
  const FloatingOrb({
    super.key,
    required this.mood,
    required this.level,
    required this.label,
    required this.onTap,
    required this.onMove,
  });
  final OrbMood mood;
  final ValueNotifier<double> level;
  final String label;
  final VoidCallback onTap;
  final void Function(Offset by) onMove;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onPanUpdate: (d) => onMove(d.delta),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Springy(
            child: DrawnOrb(mood: mood, level: level, floats: true),
          ),
        ),
      ),
    ),
  );
}
