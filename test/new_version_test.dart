import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/platform/new_version.dart';
import 'package:paperdesk/ui/new_version_button.dart';

void main() {
  tearDown(() => newVersion.value = null);

  testWidgets('the sign of a new version: none, how far it is, ready, started only by a second press', (t) async {
    var started = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: [NewVersionButton(start: () => started++)]),
        ),
      ),
    );
    final button = find.byType(IconButton);
    expect(button, findsNothing);

    newVersion.value = (part: 0.424, size: 25500000, ready: false);
    await t.pumpAndSettle();
    expect(find.byTooltip('New version: 42 % of 26 MB'), findsOneWidget);
    expect(t.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator)).value, 0.424);

    // The menu goes on counting, and offers nothing yet.
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.text('New version: 42 % of 26 MB'), findsOneWidget);
    newVersion.value = (part: 0.8, size: 25500000, ready: false);
    await t.pumpAndSettle();
    expect(find.text('New version: 80 % of 26 MB'), findsOneWidget);
    expect(find.text('Start it now'), findsNothing);
    await t.tapAt(const Offset(20, 500));
    await t.pumpAndSettle();

    newVersion.value = (part: 1, size: 25500000, ready: true);
    await t.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await t.tap(find.byTooltip('A new version is ready'));
    await t.pumpAndSettle();
    expect(started, 0);
    await t.tap(find.text('Start it now'));
    await t.pumpAndSettle();
    expect(started, 1);

    // It could not be fetched.
    newVersion.value = null;
    await t.pumpAndSettle();
    expect(button, findsNothing);
  });
}
