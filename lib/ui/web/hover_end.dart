import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The app is not told when a mouse or a pen goes on to the pages, which keep their pointers to themselves, nor when a pen is lifted away
/// from the screen. For it the pointer would stay where it was last seen, and the button there lit. This takes the pointer out of the window.
void hoverEnded(web.PointerEvent e) {
  if (e.pointerType == 'touch' || e.buttons != 0) return;
  web.document
      .querySelector('flutter-view')
      ?.dispatchEvent(
        web.PointerEvent(
          'pointermove',
          web.PointerEventInit(
            pointerId: e.pointerId,
            pointerType: e.pointerType,
            isPrimary: e.isPrimary,
            clientX: -100,
            clientY: -100,
            button: -1,
            buttons: 0,
            bubbles: true,
          ),
        ),
      );
}

/// From the start of the app on: whenever a pointer leaves the web page.
void watchHover() => web.document.documentElement!.addEventListener('pointerleave', hoverEnded.toJS);
