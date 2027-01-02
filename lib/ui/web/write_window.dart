import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../platform/keyboard.dart';
import '../glass/web/glass_element.dart' show cssColour;
import '../glass/web/springy_element.dart';

/// Asks for words in a window that is part of the web page, with a text field of the browser's own. Null when cancelled; nothing in it, or
/// [delete], gives an empty text.
///
/// The app's own field mirrors a hidden one of the browser. On an iPad that failed here: the keyboard makes Safari push the whole page up
/// to where the field was, and the app moves its window up as well, so what was typed was out of sight. This window is at the top, where
/// no keyboard reaches, and follows the page if it is pushed all the same. It takes the cursor within the tap that opened it, without which
/// Safari may not show the keyboard.
///
/// The browser's own "Back" closes what lies under this window. Then the window goes as well, and what was typed is kept.
Future<String?> askForWords(
  BuildContext context, {
  required String title,
  required String action,
  required String initial,
  required bool multiline,
  required bool delete,
  required bool write,
}) {
  if (!_styled) {
    _styled = true;
    web.document.head!.append(web.HTMLStyleElement()..textContent = _css);
  }
  leaveFieldWithoutKeyboard();
  final c = Theme.of(context).colorScheme, under = ModalRoute.of(context), had = FocusManager.instance.primaryFocus;
  had?.unfocus(); // or the pages would take the space bar
  final done = Completer<String?>();
  final back = web.HTMLDivElement()..className = 'paper-write-back';
  final window = web.HTMLDivElement()
    ..className = 'paper-write'
    ..setAttribute('role', 'dialog')
    ..setAttribute('aria-modal', 'true')
    ..setAttribute('aria-label', title);
  for (final (name, colour) in [
    ('ground', c.surface),
    ('ink', c.onSurface),
    ('soft', c.onSurfaceVariant),
    ('edge', c.outline),
    ('main', c.primary),
    ('on-main', c.onPrimary),
    ('bad', c.error),
  ]) {
    back.style.setProperty('--$name', cssColour(colour));
  }
  final field = web.HTMLTextAreaElement()
    ..value = initial
    ..rows = 1
    ..placeholder = multiline ? 'Write here' : ''
    ..setAttribute('aria-label', title)
    ..setAttribute('enterkeyhint', multiline ? 'enter' : 'done');
  final view = web.window.visualViewport;

  /// As high as its text, as far as there is room above the keyboard.
  void fit() {
    final high = view?.height ?? web.window.innerHeight.toDouble(), down = view?.offsetTop ?? 0;
    final top = math.min(72.0, high * 0.08);
    window.style.top = 'calc(${down + top}px + env(safe-area-inset-top))';
    field.style.height = '0';
    final most = math.max(56.0, high - top - 170), least = multiline ? math.min(132.0, most) : 0.0;
    field.style.height = '${(field.scrollHeight + 4.0).clamp(least, math.max(least, most))}px';
  }

  late final JSExportedDartFunction moved = ((web.Event _) => fit()).toJS;
  void close(String? text) {
    if (done.isCompleted) return;
    view
      ?..removeEventListener('resize', moved)
      ..removeEventListener('scroll', moved);
    field.blur(); // puts the keyboard away
    back
      ..classList.add('gone')
      ..style.pointerEvents = 'none';
    Timer(const Duration(milliseconds: 180), () => back.remove());
    web.window.scrollTo(0.toJS, 0);
    done.complete(text);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (had?.context != null && (under?.isActive ?? true)) had!.requestFocus();
    });
    SchedulerBinding.instance.scheduleFrame();
  }

  void finish() => close(field.value.trim());
  // Nothing in it would mean to delete the mark, which nobody has asked for.
  under?.popped.then((_) => close(field.value.trim().isEmpty ? null : field.value.trim())).ignore();
  web.HTMLElement button(String name, String className, void Function() f) {
    final e = web.HTMLDivElement()
      ..className = className
      ..tabIndex = 0
      ..textContent = name;
    springyElement(e, f);
    e.addEventListener(
      'keydown',
      ((web.KeyboardEvent key) {
        if (key.key != 'Enter' && key.key != ' ') return;
        key.preventDefault();
        f();
      }).toJS,
    );
    return e;
  }

  final row = web.HTMLDivElement()..className = 'row', stops = <web.HTMLElement>[field];
  void add(web.HTMLElement e) {
    row.append(e);
    stops.add(e);
  }

  if (delete) add(button('Delete', 'bad', () => close('')));
  row.append(web.HTMLDivElement()..className = 'room');
  add(button('Cancel', 'plain', () => close(null)));
  add(button(action, 'main', finish));
  window
    ..append(
      web.HTMLDivElement()
        ..className = 'title'
        ..textContent = title,
    )
    ..append(field)
    ..append(row);
  back.append(window);

  void on(web.EventTarget e, String event, void Function(web.Event e) f) =>
      e.addEventListener(event, f.toJS, web.AddEventListenerOptions(passive: false));
  // Nothing of this is for the app or the pages. What a finger does beside the field must not take the cursor from it either.
  for (final event in ['pointerdown', 'pointermove', 'pointerup', 'touchmove', 'wheel', 'contextmenu']) {
    on(back, event, (e) => e.stopPropagation());
  }
  for (final event in ['mousedown', 'touchstart', 'touchmove']) {
    on(back, event, (e) {
      e.stopPropagation();
      if (!field.contains(e.target as web.Node?)) e.preventDefault();
    });
  }
  // A tap beside it must not throw away what was typed. The one that opened the window ends here as well, and is not meant.
  var pressed = false;
  on(back, 'pointerdown', (e) => pressed = e.target == back);
  on(back, 'pointerup', (e) {
    if (pressed && e.target == back && field.value.trim() == initial.trim()) close(null);
  });
  on(field, 'input', (_) => fit());
  on(field, 'keydown', (e) {
    final key = e as web.KeyboardEvent;
    if (key.isComposing) return;
    if (key.key == 'Escape') {
      e.preventDefault();
      close(null);
    } else if (key.key == 'Enter' && (!multiline || key.ctrlKey || key.metaKey)) {
      e.preventDefault();
      finish();
    }
  });
  on(back, 'keydown', (e) {
    final key = e as web.KeyboardEvent;
    if (key.key == 'Escape') close(null);
    if (key.key != 'Tab') return;
    // Round and round within the window; some browsers would pass over the buttons, or go on into the pages.
    e.preventDefault();
    final now = stops.indexWhere((s) => s == web.document.activeElement);
    stops[(now + (key.shiftKey ? -1 : 1)) % stops.length].focus();
  });
  view
    ?..addEventListener('resize', moved)
    ..addEventListener('scroll', moved);

  web.document.body!.append(back);
  fit();
  if (write) {
    field
      ..focus(web.FocusOptions(preventScroll: true))
      ..setSelectionRange(multiline ? initial.length : 0, initial.length);
  } else {
    back
      ..tabIndex = -1
      ..focus(web.FocusOptions(preventScroll: true));
  }
  return done.future;
}

