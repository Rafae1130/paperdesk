import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'new_version.dart';
import 'platform_web.dart' show allStored;

web.ServiceWorkerRegistration? _here;
bool _starts = false;

web.ServiceWorkerContainer get _workers => web.window.navigator.serviceWorker;

/// The browser fetches a new version behind the app that is in use (web/sw.js), which tells how far it is.
void watchForNewVersion() {
  // Not there without https, nor in some private windows.
  if (!(web.window.navigator as JSObject).has('serviceWorker')) return;
  _workers
    ..addEventListener(
      'message',
      ((web.MessageEvent e) {
        final told = e.data;
        if (!told.isA<JSObject>() || !(told as JSObject).has('part') || !_updates) return;
        if (newVersion.value?.ready ?? false) return;
        final part = (told['part']! as JSNumber).toDartDouble, size = (told['size']! as JSNumber).toDartInt;
        newVersion.value = (part: part.clamp(0, 1), size: size, ready: false);
      }).toJS,
    )
    ..startMessages();
  unawaited(_follow());
}

/// Otherwise it is the first version on this device that is being kept, which is nothing new.
bool get _updates => _workers.controller != null;

Future<void> _follow() async {
  final here = _here = await _workers.ready.toDart;
  void look([web.Event? _]) {
    if (_starts) return;
    if (!_updates) return;
    final now = newVersion.value;
    if (here.waiting != null) {
      newVersion.value = (part: 1, size: now?.size ?? 0, ready: true);
    } else if (here.installing case final coming?) {
      newVersion.value ??= (part: 0, size: 0, ready: false);
      coming.onstatechange = look.toJS;
    } else {
      newVersion.value = null; // it could not be fetched, and will be tried again
    }
  }

  here.addEventListener('updatefound', look.toJS);
  look();
  // An app that is never closed would not hear of it: the browser itself asks only when the page is loaded.
  Timer.periodic(const Duration(minutes: 10), (_) => askForNewVersion());
}

/// Costs one small request.
void askForNewVersion() {
  if (newVersion.value != null) return;
  _here?.update().toDart.then((_) {}, onError: (_) {}).ignore(); // without a connection
}

/// Goes on with the new version, as if the app were closed and opened again.
Future<void> startNewVersion() async {
  if (_starts) return;
  _starts = true;
  await allStored();
  void again([web.Event? _]) => web.window.location.reload();
  _workers.addEventListener('controllerchange', again.toJS);
  final waits = _here?.waiting;
  if (waits == null) return again();
  waits.postMessage('start'.toJS);
  Timer(const Duration(seconds: 6), again);
}
