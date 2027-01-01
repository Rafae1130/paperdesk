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

  static const opacity = 0.9;

  @override
  State<SidePanel> createState() => _SidePanelState();
}

class _SidePanelState extends State<SidePanel> with SingleTickerProviderStateMixin {
  late final PanelGlide _glide = widget.floats ? panelGlide(this, _rested) : AppGlide(this, _rested);
  bool _open = false, _there = false, _dragging = false;

  /// What it showed stays while it goes away.
  late Widget _last = widget.panel;
  late GlassSurface? _lastSurface = widget.surface;
  late double _width = widget.width;
  static const _margin = EdgeInsets.fromLTRB(14, 6, 12, 14);
  double _from = 0, _way = 0;
  double? _screen;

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
    final p = _from - _way / _width;
    _glide.place(p > 1 ? 1 + (p - 1) * 0.18 : p);
  }

  void _drop([double speed = 0]) {
    if (!_dragging) return;
    if (_way.abs() < 4) return _leave();
    _dragging = false;
    final v = -speed / _width, open = _from - _way / _width + v * 0.16 > 0.5;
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
  Widget build(BuildContext context) {
    final surface = _lastSurface ?? GlassLook.of(context).side;
    return Stack(
      children: [
        if (_glide case AppGlide(:final step) when !widget.floats)
          AnimatedBuilder(
            animation: step,
            builder: (_, page) =>
                Positioned.fill(right: _there ? (_glide.at * _width).clamp(0, _width) : 0, child: page!),
            child: widget.page,
          )
        else
          Positioned.fill(child: RepaintBoundary(child: widget.page)),
        if (_there)
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: _width,
            child: _glide.build(
              context,
              width: _width,
              margin: _margin,
              surface: surface,
              child: Padding(
                padding: _margin,
                child: RawGestureDetector(
                  gestures: {
                    HorizontalDragGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
                          HorizontalDragGestureRecognizer.new,
                          (g) => g
                            ..onDown = _down
                            ..onUpdate = _move
                            ..onEnd = ((d) => _drop(d.velocity.pixelsPerSecond.dx))
                            ..onCancel = _leave,
                        ),
                  },
                  child: Glass(surface: _surface(surface), behind: Behind.ground, child: _last),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