bool _styled = false;

// At least 16 pixels: for smaller letters Safari zooms the page in.
const _css = '''
.paper-write-back { position: fixed; inset: 0; z-index: 2147483000; background: rgba(0,0,0,.34); outline: none; touch-action: none;
  animation: paper-write-shade 160ms ease-out }
.paper-write-back.gone { opacity: 0; transition: opacity 160ms ease-in }
.paper-write { position: absolute; left: 0; right: 0; margin: 0 auto; box-sizing: border-box; width: min(460px, calc(100% - 32px));
  padding: 20px 22px 16px; border-radius: 26px; background: var(--ground); color: var(--ink);
  box-shadow: 0 12px 40px rgba(0,0,0,.28); font: 500 15px/20px Arial, Helvetica, sans-serif; transform-origin: 50% 0;
  animation: paper-write-in 320ms cubic-bezier(.2, 1.3, .4, 1) }
.paper-write .title { font-size: 20px; line-height: 26px; margin-bottom: 12px }
.paper-write textarea { display: block; width: 100%; box-sizing: border-box; resize: none; padding: 11px 13px; border-radius: 14px;
  border: 1.5px solid var(--edge); outline: none; background: transparent; color: var(--ink); caret-color: var(--main);
  -webkit-text-fill-color: var(--ink); opacity: 1; font: 400 17px/24px Arial, Helvetica, sans-serif; touch-action: pan-y; overflow: auto;
  -webkit-user-select: text; user-select: text; -webkit-touch-callout: default }
.paper-write textarea:focus { border-color: var(--main); box-shadow: 0 0 0 1px var(--main) }
.paper-write textarea::placeholder { color: var(--soft); -webkit-text-fill-color: var(--soft); opacity: .7 }
.paper-write .row { display: flex; align-items: center; gap: 6px; margin-top: 14px }
.paper-write .room { flex: 1 }
.paper-write .row > [role=button] { height: 42px; padding: 0 20px; border-radius: 21px; display: flex; align-items: center;
  cursor: pointer; -webkit-tap-highlight-color: transparent; -webkit-user-select: none; user-select: none }
.paper-write .row > :focus-visible { outline: 2.5px solid var(--main); outline-offset: 2px }
.paper-write .row > * { outline: none }
.paper-write .plain { color: var(--main) }
.paper-write .main { color: var(--on-main); background: var(--main) }
.paper-write .bad { color: var(--bad) }
.paper-write .plain.hovered, .paper-write .bad.hovered { background: color-mix(in srgb, currentColor 8%, transparent) }
.paper-write .main.hovered { background: color-mix(in srgb, var(--main) 88%, white) }
.paper-write .plain.pressed, .paper-write .bad.pressed { background: color-mix(in srgb, currentColor 12%, transparent) }
@keyframes paper-write-in { from { transform: scale(.9) translateY(-10px); opacity: 0 } }
@keyframes paper-write-shade { from { opacity: 0 } }
@media (prefers-reduced-motion: reduce) { .paper-write, .paper-write-back { animation: none } }
''';
