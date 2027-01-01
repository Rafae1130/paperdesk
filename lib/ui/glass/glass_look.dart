import 'dart:math' as math;
import 'dart:ui' show ColorFilter, ImageFilter;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../page_colours.dart';

/// One kind of glass: what it does to the picture behind it, and what lies on it.
class GlassSurface {
  const GlassSurface({
    required this.top,
    required this.bottom,
    required this.solid,
    required this.ink,
    required this.soft,
    required this.radius,
    required this.shine,
    required this.side,
    required this.outline,
    this.shadows = const [],
    this.blur = 0,
    this.saturation = 1,
    this.brightness = 1,
  });

  /// The colour over what is behind, from the upper to the lower edge.
  final Color top, bottom;

  /// In place of the glass while the page moves.
  final Color solid;

  /// Text, and less important text, that can be read on it whatever is behind.
  final Color ink, soft;
  final double radius;

  /// The light edge above and below, the one at the sides, and the thin line around.
  final Color shine, side, outline;
  final List<BoxShadow> shadows;

  /// As in CSS: a standard deviation in pixels, and factors.
  final double blur, saturation, brightness;
  bool get clear => blur > 0;

  /// What happens to the colours behind, with the numbers of CSS's saturate() and brightness(), so that all versions look the same.
  List<double> matrix([double opacity = 1]) {
    final s = saturation, b = brightness;
    List<double> row(int i) => [
      for (final (k, l) in const [0.213, 0.715, 0.072].indexed) b * (l * (1 - s) + (k == i ? s : 0)),
      0,
      0,
    ];
    return [...row(0), ...row(1), ...row(2), 0, 0, 0, opacity, 0];
  }

  ImageFilter filter([double opacity = 1]) => ImageFilter.compose(
    outer: ColorFilter.matrix(matrix(opacity)),
    inner: ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.mirror),
  );
}

/// The colours of the chat beside the paper, made from those of the theme. Its surface is [GlassLook.chat].
class ChatLook {
  ChatLook._(GlassLook l, Color sheet)
    : ink = l.menu.ink,
      soft = l.dark ? Color.lerp(l.menu.soft, _white, 0.5)! : l.menu.soft,
      accentTop = Color.lerp(l.accent, _white, l.dark ? 1 : 0.14)!,
      accent = l.accent,
      onAccent = l.onAccent,
      question = Color.alphaBlend(l.dark ? _white.withAlpha(0x1A) : l.accent.withAlpha(0x29), sheet),
      // Further from the ground than elsewhere, as the paper shines through the chat a little.
      link = Color.lerp(l.link, l.dark ? _white : l.ink, 0.35)!,
      chip = l.link.withAlpha(l.dark ? 0x12 : 0x1F),
      quote = l.dark ? _white.withAlpha(0x17) : l.accent.withAlpha(0x14),
      stripe = l.dark ? l.link : l.accent,
      field = l.dark ? l.field : _white.withAlpha(0xB0),
      fieldEdge = l.menu.ink.withAlpha(l.dark ? 0x2E : 0x3D),
      line = l.line,
      well = l.well,
      error = l.dark ? Color.lerp(l.danger, _white, 0.3)! : l.danger,
      wrong = l.danger.withAlpha(0x21),
      top = l.less ? sheet : Color.lerp(sheet, l.dark ? l.desk.first : l.desk.last, l.dark ? 0.6 : 0.2)!,
      bottom = l.less ? sheet : Color.lerp(sheet, l.desk.first, l.dark ? 1 : 0.4)!,
      _light = l.less
          ? null
          : l.dark
          ? _white.withAlpha(0x0F)
          : l.accent.withAlpha(0x1F);
  factory ChatLook(GlassLook l) => ChatLook._(l, l.menu.solid.withAlpha(255));
  static const _white = Color(0xFFFFFFFF);
  final Color? _light;
  final Color ink, soft;

  /// Buttons: from the upper to the lower edge, and what is written on them.
  final Color accentTop, accent, onAccent;
  final Color question;
  Color get onQuestion => ink;
  Color get questionSoft => soft;

  /// A page number in an answer, and what can be tapped there.
  final Color chip, link;
  Color get onChip => link;

  /// The passage that is asked about, with its stripe.
  final Color quote, stripe;
  Color get onQuote => ink;
  final Color field, fieldEdge, line;

  /// The choice between two: its ground, and the chosen one.
  final Color well;
  Color get chosen => accent;
  Color get onChosen => onAccent;
  final Color error;

  /// A page number whose words are not in the paper.
  final Color wrong;
  Color get onWrong => error;

