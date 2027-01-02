import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/gestures.dart' show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:paperdesk/app_services.dart';
import 'package:paperdesk/main.dart';
import 'package:paperdesk/ui/bar_thumb.dart';
import 'package:paperdesk/ui/glass/glass.dart';
import 'package:paperdesk/ui/glass/list_bar.dart';
import 'package:paperdesk/ui/glass/themes.dart';
import 'package:paperdesk/ui/glass/tool_bar.dart';
import 'package:paperdesk/ui/page_bar.dart';
import 'package:paperdesk/ui/page_layer.dart';
import 'package:pdfrx/pdfrx.dart';

import 'export_test.dart' show makePdf;

void main() {
  group('the thumb', () {
    test('goes from one end to the other, and a place of it is a place of the paper', () {
      const bar = BarThumb(track: 700, view: 800, all: 8000);
      expect(bar.length, 70);
      expect((bar.at(0), bar.at(7200), bar.at(3600)), (0, 630, 315));
      for (final top in [0.0, 100.0, 7200.0]) {
        expect(bar.topFor(bar.at(top)), closeTo(top, 1e-6));
      }
      expect((bar.topFor(-50), bar.topFor(900)), (0, 7200), reason: 'dragged further than it can go');
      expect((bar.at(-60), bar.at(7300)), (0, 630), reason: 'a tablet pulls the pages beyond their end');
    });

    test('can be taken also in a very long paper', () {
      const bar = BarThumb(track: 700, view: 800, all: 400000);
      expect(bar.length, 44);
      expect(bar.at(bar.most), 656);
    });

    test('is not there for a paper that fits on the screen', () {
      expect(const BarThumb(track: 700, view: 800, all: 800).needed, isFalse);
      expect(const BarThumb(track: 700, view: 800, all: 900).needed, isTrue);
      expect(const BarThumb(track: 40, view: 50, all: 900).needed, isFalse, reason: 'no room for one');
    });

    for (final t in AppTheme.all) {
      test('is seen in the theme ${t.name} on white and black pages', () {
        for (final page in const [Color(0xFFFFFFFF), Color(0xFF000000)]) {
          // A dark theme leaves photos as they are; the others tint all.
          final ground = t.look.dark ? page : Color(t.look.page.shown(page.toARGB32()));
          final seen = [
            for (final c in [t.look.thumb, t.look.thumbRim]) contrast(Color.alphaBlend(c, ground), ground),
          ];
          expect(seen.any((c) => c >= 3), isTrue, reason: '$seen on $page');
        }
      });
    }
  });

  testWidgets('while the bar is dragged the tools stay as they are', (t) async {
    final motion = PageMotion();
    addTearDown(motion.dispose);
    motion
      ..scrolled(1000)
      ..dragged = true
      ..scrolled(5000);
    expect((motion.small.value, motion.moving.value), (false, true));
    motion
      ..dragged = false
      ..scrolled(5010);
    expect(motion.small.value, isFalse, reason: 'the way of the bar does not count');
    motion.scrolled(5040);
    expect(motion.small.value, isTrue);
    await t.pump(const Duration(seconds: 1));
  });

  group('over the pages of an installed app', () {
    late Directory dir;
    late AppServices app;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('paperdesk_bar');
      Pdfrx.cacheDirectoryPath ??= dir.path;
      await pdfrxFlutterInitialize();
      app = await AppServices.start(Options(['--data-dir=${dir.path}/library']));
      await app.import(XFile(makePdf('${dir.path}/Long.pdf', 0, pages: 40)));
    });

    tearDown(() {
      app.dispose();
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows keeps files that are still open; the system clears its temporary folder.
      }
    });

    late PdfViewerController viewer;
    double top() => viewer.visibleRect.top * viewer.currentZoom;
    final opacity = find.descendant(of: find.byType(PageBar), matching: find.byType(FadeTransition));
    bool shown(WidgetTester t) =>
        opacity.evaluate().isNotEmpty && t.widget<FadeTransition>(opacity.first).opacity.value > 0.9;
    Rect thumb(WidgetTester t) => t.getRect(opacity.first);
    final label = find.descendant(of: find.byType(PageBar), matching: find.textContaining(' / 40'));

    Future<void> open(WidgetTester t) async {
      t.binding.shouldPropagateDevicePointerEvents = true; // as the app itself: a resting hand is cancelled
      addTearDown(() => t.binding.shouldPropagateDevicePointerEvents = false);
      t.view
        ..physicalSize = const Size(1280, 800)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(PaperdeskApp(app: app));
      await t.pumpAndSettle();
      await t.tap(find.text('Long.pdf'));
      for (var i = 0; i < 100 && find.byType(PageLayer).evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pump(const Duration(seconds: 3));
      viewer = t.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
    }

    Future<void> frames(WidgetTester t, [int n = 40]) async {
      for (var i = 0; i < n; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
    }

    Future<void> wheel(WidgetTester t, Offset at, double by) async {
      await t.sendEventToBinding(PointerScrollEvent(position: at, scrollDelta: Offset(0, by)));
      await frames(t);
    }

    /// Until the bar has faded away.
    Future<void> over(WidgetTester t) async {
      await t.pump(const Duration(seconds: 3));
      await frames(t, 20);
    }

    testWidgets('it comes when they move and goes when they rest', (t) async {
      await open(t);
      expect(shown(t), isFalse);
      await wheel(t, const Offset(640, 400), 300);
      expect(shown(t), isTrue);
      expect(label, findsNothing, reason: 'only while it is dragged');
      await t.pump(const Duration(milliseconds: 600));
      expect(shown(t), isTrue);
      await frames(t, 100);
      expect(opacity, findsNothing);
      await over(t);
    });

    testWidgets('a finger drags it through the paper, and it says the page', (t) async {
      await open(t);
      await wheel(t, const Offset(640, 400), 300);
      final was = thumb(t), from = top();
      expect(was.height, 44);
      final g = await t.startGesture(was.centerLeft + const Offset(4, 0));
      await frames(t, 2);
      expect(label, findsOneWidget);
      await g.moveBy(const Offset(0, 2));
      await frames(t, 2);
      expect(top(), from, reason: 'a finger that only lies there');
      await g.moveBy(const Offset(0, 4));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(0, 30));
        await frames(t, 1);
      }
      await frames(t, 3); // the viewer tells of another page a moment later
      expect(thumb(t).top - was.top, closeTo(306 - BarThumb.slack, 1));
      expect(top() - from, greaterThan(20000));
      expect(label, findsOneWidget);
      expect(t.widget<Text>(label).data, '${viewer.pageNumber} / 40');
      expect(viewer.pageNumber, greaterThan(10));
      expect(t.widget<GlassToolBar>(find.byType(GlassToolBar)).motion.small.value, isTrue, reason: 'as before');
      await g.moveBy(const Offset(0, 2000));
      await frames(t, 3);
      expect(t.widget<Text>(label).data, '40 / 40');
      // To the very end: the pages do not hear of the finger and do not go along with it.
      expect(top(), closeTo(viewer.documentSize.height * viewer.currentZoom - viewer.viewSize.height, 1));
      await g.up();
      await frames(t, 2);
      expect(label, findsNothing);
      await over(t);
      expect(opacity, findsNothing);
    });

    testWidgets('hidden it takes nothing: a finger scrolls at the edge', (t) async {
      await open(t);
      await wheel(t, const Offset(640, 400), 300);
      final at = thumb(t).center;
      await over(t);
      expect(opacity, findsNothing);
      final from = top();
      final g = await t.startGesture(at);
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(0, -20));
        await frames(t, 1);
      }
      expect(top() - from, inExclusiveRange(100, 210), reason: 'as far as the finger');
      await g.up();
      await over(t);
    });

    testWidgets('a mouse near the edge makes it come, and a click beside the thumb goes there', (t) async {
      await open(t);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(640, 400));
      addTearDown(mouse.removePointer);
      await frames(t, 20);
      expect(shown(t), isFalse);
      await mouse.moveTo(const Offset(1272, 500));
      await frames(t, 200);
      expect(shown(t), isTrue, reason: 'as long as the mouse is there');
      await mouse.down(const Offset(1272, 500));
      await frames(t, 2);
      expect(thumb(t).center.dy, closeTo(500, 1));
      expect(top(), greaterThan(10000));
      final there = top();
      await mouse.moveBy(const Offset(-30, 50));
      await frames(t, 2);
      expect(thumb(t).center.dy, closeTo(550, 1), reason: 'and it can be dragged on');
      expect(top(), greaterThan(there));
      await mouse.up();
      final on = top();
      await wheel(t, thumb(t).center, 100);
      expect(top() - on, closeTo(100, 1), reason: 'the wheel over the thumb');
      final pad = await t.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(thumb(t).center);
      await pad.panZoomUpdate(thumb(t).center, pan: const Offset(0, -80));
      await pad.panZoomEnd();
      await frames(t, 2);
      expect(top() - on, closeTo(180, 1), reason: 'two fingers on a touch pad');
      await mouse.moveTo(const Offset(640, 400));
      await over(t);
      expect(opacity, findsNothing);
    });

    testWidgets('a hand on it does nothing once the pen comes down', (t) async {
      await open(t);
      await t.tap(find.descendant(of: find.byType(GlassToolBar), matching: find.text('Pen')));
      await frames(t);
      await wheel(t, const Offset(640, 400), 300);
      final hand = await t.startGesture(thumb(t).center);
      await frames(t, 1);
      final pen = await t.startGesture(const Offset(400, 300), kind: PointerDeviceKind.stylus);
      await frames(t, 1);
      final from = top();
      await hand.moveBy(const Offset(0, 60));
      await pen.moveBy(const Offset(50, 0));
      await frames(t, 2);
      expect(top(), from);
      expect(label, findsNothing);
      await pen.up();
      await over(t);
    });
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('a list shows one while it scrolls, on ${platform.name}', (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: GlassLook.light.theme.copyWith(platform: platform),
          home: Scaffold(
            body: ListBar(
              child: ListView(children: [for (var i = 0; i < 60; i++) ListTile(title: Text('Paper $i'))]),
            ),
          ),
        ),
      );
      final bar = find.byType(RawScrollbar);
      expect(bar, findsOneWidget);
      expect(bar, isNot(paints..rrect()));
      await t.drag(find.byType(ListView), const Offset(0, -200));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(bar, paints..rrect(color: GlassLook.light.thumb));
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(bar, isNot(paints..rrect()));
    });
  }
}
