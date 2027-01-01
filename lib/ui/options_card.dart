import 'package:material_ui/material_ui.dart' hide Ink;

import 'glass/glass.dart';
import 'glass/springy.dart';
import 'glass/tool_bar.dart';
import 'pages_control.dart';

/// The options over the pages in an installed app. The web version has them as a part of the page: `web/options_bar.dart`.
class OptionsCard extends StatelessWidget {
  const OptionsCard(this.options, {super.key});
  final BarOptions options;

  @override
  Widget build(BuildContext context) {
    final o = options;
    return Glass(
      margin: EdgeInsets.fromLTRB(16, 16, 16, o.atTop ? 16 : GlassToolBar.edge + GlassToolBar.height + 10),
      surface: GlassLook.of(context).bar,
      radius: 26,
      behind: Behind.pages,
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
