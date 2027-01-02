import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:material_ui/material_ui.dart' show Color, EdgeInsets, IconData;
import 'package:web/web.dart' as web;

import '../glass_look.dart';
import '../glass_scope.dart';
import '../spring.dart';
import '../tool_bar.dart' show GlassToolBar, ToolChoice;
import 'glass_element.dart';
import 'springy_element.dart';

/// The tools over the pages of the web version, as elements of the web page (why: see OptionsBar). They look and move like
/// [GlassToolBar], but without the app drawing anything.
class PageTools {
  PageTools(this.motion) {
    if (!_styled) {
      _styled = true;
      web.document.head!.append(web.HTMLStyleElement()..textContent = _css);
    }
    for (final e in [full, small]) {
      e.className = 'paper-tools';
      // A press here leaves the selected words and the keyboard with the pages.
      for (final event in ['mousedown', 'touchstart']) {
        e.addEventListener(
          event,
          ((web.Event e) => e.preventDefault()).toJS,
          web.AddEventListenerOptions(passive: false),
        );
      }
    }
    springyElement(small, () => motion.small.value = false, stays: true);
    small.setAttribute('aria-label', 'Show all tools');
    motion.small.addListener(_go);
    _draw(0);
  }

  final PageMotion motion;
  final full = web.HTMLDivElement(), small = web.HTMLDivElement();
  late final _spring = PageSpring(_draw);
  List<ToolChoice> _now = const [];
  GlassLook? _look;
  Timer? _later;
  String _made = '', _page = '';
  bool _less = false;
  double _beside = 0;
  final _buttons = <web.HTMLElement>[];
  List<web.HTMLElement> _numbers = const [];
  web.HTMLElement? _used;

  /// The button of the tool in use.
  web.HTMLElement? get inUse => switch (_now.indexWhere((t) => t.on)) {
    -1 => null,
    final i => _buttons[i],
  };

  late final _watch = web.ResizeObserver(((JSAny _, JSAny _) => _resized()).toJS);

  /// Over the pages in [pages].
  void putInto(web.HTMLElement pages) {
    pages
      ..append(full)
      ..append(small);
    _watch.observe(pages);
  }

  void _resized() {
    final room = (full.parentElement?.clientWidth ?? 0) - _beside;
    full.classList.toggle('narrow', room < GlassToolBar.roomForNames);
  }

  void close() {
    _watch.disconnect();
    _later?.cancel();
    motion.small.removeListener(_go);
    _spring.stop();
  }

  /// With less movement they stay as they are.
  void _go() => _spring.to(motion.small.value && !_less ? 1 : 0, GlassSprings.bar);

  void _draw(double p) {
    for (final (e, now) in [(full, fullBar(p, less: _less)), (small, smallBar(p, less: _less))]) {
      e.style
        ..visibility = now.opacity > 0.01 ? 'visible' : 'hidden'
        ..transform = 'translateX(-50%) scale(${now.scale})'
        ..setProperty('--shown', '${now.opacity}');
    }
  }

  /// How slowly the button in use gets another colour: softly for another tool, at once for another theme, as all else does.
  void _soft(String time) {
    for (final e in [full, small]) {
      e.style.setProperty('--soft', time);
    }
  }

  /// [room] is what the device needs for itself at the edges of the screen; [beside] is under a panel at the right.
  void show(List<ToolChoice> tools, GlassLook look, EdgeInsets room, {required bool less, double beside = 0}) {
    _now = tools;
    if (beside != _beside) {
      _beside = beside;
      _resized();
    }
    if (less != _less) {
      _less = less;
      _go();
    }
    final kind = '${[for (final t in tools) t.name]}';
    if (kind != _made) {
      _made = kind;
      _make(tools);
    }
    if (look != _look) {
      _look = look;
      _soft('0s');
      _later?.cancel();
      _later = Timer(const Duration(milliseconds: 200), () => _soft('120ms'));
    }
    for (final e in [full, small]) {
      asGlass(e, look.bar, radius: 26);
      e.style
        ..bottom = '${14 + room.bottom}px'
        ..setProperty('--on', cssColour(look.accent))
        ..setProperty('--ink-on', cssColour(look.onAccent))
        ..setProperty('--line', cssColour(look.line));
    }
    void dot(web.HTMLElement e, int? colour) {
      e.classList.toggle('dotted', colour != null);
      if (colour != null) e.style.setProperty('--dot', cssColour(Color(look.page.shown(colour) | 0xFF000000)));
    }

    for (final (i, t) in tools.indexed) {
      dot(_buttons[i]..setAttribute('aria-pressed', '${t.on}'), t.colour);
    }
    final used = tools.where((t) => t.on).firstOrNull ?? tools.first;
    dot(_used!, used.colour);
    _used!
      ..setAttribute('data-icon', _letter(used.icon))
      ..firstElementChild!.textContent = used.name;
  }

