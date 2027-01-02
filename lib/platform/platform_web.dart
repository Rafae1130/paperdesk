import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart' show Color;
import 'package:sqlite3/wasm.dart';
import 'package:web/web.dart' as web;

import 'already_open.dart';
import 'keyboard.dart';

/// What the user's other devices call this one. A browser does not tell the name its owner gave it.
String deviceName() {
  final nav = web.window.navigator, says = nav.userAgent;
  // An iPad says that it is a Mac, but no Mac has a touch screen.
  if (says.contains('iPad') || says.contains('Macintosh') && nav.maxTouchPoints > 1) return 'iPad';
  if (says.contains('iPhone')) return 'iPhone';
  String first(Map<String, String> names, String other) =>
      names.entries.where((e) => says.contains(e.key)).firstOrNull?.value ?? other;
  final browser = first(const {
    'Edg/': 'Edge',
    'Firefox/': 'Firefox',
    'Chrome/': 'Chrome',
    'Safari/': 'Safari',
  }, 'Browser');
  final on = first(const {
    'Windows': 'Windows',
    'Android': 'Android',
    'Macintosh': 'Mac',
    'Linux': 'Linux',
  }, 'a computer');
  return '$browser on $on';
}

/// The library is a database file inside the browser's own storage; there are no folders, so the root is a mere prefix.
Future<({CommonDatabase db, String root})> openLibrary(String? dataDir) async {
  // The browser frees the lock when this tab goes away.
  final locked = Completer<bool>();
  JSPromise<JSAny?> hold(web.Lock? lock) {
    locked.complete(lock != null);
    return (lock == null ? Future<JSAny?>.value() : Completer<JSAny?>().future).toJS;
  }

  web.window.navigator.locks.request('paperdesk', web.LockOptions(ifAvailable: true), hold.toJS);
  if (!await locked.future) throw const AlreadyOpen();
  _followWidth();
  _followPush();
  // Asks the browser not to clear this app's storage when space runs low. It may refuse.
  await web.window.navigator.storage.persist().toDart;
  final sqlite = await WasmSqlite3.loadFromUrl(Uri.parse('sqlite3.wasm'));
  sqlite.registerVirtualFileSystem(await IndexedDbFileSystem.open(dbName: 'paperdesk'), makeDefault: true);
  return (db: sqlite.open('/library.db'), root: '');
}

/// While a text field has the cursor, Flutter takes every new size of the page on an iPad for that of the keyboard. In split view the app
/// would then keep the width it had before. So the field gives the cursor up, and Flutter is told once more.
void _followWidth() {
  final page = web.document.documentElement!;
  var width = page.clientWidth, height = page.clientHeight;
  void changed(web.Event _) {
    final wider = page.clientWidth != width, higher = page.clientHeight != height;
    (width, height) = (page.clientWidth, page.clientHeight);
    if (!wider || higher || !leaveField()) return; // both: the iPad was turned, which Flutter sees
    Timer(const Duration(milliseconds: 300), () {
      (web.window.visualViewport ?? web.window).dispatchEvent(web.Event('resize'));
    });
  }

  web.window.addEventListener('resize', changed.toJS);
}

/// When the keyboard comes, Safari on an iPad pushes the page up to where the text field was, and Flutter moves the field up as well: what
/// was typed was out of sight. So the app goes down by as much as the page was pushed up, until the keyboard is gone. Not for the browser's
/// own fields: askForWords looks after itself, and PasteField does not move, so that the push is right for it.
void _followPush() {
  final view = web.window.visualViewport, page = web.document.documentElement!;
  if (view == null || defaultTargetPlatform != TargetPlatform.iOS) return;
  var follows = false, down = 0.0;
  void look() {
    final field = web.document.activeElement, gone = view.height > page.clientHeight - 30; // the keyboard
    final writes = field?.matches('input, textarea') ?? false;
    // The second one is where Flutter has them for a screen reader.
    final ours = writes && field!.closest('flt-text-editing-host, flt-semantics-host') != null;
    final other = writes && !ours || web.document.querySelector('.paper-write-back:not(.gone)') != null;
    follows = !other && (ours || follows && !gone);
    final to = follows ? view.offsetTop : 0.0;
    if (to != down) {
      down = to;
      // Not by a transform: with a screen reader Flutter reckons with this only.
      (web.document.querySelector('flutter-view') as web.HTMLElement?)?.style.top = '${to}px';
    }
    if (!ours && !other && gone && (view.offsetTop > 0 || web.window.scrollY > 0)) web.window.scrollTo(0.toJS, 0);
  }

  final moved = ((web.Event _) => look()).toJS;
  view
    ..addEventListener('resize', moved)
    ..addEventListener('scroll', moved);
  // In case Safari does not tell when the page has come to rest.
  final field = ((web.Event _) {
    look();
    Timer(const Duration(milliseconds: 600), look);
  }).toJS;
  web.document
    ..addEventListener('focusin', field)
    ..addEventListener('focusout', field);
}

