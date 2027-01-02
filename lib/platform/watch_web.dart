import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'platform_web.dart' show deviceName;

/// "iPad", or the browser and the system.
String system() => deviceName();

const _mark = 'paperdesk-in-use';

/// There as long as the app is in use. Not in the library: each change of that is stored as a whole.
String? readMark() => web.window.localStorage.getItem(_mark);

bool _watched = false;

void setMark(String? mark) {
  if (!_watched) {
    _watched = true;
    // Loaded anew, as for a new version.
    web.window.addEventListener('pagehide', ((web.Event _) => web.window.localStorage.removeItem(_mark)).toJS);
  }
  try {
    mark == null ? web.window.localStorage.removeItem(_mark) : web.window.localStorage.setItem(_mark, mark);
  } catch (_) {
    // No room, or not allowed: it is only for the log.
  }
}

/// Tells how long each picture took to come after the one before, once what it gives back is called.
VoidCallback pictures(void Function(List<double> ms) tell) {
  final all = <double>[];
  var goes = true, last = 0.0;
  late final JSFunction next;
  next = ((double now) {
    if (last > 0) all.add(now - last);
    last = now;
    if (goes) {
      web.window.requestAnimationFrame(next);
    } else if (web.document.visibilityState == 'visible') {
      tell(all);
    }
  }).toJS;
  web.window.requestAnimationFrame(next);
  return () => goes = false;
}

/// Errors that nothing in the app has caught, its own and those of the browser.
void watchErrors(void Function(String type, String text, String? trace) tell) {
  void told(JSAny? error, String text) {
    final e = error.isA<JSObject>() ? error! as JSObject : null;
    String? part(String name) {
      final v = e?.getProperty(name.toJS);
      return v.isA<JSString>() ? (v! as JSString).toDart : null;
    }

    final name = part('name') ?? '';
    tell(name, '$name: ${part('message') ?? text}', part('stack'));
  }

  web.window
    ..addEventListener(
      'error',
      ((web.Event e) {
        if (e.isA<web.ErrorEvent>()) told((e as web.ErrorEvent).error, e.message);
      }).toJS,
    )
    ..addEventListener(
      'unhandledrejection',
      ((web.Event e) => told((e as JSObject).getProperty('reason'.toJS), '')).toJS,
    );
}
