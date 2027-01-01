import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/app_services.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/main.dart';

import 'export_test.dart' show makePdf;

/// The folders in the real library screen, wide and as on a phone.
void main() {
  late Directory dir;
  late AppServices app;
  late String paper;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('paperdesk_folder_screens');
    app = await AppServices.start(Options(['--data-dir=${dir.path}/library']));
    paper = await app.import(XFile(makePdf('${dir.path}/One page.pdf', 0)));
  });

  tearDown(() {
    app.dispose();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps files that are still open; the system clears its temporary folder.
    }
  });

  Future<void> show(WidgetTester t, Size size) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(PaperdeskApp(app: app));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> name(WidgetTester t, String name, String action) async {
    await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), name);
    await tap(t, find.widgetWithText(FilledButton, action));
  }

  String? folder() => app.store.folders.tree.of(paper)?.path;

  testWidgets('make folders, move a paper by choosing, rename, move and delete', (t) async {
    await show(t, const Size(1180, 820));
    await tap(t, find.text('New folder'));
    await name(t, 'Physics', 'Create');
    expect(find.textContaining('This folder is empty'), findsOneWidget);
    await tap(t, find.text('New subfolder'));
    await name(t, 'Optics', 'Create');
    expect(find.text('Optics'), findsNWidgets(2), reason: 'in the tree, and in the folder that is open');

    await tap(t, find.text('New subfolder'));
    await name(t, 'Optics', 'Create');
    expect(find.textContaining('with this name here already'), findsOneWidget);
    await tap(t, find.text('Cancel'));

    await tap(t, find.text('All papers'));
    await tap(t, find.byTooltip('Show menu'));
    await tap(t, find.text('Move to folder'));
    await tap(t, find.descendant(of: find.byType(AlertDialog), matching: find.text('Optics')));
    await tap(t, find.text('Move here'));
    expect(folder(), 'Physics / Optics');
    expect(find.text('Physics / Optics'), findsOneWidget, reason: 'said under the title of the paper');
    expect(app.store.meta(paper, Meta.folder), 'Physics / Optics');

    await tap(t, find.byTooltip('Close Physics'));
    expect(find.text('Optics'), findsNothing);
    await tap(t, find.byTooltip('Show folders in Physics'));
    await tap(t, find.text('Optics'));
    expect(find.text('One page.pdf'), findsOneWidget);

    await tap(t, find.byTooltip('Change folder Optics').first);
    await tap(t, find.text('Rename'));
    await name(t, 'Light', 'Save');
    expect(folder(), 'Physics / Light');

    await tap(t, find.byTooltip('Change folder Light').first);
    await tap(t, find.text('Move'));
    await tap(t, find.text('No folder'));
    await tap(t, find.text('Move here'));
    expect(folder(), 'Light');

    await tap(t, find.byTooltip('Change folder Light').first);
    await tap(t, find.text('Delete folder'));
    expect(find.text('Its 1 paper moves up and is then in no folder. No paper is deleted.'), findsOneWidget);
    await tap(t, find.text('Cancel'));
    expect(folder(), 'Light');
    await tap(t, find.byTooltip('Change folder Light').first);
    await tap(t, find.text('Delete folder'));
    await tap(t, find.widgetWithText(FilledButton, 'Delete folder'));
    expect(folder(), isNull);
    expect(find.text('One page.pdf'), findsOneWidget, reason: 'all papers are shown then');
    expect(find.text('Physics'), findsOneWidget, reason: 'an empty folder stays');
  });

  testWidgets(
    'a phone: a folder can be made without the list at the side, and a folder that is deleted elsewhere closes',
    (t) async {
      await show(t, const Size(400, 800));
      await tap(t, find.byTooltip('New folder'));
      await name(t, 'A folder with quite a long name for a screen like this one', 'Create');
      expect(find.textContaining('This folder is empty'), findsOneWidget);
      await tap(t, find.byTooltip('Open navigation menu'));
      await tap(t, find.descendant(of: find.byType(Drawer), matching: find.byTooltip(RegExp('^Change folder'))));
      await tap(t, find.text('New subfolder').last);
      await name(t, 'Inside', 'Create');
      await tap(t, find.descendant(of: find.byType(Drawer), matching: find.text('Inside')));
      expect(find.textContaining('This folder is empty'), findsOneWidget);

      final store = app.store;
      store.folders.delete(store.folders.tree.top.single.children.single.id);
      await t.pumpAndSettle();
      expect(find.text('Inside'), findsNothing);
      expect(
        find.textContaining('A folder with quite a long name'),
        findsOneWidget,
        reason: 'the folder above is shown',
      );
      store.folders.delete(store.folders.tree.top.single.id);
      await t.pumpAndSettle();
      expect(find.text('One page.pdf'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
