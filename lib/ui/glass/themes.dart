import 'package:material_ui/material_ui.dart';

import '../page_colours.dart';
import 'glass.dart';
import 'glass_menu.dart';

/// One choice of colours for the whole app and the pages in it.
class AppTheme {
  AppTheme._(this.id, this.name, this._look);
  final String id, name;
  final GlassLook Function(bool less) _look;

  late final _clear = _look(false), _plain = _look(true);

  /// [less]: for "Less movement and glass".
  GlassLook look({bool less = false}) => less ? _plain : _clear;
  PageColours get page => _clear.page;

  static AppTheme of(String? id) => all.firstWhere((t) => t.id == id, orElse: () => all.first);

  static AppTheme _light(
    String id,
    String name, {
    required int paper,
    required int ink,
    required int soft,
    required int accent,
    required int ground,
    required int groundTo,
  }) => AppTheme._(
    id,
    name,
    (less) => GlassLook.tinted(
      page: PageColours(paper: Color(paper), ink: Color(ink)),
      ink: Color(ink),
      soft: Color(soft),
      accent: Color(accent),
      desk: [Color(ground), Color(groundTo)],
      less: less,
    ),
  );

  static AppTheme _dark(
    String id,
    String name, {
    required int paper,
    required int ink,
    required int glass,
    required int ground,
    required int groundTo,
  }) => AppTheme._(
    id,
    name,
    (less) => GlassLook.night(
      page: PageColours(paper: Color(paper), ink: Color(ink), dark: true),
      glass: Color(glass),
      desk: [Color(ground), Color(groundTo)],
      less: less,
    ),
  );

  /// The first one is what the app looks like until another is chosen.
  static final all = [
    AppTheme._('glass', 'Glass', (less) => less ? GlassLook.plain : GlassLook.light),
    _light(
      'white',
      'White',
      paper: 0xFFFFFFFF,
      ink: 0xFF000000,
      soft: 0xFF45484F,
      accent: 0xFF1D1F24,
      ground: 0xFFF4F5F7,
      groundTo: 0xFFE6E8EC,
    ),
    _dark(
      'black',
      'Black',
      paper: 0xFF000000,
      ink: 0xFFF5F5F5,
      glass: 0xFF2A2B2F,
      ground: 0xFF0E0F11,
      groundTo: 0xFF1A1B1F,
    ),
    _dark(
      'grey',
      'Dark grey',
      paper: 0xFF242424,
      ink: 0xFFE2E2E2,
      glass: 0xFF45474D,
      ground: 0xFF323439,
      groundTo: 0xFF3C3F45,
    ),
    _light(
      'cyan',
      'Cyan',
      paper: 0xFFDDF6F9,
      ink: 0xFF06333B,
      soft: 0xFF2C5A63,
      accent: 0xFF006674,
      ground: 0xFFB4E6EE,
      groundTo: 0xFFD3EFEA,
    ),
    _light(
      'sepia',
      'Sepia',
      paper: 0xFFF8EDD9,
      ink: 0xFF3A2814,
      soft: 0xFF65503A,
      accent: 0xFF8A4B14,
      ground: 0xFFEBD9B9,
      groundTo: 0xFFF2E3CB,
    ),
    _light(
      'green',
      'Green',
      paper: 0xFFE5F3E1,
      ink: 0xFF12321C,
      soft: 0xFF3C5A44,
      accent: 0xFF1F6B3A,
      ground: 0xFFC4E1C1,
      groundTo: 0xFFDDEBCF,
    ),
    _light(
      'rose',
      'Rose',
      paper: 0xFFFDEBEF,
      ink: 0xFF421424,
      soft: 0xFF6C4050,
      accent: 0xFFA52C55,
      ground: 0xFFF6CDD7,
      groundTo: 0xFFF8DFD9,
    ),
  ];
}

/// The choice, above the whole app.
class ThemeChoice extends InheritedNotifier<ValueNotifier<String>> {
  const ThemeChoice({super.key, required ValueNotifier<String> value, required super.child}) : super(notifier: value);

  static ValueNotifier<String>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeChoice>()?.notifier;
}

/// A little of a theme's page, with a letter on it.
class ThemeSample extends StatelessWidget {
  const ThemeSample(this.theme, {super.key, this.chosen = false, this.size = 28});
  final AppTheme theme;
  final bool chosen;
  final double size;

  @override
  Widget build(BuildContext context) {
    final page = theme.page, look = GlassLook.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: page.paper,
        gradient: page.isNatural ? theme.look().ground : null,
        border: Border.all(
          color: chosen ? look.ink : look.ink.withAlpha(60),
          width: chosen ? 2.5 : 1,
          strokeAlign: BorderSide.strokeAlignOutside,
        ),
      ),
      child: Text(
        'A',
        style: TextStyle(fontSize: size * 0.5, height: 1, fontWeight: FontWeight.w700, color: page.ink),
      ),
    );
  }
}

/// All themes in a row, for the panel with the folders.
class ThemeRow extends StatelessWidget {
  const ThemeRow({super.key});

  @override
  Widget build(BuildContext context) {
    final choice = ThemeChoice.of(context);
    if (choice == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final t in AppTheme.all)
            Semantics(
              button: true,
              selected: t.id == choice.value,
              label: 'Theme ${t.name}',
              excludeSemantics: true,
              child: Tooltip(
                message: t.name,
                child: InkResponse(
                  radius: 20,
                  onTap: () => choice.value = t.id,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: ThemeSample(t, chosen: t.id == choice.value, size: 25),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The same choice while a paper is open.
class ThemeButton extends StatelessWidget {
  const ThemeButton({super.key});

  @override
  Widget build(BuildContext context) {
    final choice = ThemeChoice.of(context);
    if (choice == null) return const SizedBox.shrink();
    return GlassMenuButton<String>(
      tooltip: 'Theme',
      icon: const Icon(Icons.palette_outlined),
      behind: Behind.pages,
      onSelected: (id) => choice.value = id,
      itemBuilder: (_) => [
        for (final t in AppTheme.all)
          PopupMenuItem(
            value: t.id,
            child: Row(
              children: [
                ThemeSample(t, chosen: t.id == choice.value),
                const SizedBox(width: 14),
                Expanded(child: Text(t.name)),
                if (t.id == choice.value) const Icon(Icons.check, size: 20),
              ],
            ),
          ),
      ],
    );
  }
}
