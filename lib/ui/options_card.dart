import 'package:material_ui/material_ui.dart' hide Ink;

import 'glass/glass.dart';
import 'glass/spring.dart';
import 'glass/springy.dart';
import 'glass/tool_bar.dart';
import 'pages_control.dart';

/// The options over the pages in an installed app. The web version has them as a part of the page: `web/options_bar.dart`.
class OptionsCard extends StatefulWidget {
  const OptionsCard(this.options, {super.key, required this.button});
  final BarOptions options;

  /// Where the button of the tool in use is on the screen, if it can be seen.
  final Rect? Function() button;

  @override
  State<OptionsCard> createState() => _OptionsCardState();
}

class _OptionsCardState extends State<OptionsCard> with SingleTickerProviderStateMixin {
  /// On its way into that button, or out of it.
  late final _at = AnimationController.unbounded(vsync: this, value: _goal);
  double get _goal => _folded ? 1 : 0;
  bool get _folded => widget.options.folded ?? false;

  /// The middle of the button, from the corner of this card.
  Offset _into = Offset.zero;

  @override
  void didUpdateWidget(OptionsCard old) {
    super.didUpdateWidget(old);
    final was = old.options.folded, now = widget.options.folded;
    // Only a press on the tool moves it: the bar of a mark is there at once.
    if (was == null || now == null) {
      _at.value = _goal;
    } else if (was != now) {
      // The button may be another one now, and that is known after this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => _go());
    }
  }

  void _go() {
    if (!mounted) return;
    if (GlassScope.lessOf(context)) {
      _at.value = _goal;
      return;
    }
    if (!_at.isAnimating) {
      final me = context.findRenderObject()! as RenderBox, to = widget.button()?.center;
      _into = to == null ? me.size.bottomCenter(Offset.zero) : me.globalToLocal(to);
    }
    _at.springTo(_goal, GlassSprings.menu);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (GlassScope.lessOf(context)) _at.value = _goal;
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.options;
    return AnimatedBuilder(
      animation: _at,
      builder: (context, content) {
        final now = foldedBar(_at.value);
        return Visibility(
          visible: now.opacity > 0.01,
          // So that the way back can be measured.
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: IgnorePointer(
            ignoring: _folded,
            child: Transform.scale(
              scale: now.scale,
              alignment: Alignment.topLeft,
              origin: _into,
              child: Glass(
                margin: EdgeInsets.fromLTRB(16, 16, 16, o.atTop ? 16 : GlassToolBar.edge + GlassToolBar.height + 10),
                surface: GlassLook.of(context).bar,
                radius: 26,
                behind: Behind.pages,
                opacity: now.opacity,
                child: content!,
              ),
            ),
          ),
        );
      },
      child: SizedBox(
        height: 50,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 12),
            for (final c in o.colours)
              Semantics(
                button: true,
                label: 'Colour',
                selected: o.colour == c,
                child: Springy(
                  child: InkResponse(
                    radius: 21,
                    splashFactory: NoSplash.splashFactory,
                    onTap: () => o.onColour!(c),
                    child: _Colour(GlassLook.of(context).page.shown(c), chosen: o.colour == c),
                  ),
                ),
              ),
            if (o.width case final w?)
              SizedBox(
                width: 180,
                child: Slider(
                  min: BarOptions.leastWidth,
                  max: BarOptions.mostWidth,
                  divisions: BarOptions.widthSteps,
                  label: '$w',
                  value: w,
                  onChanged: o.onWidth,
                ),
              ),
            for (final a in o.actions)
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: GlassLook.of(context).bar.ink),
                onPressed: a.onTap,
                icon: Icon(a.icon),
                label: Text(a.label),
              ),
            if (o.hint case final hint?)
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(hint, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
              ),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}

/// One to choose from. The one in use is larger, has a tick and a ring at a distance.
class _Colour extends StatelessWidget {
  const _Colour(this.colour, {required this.chosen});
  final int colour;
  final bool chosen;

  @override
  Widget build(BuildContext context) {
    final ring = Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      width: chosen ? 46 : 38,
      height: 48,
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: chosen ? 36 : 20,
          height: chosen ? 36 : 20,
          padding: EdgeInsets.all(chosen ? 2.5 : 0),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: chosen ? Border.all(color: ring, width: 2.5) : null,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: Color(colour | 0xFF000000)),
            child: chosen ? Center(child: Icon(Icons.check_rounded, size: 19, color: tickOn(colour))) : null,
          ),
        ),
      ),
    );
  }
}
