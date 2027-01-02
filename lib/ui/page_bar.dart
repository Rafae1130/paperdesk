import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'bar_thumb.dart';
import 'glass/glass.dart';

/// The scroll bar at the right edge of the pages in an installed app. The library's own one (`PdfViewerScrollThumb`) is always there, and
/// has nothing for a mouse. The web version has this one as a part of the page: `web/page_bar.dart`.
class PageBar extends StatefulWidget {
  const PageBar({super.key, required this.viewer, required this.motion, required this.page, this.beside = 0});
  final PdfViewerController viewer;
  final PageMotion motion;

  /// The one on the screen now. The viewer itself knows it only after it has told that the pages have moved.
  final ValueListenable<int> page;

  /// How much at the right is under a panel.
  final double beside;

  @override
  State<PageBar> createState() => _PageBarState();
}

class _PageBarState extends State<PageBar> with SingleTickerProviderStateMixin {
  PdfViewerController get _viewer => widget.viewer;

  late final _shown = AnimationController(vsync: this, duration: BarThumb.comes, reverseDuration: BarThumb.goes);

  /// A mouse or a pen is near the edge.
  bool _near = false, _byMouse = false;
  Timer? _fade;

  @override
  void initState() {
    super.initState();
    _viewer.addListener(_moved);
  }

  @override
  void dispose() {
    _viewer.removeListener(_moved);
    _fade?.cancel();
    if (_by != null) widget.motion.dragged = false;
    _shown.dispose();
    super.dispose();
  }

  BarThumb _bar(double track) => _viewer.isReady
      ? BarThumb(
          track: track - 2 * BarThumb.fromEnds,
          view: _viewer.viewSize.height,
          all: _viewer.documentSize.height * _viewer.currentZoom,
        )
      : const BarThumb(track: 0, view: 0, all: 0);

  double get _scrolled => -_viewer.value.storage[13];

  /// How far the pages were scrolled when this last looked. The first time it is the page where reading goes on.
  double? _top;

  void _moved() {
    if (!_viewer.isReady) return;
    final top = _scrolled, before = _top;
    _top = top;
    if (before != null && (top - before).abs() > 0.5) _show();
  }

  void _show() {
    _shown.forward();
    _fade?.cancel();
    if (_by == null && !(_near && _byMouse)) _fade = Timer(BarThumb.rest, _hide);
  }

  void _hide() {
    _fade?.cancel();
    _shown.reverse();
    if (_near) setState(() => _near = false);
  }

  // What comes near

  void _hovered(PointerHoverEvent e) {
    final pen = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    final near = BarThumb.near - e.localPosition.dx <= (pen ? BarThumb.nearPen : BarThumb.near);
    if (near != _near || _byMouse == pen) {
      setState(() {
        _near = near;
        _byMouse = !pen;
      });
    }
    if (near) _show();
  }

  void _gone() {
    if (!_near) return;
    setState(() => _near = false);
    if (_shown.value > 0) _show(); // for a moment more
  }

  // Dragging it

  /// The pointer that has it, its place less that of the thumb, and whether that has begun to move.
  int? _by;
  double _from = 0, _down = 0;
  bool _finger = false, _goes = false;

  void _take(PointerDownEvent e, BarThumb bar, {required double at}) {
    if (_by != null || e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) return;
    _viewer.beginUserScroll();
    widget.motion.dragged = true;
    setState(() {
      _by = e.pointer;
      _finger = e.kind == PointerDeviceKind.touch;
      _down = e.position.dy;
      _from = _down - at;
      _goes = !_finger;
    });
    _show();
  }

  void _drag(PointerMoveEvent e, BarThumb bar) {
    if (e.pointer != _by) return;
    if (!_goes) {
      final by = e.position.dy - _down;
      if (by.abs() < BarThumb.slack) return;
      _goes = true;
      _from += BarThumb.slack * by.sign; // without a jump
    }
    _slide(bar, e.position.dy - _from);
  }

  void _slide(BarThumb bar, double at) {
    if (!_viewer.isReady) return;
    _viewer.value = _viewer.value.clone()..storage[13] = -bar.topFor(at);
    _show();
  }

  void _let(PointerEvent e) {
    if (e.pointer != _by) return;
    widget.motion.dragged = false;
    if (_viewer.isReady) _viewer.endUserScroll();
    setState(() => _by = null);
    _show();
  }

  /// The wheel scrolls the pages also where the bar is over them.
  void _wheel(PointerSignalEvent e) =>
      GestureBinding.instance.pointerSignalResolver.register(e, _viewer.handlePointerSignalEvent);

