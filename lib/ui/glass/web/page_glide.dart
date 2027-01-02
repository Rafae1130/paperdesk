import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/rendering.dart'
    show BoxHitTestResult, PipelineOwner, PlatformViewHitTestBehavior, RenderProxyBox;
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../genie.dart';
import '../glass_look.dart';
import '../glide.dart';
import '../spring.dart';
import 'glass_element.dart' show asGlass, cssColour, cssMatrix;

PanelGlide panelGlide(TickerProvider vsync, VoidCallback onRest) => PageGlide(onRest);

/// Moves a panel over the pages of the web version, which are elements of the web page.
///
/// The app draws the panel once, in its final place, on the canvas that lies above the pages. The browser moves that canvas: on its own,
/// however busy the program is. A canvas is as large as the screen, and swipes below it would wait for the program; so as long as nothing
/// else is drawn there, it is cut down to the panel.
///
/// A field of the browser that is on the panel (see AskField) is no part of that canvas and is moved along with it.
///
/// Below the panel lies an element, so that touches on the panel do not reach the pages. It is the panel's glass, and the app draws only what
/// is on it: so the glass can follow a finger that makes it larger, and what is on it is laid out anew as often as the device can do that.
class PageGlide implements PanelGlide {
  PageGlide(this.onRest);
  final VoidCallback onRest;

  final _shield = web.HTMLDivElement()
    ..className = 'panel-shield'
    ..style.cssText = 'position: absolute; inset: 0; z-index: 0; touch-action: none; transform-origin: 0 0';

  /// On a layer of its own that takes no touches: Chromium otherwise counts all that the shadow covers as part of the panel, and a
  /// swipe that begins there waits until the app has answered whose it is.
  final _shadow = web.HTMLDivElement()
    ..style.cssText =
        'position: absolute; inset: 0; border-radius: inherit; pointer-events: none; will-change: transform';
  double _at = 0, _target = 0, _away = 0;

  /// It goes into its button, and is not where touches would look for it.
  bool _sinks = false;
  Simulation? _way;
  List<web.Animation> _running = const [];
  Timer? _end;

  @override
  bool get moving => _way != null;
  double get _time => ((_running.firstOrNull?.currentTime as JSNumber?)?.toDartDouble ?? 0) / 1000;
  @override
  double get at => _way?.x(_time) ?? _at;

  /// Where the app has laid it out, and where it is now, both with the free room around it.
  Rect _place = Rect.zero;
  ValueListenable<Rect?>? _held;
  Rect get _now => _held?.value ?? _place;
  EdgeInsets _margin = EdgeInsets.zero;
  Rect? _into;

  /// How large the things on it are laid out while it changes its size; null for as large as it is.
  final _inside = ValueNotifier<Size?>(null);

  String _shift(double at, _On on) {
    if (_into case final to?) {
      // From the upper left corner of the element to that of the page, as it is there that the way is counted from.
      final o = switch (on) {
        _On.glass => _place.topLeft + _margin.topLeft,
        _On.canvas => _place.topLeft,
        _On.field => -_page,
      };
      return cssMatrix(genie(_place, to, 1 - at), o);
    }
    final by = _by(at, on);
    return 'translate(${by.dx.toStringAsFixed(2)}px, ${by.dy.toStringAsFixed(2)}px)';
  }

  /// How far it is from its place, unless it goes into its button.
  Offset _by(double at, _On on) =>
      (on == _On.glass ? _now.topLeft - _place.topLeft : _carried).translate((1 - at) * _away, 0);

  /// A finger has the left corner: what is on it keeps to the right edge, and is laid out from there. To the left it would otherwise be drawn
  /// over the edge of the screen, and that part would be missing.
  bool _fromRight = false;

  /// From where the app has what is on it to where a finger has carried that.
  Offset get _carried {
    final now = _now;
    return Offset(_fromRight ? now.right - _place.right : now.left - _place.left, now.top - _place.top);
  }

  void _stop() {
    _at = at;
    _way = null;
    _sinks = false;
    _end?.cancel();
    for (final a in _running) {
      a.cancel();
    }
    _running = const [];
  }

  void _put(double at) {
    _at = at;
    final now = _held?.value;
    _shield.style
      ..transform = _shift(at, _On.glass)
      ..width = now == null ? '' : '${now.width - _margin.horizontal}px'
      ..height = now == null ? '' : '${now.height - _margin.vertical}px';
    if (_owner != this) return;
    _cutTo();
  }

  /// Where the app has last drawn what is on it, on the screen, and where the page with the panel begins there.
  Rect _drawnAt = Rect.zero;
  Offset _page = Offset.zero;

