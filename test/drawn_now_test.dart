import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:paperdesk/core/annotation.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/live/drawn_now.dart';
import 'package:paperdesk/live/live_papers.dart';
import 'package:paperdesk/ui/page_layer.dart';
import 'package:paperdesk/ui/page_map.dart';
import 'package:paperdesk/ui/reader_controller.dart';
import 'package:paperdesk/ui/stroke.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import 'fake_remote.dart';
import 'live_papers_test.dart' show Live, Net, rounds;
import 'sync_support.dart';

/// With one line of ten letters, 100 points from the left and 700 from the bottom.
class _Page extends Fake implements PdfPage {
  @override
  int get pageNumber => 1;
  @override
  double get width => 600;
  @override
  double get height => 800;
  @override
  PdfPageRotation get rotation => PdfPageRotation.none;
  @override
  Future<PdfPageRawText> loadText() async =>
      PdfPageRawText('abcdefghij', [for (var i = 0; i < 10; i++) PdfRect(100 + 10.0 * i, 712, 110 + 10.0 * i, 700)]);
}

/// A device with the paper open, as its screen shows it.
class _Desk {
  _Desk(this.at, this.doc) : reader = ReaderController(at.store, doc, live: at.live) {
    at.live.opened(doc);
    addTearDown(close);
    for (final l in [reader, reader.coming]) {
      l.addListener(() => seen.add(shown()));
    }
  }
  final Live at;
  final String doc;
  final ReaderController reader;
  Store get store => at.store;

  bool _closed = false;
  void close() {
    if (!_closed) reader.dispose();
    _closed = true;
  }

  /// The marks on a page, those that are still being drawn elsewhere with a "~".
  String shown([int page = 1]) => [
    for (final a in reader.onPage(page))
      if (!reader.coming.gone.contains(a.id)) a.id,
    for (final a in reader.coming.onPage(page)) '~${a.id}',
  ].join(' ');

  /// What [shown] said whenever something changed.
  final seen = <String>[];

  List<Pt> line([int page = 1]) => (reader.coming.onPage(page).single as Ink).strokes.single;

  Stroke stroke([Tool tool = Tool.pen]) {
    reader.tool = tool;
    return Stroke(reader, Offset.zero);
  }

  /// The pen goes on to these places, in points on [page], all moved by [by].
  void write(Stroke k, List<double> xs, {int? page = 1, double by = 0}) {
    for (final x in xs) {
      k.write((x: x, y: 100));
      reader.telling.line(
        k.id,
        k.line,
        () => page == null ? null : (page: page, at: by, onPage: (p) => (x: p.x + by, y: p.y)),
        colour: k.colour,
        width: k.width,
      );
    }
  }

  void lift(Stroke k) {
    reader.telling.end();
    reader.add(k.ink([...k.line], page: 1));
  }
}

/// Longer than the pen waits between two messages.
Future<void> moment() => Future.delayed(const Duration(milliseconds: 40));

