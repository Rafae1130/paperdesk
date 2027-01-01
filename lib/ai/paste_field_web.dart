import 'dart:js_interop';

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

class PasteField extends StatefulWidget {
  const PasteField({super.key, required this.onText});

  /// What stands in the field. True if it was taken: then the field is emptied.
  final bool Function(String text) onText;

  @override
  State<PasteField> createState() => _PasteFieldState();
}

class _PasteFieldState extends State<PasteField> {
  final _field = web.HTMLTextAreaElement();

  @override
  void initState() {
    super.initState();
    _field
      ..className = 'paper-paste'
      ..placeholder = 'Paste the address here'
      ..autocomplete = 'off'
      ..spellcheck = false
      ..setAttribute('autocapitalize', 'off')
      ..style.cssText =
          'width: 100%; height: 100%; box-sizing: border-box; resize: none; padding: 10px; border-radius: 8px; outline: none; '
          'font: 16px/20px Arial, Helvetica, sans-serif; touch-action: auto; -webkit-user-select: text; user-select: text';
    _field.addEventListener(
      'input',
      ((web.Event _) {
        if (widget.onText(_field.value)) _field.value = '';
      }).toJS,
    );
    // The app must not take the keys and the touches that are meant for the field.
    for (final e in [
      'keydown',
      'keyup',
      'pointerdown',
      'pointerup',
      'pointermove',
      'touchstart',
      'touchmove',
      'touchend',
      'contextmenu',
    ]) {
      _field.addEventListener(e, ((web.Event e) => e.stopPropagation()).toJS);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    String css(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    _field.style
      ..background = css(c.surface)
      ..color = css(c.onSurface)
      ..border = '1px solid ${css(c.outline)}';
    return SizedBox(
      height: 84,
      child: HtmlElementView.fromTagName(
        tagName: 'div',
        onElementCreated: (e) => (e as web.HTMLElement).append(_field),
      ),
    );
  }
}
