import 'package:material_ui/material_ui.dart';

import 'glass_look.dart';

/// The inside of the chat's panel: dark brown with a warm light in the upper right corner, and everything in [child] in its colours. Goes
/// into a [SidePanel] with [GlassLook.chat] as its surface.
class ChatPane extends StatelessWidget {
  const ChatPane({super.key, this.ground = true, required this.child});

  /// Not on a panel that has the brown itself.
  final bool ground;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = GlassLook.chatTheme, flat = GlassLook.of(context) == GlassLook.plain;
    return Theme(
      data: theme,
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: ground ? GlassLook.chatLook.ground : null),
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: flat ? null : GlassLook.chatLook.glow),
          child: Material(
            type: MaterialType.transparency,
            textStyle: theme.textTheme.bodyMedium,
            child: IconTheme(data: theme.iconTheme, child: child),
          ),
        ),
      ),
    );
  }
}
