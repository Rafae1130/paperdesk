import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/platform/wheel.dart';
import 'package:paperdesk/ui/glass/genie.dart';
import 'package:paperdesk/ui/glass/glass.dart';
import 'package:paperdesk/ui/glass/themes.dart';
import 'package:paperdesk/ui/glass/glass_menu.dart';
import 'package:paperdesk/ui/glass/screen_route.dart';
import 'package:paperdesk/ui/glass/side_panel.dart';
import 'package:paperdesk/ui/glass/spring.dart';
import 'package:paperdesk/ui/glass/tool_bar.dart';
import 'package:paperdesk/ui/glass/writing_room.dart';
import 'package:paperdesk/ui/options_card.dart';
import 'package:paperdesk/ui/pages_control.dart';
import 'package:paperdesk/ui/reader_controller.dart';

/// The colour that [s] has over [behind], at its upper and its lower edge, as the graphics chip computes it.
List<Color> over(GlassSurface s, Color behind) {
  final m = s.matrix(), c = [behind.r, behind.g, behind.b];
  double one(int row) =>
      (m[row * 5] * c[0] + m[row * 5 + 1] * c[1] + m[row * 5 + 2] * c[2] + m[row * 5 + 4]).clamp(0.0, 1.0);
  final glass = s.clear ? Color.from(alpha: 1, red: one(0), green: one(1), blue: one(2)) : behind;
  return [
    for (final tint in [s.top, s.bottom]) Color.alphaBlend(tint, glass),
  ];
}

