import 'dart:math' as math;
import 'dart:ui' show PictureRecorder;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/ui/glass/glass_look.dart';
import 'package:paperdesk/ui/glass/themes.dart';
import 'package:paperdesk/ui/page_colours.dart';
import 'package:paperdesk/ui/reader_controller.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  PageColours page(String id) => AppTheme.of(id).page;

  test('the look that the user approved stays the first one, and shows all as it is', () {
    expect(AppTheme.of(null).look(), same(GlassLook.light));
    expect(AppTheme.of('no longer there').look(less: true), same(GlassLook.plain));
    expect(page('glass').isNatural, isTrue);
    expect(page('glass').filter, isNull);
    for (final c in [...ReaderController.inkColours, ...ReaderController.highlightColours]) {
      expect(page('glass').shown(c), c);
      expect(page('white').shown(c), c);
    }
  });

  test('black ink turns white on black, and white ink black', () {
    expect(page('black').shown(0xFF000000), 0xFFF5F5F5);
    expect(page('black').shown(0xFFFFFFFF), 0xFF000000);
  });

  for (final t in AppTheme.all) {
    test('on ${t.name}, ink has the colours of the page', () {
      expect(t.page.shown(0xFF000000), t.page.ink.toARGB32());
      expect(t.page.shown(0xFFFFFFFF), t.page.paper.toARGB32());
    });

    test('on ${t.name}, every pen can be seen and told from the others', () {
      final shown = [for (final c in ReaderController.inkColours) Color(t.page.shown(c))];
      for (final c in shown) {
        expect(contrast(c, t.page.paper), greaterThan(3), reason: '$c');
      }
      expect(shown.toSet(), hasLength(shown.length));
    });

    test('on ${t.name}, highlighted words can be read', () {
      for (final h in ReaderController.highlightColours) {
        expect(t.page.shown(h), h);
        // It lies over the words as well.
        final paper = Color.alphaBlend(Color(h), t.page.paper), ink = Color.alphaBlend(Color(h), t.page.ink);
        expect(contrast(ink, paper), greaterThan(3), reason: h.toRadixString(16));
      }
    });
  }

  test('a tinted page shows a colour as a mark of that colour', () async {
    for (final t in AppTheme.all.where((t) => t.page.filter != null)) {
      final recorder = PictureRecorder(), canvas = Canvas(recorder);
      for (final (i, c) in ReaderController.inkColours.indexed) {
        canvas.drawRect(
          Rect.fromLTWH(i.toDouble(), 0, 1, 1),
          Paint()
            ..color = Color(c)
            ..colorFilter = t.page.filter,
        );
      }
      final image = await recorder.endRecording().toImage(ReaderController.inkColours.length, 1);
      final bytes = (await image.toByteData())!;
      for (final (i, c) in ReaderController.inkColours.indexed) {
        for (final (k, want) in [(0, t.page.shown(c) >> 16), (1, t.page.shown(c) >> 8), (2, t.page.shown(c))]) {
          expect(bytes.getUint8(i * 4 + k), closeTo(want & 0xFF, 1), reason: '${t.name}, ${c.toRadixString(16)}');
        }
      }
    }
  });
}
