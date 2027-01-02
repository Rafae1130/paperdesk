import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../core/problem_log.dart';
import '../platform/keyboard.dart';
import '../ui/glass/writing_room.dart';
import '../ui/glass/web/glass_element.dart' show cssColour;
import 'ask_field_app.dart' as app;

class AskField extends StatelessWidget {
  const AskField({
    super.key,
    required this.text,
    required this.focus,
    required this.most,
    required this.hint,
    required this.onSend,
  });

  final TextEditingController text;
  final FocusNode focus;

  /// So many lines are shown at most.
  final int most;
  final String hint;

  /// For the key Enter, where the field sees it itself.
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) => defaultTargetPlatform == TargetPlatform.iOS
      ? _BrowserField(text: text, focus: focus, most: most, hint: hint, onSend: onSend)
      : app.AskField(text: text, focus: focus, most: most, hint: hint, onSend: onSend);
}

/// Tapped directly, so the keyboard and the Pencil write into the same field as the chat moves.
class _BrowserField extends StatefulWidget {
  const _BrowserField({
    required this.text,
    required this.focus,
    required this.most,
    required this.hint,
    required this.onSend,
  });

  final TextEditingController text;
  final FocusNode focus;
  final int most;
  final String hint;
  final VoidCallback onSend;

  @override
  State<_BrowserField> createState() => _BrowserFieldState();
}

class _BrowserFieldState extends State<_BrowserField> {
  static const _line = 24.0, _rim = 11.0;
  final _field = web.HTMLTextAreaElement();
  late final _size = web.ResizeObserver(((JSAny _, JSAny _) => _laidOut()).toJS);
  var _lines = 1;

  @override
  void initState() {
    super.initState();
    _addStyle();
    _field
      ..className = 'paper-ask'
      ..value = widget.text.text
      ..rows = 1
      ..setAttribute('enterkeyhint', 'send');
    void on(String event, void Function(web.Event e) f) => _field.addEventListener(event, f.toJS);
    // Not before the tap has been done: Safari would not open the keyboard of a field that has moved away from the finger.
    on('click', (_) => _written());
    on('input', (_) {
      _written();
      problems.doing(Doing.types);
      widget.text.text = _field.value;
      _fit();
    });
    on('focus', (_) {
      _hadFocus = true;
      _watch();
      if (!widget.focus.hasFocus) widget.focus.requestFocus();
    });
    // Also when the keyboard is put away: if the app kept the field in mind, the next tap anywhere would open it again.
    on('blur', (_) {
      _stop();
      if (widget.focus.hasFocus) widget.focus.unfocus();
    });
    on('keydown', (e) {
      e.stopPropagation(); // the app's own keys
      final key = e as web.KeyboardEvent;
      // While a word is still being put together (Chinese, Japanese), Enter belongs to that.
      if (key.isComposing || key.keyCode == 229) return;
      if (key.key == 'Escape') _field.blur();
      if (key.key != 'Enter' || key.shiftKey) return;
      key.preventDefault();
      widget.focus.unfocus();
      widget.onSend();
    });
    for (final event in [
      'keyup',
      'pointerdown',
      'pointerup',
      'pointermove',
      'touchstart',
      'touchmove',
      'touchend',
      'contextmenu',
      'wheel',
    ]) {
      on(event, (e) => e.stopPropagation());
    }
    _size.observe(_field);
    widget.text.addListener(_changed);
    widget.focus.addListener(_follow);
  }

