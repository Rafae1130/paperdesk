import 'dart:async';
import 'dart:js_interop';

import 'package:material_ui/material_ui.dart' show EdgeInsets;
import 'package:web/web.dart' as web;

import '../glass/glass_look.dart';
import '../glass/web/glass_element.dart' show asGlass;

/// A message over the pages, as a part of the web page like them (why: see OptionsBar). It looks like the app's own ones.
class PageMessage {
  PageMessage() {
    element
      ..setAttribute('role', 'status') // so that it is read out
      ..className = 'paper-message'
      ..addEventListener('click', ((web.Event _) => hide()).toJS)
      ..style.cssText =
          'position: absolute; z-index: 3; top: 12px; margin: 0 auto; box-sizing: border-box; width: fit-content; '
          'max-width: min(560px, 100% - 28px - var(--beside, 0px)); translate: calc(var(--beside, 0px) / -2); '
          'padding: 13px 22px; font: 500 14.5px/20px Arial, Helvetica, sans-serif; touch-action: none; cursor: default; visibility: hidden; opacity: 0; '
          'transition: opacity 150ms, visibility 150ms';
  }

  final element = web.HTMLDivElement();
  Timer? _over;

  /// [room] is what the device needs for itself at the edges of the screen.
  void look(GlassLook look, EdgeInsets room) {
    asGlass(element, look.menu, radius: 23);
    element.style
      ..left = '${14 + room.left}px'
      ..right = '${14 + room.right}px';
  }

  void show(String text) {
    element
      ..textContent = text
      ..style.visibility = 'visible'
      ..style.opacity = '1';
    _over?.cancel();
    _over = Timer(const Duration(seconds: 4), hide);
  }

  void hide() {
    _over?.cancel();
    element.style
      ..visibility = 'hidden'
      ..opacity = '0';
  }
}