  BorderRadius get questionShape => const BorderRadius.only(
    topLeft: Radius.circular(17),
    topRight: Radius.circular(17),
    bottomLeft: Radius.circular(17),
    bottomRight: Radius.circular(5),
  );

  /// Its surface, with a soft light in the upper right corner.
  final Color top, bottom;
  Gradient get ground => LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [top, bottom]);
  Gradient? get glow => switch (_light) {
    final c? => RadialGradient(
      center: const Alignment(0.84, -0.96),
      radius: 1,
      colors: [c, c.withAlpha(0)],
      stops: const [0, 0.75],
    ),
    null => null,
  };
}

/// All that decides how the app looks. [light], clear glass over a light ground, is what the user chose from drawings; the others are for the themes in `themes.dart`. Only the user changes it: a device that is set to dark does not.
class GlassLook extends ThemeExtension<GlassLook> {
  const GlassLook._({
    required this.bar,
    required this.menu,
    required this.side,
    required this.card,
    required this.ink,
    required this.soft,
    required this.accent,
    required this.onAccent,
    required this.link,
    required this.danger,
    required this.line,
    required this.well,
    required this.field,
    required this.strip,
    required this.desk,
    this.page = PageColours.natural,
    this.dark = false,
    this.less = false,
  });

  static GlassLook of(BuildContext context) => Theme.of(context).extension<GlassLook>() ?? light;

  /// For the pages of a paper and the marks on them.
  final PageColours page;
  final bool dark;

  /// Made for "Less movement and glass".
  final bool less;

  /// For bars over the page, for menus, for panels at the side, and for the papers of the library.
  final GlassSurface bar, menu, side, card;

  /// The chat has the colours of the theme, as the user wants it. Until January 2027 it was brown in all of them.
  ChatLook get chatLook => _chatLooks[this] ??= ChatLook(this);
  static final _chatLooks = Expando<ChatLook>();
  GlassSurface get chat => GlassSurface(
    top: chatLook.top,
    bottom: chatLook.bottom,
    solid: Color.lerp(chatLook.top, chatLook.bottom, 0.5)!,
    ink: chatLook.ink,
    soft: chatLook.soft,
    radius: menu.radius,
    shine: menu.shine,
    side: menu.side,
    outline: menu.outline,
    shadows: menu.shadows,
  );

  /// On the ground.
  final Color ink, soft;
  final Color accent, onAccent, link, danger, line, well, field;

  /// Right at the top, where a tablet draws its clock, in one colour; the page around the web version has it too.
  final Color strip;

