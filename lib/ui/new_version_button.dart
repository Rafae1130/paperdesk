import 'package:material_ui/material_ui.dart';

import '../platform/new_version.dart';
import 'glass/glass.dart';
import 'glass/glass_menu.dart';

/// Only there while a newer version of the app is on its way, as a ring that fills, or waits to be started.
class NewVersionButton extends StatelessWidget {
  const NewVersionButton({super.key, this.behind = Behind.app, this.start = _start});
  final Behind behind;
  final VoidCallback start;

  static void _start() {
    // As when the user leaves the app: what is still being written is kept.
    WidgetsBinding.instance
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    startNewVersion();
  }

  static String _says(NewVersion? v) => switch (v) {
    null => 'This is the newest version',
    _ when v.ready => 'A new version is ready',
    (:final part, :final size, ready: _) =>
      'New version: ${(part * 100).floor()} %${size > 0 ? ' of ${(size / 1e6).round()} MB' : ''}',
  };

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: newVersion,
    builder: (context, now, _) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      transitionBuilder: (child, t) => FadeTransition(
        opacity: t,
        child: ScaleTransition(scale: t, child: child),
      ),
      child: now == null
          ? const SizedBox.shrink()
          : GlassMenuButton<bool>(
              behind: behind,
              tooltip: _says(now),
              icon: _sign(context, now),
              onSelected: (_) => start(),
              itemBuilder: (_) => [
                // Goes on counting while the menu is open.
                PopupMenuItem(
                  enabled: false,
                  child: ValueListenableBuilder(valueListenable: newVersion, builder: (_, v, _) => Text(_says(v))),
                ),
                if (now.ready) const PopupMenuItem(value: true, child: Text('Start it now')),
              ],
            ),
    ),
  );

  Widget _sign(BuildContext context, NewVersion now) {
    final c = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 24,
        child: now.ready
            ? DecoratedBox(
                decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle),
                child: Icon(Icons.arrow_downward_rounded, size: 17, color: c.onPrimary),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(1),
                    child: TweenAnimationBuilder(
                      tween: Tween(end: now.part),
                      duration: const Duration(milliseconds: 200),
                      builder: (_, part, _) => CircularProgressIndicator(
                        value: part,
                        strokeWidth: 2.6,
                        color: c.primary,
                        backgroundColor: c.primary.withValues(alpha: 0.22),
                      ),
                    ),
                  ),
                  const Icon(Icons.arrow_downward_rounded, size: 14),
                ],
              ),
      ),
    );
  }
}