  /// The canvases that have a place of their own while a finger has the panel, and what they were cut to last. The next panel takes it away
  /// from them if this one is closed then.
  static List<web.HTMLElement> _own = const [];
  static Map<String, String> _cutAt = const {};

  /// Shows what is on the panel where the panel is now, and nothing beside it.
  ///
  /// The numbers are not put where all of the app could inherit them: the browser would go through every word of the pages for that, and
  /// that took longer than all the rest together.
  void _cutTo() {
    final held = _held?.value, to = _shift(_at, _On.canvas), by = _by(_at, _On.field);
    // Flutter places a field by its `transform`, which is not to be touched.
    final toField = '${by.dx.toStringAsFixed(2)}px ${by.dy.toStringAsFixed(2)}px';
    final box = held == null ? _drawnAt : _margin.deflateRect(held).shift(_page - _carried).intersect(_drawnAt);
    String px(double v) => held == null ? '${v}px' : '${v.toStringAsFixed(2)}px';
    final cut = {
      '--panel-left': px(box.left),
      '--panel-top': px(box.top),
      '--panel-width': px(box.width),
      '--panel-height': px(box.height),
    };
    if (held != null) {
      final now = _canvases;
      // Safari draws a canvas anew for each of these numbers, even if it is the same as before. To move it, its place is enough.
      final known = listEquals(now, _own);
      for (final e in now) {
        for (final MapEntry(:key, :value) in cut.entries) {
          if (!known || _cutAt[key] != value) e.style.setProperty(key, value);
        }
        e.style.transform = to;
      }
      for (final e in _fields) {
        e.style.setProperty('translate', toField);
      }
      _own = now;
      _cutAt = cut;
      return;
    }
    // For the canvases that are only made later, too.
    if (_rule case final rule?) {
      cut.forEach((name, value) => rule.setProperty(name, value));
      rule.setProperty('--panel-at', to);
    }
    _fieldRule?.setProperty('translate', toField);
    for (final e in _fields) {
      e.style.removeProperty('translate');
    }
    for (final e in _own) {
      for (final name in cut.keys) {
        e.style.removeProperty(name);
      }
      e.style.transform = '';
    }
    _own = const [];
  }

  @override
  void place(double at) {
    _stop();
    _into = null;
    _put(at);
  }

  // While a finger has it

  Timer? _later;
  double _cost = 0;

  void _moved() {
    final now = _held!.value;
    if (now == null) {
      _later?.cancel();
      _inside.value = null;
      _wordsRest(false);
      return; // the app lays it out there, and then it is put back: see [build]
    }
    _wordsRest(true);
    if (_whole && _alone) _mark(true);
    if (_inside.value == null) _fromRight = (now.right - _place.right).abs() < 0.5;
    _put(_at);
    if (_other(now.size)) _layOut();
  }

  /// Only moved, the size differs by what gets lost in adding, and nothing has to be laid out for that.
  bool _other(Size size) {
    final was = _inside.value ?? _place.size;
    return (size.width - was.width).abs() > 0.1 || (size.height - was.height).abs() > 0.1;
  }

  /// As often as the device can, for at most half of the time: the panel itself follows the finger in every picture.
  void _layOut() {
    if (_later?.isActive ?? false) return;
    _later = Timer(Duration(milliseconds: _cost.clamp(0, 500).round()), () {
      final size = _held?.value?.size;
      if (size == null || !_other(size)) return;
      var began = 0.0;
      // Without the time until the picture begins.
      WidgetsBinding.instance.scheduleFrameCallback((_) => began = web.window.performance.now());
      _inside.value = size;
      WidgetsBinding.instance.endOfFrame.then((_) => _cost = web.window.performance.now() - began);
    });
  }

  bool _resting = false;

  /// The pages' words, which are only there to be selected, are thousands of elements, and the browser goes through them for every step.
  /// Meanwhile it need not.
  void _wordsRest(bool on) {
    if (on == _resting) return;
    _resting = on;
    final pages = web.document.querySelectorAll('.paper-pages');
    for (var i = 0; i < pages.length; i++) {
      (pages.item(i)! as web.Element).classList.toggle('paper-resting', on);
    }
  }