  /// The ground, from the upper left to the lower right corner.
  final List<Color> desk;
  LinearGradient get ground => LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: desk);

  static const light = GlassLook._(
    // The drawing has less white in it (54 to 36 %). Over a black figure text could then not be read.
    bar: GlassSurface(
      top: Color(0xA3FFFFFF),
      bottom: Color(0x8CF0F6FF),
      solid: Color(0xF7F4F8FF),
      ink: Color(0xFF0D1320),
      soft: Color(0xFF0D1320),
      radius: 23,
      blur: 10,
      saturation: 1.9,
      shine: Color(0xFFFFFFFF),
      side: Color(0xB0FFFFFF),
      outline: Color(0x33192850),
      shadows: [
        BoxShadow(color: Color(0x3D192850), blurRadius: 32, offset: Offset(0, 12)),
        BoxShadow(color: Color(0x1F192850), blurRadius: 6, offset: Offset(0, 2)),
      ],
    ),
    menu: GlassSurface(
      top: Color(0xC7FFFFFF),
      bottom: Color(0xB8F4F8FF),
      solid: Color(0xFAF8FAFF),
      ink: Color(0xFF0D1320),
      soft: Color(0xFF2B3446),
      radius: 26,
      blur: 14,
      saturation: 1.9,
      shine: Color(0xFFFFFFFF),
      side: Color(0xB0FFFFFF),
      outline: Color(0x33192850),
      shadows: [
        BoxShadow(color: Color(0x42192850), blurRadius: 32, offset: Offset(0, 12)),
        BoxShadow(color: Color(0x1F192850), blurRadius: 6, offset: Offset(0, 2)),
      ],
    ),
    side: GlassSurface(
      top: Color(0xADFFFFFF),
      bottom: Color(0x8FF6F9FF),
      solid: Color(0xFFF4F7FF),
      ink: Color(0xFF0D1320),
      soft: Color(0xFF414B5D),
      radius: 26,
      shine: Color(0xFFFFFFFF),
      side: Color(0xB0FFFFFF),
      outline: Color(0x26192850),
      shadows: [BoxShadow(color: Color(0x2E192850), blurRadius: 20, offset: Offset(0, 6))],
    ),
    card: GlassSurface(
      top: Color(0xB5FFFFFF),
      bottom: Color(0xB5FFFFFF),
      solid: Color(0xFFF7F8FE),
      ink: Color(0xFF0D1320),
      soft: Color(0xFF414B5D),
      radius: 20,
      shine: Color(0xD0FFFFFF),
      side: Color(0xD0FFFFFF),
      outline: Color(0x0F192850),
    ),
    ink: Color(0xFF0D1320),
    soft: Color(0xFF414B5D),
    accent: Color(0xFF0058D4),
    onAccent: Color(0xFFFFFFFF),
    link: Color(0xFF003F8C),
    danger: Color(0xFF8A0F18),
    line: Color(0x2B142346),
    well: Color(0x1C1E3264),
    field: Color(0xB0FFFFFF),
    strip: Color(0xFFD3DFF6),
    desk: [Color(0xFFC9DCF7), Color(0xFFDCD9F6), Color(0xFFF5DFE2), Color(0xFFFBE9D3)],
  );

  /// For "Less movement and glass": flat colours with a thin line around them, no light, shadow or blur.
  static const plain = GlassLook._(
    less: true,
    bar: GlassSurface(
      top: Color(0xFFFFFFFF),
      bottom: Color(0xFFFFFFFF),
      solid: Color(0xFFFFFFFF),
      ink: Color(0xFF0D1320),
      soft: Color(0xFF0D1320),
      radius: 23,
      shine: Color(0x00FFFFFF),
      side: Color(0x00FFFFFF),
      outline: Color(0x59192850),
    ),
    menu: GlassSurface(
      top: Color(0xFFFFFFFF),
      bottom: Color(0xFFFFFFFF),
      solid: Color(0xFFFFFFFF),
      ink: Color(0xFF0D1320),
      soft: Color(0xFF2B3446),
      radius: 26,
      shine: Color(0x00FFFFFF),
      side: Color(0x00FFFFFF),
      outline: Color(0x59192850),
    ),
    side: GlassSurface(
      top: Color(0xFFFFFFFF),
      bottom: Color(0xFFFFFFFF),
      solid: Color(0xFFFFFFFF),
      ink: Color(0xFF0D1320),
      soft: Color(0xFF414B5D),
      radius: 26,
      shine: Color(0x00FFFFFF),
      side: Color(0x00FFFFFF),
      outline: Color(0x40192850),
    ),
    card: GlassSurface(
      top: Color(0xFFFFFFFF),
      bottom: Color(0xFFFFFFFF),
      solid: Color(0xFFFFFFFF),
      ink: Color(0xFF0D1320),
      soft: Color(0xFF414B5D),
      radius: 20,
      shine: Color(0x00FFFFFF),
      side: Color(0x00FFFFFF),
      outline: Color(0x40192850),
    ),
    ink: Color(0xFF0D1320),
    soft: Color(0xFF414B5D),
    accent: Color(0xFF0058D4),
    onAccent: Color(0xFFFFFFFF),
    link: Color(0xFF003F8C),
    danger: Color(0xFF8A0F18),
    line: Color(0x2B142346),
    well: Color(0x1C1E3264),
    field: Color(0xFFFFFFFF),
    strip: Color(0xFFD3DFF6),
    desk: [Color(0xFFEDEFF4), Color(0xFFEDEFF4)],
  );

  /// [light] with other colours.
  factory GlassLook.tinted({
    required PageColours page,
    required Color ink,
    required Color soft,
    required Color accent,
    required List<Color> desk,
    required bool less,
  }) {
    final sheet = Color.lerp(page.paper, const Color(0xFFFFFFFF), 0.6)!, from = less ? plain : light;
    // A little denser than clear glass, as coloured ink is not as dark as black: it must be legible over a dark picture too.
    final more = ink == const Color(0xFF000000) ? 0 : 0x10;
    int dense(Color c, int by) => math.min(255, (c.a * 255).round() + by);
    GlassSurface dyed(GlassSurface s, [int by = 0]) => GlassSurface(
      top: sheet.withAlpha(less ? 255 : dense(s.top, by)),
      bottom: sheet.withAlpha(less ? 255 : dense(s.bottom, by)),
      solid: sheet.withAlpha((s.solid.a * 255).round()),
      ink: ink,
      soft: s.soft == s.ink ? ink : soft,
      radius: s.radius,
      shine: s.shine,
      side: s.side,
      outline: ink.withAlpha((s.outline.a * 255).round()),
      shadows: [
        for (final b in s.shadows)
          BoxShadow(color: ink.withAlpha((b.color.a * 255).round()), blurRadius: b.blurRadius, offset: b.offset),
      ],
      blur: s.blur,
      saturation: s.saturation,
    );
    return GlassLook._(
      page: page,
      less: less,
      bar: dyed(from.bar, more),
      menu: dyed(from.menu, 2 * more),
      side: dyed(from.side),
      card: dyed(from.card),
      ink: ink,
      soft: soft,
      accent: accent,
      onAccent: const Color(0xFFFFFFFF),
      link: accent,
      danger: const Color(0xFF8A0F18),
      line: ink.withAlpha(0x2B),
      well: ink.withAlpha(0x1C),
      field: sheet.withAlpha(less ? 255 : 0xB0),
      strip: desk.first,
      desk: less ? [desk.first, desk.first] : desk,
    );
  }

  /// Dark glass over a dark ground. What is chosen is light there.
  factory GlassLook.night({
    required PageColours page,
    required Color glass,
    required List<Color> desk,
    required bool less,
  }) {
    const white = Color(0xFFFFFFFF), ink = Color(0xFFF2F3F5), soft = Color(0xFFC8CBD2);
    final low = Color.lerp(glass, desk.first, 0.5)!, flat = Color.lerp(glass, desk.first, 0.35)!;
    GlassSurface surface(GlassSurface s, int top, int bottom, int solid, double brightness, int shadow) => GlassSurface(
      top: less ? flat : glass.withAlpha(top),
      bottom: less ? flat : low.withAlpha(bottom),
      solid: less ? flat : flat.withAlpha(solid),
      ink: ink,
      soft: soft,
      radius: s.radius,
      shine: white.withAlpha(less ? 0 : 0x4D),
      side: white.withAlpha(less ? 0 : 0x1F),
      outline: less ? white.withAlpha(0x40) : const Color(0x73000000),
      shadows: [
        if (!less && shadow > 0)
          BoxShadow(color: const Color(0xFF000000).withAlpha(shadow), blurRadius: 30, offset: const Offset(0, 10)),
      ],
      blur: less ? 0 : s.blur,
      saturation: s.saturation,
      brightness: brightness,
    );
    return GlassLook._(
      page: page,
      dark: true,
      less: less,
      bar: surface(light.bar, 0xDC, 0xDC, 0xF7, 0.62, 0x6B),
      menu: surface(light.menu, 0xE0, 0xE0, 0xFA, 0.62, 0x73),
      side: surface(light.side, 0x99, 0x8C, 0xFF, 1, 0x59),
      card: surface(light.card, 0x99, 0x99, 0xFF, 1, 0),
      ink: ink,
      soft: soft,
      accent: const Color(0xFFECEDF0),
      onAccent: const Color(0xFF131417),
      link: const Color(0xFFA9CBFF),
      danger: const Color(0xFFFFB3AB),
      line: white.withAlpha(0x2B),
      well: const Color(0x52000000),
      field: const Color(0x5C000000),
      strip: desk.first,
      desk: less ? [desk.first, desk.first] : desk,
    );
  }

  /// The same look for everything that Flutter's own widgets draw.
  ThemeData get theme {
    final solid = menu.solid.withAlpha(255);
    final colours = ColorScheme.fromSeed(seedColor: accent, brightness: dark ? Brightness.dark : Brightness.light)
        .copyWith(
          primary: accent,
          onPrimary: onAccent,
          secondaryContainer: accent,
          onSecondaryContainer: onAccent,
          surface: strip,
          onSurface: ink,
          onSurfaceVariant: soft,
          surfaceContainerLowest: solid,
          surfaceContainerLow: solid,
          surfaceContainer: Color.alphaBlend(well, strip),
          surfaceContainerHigh: solid,
          surfaceContainerHighest: Color.alphaBlend(line, solid),
          outlineVariant: line,
          error: danger,
        );
    final usual = _theme(this, colours, raised: solid, weak: menu.soft, chosen: accent, onChosen: onAccent);
    return less ? usual.copyWith(pageTransitionsTheme: _atOnce) : usual;
  }

  /// [raised] is what lies above all, such as menus and questions, with [weak] for what only tells something there, and [chosen] the row of a list that is in use.
  static ThemeData _theme(
    GlassLook look,
    ColorScheme colours, {
    required Color raised,
    required Color weak,
    required Color chosen,
    required Color onChosen,
  }) {
    final ink = colours.onSurface, soft = colours.onSurfaceVariant;
    RoundedRectangleBorder round(double r) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
    final usual = ThemeData(
      // A browser would fetch its usual font from the internet, which fails offline.
      fontFamily: kIsWeb ? 'Liberation Sans' : null,
      colorScheme: colours,
      extensions: [look],
      scaffoldBackgroundColor: colours.surface,
      // An iPad's status bar cannot follow a top bar that changes its colour while the list below scrolls.
      appBarTheme: const AppBarTheme(scrolledUnderElevation: kIsWeb ? 0 : null),
      dialogTheme: DialogThemeData(backgroundColor: raised, shape: round(28)),
      drawerTheme: DrawerThemeData(backgroundColor: raised),
      cardTheme: CardThemeData(shape: round(look.card.radius)),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colours.primary,
        foregroundColor: colours.onPrimary,
        shape: const StadiumBorder(),
        elevation: 4,
      ),
      tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
    );
    // These take the place of the usual style instead of adding to it, so they need the font as well.
    TextStyle text(double size, Color colour, [FontWeight? weight]) =>
        usual.textTheme.bodyMedium!.copyWith(fontSize: size, color: colour, fontWeight: weight);
    return usual.copyWith(
      listTileTheme: ListTileThemeData(
        shape: round(18),
        selectedColor: onChosen,
        selectedTileColor: chosen,
        subtitleTextStyle: text(13, soft),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: raised,
        shape: round(look.menu.radius),
        // A row that only tells something, such as the time of the last sync, is no weaker than other small text.
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => text(14, states.contains(WidgetState.disabled) ? weak : ink, FontWeight.w500),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: raised,
        contentTextStyle: text(14, ink),
        shape: round(23),
        elevation: 6,
      ),
    );
  }

  static final _atOnce = PageTransitionsTheme(builders: {for (final p in TargetPlatform.values) p: const _AtOnce()});

  /// For all that is in the chat, its menus and questions too, so that its own widgets need not know these colours. The question is a
  /// `primaryContainer`, a page number in an answer a `secondaryContainer`, the passage that is asked about a `tertiaryContainer`.
  ThemeData get chatTheme => _chatThemes[this] ??= _chatTheme();
  static final _chatThemes = Expando<ThemeData>();
  ThemeData _chatTheme() {
    final c = chatLook, ground = chat.solid;
    Color on(Color tint) => Color.alphaBlend(tint, ground);
    final raised = dark ? Color.alphaBlend(const Color(0x14FFFFFF), ground) : menu.solid.withAlpha(255);
    final usual = _theme(
      this,
      ColorScheme.fromSeed(seedColor: accent, brightness: dark ? Brightness.dark : Brightness.light).copyWith(
        primary: c.stripe,
        onPrimary: c.onAccent,
        primaryContainer: c.question,
        onPrimaryContainer: c.onQuestion,
        secondaryContainer: on(c.chip),
        onSecondaryContainer: c.onChip,
        tertiaryContainer: on(c.quote),
        onTertiaryContainer: c.onQuote,
        surface: ground,
        onSurface: c.ink,
        onSurfaceVariant: c.soft,
        surfaceContainerLowest: on(c.field),
        surfaceContainerLow: raised,
        surfaceContainer: raised,
        surfaceContainerHigh: raised,
        surfaceContainerHighest: on(line),
        outline: c.soft,
        outlineVariant: on(c.line),
        error: c.error,
        errorContainer: on(c.wrong),
        onErrorContainer: c.onWrong,
      ),
      raised: raised,
      weak: c.soft,
      chosen: c.question,
      onChosen: c.onQuestion,
    );
    return usual.copyWith(
      dividerColor: on(c.line),
      dividerTheme: DividerThemeData(color: on(c.line)),
      canvasColor: ground, // what a button without a colour of its own is drawn on
      textTheme: usual.textTheme.apply(bodyColor: c.ink, displayColor: c.ink),
      iconTheme: IconThemeData(color: c.ink),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: c.stripe,
        selectionColor: c.stripe.withAlpha(90),
        selectionHandleColor: c.stripe,
      ),
    );
  }

  @override
  GlassLook copyWith() => this;
  @override
  GlassLook lerp(GlassLook? other, double t) => t < 0.5 || other == null ? this : other;
}

/// Another screen is there at once.
class _AtOnce extends PageTransitionsBuilder {
  const _AtOnce();

  @override
  Duration get transitionDuration => Duration.zero;
  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T>? route,
    BuildContext? context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget? child,
  ) => child!;
}

/// How well [text] can be read on [ground], from 1 to 21; 4.5 is the usual demand. Both without transparency.
double contrast(Color text, Color ground) {
  final a = text.computeLuminance(), b = ground.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}
