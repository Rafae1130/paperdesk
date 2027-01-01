import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'glass_look.dart';
import 'glass_scope.dart';
import 'no_element.dart' if (dart.library.js_interop) 'web/glass_element.dart';

export 'glass_look.dart';
export 'glass_scope.dart';

/// What is behind a piece of glass.
enum Behind {
  /// Something that the app draws itself.
  app,

  /// The pages of a paper. In the web version they are elements of the web page, which the app cannot see and so not blur; there an
  /// element between them and the app's drawing does it. That puts a second canvas, as large as the screen, over the pages, so it is only
  /// for what shows for a moment, such as menus. What stays is an element as a whole: `web/page_tools.dart`.
  pages,

  /// Only the ground. Blurred it looks the same, so that is spared.
  ground,

  /// Something else draws the glass; this is only what is on it.
  drawn,
}

/// A surface of glass with [child] on it.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.surface,
    this.behind = Behind.app,
    this.opacity,
    this.radius,
    this.shadowRoom,
    this.margin = EdgeInsets.zero,
    required this.child,
  });

  final GlassSurface surface;
  final Behind behind;

  /// To fade it in and out. An [Opacity] around it would hide from it what it blurs.
  final double? opacity;
  final double? radius;

  /// How far the shadow reaches at most. Beside the web version's pages it must end before them: a shadow that only touches them puts a
  /// second canvas over all of them, and then every swipe waits for the app.
  final EdgeInsets? shadowRoom;
  final EdgeInsets margin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius ?? surface.radius), less = GlassScope.lessOf(context);
    final glass = Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: ListenableBuilder(
            listenable: GlassScope.movingOf(context),
            builder: (context, _) => _pane(shape, solid: less || GlassScope.movingOf(context).value),
          ),
        ),
        _faded(
          Material(
            type: MaterialType.transparency,
            borderRadius: shape,
            clipBehavior: Clip.antiAlias,
            textStyle: DefaultTextStyle.of(context).style.copyWith(color: surface.ink),
            child: IconTheme.merge(
              data: IconThemeData(color: surface.ink),
              child: child,
            ),
          ),
        ),
      ],
    );
    return margin == EdgeInsets.zero ? glass : Padding(padding: margin, child: glass);
  }

  /// No layer of its own for what never fades: bars and cards are drawn in one go.
  Widget _faded(Widget child) => opacity == null ? child : Opacity(opacity: opacity!, child: child);

  Widget _pane(BorderRadius shape, {required bool solid}) {
    if (behind == Behind.drawn) return const SizedBox.shrink();
    if (kIsWeb && behind == Behind.pages) {
      return GlassElement(surface: surface, radius: shape.topLeft.x, opacity: opacity ?? 1, solid: solid);
    }
    final clear = surface.clear && behind != Behind.ground;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (clear)
          ClipRRect(
            borderRadius: shape,
            child: BackdropFilter(
              enabled: !solid,
              filter: surface.filter(opacity ?? 1),
              child: const SizedBox.expand(),
            ),
          ),
        _faded(
          Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(painter: _Pane(surface, shape, shadowRoom)),
              if (clear)
                AnimatedOpacity(
                  opacity: solid ? 1 : 0,
                  // At once when the page begins to move, softly when it has come to rest.
                  duration: solid ? Duration.zero : const Duration(milliseconds: 250),
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: surface.solid, borderRadius: shape),
                  ),
                ),
              CustomPaint(painter: _Edge(surface, shape)),
            ],
          ),
        ),
      ],
    );
  }
}

/// The smallest shadow of [surface], made so small that it stays within [room]. A clip would not do: the web version's engine goes by how far
/// a drawing would reach without one, which is three times the blur.
BoxShadow? tightShadow(GlassSurface surface, EdgeInsets room) {
  final s = surface.shadows.lastOrNull;
  if (s == null) return null;
  final down = math.min(s.offset.dy, room.bottom / 5);
  // Half a pixel less, for rounding.
  final sigma = math.min(s.blurSigma, ([room.left, room.right, room.bottom - down].reduce(math.min) - 0.5) / 3);
  // As [Shadow.convertRadiusToSigma] has it, the other way round.
  return BoxShadow(color: s.color, offset: Offset(0, down), blurRadius: math.max(0, (sigma - 0.5) / 0.57735));
}

class _Pane extends CustomPainter {
  _Pane(this.surface, this.shape, this.room);
  final GlassSurface surface;
  final BorderRadius shape;
  final EdgeInsets? room;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size, r = shape.toRRect(box);
    // Only around it: under it, the shadow would show through the glass.
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(box.inflate(100))
          ..addRRect(r),
      );
    for (final s in room == null ? surface.shadows : [?tightShadow(surface, room!)]) {
      canvas.drawRRect(r.shift(s.offset), s.toPaint());
    }
    canvas.restore();
    final colours = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [surface.top, surface.bottom],
    );
    canvas.drawRRect(r, Paint()..shader = colours.createShader(box));
  }

  @override
  bool shouldRepaint(_Pane old) => old.surface != surface || old.shape != shape || old.room != room;
}

/// The light on the edges: bright above and below, less at the sides.
class _Edge extends CustomPainter {
  _Edge(this.surface, this.shape);
  final GlassSurface surface;
  final BorderRadius shape;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size, r = shape.toRRect(box);
    final light = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [surface.shine, surface.side, surface.side, surface.shine],
      stops: const [0, 0.3, 0.7, 1],
    );
    final line = Paint()..style = PaintingStyle.stroke;
    canvas
      ..drawRRect(
        r.deflate(0.65),
        line
          ..strokeWidth = 1.3
          ..shader = light.createShader(box),
      )
      ..drawRRect(
        r.inflate(0.35),
        line
          ..strokeWidth = 0.7
          ..shader = null
          ..color = surface.outline,
      );
  }

  @override
  bool shouldRepaint(_Edge old) => old.surface != surface || old.shape != shape;
}

/// Used like a [Scaffold], with the ground of the look under its body.
class GlassScaffold extends StatelessWidget {
  const GlassScaffold({
    super.key,
    this.scaffold,
    this.motion,
    this.appBar,
    this.drawer,
    this.floatingActionButton,
    required this.body,
  });

  /// The key of the [Scaffold] itself, for its drawer.
  final Key? scaffold;

  /// Of what the glass in [body] lies over.
  final PageMotion? motion;
  final PreferredSizeWidget? appBar;
  final Widget? drawer, floatingActionButton;
  final Widget body;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(gradient: GlassLook.of(context).ground),
    child: Scaffold(
      key: scaffold,
      backgroundColor: Colors.transparent,
      appBar: appBar,
      drawer: drawer,
      floatingActionButton: floatingActionButton,
      body: switch (motion) {
        final m? => GlassScope(motion: m, child: body),
        null => body,
      },
    ),
  );
}
