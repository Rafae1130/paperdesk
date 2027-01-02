import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/platform/keyboard.dart';
import 'package:paperdesk/ui/glass/glass_menu.dart';
import 'package:paperdesk/ui/glass/themes.dart';

class _Binding extends AutomatedTestWidgetsFlutterBinding with LeavesField {
  @override
  bool leaves = false;
}

void main() {
  final binding = _Binding();
  bool typing() => FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null;

  /// A field with words in it, and a menu beside it.
  Future<void> start(WidgetTester t, {double keyboard = 0}) async {
    t.view.viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.of(null).look.theme,
        navigatorObservers: [KeyboardStaysAway()],
        home: Scaffold(
          body: Column(
            children: [
              const TextField(),
              GlassMenuButton<int>(
                tooltip: 'menu',
                itemBuilder: (_) => const [PopupMenuItem(value: 1, child: Text('one'))],
              ),
            ],
          ),
        ),
      ),
    );
    await t.enterText(find.byType(TextField), 'not sent yet');
    await t.pumpAndSettle();
    expect(typing(), true);
  }

  Future<void> choose(WidgetTester t) async {
    await t.tap(find.byTooltip('menu'));
    await t.pumpAndSettle();
    expect(typing(), false);
    await t.tap(find.text('one'));
    await t.pumpAndSettle();
  }

  /// The words are still there, and the field can be used as before.
  Future<void> tapAgain(WidgetTester t) async {
    expect(find.text('not sent yet'), findsOneWidget);
    await t.tap(find.byType(TextField));
    await t.pumpAndSettle();
    expect((typing(), t.testTextInput.isVisible), (true, true));
  }

  group(
    'on an iPad the keyboard is put away and the page loses the focus: the field does not get the cursor again',
    () {
      void view(ViewFocusState state) => binding.handleViewFocusChanged(
        ViewFocusEvent(
          viewId: binding.platformDispatcher.implicitView!.viewId,
          state: state,
          direction: state == ViewFocusState.focused ? ViewFocusDirection.forward : ViewFocusDirection.undefined,
        ),
      );

      setUp(() => binding.leaves = true);
      tearDown(() => binding.leaves = false);

      // Which of the two has the focus first again depends on where the finger comes down.
      for (final viewFirst in [true, false]) {
        testWidgets(viewFirst ? 'the view has it back first' : 'the window has it back first', (t) async {
          FocusManager.instance.listenToApplicationLifecycleChangesIfSupported(); // as on the web
          await start(t);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          await t.pump(const Duration(milliseconds: 100));
          view(ViewFocusState.unfocused);
          await t.pumpAndSettle();
          final finger = await t.startGesture(t.getCenter(find.byTooltip('menu')));
          if (viewFirst) view(ViewFocusState.focused);
          await t.pump(const Duration(milliseconds: 60));
          expect(typing(), false);
          await finger.up();
          binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await t.pumpAndSettle();
          expect(typing(), false);
          await t.tap(find.text('one'));
          await t.pumpAndSettle();
          expect(typing(), false);
          await tapAgain(t);
        }, variant: TargetPlatformVariant.only(TargetPlatform.windows)); // where a test follows the life of the app
      }
    },
  );

  group('after a menu', () {
    testWidgets('a tablet whose keyboard was put away does not show it again', (t) async {
      await start(t);
      await choose(t);
      expect(typing(), false);
      await tapAgain(t);
    }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

    testWidgets('one with the keyboard on the screen goes on with the typing', (t) async {
      await start(t, keyboard: 300);
      await choose(t);
      expect(typing(), true);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('and so does a computer, which has none', (t) async {
      await start(t);
      final at = t.element(find.byType(Scaffold));
      showDialog<void>(context: at, builder: (_) => const Text('a window')).ignore(); // as by a key
      await t.pumpAndSettle();
      expect(typing(), false);
      Navigator.of(at).pop();
      await t.pumpAndSettle();
      expect(typing(), true);
    }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.linux}));
  });
}
