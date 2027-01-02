import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/app_services.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/main.dart';

import 'export_test.dart' show makePdf;

/// The Trash in the real library screen, without Google Drive.
void main() {
  late Directory dir;
  late AppServices app;
  late List<String> papers;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('paperdesk_trash_screens');
    app = await AppServices.start(Options(['--data-dir=${dir.path}/library']));
    papers = [
      for (final (i, name) in const ['One', 'Two', 'Three'].indexed)
        await app.import(XFile(makePdf('${dir.path}/$name.pdf', i))),
    ];
  });

  tearDown(() {
    app.dispose();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps files that are still open; the system clears its temporary folder.
    }
  });

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> show(WidgetTester t, Size size) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(PaperdeskApp(app: app));
    await t.pumpAndSettle();
  }

  Finder menuOf(String title) => find.descendant(
    of: find.ancestor(of: find.text('$title.pdf'), matching: find.byType(ListTile)),
    matching: find.byTooltip('Show menu'),
  );
  Finder button(String text) =>
      find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, text));

  testWidgets('a paper is deleted, restored, deleted from the Trash, and the Trash is emptied', (t) async {
    await show(t, const Size(1180, 820));
    for (final name in ['One', 'Two', 'Three']) {
      await tap(t, menuOf(name));
      await tap(t, find.text('Delete'));
      expect(find.text('$name.pdf'), findsNothing);
      expect(find.text('“$name.pdf” is in the Trash for 30 days'), findsOneWidget);
    }

    await tap(t, find.text('Trash'));
    expect(find.textContaining('30 days left'), findsNWidgets(3));
    expect(find.text('Papers stay here for 30 days and are then deleted.'), findsOneWidget);

    await tap(t, menuOf('One'));
    await tap(t, find.text('Restore'));
    expect(find.text('One.pdf'), findsNothing);

    await tap(t, menuOf('Two'));
    await tap(t, find.text('Delete now'));
    expect(find.text('Delete “Two.pdf”?'), findsOneWidget);
    expect(find.textContaining('cannot be brought back'), findsOneWidget);
    await tap(t, find.text('Cancel'));
    expect(find.text('Two.pdf'), findsOneWidget);
    await tap(t, menuOf('Two'));
    await tap(t, find.text('Delete now'));
    await tap(t, button('Delete'));
    expect(find.text('Two.pdf'), findsNothing);
    expect(app.store.doc(papers[1]), isNull);

    await tap(t, find.text('Empty Trash'));
    expect(find.text('Delete 1 paper?'), findsOneWidget);
    await tap(t, button('Delete'));
    expect(find.text('Three.pdf'), findsNothing);
    expect(t.widget<TextButton>(find.widgetWithText(TextButton, 'Empty Trash')).onPressed, isNull);

    await tap(t, find.text('All papers'));
    expect(find.text('One.pdf'), findsOneWidget);
    expect([for (final d in app.store.allDocs()) d.id], [papers.first]);
  });

  testWidgets('a folder can be deleted with its papers, which go to the Trash', (t) async {
    final store = app.store, id = store.folders.create('Old');
    final folder = store.folders.tree.top.firstWhere((f) => f.id == id);
    for (final paper in papers.take(2)) {
      store.folders.place(paper, folder);
    }
    await show(t, const Size(1180, 820));
    await tap(t, find.byTooltip('Change folder Old').first);
    await tap(t, find.text('Delete folder'));
    expect(find.text('Its 2 papers move up and are then in no folder. No paper is deleted.'), findsOneWidget);
    await tap(t, find.text('Delete with papers'));
    expect(find.text('Its 2 papers are in the Trash for 30 days'), findsOneWidget);
    expect(find.text('Old'), findsNothing);
    expect([for (final d in store.docs()) store.isTrashed(d)]..sort((a, b) => a ? 1 : -1), [false, true, true]);
    await tap(t, find.text('Trash'));
    expect(find.textContaining('30 days left'), findsNWidgets(2));
  });

  testWidgets('a phone has room for the Trash', (t) async {
    app.store.setMeta(papers.first, Meta.trashed, true);
    await show(t, const Size(400, 800));
    await tap(t, find.byTooltip('Open navigation menu'));
    await tap(t, find.descendant(of: find.byType(Drawer), matching: find.text('Trash')));
    expect(find.text('Empty Trash'), findsOneWidget);
    expect(find.textContaining('30 days left'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
