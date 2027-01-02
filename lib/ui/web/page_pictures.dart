import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:pdfrx/pdfrx.dart';
// The library's own way to hand over a picture that its worker has finished, without a copy on this program's thread.
// ignore: implementation_imports
import 'package:pdfrx/src/wasm/pdfrx_wasm.dart' show PdfImageWeb;
import 'package:web/web.dart' as web;

import '../../core/timings.dart';
import '../page_colours.dart';
import 'page_stack.dart';

/// A finished picture of a page or a part of it.
class _Picture {
  _Picture(this.canvas, this.part);
  final web.HTMLCanvasElement canvas;

  /// Of the page, each side from 0 to 1. It stays right when the page is zoomed.
  final Rect part;

  int get bytes => canvas.width * canvas.height * 4;

  void drop() {
    canvas.remove();
    // Safari frees the memory of a picture that is no longer used only much later, unless it is made empty.
    canvas
      ..width = 0
      ..height = 0;
  }
}

/// A page's size in the screen's pixels, and its division into parts that are drawn one by one.
class _Grid {
  _Grid(this.width, this.height) : columns = (width / _widest).ceil(), rows = (height / _highest).ceil();

  static const _widest = 2600, _highest = 1100;
  final int width, height, columns, rows;

  int get partWidth => (width / columns).ceil();
  int get partHeight => (height / rows).ceil();

  bool same(_Grid? o) => o != null && o.width == width && o.height == height;

  ({int x, int y, int w, int h}) part(int i) {
    final x = i % columns * partWidth, y = i ~/ columns * partHeight;
    // Two pixels over the next part, or a hairline would show between them at some sizes.
    return (x: x, y: y, w: math.min(partWidth + 2, width - x), h: math.min(partHeight + 2, height - y));
  }

  Rect share(int i) {
    final p = part(i);
    return Rect.fromLTWH(p.x / width, p.y / height, p.w / width, p.h / height);
  }
}

/// The pictures of one page: a small one of all of it, which is quickly made, and sharp ones of the parts near the screen.
class SheetPictures {
  SheetPictures(this.sheet) {
    // Touches belong to the page: a picture can be replaced while a finger is on it, and then nobody would hear that it is lifted.
    element.style.cssText = 'position: absolute; inset: 0; pointer-events: none';
  }

  final Sheet sheet;
  final element = web.HTMLDivElement();

  _Picture? _small;
  _Grid? _grid;
  final _sharp = <int, _Picture>{};

  /// From before the last zoom, shown until the new ones are there.
  final _old = <_Picture>[];

  /// [_old] are in the colours of another theme: new ones come below them, and show when they cover what is on the screen.
  bool _wrong = false;

  /// In the colours that the pages will have next, and not shown yet; -1 is the small one.
  final _next = <int, _Picture>{};

  /// Parts that could not be drawn; -1 is the small picture.
  final _failed = <int>{};
  final _running = <int>{};

  bool get blank => _small == null && _sharp.isEmpty && _old.isEmpty;
  int get bytes => [?_small, ..._sharp.values, ..._old, ..._next.values].fold(0, (n, p) => n + p.bytes);

  void drop() {
    for (final p in [?_small, ..._sharp.values]) {
      p.drop();
    }
    _small = null;
    _sharp.clear();
    _dropOld();
    _dropNext();
  }

  void _dropOld() {
    for (final p in _old) {
      p.drop();
    }
    _old.clear();
    _wrong = false;
  }

  void _dropNext() {
    for (final p in _next.values) {
      p.drop();
    }
    _next.clear();
  }

  /// The pages have the next colours from now on. What is not drawn in them yet stays as it is if it is [seen], until it is.
  void turn({required Rect? seen, required double dpr}) {
    final was = [?_small, ..._sharp.values], next = {..._next};
    final ready = seen == null || _grid != null && _nextIn(seen);
    _small = null;
    _sharp.clear();
    _next.clear();
    if (ready) {
      _dropOld();
    } else {
      was.forEach(_stretch);
      _old.addAll(was);
      _wrong = _old.isNotEmpty;
    }
    next.forEach((part, p) => _put(part, p, dpr));
    if (!ready) return;
    for (final p in was) {
      p.drop();
    }
  }

