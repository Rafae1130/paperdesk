import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'glass.dart';
import 'themes.dart';

/// Draws a menu for a few pictures shortly after the start, under the app's screen, where nobody sees it. In the web version the browser makes
/// its programs for blurred glass, soft shadows and fading when they are drawn for the first time, and the first menu stuck for as long.
class Rehearsal extends StatefulWidget {
  const Rehearsal({super.key, required this.child});
  final Widget child;

  @override
  State<Rehearsal> createState() => _RehearsalState();
}

class _RehearsalState extends State<Rehearsal> {
  /// How far the menu is open; null while there is none.
  double? _menu;
  Timer? _soon;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) _soon = Timer(const Duration(milliseconds: 900), _play);
  }

  Future<void> _play() async {
    for (final at in const [0.2, 0.3, 0.7, 1.02, 1.0, 0.3, null]) {
      if (!mounted) return;
      setState(() => _menu = at);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  @override
  void dispose() {
    _soon?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !kIsWeb
      ? widget.child
      : Stack(
          fit: StackFit.expand,
          children: [
            switch (_menu) {
              null => const SizedBox.shrink(),
              final at => ExcludeSemantics(
                child: Align(
                  child: Transform.scale(
                    scale: at,
                    child: Glass(
                      surface: GlassLook.of(context).menu,
                      opacity: math.min(1, at * 2.6),
                      child: RepaintBoundary(
                        child: SizedBox(
                          width: 200,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final t in AppTheme.all.take(2))
                                Ink(
                                  color: Theme.of(context).highlightColor,
                                  padding: const EdgeInsets.all(16),
                                  child: Row(
                                    children: [
                                      ThemeSample(t, chosen: t == AppTheme.all.first),
                                      Text(t.name),
                                    ],
                                  ),
                                ),
                              const PopupMenuDivider(),
                              const Icon(Icons.check, size: 20),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            },
            widget.child,
          ],
        );
}
