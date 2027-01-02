import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/problem_log.dart';
import '../list_glide.dart' show QuickTouch;
import 'glass.dart';
import 'app_glide.dart';
import 'glide.dart';
import 'writing_room.dart';
import 'no_element.dart' if (dart.library.js_interop) 'web/page_glide.dart' show panelGlide;

/// [page] with a panel at the right, which can be dragged, thrown away, and caught while it still moves.
class SidePanel extends StatefulWidget {
  const SidePanel({
    super.key,
    required this.open,
    required this.onOpen,
    required this.panel,
    required this.page,
    this.chat = false,
    this.surface,
    this.width = 366,
    this.floats = true,
    this.opacity = listOpacity,
    this.onSpot,
    this.spot,
    this.high,
    this.onSize,
    this.button,
  });

  final bool open;

  /// Told when it was thrown away or pulled back with a finger.
  final void Function(bool open) onOpen;

  /// What is on the panel, without a ground of its own.
  final Widget panel;
  final Widget page;

  /// A chat is on it, and not the list of marks.
  final bool chat;

  /// The panel's colours; otherwise [GlassLook.side].
  final GlassSurface? surface;

  /// With the free room around it.
  final double width;

  /// Over the page, which keeps its place and size, and shows through the panel a little. Otherwise the page makes room, in step with the
  /// panel; then it must be drawn by the app itself, also in the web version.
  final bool floats;

  /// How much it hides of the page that it floats over.
  final double opacity;

  /// If given, the panel can be moved by its upper end. Told where it was put: as parts of the room that is free beside and above it, or
  /// null for its place at the right edge, where it is as high as the screen.
  final void Function(Offset? spot)? onSpot;
  final Offset? spot;

  /// How high it is away from the edge; null for the usual height. It can then be made larger and smaller by its lower corners, and this is
  /// told the new size, or only the width if it stays at the edge.
  final double? high;
  final void Function(double width, double? high)? onSize;

  /// Where the button is that it goes into when it is closed, on the screen.
  final Rect? Function()? button;

  /// The user wants to see less of the page through the chat than through the list of marks.
  static const listOpacity = 0.9, chatOpacity = 0.95;

  /// How much of its upper end is for moving it.
  static const grip = 56.0;

  /// How much of each lower corner is for its size, with the free room around it.
  static const corner = 42.0;
  static const _least = Size(320, 420);

  /// The width on a screen that is so wide, if the user has chosen [wish].
  static double widthOn(double screen, double? wish) =>
      (wish ?? (screen * 0.34).clamp(320, 480)).clamp(_least.width, math.max(_least.width, screen * 0.8)).toDouble();

  @override
  State<SidePanel> createState() => _SidePanelState();
}

class _SidePanelState extends State<SidePanel> with TickerProviderStateMixin {
  late final PanelGlide _glide = widget.floats ? panelGlide(this, _rested) : AppGlide(this, _rested);
  bool _open = false, _there = false, _dragging = false;

  /// What it showed stays while it goes away.
  late Widget _last = widget.panel;
  late GlassSurface? _lastSurface = widget.surface;
  late double _lastOpacity = widget.opacity;
  late bool _lastChat = widget.chat;
  late double _width = widget.width;
  static const _margin = EdgeInsets.fromLTRB(14, 6, 12, 14);
  double _from = 0, _way = 0;
  double? _screen;

  // Moving it, and its size

  late bool _moves = widget.onSpot != null;
  late Offset? _spot = widget.spot;
  late double? _high = widget.high;
  Size _area = Size.zero;

  double get _wide => math.min(_width, _area.width);

  /// How high it is as a window.
  double get _low => math.min(_area.height, _high ?? math.max(440, _area.height * 0.74));

  /// Where it belongs.
  Rect get _rest {
    final free = _area.width - _wide;
    return switch (_spot) {
      null => Rect.fromLTWH(free, 0, _wide, _area.height),
      final s => Rect.fromLTWH(s.dx * free, s.dy * (_area.height - _low), _wide, _low),
    };
  }

  /// What a finger has: all of it, or a lower corner.
  _Hold? _hold;

  /// Where it is instead, while it is held and then on its way to where it belongs. The app leaves it where it was laid out before, as
  /// laying it out anew for each step would be too slow.
  final _held = ValueNotifier<Rect?>(null);
  Rect? _laid;
  Rect get _place => _laid ?? _rest;

  /// Where it was when it was taken or let go, and how far the finger has gone since.
  Rect _start = Rect.zero;
  Offset _by = Offset.zero;

  /// The change of its height when it is taken, and its way home.
  late final _step = AnimationController(vsync: this, duration: const Duration(milliseconds: 260))
    ..addListener(_show)
    ..addStatusListener((s) => s.isCompleted && _hold == null ? _land() : null);

