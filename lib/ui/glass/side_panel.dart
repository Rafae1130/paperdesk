import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'glass.dart';
import 'app_glide.dart';
import 'glide.dart';
import 'no_element.dart' if (dart.library.js_interop) 'web/page_glide.dart' show panelGlide;

/// [page] with a panel at the right, which can be dragged, thrown away, and caught while it still moves.
class SidePanel extends StatefulWidget {
  const SidePanel({
    super.key,
    required this.open,
    required this.onOpen,
    required this.panel,
    required this.page,
    this.surface,
    this.width = 366,
    this.floats = true,
    this.onSpot,
    this.spot,
  });

  final bool open;

  /// Told when it was thrown away or pulled back with a finger.
  final void Function(bool open) onOpen;

  /// What is on the panel, without a ground of its own.
  final Widget panel;
  final Widget page;

  /// The panel's colours; otherwise [GlassLook.side].
  final GlassSurface? surface;

  /// With the free room around it.
  final double width;

  /// Over the page, which keeps its place and size, and shows through the panel a little. Otherwise the page makes room, in step with the
  /// panel; then it must be drawn by the app itself, also in the web version.
  final bool floats;

  /// If given, the panel can be moved by its upper end. Told where it was put: as parts of the room that is free beside and above it, or
  /// null for its place at the right edge, where it is as high as the screen.
  final void Function(Offset? spot)? onSpot;
  final Offset? spot;

  static const opacity = 0.9;

  /// How much of its upper end is for moving it.
  static const grip = 56.0;

  @override
  State<SidePanel> createState() => _SidePanelState();
}

class _SidePanelState extends State<SidePanel> with TickerProviderStateMixin {
  late final PanelGlide _glide = widget.floats ? panelGlide(this, _rested) : AppGlide(this, _rested);
  bool _open = false, _there = false, _dragging = false;

  /// What it showed stays while it goes away.
  late Widget _last = widget.panel;
  late GlassSurface? _lastSurface = widget.surface;
  late double _width = widget.width;
  static const _margin = EdgeInsets.fromLTRB(14, 6, 12, 14);
  double _from = 0, _way = 0;
  double? _screen;

  // Moving it

  late bool _moves = widget.onSpot != null;
  late Offset? _spot = widget.spot;

  /// Where it goes from and to when it leaves the right edge or comes back.
  late Offset _lastSpot = widget.spot ?? const Offset(1, 0);

  /// 1 at the right edge, from top to bottom; 0 as a window of its own.
  late final AnimationController _tall = AnimationController(vsync: this, value: _spot == null ? 1 : 0)
    ..addListener(() => setState(() {}))
    ..addStatusListener((s) => _glide.changing(_held != null || _tall.isAnimating));

  /// Its upper left corner while it is held, as far as the finger has gone.
  Offset? _held;
  Size _area = Size.zero;

  /// How high it is as a window.
  double get _low => math.min(_area.height, math.max(440, _area.height * 0.74));
  Offset get _free => Offset(math.max(0, _area.width - _width), _area.height - _low);

  Rect get _place {
    final high = _low + (_area.height - _low) * _tall.value, edge = Offset(_area.width - _width, 0);
    final at = _held ?? Offset.lerp(Offset(_lastSpot.dx * _free.dx, _lastSpot.dy * _free.dy), edge, _tall.value)!;
    return Rect.fromLTWH(
      at.dx.clamp(0, math.max(0, edge.dx)).toDouble(),
      at.dy.clamp(0, math.max(0, _area.height - high)).toDouble(),
      _width,
      high,
    );
  }

  /// The way out over the right edge.
  double get _away => math.max(1, _area.width - _place.left);

  void _toTall(double to) => GlassScope.lessOf(context)
      ? _tall.value = to
      : _tall.animateTo(to, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);

  void _grab(DragStartDetails d) {
    _glide.place(1);
    _glide.changing(true);
    setState(() => _held = _place.topLeft);
    if (_tall.value != 0) _toTall(0);
    // It was on its way out, and is wanted after all.
    if (!_open) {
      _open = true;
      widget.onOpen(true);
    }
  }

  void _carry(DragUpdateDetails d) {
    if (_held case final at?) setState(() => _held = at + d.delta);
  }

  void _put([_]) {
    if (_held == null) return;
    final at = _place.topLeft, free = _free;
    double part(double x, double all) => all <= 0 ? 0 : (x / all).clamp(0, 1).toDouble();
    setState(() {
      _held = null;
      _lastSpot = Offset(part(at.dx, free.dx), part(at.dy, free.dy));
      // Back in its corner.
      _spot = free.dx - at.dx < 24 && at.dy < 36 ? null : _lastSpot;
    });
    _spot == null ? _toTall(1) : _glide.changing(_tall.isAnimating);
    widget.onSpot?.call(_spot);
  }

  @override
  void initState() {
    super.initState();
    _open = _there = widget.open;
    _glide.place(_open ? 1 : 0);
  }