void main() {
  group('text can be read', () {
    const behind = {
      'a white page': Color(0xFFFFFFFF),
      'a black figure': Color(0xFF000000),
      'a highlight': Color(0xFFFFDC4D),
    };
    for (final (name, look) in [for (final t in AppTheme.all) (t.name, t.look)]) {
      for (final MapEntry(key: what, value: colour) in behind.entries) {
        test('on $name glass over $what', () {
          // A dark theme leaves photos as they are, and so white; the others tint all.
          final shown = look.dark ? colour : Color(look.page.shown(colour.toARGB32()));
          for (final (s, inks) in [
            (look.bar, [look.bar.ink, look.bar.soft]),
            (look.menu, [look.menu.ink, look.menu.soft, look.link, look.danger]),
          ]) {
            for (final ground in [...over(s, shown), Color.alphaBlend(s.solid, shown)]) {
              for (final ink in inks) {
                expect(contrast(ink, ground), greaterThanOrEqualTo(4.5), reason: '$ink on $ground');
              }
            }
          }
        });
      }

      test('on the $name ground, its panels and cards', () {
        for (final ground in [...look.desk, look.strip]) {
          for (final s in [look.side, look.card]) {
            for (final g in over(s, ground)) {
              expect(contrast(s.ink, g), greaterThanOrEqualTo(4.5), reason: '$g');
              expect(contrast(s.soft, g), greaterThanOrEqualTo(4.5), reason: '$g');
            }
          }
          expect(contrast(look.soft, ground), greaterThanOrEqualTo(4.5), reason: '$ground');
        }
        expect(contrast(look.onAccent, look.accent), greaterThanOrEqualTo(4.5));
      });

      test('in the chat of the $name theme', () {
        final c = look.chatLook, light = c.glow.colors.first;
        // It covers most of the paper, which is black or white there at worst.
        final behind = [const Color(0xFF000000), const Color(0xFFFFFFFF)];
        for (final ground in [
          for (final own in [look.chat.top, look.chat.bottom, Color.alphaBlend(light, look.chat.top)])
            for (final b in behind) Color.lerp(b, own, SidePanel.chatOpacity)!,
        ]) {
          for (final ink in [c.ink, c.soft, c.link, c.error]) {
            expect(contrast(ink, ground), greaterThanOrEqualTo(4.5), reason: '$ink on $ground');
          }
          expect(contrast(c.onChip, Color.alphaBlend(c.chip, ground)), greaterThanOrEqualTo(4.5), reason: 'c.onChip');
          expect(
            contrast(c.onQuote, Color.alphaBlend(c.quote, ground)),
            greaterThanOrEqualTo(4.5),
            reason: 'c.onQuote',
          );
          expect(contrast(c.soft, Color.alphaBlend(c.field, ground)), greaterThanOrEqualTo(4.5), reason: 'c.soft');
        }
        expect(contrast(c.onQuestion, c.question), greaterThanOrEqualTo(4.5), reason: 'c.onQuestion');
        expect(contrast(c.questionSoft, c.question), greaterThanOrEqualTo(4.5), reason: 'c.questionSoft');
        expect(contrast(c.onChosen, c.chosen), greaterThanOrEqualTo(4.5), reason: 'c.onChosen');
        final theme = look.chatTheme.colorScheme;
        for (final (ink, ground) in [
          (theme.onSurface, theme.surface),
          (theme.onSurfaceVariant, theme.surfaceContainerHigh),
          (theme.onSurfaceVariant, theme.surfaceContainerLowest),
          (theme.primary, theme.surface),
          (theme.onPrimary, theme.primary),
          (theme.onPrimaryContainer, theme.primaryContainer),
          (theme.onSecondaryContainer, theme.secondaryContainer),
          (theme.onTertiaryContainer, theme.tertiaryContainer),
          (theme.error, theme.surface),
          (theme.onErrorContainer, theme.errorContainer),
          (theme.onSurfaceVariant, theme.primaryContainer), // the chosen chat of the list
        ]) {
          expect(contrast(ink, ground), greaterThanOrEqualTo(4.5), reason: '$ink on $ground');
        }
        for (final ground in [c.accentTop, c.accent]) {
          expect(contrast(c.onAccent, ground), greaterThanOrEqualTo(4.5));
        }
      });

      test('with the colours of the $name theme', () {
        final c = look.theme.colorScheme;
        for (final (ink, ground) in [
          (c.onSurface, c.surface),
          (c.onSurfaceVariant, c.surfaceContainerHigh),
          (c.primary, c.surfaceContainerHigh),
          (c.onPrimary, c.primary),
          (c.error, c.surfaceContainerHigh),
          (c.onSurface, c.surfaceContainer),
        ]) {
          expect(contrast(ink, ground), greaterThanOrEqualTo(4.5), reason: '$ink on $ground');
        }
      });
    }
  });

  test('a spring that is turned round half-way keeps its place and speed', () {
    final there = GlassSprings.towards(GlassSprings.panel, 0, 1, 0);
    final x = there.x(0.12), v = there.dx(0.12), back = GlassSprings.towards(GlassSprings.panel, x, 0, v);
    expect(x, inInclusiveRange(0.1, 0.9));
    expect(back.x(0), closeTo(x, 1e-6));
    expect(back.dx(0), closeTo(v, 1e-6));
    expect(back.x(0.02), greaterThan(x), reason: 'it still moves on a little');
    expect(back.x(3), 0);
    expect(back.isDone(3), isTrue);
  });

  testWidgets('the tools make room when the page is scrolled on, and come back', (t) async {
    final motion = PageMotion();
    addTearDown(motion.dispose);
    motion
      ..scrolled(0)
      ..scrolled(40);
    expect((motion.moving.value, motion.small.value), (true, true));
    motion.scrolled(20);
    expect(motion.small.value, isFalse, reason: 'near the top they are always there');
    motion
      ..scrolled(400)
      ..scrolled(380);
    expect(motion.small.value, isTrue, reason: 'a little way back is not meant');
    motion.scrolled(350);
    expect(motion.small.value, isFalse);
    motion.hold();
    await t.pump(const Duration(seconds: 1));
    expect(motion.moving.value, isTrue, reason: 'the pen is still down');
    motion.release();
    await t.pump(const Duration(seconds: 1));
    expect(motion.moving.value, isFalse);
  });

  final less = ValueNotifier(false);
  setUp(() => less.value = false);

  Widget app(Widget child, {PageMotion? motion}) => MaterialApp(
    theme: GlassLook.light.theme,
    builder: (context, screen) => ValueListenableBuilder(
      valueListenable: less,
      builder: (context, on, _) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: on),
        child: screen!,
      ),
    ),
    home: Scaffold(
      body: motion == null ? child : GlassScope(motion: motion, child: child),
    ),
  );
  bool blurs(WidgetTester t) => t.widget<BackdropFilter>(find.byType(BackdropFilter).first).enabled;
  double plain(WidgetTester t) => t
      .widget<FadeTransition>(
        find.descendant(of: find.byType(AnimatedOpacity).first, matching: find.byType(FadeTransition)),
      )
      .opacity
      .value;

  testWidgets('glass is plain while the page moves, and becomes clear softly', (t) async {
    final motion = PageMotion();
    addTearDown(motion.dispose);
    await t.pumpWidget(
      app(
        motion: motion,
        Glass(surface: GlassLook.light.bar, child: const Text('bar')),
      ),
    );
    expect((blurs(t), plain(t)), (true, 0));
    motion.scrolled(10);
    await t.pump();
    await t.pump();
    expect((blurs(t), plain(t)), (false, 1), reason: 'at once');
    await t.pump(PageMotion.rest);
    await t.pump(const Duration(milliseconds: 1));
    await t.pump(const Duration(milliseconds: 125));
    expect(blurs(t), isTrue);
    expect(plain(t), inExclusiveRange(0, 1));
    await t.pump(const Duration(milliseconds: 200));
    expect(plain(t), 0);
  });

  testWidgets('no blur on a device that is set to less movement', (t) async {
    final glass = Glass(surface: GlassLook.light.bar, child: const Text('bar'));
    await t.pumpWidget(app(glass));
    less.value = true;
    await t.pump();
    expect(blurs(t), isFalse);
    less.value = false;
    await t.pump();
    expect(blurs(t), isTrue);
  });

  /// How large the menu is now, as a part of its full size.
  double grown(WidgetTester t) => t
      .widget<Transform>(find.ancestor(of: find.byType(IntrinsicWidth), matching: find.byType(Transform)).first)
      .transform
      .storage[0];

  Widget menu(void Function(String) chosen) => Align(
    alignment: Alignment.topRight,
    child: GlassMenuButton<String>(
      tooltip: 'More',
      onSelected: chosen,
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'a', child: Text('Rename')),
        PopupMenuDivider(),
        PopupMenuItem(value: 'b', child: Text('Tags')),
      ],
    ),
  );

  testWidgets('a menu grows out of its button, and tells what was chosen', (t) async {
    final chosen = <String>[];
    await t.pumpWidget(app(menu(chosen.add)));
    await t.tap(find.byTooltip('More'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    final button = t.getRect(find.byTooltip('More')), small = grown(t);
    expect(small, inExclusiveRange(0.1, 0.9));
    await t.pumpAndSettle();
    expect(grown(t), 1);
    final pane = t.getRect(find.byType(IntrinsicWidth));
    expect(pane.top, greaterThanOrEqualTo(button.bottom));
    expect(pane.right, closeTo(button.right, 8));
    await t.tap(find.text('Tags'));
    await t.pumpAndSettle();
    expect(chosen, ['b']);
    expect(find.text('Tags'), findsNothing);
  });

  test('the shadow of a bar stays above the web version\'s pages', () {
    for (final look in [GlassLook.light]) {
      for (final (surface, room) in [
        (look.bar, const EdgeInsets.symmetric(horizontal: 14, vertical: 5)),
        (look.side, const EdgeInsets.fromLTRB(14, 6, 12, 14)),
        (look.chat, const EdgeInsets.fromLTRB(14, 6, 12, 14)),
      ]) {
        final s = tightShadow(surface, room)!, reach = 3 * s.blurSigma;
        expect(s.offset.dy + reach, lessThanOrEqualTo(room.bottom - 0.4));
        expect(reach, lessThanOrEqualTo(room.left - 0.4));
      }
    }
  });

  test('one notch of the wheel is as long on every screen', () {
    const wheel = PointerScrollEvent(scrollDelta: Offset(0, 100 / 1.5));
    expect((fullStep(wheel, 1.5) as PointerScrollEvent).scrollDelta.dy, closeTo(100, 1e-6));
    const pad = PointerScrollEvent(kind: PointerDeviceKind.trackpad, scrollDelta: Offset(0, 10));
    expect(fullStep(pad, 1.5), same(pad));
  });

  test('a row that only tells something can be read too', () {
    for (final look in [for (final t in AppTheme.all) t.look]) {
      final style = look.theme.popupMenuTheme.labelTextStyle!;
      expect(style.resolve({WidgetState.disabled})!.color, look.menu.soft);
      expect(style.resolve({})!.color, look.menu.ink);
    }
  });

  testWidgets('a menu turns round half-way, closing and opening', (t) async {
    await t.pumpWidget(app(menu((_) {})));
    await t.tap(find.byTooltip('More'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 80));
    final at = grown(t);
    await t.tapAt(const Offset(20, 500)); // beside it
    await t.pump();
    expect(grown(t), closeTo(at, 0.15));
    await t.pump(const Duration(milliseconds: 90));
    final back = grown(t);
    await t.tap(find.byTooltip('More'));
    await t.pump();
    await t.pump();
    expect(find.byType(IntrinsicWidth), findsOneWidget, reason: 'the old one is gone');
    expect(grown(t), closeTo(back, 0.15), reason: 'not from the beginning');
    await t.pumpAndSettle();
    expect(grown(t), 1);
  });

  test('a movement does not jump after a pause of the device', () {
    final way = Unhurried(GlassSprings.towards(GlassSprings.menu, 0, 1, 0));
    final plain = GlassSprings.towards(GlassSprings.menu, 0, 1, 0);
    expect(way.x(1 / 60), closeTo(plain.x(1 / 60), 1e-6));
    expect(way.x(7 / 60), closeTo(plain.x(2 / 60), 1e-6), reason: 'a pause of 0.1 s counts as one picture');
    expect(way.x(8 / 60), closeTo(plain.x(3 / 60), 1e-6));
    final slow = Unhurried(GlassSprings.towards(GlassSprings.menu, 0, 1, 0));
    for (var i = 1; i <= 10; i++) {
      slow.x(i / 10);
    }
    expect(slow.x(1), closeTo(plain.x(0.85), 1e-6), reason: 'always slow, it is not held up for ever');
  });

  testWidgets('an entry with a tick begins where the others do', (t) async {
    for (final ticked in [false, true]) {
      await t.pumpWidget(
        app(
          GlassMenuButton<int>(
            tooltip: 'More',
            itemBuilder: (_) => [
              const PopupMenuItem(value: 1, child: Text('Rename')),
              tickedMenuItem(ticked: ticked, value: 2, name: 'Never send to an AI'),
            ],
          ),
        ),
      );
      await t.tap(find.byTooltip('More'));
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.text('Never send to an AI')).dx, t.getTopLeft(find.text('Rename')).dx);
      expect(find.byIcon(Icons.check), ticked ? findsOneWidget : findsNothing);
      await t.tapAt(const Offset(20, 500)); // beside it
      await t.pumpAndSettle();
    }
  });

  testWidgets('a menu that is waited for tells the choice only when it is gone', (t) async {
    String? chosen;
    await t.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen = await showGlassMenu(
              context,
              from: const Rect.fromLTWH(600, 10, 40, 40),
              waits: true,
              items: const [PopupMenuItem(value: 'a', child: Text('Black'))],
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    await t.tap(find.text('Black'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 30));
    expect(chosen, isNull);
    expect(grown(t), greaterThan(0.3));
    await t.pumpAndSettle();
    expect(chosen, 'a');
  });

  testWidgets('a window as large as the screen fades, and a swipe from the left edge closes it on an iPad', (t) async {
    await t.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              ScreenRoute<void>(
                builder: (_) => const Scaffold(body: Center(child: Text('All chats'))),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    final seen = t.widget<FadeTransition>(
      find.ancestor(of: find.text('All chats'), matching: find.byType(FadeTransition)).first,
    );
    expect(seen.opacity.value, inExclusiveRange(0, 1));
    final at = t.getCenter(find.text('All chats'));
    await t.pumpAndSettle();
    expect(seen.opacity.value, 1);
    expect(t.getCenter(find.text('All chats')), at, reason: 'nothing is pushed aside');
    await t.flingFrom(const Offset(400, 300), const Offset(200, 0), 900);
    await t.pumpAndSettle();
    expect(find.text('All chats'), findsOneWidget, reason: 'not from the middle');
    await t.flingFrom(const Offset(6, 300), const Offset(200, 0), 900);
    await t.pumpAndSettle();
    expect(find.text('All chats'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('with less movement a menu is there and gone at once', (t) async {
    less.value = true;
    await t.pumpWidget(app(menu((_) {})));
    await t.tap(find.byTooltip('More'));
    await t.pump();
    expect(grown(t), 1);
    double seen() =>
        t.widget<Opacity>(find.ancestor(of: find.text('Rename'), matching: find.byType(Opacity)).first).opacity;
    expect(seen(), 1);
    await t.tapAt(const Offset(20, 500)); // beside it
    await t.pump();
    expect(find.text('Rename'), findsNothing);
  });

  /// What is on the panel; its ground is a piece of glass too.
  final panel = find.byWidgetPredicate((w) => w is Glass && w.behind == Behind.drawn);

  Widget beside({
    required bool floats,
    required void Function(StateSetter) setter,
    List<bool>? told,
    Rect? Function()? button,
    double? Function()? opacity,
  }) {
    var open = false;
    return app(
      StatefulBuilder(
        builder: (context, setState) {
          setter(
            (f) => setState(() {
              f();
              open = !open;
            }),
          );
          return SidePanel(
            open: open,
            floats: floats,
            onOpen: (o) => setState(() {
              told?.add(o);
              open = o;
            }),
            button: button,
            opacity: opacity?.call() ?? SidePanel.listOpacity,
            panel: const Center(child: Text('chat')),
            page: const SizedBox.expand(key: ValueKey('page')),
          );
        },
      ),
    );
  }

  double left(WidgetTester t) => t.getTopLeft(panel).dx;

  /// How much the panel hides of what is below it.
  (double, double) hides(WidgetTester t) {
    final s = t.widget<Glass>(find.byWidgetPredicate((w) => w is Glass && w.behind == Behind.ground)).surface;
    return (s.top.a, s.bottom.a);
  }

  double page(WidgetTester t) => t.getSize(find.byKey(const ValueKey('page'))).width;

  /// The panel is there but has not moved yet: it is first drawn where it cannot be seen.
  Future<void> prepared(WidgetTester t) async {
    await t.pump();
    expect(left(t), greaterThanOrEqualTo(800));
    await t.pump();
    await t.pump();
  }

  testWidgets('a side panel slides in over the page, is caught, and can be thrown away', (t) async {
    final told = <bool>[];
    late StateSetter turn;
    await t.pumpWidget(beside(floats: true, setter: (s) => turn = s, told: told));
    expect(find.text('chat'), findsNothing);

    turn(() {});
    await prepared(t);
    await t.pump(const Duration(milliseconds: 100));
    final half = left(t);
    expect(half, inExclusiveRange(800 - 366 + 20, 800));
    final finger = await t.startGesture(Offset(half + 60, 300));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
    expect(left(t), closeTo(half, 1), reason: 'caught');
    await finger.up();
    await t.pumpAndSettle();
    expect((left(t), told.length), (800 - 366 + 14, 0), reason: 'goes on to where it was going');
    expect(page(t), 800, reason: 'the page keeps its size');
    expect(hides(t), (0.9, 0.9));

    await t.fling(find.text('chat'), const Offset(120, 0), 1500);
    expect(told, [false], reason: 'a third of the way is enough when thrown');
    await t.pumpAndSettle();
    expect(page(t), 800);
    expect(find.text('chat'), findsNothing);

    turn(() {});
    await t.pumpAndSettle();
    await t.timedDrag(find.text('chat'), const Offset(60, 0), const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect((left(t), told.length), (800 - 366 + 14, 1), reason: 'pulled a little and let go: it comes back');
  });

  testWidgets('a panel hides as much of the page as what is on it asks for, also while that goes away', (t) async {
    late StateSetter turn;
    var opacity = 0.95;
    await t.pumpWidget(beside(floats: true, setter: (s) => turn = s, opacity: () => opacity));
    turn(() {});
    await t.pumpAndSettle();
    expect(hides(t), (0.95, 0.95));
    turn(() => opacity = 0.9); // closed, and the reader has nothing more to say about it
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    expect(hides(t), (0.95, 0.95));
    await t.pumpAndSettle();
    turn(() {});
    await t.pumpAndSettle();
    expect(hides(t), (0.9, 0.9), reason: 'something else is on it now');

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(beside(floats: false, setter: (s) => turn = s, opacity: () => 0.95));
    turn(() {});
    await t.pumpAndSettle();
    expect(hides(t), (1, 1), reason: 'not over the page but beside it');
  });

  group('a panel that can be moved', () {
    Widget window({
      required ValueNotifier<Offset?> spot,
      bool floats = true,
      bool moves = true,
      List<bool>? told,
      VoidCallback? tapped,
      ValueNotifier<(double, double?)>? size,
    }) => app(
      ListenableBuilder(
        listenable: Listenable.merge([spot, size]),
        builder: (context, _) => SidePanel(
          open: true,
          width: size?.value.$1 ?? 366,
          high: size?.value.$2,
          onSize: size == null ? null : (wide, high) => size.value = (wide, high ?? size.value.$2),
          floats: floats,
          onOpen: (o) => told?.add(o),
          spot: spot.value,
          onSpot: moves ? (to) => spot.value = to : null,
          panel: Column(
            children: [
              SizedBox(
                height: 56,
                child: Row(
                  children: [
                    const Expanded(child: Text('head')),
                    IconButton(onPressed: tapped ?? () {}, icon: const Icon(Icons.close)),
                  ],
                ),
              ),
              const Expanded(child: Center(child: Text('chat'))),
            ],
          ),
          page: const SizedBox.expand(key: ValueKey('page')),
        ),
      ),
    );
    Rect glass(WidgetTester t) => t.getRect(panel);
    Future<void> drag(WidgetTester t, String what, Offset by) async {
      await t.timedDrag(find.text(what), by, const Duration(milliseconds: 400), warnIfMissed: false);
      await t.pumpAndSettle();
    }

    for (final floats in [true, false]) {
      testWidgets('a keyboard leaves the saved window alone (floats: $floats)', (t) async {
        final spot = ValueNotifier<Offset?>(const Offset(0.4, 0.9));
        final size = ValueNotifier<(double, double?)>((380, 430));
        await t.pumpWidget(window(spot: spot, size: size, floats: floats));
        final home = glass(t), field = t.element(find.text('chat'));
        final change = field.getInheritedWidgetOfExactType<WritingRoom>()!.change;
        change(const WritingView(0, 10));
        await t.pump();
        expect(glass(t), Rect.fromLTWH(home.left, 6, home.width, 62));
        change(const WritingView(180, 260));
        await t.pump();
        expect(glass(t), Rect.fromLTWH(home.left, 186, home.width, 240));
        expect(t.element(find.text('chat')), same(field));
        change(null);
        await t.pump();
        expect(glass(t).height, 240, reason: 'it may be about to be closed');
        await t.pump(const Duration(milliseconds: 260));
        expect(glass(t), home);
        expect(spot.value, const Offset(0.4, 0.9));
        expect(size.value, (380.0, 430.0));
      });
    }

    test('the keyboard leaves room below the top bar, also in portrait', () {
      const home = Rect.fromLTWH(300, 90, 380, 700);
      expect(const WritingView(0, 203).fit(home, 56, 737), const Rect.fromLTWH(300, 0, 380, 147));
      expect(const WritingView(0, 590).fit(home, 56, 1124), const Rect.fromLTWH(300, 0, 380, 534));
    });

    testWidgets('goes where its upper end is dragged, stays on the screen, and comes back into its corner', (t) async {
      final spot = ValueNotifier<Offset?>(null), told = <bool>[];
      await t.pumpWidget(window(spot: spot, told: told));
      final corner = glass(t);
      expect(corner, const Rect.fromLTRB(800 - 366 + 14, 6, 800 - 12, 600 - 14));

      await drag(t, 'head', const Offset(-250, 60));
      final moved = glass(t);
      expect(moved.left, closeTo(corner.left - 250, 20), reason: 'the first few pixels decide that it is a drag');
      expect(moved.top, closeTo(corner.top + 60, 20));
      expect((moved.width, moved.height < corner.height - 100), (corner.width, true), reason: 'a window of its own');
      expect(page(t), 800);

      await drag(t, 'head', const Offset(-900, 900));
      expect((glass(t).left, glass(t).bottom), (14, 600 - 14), reason: 'no further than the edges');
      expect(spot.value, const Offset(0, 1));

      await drag(t, 'head', const Offset(900, -900));
      expect((glass(t), spot.value), (corner, null));
      expect(told, isEmpty, reason: 'it was never closed');
    });

    testWidgets('is where it was put before, also on a screen of another size', (t) async {
      final spot = ValueNotifier<Offset?>(const Offset(0, 1));
      await t.pumpWidget(window(spot: spot));
      expect((glass(t).left, glass(t).bottom), (14, 600 - 14));
      addTearDown(t.view.reset);
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1000, 300);
      await t.pumpAndSettle();
      expect(glass(t), const Rect.fromLTRB(14, 6, 366 - 12, 300 - 14), reason: 'as high as there is room');
    });

    testWidgets('its lower corners make it larger and smaller', (t) async {
      final spot = ValueNotifier<Offset?>(null), size = ValueNotifier<(double, double?)>((366, null));
      await t.pumpWidget(window(spot: spot, size: size));
      final corner = glass(t);
      Future<void> pull(Offset at, Offset by) async {
        await t.timedDragFrom(at, by, const Duration(milliseconds: 300));
        await t.pumpAndSettle();
      }

      // At the edge only its width is free.
      await pull(corner.bottomLeft + const Offset(6, -6), const Offset(-80, -10));
      expect(glass(t), Rect.fromLTRB(corner.left - 80, corner.top, corner.right, corner.bottom));
      expect((size.value, spot.value), ((446, null), null));
      await pull(glass(t).bottomLeft + const Offset(6, -6), const Offset(400, 0));
      expect(glass(t).width, 320 - 26, reason: 'the least that the chat can do with');

      // Pulled up it becomes a window, and then both corners are free.
      await pull(glass(t).bottomLeft + const Offset(6, -6), const Offset(-60, -150));
      expect(spot.value, const Offset(1, 0));
      expect(glass(t), Rect.fromLTRB(corner.right - 354, corner.top, corner.right, corner.bottom - 150));
      await drag(t, 'head', const Offset(-200, 50));
      final window_ = glass(t);
      expect(window_.size, const Size(354, 430));
      await pull(window_.bottomRight - const Offset(6, 6), const Offset(50, 30));
      expect(glass(t), Rect.fromLTRB(window_.left, window_.top, window_.right + 50, window_.bottom + 30));
      await pull(glass(t).bottomRight - const Offset(6, 6), const Offset(900, 900));
      expect(glass(t).bottomRight, const Offset(800 - 12, 600 - 14), reason: 'no further than the edges');
      expect(size.value.$1, glass(t).width + 26);

      // The same size again, wherever it is opened.
      final there = glass(t);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(window(spot: spot, size: size));
      expect(glass(t), rectMoreOrLessEquals(there));
    });

    testWidgets('made larger by a corner that is still held, it takes touches on all of it', (t) async {
      var taps = 0;
      final spot = ValueNotifier<Offset?>(const Offset(0.1, 0.2)), size = ValueNotifier<(double, double?)>((366, 400));
      await t.pumpWidget(window(spot: spot, size: size, tapped: () => taps++));
      for (final right in [true, false]) {
        final was = glass(t);
        final finger = await t.startGesture(
          right ? was.bottomRight - const Offset(6, 6) : was.bottomLeft + const Offset(6, -6),
        );
        for (var i = 0; i < 4; i++) {
          await finger.moveBy(Offset(right ? 40 : -5, 10));
          await t.pump();
        }
        final close = t.getCenter(find.byIcon(Icons.close));
        expect(close.dx > was.right, right);
        await t.tapAt(close, pointer: 7);
        await t.pump();
        expect(taps, right ? 1 : 2);
        await finger.up();
        await t.pumpAndSettle();
      }
    });

    testWidgets('while it is carried nothing is laid out or built anew', (t) async {
      await t.pumpWidget(window(spot: ValueNotifier(const Offset(0.5, 0.2)), size: ValueNotifier((366, 400))));
      final there = glass(t), finger = await t.startGesture(t.getCenter(find.text('head')));
      await finger.moveBy(const Offset(-30, 10));
      await t.pump();
      final before = t.renderObject(find.text('chat')) as RenderBox, at = t.getTopLeft(find.text('chat'));
      await finger.moveBy(const Offset(-40, 30));
      expect(before.debugNeedsLayout, isFalse);
      await t.pump();
      expect(t.getTopLeft(find.text('chat')) - at, const Offset(-40, 30));
      await finger.up();
      await t.pumpAndSettle();
      expect(glass(t).size, there.size);
    });

    testWidgets('its buttons can still be pressed, its middle still throws it away', (t) async {
      final told = <bool>[];
      var taps = 0;
      await t.pumpWidget(window(spot: ValueNotifier(const Offset(0.5, 0.5)), told: told, tapped: () => taps++));
      await t.tap(find.byIcon(Icons.close));
      expect(taps, 1);
      await t.fling(find.text('chat'), const Offset(400, 0), 3000);
      expect(told, [false]);
    });

    testWidgets('a page that made room for it gets it back', (t) async {
      final spot = ValueNotifier<Offset?>(null);
      await t.pumpWidget(window(spot: spot, floats: false));
      expect(page(t), 800 - 366);
      await drag(t, 'head', const Offset(-200, 0));
      expect(page(t), 800);
      await drag(t, 'head', const Offset(300, -50));
      expect(page(t), 800 - 366);
    });

    testWidgets('caught by its upper end while it goes away, it is open again', (t) async {
      final told = <bool>[];
      var open = true;
      late StateSetter set;
      await t.pumpWidget(
        app(
          StatefulBuilder(
            builder: (context, s) {
              set = s;
              return SidePanel(
                open: open,
                onOpen: (o) => s(() {
                  told.add(o);
                  open = o;
                }),
                onSpot: (_) {},
                panel: const Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(height: 56, child: Text('head')),
                ),
                page: const SizedBox.expand(key: ValueKey('page')),
              );
            },
          ),
        ),
      );
      set(() => open = false);
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      await drag(t, 'head', const Offset(-120, 40));
      expect(told, [true]);
      expect(find.text('head'), findsOneWidget);
    });

    testWidgets('the list of marks comes in its place while it is held: the list is at the edge', (t) async {
      final spot = ValueNotifier<Offset?>(null);
      await t.pumpWidget(window(spot: spot));
      final there = glass(t), finger = await t.startGesture(t.getCenter(find.text('head')));
      await finger.moveBy(const Offset(-150, 50));
      await finger.moveBy(const Offset(-50, 20));
      await t.pump();
      expect(glass(t).left, lessThan(there.left - 100));
      await t.pumpWidget(window(spot: ValueNotifier(null), moves: false));
      await finger.moveBy(const Offset(-50, 20));
      await finger.up();
      await t.pumpAndSettle();
      expect((glass(t), spot.value), (there, null));
    });

    testWidgets('only if it is meant to be', (t) async {
      final told = <bool>[];
      await t.pumpWidget(window(spot: ValueNotifier(null), moves: false, told: told));
      final there = glass(t);
      await drag(t, 'head', const Offset(-200, 100));
      expect(glass(t), there);
      expect(told, isEmpty);
    });
  });

  test('on its way into a button the edge that is nearer goes ahead, and all of it ends there', () {
    const from = Rect.fromLTRB(700, 60, 1100, 760), button = Rect.fromLTRB(1000, 8, 1040, 48);
    Rect edges(double t) => MatrixUtils.transformRect(genie(from, button, t), from);
    Offset at(double t, Offset p) => MatrixUtils.transformPoint(genie(from, button, t), p);
    expect(edges(0), rectMoreOrLessEquals(from, epsilon: 1e-6));
    expect(edges(1), rectMoreOrLessEquals(button, epsilon: 1e-6));
    final wide = at(0.4, from.topRight).dx - at(0.4, from.topLeft).dx;
    expect(wide, lessThan(0.6 * (at(0.4, from.bottomRight).dx - at(0.4, from.bottomLeft).dx)));
    var last = from.bottom + 1;
    for (var t = 0.0; t <= 1; t += 0.05) {
      final y = at(t, from.bottomLeft).dy;
      expect(y, lessThanOrEqualTo(last + 1e-6), reason: 'without going back');
      last = y;
      for (final v in genie(from, const Rect.fromLTWH(900, 400, 30, 20), t).storage) {
        expect(v.isFinite, isTrue);
      }
    }
  });

  testWidgets('closed by its button it goes into that, and can be opened again on the way', (t) async {
    late StateSetter turn;
    const button = Rect.fromLTWH(600, 0, 40, 40);
    await t.pumpWidget(beside(floats: true, setter: (s) => turn = s, button: () => button));
    turn(() {});
    await t.pumpAndSettle();
    final there = t.getRect(panel);
    turn(() {});
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    final now = t.getRect(panel);
    expect(now.width, lessThan(there.width * 0.7));
    expect(now.left, greaterThan(300));
    turn(() {});
    await t.pumpAndSettle();
    expect(t.getRect(panel), there);
    turn(() {});
    await t.pumpAndSettle();
    expect(panel, findsNothing);
  });

  testWidgets('a page that makes room does so in step with the panel', (t) async {
    late StateSetter turn;
    await t.pumpWidget(beside(floats: false, setter: (s) => turn = s));
    for (final there in [true, false]) {
      turn(() {});
      if (there) await prepared(t);
      for (var i = 0; i < 60 && t.any(panel); i++) {
        // The page does not follow where the panel swings a little beyond its place.
        expect(page(t), closeTo((left(t) - 14).clamp(800 - 366, 800), 0.01));
        await t.pump(const Duration(milliseconds: 16));
      }
      await t.pumpAndSettle();
      expect(page(t), there ? 800 - 366 : 800);
    }
    expect(panel, findsNothing);
  });

  testWidgets('with less movement a panel is there and gone at once, and nothing shows through', (t) async {
    less.value = true;
    late StateSetter turn;
    await t.pumpWidget(beside(floats: true, setter: (s) => turn = s));
    turn(() {});
    await t.pump();
    expect(left(t), 800 - 366 + 14);
    expect(hides(t), (1, 1));
    turn(() {});
    await t.pump();
    await t.pump();
    expect(panel, findsNothing);
  });

  testWidgets('a panel does not stay half-way, whatever comes between', (t) async {
    late StateSetter turn;
    await t.pumpWidget(beside(floats: true, setter: (s) => turn = s));
    turn(() {});
    await prepared(t);
    await t.pump(const Duration(milliseconds: 100));
    less.value = true;
    await t.pump();
    expect(left(t), 800 - 366 + 14, reason: 'the switch ends a movement at once');
    less.value = false;
    await t.pump();

    // Closed by the button while a finger holds it, and the finger then goes without having moved.
    final finger = await t.startGesture(Offset(left(t) + 60, 300));
    turn(() {});
    await t.pumpAndSettle();
    await finger.up();
    await t.pumpAndSettle();
    expect(panel, findsNothing);

    // Opened and closed again before it has begun to move.
    turn(() {});
    await t.pump();
    turn(() {});
    await t.pumpAndSettle();
    expect(panel, findsNothing);

    // The screen is turned in the same moment: nothing slides over the new one.
    turn(() {});
    await t.pumpAndSettle();
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(600, 800);
    addTearDown(t.view.reset);
    turn(() {});
    await t.pump();
    await t.pump();
    expect(panel, findsNothing);
  });

  testWidgets('the tool bar shrinks to the tool in use and comes back', (t) async {
    final motion = PageMotion(), page = ValueNotifier<int?>(12), used = <String>[];
    addTearDown(motion.dispose);
    addTearDown(page.dispose);
    ToolChoice tool(String name, {bool on = false}) =>
        (icon: Icons.edit, name: name, hint: '$name tool', on: on, colour: null, onTap: () => used.add(name));
    await t.pumpWidget(
      app(
        motion: motion,
        Align(
          alignment: Alignment.bottomCenter,
          child: GlassToolBar(
            tools: [tool('Read'), tool('Pen', on: true)],
            motion: motion,
            page: page,
            pages: () => 17,
          ),
        ),
      ),
    );
    await t.tap(find.text('Read'));
    expect(used, ['Read']);
    expect(find.text('12 / 17'), findsOneWidget);
    motion
      ..scrolled(0)
      ..scrolled(200);
    await t.pumpAndSettle(const Duration(milliseconds: 20));
    expect(find.text('Read'), findsNothing);
    expect(find.text('Pen'), findsOneWidget);
    await t.tap(find.text('Pen'));
    await t.pumpAndSettle();
    expect(find.text('Read'), findsOneWidget);
    expect(used, ['Read'], reason: 'that was no press on the tool');
  });

  testWidgets('the bar with the colours goes into the button of its tool, and out again', (t) async {
    const button = Rect.fromLTWH(300, 540, 80, 38);
    Widget card({bool? folded = false, int colour = 0xFF1565C0}) => app(
      Align(
        alignment: Alignment.bottomCenter,
        child: OptionsCard(
          BarOptions(
            colours: const [0xFFD32F2F, 0xFF1565C0],
            colour: colour,
            onColour: (_) {},
            width: 2,
            onWidth: (_) {},
            folded: folded,
          ),
          button: () => button,
        ),
      ),
    );
    final bar = find.byType(Slider), frame = const Duration(milliseconds: 16);
    Rect at() => t.getRect(find.byType(Glass));
    double shown() => t.widget<Glass>(find.byType(Glass)).opacity!;
    await t.pumpWidget(card());
    final open = at();
    expect(bar.hitTestable(), findsOneWidget);

    await t.pumpWidget(card(folded: true));
    await t.pump(frame);
    await t.pump(const Duration(milliseconds: 90));
    expect(at().width, inExclusiveRange(open.width * 0.3, open.width * 0.95), reason: 'on its way');
    expect((at().center.dx - button.center.dx).abs(), lessThan((open.center.dx - button.center.dx).abs()));
    expect(bar.hitTestable(), findsNothing, reason: 'it is no longer in the way of the pen');
    // Turned round half-way, it goes on from there.
    final half = at().width;
    await t.pumpWidget(card());
    await t.pump(frame);
    expect(at().width, closeTo(half, open.width * 0.15));
    await t.pumpAndSettle();
    expect(at(), open);
    expect(bar.hitTestable(), findsOneWidget);

    await t.pumpWidget(card(folded: true));
    await t.pump(frame);
    await t.pump(const Duration(milliseconds: 260));
    expect(shown(), 0, reason: 'gone by then');
    await t.pumpAndSettle();
    expect(shown(), 0);
    // The bar of a mark that is selected is there at once, and so it goes.
    await t.pumpWidget(card(folded: null));
    expect((at(), shown()), (open, 1));
    await t.pumpWidget(card(folded: true));
    expect(shown(), 0);

    less.value = true;
    await t.pumpWidget(card());
    await t.pump();
    expect((at(), shown()), (open, 1), reason: 'without a movement');
    await t.pumpWidget(card(folded: true));
    await t.pump();
    expect(shown(), 0);
  });

  testWidgets('a tool shows the colour in use while its bar is put away, as the theme has it', (t) async {
    final motion = PageMotion(), page = ValueNotifier<int?>(1);
    addTearDown(motion.dispose);
    addTearDown(page.dispose);
    for (final (theme, colour) in [
      for (final theme in AppTheme.all)
        for (final colour in ReaderController.inkColours) (theme, colour),
    ]) {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        MaterialApp(
          theme: theme.look.theme,
          home: Scaffold(
            body: GlassToolBar(
              tools: [(icon: Icons.edit, name: 'Pen', hint: 'Pen', on: true, colour: colour, onTap: () {})],
              motion: motion,
              page: page,
              pages: () => 1,
            ),
          ),
        ),
      );
      final dot = find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).border != null,
      );
      final look = t.widget<Container>(dot).decoration! as BoxDecoration;
      expect(look.color, Color(theme.look.page.shown(colour)), reason: theme.name);
      // Around it is what is around the button, which may have the same colour.
      expect(contrast(look.color!, look.border!.top.color), greaterThan(2.9), reason: '${theme.name}, $colour');
    }
  });

  test('both pieces of the tool bar have their full size at the end of the way', () {
    for (final less in [true, false]) {
      expect(fullBar(0, less: less), (opacity: 1.0, scale: 1.0));
      expect(smallBar(1, less: less).scale, 1);
      expect(smallBar(1, less: less).opacity, 1);
      expect(math.max(fullBar(1, less: less).opacity, smallBar(0, less: less).opacity), 0);
    }
  });
}