  void plain(bool on) {
    for (final e in [full, small]) {
      e.classList.toggle('plain', on);
    }
  }

  set page(String text) {
    _page = text;
    for (final e in _numbers) {
      e.textContent = text;
    }
  }

  static String _letter(IconData i) => String.fromCharCode(i.codePoint);

  web.HTMLElement _add(web.HTMLElement to, String className) {
    final e = web.HTMLDivElement()..className = className;
    to.append(e);
    return e;
  }

  void _make(List<ToolChoice> tools) {
    full.textContent = small.textContent = '';
    _buttons.clear();
    for (final (i, t) in tools.indexed) {
      final e = _add(full, 'paper-tool')
        ..setAttribute('aria-label', t.hint)
        ..setAttribute('data-hint', t.hint)
        ..setAttribute('data-icon', _letter(t.icon))
        ..append(web.HTMLSpanElement()..textContent = t.name);
      springyElement(e, () => _now[i].onTap());
      _buttons.add(e);
    }
    _used = _add(small, 'paper-tool bare')..append(web.HTMLSpanElement());
    _numbers = [
      for (final e in [full, small]) _add(e, 'paper-number')..textContent = _page,
    ];
  }
}

/// A spring that moves an element of the web page. It runs with the browser's own pictures, so that the app need not draw any.
class PageSpring {
  PageSpring(this.draw);
  final void Function(double at) draw;
  double _at = 0, _began = -1;
  SpringSimulation? _way;
  int? _next;

  /// May be called at any time: place and speed are kept.
  void to(double target, SpringDescription spring) {
    _way = GlassSprings.towards(spring, _at, target, _speed);
    _began = -1;
    _next ??= web.window.requestAnimationFrame(_step.toJS);
  }

  bool get rests => _next == null;

  /// There at once.
  void jump(double target) {
    stop();
    _at = target;
    _speed = 0;
    draw(target);
  }

  double _speed = 0;

  void _step(JSNumber at) {
    _next = null;
    final way = _way!, now = at.toDartDouble / 1000;
    if (_began < 0) _began = now - 1 / 60;
    final t = now - _began, over = way.isDone(t);
    _at = way.x(t);
    _speed = over ? 0 : way.dx(t);
    draw(_at);
    if (!over) _next = web.window.requestAnimationFrame(_step.toJS);
  }

  void stop() {
    if (_next case final n?) web.window.cancelAnimationFrame(n);
    _next = null;
  }
}

bool _styled = false;

// The font with the symbols comes with the options bar; named twice it would be loaded twice.
const _css = '''
.paper-tools { position: absolute; z-index: 2; left: 50%; translate: calc(var(--beside, 0px) / -2); transition: var(--aside); box-sizing: border-box; height: 52px; display: flex; align-items: center;
  padding: 0 8px; white-space: nowrap; transform-origin: 50% 100%; font: 500 14.5px/20px Arial, Helvetica, sans-serif;
  touch-action: none; cursor: default; -webkit-tap-highlight-color: transparent; -webkit-touch-callout: none }
.paper-tools > * { opacity: var(--shown, 1) }
.paper-tool { position: relative; display: flex; align-items: center; height: 38px; padding: 0 11px; border-radius: 19px; cursor: pointer }
.paper-tool::before { content: attr(data-icon); font: 20px/1 PaperIcons }
.paper-tool span { margin-left: 7px }
/* The colour in use, if that cannot be seen elsewhere. It sits at the edge of the button as if cut out of it: on the button itself it might
   have the same colour, as black on a black one. */
.paper-tool::after { content: ''; position: absolute; right: -1px; bottom: -1px; width: 9px; height: 9px; border: 2px solid var(--solid);
  border-radius: 50%; background: var(--dot); transform: scale(0); transition: transform 180ms cubic-bezier(.3, 1.5, .6, 1) }
.paper-tool.dotted::after { transform: none }
.paper-tool.bare::after { left: 23px; top: 21px }
@media (prefers-reduced-motion: reduce) { .paper-tool::after { transition: none } }
.narrow .paper-tool span, .narrow .paper-number { display: none }
.paper-tool { transition: background var(--soft) }
.paper-tool.hovered { background: color-mix(in srgb, var(--line) 75%, transparent) }
.paper-tool.pressed { background: var(--line) }
.paper-tool[aria-pressed=true].hovered { background: color-mix(in srgb, var(--on) 88%, white) }
.paper-tool[aria-pressed=true]:not(.hovered) { background: var(--on) }
.paper-tool[aria-pressed=true] { color: var(--ink-on); font-weight: 700 }
.paper-number { padding: 0 12px; font-weight: 700; font-variant-numeric: tabular-nums }
.paper-tool + .paper-number { border-left: 1px solid var(--line); margin-left: 5px }
''';
