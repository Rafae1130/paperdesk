import 'package:material_ui/material_ui.dart';

import 'glass_look.dart';

/// The inside of the chat's panel: the colours of the theme with a soft light in the upper right corner, and everything in [child] in them.
/// Goes into a [SidePanel] with [GlassLook.chat] as its surface.
class ChatPane extends StatelessWidget {
  const ChatPane({super.key, this.ground = true, required this.child});

  /// Not on a panel that has the ground itself.
  final bool ground;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context), theme = look.chatTheme;
    return Theme(
      data: theme,
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: ground ? look.chatLook.ground : null),
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: look.chatLook.glow),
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
