import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:pdfrx/pdfrx.dart';

import '../core/annotation.dart';
import '../core/ink_path.dart';
import '../core/text_layout.dart';
import '../live/drawn_now.dart';
import 'glass/glass_look.dart';
import 'mark_text.dart';
import 'page_colours.dart';
import 'page_map.dart';
import 'reader_controller.dart';
import 'stroke.dart';

/// The marks on one page, and input for the active tool.
class PageLayer extends StatefulWidget {
  const PageLayer({super.key, required this.page, required this.size, required this.reader});

  final PdfPage page;
  final Size size;
  final ReaderController reader;

  @override
  State<PageLayer> createState() => _PageLayerState();
}

class _PageLayerState extends State<PageLayer> {
  ReaderController get _r => widget.reader;
  PageMap get _map => PageMap(widget.page, widget.size);
  int get _page => widget.page.pageNumber;

  /// Finger-sized reach at any zoom, in points.
  double get _reach => 8 / _map.scale;

  /// While the pen, the highlighter or the eraser is down.
  Stroke? _stroke;
  Offset _moved = Offset.zero;

  /// Redraws only what is under the pen or finger now, not the marks already on the page.
  final _live = _Signal();

  /// Marks that an eraser on another device has touched.
  late Set<String> _gone = _r.coming.gone;

  void _came() {
    if (!identical(_gone, _r.coming.gone)) setState(() => _gone = _r.coming.gone);
  }

  @override
  void initState() {
    super.initState();
    _r.coming.addListener(_came);
  }

  @override
  void dispose() {
    _r.coming.removeListener(_came);
    _live.dispose();
    super.dispose();
  }

  // Drawing tools