  void _setGrid(_Grid g) {
    if (g.same(_grid)) return;
    _grid = g;
    // One set is enough until the new ones are there, however often the page is zoomed meanwhile.
    if (_old.isEmpty) {
      _sharp.values.forEach(_stretch);
      _old.addAll(_sharp.values);
    } else {
      for (final p in _sharp.values) {
        p.drop();
      }
    }
    _sharp.clear();
    _failed.clear();
    _dropNext();
  }

  static const _smallWidth = 640;
  bool get _smallIsSharp => _grid!.width <= _smallWidth;

  /// The parts of this page within [area], which is in the browser's pixels on the pages' area.
  Iterable<int> _partsIn(Rect area) sync* {
    final g = _grid!, r = sheet.place, on = area.intersect(r);
    if (on.width <= 0 || on.height <= 0) return;
    int step(double v, double size, int part, int most) => (v * size / part).floor().clamp(0, most - 1);
    final x0 = step((on.left - r.left) / r.width, g.width.toDouble(), g.partWidth, g.columns);
    final x1 = step((on.right - r.left) / r.width - 1e-6, g.width.toDouble(), g.partWidth, g.columns);
    final y0 = step((on.top - r.top) / r.height, g.height.toDouble(), g.partHeight, g.rows);
    final y1 = step((on.bottom - r.top) / r.height - 1e-6, g.height.toDouble(), g.partHeight, g.rows);
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        yield y * g.columns + x;
      }
    }
  }

  bool _open(int part) => !_failed.contains(part) && !_running.contains(part);

  /// The next part to draw within [area], or null.
  int? _wanted(Rect area) =>
      _smallIsSharp ? null : _partsIn(area).where((i) => !_sharp.containsKey(i) && _open(i)).firstOrNull;

  bool get _needsSmall => _small == null && _open(-1);

  /// Whether [area] shows this page as sharp as the screen.
  bool sharpIn(Rect area) => _smallIsSharp
      ? _small != null || _failed.contains(-1)
      : _partsIn(area).every((i) => _sharp.containsKey(i) || _failed.contains(i));

  /// What is still to be drawn of [area] in the next colours.
  int? _missing(Rect area) =>
      (_smallIsSharp ? const [-1] : _partsIn(area)).where((i) => !_next.containsKey(i) && _open(i)).firstOrNull;

  bool _nextIn(Rect area) =>
      (_smallIsSharp ? const [-1] : _partsIn(area)).every((i) => _next.containsKey(i) || _failed.contains(i));

  /// Shows a picture in the place of the one that was there.
  void _put(int part, _Picture p, double dpr) {
    if (part < 0) {
      _putSmall(p);
      _small?.drop();
      _small = p;
    } else {
      _putSharp(p, _grid!.part(part), dpr);
      _sharp[part] = p;
    }
  }

  /// Makes a picture grow with the page.
  void _stretch(_Picture p) => p.canvas.style.cssText =
      'position: absolute; left: ${p.part.left * 100}%; top: ${p.part.top * 100}%; '
      'width: ${p.part.width * 100}%; height: ${p.part.height * 100}%';

  void _putSmall(_Picture p) {
    _stretch(p);
    element.prepend(p.canvas);
  }

  /// Pixel on pixel.
  void _putSharp(_Picture p, ({int x, int y, int w, int h}) at, double dpr) {
    p.canvas.style.cssText =
        'position: absolute; left: ${at.x / dpr}px; top: ${at.y / dpr}px; width: ${at.w / dpr}px; height: ${at.h / dpr}px';
    if (!_wrong) {
      element.append(p.canvas);
    } else if (_small case final s?) {
      s.canvas.after(p.canvas);
    } else {
      element.prepend(p.canvas);
    }
  }
}

/// Has the pictures drawn, by the library's worker and so apart from this program, the most urgent first.
class Pictures {
  Pictures(this.stack);
  final PageStack stack;

  int _running = 0;
  bool _drawnOnce = false;

  /// Sharp pictures, all pages together. An iPad allows a web page a few hundred MB of pictures.
  static const _mostBytes = 150 << 20;

  /// A mark that a picture for the screen is wanted, not pixels to work with; see `PdfPageRenderForDisplay` in the library.
  static const _forDisplay = 0x40000000;

  /// How far ahead pages are drawn sharply, in screens.
  Rect _around(double before, double after) {
    final w = stack.window;
    return Rect.fromLTRB(w.left - 40, w.top - before * w.height, w.right + 40, w.bottom + after * w.height);
  }

