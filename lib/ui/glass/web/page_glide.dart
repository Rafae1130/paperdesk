import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:flutter/rendering.dart' show BoxHitTestResult, PlatformViewHitTestBehavior, RenderProxyBox;
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../glass_look.dart';
import '../glide.dart' show PanelGlide;
import '../spring.dart';
import 'glass_element.dart' show cssColour;

PanelGlide panelGlide(TickerProvider vsync, VoidCallback onRest) => PageGlide(onRest);

/// Moves a panel over the pages of the web version, which are elements of the web page.
///
/// The app draws the panel once, in its final place, on the canvas that lies above the pages. The browser moves that canvas: on its own,
/// however busy the program is. A canvas is as large as the screen, and swipes below it would wait for the program; so as long as nothing
/// else is drawn there, it is cut down to the panel.
///
/// Below the panel lies an element, so that touches on the panel do not reach the pages. It has the shadow.
class PageGlide implements PanelGlide {
  PageGlide(this.onRest);
  final VoidCallback onRest;

  final _shield = web.HTMLDivElement()
    ..className = 'panel-shield'
    ..style.cssText = 'position: absolute; inset: 0; touch-action: none';

  /// On a layer of its own that takes no touches: Chromium otherwise counts all that the shadow covers as part of the panel, and a
  /// swipe that begins there waits until the app has answered whose it is.
  final _shadow = web.HTMLDivElement()
    ..style.cssText =
        'position: absolute; inset: 0; border-radius: inherit; pointer-events: none; will-change: transform';
  double _at = 0, _target = 0, _away = 0;
  SpringSimulation? _way;
  List<web.Animation> _running = const [];
  Timer? _end;

  @override
  bool get moving => _way != null;
  double get _time => ((_running.firstOrNull?.currentTime as JSNumber?)?.toDartDouble ?? 0) / 1000;
  @override
  double get at => _way?.x(_time) ?? _at;

  String _shift(double at) => 'translateX(${((1 - at) * _away).toStringAsFixed(2)}px)';

  void _stop() {
    _at = at;
    _way = null;
    _end?.cancel();
    for (final a in _running) {
      a.cancel();
    }
    _running = const [];
  }

  void _put(double at) {
    _at = at;
    _shield.style.transform = _shift(at);
    if (_owner == this) _pane?.style.setProperty('--panel-at', _shift(at));
  }

  @override
  void place(double at) {
    _stop();
    _put(at);
  }

  @override
  void to(double target, {double? speed}) {
    final way = GlassSprings.towards(GlassSprings.panel, at, target, speed ?? _way?.dx(_time) ?? 0);
    _stop();
    if (!_alone) return _jump(target);
    _mark(true);
    // Once it is away it need not swing out.
    bool over(int i) => way.isDone(i / 60) || target == 0 && i > 0 && way.x(i / 60) <= 0;
    final steps = [for (var i = 0; i < 180 && !over(i); i++) way.x(i / 60), target];
    final frames =
        [
              for (final s in steps) {'transform': _shift(s)},
            ].jsify()!
            as JSObject;
    final time = 1000 / 60 * (steps.length - 1);
    final how = web.KeyframeAnimationOptions(duration: time.toJS, easing: 'linear');
    _put(_target = target);
    _way = way;
    final own = _running = [
      for (final e in [_shield, if (_owner == this) ..._canvases]) e.animate(frames, how),
    ];
    void end() {
      if (!identical(own, _running)) return;
      place(target);
      onRest();
    }

    own.first.onfinish = ((web.Event _) => end()).toJS;
    // Should the browser not tell, the panel must not stay half-way, or its shield over the pages.
    _end = Timer(Duration(milliseconds: time.ceil() + 300), end);
  }

  /// To its place without a way, where the canvas cannot be moved.
  void _jump(double target) {
    place(target);
    scheduleMicrotask(onRest);
  }