  /// 1 at the right edge, 0 as a window, for the page beside it.
  late final _docked = AnimationController(
    vsync: this,
    value: _spot == null ? 1 : 0,
    duration: const Duration(milliseconds: 260),
  );

  /// The way out over the right edge.
  double get _away => math.max(1, _area.width - _place.left);

  void _begin(AnimationController c, double to) => GlassScope.lessOf(context)
      ? c.value = to
      : c.animateTo(to, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);

  void _grab(_Hold what) {
    if (_lastChat) problems.watch(Doing.movesChat, const Duration(seconds: 2));
    _glide.place(1);
    final at = _held.value ?? _rest;
    _laid ??= at;
    _start = at;
    _by = Offset.zero;
    _hold = what;
    _step.value = 0;
    if (what == _Hold.all) {
      if (at.height != _low) _begin(_step, 1);
      if (_docked.value != 0) _begin(_docked, 0);
    }
    _show();
    // It was on its way out, and is wanted after all.
    if (!_open) {
      _open = true;
      widget.onOpen(true);
    }
  }

  void _carry(DragUpdateDetails d) {
    if (_hold == null) return;
    _by += d.delta;
    _show();
  }

  void _show() {
    if (_laid == null) return;
    final at = _start, x = at.left + _by.dx, y = at.top + _by.dy;
    switch (_hold) {
      case null:
        _held.value = Rect.lerp(at, _rest, _step.value);
      case _Hold.all:
        final high = at.height + (_low - at.height) * _step.value;
        _held.value = Rect.fromLTWH(
          x.clamp(0, math.max(0, _area.width - at.width)).toDouble(),
          y.clamp(0, math.max(0, _area.height - high)).toDouble(),
          at.width,
          high,
        );
      case final corner:
        final left = corner == _Hold.left, room = left ? at.right : _area.width - at.left;
        final most = Size(math.min(room, _area.width * 0.8), _area.height - at.top);
        double size(double wish, double least, double most) => wish.clamp(math.min(least, most), most).toDouble();
        final wide = size(at.width + (left ? -_by.dx : _by.dx), SidePanel._least.width, most.width);
        final high = size(at.height + _by.dy, SidePanel._least.height, most.height);
        _held.value = Rect.fromLTWH(left ? at.right - wide : at.left, at.top, wide, high);
    }
  }

  void _put([_]) {
    final at = _held.value, hold = _hold;
    if (at == null || hold == null) return;
    _hold = null;
    // Back in its corner. By its size only if it is as high as the screen.
    final home = _area.width - at.right < 24 && at.top < 36 && (hold == _Hold.all || _area.height - at.bottom < 36);
    if (hold != _Hold.all) {
      _width = at.width;
      if (!home) _high = at.height;
      widget.onSize?.call(at.width, home ? null : at.height);
    }
    double part(double x, double all) => all <= 0 ? 0 : (x / all).clamp(0, 1).toDouble();
    _spot = home ? null : Offset(part(at.left, _area.width - _wide), part(at.top, _area.height - _low));
    _start = at;
    if (_docked.value != (home ? 1 : 0)) _begin(_docked, home ? 1 : 0);
    if ((at.topLeft - _rest.topLeft).distance < 1 && (at.height - _rest.height).abs() < 1) return _land();
    _step.value = 0;
    _begin(_step, 1);
  }

