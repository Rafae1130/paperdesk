import 'package:material_ui/material_ui.dart';

import 'glass.dart';

/// Used like an [AppBar]: the way back and the title on one piece of glass, the buttons on another.
///
/// It lies above the pages and not over them: drawn by the app, it would otherwise be on a second canvas over the web version's pages for
/// good, and swipes would wait for the app (see OptionsBar).
class GlassTopBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassTopBar({super.key, this.titleSpacing, required this.title, this.actions = const []});
  final double? titleSpacing;
  final Widget title;
  final List<Widget> actions;

  /// From the edge of the screen to the buttons at the right.
  static const edge = 14.0, rim = 6.0;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context), scaffold = Scaffold.maybeOf(context);
    // Only asked for this: whoever asks for the route as a whole is built anew whenever a menu opens or closes.
    final back = !(ModalRoute.isFirstOf(context) ?? true), drawer = scaffold?.hasDrawer ?? false;
    final start = back
        ? const BackButton()
        : drawer
        ? const DrawerButton()
        : null;
    Widget piece(Widget child, [EdgeInsets inside = EdgeInsets.zero]) => SizedBox(
      height: 46,
      child: Glass(
        surface: look.bar,
        behind: Behind.ground,
        shadowRoom: const EdgeInsets.symmetric(horizontal: edge, vertical: 5),
        child: Padding(padding: inside, child: child),
      ),
    );
    return RepaintBoundary(
      child: CustomPaint(
        painter: _Strip(look.strip, MediaQuery.paddingOf(context).top),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: edge, vertical: 5),
            child: IconTheme.merge(
              data: const IconThemeData(size: 22),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: piece(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ?start,
                            SizedBox(width: titleSpacing ?? 8),
                            Flexible(
                              child: DefaultTextStyle.merge(
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: look.ink),
                                maxLines: 1,
                                child: Theme(
                                  data: Theme.of(context).copyWith(
                                    inputDecorationTheme: const InputDecorationThemeData(
                                      contentPadding: EdgeInsets.symmetric(vertical: 11),
                                    ),
                                  ),
                                  child: title,
                                ),
                              ),
                            ),
                            const SizedBox(width: 18),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  piece(
                    Row(mainAxisSize: MainAxisSize.min, children: actions),
                    const EdgeInsets.symmetric(horizontal: rim),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Puts [bar] above [child] as a [Scaffold] does, but has it drawn first. A Scaffold draws its bar last, and then it may come on the canvas
/// above the web version's pages, which belongs to the panel (see PageGlide).
class BelowTopBar extends StatelessWidget {
  const BelowTopBar({super.key, required this.bar, required this.child});
  final GlassTopBar bar;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(height: bar.preferredSize.height + MediaQuery.paddingOf(context).top, child: bar),
      Expanded(
        child: MediaQuery.removePadding(context: context, removeTop: true, child: child),
      ),
    ],
  );
}

/// What lies behind the tablet's own bar with the clock, in the one colour that the tablet gives it.
class _Strip extends CustomPainter {
  _Strip(this.colour, this.height);
  final Color colour;
  final double height;

  @override
  void paint(Canvas canvas, Size size) =>
      canvas.drawRect(Offset.zero & Size(size.width, height), Paint()..color = colour);

  @override
  bool shouldRepaint(_Strip old) => old.colour != colour || old.height != height;
}

/// A bar of glass below the one at the top, on the ground as well.
class GlassStrip extends StatelessWidget {
  const GlassStrip({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox(
      height: 53,
      child: Glass(
        margin: _margin,
        shadowRoom: _margin,
        surface: GlassLook.of(context).bar,
        behind: Behind.ground,
        child: child,
      ),
    ),
  );

  static const _margin = EdgeInsets.fromLTRB(GlassTopBar.edge, 1, GlassTopBar.edge, 6);
}