  /// And so do two fingers on a touch pad.
  void _swept(PointerPanZoomUpdateEvent e, BarThumb bar) {
    if (!_viewer.isReady) return;
    final to = (_scrolled - e.panDelta.dy).clamp(0.0, bar.most);
    _viewer.value = _viewer.value.clone()..storage[13] = -to;
  }

  @override
  Widget build(BuildContext context) => AnimatedPadding(
    duration: GlassScope.lessOf(context) ? Duration.zero : const Duration(milliseconds: 320),
    curve: Curves.easeOutCubic,
    padding: EdgeInsets.only(right: widget.beside, top: BarThumb.fromEnds, bottom: BarThumb.fromEnds),
    child: LayoutBuilder(
      builder: (context, room) => ListenableBuilder(
        listenable: Listenable.merge([_viewer, _shown, widget.page]),
        builder: (context, _) {
          final bar = _bar(room.maxHeight + 2 * BarThumb.fromEnds);
          if (!bar.needed) return const SizedBox.shrink();
          final at = bar.at(_scrolled);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              if (_shown.value > 0) ...[
                // Only for a mouse, which has to come near before it can press here. A finger or a pen has the pages there.
                if (_near && _byMouse || _by != null && !_finger)
                  Positioned(
                    key: const ValueKey('track'),
                    top: 0,
                    bottom: 0,
                    right: 0,
                    width: BarThumb.clicks,
                    child: _Grip(
                      onDown: (e) {
                        final to = e.localPosition.dy - bar.length / 2;
                        _take(e, bar, at: to);
                        if (e.pointer == _by) _slide(bar, to);
                      },
                      onMove: (e) => _drag(e, bar),
                      onEnd: _let,
                      onWheel: _wheel,
                      onSweep: (e) => _swept(e, bar),
                    ),
                  ),
                Positioned(
                  key: const ValueKey('thumb'),
                  top: at,
                  right: 0,
                  width: BarThumb.reach,
                  height: bar.length,
                  child: FadeTransition(
                    opacity: _shown,
                    child: _Grip(
                      onDown: (e) => _take(e, bar, at: at),
                      onMove: (e) => _drag(e, bar),
                      onEnd: _let,
                      onWheel: _wheel,
                      onSweep: (e) => _swept(e, bar),
                      child: _Thumb(wide: _near || _by != null),
                    ),
                  ),
                ),
                if (_by != null)
                  Positioned(
                    top: at + bar.length / 2 - 17,
                    right: _finger ? 64 : BarThumb.reach,
                    child: IgnorePointer(child: _PageLabel('${widget.page.value} / ${_viewer.pageCount}')),
                  ),
              ],
              // On top: it hears of a mouse and lets everything through to the thumb and the pages.
              Positioned(
                key: const ValueKey('near'),
                top: 0,
                bottom: 0,
                right: 0,
                width: BarThumb.near,
                child: MouseRegion(
                  opaque: false,
                  hitTestBehavior: HitTestBehavior.translucent,
                  onHover: _hovered,
                  onExit: (_) => _gone(),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// Takes what is pressed here, so that the pages do not hear of it.
class _Grip extends StatelessWidget {
  const _Grip({
    required this.onDown,
    required this.onMove,
    required this.onEnd,
    required this.onWheel,
    required this.onSweep,
    this.child,
  });
  final PointerDownEventListener onDown;
  final PointerMoveEventListener onMove;
  final void Function(PointerEvent e) onEnd;
  final void Function(PointerSignalEvent e) onWheel;
  final void Function(PointerPanZoomUpdateEvent e) onSweep;
  final Widget? child;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.basic,
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: onDown,
      onPointerMove: onMove,
      onPointerUp: onEnd,
      onPointerCancel: onEnd,
      onPointerSignal: onWheel,
      onPointerPanZoomUpdate: onSweep,
      child: child,
    ),
  );
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.wide});
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context);
    return Align(
      alignment: Alignment.centerRight,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        margin: const EdgeInsets.only(right: BarThumb.fromEdge),
        width: wide ? BarThumb.wider : BarThumb.wide,
        decoration: ShapeDecoration(
          color: look.thumb,
          shape: StadiumBorder(
            side: BorderSide(color: look.thumbRim, strokeAlign: BorderSide.strokeAlignOutside),
          ),
        ),
      ),
    );
  }
}

class _PageLabel extends StatelessWidget {
  const _PageLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final bar = GlassLook.of(context).bar;
    return SizedBox(
      height: 34,
      child: Glass(
        surface: bar,
        radius: 16,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Center(
            widthFactor: 1,
            child: Text(
              text,
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: bar.ink),
            ),
          ),
        ),
      ),
    );
  }
}