  @override
  void didUpdateWidget(_BrowserField old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      old.text.removeListener(_changed);
      widget.text.addListener(_changed);
      _changed();
    }
    if (old.focus != widget.focus) {
      old.focus.removeListener(_follow);
      widget.focus.addListener(_follow);
    }
  }

  @override
  void dispose() {
    widget.text.removeListener(_changed);
    widget.focus.removeListener(_follow);
    _size.disconnect();
    _stop();
    super.dispose();
  }

  Timer? _check;
  late final _moved = ((web.Event _) => _look()).toJS;
  ValueChanged<WritingView?>? _change;
  (double, double, bool)? _last;
  bool _away = false;

  /// The cursor alone says nothing: the app gives it to the field after "Ask" as well, and then no keyboard comes before the field is tapped.
  bool _keyboard = false;

  void _watch() {
    _change = context.getInheritedWidgetOfExactType<WritingRoom>()?.change;
    _away = _keyboard = false;
    _look();
    web.window.visualViewport
      ?..addEventListener('resize', _moved)
      ..addEventListener('scroll', _moved);
    web.window.addEventListener('scroll', _moved);
    // Safari sometimes changes the numbers without sending an event.
    _check ??= Timer.periodic(const Duration(milliseconds: 180), (_) => _look());
  }

  void _stop() {
    _check?.cancel();
    _check = null;
    web.window.visualViewport
      ?..removeEventListener('resize', _moved)
      ..removeEventListener('scroll', _moved);
    web.window.removeEventListener('scroll', _moved);
    final change = _change;
    _change = null;
    _last = null;
    // The field can go away during layout.
    if (change != null) {
      scheduleMicrotask(() {
        if (_change == null) change(null);
      });
    }
  }

  /// Tapped, or written into.
  void _written() {
    if (_change == null || _keyboard && !_away) return;
    _keyboard = true;
    _away = false;
    _last = null;
    _look();
  }

  void _look() {
    if (_change == null) return;
    final view = web.window.visualViewport;
    final page = web.document.documentElement!.clientHeight.toDouble();
    final reported = view != null && view.height < page - 30;
    final top = math.max(view?.pageTop ?? 0.0, math.max(view?.offsetTop ?? 0.0, web.window.scrollY));
    final height = reported ? view.height : page - 590;
    final now = (top, height, reported);
    if (_last == now) return;
    // The hide key can leave the cursor in place. Only a return from a smaller view tells us the keyboard went away.
    if (reported) {
      _away = false;
    } else if (_last?.$3 == true) {
      _away = true;
    }
    _last = now;
    _change!(_away || !reported && !_keyboard ? null : WritingView(top, height));
  }

  /// The question was sent, or another chat was opened.
  void _changed() {
    if (_field.value == widget.text.text) return;
    _field.value = widget.text.text;
    _fit();
  }

  void _follow() {
    final has = web.document.activeElement == _field;
    if (widget.focus.hasFocus && !has) _field.focus(web.FocusOptions(preventScroll: true));
    if (!widget.focus.hasFocus && has) _field.blur();
  }

  bool _hadFocus = false;

  void _laidOut() {
    _fit();
    if (mounted && widget.focus.hasFocus && !_hadFocus) _follow(); // asked for before it was on the page
  }

  /// As high as its text.
  void _fit() {
    if (!mounted || _field.clientWidth == 0) return;
    final down = _field.scrollTop;
    _field.style.height = '0';
    final lines = ((_field.scrollHeight - 2 * _rim) / _line).round();
    _field.style.height = '100%';
    _field.scrollTop = _field.selectionEnd == _field.value.length ? _field.scrollHeight : down;
    if (lines != _lines && lines > 0) setState(() => _lines = lines);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context), hint = c.inputDecorationTheme.hintStyle?.color ?? c.colorScheme.onSurfaceVariant;
    _field
      ..placeholder = widget.hint
      ..setAttribute('aria-label', widget.hint)
      ..style.setProperty('--ink', cssColour(c.colorScheme.onSurface))
      ..style.setProperty('--hint', cssColour(hint))
      ..style.setProperty('--main', cssColour(c.colorScheme.primary))
      // Under an open menu it would take the taps that are meant for that.
      ..style.pointerEvents = ModalRoute.isCurrentOf(context) ?? true ? 'auto' : 'none';
    return OwnField(
      child: TapRegion(
        groupId: EditableText,
        onTapOutside: (_) => widget.focus.unfocus(),
        child: Focus(
          focusNode: widget.focus,
          // To a screen reader the browser tells of its field itself. Flutter would give the cursor to a second one.
          includeSemantics: false,
          // Every key is for the browser's field: the app would take the space bar and the arrows for itself.
          onKeyEvent: (_, _) => KeyEventResult.skipRemainingHandlers,
          child: SizedBox(
            height: _lines.clamp(1, widget.most) * _line + 2 * _rim,
            child: HtmlElementView.fromTagName(
              tagName: 'div',
              onElementCreated: (e) => (e as web.HTMLElement).append(_field),
            ),
          ),
        ),
      ),
    );
  }
}

var _styled = false;

// At least 16 pixels: for smaller letters Safari zooms the page in.
void _addStyle() {
  if (_styled) return;
  _styled = true;
  web.document.head!.append(
    web.HTMLStyleElement()
      ..textContent = '''
.paper-ask { display: block; width: 100%; height: 100%; box-sizing: border-box; margin: 0; padding: 11px 0; border: 0; border-radius: 0; outline: none;
  resize: none; background: transparent; color: var(--ink); caret-color: var(--main); font: 16px/24px Arial, Helvetica, sans-serif;
  letter-spacing: .5px; touch-action: pan-y; overscroll-behavior: contain; scrollbar-width: none; -webkit-appearance: none;
  -webkit-user-select: text; user-select: text }
.paper-ask::placeholder { color: var(--hint); opacity: 1 }''',
  );
}