  @override
  void didUpdateWidget(SidePanel old) {
    super.didUpdateWidget(old);
    if (widget.open) {
      _last = widget.panel;
      _lastSurface = widget.surface;
      _width = widget.width;
      _moves = widget.onSpot != null;
      // Something else is on the panel now, which has its place at the edge.
      final let = !_moves && _held != null;
      if (let) _held = null;
      if (let || _held == null && widget.spot != _spot) {
        _spot = widget.spot;
        if (_spot case final s?) _lastSpot = s;
        // Not while it is being built: it tells what listens to it.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _held != null) return;
          _tall.value = _spot == null ? 1 : 0;
          _glide.changing(false);
        });
      }
    }
    // When the screen is turned or made narrower, all is laid out anew anyway.
    final screen = MediaQuery.sizeOf(context).width, turned = screen != _screen;
    _screen = screen;
    if (widget.open != _open) _go(widget.open, atOnce: turned);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _screen ??= MediaQuery.sizeOf(context).width;
    if (GlassScope.lessOf(context) && _glide.moving && !_dragging) _go(_open);
  }

  @override
  void dispose() {
    _tall.dispose();
    _glide.dispose();
    super.dispose();
  }

  void _go(bool open, {double? speed, bool atOnce = false}) {
    _open = open;
    if (atOnce || GlassScope.lessOf(context)) {
      _glide.place(open ? 1 : 0);
      WidgetsBinding.instance.addPostFrameCallback((_) => _rested());
      _there = _there || open;
    } else if (_there) {
      _glide.to(open ? 1 : 0, speed: speed);
    } else {
      // Building what is on it takes a moment. So it is first drawn where it cannot be seen, and moves only then.
      _there = true;
      _glide.place(0);
      _begin();
    }
  }

  Future<void> _begin() async {
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !_there || _dragging || _glide.moving) return;
    _glide.to(_open ? 1 : 0);
    setState(() {});
  }

  void _rested() {
    if (!mounted || _glide.moving || _dragging || _open || !_there) return;
    setState(() => _there = false);
    _glide.gone();
  }

  void _down(DragDownDetails d) {
    _dragging = true;
    _way = 0;
    _from = _glide.at;
    _glide.place(_from);
  }

  void _move(DragUpdateDetails d) {
    _way += d.delta.dx;
    if (GlassScope.lessOf(context)) return;
    final p = _from - _way / _away;
    _glide.place(p > 1 ? 1 + (p - 1) * 0.18 : p);
  }

  void _drop([double speed = 0]) {
    if (!_dragging) return;
    if (_way.abs() < 4) return _leave();
    _dragging = false;
    final v = -speed / _away, open = _from - _way / _away + v * 0.16 > 0.5;
    _go(open, speed: v);
    if (open != widget.open) widget.onOpen(open);
  }

  /// A touch that became no drag: on with what it was doing.
  void _leave() {
    if (!_dragging) return;
    _dragging = false;
    _glide.at != (_open ? 1 : 0) ? _go(_open) : _rested();
  }

  GlassSurface _surface(GlassSurface s) {
    final opacity = !widget.floats || GlassScope.lessOf(context) ? 1.0 : SidePanel.opacity;
    Color over(Color c) => Color.alphaBlend(c, s.solid).withValues(alpha: opacity);
    return GlassSurface(
      top: over(s.top),
      bottom: over(s.bottom),
      solid: s.solid,
      ink: s.ink,
      soft: s.soft,
      radius: s.radius,
      shine: s.shine,
      side: s.side,
      outline: s.outline,
      // In the web version the glide has it.
      shadows: kIsWeb && widget.floats ? const [] : s.shadows,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      _area = room.biggest;
      return _build(context);
    },
  );

  Widget _build(BuildContext context) {
    final surface = _lastSurface ?? GlassLook.of(context).side, place = _place;
    return Stack(
      children: [
        if (_glide case AppGlide(:final step) when !widget.floats)
          AnimatedBuilder(
            animation: step,
            builder: (_, page) =>
                Positioned.fill(right: _there ? (_glide.at * _width * _tall.value).clamp(0, _width) : 0, child: page!),
            child: widget.page,
          )
        else
          Positioned.fill(child: RepaintBoundary(child: widget.page)),
        if (_there)
          Positioned.fromRect(
            rect: place,
            child: _glide.build(
              context,
              place: place,
              away: _away,
              margin: _margin,
              surface: surface,
              child: Padding(
                padding: _margin,
                child: RawGestureDetector(
                  gestures: {
                    _Sideways: GestureRecognizerFactoryWithHandlers<_Sideways>(
                      () => _Sideways((at) => !_moves || at.dy >= SidePanel.grip),
                      (g) => g
                        ..onDown = _down
                        ..onUpdate = _move
                        ..onEnd = ((d) => _drop(d.velocity.pixelsPerSecond.dx))
                        ..onCancel = _leave,
                    ),
                    _Anywhere: GestureRecognizerFactoryWithHandlers<_Anywhere>(
                      () => _Anywhere((at) => _moves && at.dy < SidePanel.grip),
                      (g) => g
                        // Half of the usual way: nothing else can be meant there but a tap.
                        ..gestureSettings = const DeviceGestureSettings(touchSlop: 9)
                        ..onStart = _grab
                        ..onUpdate = _carry
                        ..onEnd = _put
                        ..onCancel = _put,
                    ),
                  },
                  child: Glass(
                    surface: _surface(surface),
                    behind: Behind.ground,
                    child: !_moves
                        ? _last
                        : Stack(
                            children: [
                              Positioned.fill(child: _last),
                              // Shows that it can be taken there.
                              Positioned(
                                top: 5,
                                left: 0,
                                right: 0,
                                child: IgnorePointer(
                                  child: Center(
                                    child: Container(
                                      width: 38,
                                      height: 4,
                                      decoration: BoxDecoration(
                                        color: surface.ink.withAlpha(0x5C),
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Only for touches that begin where [on] says.
class _Sideways extends HorizontalDragGestureRecognizer {
  _Sideways(this.on);
  final bool Function(Offset at) on;
  @override
  bool isPointerAllowed(PointerEvent event) => on(event.localPosition) && super.isPointerAllowed(event);
}

class _Anywhere extends PanGestureRecognizer {
  _Anywhere(this.on);
  final bool Function(Offset at) on;
  @override
  bool isPointerAllowed(PointerEvent event) => on(event.localPosition) && super.isPointerAllowed(event);
}