void main() {
  late FakeCloud cloud;
  late Net net;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('drawn');
    cloud = FakeCloud();
    net = Net();
    Live.wait = const Duration(seconds: 30);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// Devices that have the same paper open and are connected.
  Future<List<_Desk>> desks([int n = 2]) async {
    final all = [for (var i = 0; i < n; i++) Live(Device('d$i', cloud), net)];
    all.first.d.add('p');
    for (final l in all) {
      await l.d.engine.sync();
    }
    final desks = [for (final l in all) _Desk(l, l.store.docs().single.id)];
    await rounds(all);
    expect([for (final l in all) l.live.connected], List.filled(n, n - 1));
    return desks;
  }

  List<String> told() => [for (final w in net.up) ...w.sent.where((t) => t.contains('"t":"ink"'))];

  test('a line grows on the other device while it is drawn, and then the mark is in its place', () async {
    final [a, b] = await desks();
    final k = a.stroke();
    a.write(k, [10]);
    await pumpEventQueue();
    expect(b.line(), [(x: 10.0, y: 100.0)], reason: 'the first point goes at once');
    final first = b.reader.coming.onPage(1).single as Ink;
    expect((first.id, first.color, first.width), (k.id, k.colour, k.width));
    a.write(k, [20, 30, 40.04]);
    await pumpEventQueue();
    expect(told(), hasLength(1), reason: 'and then not every one on its own');
    await moment();
    expect(told(), hasLength(2));
    expect(b.line(), [
      for (final x in [10.0, 20.0, 30.0, 40.0]) (x: x, y: 100.0),
    ]);
    expect((b.store.marks(b.doc), a.store.marks(a.doc)), (0, 0), reason: 'nothing of it is saved');

    b.seen.clear();
    a.write(k, [50]);
    await moment();
    a.write(k, [60]);
    a.lift(k);
    await pumpEventQueue();
    expect(b.shown(), k.id);
    expect(b.seen.toSet(), {'~${k.id}', k.id}, reason: 'never both, and never none');
    expect((b.reader.onPage(1).single as Ink).strokes.single, hasLength(6));
    await moment();
    expect(b.shown(), k.id);
  });

  test('a second stroke right after the first does not wait, and the first is not confused with it', () async {
    final [a, b] = await desks();
    final one = a.stroke(), two = a.stroke();
    a.write(one, [10, 20]);
    a.reader.telling.end(); // on the web the mark is saved a picture later
    a.write(two, [200]);
    await pumpEventQueue();
    expect(b.shown(), '~${one.id} ~${two.id}');
    expect((b.reader.coming.onPage(1).first as Ink).strokes.single, hasLength(2));
    a.reader.add(one.ink([...one.line], page: 1));
    await pumpEventQueue();
    expect(b.shown(), '${one.id} ~${two.id}');
  });

  test('a stroke that comes to nothing goes from the other screen, and one that is undone too', () async {
    final [a, b] = await desks();
    var k = a.stroke();
    a.write(k, [10, 20]);
    await pumpEventQueue();
    expect(b.shown(), '~${k.id}');
    a.reader.telling.off(k.id);
    await pumpEventQueue();
    expect(b.shown(), '');
    await moment();
    expect(b.shown(), '', reason: 'nothing of it comes later');

    k = a.stroke();
    a.write(k, [10, 20]);
    await pumpEventQueue();
    b.seen.clear();
    a
      ..lift(k)
      ..reader.undo();
    await pumpEventQueue();
    expect((b.shown(), b.reader.onPage(1).length), ('', 0));

    k = a.stroke();
    a.write(k, [10, 20]);
    await pumpEventQueue();
    a.close();
    await pumpEventQueue();
    expect(b.shown(), '', reason: 'the paper was closed under the pen');
  });

  test('on another page, or in another place, all of the line comes anew', () async {
    final [a, b] = await desks();
    final k = a.stroke();
    a.write(k, [10, 20]);
    await moment();
    a.write(k, [30], by: 5);
    await moment();
    expect(b.line().map((p) => p.x), [15, 25, 35]);
    a.write(k, [40], page: 2);
    await moment();
    expect((b.shown(1), b.shown(2)), ('', '~${k.id}'));
    expect(b.line(2).map((p) => p.x), [10, 20, 30, 40]);
    a.write(k, [50], page: null);
    await moment();
    expect((b.shown(1), b.shown(2)), ('', ''), reason: 'beside all pages nothing is kept');
    final before = told().length;
    a.write(k, [60], page: null);
    await moment();
    expect(told(), hasLength(before), reason: 'which is said once');
    a.write(k, [70]);
    await moment();
    expect(b.line(), hasLength(7));
  });

  test('marks under the eraser go there at once, and do not come back before they are deleted', () async {
    final [a, b] = await desks();
    Ink ink(String id, int page) => Ink(
      id: id,
      page: page,
      color: 0xFF000000,
      width: 1,
      strokes: const [
        [(x: 1, y: 1)],
      ],
    );
    for (final (id, page) in [('x', 1), ('y', 1), ('z', 2)]) {
      a.reader.add(ink(id, page));
    }
    await pumpEventQueue();
    expect((b.shown(1), b.shown(2)), ('x y', 'z'));
    b.seen.clear();
    final k = a.stroke(Tool.eraser);
    k.erase(a.reader.onPage(1).take(1), (x: 1, y: 1), 5);
    a.reader.telling.erase(k.id, k.erased.keys);
    await pumpEventQueue();
    expect((b.shown(1), b.store.marks(b.doc)), ('y', 3));
    k.erase(a.reader.onPage(2), (x: 1, y: 1), 5);
    a.reader.telling.erase(k.id, k.erased.keys);
    await moment();
    expect((b.shown(1), b.shown(2)), ('y', ''));
    a.reader.erase(k.erased.values);
    a.reader.telling.off(k.id);
    await pumpEventQueue();
    expect((b.shown(1), b.shown(2), b.store.marks(b.doc)), ('y', '', 1));
    expect(b.seen.toSet(), {'y'});
    expect(b.reader.coming.gone, isEmpty);

    // Broken off, they stay.
    final l = a.stroke(Tool.eraser);
    l.erase(a.reader.onPage(1), (x: 1, y: 1), 5);
    a.reader.telling.erase(l.id, l.erased.keys);
    await pumpEventQueue();
    expect(b.shown(), '');
    a.reader.telling.off(l.id);
    await pumpEventQueue();
    expect(b.shown(), 'y');
  });

  test('a highlight is shown while it is drawn, and goes if nothing is under it', () async {
    final [a, b] = await desks();
    final page = _Page(), map = PageMap.points(page);
    final text = await a.reader.textOf(page);
    for (final (to, there) in [(const Offset(165, 94), true), (const Offset(400, 600), false)]) {
      final from = there ? const Offset(101, 94) : const Offset(390, 590), k = a.stroke(Tool.highlight)..text = text;
      a.reader.telling.highlight(k.id, () => k.marked(map, from, to));
      await pumpEventQueue();
      if (there) {
        k.at = const Offset(9, 9); // no tap
        a.reader.telling.highlight(k.id, () => k.marked(map, from, to));
        await moment();
        final h = b.reader.coming.onPage(1).single as Highlight;
        expect(h.color, k.colour);
        expect(h.lines.single.toJson(), [100, 700, 170, 712]);
      } else {
        // As if it had been over words before.
        a.reader.telling.highlight(k.id, () => const Highlight(id: '', page: 1, color: 1, lines: [Box(1, 1, 2, 2)]));
        await moment();
        expect(b.reader.coming.onPage(1), hasLength(1));
      }
      b.seen.clear();
      a.reader.telling.end();
      await a.reader.highlightAlong(page, map, from, to, colour: k.colour, id: k.id);
      await pumpEventQueue();
      expect(b.reader.coming.onPage(1), isEmpty);
      if (there) {
        expect(b.shown(), k.id);
        expect(b.seen.toSet(), {k.id}, reason: 'never both, and never none');
      } else {
        expect(b.store.marks(b.doc), 1);
      }
    }
  });

  test('when a line breaks, what came over it goes, and nothing else', () async {
    final [a, b, c] = await desks(3);
    final k = a.stroke(), l = b.stroke();
    a.write(k, [10, 20]);
    b.write(l, [30, 40]);
    await pumpEventQueue();
    expect(c.shown(), '~${k.id} ~${l.id}');
    for (final w in net.up.toList()) {
      if (w.sent.any((t) => t.contains(k.id))) w.close();
    }
    await pumpEventQueue();
    expect(c.shown(), '~${l.id}');
    net.part();
    await pumpEventQueue();
    expect((b.shown(), c.shown()), ('', ''));
    b.write(l, [50]);
    b.lift(l);
    expect(b.shown(), l.id, reason: 'alone it goes on as ever');
  });

  test('nothing is done for a paper that is not open there, and one opened meanwhile gets all of the line', () async {
    final [a, b] = await desks();
    b.at.live.closed(b.doc);
    final k = a.stroke();
    a.write(k, [10, 20]);
    await moment();
    expect((b.shown(), b.seen.length), ('', 0));
    b.at.live.opened(b.doc);
    await pumpEventQueue();
    a.write(k, [30]);
    await moment();
    expect(b.line().map((p) => p.x), [10, 20, 30]);

    b.at.live.closed(b.doc);
    a.lift(k);
    await pumpEventQueue();
    expect(b.shown(), k.id, reason: 'the mark comes in any case');
  });

  test('without another device nothing is said, and one that is asked for something unknown goes on', () async {
    final l = Live(Device('alone', cloud), net), doc = l.d.add('p');
    final reader = ReaderController(l.store, doc, live: l.live);
    addTearDown(reader.dispose);
    var asked = 0;
    reader.telling.line(
      'x',
      [(x: 1, y: 1)],
      () {
        asked++;
        return null;
      },
      colour: 1,
      width: 1,
    );
    expect(asked, 0);

    final [a, b] = await desks();
    for (final strange in [
      {'t': 'of a later version'},
      {'t': 'ink', 'paper': a.store.doc(a.doc)!.remoteId, 'id': 'q', 'shape': 'circle'},
      {'t': 'ink', 'paper': 'unknown', 'id': 'q', 'off': true},
    ]) {
      for (final w in net.up) {
        w.onText!('.${jsonEncode(strange)}');
      }
    }
    final k = a.stroke();
    a.write(k, [1, 2]);
    a.lift(k);
    await pumpEventQueue();
    expect(b.shown(), k.id);
  });

  Map<String, Object?> piece(int n, List<num> xs, {int page = 1}) => {
    'id': 'k',
    'page': page,
    'c': 0xFF112233,
    'w': 2,
    'n': n,
    'p': [
      for (final x in xs) ...[x, 5],
    ],
  };

  testWidgets('a line whose beginning is missing is shown from there on; one without news goes after a while', (
    t,
  ) async {
    final there = DrawnThere();
    List<double> xs() => [for (final a in there.onPage(1)) ...(a as Ink).strokes.single.map((p) => p.x)];
    there.take('a', piece(7, [10, 20]));
    expect(xs(), [10, 20]);
    there.take('a', piece(9, [30]));
    expect(xs(), [10, 20, 30]);
    there.take('a', piece(8, [25, 35]));
    expect(xs(), [10, 25, 35], reason: 'said again');
    there.take('a', piece(20, [90]));
    expect(xs(), [90], reason: 'not joined over the gap');
    there.take('a', piece(0, [1, 2.5]));
    expect(xs(), [1, 2.5]);
    there.take('a', piece(2, []));
    expect(xs(), [1, 2.5]);
    there.take('a', piece(5, []));
    expect(xs(), isEmpty);
    there.take('a', piece(0, [1, 2]));
    final same = there.onPage(1);
    there.take('b', piece(0, [1], page: 2)..['id'] = 'l');
    expect(identical(there.onPage(1), same), isTrue, reason: 'the other page need not be drawn');

    await t.pump(const Duration(seconds: 9));
    there.take('a', piece(2, []));
    await t.pump(const Duration(seconds: 2));
    expect(xs(), [1, 2]);
    expect(there.onPage(2), isEmpty);
    await t.pump(const Duration(seconds: 9));
    expect(there.onPage(1), isEmpty);
    there.take('a', piece(0, [1, 2]));
    there.dispose();
  });

  /// The same page on two devices, in the installed apps.
  group('on the screen', () {
    late Store here, other;
    late ReaderController a, b;

    Future<void> show(WidgetTester t, {bool marks = false}) async {
      (here, other) = (Store(sqlite3.openInMemory()), Store(sqlite3.openInMemory()));
      final docs = [
        for (final s in [here, other]) s.addPdf(name: 'a', path: 'a', size: 1, md5: 'x'),
      ];
      b = ReaderController(other, docs[1]);
      a = ReaderController(here, docs[0], live: _Direct((what) => b.coming.take('a', what)));
      for (final r in [a, b]) {
        if (marks) {
          r.add(
            Ink(
              id: 'old',
              page: 1,
              color: 0xFF000000,
              width: 2,
              strokes: const [
                [(x: 50, y: 700), (x: 90, y: 700)],
              ],
            ),
          );
        }
      }
      t.view
        ..physicalSize = const Size(1200, 800)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Row(
            textDirection: TextDirection.ltr,
            children: [
              for (final r in [a, b]) PageLayer(page: _Page(), size: const Size(600, 800), reader: r),
            ],
          ),
        ),
      );
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      a.dispose();
      b.dispose();
      here.close();
      other.close();
      await t.pump(const Duration(seconds: 11));
    }

    /// How many pixels the right one of the two has that are not bare.
    Future<int> inked(WidgetTester t) async {
      final screen = t.binding.renderViews.single.debugLayer! as OffsetLayer;
      return (await t.runAsync(() async {
        final image = await screen.toImage(const Rect.fromLTWH(600, 0, 600, 800));
        final data = (await image.toByteData())!.buffer.asUint8List();
        image.dispose();
        var n = 0;
        for (var i = 3; i < data.length; i += 4) {
          if (data[i] > 60 && data[i - 1] + data[i - 2] + data[i - 3] < 600) n++;
        }
        return n;
      }))!;
    }

    testWidgets('a line of the pen grows on the other one, and goes when it is broken off', (t) async {
      await show(t);
      a.tool = Tool.pen;
      await t.pump();
      expect(await inked(t), 0);
      final pen = await t.startGesture(const Offset(100, 100), kind: PointerDeviceKind.stylus);
      var before = 0;
      for (var i = 0; i < 5; i++) {
        await pen.moveBy(const Offset(20, 0));
        await t.pump(const Duration(milliseconds: 30));
        final now = await inked(t);
        expect(now, greaterThan(before), reason: 'after $i steps');
        before = now;
      }
      expect(other.marks(b.docId), 0);
      await t.pump(const Duration(seconds: 30));
      expect(await inked(t), before, reason: 'a pen that rests is still there');
      await pen.cancel();
      await t.pump();
      expect(await inked(t), 0);
      await close(t);
    });

    testWidgets('a mark under the eraser goes from the other one at once', (t) async {
      await show(t, marks: true);
      a.tool = Tool.eraser;
      await t.pump();
      expect(await inked(t), greaterThan(50));
      final pen = await t.startGesture(const Offset(70, 80), kind: PointerDeviceKind.stylus);
      await pen.moveBy(const Offset(0, 40));
      await t.pump(const Duration(milliseconds: 1));
      expect((await inked(t), other.marks(b.docId)), (0, 1));
      await pen.cancel();
      await t.pump();
      expect(await inked(t), greaterThan(50));
      await close(t);
    });

    testWidgets('a highlight is there while it is drawn', (t) async {
      await show(t);
      a.tool = Tool.highlight;
      await t.pump();
      final pen = await t.startGesture(const Offset(101, 94), kind: PointerDeviceKind.stylus);
      await pen.moveTo(const Offset(165, 94));
      await t.pump(const Duration(milliseconds: 30));
      await t.pump();
      expect((b.coming.onPage(1).single as Highlight).lines.single.toJson(), [100, 700, 170, 712]);
      await pen.up();
      await t.pump();
      final id = a.onPage(1).single.id;
      expect(b.coming.onPage(1).single.id, id, reason: 'until the mark itself is there, under the same ID');
      other.put(b.docId, id, a.onPage(1).single.toJson());
      await t.pump();
      expect((b.coming.onPage(1).length, b.onPage(1).single.id), (0, id));
      await close(t);
    });
  });
}

/// Takes what is being drawn straight to the other one.
class _Direct extends Fake implements LivePapers {
  _Direct(this.take);
  final void Function(Map<String, Object?> what) take;
  @override
  int get connected => 1;
  @override
  int newcomers = 0;
  @override
  Stream<DrawnNews> get drawn => const Stream.empty();
  @override
  void draw(String docId, Map<String, Object?> what) => take((jsonDecode(jsonEncode(what)) as Map).cast());
}