  void go() {
    if (!stack.ready || stack.zooming) return;
    for (final s in stack.sheets.values) {
      s.pictures._setGrid(
        _Grid(math.max(1, (s.place.width * stack.dpr).round()), math.max(1, (s.place.height * stack.dpr).round())),
      );
    }
    _tidy();
    while (_running < 2) {
      final next = _next();
      if (next == null) break;
      _draw(next.$1, next.$2).ignore();
    }
    if (_soon != null && _seen.every((s) => s.pictures._nextIn(stack.window))) _tell();
    if (!_drawnOnce && stack.sheets.isNotEmpty) {
      if (_seen.every((s) => !s.pictures.blank || s.pictures._failed.contains(-1))) {
        _drawnOnce = true;
        stack.onDrawn();
      }
    }
  }

  Iterable<Sheet> get _seen {
    final now = stack.window;
    return stack.sheets.values.where((s) => s.place.overlaps(now));
  }

  /// The colours that the pages will have next.
  PageColours? _soon;
  Completer<void>? _waits;
  Timer? _longest;

  /// Draws what is on the screen in other colours, while it still shows as it is, so that the change itself takes no time. Ends when that
  /// is done, or after a while: a page can take long. Null: they will not come.
  Future<void> ahead(PageColours? c) {
    if (c != null && c == _soon) return _waits!.future;
    _forget();
    if (c == null || c == stack.colours || !stack.ready || stack.closed) return Future.value();
    _soon = c;
    _waits = Completer();
    _longest = Timer(const Duration(milliseconds: 600), _tell);
    go();
    return _waits!.future;
  }

  /// Looks at how the pages on the screen get dark: for the first dark theme that would take as long as drawing them.
  void learn() {
    for (final s in _seen) {
      stack.darkening(s.page).ignore();
    }
  }

  void _tell() {
    _longest?.cancel();
    if (!(_waits?.isCompleted ?? true)) _waits!.complete();
  }

  void _forget() {
    if (_soon == null) return;
    _tell();
    _soon = null;
    for (final s in stack.sheets.values) {
      s.pictures._dropNext();
    }
  }

  /// The pages have the colours [c] from now on; [now] is what is on the screen.
  void turn(PageColours c, Rect now) {
    if (c != _soon) _forget();
    for (final s in stack.sheets.values) {
      s.pictures.turn(seen: s.place.overlaps(now) ? now : null, dpr: stack.dpr);
    }
    _soon = null;
    _tell();
  }

  (Sheet, int)? _next() {
    final near = stack.byDistance(), now = stack.window;
    if (_soon != null) {
      for (final s in _seen) {
        if (s.pictures._missing(now) case final part?) return (s, part);
      }
      return null;
    }
    for (final s in near) {
      if (s.pictures.blank && s.pictures._needsSmall && s.place.overlaps(now)) return (s, -1);
    }
    // Flying by, a small picture has to do.
    final fast = stack.speed.abs() > 3;
    final down = stack.speed >= 0;
    if (!fast) {
      for (final area in [now, _around(down ? 0.4 : 1, down ? 1 : 0.4)]) {
        for (final s in near) {
          if (s.pictures._wanted(area) case final part?) return (s, part);
        }
      }
    }
    for (final s in near) {
      if (s.pictures._needsSmall) return (s, -1);
    }
    return null;
  }

  Future<void> _draw(Sheet s, int part) async {
    final own = s.pictures, g = own._grid!;
    _running++;
    own._running.add(part);
    try {
      final small = part < 0;
      final w = small ? math.min(SheetPictures._smallWidth, g.width) : g.width;
      final h = small ? math.max(1, (g.height * w / g.width).round()) : g.height;
      final p = small ? (x: 0, y: 0, w: w, h: h) : g.part(part);
      final colours = _soon ?? stack.colours, darkening = colours.dark ? await stack.darkening(s.page) : Darkening.none;
      Future<PdfImage?> render() => s.page.render(
        x: p.x,
        y: p.y,
        width: p.w,
        height: p.h,
        fullWidth: w.toDouble(),
        fullHeight: h.toDouble(),
        backgroundColor: darkening == Darkening.none ? 0xffffffff : colours.paper.toARGB32(),
        flags: switch (darkening) {
          Darkening.none => _forDisplay,
          Darkening.recolour => _forDisplay | PdfPageRenderFlags.darkMode,
          Darkening.turn => _forDisplay | PdfPageRenderFlags.darkMode | PdfPageRenderFlags.invertColors,
        },
        priority: small ? PdfPageRenderPriority.normal : PdfPageRenderPriority.high,
      );
      final image = await (colours.dark ? colours.curve.run(render) : render());
      if (image == null) {
        own._failed.add(part);
        return;
      }
      try {
        // Meanwhile the page may have gone, or have another size.
        if (stack.sheets[s.number] != s || (!small && own._grid != g)) return;
        final ahead = colours != stack.colours;
        if (ahead && colours != _soon) return; // drawn for another theme
        Timings.busy('putting up a picture', () {
          final picture = _Picture(_canvas(image, colours), small ? const Rect.fromLTWH(0, 0, 1, 1) : g.share(part));
          if (ahead) {
            own._next[part] = picture;
            return;
          }
          own._put(part, picture, stack.dpr);
          if (own._old.isNotEmpty && own.sharpIn(stack.window)) own._dropOld();
        });
      } finally {
        image.dispose();
      }
    } catch (_) {
      own._failed.add(part); // the rest of the paper can still be read
    } finally {
      _running--;
      own._running.remove(part);
      if (!stack.closed) go();
    }
  }

