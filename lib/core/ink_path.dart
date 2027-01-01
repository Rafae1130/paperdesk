/// How a pen stroke is drawn, alike on the screen and in an exported PDF.
library;

import 'dart:math' as math;

import 'annotation.dart';

/// [stroke] without the jitter of the pen's samples. Browsers also report whole pixels only, which shows as small stairs.
/// The ends stay where the pen was put down and lifted.
List<Pt> steady(List<Pt> stroke) {
  var s = stroke;
  for (var pass = 0; pass < 2 && s.length > 2; pass++) {
    s = [s.first, for (var i = 1; i < s.length - 1; i++) _between(s[i - 1], s[i], s[i + 1]), s.last];
  }
  return s;
}

/// Points far apart were drawn fast and hardly jitter; averaging those would cut corners.
Pt _between(Pt a, Pt b, Pt c) {
  const near = 2.0;
  bool far(Pt p) => (p.x - b.x).abs() + (p.y - b.y).abs() > near;
  if (far(a) || far(c)) return b;
  return (x: (a.x + 2 * b.x + c.x) / 4, y: (a.y + 2 * b.y + c.y) / 4);
}

/// Goes through [s] with its corners rounded. [curve] is a quadratic curve: control point, then end.
void traceStroke(List<Pt> s, {required void Function(Pt to) line, required void Function(Pt control, Pt to) curve}) {
  for (var i = 1; i < s.length - 1; i++) {
    // Between points close together one curve ends where the next begins.
    if (i == 1 || _far(s[i], s[i - 1])) line(_towards(s[i], s[i - 1]));
    curve(s[i], _towards(s[i], s[i + 1]));
  }
  if (s.length > 1) line(s.last);
}

double _distance(Pt a, Pt b) => math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
bool _far(Pt a, Pt b) => _distance(a, b) > 3;

/// Half way from [a] to [b], but no more than 1.5 points, so that real corners stay corners.
Pt _towards(Pt a, Pt b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final t = _far(a, b) ? 1.5 / _distance(a, b) : 0.5;
  return (x: a.x + dx * t, y: a.y + dy * t);
}
