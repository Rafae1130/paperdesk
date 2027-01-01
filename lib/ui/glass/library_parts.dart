import 'package:material_ui/material_ui.dart';

import 'glass.dart';
import 'themes.dart';

/// A panel of glass beside the papers.
class GlassSide extends StatelessWidget {
  const GlassSide({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Glass(
    margin: const EdgeInsets.fromLTRB(14, 6, 6, 14),
    surface: GlassLook.of(context).side,
    behind: Behind.ground,
    child: child,
  );
}

/// The folders, with the switch for less movement below them.
class PlacesPanel extends StatelessWidget {
  const PlacesPanel({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final less = LessGlass.of(context);
    return Column(
      children: [
        Expanded(
          child: Padding(padding: const EdgeInsets.all(10), child: child),
        ),
        const ThemeRow(),
        if (less != null)
          SwitchListTile(
            dense: true,
            contentPadding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
            title: const Text('Less movement and glass'),
            subtitle: const Text('Flat colours, nothing slides'),
            value: less.value,
            onChanged: (on) => less.value = on,
          ),
      ],
    );
  }
}

/// What the rows below it are.
class PlacesTitle extends StatelessWidget {
  const PlacesTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: GlassLook.of(context).side.soft),
    ),
  );
}

/// One paper of the list. Plain and without a shadow: there can be hundreds.
class PaperCard extends StatelessWidget {
  const PaperCard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Glass(
    margin: const EdgeInsets.fromLTRB(8, 5, 14, 5),
    surface: GlassLook.of(context).card,
    behind: Behind.ground,
    child: child,
  );
}
