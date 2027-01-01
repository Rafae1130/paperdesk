import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/annotation.dart';
import 'package:paperdesk/core/ink_path.dart';

void main() {
  /// How much a stroke changes direction in all, in radians.
  double turning(List<Pt> s) {
    var sum = 0.0;
    for (var i = 2; i < s.length; i++) {
      final a = atan2(s[i - 1].y - s[i - 2].y, s[i - 1].x - s[i - 2].x);
      final b = atan2(s[i].y - s[i - 1].y, s[i].x - s[i - 1].x);
      sum += (atan2(sin(b - a), cos(b - a))).abs();
    }
    return sum;
  }

  test('a slow slanted line reported in whole steps loses most of its stairs', () {
    // Half a point is one pixel at the usual zoom of an iPad.
    final stairs = [for (var i = 0; i < 60; i++) (x: i * 0.5, y: (i * 0.3 / 0.5).round() * 0.5)];
    final s = steady(stairs);
    expect(s, hasLength(stairs.length));
    expect((s.first, s.last), (stairs.first, stairs.last), reason: 'the ends stay where the pen was');
    expect(turning(s), lessThan(turning(stairs) / 2));
    for (var i = 0; i < s.length; i++) {
      expect((s[i].x - stairs[i].x).abs() + (s[i].y - stairs[i].y).abs(), lessThan(0.5));
    }
  });

  test('a fast stroke keeps its corners', () {
    final fast = [(x: 0.0, y: 0.0), (x: 20.0, y: 0.0), (x: 20.0, y: 20.0), (x: 40.0, y: 20.0)];
    expect(steady(fast), fast);
  });

  test('dots and very short strokes stay as they are', () {
    for (final s in [
      <Pt>[],
      [(x: 1.0, y: 2.0)],
      [(x: 1.0, y: 2.0), (x: 1.5, y: 2.0)],
    ]) {
      expect(steady(s), s);
    }
  });

  test('points close together give one curve each, and no empty lines between them', () {
    final s = [for (var i = 0; i < 20; i++) (x: i * 1.0, y: i % 2 * 1.0)];
    var lines = 0, curves = 0;
    traceStroke(s, line: (_) => lines++, curve: (_, _) => curves++);
    expect((lines, curves), (2, 18));
  });

  test('the drawn line starts and ends at the stroke, without gaps, and never far from it', () {
    final random = Random(3);
    for (var n = 2; n < 40; n++) {
      final s = [for (var i = 0; i < n; i++) (x: i * 2 + random.nextDouble() * 6, y: random.nextDouble() * 30)];
      final drawn = <Pt>[s.first];
      traceStroke(s, line: drawn.add, curve: (c, to) => drawn.addAll([c, to]));
      expect((drawn.first, drawn.last), (s.first, s.last));
      final box = Box.around(s);
      expect(drawn.every((p) => box.contains(p, 0.001)), isTrue);
      // Every corner is a control point, so the curve touches or nearly touches each sample.
      expect(s.every(drawn.contains), isTrue);
    }
  });
}
