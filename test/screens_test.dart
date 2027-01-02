import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/gestures.dart' show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:paperdesk/app_services.dart';
import 'package:paperdesk/core/annotation.dart';
import 'package:paperdesk/core/store.dart' show Meta;
import 'package:paperdesk/main.dart';
import 'package:paperdesk/ui/glass/glass.dart';
import 'package:paperdesk/ui/glass/themes.dart';
import 'package:paperdesk/ui/glass/tool_bar.dart';
import 'package:paperdesk/ui/page_colours.dart';
import 'package:paperdesk/ui/page_layer.dart';
import 'package:paperdesk/ui/page_map.dart';
import 'package:paperdesk/ui/reader_controller.dart';
import 'package:pdfrx/pdfrx.dart';

import 'export_test.dart' show makePdf;

/// A tool over the pages, by its name.
Finder inBar(String name) => find.descendant(of: find.byType(GlassToolBar), matching: find.text(name));

/// The real screens. Tests run with Flutter's own checks on, which the finished app leaves out: a mistake they find may not show there.
void main() {
  late Directory dir;
  late AppServices app;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('paperdesk_screens');
    Pdfrx.cacheDirectoryPath ??= dir.path;
    await pdfrxFlutterInitialize();
    app = await AppServices.start(Options(['--data-dir=${dir.path}/library']));
    await app.import(XFile(makePdf('${dir.path}/One page.pdf', 0)));
  });

  tearDown(() {
    app.dispose();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps files that are still open; the system clears its temporary folder.
    }
  });

  /// Lets files be read, which a test's own clock does not wait for.
  Future<void> until(WidgetTester t, bool Function() ready) async {
    for (var i = 0; i < 100 && !ready(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(ready(), isTrue);
  }

  late DateTime began;
  Duration now(WidgetTester t) => t.binding.clock.now().difference(began);

  Future<void> show(WidgetTester t) async {
    began = t.binding.clock.now();
    // The app itself cancels the touch of a resting hand; without this a test ignores that.
    t.binding.shouldPropagateDevicePointerEvents = true;
    addTearDown(() => t.binding.shouldPropagateDevicePointerEvents = false);
    t.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(PaperdeskApp(app: app));
    await t.pumpAndSettle();
  }

  testWidgets('a paper opens, takes a tool and closes', (t) async {
    await show(t);
    await t.tap(find.text('One page.pdf'));
    await until(t, () => find.byType(PdfViewer).evaluate().isNotEmpty);
    await t.tap(inBar('Pen'));
    await t.pump();
    expect(find.byType(Slider), findsOneWidget, reason: 'the width of the pen');
    await t.tap(find.byTooltip('Back'));
    await until(t, () => inBar('Pen').evaluate().isEmpty);
    expect(find.text('One page.pdf'), findsOneWidget);
    await t.pump(const Duration(seconds: 3)); // timers of the closed paper
  });

  testWidgets('the second of two taps on "Back" right after one another does not go into the search', (t) async {
    await show(t);
    await t.tap(find.text('One page.pdf'));
    await until(t, () => find.byType(PdfViewer).evaluate().isNotEmpty);
    final at = t.getCenter(find.byTooltip('Back'));
    await t.tapAt(at);
    await t.pump();
    for (var i = 0; i < 20; i++) {
      await t.tapAt(at);
      await t.pump(const Duration(milliseconds: 16));
      expect(t.testTextInput.isVisible, isFalse, reason: '$i pictures later');
    }
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('the second of two quick taps on "Back" does not go into the search of the library', (t) async {
    await show(t);
    await t.tap(find.text('One page.pdf'));
    await until(t, () => find.byType(PdfViewer).evaluate().isNotEmpty);
    final at = t.getCenter(find.byTooltip('Back'));
    bool writes() => t.testTextInput.isVisible;
    await t.tapAt(at);
    await t.pump();
    await t.pump(const Duration(milliseconds: 150));
    expect(t.getRect(find.byType(TextField)).contains(at), isTrue, reason: 'the search is in the same place');
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 100));
    expect(writes(), isFalse);
    await t.pump(const Duration(milliseconds: 400));
    expect(writes(), isFalse);
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 100));
    expect(writes(), isTrue, reason: 'a moment later it is meant');
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('back from the chats the library is as it was, and shows what changed meanwhile', (t) async {
    await show(t);
    final d = app.store.docs().single;
    for (final changed in [false, true]) {
      await t.tap(find.text('Chats'));
      await t.pumpAndSettle();
      expect(find.text('One page.pdf'), findsNothing);
      if (changed) app.store.setMeta(d.id, Meta.favourite, true);
      await t.pump();
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      expect(find.text('One page.pdf'), findsOneWidget);
      expect(find.byIcon(Icons.star), changed ? findsOneWidget : findsNothing);
    }
    await t.pump(const Duration(seconds: 3));
  });

  /// Puts a finger or a pen down. The app looks at when things happen, which a test's events do not tell by themselves.
  Future<TestGesture> down(WidgetTester t, Offset at, [PointerDeviceKind kind = PointerDeviceKind.touch]) async {
    final g = await t.createGesture(kind: kind);
    await g.down(at, timeStamp: now(t));
    return g;
  }

  Future<void> openWith(WidgetTester t, String tool) async {
    await show(t);
    await t.tap(find.text('One page.pdf'));
    await until(t, () => find.byType(PageLayer).evaluate().isNotEmpty);
    await t.pump(const Duration(seconds: 3));
    await t.tap(inBar(tool));
    await t.pump(const Duration(seconds: 1));
  }

  // The viewer waits half a second for a long press of the hand, which must not swallow the pen's tap.
  for (final (rested, what) in [
    (null, 'without a hand'),
    (100, 'with a hand'),
    (420, 'just as the hand has rested for long'),
  ]) {
    testWidgets('the pen places a note $what', (t) async {
      await openWith(t, 'Note');
      final hand = rested == null ? null : await down(t, const Offset(720, 460));
      await t.pump(Duration(milliseconds: rested ?? 0));
      final pen = await down(t, const Offset(600, 400), PointerDeviceKind.stylus);
      await t.pump(const Duration(milliseconds: 60));
      await t.pump(const Duration(milliseconds: 60));
      await pen.up(timeStamp: now(t));
      await hand?.up(timeStamp: now(t));
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  }

  List<Map<String, Object?>> written() => [
    for (final r in app.store.recs(app.store.docs().single.id))
      if (!r.deleted && !r.id.startsWith('meta:')) r.data!,
  ];

  Future<void> tapAt(WidgetTester t, Offset at) async {
    final g = await down(t, at);
    await t.pump(const Duration(milliseconds: 60));
    await g.up(timeStamp: now(t));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
  }

  Future<void> drag(WidgetTester t, Offset from, Offset by) async {
    final g = await down(t, from);
    for (var i = 0; i < 10; i++) {
      await g.moveBy(by / 10, timeStamp: now(t));
      await t.pump(const Duration(milliseconds: 16));
    }
    await g.up(timeStamp: now(t));
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> press(WidgetTester t, String button) async {
    await t.tap(find.text(button).last);
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
  }

  for (final tool in ['Note', 'Text']) {
    testWidgets('$tool: written, opened again, changed, moved and deleted', (t) async {
      String words() => t.widget<TextField>(find.byType(TextField)).controller!.text;
      await openWith(t, tool);
      const at = Offset(600, 400), on = Offset(606, 408);
      await tapAt(t, at);
      await t.enterText(find.byType(TextField), 'My first words');
      await press(t, 'Add');
      expect(written().single.toString(), contains('My first words'));
      expect(find.text('Drag to move'), findsOneWidget, reason: 'chosen, and the tool is put away');
      expect(find.byType(AlertDialog), findsNothing);

      // By a tap on it, once it is chosen; by a tap with the tool still in the hand, which must not make a second one.
      await tapAt(t, on);
      expect(words(), 'My first words');
      await press(t, 'Cancel');
      await t.tap(inBar(tool));
      await t.pump(const Duration(seconds: 1));
      await tapAt(t, on);
      expect(words(), 'My first words');
      await t.enterText(find.byType(TextField), 'Other words');
      await press(t, 'Save');
      expect(written().single.toString(), contains('Other words'));

      final before = written().single.toString();
      await drag(t, on, const Offset(90, 60));
      await t.pump(const Duration(seconds: 1));
      expect(written().single.toString(), isNot(before), reason: 'moved');
      await press(t, 'Edit');
      expect(words(), 'Other words');
      await press(t, 'Delete');
      expect(written(), isEmpty);
      await t.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('the "Back" of the system does not close a paper under the words being written', (t) async {
    await openWith(t, 'Note');
    Future<void> back() async {
      await t.binding.handlePopRoute();
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 400));
    }

    await tapAt(t, const Offset(600, 400));
    await t.enterText(find.byType(TextField), 'Half a note');
    await t.pump();
    await back();
    expect(find.text('Half a note'), findsOneWidget);
    expect(find.byType(PdfViewer), findsOneWidget);
    await t.enterText(find.byType(TextField), '');
    await t.pump();
    await back();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(PdfViewer), findsOneWidget, reason: 'only the window');
    expect(written(), isEmpty);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('a note that another device changed or deleted while its words were being written here', (t) async {
    await openWith(t, 'Note');
    await tapAt(t, const Offset(600, 400));
    await t.enterText(find.byType(TextField), 'Words');
    await press(t, 'Add');
    final doc = app.store.docs().single.id, store = app.store;
    final id = store.recs(doc).singleWhere((r) => !r.id.startsWith('meta:')).id;
    Map<String, Object?> there(Map<String, Object?> changes) => {...store.rec(doc, id)!.data!, ...changes};

    Future<void> meanwhile(Map<String, Object?>? data, String words, String button) async {
      await press(t, 'Edit');
      await t.enterText(find.byType(TextField), words);
      store.put(doc, id, data);
      await t.pump(const Duration(milliseconds: 100));
      await press(t, button);
    }

    await meanwhile(
      there({
        'a': [50, 60],
      }),
      'Words from here',
      'Save',
    );
    expect(written().single['a'], [50, 60], reason: 'it stays where it was moved to');
    expect(written().single['t'], 'Words from here');
    await meanwhile(there({'t': 'Words from there'}), 'More from here', 'Save');
    expect(written().single['t'], 'More from here\n\nWords from there');
    await meanwhile(
      there({'t': 'From there\n\nMore from here\n\nWords from there'}),
      'More from here\n\nA third',
      'Save',
    );
    expect(written().single['t'], 'More from here\n\nA third\n\nFrom there', reason: 'nothing twice');
    await meanwhile(there({'t': 'New words from there'}), 'not needed', 'Delete');
    expect(written().single['t'], 'New words from there', reason: 'words that were never seen here are not deleted');
    await meanwhile(null, 'Still wanted', 'Save');
    expect(written().single['t'], 'Still wanted', reason: 'what was just written is not thrown away');
    await t.pump(const Duration(seconds: 5));
  });

  for (final tool in [Tool.pen, Tool.askFigure, Tool.askWords]) {
    testWidgets('two fingers move and zoom the page with the tool ${tool.name}, and leave nothing behind', (t) async {
      ReaderController.stylusSeen = false;
      await openWith(t, 'Pen');
      final reader = t.widget<PageLayer>(find.byType(PageLayer).first).reader, got = <int>[];
      reader.onAsked = (page, lines, text) => got.add(page);
      reader.tool = tool;
      await t.pump();
      Rect page() => t.getRect(find.byType(PageLayer).first);
      final before = page();
      final a = await down(t, const Offset(560, 400));
      await t.pump(const Duration(milliseconds: 40));
      final b = await down(t, const Offset(720, 400));
      for (var i = 0; i < 20; i++) {
        await a.moveBy(const Offset(-6, -4), timeStamp: now(t));
        await b.moveBy(const Offset(6, -4), timeStamp: now(t));
        await t.pump(const Duration(milliseconds: 16));
      }
      await a.up(timeStamp: now(t));
      await b.up(timeStamp: now(t));
      await t.pump(const Duration(seconds: 1));
      expect(page().width, greaterThan(before.width * 1.5), reason: 'zoomed');
      expect([...written(), ...got], isEmpty);
      expect(reader.tool, tool);
      // One finger draws as before.
      await drag(t, const Offset(500, 300), const Offset(200, 90));
      await t.pump(const Duration(seconds: 1));
      await until(t, () => written().length + got.length == 1); // the words of a page take a moment
      await t.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('a figure and words are marked for a question, and the tool from before is back', (t) async {
    await openWith(t, 'Pen');
    final reader = t.widget<PageLayer>(find.byType(PageLayer).first).reader;
    final page = t.getRect(find.byType(PageLayer).first), got = <(int, int, String)>[];
    final hear = reader.onAsked;
    expect(hear, isNotNull, reason: 'the chat listens');
    reader.onAsked = (page, lines, text) => got.add((page, lines.length, text));
    ReaderController.stylusSeen = true; // with a pen in use, a finger marks all the same
    addTearDown(() => ReaderController.stylusSeen = false);
    reader.tool = Tool.askFigure;
    await t.pump();
    expect(find.textContaining('Draw a box around the figure'), findsOneWidget);
    await drag(t, page.topLeft + const Offset(100, 100), const Offset(4, 3)); // next to nothing
    await t.pump(const Duration(milliseconds: 100));
    expect((got.length, reader.tool), (0, Tool.askFigure));
    await drag(t, page.topLeft + const Offset(100, 100), const Offset(200, 120));
    await t.pump(const Duration(milliseconds: 100));
    expect(got, [(1, 1, '')]);
    expect(reader.tool, Tool.pen);
    expect(written(), isEmpty, reason: 'nothing is drawn on the page');

    reader.tool = Tool.askWords;
    await t.pump();
    await t.tap(find.text('Cancel'));
    await t.pump();
    expect(reader.tool, Tool.pen);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('a hand that comes down after the pen does not disturb its tap', (t) async {
    await openWith(t, 'Note');
    final pen = await down(t, const Offset(600, 400), PointerDeviceKind.stylus);
    await t.pump(const Duration(milliseconds: 60));
    final hand = await down(t, const Offset(720, 460));
    await t.pump(const Duration(milliseconds: 60));
    await pen.up(timeStamp: now(t));
    await hand.up(timeStamp: now(t));
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('a finger that touches the page while the pen writes takes nothing away from it', (t) async {
    await openWith(t, 'Pen');
    final pen = await down(t, const Offset(400, 300), PointerDeviceKind.stylus);
    Future<void> write() async {
      for (var n = 0; n < 20; n++) {
        await pen.moveBy(const Offset(4, 1), timeStamp: now(t));
        await t.pump(const Duration(milliseconds: 16));
      }
    }

    await write();
    final hand = await down(t, const Offset(700, 420));
    await t.pump(const Duration(milliseconds: 200));
    await write();
    await hand.up(timeStamp: now(t));
    await write();
    await pen.up(timeStamp: now(t));
    await t.pump(const Duration(seconds: 1));
    final page = t.widget<PageLayer>(find.byType(PageLayer).first).reader.onPage(1);
    expect(page, hasLength(1));
    final wide = page.single.bounds.width, scale = t.getSize(find.byType(PageLayer).first).width / 400;
    expect(wide * scale, closeTo(240, 12), reason: 'the line is there from its beginning to its end');
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('a note is changed or deleted by another device while it is being moved here', (t) async {
    await openWith(t, 'Note');
    await tapAt(t, const Offset(600, 400));
    await t.enterText(find.byType(TextField), 'Words');
    await press(t, 'Add');
    final store = app.store, doc = store.docs().single.id;
    final id = store.recs(doc).singleWhere((r) => !r.id.startsWith('meta:')).id, from = written().single['a'];
    Future<void> moveWhile(Map<String, Object?>? data) async {
      final finger = await down(t, const Offset(606, 408));
      for (var n = 0; n < 10; n++) {
        await finger.moveBy(const Offset(5, 4), timeStamp: now(t));
        await t.pump(const Duration(milliseconds: 16));
      }
      store.put(doc, id, data); // nobody has been told of it when the finger lifts
      await finger.up(timeStamp: now(t));
      await t.pump(const Duration(seconds: 1));
    }

    await moveWhile({...store.rec(doc, id)!.data!, 't': 'Words from there'});
    expect(written().single['t'], 'Words from there');
    expect(written().single['a'], isNot(from), reason: 'and moved');
    store.put(doc, id, {...store.rec(doc, id)!.data!, 'a': from});
    await t.pump(const Duration(milliseconds: 100));
    await moveWhile(null);
    expect(written(), isEmpty);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('the pen writes while the hand rests, again and again', (t) async {
    ReaderController.stylusSeen = false; // so that the first hand starts a line of its own, which must go again
    await openWith(t, 'Pen');
    for (var i = 0; i < 3; i++) {
      final at = Offset(400, 300 + 50.0 * i);
      final hand = await down(t, at + const Offset(300, 100));
      await hand.moveBy(const Offset(3, 3), timeStamp: now(t));
      await t.pump(const Duration(milliseconds: 200));
      final pen = await down(t, at, PointerDeviceKind.stylus);
      for (var n = 0; n < 40; n++) {
        await pen.moveBy(const Offset(4, 1), timeStamp: now(t));
        await t.pump(const Duration(milliseconds: 16));
      }
      await pen.up(timeStamp: now(t));
      await hand.up(timeStamp: now(t));
      await t.pump(const Duration(seconds: 1));
    }
    expect(app.store.marks(app.store.docs().single.id), 3);
    await t.pump(const Duration(seconds: 3));
  });

  List<Map<String, Object?>> marks() => [
    for (final r in app.store.recs(app.store.docs().single.id))
      if (!r.deleted && !r.id.startsWith('meta:')) r.data!,
  ];

  // Another hand on the buttons, or a key: it is meant for the next stroke.
  for (final (other, what) in [
    (Tool.browse, 'reading'),
    (Tool.highlight, 'the highlighter'),
    (Tool.eraser, 'the eraser'),
  ]) {
    testWidgets('choosing $what while the pen is down keeps the stroke, in its colour and width', (t) async {
      await openWith(t, 'Pen');
      final reader = t.widget<PageLayer>(find.byType(PageLayer).first).reader;
      final width = reader.penWidth;
      final pen = await down(t, const Offset(500, 300), PointerDeviceKind.stylus);
      for (var n = 0; n < 40; n++) {
        await pen.moveBy(const Offset(4, 1), timeStamp: now(t));
        await t.pump(const Duration(milliseconds: 16));
        if (n == 20) {
          reader
            ..tool = other
            ..pickColour(ReaderController.inkColours[3])
            ..setPenWidth(5);
        }
      }
      await pen.up(timeStamp: now(t));
      await t.pump(const Duration(seconds: 1));
      final all = marks();
      expect(all, hasLength(1));
      expect((all.single['k'], all.single['c'], all.single['w']), ('ink', ReaderController.inkColours[0], width));
      final xs = [
        for (final (i, v) in ((all.single['s']! as List).single as List).indexed)
          if (i.isEven) v as num,
      ];
      expect(xs.last - xs.first, greaterThan(40), reason: 'all of the stroke, not only its first half');
      expect(reader.tool, other, reason: 'and the next one is made with the new tool');
      await t.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('a tool pressed again puts the bar with its colours away, and keeps the colour and the width', (t) async {
    await openWith(t, 'Pen');
    final bar = find.byType(Slider).hitTestable(), colours = find.semantics.byLabel('Colour');
    Future<void> again(String tool) async {
      await t.tap(inBar(tool));
      await t.pumpAndSettle();
    }

    final shown = t.ensureSemantics();
    await t.tap(find.bySemanticsLabel('Colour').at(1));
    await t.pumpAndSettle();
    final reader = t.widget<PageLayer>(find.byType(PageLayer).first).reader..setPenWidth(5);
    await t.pumpAndSettle();
    final place = t.getRect(bar);
    await again('Pen');
    expect((bar.evaluate().length, reader.tool), (0, Tool.pen));
    expect(colours, findsNothing, reason: 'nor is it there for a screen reader');

    // Where the bar was, the pen now writes.
    final pen = await down(t, place.centerLeft, PointerDeviceKind.stylus);
    for (var n = 0; n < 20; n++) {
      await pen.moveBy(const Offset(4, -2), timeStamp: now(t));
      await t.pump(const Duration(milliseconds: 16));
    }
    await pen.up(timeStamp: now(t));
    await t.pump(const Duration(seconds: 1));
    expect([for (final m in marks()) (m['k'], m['c'], m['w'])], [('ink', ReaderController.inkColours[1], 5.0)]);

    await again('Pen');
    expect(t.getRect(bar), place);
    await again('Pen');
    await again('Highlight');
    expect(colours, findsNWidgets(5), reason: 'another tool begins with its bar');
    await again('Highlight');
    expect(colours, findsNothing);
    // The bar of a mark always shows.
    reader.select(reader.all.single);
    await t.pump();
    expect(find.text('Delete').hitTestable(), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    shown.dispose();
  });

  /// Where a point of the page, in points from its lower left corner, is on the screen.
  Offset onScreen(WidgetTester t, double x, double y) {
    final layer = t.widget<PageLayer>(find.byType(PageLayer).first);
    final at = t.getTopLeft(find.byType(PageLayer).first) + PageMap(layer.page, layer.size).toView((x: x, y: y));
    expect((Offset.zero & t.view.physicalSize).contains(at), isTrue, reason: '$at is not on the screen');
    return at;
  }

  testWidgets('a quick sweep of the eraser takes all it goes over, also between the places that are reported', (
    t,
  ) async {
    await openWith(t, 'Eraser');
    final reader = t.widget<PageLayer>(find.byType(PageLayer).first).reader;
    for (var i = 0; i < 5; i++) {
      reader.add(
        Ink(
          id: 'line$i',
          page: 1,
          color: 0xFF000000,
          width: 1.5,
          strokes: [
            [(x: 100, y: 330 + 25.0 * i), (x: 200, y: 330 + 25.0 * i)],
          ],
        ),
      );
    }
    await t.pump();
    final pen = await down(t, onScreen(t, 150, 318), PointerDeviceKind.stylus);
    await pen.moveTo(onScreen(t, 150, 442), timeStamp: now(t));
    await t.pump(const Duration(milliseconds: 16));
    await pen.up(timeStamp: now(t));
    await t.pump(const Duration(seconds: 1));
    expect(marks(), isEmpty);
    reader.undo();
    expect(marks(), hasLength(5), reason: 'as one step');
    await t.pump(const Duration(seconds: 3));
  });

  /// The pixels that are really on the screen there, also those that a layer still shows from before.
  Future<List<int>> shown(WidgetTester t, Rect area) async {
    final screen = t.binding.renderViews.single.debugLayer! as OffsetLayer;
    return (await t.runAsync(() async {
      final image = await screen.toImage(area);
      final data = await image.toByteData();
      image.dispose();
      return data!.buffer.asUint8List().toList();
    }))!;
  }

  /// A stroke from the left to the right, with its end still down.
  Future<TestGesture> draw(WidgetTester t, Offset from, [PointerDeviceKind kind = PointerDeviceKind.stylus]) async {
    final pen = await down(t, from, kind);
    for (var n = 0; n < 20; n++) {
      await pen.moveBy(const Offset(5, 0), timeStamp: now(t));
      await t.pump(const Duration(milliseconds: 16));
    }
    return pen;
  }

  // The marks may be right and the picture wrong: what is being drawn has a layer of its own.
  for (final (what, go) in <(String, Future<void> Function(WidgetTester, ReaderController, Offset))>[
    ('undone', (t, r, at) async => r.undo()),
    (
      'erased',
      (t, r, at) async {
        r.tool = Tool.eraser;
        await t.pump();
        final pen = await down(t, at + const Offset(50, -40), PointerDeviceKind.stylus);
        await pen.moveTo(at + const Offset(50, 40), timeStamp: now(t));
        await t.pump(const Duration(milliseconds: 16));
        await pen.up(timeStamp: now(t));
      },
    ),
  ]) {
    testWidgets('the last stroke goes from the screen when it is $what', (t) async {
      await openWith(t, 'Pen');
      final reader = t.widget<PageLayer>(find.byType(PageLayer).first).reader, at = onScreen(t, 100, 400);
      final area = at - const Offset(20, 20) & const Size(140, 40);
      final bare = await shown(t, area);
      await (await draw(t, at)).up(timeStamp: now(t));
      await t.pump(const Duration(seconds: 1));
      expect(marks(), hasLength(1));
      expect(await shown(t, area), isNot(bare));
      await go(t, reader, at);
      await t.pump(const Duration(seconds: 1));
      expect(marks(), isEmpty);
      expect(await shown(t, area), bare);
      await t.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('a stroke that the system breaks off goes from the screen', (t) async {
    await openWith(t, 'Pen');
    final at = onScreen(t, 100, 400), area = at - const Offset(20, 20) & const Size(140, 40);
    final bare = await shown(t, area);
    final pen = await draw(t, at);
    expect(await shown(t, area), isNot(bare));
    await pen.cancel(timeStamp: now(t));
    await t.pump(const Duration(seconds: 1));
    expect(marks(), isEmpty);
    expect(await shown(t, area), bare);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('a highlight is on the screen once, as strong as it stays', (t) async {
    await openWith(t, 'Highlight');
    t.view.physicalSize = const Size(1280, 1200); // down to the words
    await t.pump(const Duration(seconds: 1));
    final reader = t.widget<PageLayer>(find.byType(PageLayer).first).reader, at = onScreen(t, 52, 224);

    /// The colour between and around the letters.
    Future<List<int>> colour() async {
      final all = await shown(t, at - const Offset(0, 4) & const Size(30, 8)), many = <int, int>{};
      for (var i = 0; i < all.length; i += 4) {
        many.update(all[i] << 16 | all[i + 1] << 8 | all[i + 2], (n) => n + 1, ifAbsent: () => 1);
      }
      final most = many.entries.reduce((a, b) => a.value > b.value ? a : b).key;
      return [most >> 16, most >> 8 & 255, most & 255];
    }

    expect(await colour(), [255, 255, 255]);
    final pen = await down(t, at, PointerDeviceKind.stylus);
    await pen.moveTo(onScreen(t, 84, 224), timeStamp: now(t));
    var during = await colour();
    for (var i = 0; i < 100 && during.last == 255; i++) {
      // the text comes from another thread
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 16));
      during = await colour();
    }
    expect(during.last, lessThan(255));
    await pen.up(timeStamp: now(t));
    await until(t, () => marks().isNotEmpty);
    await t.pump(const Duration(seconds: 1));
    expect(await colour(), during);
    reader.undo();
    await t.pump(const Duration(seconds: 1));
    expect(await colour(), [255, 255, 255]);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('a highlight is saved with its words, though the paper closes before its text has come', (t) async {
    await openWith(t, 'Highlight');
    t.view.physicalSize = const Size(1280, 1200); // down to the words
    await t.pump(const Duration(seconds: 1));
    final pen = await down(t, onScreen(t, 52, 224), PointerDeviceKind.stylus);
    await pen.moveTo(onScreen(t, 84, 224), timeStamp: now(t));
    await pen.up(timeStamp: now(t));
    // The text comes from another thread, for which a test's own clock does not wait: so it is still under way here.
    await t.tap(find.byTooltip('Back'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(inBar('Pen'), findsNothing);
    expect(marks(), isEmpty);
    await until(t, () => marks().isNotEmpty);
    expect(marks().map((m) => m['t']), ['Hello']);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets(
    'marks that are in the PDF itself are not drawn again, also while Drive has a newer PDF that cannot be had',
    (t) async {
      final d = app.store.docs().single;
      for (final id in ['inside', 'own']) {
        app.store.put(d.id, id, {
          'k': 'ink',
          'p': 1,
          'c': 0xFF000000,
          'w': 1.5,
          's': [
            [100, 330, 200, 330],
          ],
        });
      }
      app.store.setStored(
        d.id,
        d.path!,
        file: d.file!,
        base: d.base!,
        from: 'an earlier one',
        printed: {'inside': null},
      );
      await show(t);
      await t.tap(find.text('One page.pdf'));
      await until(t, () => find.byType(PageLayer).evaluate().isNotEmpty);
      expect(t.widget<PageLayer>(find.byType(PageLayer).first).reader.all.map((a) => a.id), ['own']);
      expect(find.textContaining('changed in Drive'), findsOneWidget);
      expect(find.textContaining('part of this PDF'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('a paper whose file is gone says so and closes', (t) async {
    File(app.store.docs().single.path!).deleteSync();
    await show(t);
    await t.tap(find.text('One page.pdf'));
    await until(t, () => find.textContaining('Could not open this paper').evaluate().isNotEmpty);
    await until(t, () => inBar('Pen').evaluate().isEmpty);
    await t.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('a damaged paper says so in plain words', (t) async {
    File(app.store.docs().single.path!).writeAsStringSync('%PDF-1.7\nnothing more came');
    await show(t);
    await t.tap(find.text('One page.pdf'));
    await until(t, () => find.textContaining('This PDF file is damaged').evaluate().isNotEmpty);
    expect(find.textContaining('FPDF'), findsNothing);
    expect(find.textContaining('Exception'), findsNothing);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('without Google Drive, "Sync now" offers to connect it', (t) async {
    await show(t);
    await t.tap(find.byTooltip('Sync now'));
    await t.pumpAndSettle();
    expect(find.text('Connect Google Drive'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(find.text('Connect Google Drive'), findsNothing);
  });

  testWidgets('over a paper in a narrow window the themes are in the menu of the cloud, connected or not', (t) async {
    await openWith(t, 'Note');
    expect(find.byTooltip('Theme'), findsOneWidget);
    t.view.physicalSize = const Size(500, 800);
    await t.pumpAndSettle();
    expect(find.byTooltip('Theme'), findsNothing);
    await t.tap(find.byTooltip('Only on this device. Connect Google Drive'));
    await t.pumpAndSettle();
    expect(find.text('Connect Google Drive'), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);
    await t.tap(find.text('Theme'));
    await t.pumpAndSettle();
    expect(find.byType(ThemeSample), findsNWidgets(AppTheme.all.length));
    await t.pump(const Duration(seconds: 3));
  });

  test('a dark theme changes scans, also those with words behind them, but neither photos nor dark slides', () async {
    final paper = await PdfDocument.openFile('test/pdfs/scans.pdf');
    addTearDown(paper.dispose);
    expect(
      [for (final p in paper.pages) await Darkening.of(p)],
      [
        Darkening.recolour, // words
        Darkening.recolour, // a scan: a picture that is mostly white is no photo
        Darkening.recolour, // one with words behind it
        Darkening.recolour, // words and a dark photo
        Darkening.recolour, // only a dark photo
        Darkening.none, // a slide, white on dark blue
      ],
    );
    // However the whole paper is drawn, every page is dark in the end: turned once more if it is light.
    for (final p in paper.pages) {
      final light = await PageLight.of(p);
      expect(light.after(light.darkening), isFalse, reason: 'page ${p.pageNumber}');
      expect(
        [for (final d in Darkening.values) light.after(d)],
        switch (p.pageNumber) {
          <= 4 => [false, false, true],
          5 => [false, true, false],
          _ => [true, true, false],
        },
        reason: 'page ${p.pageNumber}',
      );
    }
  });

  testWidgets('Escape does what it is for, also while the hint of a button is shown', (t) async {
    await show(t);
    await t.tap(find.text('One page.pdf'));
    await until(t, () => find.byType(PdfViewer).evaluate().isNotEmpty);
    await t.tap(find.byTooltip('Search'));
    await t.pump();
    expect(find.byType(TextField), findsOneWidget);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: t.getCenter(find.byTooltip('List of marks')));
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(milliseconds: 500)); // fully shown, as one that is still coming can go at once
    expect(find.text('List of marks'), findsOneWidget, reason: 'the hint of the button');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(TextField), findsNothing, reason: 'the search is closed by the first press');
    expect(find.text('List of marks'), findsNothing, reason: 'and so is the hint');
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('Escape closes a window by one press, also while a hint is shown in it', (t) async {
    await show(t);
    unawaited(
      showDialog<void>(
        context: t.element(find.text('All papers')),
        builder: (_) => const AlertDialog(
          title: Tooltip(message: 'A hint', child: Text('A window')),
        ),
      ),
    );
    await t.pumpAndSettle();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: t.getCenter(find.text('A window')));
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('A hint'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle(const Duration(milliseconds: 20));
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
    expect(find.text('A hint'), findsNothing);
    expect(find.text('A window'), findsNothing);
  });

  testWidgets('Escape does nothing any more if what it was for is gone before the hint is', (t) async {
    await show(t);
    final place = t.element(find.text('All papers'));
    void open(String name) => unawaited(
      showDialog<void>(
        context: place,
        builder: (_) => AlertDialog(
          title: Tooltip(message: 'Hint of $name', child: Text(name)),
        ),
      ),
    );
    open('Window 1');
    await t.pumpAndSettle();
    open('Window 2');
    await t.pumpAndSettle();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: t.getCenter(find.text('Window 2')));
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Hint of Window 2'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    Navigator.of(place, rootNavigator: true).pop(); // as by a click beside it
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('Window 2'), findsNothing);
    expect(find.text('Window 1'), findsOneWidget);
  });

  testWidgets('a theme is chosen in the library or over a paper, and kept', (t) async {
    await show(t);
    GlassLook look(Finder f) => GlassLook.of(t.element(f));
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark; // a device set to dark changes nothing
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await t.pump();
    expect(look(find.text('All papers')), GlassLook.light);
    await t.tap(find.byTooltip('Theme'));
    await t.pumpAndSettle();
    await t.tap(find.text('Black'));
    await t.pumpAndSettle();
    expect(look(find.text('All papers')).page, AppTheme.of('black').page);
    expect(Theme.of(t.element(find.text('All papers'))).brightness, Brightness.dark);
    expect(app.store.kv('theme'), 'black');

    await t.tap(find.text('One page.pdf'));
    await until(t, () => find.byType(PdfViewer).evaluate().isNotEmpty);
    PdfViewerParams params() => t.widget<PdfViewer>(find.byType(PdfViewer)).params;
    expect(params().darkMode?.toneCurve, AppTheme.of('black').page.curve);
    await t.tap(find.byTooltip('Theme'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cyan'));
    await t.pumpAndSettle();
    expect((params().darkMode, params().pageImageColorFilter), (null, AppTheme.of('cyan').page.filter));
    expect(app.store.kv('theme'), 'cyan');
    await t.tap(find.byTooltip('Back'));
    await until(t, () => find.byType(PdfViewer).evaluate().isEmpty);

    await t.pumpWidget(const SizedBox());
    await show(t);
    expect(look(find.text('All papers')).page, AppTheme.of('cyan').page);
    await t.pump(const Duration(seconds: 2)); // the reader's own clock, for papers that open slowly
  });

  for (final theme in AppTheme.all) {
    testWidgets('a twentieth of the page shines through the chat, a tenth through the list of marks: ${theme.name}', (
      t,
    ) async {
      app.store.setKv('theme', theme.id);
      await openWith(t, 'Read');
      t.view.physicalSize = const Size(1400, 800); // a test's letters are wide, and the tools need room beside the chat
      await t.pump(const Duration(seconds: 1));
      final reader = t.widget<PageLayer>(find.byType(PageLayer).first).reader;
      // At the left edge of the chat, and of the list, there is nothing on them.
      Future<int> green(Offset at) async => (await shown(t, at & const Size(1, 1)))[1];
      Future<double> through(Offset at) async {
        final bare = await green(at);
        final page = t.widget<PageLayer>(find.byType(PageLayer).first), box = t.getRect(find.byType(PageLayer).first);
        final (:x, :y) = PageMap(page.page, page.size).toPage(at - box.topLeft);
        reader.add(
          Ink(
            id: 'black',
            page: 1,
            color: 0xFF000000,
            width: 30,
            strokes: [
              [(x: x - 20, y: y), (x: x + 20, y: y)],
            ],
          ),
        );
        await t.pump(const Duration(milliseconds: 100));
        final inked = await green(at);
        reader.undo();
        await t.pump(const Duration(milliseconds: 100));
        expect(await green(at), bare);
        return (bare - inked) / 255;
      }

      Offset edge() =>
          t.getRect(find.byWidgetPredicate((w) => w is Glass && w.behind == Behind.drawn)).centerLeft +
          const Offset(6, 30);
      Future<void> press(String hint) async {
        await t.tap(find.byTooltip(hint));
        for (var i = 0; i < 60; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
      }

      const chat = 'Ask an AI about this paper', list = 'List of marks';
      final bare = await through(const Offset(900, 500));
      expect(bare.abs(), greaterThan(0.6), reason: 'the ink is on the page');
      await press(chat);
      expect(await through(edge()) / bare, closeTo(0.05, 0.006));
      await press(list);
      expect(await through(edge()) / bare, closeTo(0.1, 0.006));
      app.chats.spot = const Offset(0.5, 0.5);
      await press(chat);
      expect(edge().dx, lessThan(700), reason: 'as a window');
      expect(await through(edge()) / bare, closeTo(0.05, 0.006));
      t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await t.pump(const Duration(seconds: 1));
      expect(await through(edge()), 0, reason: 'with less movement');
      await t.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('the page and the number of pages are there from the start', (t) async {
    await openWith(t, 'Read');
    expect(find.textContaining(RegExp(r'^1 / \d+$')), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('a notch of the wheel moves the page by all of it, gliding', (t) async {
    await openWith(t, 'Read');
    final viewer = t.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
    double top() => viewer.visibleRect.top * viewer.currentZoom;
    final from = top();
    await t.sendEventToBinding(const PointerScrollEvent(position: Offset(640, 400), scrollDelta: Offset(0, 100)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(top() - from, inExclusiveRange(5, 95));
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(top() - from, closeTo(100, 1));
    await t.pump(const Duration(seconds: 3));
  });
}