  @override
  void to(double target, {double? speed, Rect? into}) {
    final way = into != null && at == 1
        ? EvenOut(genieTime)
        : GlassSprings.towards(GlassSprings.panel, at, target, speed ?? _way?.dx(_time) ?? 0);
    _stop();
    if (!_alone) return _jump(target);
    _mark(true);
    _into = way is EvenOut ? into : null;
    // Once it is away it need not swing out.
    bool over(int i) => way.isDone(i / 60) || target == 0 && i > 0 && way.x(i / 60) <= 0;
    final steps = [for (var i = 0; i < 180 && !over(i); i++) way.x(i / 60), target];
    // A field keeps the [place] that Flutter has given it, and has all of its way from here meanwhile.
    JSObject frames(_On on, [String? place]) =>
        [
              for (final s in steps)
                {
                  'transform': place == null ? _shift(s, on) : '${_shift(s, on)} $place',
                  if (place != null) 'translate': '0px 0px',
                  'opacity': _into == null ? 1 : genieShown(1 - s),
                },
            ].jsify()!
            as JSObject;
    final time = 1000 / 60 * (steps.length - 1);
    final how = web.KeyframeAnimationOptions(duration: time.toJS, easing: 'linear');
    final shield = frames(_On.glass), canvas = frames(_On.canvas);
    final fields = [for (final e in _fields) (e, frames(_On.field, e.style.transform))];
    _into = null;
    _put(target);
    _way = way;
    _target = target;
    _sinks = way is EvenOut;
    final own = _running = [
      _shield.animate(shield, how),
      if (_owner == this)
        for (final e in _canvases) e.animate(canvas, how),
      if (_owner == this)
        for (final (e, field) in fields) e.animate(field, how),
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
    required ValueListenable<Rect?> held,
    required double away,
    required EdgeInsets margin,
    required GlassSurface surface,
    required PanelCorner? corner,
    required Widget child,
  }) {
    if (held != _held) {
      _held?.removeListener(_moved);
      _held = held..addListener(_moved);
    }
    _place = place;
    _margin = margin;
    _away = away;
    _alone = ModalRoute.isCurrentOf(context) ?? true;
    _cut();
    if (!_alone && moving) _jump(_target);
    if (!moving) _put(_at);
    asGlass(_shield, surface, shadowOn: _shadow);
    _sign(corner);
    final panel = Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: margin,
            child: HtmlElementView.fromTagName(
              tagName: 'div',
              hitTestBehavior: PlatformViewHitTestBehavior.transparent,
              onElementCreated: (e) => (e as web.HTMLElement).append(
                _shield
                  ..append(_shadow)
                  ..append(_corner),
              ),
            ),
          ),
        ),
        // On a picture of its own, drawn after all else of the screen (see BelowTopBar), so nothing else comes on the same canvas.
        Positioned.fill(
          child: ValueListenableBuilder(
            valueListenable: _inside,
            builder: (context, size, child) => OverflowBox(
              alignment: _fromRight ? Alignment.topRight : Alignment.topLeft,
              minWidth: size?.width,
              maxWidth: size?.width,
              minHeight: size?.height,
              maxHeight: size?.height,
              child: child,
            ),
            child: _WhereSeen(
              this,
              // On the whole canvas it would be seen in its place although it is away.
              child: Offstage(
                offstage: !_alone && _at == 0,
                child: RepaintBoundary(child: child),
              ),
            ),
          ),
        ),
      ],
    );
    return _WhereCarried(this, child: panel);
  }

  /// The panel as the app has it.
  RenderBox? _panel;

  /// What is on it. Laid out larger than its place while a finger makes it larger.
  RenderBox? _seen;

  /// The sign at the lower corner. Below the app's canvas, but there is nothing in the corner that could cover it. It and the places for the
  /// fingers reach into the free room around the glass.
  final _corner = web.HTMLDivElement()..style.cssText = 'position: absolute; inset: 0; pointer-events: none';
  PanelCorner? _signed;

  void _sign(PanelCorner? corner) {
    if (corner == _signed) return;
    _signed = corner;
    if (corner == null) {
      _corner.textContent = '';
      return;
    }
    final (:left, :colour) = corner;
    final m = _margin;
    const r = cornerRadius, box = 2 * r + cornerLine;
    final c = (r + cornerLine / 2).toStringAsFixed(2);
    String place(bool left) =>
        'position:absolute;pointer-events:auto;touch-action:none;bottom:${-m.bottom}px;'
        '${left ? 'left:${-m.left}' : 'right:${-m.right}'}px;width:42px;height:42px';
    _corner.innerHTML =
        ('<svg width="$box" height="$box" style="position:absolute;bottom:${cornerInset - cornerLine / 2}px;'
                '${left ? 'left' : 'right'}:${cornerInset - cornerLine / 2}px"><path fill="none" stroke="${cssColour(colour)}" '
                'stroke-width="$cornerLine" stroke-linecap="round" d="${_arc(left, double.parse(c), r)}"/></svg>'
                '<div style="${place(true)}"></div>${left ? '' : '<div style="${place(false)}"></div>'}')
            .toJS;
  }

  static String _arc(bool left, double c, double r) {
    String at(double part) {
      final a = part * math.pi, x = math.cos(a) * r * (left ? -1 : 1), y = math.sin(a) * r;
      return '${(c + x).toStringAsFixed(2)} ${(c + y).toStringAsFixed(2)}';
    }

    return 'M ${at(0.07)} A $r $r 0 0 ${left ? 0 : 1} ${at(0.43)}';
  }

  // The canvas above the pages

  static web.HTMLElement? get _pane => web.document.querySelector('flt-glass-pane') as web.HTMLElement?;
  static const _above = 'flt-canvas-container ~ flt-canvas-container', _attribute = 'data-panel';

  /// What holds a field of the browser that is drawn on the panel: as large as the screen, and cut to the panel.
  static const _field = '$_above ~ flt-clip';
  static bool _styled = false;

  /// What holds for the canvases above the pages.
  static web.CSSStyleDeclaration? _rule;

  /// The same for the fields.
  static web.CSSStyleDeclaration? _fieldRule;

  static List<web.HTMLElement> _all(String which) {
    final found = _pane?.shadowRoot?.querySelectorAll(which);
    return [for (var i = 0; i < (found?.length ?? 0); i++) found!.item(i)! as web.HTMLElement];
  }

  List<web.HTMLElement> get _canvases => _all(_above);
  List<web.HTMLElement> get _fields => _all(_field);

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

  void _cut() {
    final pane = _pane;
    if (_alone) _owner = this;
    if (pane == null || _owner != this) return;
    _leaving?.cancel();
    if (!_styled) {
      _styled = true;
      final style = web.HTMLStyleElement();
      pane.shadowRoot?.append(
        style
          ..textContent =
              ':host([$_attribute]) $_above { position: absolute; left: var(--panel-left); top: var(--panel-top); width: var(--panel-width); '
              'height: var(--panel-height); overflow: hidden; transform-origin: 0 0; transform: var(--panel-at) } '
              ':host([$_attribute]) $_above canvas { left: calc(-1 * var(--panel-left)) !important; top: calc(-1 * var(--panel-top)) !important } '
              ':host([$_attribute]) $_field { transform-origin: 0 0 }',
      );
      web.CSSStyleDeclaration? rule(int n) =>
          (style.sheet?.cssRules.item(n) as web.CSSStyleRule?)?.style as web.CSSStyleDeclaration?;
      _rule = rule(0);
      _fieldRule = rule(2);
    }
    if (!_alone) {
      _mark(false);
    } else if (!_whole) {
      _mark(true);
    } else if (!(_change?.isActive ?? false)) {
      _change = Timer(const Duration(milliseconds: 400), () => _mark(true));
    }
  }

  /// Where the app has just drawn it, on the screen.
  void _drawn(Rect at) {
    _drawnAt = at;
    if (_panel case final panel?) _page = panel.localToGlobal(Offset.zero) - _place.topLeft;
    if (_owner == this) _cutTo();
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
    _held?.removeListener(_moved);
    _later?.cancel();
    _wordsRest(false);
    _stop();
    gone();
  }
}