Future<web.Cache> _pdfs() => web.window.caches.open('pdfs').toDart;
JSString _address(String file) => '/$file'.toJS;

Future<bool> fileExists(String file) async => (await (await _pdfs()).match(_address(file)).toDart) != null;

Future<Uint8List> readFile(String file) async {
  final found = await (await _pdfs()).match(_address(file)).toDart;
  if (found == null) throw StateError('This PDF is no longer on this device');
  return (await found.arrayBuffer().toDart).toDart.asUint8List();
}

Future<web.Blob> _blob(String file) async {
  final found = await (await _pdfs()).match(_address(file)).toDart;
  if (found == null) throw StateError('This PDF is no longer on this device');
  return found.blob().toDart;
}

/// Sends the first [size] bytes of [file] and then [tail], without having all of it in memory: a book may have 50 MB, and an iPad ends a
/// page that takes too much.
Future<({int status, String body})> sendJoined(
  Uri to,
  Map<String, String> headers,
  String file,
  int size,
  Uint8List tail,
) async {
  final whole = web.Blob([(await _blob(file)).slice(0, size), tail.toJS].toJS), head = web.Headers();
  headers.forEach((k, v) => head.append(k, v));
  final answer = await web.window.fetch('$to'.toJS, web.RequestInit(method: 'PUT', headers: head, body: whole)).toDart;
  return (status: answer.status, body: (await answer.text().toDart).toDart);
}

Future<void> keepCopy(XFile source, String target) async => _put(target, await source.readAsBytes());

Future<void> _put(String file, Uint8List bytes) async =>
    (await _pdfs()).put(_address(file), web.Response(bytes.toJS)).toDart;

Future<int> fileLength(String file) async => (await _blob(file)).size;

Stream<List<int>> readPart(String file, int from, int to) async* {
  // Only this part is taken into memory: the browser keeps the file on its disk.
  yield (await (await _blob(file)).slice(from, to).arrayBuffer().toDart).toDart.asUint8List();
}

Future<String> fileMd5(String file) async => '${md5.convert(await readFile(file))}';

Future<void> writeFile(String file, Stream<List<int>> bytes) async {
  final all = BytesBuilder(copy: false);
  await bytes.forEach(all.add);
  await _put(file, all.takeBytes());
}

Future<void> moveFile(String from, String to) async {
  final found = await (await _pdfs()).match(_address(from)).toDart;
  if (found == null) throw StateError('This PDF is no longer on this device');
  await (await _pdfs()).put(_address(to), found).toDart; // without taking it into memory
  await deleteFile(from);
}

Future<void> deleteFile(String file) async => (await _pdfs()).delete(_address(file)).toDart;

Future<Uint8List> deflate(Uint8List bytes) async {
  final pack = web.CompressionStream('deflate'), into = pack.writable.getWriter();
  into.write(bytes.toJS).toDart.ignore();
  into.close().toDart.ignore();
  return (await web.Response(pack.readable).arrayBuffer().toDart).toDart.asUint8List();
}

/// Unpacks what zlib has packed. Of something damaged, as much as can be read.
Future<Uint8List> inflate(Uint8List packed) async {
  final out = BytesBuilder(copy: false), unpack = web.DecompressionStream('deflate');
  final into = unpack.writable.getWriter(), from = unpack.readable.getReader() as web.ReadableStreamDefaultReader;
  into.write(packed.toJS).toDart.ignore();
  into.close().toDart.ignore();
  try {
    for (var part = await from.read().toDart; !part.done; part = await from.read().toDart) {
      out.add((part.value! as JSUint8Array).toDart);
    }
  } catch (_) {
    // What came before the damage is there.
  }
  return out.takeBytes();
}

int? _schemeLater;

/// Gives the web page around the app the colour of its upper edge; an iPad draws its status bar to match. Kept for the next start, when the
/// page is there before the app is (see index.html).
void showGround(Color colour, {required bool dark}) {
  final css = '#${(colour.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}', page = web.document;
  page.documentElement?.setAttribute('style', 'background: $css');
  page.body?.style.background = css;
  page.querySelector('meta[name=theme-color]')?.setAttribute('content', css);
  // This makes the browser look at every element again, all words of the pages too, and only what it draws by itself changes by it. So
  // not if it stays, and otherwise after the app has changed.
  if (_schemeLater case final t?) web.window.clearTimeout(t);
  final scheme = page.querySelector('meta[name=color-scheme]'), to = dark ? 'dark' : 'light';
  _schemeLater = scheme == null || scheme.getAttribute('content') == to
      ? null
      : web.window.setTimeout((() => scheme.setAttribute('content', to)).toJS, 700.toJS);
  try {
    web.window.localStorage.setItem('ground', '$css ${dark ? 'dark' : 'light'}');
  } catch (_) {
    // Then the next start begins with the usual colour.
  }
}