  /// Where it belongs, and laid out there.
  void _land() {
    if (_laid == null) return;
    setState(() => _laid = null);
    _held.value = null;
    if (widget.spot != _spot) widget.onSpot?.call(_spot);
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
      _lastOpacity = widget.opacity;
      _lastChat = widget.chat;
      if (_laid == null || widget.onSpot == null) {
        _width = widget.width;
        _high = widget.high;
      }
      _moves = widget.onSpot != null;
      // Something else is on the panel now, which has its place at the edge.
      final let = !_moves && _laid != null;
      if (let) _laid = _hold = null;
      if (let || _laid == null && widget.spot != _spot) {
        _spot = widget.spot;
        // Not while it is being built: it tells what listens to it.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _laid != null) return;
          _step.stop();
          _held.value = null;
          _docked.value = _spot == null ? 1 : 0;
        });
      }
    }
    // When the screen is turned or made narrower, all is laid out anew anyway.
    final screen = MediaQuery.sizeOf(context).width, turned = screen != _screen;
    _screen = screen;
    if (widget.open != _open) _go(widget.open, atOnce: turned, into: widget.open ? null : _button);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _screen ??= MediaQuery.sizeOf(context).width;
    if (GlassScope.lessOf(context) && _glide.moving && !_dragging) _go(_open);
  }

  @override
  void dispose() {
    _step.dispose();
    _docked.dispose();
    _held.dispose();
    _glide.dispose();
    super.dispose();
  }

  /// Its button, as seen from the page.
  Rect? get _button {
    final at = widget.button?.call(), page = context.findRenderObject();
    return at == null || page is! RenderBox || !page.hasSize ? null : at.shift(-page.localToGlobal(Offset.zero));
  }

  void _go(bool open, {double? speed, bool atOnce = false, Rect? into}) {
    _open = open;
    problems.watch(switch ((_lastChat, open)) {
      (true, true) => Doing.opensChat,
      (true, false) => Doing.closesChat,
      (false, true) => Doing.opensList,
      (false, false) => Doing.closesList,
    }, const Duration(seconds: 1));
    if (atOnce || GlassScope.lessOf(context)) {
      _glide.place(open ? 1 : 0);
      WidgetsBinding.instance.addPostFrameCallback((_) => _rested());
      _there = _there || open;
    } else if (_there) {
      _glide.to(open ? 1 : 0, speed: speed, into: into);
    } else {
      // Building what is on it takes a moment. So it is first drawn where it cannot be seen, and moves only then.
      _there = true;
      _glide.place(0);
      _comeIn();
    }
  }

  Future<void> _comeIn() async {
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
    final opacity = !widget.floats || GlassScope.lessOf(context) ? 1.0 : _lastOpacity;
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
      shadows: s.shadows,
    );
  }

  @override
  Widget build(BuildContext context) => WritingLayout(
    leaves: _there && !_open,
    child: _last,
    builder: (context, size, fit, panel) {
      _area = size;
      return _build(context, _laid == null ? fit(_rest) : _place, panel);
    },
  );

  Widget _build(BuildContext context, Rect place, WritingRoom panel) {
    final surface = _lastSurface ?? GlassLook.of(context).side,
        sizes = _moves && widget.onSize != null && !panel.writing;
    return Stack(
      children: [
        if (_glide case AppGlide(:final step) when !widget.floats)
          AnimatedBuilder(
            animation: Listenable.merge([step, _docked, _held]),
            builder: (_, page) {
              final wide = _held.value?.width ?? _wide;
              return Positioned.fill(
                right: _there ? (_glide.at * wide * _docked.value).clamp(0, wide) : 0,
                child: page!,
              );
            },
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
              held: _held,
              away: _away,
              margin: _margin,
              surface: _surface(surface),
              corner: sizes ? (left: _spot == null, colour: surface.ink.withAlpha(0x5C)) : null,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Padding(padding: _margin, child: _touches(_content(surface, panel), panel.writing)),
                  ),
                  if (sizes)
                    // At the edge of the screen only the one at the left has somewhere to go.
                    for (final side in [_Hold.left, if (_spot != null) _Hold.right])
                      Positioned(
                        left: side == _Hold.left ? 0 : null,
                        right: side == _Hold.right ? 0 : null,
                        bottom: 0,
                        width: SidePanel.corner,
                        height: SidePanel.corner,
                        child: MouseRegion(
                          cursor: side == _Hold.left
                              ? SystemMouseCursors.resizeUpRightDownLeft
                              : SystemMouseCursors.resizeUpLeftDownRight,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            // From the first step on: nothing else can be meant there.
                            dragStartBehavior: DragStartBehavior.down,
                            onPanStart: (_) => _grab(side),
                            onPanUpdate: _carry,
                            onPanEnd: _put,
                            onPanCancel: _put,
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _touches(Widget child, bool writing) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    gestures: {
      _Sideways: GestureRecognizerFactoryWithHandlers<_Sideways>(
        () => _Sideways((at) => !_moves || at.dy >= SidePanel.grip),
        (g) => g
          // As soon as what is in the chat scrolls, or a swipe aslant would scroll it and no longer close it.
          ..gestureSettings = _moves ? const DeviceGestureSettings(touchSlop: QuickTouch.way) : null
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
          ..onStart = writing ? null : ((_) => _grab(_Hold.all))
          ..onUpdate = _carry
          ..onEnd = _put
          ..onCancel = _put,
      ),
    },
    child: child,
  );

  Widget _content(GlassSurface surface, Widget panel) => Glass(
    surface: surface,
    behind: Behind.drawn,
    child: !_moves
        ? panel
        : Stack(
            children: [
              Positioned.fill(child: panel),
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
  );
}

/// Where the widget with [key] is on the screen; null if it is not there.
Rect? placeOf(GlobalKey key) => switch (key.currentContext?.findRenderObject()) {
  RenderBox(hasSize: true, attached: true, :final size, :final localToGlobal) => localToGlobal(Offset.zero) & size,
  _ => null,
};

enum _Hold { all, left, right }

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
