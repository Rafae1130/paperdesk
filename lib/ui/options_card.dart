import 'package:material_ui/material_ui.dart' hide Ink;

import 'glass/glass.dart';
import 'glass/tool_bar.dart';
import 'pages_control.dart';

/// The options over the pages in an installed app. The web version has them as a part of the page: `web/options_bar.dart`.
class OptionsCard extends StatelessWidget {
  const OptionsCard(this.options, {super.key});
  final BarOptions options;

  @override
  Widget build(BuildContext context) {
    final o = options;
    final scheme = Theme.of(context).colorScheme;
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
                child: InkResponse(
                  radius: 20,
                  onTap: () => o.onColour!(c),
                  child: Container(
                    width: 26,
                    height: 26,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(GlassLook.of(context).page.shown(c) | 0xFF000000),
                      border: Border.all(color: o.colour == c ? scheme.onSurface : Colors.transparent, width: 2.5),
                    ),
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