  void _down(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.stylus) ReaderController.stylusSeen = true;
    final k = _stroke = Stroke(_r, e.localPosition);
    if (k.tool.marksAlong) {
      _r.textOf(widget.page).then((t) {
        k.text = t;
        if (!mounted) return;
        _live.fire();
        if (_stroke == k) _tellMarked(k);
      }, onError: (Object _) {});
    }
    _move(e.localPosition);
  }

  void _move(Offset at) {
    final k = _stroke;
    if (k == null) return;
    switch (k.tool) {
      case Tool.pen:
        if (!k.write(_map.toPage(at))) return;
        _live.fire();
        _r.telling.line(k.id, k.line, _place, colour: k.colour, width: k.width);
      case Tool.eraser:
        final marks = _r.onPage(_page), before = k.erased.length;
        for (final o in k.way(at)) {
          k.erase(marks, _map.toPage(o), _reach);
        }
        if (k.erased.length == before) return;
        setState(() {});
        _r.telling.erase(k.id, k.erased.keys);
      case Tool.highlight || Tool.askWords || Tool.askFigure:
        k.at = at;
        _live.fire();
        _tellMarked(k);
      default:
    }
  }

  Place _place() => (page: _page, at: _page, onPage: (p) => p);

  void _tellMarked(Stroke k) {
    if (k.tool == Tool.highlight) _r.telling.highlight(k.id, () => k.marked(_map, k.from, k.at));
  }

  void _up() {
    final k = _stroke;
    if (k == null) return;
    switch (k.tool) {
      case Tool.pen:
        _end();
        _r.telling.end();
        _r.add(k.ink(steady(k.line), page: _page));
      case Tool.eraser:
        _stroke = null;
        _r.erase(k.erased.values);
        if (k.erased.isNotEmpty) _r.telling.off(k.id);
        _end();
      case Tool.highlight:
        _end();
        if (k.isTap) return _r.telling.off(k.id);
        _r.telling.end();
        _r.highlightAlong(widget.page, _map, k.from, k.at, colour: k.colour, id: k.id).ignore();
      case Tool.askWords || Tool.askFigure:
        _end();
        if (!k.isTap) _r.askAlong(widget.page, _map, k.from, k.at, tool: k.tool).ignore();
      default:
    }
  }

  void _drop() {
    if (_stroke case final k?) _r.telling.off(k.id);
    _end();
  }

  /// Also shows the tool that may have been chosen meanwhile. What was being drawn has a layer of its own, which must be told that it
  /// is over: it would go on showing the stroke, over the mark that it became or after that is gone again.
  void _end() {
    setState(() => _stroke = null);
    _live.fire();
  }

  // Browsing: tap a mark to select it, tap again to edit it, drag it once selected

  Annotation? _hit(Offset at) => _r.markAt(_page, _map.toPage(at), _reach);

  void _tap(Offset at) => _r.tap(_hit(at), isLow: _isLow, edit: (a) => rewriteMark(context, _r, _map, a));

  /// Near the bottom of the screen, where the options would cover it.
  bool _isLow(Annotation a) {
    final box = context.findRenderObject()! as RenderBox, r = _map.viewRect(a.bounds);
    return box.localToGlobal(r.bottomLeft).dy > MediaQuery.sizeOf(context).height - 90 &&
        box.localToGlobal(r.topLeft).dy > 160;
  }

  List<Annotation> _shownMarks = const [];

  /// The marks at rest. The same list as before if nothing changed, so that they are not drawn again.
  List<Annotation> _atRest(Annotation? moving) {
    final marks = [
      for (final a in _r.onPage(_page))
        if (!(_stroke?.erased.containsKey(a.id) ?? false) && !_gone.contains(a.id) && a.id != moving?.id) a,
    ];
    return listEquals(marks, _shownMarks) ? _shownMarks : _shownMarks = marks;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _r,
    builder: (context, _) {
      final page = widget.page, size = widget.size;
      final sel = _r.selected?.page == _page ? _r.selected : null;
      final moving = _moved == Offset.zero ? null : sel;
      final paint = Stack(
        children: [
          // Drawn once, at one pixel per point, and then only moved and scaled by the graphics chip. The fixed size also
          // keeps rounding errors in the viewer's positions from redrawing it at every step of a scroll.
          Transform.scale(
            alignment: Alignment.topLeft,
            scale: _map.scale,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: page.width,
              maxWidth: page.width,
              minHeight: page.height,
              maxHeight: page.height,
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _MarksPainter(
                    map: PageMap(page, Size(page.width, page.height)),
                    marks: _atRest(moving),
                    reach: _reach,
                    colours: GlassLook.of(context).page,
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(painter: _ComingPainter(_r.coming, _map, GlassLook.of(context).page)),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(child: CustomPaint(painter: _LivePainter(this, sel, moving, _live))),
            ),
          ),
        ],
      );
      final Widget layer;
      switch (_stroke?.tool ?? _r.tool) {
        case Tool.browse:
          // Only marks take input here; everywhere else the viewer scrolls and selects text.
          final movable = sel != null && sel is! Highlight;
          layer = _Through(
            // A swipe or the wheel over a mark still scrolls. A selected mark is dragged instead.
            opaqueAt: movable ? (at) => _hit(at)?.id == sel.id : null,
            child: RawGestureDetector(
              gestures: {
                _TapNow: GestureRecognizerFactoryWithHandlers<_TapNow>(
                  _TapNow.new,
                  (g) => g.onTapUp = (d) => _tap(d.localPosition),
                ),
                if (movable)
                  PanGestureRecognizer: GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
                    PanGestureRecognizer.new,
                    (g) => g
                      ..onUpdate = ((d) => setState(() => _moved += d.delta))
                      ..onEnd = (_) {
                        // Another device may have changed or deleted it while it was under the finger.
                        final now = _r.current(sel), by = _moved;
                        setState(() => _moved = Offset.zero);
                        if (now == null) return;
                        final to = _map.shifted(now, by);
                        _r.selectionLow = _isLow(to);
                        _r.update(to);
                      }
                      ..onCancel = () => setState(() => _moved = Offset.zero),
                  ),
              },
              child: paint,
            ),
          );
        // Translucent, and marks ignored: what a tool does not use goes on to the viewer below, such as the wheel,
        // or a finger that scrolls while the pen writes.
        case Tool.text || Tool.note:
          layer = GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTapUp: (d) =>
                writeMark(context, _r, _map, d.localPosition, there: _hit(d.localPosition), isLow: _isLow).ignore(),
            child: IgnorePointer(child: paint),
          );
        case Tool.pen || Tool.highlight || Tool.eraser || Tool.askWords || Tool.askFigure:
          layer = RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            gestures: {
              _DrawRecognizer: GestureRecognizerFactoryWithHandlers<_DrawRecognizer>(
                _DrawRecognizer.new,
                (g) => g
                  ..allowed = ((kind) =>
                      kind != PointerDeviceKind.touch || !ReaderController.stylusSeen || _r.tool.asks)
                  ..onDown = _down
                  ..onMove = _move
                  ..onUp = _up
                  ..onCancel = _drop,
              ),
            },
            child: IgnorePointer(child: paint),
          );
      }
      return SizedBox.fromSize(size: size, child: layer);
    },
  );
}

class _Signal extends ChangeNotifier {
  void fire() => notifyListeners();
}

