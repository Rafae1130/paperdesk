import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

import 'glass/glass_scope.dart';

export 'orb_app.dart' if (dart.library.js_interop) 'web/orb_web.dart';

/// How lively the round picture of the talk is.
enum OrbMood {
  /// Nothing is heard yet.
  waits(0.25),
  listens(0.55),
  thinks(1.7),
  speaks(1);

  const OrbMood(this.pace);

  /// Turns go so much quicker or slower.
  final double pace;
}

/// A light in it, which goes around the middle once in so many seconds, the other way round if they are less than 0: where it starts, seen
/// from the middle, and how far it reaches to the sides and up. It fades out before it ends ([orbFade]), so that nothing in the ball has an
/// edge. All sizes are parts of the whole.
typedef OrbLight = ({Offset at, double wide, double high, double seconds, Color colour});

const orbLights = <OrbLight>[
  (at: Offset(-0.20, -0.10), wide: 0.50, high: 0.40, seconds: 7, colour: Color(0xFFFF4FB0)),
  (at: Offset(-0.18, 0.18), wide: 0.50, high: 0.38, seconds: -9, colour: Color(0xFF1FF0E2)),
  (at: Offset(0.22, -0.14), wide: 0.44, high: 0.50, seconds: 5.5, colour: Color(0xFFA15BFF)),
  (at: Offset(0.24, 0.20), wide: 0.42, high: 0.34, seconds: -12, colour: Color(0xE62F7BFF)),
  (at: Offset(0.05, 0.03), wide: 0.34, high: 0.25, seconds: -6.5, colour: Color(0xD9FFFFFF)),
];

/// How much of a light is left on the way to its end.
const orbFade = [(0.0, 1.0), (0.18, 0.9), (0.36, 0.66), (0.54, 0.38), (0.72, 0.16), (0.87, 0.04), (1.0, 0.0)];

/// The ball itself, from its middle to its rim, and how much room is left around it.
const orbGround = [(0.0, Color(0xFF3B2BD0)), (0.62, Color(0xFF2A63FF)), (1.0, Color(0xFF24A6FF))];
const orbRoom = 0.03;

/// The light from above, which stays: its middle and its reach in the ball.
const orbShine = (
  at: Offset(0.5, 0.17),
  wide: 0.60,
  high: 0.44,
  colours: [(0.0, Color(0xA0FFFFFF)), (0.55, Color(0x30FFFFFF)), (1.0, Color(0x00FFFFFF))],
);

/// Drawn by the app itself.
class DrawnOrb extends StatefulWidget {
  const DrawnOrb({super.key, required this.mood, required this.level, this.floats = false});
  final OrbMood mood;
  final ValueNotifier<double> level;

  /// Over the page, with a shadow under it.
  final bool floats;

  @override
  State<DrawnOrb> createState() => _DrawnOrbState();
}

class _DrawnOrbState extends State<DrawnOrb> with SingleTickerProviderStateMixin {
  final _turned = ValueNotifier<double>(0);
  Duration _last = Duration.zero;
  double _pace = 0;
  late final Ticker _ticker = createTicker((now) {
    final t = (now - _last).inMicroseconds / 1e6;
    _last = now;
    _pace += (widget.mood.pace - _pace) * math.min(1, t * 4);
    _turned.value += math.min(t, 0.1) * _pace;
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final less = GlassScope.lessOf(context);
    if (less == _ticker.isActive) less ? _ticker.stop() : _ticker.start().ignore();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _turned.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size.infinite, painter: _OrbPainter(_turned, widget.level, widget.mood, widget.floats)),
  );
}

class _OrbPainter extends CustomPainter {
  _OrbPainter(this.turned, this.level, this.mood, this.floats) : super(repaint: Listenable.merge([turned, level]));
  final ValueNotifier<double> turned, level;
  final OrbMood mood;
  final bool floats;

  @override
  void paint(Canvas canvas, Size size) {
    final wide = size.shortestSide, t = turned.value;
    final beat = mood == OrbMood.speaks ? 0.05 * math.sin(t * 7) + 0.03 * math.sin(t * 11.3) : 0.0;
    canvas
      ..translate(size.width / 2, size.height / 2)
      ..scale(0.92 + 0.13 * level.value + beat);
    final ball = wide * (0.5 - orbRoom), all = Rect.fromCircle(center: Offset.zero, radius: ball);
    if (floats) {
      canvas.drawCircle(
        Offset(0, wide * 0.05),
        ball * 0.98,
        Paint()
          ..color = const Color(0x661A1C5C)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, wide * 0.07),
      );
    }
    canvas
      // One outline for all that is in it.
      ..saveLayer(all, Paint())
      ..drawCircle(Offset.zero, ball, Paint()..shader = _light(orbGround).createShader(all));
    final inside = Paint()..blendMode = BlendMode.srcATop;
    for (final l in orbLights) {
      _glow(canvas, l.at * wide, l.wide * wide, l.high * wide, t * 2 * math.pi / l.seconds, [
        for (final (at, much) in orbFade) (at, l.colour.withValues(alpha: l.colour.a * much)),
      ], inside);
    }
    _glow(
      canvas,
      Offset(0, (orbShine.at.dy - 0.5) * 2 * ball),
      orbShine.wide * 2 * ball,
      orbShine.high * 2 * ball,
      0,
      orbShine.colours,
      inside,
    );
    canvas
      ..drawCircle(Offset.zero, ball, inside..shader = _light(_rim).createShader(all))
      ..restore();
  }

  /// A little darker towards the rim, as a ball is.
  static const _rim = [(0.0, Color(0x001B1A8C)), (0.84, Color(0x001B1A8C)), (1.0, Color(0x461B1A8C))];

  static RadialGradient _light(List<(double, Color)> from) =>
      RadialGradient(colors: [for (final (_, c) in from) c], stops: [for (final (at, _) in from) at]);

  static void _glow(
    Canvas canvas,
    Offset at,
    double wide,
    double high,
    double turned,
    List<(double, Color)> colours,
    Paint paint,
  ) {
    canvas
      ..save()
      ..rotate(turned)
      ..translate(at.dx, at.dy)
      ..scale(1, high / wide)
      ..drawCircle(
        Offset.zero,
        wide,
        paint..shader = _light(colours).createShader(Rect.fromCircle(center: Offset.zero, radius: wide)),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_OrbPainter old) => old.mood != mood || old.turned != turned || old.level != level;
}
