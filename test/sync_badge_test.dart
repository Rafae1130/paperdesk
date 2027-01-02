import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/ui/sync_badge.dart';

void main() {
  testWidgets('behind another screen nothing is read, and the first picture after that is right', (t) async {
    final changes = StreamController<Object?>.broadcast(sync: true), keys = GlobalKey<NavigatorState>();
    addTearDown(changes.close);
    var now = 'old', reads = 0;
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: keys,
        home: Watch(
          changes: changes.stream,
          read: () {
            reads++;
            return now;
          },
          builder: (_, value) => Text(value),
        ),
      ),
    );
    void change(String to) {
      now = to;
      changes.add(null);
    }

    change('seen');
    await t.pump();
    expect(find.text('seen'), findsOneWidget);

    keys.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('a paper'))).ignore();
    await t.pumpAndSettle();
    final before = reads;
    for (var i = 0; i < 5; i++) {
      change('new $i');
    }
    await t.pump();
    expect(reads, before);

    keys.currentState!.pop();
    await t.pump();
    await t.pump();
    expect(find.text('new 4'), findsOneWidget);
    expect(reads, before + 1);
    await t.pumpAndSettle();
    change('last');
    await t.pump();
    expect(find.text('last'), findsOneWidget);
  });
}