/// Takes part in a touch without hiding it from the viewer below, except at places that are [opaqueAt].
class _Through extends SingleChildRenderObjectWidget {
  const _Through({required this.opaqueAt, required super.child});
  final bool Function(Offset at)? opaqueAt;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderThrough(opaqueAt);

  @override
  void updateRenderObject(BuildContext context, _RenderThrough box) => box.opaqueAt = opaqueAt;
}

class _RenderThrough extends RenderProxyBox {
  _RenderThrough(this.opaqueAt);
  bool Function(Offset at)? opaqueAt;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      super.hitTest(result, position: position) && (opaqueAt?.call(position) ?? false);
}

/// Wins when the finger lifts, without waiting to see whether the viewer gets a double tap.
class _TapNow extends TapGestureRecognizer {
  @override
  void handlePrimaryPointer(PointerEvent event) {
    super.handlePrimaryPointer(event);
    if (event is PointerUpEvent) resolve(GestureDisposition.accepted);
  }
}

/// Draws from where the pen lands, and never lets a stroke turn into a scroll. A finger draws at once too, but is the viewer's again if a
/// second one comes down before it has gone far: the two are to move the page.
class _DrawRecognizer extends OneSequenceGestureRecognizer {
  bool Function(PointerDeviceKind kind) allowed = (_) => true;
  void Function(PointerDownEvent e)? onDown;
  void Function(Offset at)? onMove;
  VoidCallback? onUp, onCancel;
  int? _pointer;
  Offset _from = Offset.zero;
  bool _finger = false, _dropped = false;
  Timer? _resting;

  @override
  void addPointer(PointerDownEvent event) {
    if (_pointer != null && _finger && event.kind == PointerDeviceKind.touch) resolve(GestureDisposition.rejected);
    super.addPointer(event);
  }

  /// A hand that rests beside the pen, or any other finger that cannot draw, takes nothing away from the one that does.
  @override
  void handleNonAllowedPointer(PointerDownEvent event) {}

  /// The viewer has it. Too late for that, the line is given up all the same.
  @override
  void resolve(GestureDisposition disposition) {
    _resting?.cancel();
    if (disposition == GestureDisposition.rejected) _drop();
    super.resolve(disposition);
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _pointer) _drop();
  }

  void _drop() {
    _resting?.cancel();
    if (_pointer == null || _dropped) return;
    _dropped = true;
    onCancel?.call();
  }

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _pointer == null && event.buttons == kPrimaryButton && allowed(event.kind) && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _pointer = event.pointer;
    _from = event.position;
    _finger = event.kind == PointerDeviceKind.touch;
    _dropped = false;
    // Two fingers of a hand come down within this time. Later, one that rests would be taken for a long press.
    _finger
        ? _resting = Timer(const Duration(milliseconds: 150), () => resolve(GestureDisposition.accepted))
        : resolve(GestureDisposition.accepted);
    onDown?.call(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerMoveEvent) {
      if (_dropped) return;
      // Before the viewer takes it for a scroll.
      if (_resting?.isActive ?? false) {
        if ((event.position - _from).distance > kTouchSlop / 2) resolve(GestureDisposition.accepted);
      }
      onMove?.call(event.localPosition);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (!_dropped) {
        resolve(event is PointerUpEvent ? GestureDisposition.accepted : GestureDisposition.rejected);
        if (!_dropped) onUp?.call();
      }
      stopTrackingPointer(event.pointer);
      _pointer = null;
    }
  }

  @override
  void dispose() {
    _resting?.cancel();
    _pointer = null;
    super.dispose();
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'draw';
}

/// The marks at rest on a page.
class _MarksPainter extends CustomPainter {
  _MarksPainter({required this.map, required this.marks, required this.reach, required this.colours});

  final PageColours colours;
  final PageMap map;
  final List<Annotation> marks;
  final double reach;

  @override
  bool hitTest(Offset position) {
    final p = map.toPage(position);
    return marks.any((a) => a.hit(p, reach));
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & map.size);
    for (final a in marks) {
      _paintMark(canvas, map, a, colours);
    }
  }

  @override
  bool shouldRepaint(_MarksPainter old) =>
      colours != old.colours ||
      !identical(marks, old.marks) ||
      !identical(map.page, old.map.page) ||
      map.size != old.map.size;
}

/// What is being drawn on the user's other devices right now. On a layer of its own: it changes many times a second.
class _ComingPainter extends CustomPainter {
  _ComingPainter(this.coming, this.map, this.colours) : super(repaint: coming);

  final DrawnThere coming;
  final PageMap map;
  final PageColours colours;

