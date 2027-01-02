import 'package:flutter/gestures.dart' show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/ui/glass/glass_look.dart';
import 'package:paperdesk/ui/glass/list_bar.dart';
import 'package:paperdesk/ui/glass/side_panel.dart';
import 'package:paperdesk/ui/list_glide.dart';
import 'package:paperdesk/ui/seen_column.dart';

class _Drawn extends CustomPainter {
  _Drawn(this.to, this.number);
  final List<int> to;
  final int number;
  @override
  void paint(Canvas canvas, Size size) => to.add(number);
  @override
  bool shouldRepaint(_Drawn old) => false;
}

const _picture = Duration(milliseconds: 16);

void main() {
  late ScrollController scroll;
  setUp(() => scroll = ScrollController());
  tearDown(() => scroll.dispose());

  Future<void> show(WidgetTester t, TargetPlatform platform, {bool less = false, void Function()? onTap}) =>
      t.pumpWidget(
        MaterialApp(
          theme: GlassLook.light.theme.copyWith(platform: platform),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: less),
              child: QuickTouch(
                child: ListBar(
                  child: SingleChildScrollView(
                    controller: scroll,
                    child: SeenColumn(
                      children: [
                        for (var i = 0; i < 60; i++)
                          SizedBox(
                            height: 100,
                            child: TextButton(onPressed: onTap, child: Text('Answer $i')),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Future<void> notch(WidgetTester t, double by, [PointerDeviceKind kind = PointerDeviceKind.mouse]) => t
      .sendEventToBinding(PointerScrollEvent(position: const Offset(400, 300), scrollDelta: Offset(0, by), kind: kind));

  testWidgets('only what is in view is drawn, and the length is that of all', (t) async {
    final drawn = <int>[];
    await t.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          controller: scroll,
          child: SeenColumn(
            children: [
              for (var i = 0; i < 40; i++)
                RepaintBoundary(
                  child: CustomPaint(painter: _Drawn(drawn, i), size: const Size(100, 100)),
                ),
            ],
          ),
        ),
      ),
    );
    expect(drawn, [0, 1, 2, 3, 4, 5]);
    expect(scroll.position.maxScrollExtent, 40 * 100 - 600);
    drawn.clear();
    scroll.jumpTo(2050);
    await t.pump();
    expect(drawn, [20, 21, 22, 23, 24, 25, 26]);
    drawn.clear();
    scroll.jumpTo(0);
    await t.pump();
    expect(drawn, isEmpty, reason: 'it was kept');
  });

  testWidgets('a glide on an iPad has no picture of standstill at its start', (t) async {
    await show(t, TargetPlatform.iOS);
    final finger = await t.startGesture(const Offset(400, 400));
    for (var i = 1; i <= 6; i++) {
      await finger.moveBy(const Offset(0, -20), timeStamp: _picture * i);
      await t.pump(_picture);
    }
    final let = scroll.offset;
    await finger.up(timeStamp: _picture * 7);
    await t.pump(_picture);
    expect(scroll.offset, greaterThan(let + 5));
    await t.pumpAndSettle();
  });

  testWidgets('a finger scrolls after 10 points, and a tap is still a tap', (t) async {
    var taps = 0;
    await show(t, TargetPlatform.iOS, onTap: () => taps++);
    final finger = await t.startGesture(const Offset(400, 400));
    await finger.moveBy(const Offset(0, -8));
    await finger.up();
    await t.pumpAndSettle();
    expect((taps, scroll.offset), (1, 0));
    final other = await t.startGesture(const Offset(400, 400));
    await other.moveBy(const Offset(0, -12));
    await other.moveBy(const Offset(0, -5));
    await t.pump();
    expect(scroll.offset, greaterThan(0));
    await other.up();
    await t.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('a notch of the wheel glides, the next goes on from its end, and a button can be pressed meanwhile', (
    t,
  ) async {
    var taps = 0;
    await show(t, TargetPlatform.windows, onTap: () => taps++);
    await notch(t, 100);
    await t.pump(_picture);
    final first = scroll.offset;
    expect(first, inExclusiveRange(5, 50));
    await t.pump(_picture);
    expect(scroll.offset, inExclusiveRange(first, 60));
    await notch(t, 100);
    await t.pump(_picture);
    await t.tapAt(const Offset(400, 300), kind: PointerDeviceKind.mouse);
    expect(taps, 1);
    await notch(t, 100);
    await t.pumpAndSettle();
    expect(scroll.offset, 300);
    await notch(t, -1000);
    await t.pumpAndSettle();
    expect(scroll.offset, 0, reason: 'not beyond its end');
  });

  testWidgets('a touch pad moves the list itself, and so does the wheel where things are to move less', (t) async {
    await show(t, TargetPlatform.windows);
    await notch(t, 30, PointerDeviceKind.trackpad);
    expect(scroll.offset, 30);
    await t.pumpAndSettle();
    await show(t, TargetPlatform.windows, less: true);
    await notch(t, 100);
    expect(scroll.offset, 130);
    await t.pumpAndSettle();
  });

  testWidgets('a swipe aslant over the talk still closes the chat', (t) async {
    bool? open;
    await t.pumpWidget(
      MaterialApp(
        theme: GlassLook.light.theme.copyWith(platform: TargetPlatform.iOS),
        home: SidePanel(
          open: true,
          onOpen: (on) => open = on,
          onSpot: (_) {},
          page: const SizedBox.expand(),
          panel: QuickTouch(
            child: ListBar(
              child: ListView(controller: scroll, children: [for (var i = 0; i < 60; i++) Text('Answer $i')]),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final finger = await t.startGesture(const Offset(560, 300));
    for (var i = 1; i <= 30; i++) {
      await finger.moveBy(const Offset(6, 4), timeStamp: _picture * i);
      await t.pump(_picture);
    }
    expect(scroll.offset, 0);
    await finger.up(timeStamp: _picture * 31);
    await t.pumpAndSettle();
    expect(open, false);
  });
}