  @override
  Widget build(
    BuildContext context, {
    required Rect place,
    required double away,
    required EdgeInsets margin,
    required GlassSurface surface,
    required Widget child,
  }) {
    _away = away;
    _alone = ModalRoute.isCurrentOf(context) ?? true;
    _cut();
    if (!_alone && moving) _jump(_target);
    if (!moving) _put(_at);
    _shield.style.borderRadius = '${surface.radius}px';
    _shadow.style.boxShadow = [
      for (final s in surface.shadows) '${s.offset.dx}px ${s.offset.dy}px ${s.blurRadius}px ${cssColour(s.color)}',
    ].join(', ');
    return Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: margin,
            child: HtmlElementView.fromTagName(
              tagName: 'div',
              hitTestBehavior: PlatformViewHitTestBehavior.transparent,
              onElementCreated: (e) => (e as web.HTMLElement).append(_shield..append(_shadow)),
            ),
          ),
        ),
        // On a picture of its own, drawn after all else of the screen (see BelowTopBar), so nothing else comes on the same canvas.
        Positioned.fill(
          child: _WhereSeen(
            this,
            // On the whole canvas it would be seen in its place although it is away.
            child: Offstage(
              offstage: !_alone && _at == 0,
              child: RepaintBoundary(child: child),
            ),
          ),
        ),
      ],
    );
  }

  // The canvas above the pages

  static web.HTMLElement? get _pane => web.document.querySelector('flt-glass-pane') as web.HTMLElement?;
  static const _above = 'flt-canvas-container ~ flt-canvas-container', _attribute = 'data-panel';
  static bool _styled = false;

  List<web.Element> get _canvases {
    final found = _pane?.shadowRoot?.querySelectorAll(_above);
    return [for (var i = 0; i < (found?.length ?? 0); i++) found!.item(i)! as web.Element];
  }

  /// Nothing but the panel is drawn there. Menus and questions need all of the canvas, also while they go away.
  bool _alone = true, _whole = false;
  Timer? _change, _leaving;

  /// Whose panel it is, as there may be a paper over another one.
  static PageGlide? _owner;

  void _mark(bool on) {
    if (_owner != this) return;
    _change?.cancel();
    _whole = !on;
    on ? _pane?.setAttribute(_attribute, '') : _pane?.removeAttribute(_attribute);
  }

  /// While its place changes the app draws it anew each time, which needs the whole canvas.
  bool _changing = false;
  @override
  void changing(bool on) {
    if (_changing == on) return;
    _changing = on;
    if (on) {
      _mark(false);
    } else if (_owner == this && _alone) {
      _change = Timer(const Duration(milliseconds: 400), () => _mark(true));
    }
  }

  void _cut() {
    final pane = _pane;
    if (_alone) _owner = this;
    if (pane == null || _owner != this) return;
    _leaving?.cancel();
    if (!_styled) {
      _styled = true;
      pane.shadowRoot?.append(
        web.HTMLStyleElement()
          ..textContent =
              ':host([$_attribute]) $_above { position: absolute; left: var(--panel-left); top: var(--panel-top); width: var(--panel-width); '
              'height: var(--panel-height); overflow: hidden; transform: var(--panel-at) } '
              ':host([$_attribute]) $_above canvas { left: calc(-1 * var(--panel-left)) !important; top: calc(-1 * var(--panel-top)) !important }',
      );
    }
    if (!_alone || _changing) {
      _mark(false);
    } else if (!_whole) {
      _mark(true);
    } else if (!(_change?.isActive ?? false)) {
      _change = Timer(const Duration(milliseconds: 400), () => _mark(true));
    }
  }

  /// Where the app has just drawn it, on the screen.
  void _drawn(Rect at) {
    if (_owner != this) return;
    _pane?.style
      ?..setProperty('--panel-left', '${at.left}px')
      ..setProperty('--panel-top', '${at.top}px')
      ..setProperty('--panel-width', '${at.width}px')
      ..setProperty('--panel-height', '${at.height}px');
  }

  @override
  void gone() {
    _change?.cancel();
    _leaving?.cancel();
    // Not before the app has drawn a picture without the panel, or it would show up again for a moment.
    _leaving = Timer(const Duration(milliseconds: 150), () {
      _mark(false);
      if (_owner == this) _owner = null;
      _whole = false;
    });
  }

  @override
  void dispose() {
    _stop();
    gone();
  }
}

/// Takes touches where the browser shows the panel, not where the app has drawn it.
class _WhereSeen extends SingleChildRenderObjectWidget {
  const _WhereSeen(this.glide, {required super.child});
  final PageGlide glide;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWhereSeen(glide);
}

class _RenderWhereSeen extends RenderProxyBox {
  _RenderWhereSeen(this.glide);
  final PageGlide glide;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    glide._drawn(localToGlobal(Offset.zero) & size);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => result.addWithPaintOffset(
    offset: Offset((1 - glide.at) * glide._away, 0),
    position: position,
    hitTest: (result, at) => super.hitTest(result, position: at),
  );
}