  @override
  void paint(Canvas canvas, Size _) {
    final marks = coming.onPage(map.page.pageNumber);
    if (marks.isEmpty) return;
    canvas.clipRect(Offset.zero & map.size);
    for (final a in marks) {
      _paintMark(canvas, map, a, colours);
    }
  }

  @override
  bool shouldRepaint(_ComingPainter old) =>
      colours != old.colours || !identical(map.page, old.map.page) || map.size != old.map.size;
}

/// What is being drawn, marked or moved right now, and the frame around the selected mark.
class _LivePainter extends CustomPainter {
  _LivePainter(this.state, this.selected, this.moving, Listenable live)
    : size = state.widget.size,
      colours = GlassLook.of(state.context).page,
      super(repaint: live);

  final PageColours colours;
  final _PageLayerState state;
  final Annotation? selected, moving;
  final Size size;

  @override
  void paint(Canvas canvas, Size _) {
    final map = state._map, page = map.page.pageNumber;
    canvas.clipRect(Offset.zero & map.size);
    final k = state._stroke;
    if (k != null && k.tool == Tool.pen) _paintMark(canvas, map, k.ink(steady(k.line), page: page), colours);
    var framed = selected, rim = 4.0;
    if (k != null && k.tool.marksAlong) {
      if (k.marked(map, k.from, k.at) case final a?) {
        _paintMark(canvas, map, a, colours);
        if (k.tool == Tool.askFigure) (framed, rim) = (a, 0);
      }
    }
    if (moving case final a?) _paintMark(canvas, map, framed = map.shifted(a, state._moved), colours);
    if (framed != null) {
      canvas.drawRect(
        map.viewRect(framed.bounds).inflate(rim),
        Paint()
          ..color = const Color(0xFF1E88E5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_LivePainter old) =>
      colours != old.colours ||
      !identical(selected, old.selected) ||
      moving != null ||
      old.moving != null ||
      (size - old.size as Offset).distance > 0.01;
}

/// Strokes at one pixel per point, kept for as long as their mark.
final _paths = Expando<Path>();

Path _pathOf(PageMap map, List<Pt> stroke) {
  final first = map.toView(stroke.first), path = Path()..moveTo(first.dx, first.dy);
  traceStroke(
    stroke,
    line: (p) {
      final to = map.toView(p);
      path.lineTo(to.dx, to.dy);
    },
    curve: (c, p) {
      final by = map.toView(c), to = map.toView(p);
      path.quadraticBezierTo(by.dx, by.dy, to.dx, to.dy);
    },
  );
  return path;
}

void _paintMark(Canvas canvas, PageMap map, Annotation a, PageColours colours) {
  final s = map.scale, colour = Color(a is Note ? a.color : colours.shown(a.color));
  switch (a) {
    case Highlight(:final lines):
      for (final l in lines) {
        canvas.drawRect(map.viewRect(l), Paint()..color = colour);
      }
    case Ink(:final strokes, :final width):
      final pen = Paint()
        ..color = colour
        ..style = PaintingStyle.stroke
        ..strokeWidth = width * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      for (final stroke in strokes) {
        if (stroke.length == 1) {
          canvas.drawCircle(map.toView(stroke.single), width * s / 2, Paint()..color = colour);
        } else if (stroke.isNotEmpty) {
          canvas.drawPath(s == 1 ? _paths[stroke] ??= _pathOf(map, stroke) : _pathOf(map, stroke), pen);
        }
      }
    case Note():
      final r = map.viewRect(a.bounds);
      final line = Paint()
        ..color = const Color(Note.writingColour)
        ..strokeWidth = r.width * Note.writingWidth;
      canvas.drawRRect(RRect.fromRectXY(r, r.width * Note.corner, r.width * Note.corner), Paint()..color = colour);
      for (final (:at, :to) in Note.writing) {
        canvas.drawLine(
          r.topLeft + Offset(r.width * Note.writingFrom, r.height * at),
          r.topLeft + Offset(r.width * to, r.height * at),
          line,
        );
      }
    case TextBox(:final fontSize):
      final r = map.viewRect(a.box);
      final tp = TextPainter(
        text: TextSpan(
          text: wrapText(a.text, fontSize, r.width / s).join('\n'),
          style: TextStyle(
            color: colour,
            fontSize: fontSize * s,
            height: lineHeight,
            fontFamily: 'Liberation Sans', // comes with the app, so lines break alike on every device
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, r.topLeft + Offset(textMargin * s, textMargin * s));
      tp.dispose();
  }
}
