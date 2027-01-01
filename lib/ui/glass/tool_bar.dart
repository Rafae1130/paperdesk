import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'glass.dart';
import 'spring.dart';
import 'springy.dart';

/// One tool of the bar over the pages. [name] is short, [hint] says it in full.
typedef ToolChoice = ({IconData icon, String name, String hint, bool on, VoidCallback onTap});

/// The tools over the pages in an installed app. While the page is scrolled on they make room, and only the one in use is left, with the
/// number of the page. The web version has them as a part of the page: `web/page_tools.dart`.
class GlassToolBar extends StatefulWidget {
  const GlassToolBar({super.key, required this.tools, required this.motion, required this.page, required this.pages});

  final List<ToolChoice> tools;
  final PageMotion motion;
  final ValueListenable<int?> page;

  /// How many there are; null until that is known.
  final int? Function() pages;

  static const height = 52.0, edge = 14.0;

  /// From this width on there is room for the names of the tools.
  static const roomForNames = 700.0;

  @override
  State<GlassToolBar> createState() => _GlassToolBarState();
}

class _GlassToolBarState extends State<GlassToolBar> with SingleTickerProviderStateMixin {
  late final _at = AnimationController.unbounded(vsync: this, value: widget.motion.small.value ? 1 : 0);

  @override
  void initState() {
    super.initState();
    widget.motion.small.addListener(_go);
  }

  @override
  void dispose() {
    widget.motion.small.removeListener(_go);
    _at.dispose();
    super.dispose();
  }

  /// With less movement they stay as they are.
  void _go() => _at.springTo(widget.motion.small.value && !GlassScope.lessOf(context) ? 1 : 0, GlassSprings.bar);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (GlassScope.lessOf(context) && _at.value != 0) _at.value = 0;
  }

  Widget _number(TextStyle style) => ValueListenableBuilder(
    valueListenable: widget.page,
    builder: (context, page, _) {
      final all = widget.pages();
      return Text(page == null || all == null ? '' : '$page / $all', style: style);
    },
  );

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context), less = GlassScope.lessOf(context);
    final used = widget.tools.where((t) => t.on).firstOrNull ?? widget.tools.first;
    final strong = TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: look.bar.ink);

    Widget piece(({double opacity, double scale}) p, Widget child) => Visibility(
      visible: p.opacity > 0.01,
      child: Transform.scale(
        scale: p.scale,
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          height: GlassToolBar.height,
          child: Glass(surface: look.bar, radius: 26, behind: Behind.pages, opacity: p.opacity, child: child),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, room) {
        final named = room.maxWidth >= GlassToolBar.roomForNames;
        return AnimatedBuilder(
          animation: _at,
          builder: (context, _) => Stack(
            alignment: Alignment.bottomCenter,
            children: [
              piece(
                fullBar(_at.value, less: less),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final t in widget.tools) _Tool(t, named: named),
                      if (named) ...[
                        Container(width: 1, height: 22, margin: const EdgeInsets.only(left: 5), color: look.line),
                        Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: _number(strong)),
                      ],
                    ],
                  ),
                ),
              ),
              piece(
                smallBar(_at.value, less: less),
                InkWell(
                  onTap: () => widget.motion.small.value = false,
                  splashFactory: NoSplash.splashFactory,
                  child: Springy(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          Icon(used.icon, size: 20),
                          Text(used.name, style: strong),
                          _number(strong),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool(this.tool, {required this.named});
  final ToolChoice tool;
  final bool named;

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context), ink = tool.on ? look.onAccent : look.bar.ink;
    return TooltipVisibility(
      visible: !named, // what is written there need not be said again
      child: Tooltip(
        message: tool.hint,
        child: Semantics(
          button: true,
          selected: tool.on,
          child: InkWell(
            onTap: tool.onTap,
            borderRadius: BorderRadius.circular(18),
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            child: Springy(
              light: tool.on ? null : look.line,
              child: Container(
                height: 38,
                padding: EdgeInsets.symmetric(horizontal: named ? 11 : 9),
                decoration: BoxDecoration(color: tool.on ? look.accent : null, borderRadius: BorderRadius.circular(19)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 7,
                  children: [
                    Icon(tool.icon, size: 20, color: ink),
                    if (named)
                      Text(
                        tool.name,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: tool.on ? FontWeight.w700 : FontWeight.w500,
                          color: ink,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
