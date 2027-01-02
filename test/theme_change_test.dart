import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/ui/glass/glass.dart';
import 'package:paperdesk/ui/glass/later_theme.dart';
import 'package:paperdesk/ui/glass/paper_route.dart';
import 'package:paperdesk/ui/glass/themes.dart';
import 'package:paperdesk/ui/glass/top_bar.dart';
import 'package:paperdesk/ui/page_colours.dart';

/// A theme changes quickly because not all is done at once. Here: what waits for what, and that nothing is forgotten.
void main() {
  final theme = ValueNotifier('glass');
  setUp(() => theme.value = 'glass');

  Widget app(Widget home) => ListenableBuilder(
    listenable: theme,
    builder: (_, home) => MaterialApp(
      theme: AppTheme.of(theme.value).look.theme,
      themeAnimationDuration: Duration.zero,
      builder: (_, screen) => ThemeChoice(value: theme, child: screen!),
      home: home,
    ),
    child: home,
  );

  group('the library under a paper', () {
    var built = 0;
    final library = Builder(
      builder: (context) {
        built++;
        return Text(GlassLook.of(context).dark ? 'dark' : 'light', textDirection: TextDirection.ltr);
      },
    );

    Future<void> openPaper(WidgetTester t) async {
      await t.pumpWidget(app(Scaffold(body: LaterTheme(child: library))));
      unawaited(
        t
            .state<NavigatorState>(find.byType(Navigator))
            .push(
              PaperRoute(
                docId: 'a',
                less: false,
                paper: const Scaffold(body: Text('paper')),
              ),
            ),
      );
      await t.pumpAndSettle();
      expect(find.text('light'), findsNothing);
      built = 0;
    }

    testWidgets('changes at once if it is seen', (t) async {
      await t.pumpWidget(app(Scaffold(body: LaterTheme(child: library))));
      theme.value = 'black';
      await t.pump();
      expect(find.text('dark'), findsOneWidget);
    });

    testWidgets('changes a moment after the paper', (t) async {
      await openPaper(t);
      theme.value = 'black';
      await t.pump();
      expect(built, 0, reason: 'the paper does not wait for it');
      theme.value = 'sepia';
      await t.pump(LaterTheme.wait * 0.6);
      theme.value = 'grey';
      await t.pump();
      await t.pump(LaterTheme.wait * 0.6);
      expect(built, 0, reason: 'one change after another');
      await t.pump(LaterTheme.wait);
      await t.pump();
      expect(built, 1);
      expect(find.text('dark', skipOffstage: false), findsOneWidget);
    });

    testWidgets('is right in its first picture when the paper is closed at once', (t) async {
      await openPaper(t);
      theme.value = 'black';
      await t.pump();
      t.state<NavigatorState>(find.byType(Navigator)).pop();
      await t.pump();
      expect(find.text('dark'), findsOneWidget);
      expect(find.text('light', skipOffstage: false), findsNothing);
      await t.pumpAndSettle();
      expect(built, 1);
    });
  });

  group('with the pages of a paper', () {
    late List<PageColours?> asked;
    late int learnt;
    late Completer<void> drawn;
    setUp(() {
      asked = [];
      learnt = 0;
      pagesAhead = (
        learn: () => learnt++,
        draw: (c) {
          asked.add(c);
          return c == null ? Future.value() : drawn.future;
        },
      );
    });
    tearDown(() => pagesAhead = null);

    Future<void> openMenu(WidgetTester t) async {
      drawn = Completer();
      await t.pumpWidget(app(const Scaffold(body: Center(child: ThemeButton()))));
      await t.tap(find.byTooltip('Theme'));
      await t.pumpAndSettle();
      expect(learnt, 1);
      expect(asked, isEmpty);
    }

    testWidgets('the app changes when they can, and they begin while the finger is still down', (t) async {
      await openMenu(t);
      final finger = await t.startGesture(t.getCenter(find.text('Cyan')));
      await t.pump();
      expect(asked, [AppTheme.of('cyan').page]);
      await finger.up();
      await t.pumpAndSettle();
      expect(find.text('Cyan'), findsNothing);
      expect(asked, [AppTheme.of('cyan').page, AppTheme.of('cyan').page]);
      expect(theme.value, 'glass');
      drawn.complete();
      await t.pump();
      expect(theme.value, 'cyan');
    });

    testWidgets('nothing stays behind when no theme is chosen', (t) async {
      await openMenu(t);
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      expect(asked, [null]);
      expect(theme.value, 'glass');
    });
  });

  testWidgets('a bar is not built anew for a menu, and has its way back only over another screen', (t) async {
    Widget screen() => Scaffold(
      appBar: GlassTopBar(title: const Text('title'), actions: const [ThemeButton()]),
    );
    await t.pumpWidget(app(screen()));
    expect(find.byType(BackButton), findsNothing);
    final bar = t.widget(find.byType(Row).first);
    await t.tap(find.byTooltip('Theme'));
    await t.pumpAndSettle();
    expect(find.text('Cyan'), findsOneWidget);
    expect(identical(t.widget(find.byType(Row).first), bar), isTrue);
    await t.tapAt(const Offset(5, 300));
    await t.pumpAndSettle();
    unawaited(t.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(builder: (_) => screen())));
    await t.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
  });
}