  /// Gives a picture a tinted theme's colours: evenly from its ink to its paper.
  static void _tint(web.HTMLCanvasElement canvas, PageColours c) {
    String css(double r, double g, double b) => 'rgb(${(r * 255).round()}, ${(g * 255).round()}, ${(b * 255).round()})';
    final pen = canvas.getContext('2d') as web.CanvasRenderingContext2D, ink = c.ink, paper = c.paper;
    for (final (how, colour) in [
      ('multiply', css(paper.r - ink.r, paper.g - ink.g, paper.b - ink.b)),
      ('lighter', css(ink.r, ink.g, ink.b)),
    ]) {
      pen
        ..globalCompositeOperation = how
        ..fillStyle = colour.toJS
        ..fillRect(0, 0, canvas.width, canvas.height);
    }
  }

  static web.HTMLCanvasElement _canvas(PdfImage image, PageColours colours) {
    final tint = !colours.dark && !colours.isNatural;
    final canvas = web.HTMLCanvasElement()
      ..width = image.width
      ..height = image.height;
    final done = image is PdfImageWeb ? image.takeImageBitmap() : null;
    if (done != null && tint) {
      (canvas.getContext('2d') as web.CanvasRenderingContext2D).drawImage(done, 0, 0);
      done.close();
      _tint(canvas, colours);
      return canvas;
    }
    if (done != null) {
      (canvas.getContext('bitmaprenderer') as web.ImageBitmapRenderingContext).transferFromImageBitmap(done);
      return canvas;
    }
    // A browser that cannot make pictures in a worker gets the pixels, blue first.
    final from = image.pixels, to = Uint8ClampedList(from.length);
    for (var i = 0; i + 3 < from.length; i += 4) {
      to[i] = from[i + 2];
      to[i + 1] = from[i + 1];
      to[i + 2] = from[i];
      to[i + 3] = 255;
    }
    (canvas.getContext('2d') as web.CanvasRenderingContext2D).putImageData(
      web.ImageData(to.toJS, image.width, image.height.toJS),
      0,
      0,
    );
    if (tint) _tint(canvas, colours);
    return canvas;
  }

  /// Lets go of sharp pictures that are far away, or too many.
  void _tidy() {
    final keep = _around(2, 2);
    for (final s in stack.sheets.values) {
      final own = s.pictures;
      if (own._sharp.isNotEmpty) {
        final near = own._partsIn(keep).toSet();
        own._sharp.removeWhere((i, p) {
          if (near.contains(i)) return false;
          p.drop();
          return true;
        });
      }
      if (own._old.isNotEmpty && !s.place.overlaps(keep)) own._dropOld();
    }
    var all = stack.sheets.values.fold(0, (n, s) => n + s.pictures.bytes);
    for (final s in stack.byDistance().reversed) {
      if (all <= _mostBytes || s.place.overlaps(stack.window)) break;
      final own = s.pictures;
      for (final p in own._sharp.values) {
        all -= p.bytes;
        p.drop();
      }
      own._sharp.clear();
    }
  }

  /// Of what is on the screen: whether a page is still blank, and whether all is sharp.
  ({bool blank, bool sharp}) state() {
    final now = stack.window;
    final seen = stack.sheets.values.where((s) => s.place.overlaps(now) && s.pictures._grid != null).toList();
    return (blank: seen.any((s) => s.pictures.blank), sharp: seen.every((s) => s.pictures.sharpIn(now)));
  }
}
