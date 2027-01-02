import 'dart:js_interop';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' show Color, ColorScheme, Colors, EdgeInsets;
import 'package:web/web.dart' as web;

import '../glass/glass_look.dart';
import '../glass/spring.dart';
import '../glass/web/glass_element.dart' show asGlass;
import '../glass/web/page_tools.dart' show PageSpring;
import '../glass/web/springy_element.dart';
import '../page_colours.dart';
import '../pages_control.dart';
import 'hand.dart' show ExactPlace;

bool _styled = false;

/// The bar with colours and actions over the pages, as a part of the web page like them. It looks like the one of the installed apps.
///
/// Drawn by the app, it would lie on a canvas of its own above the pages, as large as the screen. Edge then no longer sees by itself
/// what a finger scrolls there, so that each swipe waited for the program; and any browser would have to put that canvas over the
/// pages again for every picture of a scroll.
class OptionsBar {
  OptionsBar() {
    if (!_styled) {
      _styled = true;
      web.document.head!.append(web.HTMLStyleElement()..textContent = _css);
    }
    element
      ..className = 'paper-bar'
      ..style.display = 'none';
    // Otherwise a press here would end the selection that the bar is about, and take the keyboard from the pages.
    for (final e in ['mousedown', 'touchstart']) {
      element.addEventListener(
        e,
        ((web.Event e) => e.preventDefault()).toJS,
        web.AddEventListenerOptions(passive: false),
      );
    }
  }

  final element = web.HTMLDivElement();
  BarOptions? _now;
  String _made = '';
  final _colours = <web.HTMLElement>[], _ticks = <web.HTMLElement>[];
  web.HTMLElement? _slider, _value, _hint;

  /// On its way into the button of its tool, or out of it.
  late final _spring = PageSpring(_draw);

  void _draw(double p) {
    final now = foldedBar(p);
    element.style
      ..display = now.opacity > 0.01 ? 'flex' : 'none'
      ..transform = p == 0 ? '' : 'scale(${now.scale})'
      ..setProperty('--shown', '${now.opacity}');
  }

  /// It goes into the middle of [button]. Only while it rests: measured on the way, its place would be that of the smaller picture.
  void _aim(web.HTMLElement button) {
    final style = element.style, display = style.display;
    style
      ..display = 'flex'
      ..transform = '';
    final me = element.getBoundingClientRect(), to = button.getBoundingClientRect();
    style
      ..transformOrigin = '${to.x + to.width / 2 - me.x}px ${to.y + to.height / 2 - me.y}px'
      ..display = display;
  }

  void close() => _spring.stop();