/// What is moved: the panel's glass, the canvas with what the app draws on it, or a field of the browser between the two.
enum _On { glass, canvas, field }

/// Takes touches where a finger has carried the panel and as large as it has made it, also beyond the place that it still has for the app.
class _WhereCarried extends SingleChildRenderObjectWidget {
  const _WhereCarried(this.glide, {required super.child});
  final PageGlide glide;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWhereCarried(glide);
}

class _RenderWhereCarried extends RenderProxyBox {
  _RenderWhereCarried(this.glide);
  final PageGlide glide;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    glide._panel = this;
  }

  @override
  void detach() {
    if (glide._panel == this) glide._panel = null;
    super.detach();
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final held = glide._held?.value, seen = glide._seen;
    if (held == null || seen == null) return super.hitTest(result, position: position);
    final now = held.shift(-glide._place.topLeft);
    if (!now.contains(position)) return false;
    final hit = result.addWithPaintOffset(
      offset: glide._carried + seen.localToGlobal(Offset.zero, ancestor: this),
      position: position,
      hitTest: (result, at) => seen.hitTest(result, position: at),
    );
    // Where it is already larger but still empty, nothing below it is meant.
    return hit || glide._margin.deflateRect(now).contains(position);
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
  void attach(PipelineOwner owner) {
    super.attach(owner);
    glide._seen = this;
  }

  @override
  void detach() {
    if (glide._seen == this) glide._seen = null;
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    glide._drawn(localToGlobal(Offset.zero) & size);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      !glide._sinks &&
      result.addWithPaintOffset(
        offset: Offset((1 - glide.at) * glide._away, 0),
        position: position,
        hitTest: (result, at) => super.hitTest(result, position: at),
      );
}