  /// [room] is what the device needs for itself at the edges of the screen; [button] is that of the tool in use.
  void show(
    BarOptions? o,
    ColorScheme c,
    EdgeInsets room,
    GlassLook look, {
    required web.HTMLElement? button,
    required bool less,
  }) {
    final was = _now?.folded;
    _now = o;
    final style = element.style;
    if (o == null) {
      _spring.stop();
      style.display = 'none';
      return;
    }
    // New elements only for another kind of bar: a finger may be on the slider.
    final kind =
        '${o.colours} ${o.width != null} ${[for (final a in o.actions) a.label]} ${o.hint != null} ${look.page.hashCode}';
    if (kind != _made) {
      _made = kind;
      _make(o, look.page);
    }
    asGlass(element, look.bar, radius: 26);
    String css(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    for (final (name, colour) in [
      ('text', look.bar.ink),
      ('main', c.primary),
      ('on-main', c.onPrimary),
      ('track', c.surfaceContainerHighest),
      ('tick', c.onSurfaceVariant),
    ]) {
      style.setProperty('--$name', css(colour));
    }
    for (final (i, e) in _colours.indexed) {
      e.setAttribute('aria-pressed', '${o.colours[i] == o.colour}');
    }
    if (o.width case final w?) {
      final at = (w - BarOptions.leastWidth) / (BarOptions.mostWidth - BarOptions.leastWidth);
      _slider!
        ..setAttribute('aria-valuenow', '$w')
        ..style.setProperty('--at', '$at');
      for (final (i, e) in _ticks.indexed) {
        e.classList.toggle('done', i / BarOptions.widthSteps < at);
      }
      _value!.textContent = '$w';
    }
    _hint?.textContent = o.hint;
    style
      ..left = '${16 + room.left}px'
      ..right = '${16 + room.right}px'
      ..top = o.atTop ? '${16 + room.top}px' : 'auto'
      ..bottom = o.atTop ? 'auto' : '${aboveTools + room.bottom}px'
      ..pointerEvents = o.folded ?? false ? 'none' : ''; // not "auto": under a menu none of the pages takes touches
    final goal = o.folded ?? false ? 1.0 : 0.0;
    // Only a press on the tool moves it: the bar of a mark is there at once.
    if (was == null || o.folded == null || less) return _spring.jump(goal);
    if (was == o.folded) return;
    if (_spring.rests && button != null) _aim(button);
    _spring.to(goal, GlassSprings.menu);
  }

  web.HTMLElement _add(String className, [web.HTMLElement? to]) {
    final e = web.HTMLDivElement()..className = className;
    (to ?? element).append(e);
    return e;
  }

  void _make(BarOptions o, PageColours page) {
    element
      ..textContent = ''
      ..classList.toggle('words', o.colours.isEmpty && o.hint == null);
    _colours.clear();
    _ticks.clear();
    _slider = _value = _hint = null;
    for (final (i, c) in o.colours.indexed) {
      final e = _add('paper-colour')
        ..setAttribute('aria-label', 'Colour')
        ..style.setProperty('--colour', '#${(page.shown(c) & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}')
        ..style.setProperty('--tick-ink', tickOn(page.shown(c)) == Colors.white ? '#fff' : '#000');
      springyElement(e, () => _now!.onColour!(_now!.colours[i]));
      _colours.add(e);
    }
    if (o.width != null) _makeSlider();
    for (final (i, a) in o.actions.indexed) {
      final e = _add('paper-action')
        ..setAttribute('data-icon', String.fromCharCode(a.icon.codePoint))
        ..textContent = a.label;
      springyElement(e, () => _now!.actions[i].onTap());
    }
    if (o.hint != null) _hint = _add('paper-hint');
  }

  void _on(web.HTMLElement e, String event, void Function(web.PointerEvent e) f) => e.addEventListener(event, f.toJS);

  void _makeSlider() {
    final s = _slider = _add('paper-slider')
      ..setAttribute('role', 'slider')
      ..setAttribute('aria-label', 'Pen width')
      ..setAttribute('aria-valuemin', '${BarOptions.leastWidth}')
      ..setAttribute('aria-valuemax', '${BarOptions.mostWidth}');
    _add('paper-track', s);
    _add('paper-track done', s);
    for (var i = 0; i <= BarOptions.widthSteps; i++) {
      _ticks.add(_add('paper-tick', s)..style.setProperty('--i', '${i / BarOptions.widthSteps}'));
    }
    final thumb = _add('paper-thumb', s);
    _value = _add('paper-value', thumb);

    int? by;
    void to(web.PointerEvent p) {
      final r = s.getBoundingClientRect(), at = (p.exactX - r.left - _rim) / math.max(1, r.width - 2 * _rim);
      final step = (at.clamp(0, 1) * BarOptions.widthSteps).round();
      final w = BarOptions.leastWidth + step * (BarOptions.mostWidth - BarOptions.leastWidth) / BarOptions.widthSteps;
      if (w != _now?.width) _now?.onWidth?.call(w);
    }

    void done(web.PointerEvent p) {
      if (by != p.pointerId) return;
      by = null;
      s.classList.remove('pressed');
    }

    _on(s, 'pointerdown', (p) {
      if (by != null || p.pointerType == 'mouse' && p.button != 0) return;
      by = p.pointerId;
      s.classList.add('pressed');
      try {
        s.setPointerCapture(p.pointerId);
      } catch (_) {
        // An event made by a test has no pointer behind it.
      }
      to(p);
    });
    _on(s, 'pointermove', (p) {
      if (by == p.pointerId) to(p);
    });
    _on(s, 'pointerup', done);
    _on(s, 'pointercancel', done);
  }
}

/// Above the bar with the tools, from the lower edge.
const aboveTools = 76;

/// Room left and right of the slider's track.
const _rim = 24;

final _css =
    '''
@font-face { font-family: PaperIcons; src: url(assets/fonts/MaterialIcons-Regular.otf); font-display: block }
.paper-bar { position: absolute; z-index: 2; box-sizing: border-box; width: fit-content; max-width: calc(100% - 32px - var(--beside, 0px));
  translate: calc(var(--beside, 0px) / -2); transition: var(--aside); height: 50px; margin: 0 auto; padding: 0 12px;
  align-items: center; font: 500 14.5px/20px Arial, Helvetica, sans-serif;
  touch-action: none; cursor: default; -webkit-tap-highlight-color: transparent; -webkit-touch-callout: none }
.paper-bar > * { opacity: var(--shown, 1) }
.paper-colour { position: relative; flex: none; width: 38px; height: 48px; display: flex; align-items: center; justify-content: center; cursor: pointer }
/* The one in use is larger, has a tick and a ring at a distance. */
.paper-colour::before { content: ''; width: 20px; height: 20px; border-radius: 50%; background: var(--colour);
  outline: 2.5px solid transparent; outline-offset: 0; transition: transform 120ms, width 180ms, height 180ms, outline-offset 180ms }
.paper-colour[aria-pressed=true]::before { width: 26px; height: 26px; outline-color: var(--text); outline-offset: 2.5px }
.paper-colour[aria-pressed=true]::after { content: ''; position: absolute; width: 6px; height: 12px; margin-top: -4px;
  border: solid var(--tick-ink); border-width: 0 2.5px 2.5px 0; transform: rotate(45deg) }
.paper-colour[aria-pressed=true] { width: 46px }
.paper-action { flex: none; display: flex; align-items: center; height: 40px; padding: 0 16px 0 12px; border-radius: 20px;
  color: var(--text); white-space: nowrap; cursor: pointer }
.paper-bar.words { padding: 0 8px }
.paper-action::before { content: attr(data-icon); width: 18px; margin-right: 8px; font: 18px/1 PaperIcons; letter-spacing: 0 }
.paper-action.pressed { background: color-mix(in srgb, var(--main) 12%, transparent) }
.paper-action.hovered:not(.pressed) { background: color-mix(in srgb, var(--main) 9%, transparent) }
.paper-colour.hovered::before { transform: scale(1.14) }
.paper-hint { min-width: 0; margin: 0 12px; letter-spacing: .25px; white-space: pre-line; overflow: hidden; display: -webkit-box;
  -webkit-box-orient: vertical; -webkit-line-clamp: 2 }
.paper-slider { position: relative; flex: 0 1 auto; width: 180px; min-width: 90px; height: 48px; cursor: pointer }
.paper-track { position: absolute; left: ${_rim}px; right: ${_rim}px; top: 22px; height: 4px; border-radius: 2px; background: var(--track) }
.paper-track.done { right: auto; top: 21px; height: 6px; border-radius: 3px; width: calc(2px + (100% - 52px) * var(--at));
  background: var(--main) }
.paper-tick { position: absolute; left: calc(25px + (100% - 52px) * var(--i)); top: 23px; width: 2px; height: 2px; border-radius: 1px;
  background: var(--tick); opacity: .38 }
.paper-tick.done { background: var(--on-main) }
.paper-thumb { position: absolute; left: calc(16px + (100% - 52px) * var(--at)); top: 14px; width: 20px; height: 20px; border-radius: 50%;
  background: var(--main); box-shadow: 0 1px 2px rgba(0,0,0,.3) }
.paper-slider.pressed .paper-thumb { box-shadow: 0 0 0 14px color-mix(in srgb, var(--main) 10%, transparent) }
.paper-value { display: none; position: absolute; left: -4px; bottom: 32px; width: 28px; isolation: isolate; color: var(--on-main);
  font-size: 12px; line-height: 28px; text-align: center }
.paper-value::before { content: ''; position: absolute; inset: 0; z-index: -1; background: var(--main); border-radius: 50% 50% 0 50%;
  transform: rotate(45deg) }
.paper-slider.pressed .paper-value { display: block }
''';
