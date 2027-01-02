import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:pdfrx/pdfrx.dart';
import 'package:web/web.dart' as web;

import '../../core/problem_log.dart';
import '../../core/timings.dart';
import '../page_map.dart';
import '../reader_controller.dart';
import 'marks_view.dart';
import 'page_pictures.dart';
import 'page_places.dart';
import '../glass/genie.dart';
import '../glass/web/glass_element.dart' show cssColour, cssMatrix;
import '../page_colours.dart';
import 'words_view.dart';

/// Puts work in small portions between the pictures of the screen.
void soon(void Function() work, [int ms = 0]) => web.window.setTimeout(work.toJS, ms.toJS);

/// After the next picture of the screen is out.
void afterPicture(void Function() work) => web.window.requestAnimationFrame(((JSNumber _) => soon(work)).toJS);

/// One page near the screen, as an element of the web page.
class Sheet {
  Sheet(this.page, PageColours colours) : marks = MarksView(PageMap.points(page), colours) {
    element
      ..setAttribute('data-page', '$number') // for the tests
      ..style.cssText =
          'position: absolute; background: ${cssColour(colours.paper)}; overflow: hidden; contain: strict';
    pictures = SheetPictures(this);
    element
      ..append(pictures.element)
      ..append(marks.element);
  }

  final PdfPage page;
  int get number => page.pageNumber;
  final element = web.HTMLDivElement();
  late final SheetPictures pictures;
  final MarksView marks;
  WordsView? words;
  bool marksDone = false;

  /// On the pages' area, in the browser's pixels.
  Rect place = Rect.zero;
}

/// The pages of a paper below each other, in an area that the browser scrolls. The browser does that apart from this program:
/// the pages keep moving under a finger, and glide on, whatever the program is busy with. All it has to do in time is to put up
/// the pages that come near.
class PageStack {
  PageStack({required this.pages, required this.reader, required this.onPage, required this.onDrawn}) {
    root
      ..className = 'paper-pages'
      ..tabIndex =
          -1 // so that a click here does not take the keyboard from the app
      ..style.cssText =
          'position: relative; width: 100%; height: 100%; overflow: hidden; outline: none; opacity: 0; '
          'transition: opacity 120ms; -webkit-user-select: none; user-select: none';
    // The browser moves the pages for one finger or two; zooming is done here.
    scroller.style.cssText = 'position: absolute; inset: 0; overflow: auto; touch-action: pan-x pan-y; overscroll-behavior: contain; outline: none';
    content.style.cssText = 'position: relative; transform-origin: 0 0';
    scroller.append(content);
    root
      ..append(scroller)
      ..append(ink.element);
    frame
      ..style.cssText = 'position: relative; width: 100%; height: 100%; overflow: auto; touch-action: pan-x pan-y; overscroll-behavior: contain'
      ..append(root)
      ..append(_cover);
    _cover.style.cssText = 'position: absolute; inset: 0; z-index: 4; touch-action: none; display: none';
    pictures = Pictures(this);
    scroller.addEventListener(
      'scroll',
      ((web.Event _) => _scrolled()).toJS,
      web.AddEventListenerOptions(passive: true),
    );
    _watch = web.ResizeObserver(((JSAny _, JSAny _) => _resized()).toJS)..observe(root);
  }

  /// Pages that exist before and after those on the screen. Only the nearest are drawn sharply.
  static const _ahead = 10;

  final List<PdfPage> pages;
  final ReaderController reader;
  final void Function(int page) onPage;
  final void Function() onDrawn;

  /// Around it all. The web page that the app is in forbids the browser every gesture, and in Edge that holds for all that lies in it
  /// up to the next area that can scroll: so at the beginning of each swipe it asked the program whether it may move the pages, and
  /// waited for the answer. This frame never scrolls, but counts as such an area, and allows it once and for all.
  final frame = web.HTMLDivElement();

  /// In front of the pages while the app shows something over them, such as a menu: then touches are for the app. If the pages themselves
  /// were told to take none, the browser would look at each of their words again, which took Safari half a second after some reading.
  final _cover = web.HTMLDivElement();
  bool _covered = false;
  bool get covered => _covered;
  set covered(bool on) {
    if (on == _covered) return;
    _covered = on;
    _cover.style.display = on ? 'block' : 'none';
  }

  final root = web.HTMLDivElement(), scroller = web.HTMLDivElement(), content = web.HTMLDivElement();
  final ink = LiveInk();
  late final Pictures pictures;
  late final web.ResizeObserver _watch;

  /// Where the pages lie, at the size they have now.
  late final _places = PagePlaces([for (final p in pages) Size(p.width, p.height)]);

  /// The browser's pixels per point, and the screen's pixels per pixel of the browser.
  double get scale => _places.scale;
  double get dpr => _places.dpr;
  Size get view => _places.view;

  final sheets = <int, Sheet>{};

  PageColours get colours => _colours;
  PageColours _colours = PageColours.natural;

  /// If these are other ones, what is on the screen changes at once, as far as it was drawn with [Pictures.ahead], and the rest is drawn anew.
  set colours(PageColours c) {
    if (c == _colours) return;
    final now = ready
        ? window
        : Rect.zero; // asked first, before anything changes: then the browser need not work out the page for it
    _colours = c;
    pictures.turn(c, now);
    for (final s in sheets.values) {
      s.element.style.background = cssColour(c.paper);
      if (s.place.overlaps(now)) {
        s.marks.recolour(c);
      } else {
        s.marks.colours = c;
        s.marksDone = false;
      }
    }
    if (ready) soon(look);
  }

  /// Looked at only once a dark theme needs it.
  Future<Darkening> darkening(PdfPage page) =>
      _darkenings[page.pageNumber] ??= Darkening.of(page).onError<Object>((_, _) => Darkening.recolour);
  final _darkenings = <int, Future<Darkening>>{};

  bool get ready => scale > 0;
  bool _closed = false;
  bool get closed => _closed;

  double get left => scroller.scrollLeft;
  double get top => scroller.scrollTop;

  /// What of the pages' area is on the screen.
  Rect get window => Rect.fromLTWH(left, top, view.width, view.height);

  void close() {
    _closed = true;
    _closing?.cancel();
    _watch.disconnect();
    if (!_flying) _empty();
  }

  void _empty() {
    for (final s in sheets.values) {
      s.pictures.drop();
    }
    sheets.clear();
    root.textContent = '';
  }

  bool _flying = false;

  /// The paper is being closed: takes the pages out of the app, where they stay as they are on the screen, and lets the browser draw them
  /// into the place that [to] tells once the library is there again. So the app, which has enough to do with that, need not draw the way.
  void fly(Rect Function() to) {
    _flying = true;
    final r = frame.getBoundingClientRect(), x = left, y = top;
    for (var e = root.firstElementChild; e != null; e = e.nextElementSibling) {
      if (e != scroller) (e as web.HTMLElement).style.display = 'none';
    }
    frame.style.cssText =
        'position: fixed; left: ${r.left}px; top: ${r.top}px; width: ${r.width}px; height: ${r.height}px; z-index: 9; overflow: hidden; '
        'pointer-events: none; transform-origin: 0 0; border-radius: 16px; will-change: transform';
    web.document.body!.append(frame);
    // An element that is moved begins at its top again.
    scroller
      ..scrollLeft = x
      ..scrollTop = y;
    final there = Rect.fromLTWH(r.left, r.top, r.width, r.height), frames = WidgetsBinding.instance;
    void land() {
      if (!_flying) return;
      _flying = false;
      frame.remove();
      _empty();
    }

    frames.endOfFrame.then((_) => frames.endOfFrame).then((_) {
      final goal = to(), steps = genieTime.inMilliseconds * 60 ~/ 1000;
      final way = [
        for (var i = 0; i <= steps; i++)
          {'transform': cssMatrix(genie(there, goal, i / steps), there.topLeft), 'opacity': genieShown(i / steps)},
      ];
      frame
          .animate(
            way.jsify()! as JSObject,
            web.KeyframeAnimationOptions(duration: genieTime.inMilliseconds.toJS, easing: 'linear', fill: 'forwards'),
          )
          .onfinish = ((
        web.Event _,
      ) => land()).toJS;
      Timer(genieTime + const Duration(milliseconds: 300), land); // should the browser not tell
    });
  }

  // Size and zoom

  int? _begin;

  /// Where to start. The pages show up once the size of the screen is known.
  void begin(int page) {
    _begin = page;
    _resized();
  }

  void _resized() {
    if (_closed) return;
    final size = Size(root.clientWidth.toDouble(), root.clientHeight.toDouble()), d = web.window.devicePixelRatio;
    if (size.isEmpty || (size == view && d == dpr)) return;
    final first = !ready, fitted = first || (scale - _places.fit).abs() < 0.001;
    final keep = first ? 0.0 : (top - _places.room().dy) / scale;
    _places
      ..view = size
      ..dpr = d;
    ink.size(size.width, size.height, d);
    _lay(fitted ? _places.fit : scale.clamp(_places.least, PagePlaces.mostScale));
    if (first) {
      goTo(_begin ?? 1);
    } else {
      scroller.scrollTop = keep * scale + _places.room().dy;
    }
    onLaid?.call();
    look();
  }

  /// Told when the pages have another size, or the screen has.
  void Function()? onLaid;

  /// How high all of the pages are, on the screen.
  double get height => _places.area.height;

  double get beside => _places.beside;
  Timer? _closing;
  double _leaving = 0;

  /// Gives room to push the pages out from under a panel that is [width] wide.
  void leaveBeside(double width, {required bool atOnce}) {
    if (_closed || width == (_closing == null ? beside : _leaving)) return;
    _leaving = width;
    _closing?.cancel();
    _closing = null;
    void now() {
      _closing = null;
      _places.beside = width;
      if (ready && _zoom == null) _lay(scale);
    }

    // What was pushed aside first goes back, instead of jumping.
    final most = ready ? _places.area.width - beside + width - view.width : 0.0;
    if (atOnce || width >= beside || left <= most) return now();
    sentAt = Timings.now;
    scroller.scrollTo(web.ScrollToOptions(left: most, top: top, behavior: 'smooth'));
    _closing = Timer(const Duration(milliseconds: 500), now);
  }

  /// Scrolls to the side if what is between [from] and [to] on a page, in points, is under the panel.
  void uncover(int number, double from, double to) {
    if (!ready || beside == 0) return;
    final page = _places.place(number - 1), x = _places.across(left, page.left + from * scale, page.left + to * scale);
    if (x != left) scroller.scrollTo(web.ScrollToOptions(left: x, top: top, behavior: 'smooth'));
  }

  void _lay(double to) {
    _places.scale = to;
    final area = _places.area;
    content.style
      ..width = '${area.width}px'
      ..height = '${area.height}px';
    sheets.values.forEach(_put);
  }

  void _put(Sheet s) {
    final r = s.place = _places.place(s.number - 1);
    s.element.style
      ..left = '${r.left}px'
      ..top = '${r.top}px'
      ..width = '${r.width}px'
      ..height = '${r.height}px';
    s.words?.scale = r.width / s.page.width;
  }

  ZoomStart? _zoom;
  bool get zooming => _zoom != null;
  ({double scale, Offset scroll})? _zoomed;

  /// Told when pages have another size, so that what is drawn in pixels follows.
  void Function()? onZoomed;

  /// Told at every step of a zoom.
  void Function()? onZooming;

  /// Begins to zoom around a point of the pages' area on the screen.
  void zoomFrom(Offset at) {
    endZoom();
    _zoom = _places.zoomFrom(at, Offset(left, top));
    content.style.willChange = 'transform';
  }

  /// [by] times the size at the beginning, and the point that was held then is now [at]. Only stretches what is there.
  void zoomTo(double by, Offset at) {
    final z = _zoom;
    if (z == null) return;
    final (:scale, :scroll, :stretch, :shift) = _places.zoomTo(z, by, at);
    _zoomed = (scale: scale, scroll: scroll);
    content.style.transform = 'translate(${shift.dx}px, ${shift.dy}px) scale($stretch)';
    onZooming?.call();
    _near(scroll.dy / scale, (scroll.dy + view.height) / scale);
  }

  void endZoom() {
    final z = _zoomed;
    _zoom = null;
    _zoomed = null;
    content.style
      ..transform = ''
      ..willChange = '';
    if (z == null) return;
    _lay(z.scale);
    scroller
      ..scrollLeft = z.scroll.dx
      ..scrollTop = z.scroll.dy;
    onZoomed?.call();
    onLaid?.call();
    look();
  }

  Timer? _wheelRest;

  /// For the wheel and the keyboard.
  void zoomBy(double factor, Offset at) {
    if (_zoom == null || _wheelRest == null) zoomFrom(at);
    final now = _zoomed?.scale ?? scale;
    zoomTo(now * factor / _zoom!.scale, at);
    _wheelRest?.cancel();
    _wheelRest = Timer(const Duration(milliseconds: 150), () {
      _wheelRest = null;
      endZoom();
    });
  }

  // Scrolling

  bool _held = false;

  /// Keeps the pages where they are, whatever a finger or a glide would do with them.
  void hold() {
    if (_held) return;
    _held = true;
    scroller.style.overflow = 'hidden';
  }

  void release() {
    if (!_held) return;
    _held = false;
    scroller.style.overflow = 'auto';
  }

  double _lastTop = 0, _lastAt = -1e9, _speed = 0; // long ago: the clock may only just have begun
  Timer? _rest;
  void Function(double now)? onScrolled;

  /// The pages moved within the last moments, by a finger or on their own.
  bool get moving => Timings.now - _lastAt < 120;

  /// Pixels per millisecond, down is positive.
  double get speed => moving ? _speed : 0;

  void _scrolled() {
    if (_closed || _zoom != null) return;
    final now = Timings.now, passed = now - _lastAt;
    if (passed > 0) _speed = passed < 200 ? (top - _lastTop) / passed : 0;
    _lastTop = top;
    _lastAt = now;
    problems.doing(Doing.scrolls);
    onScrolled?.call(now);
    look();
    _rest?.cancel();
    _rest = Timer(const Duration(milliseconds: 130), look);
  }

  /// Scrolls to a page, or to a place on it: [y] in points below its upper edge, and [across] from left to right.
  void goTo(int number, {double y = -PagePlaces.gap, ({double from, double to})? across, bool glide = false}) {
    if (!ready) {
      _begin = number;
      return;
    }
    endZoom();
    final page = _places.place(number.clamp(1, pages.length) - 1), most = scroller.scrollHeight - view.height;
    final to = (page.top + y * scale).clamp(0.0, math.max(0.0, most));
    var x = left;
    if (across != null) x = _places.across(x, page.left + across.from * scale, page.left + across.to * scale);
    // A long way is not shown: the pages in between would only flash by.
    final near = glide && (to - top).abs() < 3 * view.height;
    sentAt = Timings.now;
    scroller.scrollTo(web.ScrollToOptions(left: x, top: to, behavior: near ? 'smooth' : 'auto'));
    if (!near) look();
  }

  void scrollBy(double dx, double dy, {bool glide = true}) {
    sentAt = Timings.now;
    scroller.scrollBy(web.ScrollToOptions(left: dx, top: dy, behavior: glide ? 'smooth' : 'auto'));
  }

  /// For the bar at the edge: at once, and as often as it is moved.
  void slideTo(double to) {
    sentAt = Timings.now;
    scroller.scrollTop = to;
  }

  /// When the app itself last asked the browser to scroll.
  double sentAt = -1e9;

  // Pages near the screen

  int current = 1;

  /// The page at a point of the pages' area on the screen, and the point on it in points.
  (Sheet, Offset)? pageAt(Offset at) {
    if (!ready) return null;
    final p = at + Offset(left, top), s = sheets[_places.pageAt(p.dy) + 1];
    return s == null || !s.place.contains(p) ? null : (s, onSheet(s, at));
  }

  /// The page nearest to a point of the pages' area on the screen, and how far it is there; zero on the page itself.
  (Sheet, Offset)? nearest(Offset at) {
    if (!ready) return null;
    final p = at + Offset(left, top), i = _places.pageAt(p.dy);
    (Sheet, Offset)? best;
    for (final s in [?sheets[i + 1], ?sheets[i + 2]]) {
      final r = s.place, by = Offset(p.dx.clamp(r.left, r.right), p.dy.clamp(r.top, r.bottom)) - p;
      if (best == null || by.distanceSquared < best.$2.distanceSquared) best = (s, by);
    }
    return best;
  }

  /// Where a page is on the screen, in the pages' area.
  Rect onScreen(Sheet s) => s.place.translate(-left, -top);

  Offset onSheet(Sheet s, Offset at) => (at + Offset(left, top) - s.place.topLeft) / (s.place.width / s.page.width);

  /// Brings the pages near the screen in line with where it is now.
  void look() {
    if (_closed || !ready || _zoom != null) return;
    final room = _places.room().dy;
    _near((top - room) / scale, (top - room + view.height) / scale);
    final now = _places.mostVisible(top, current - 1) + 1;
    if (now != current) {
      current = now;
      onPage(now);
    }
    pictures.go();
    _work();
  }

  /// [from] and [to] in points from the top of the paper.
  void _near(double from, double to) {
    final room = _places.room().dy;
    final first = math.max(0, _places.pageAt(from * scale + room) - _ahead);
    final last = math.min(pages.length - 1, _places.pageAt(to * scale + room) + _ahead);
    if (sheets.isNotEmpty) {
      sheets.removeWhere((n, s) {
        if (n > first && n <= last + 1) return false;
        s.pictures.drop();
        s.element.remove();
        return true;
      });
    }
    for (var i = first; i <= last; i++) {
      if (sheets.containsKey(i + 1)) continue;
      final s = sheets[i + 1] = Sheet(pages[i], _colours);
      _put(s);
      content.append(s.element);
      onSheetMade?.call(s);
    }
  }

  void Function(Sheet s)? onSheetMade;

  /// Nearest to the screen first.
  List<Sheet> byDistance() {
    final middle = top + view.height / 2;
    double far(Sheet s) => math.max(0, (s.place.center.dy - middle).abs() - s.place.height / 2);
    return sheets.values.toList()..sort((a, b) => far(a).compareTo(far(b)));
  }

  /// Whether pages need words that can be selected.
  bool wordsWanted = true;
  bool _working = false;

  /// Marks and words of the pages near the screen, in portions, so that nothing else waits for them.
  void _work() {
    if (_working || _closed) return;
    final near = byDistance();
    final s = near.take(7).where((s) => !s.marksDone).firstOrNull;
    if (s != null) {
      _working = true;
      soon(() {
        _working = false;
        if (_closed) return;
        final from = Timings.now;
        Timings.busy('drawing marks of a page', () {
          s.marksDone = s.marks.show(reader.onPage(s.number), () => Timings.now - from > 5);
        });
        _work();
      });
      return;
    }
    if (!wordsWanted || moving) return;
    _putAway(near.skip(7));
    for (final s in near.take(3)) {
      if (s.words case final w?) {
        if (w.text != null && w.element.parentNode == null) s.element.append(w.element);
        continue;
      }
      _working = true;
      final words = s.words = WordsView(PageMap.points(s.page))..scale = s.place.width / s.page.width;
      reader
          .textOf(s.page)
          .then((text) => Timings.busy('words of a page', () => words.fill(text)), onError: (Object _) {})
          .whenComplete(() {
            if (sheets[s.number] == s) s.element.append(words.element);
            soon(() {
              _working = false;
              _work();
            }, 30);
          });
      return;
    }
  }

  /// Takes the words of pages further away out of the web page: several thousand elements make every change of a style slow. Not while some
  /// are selected, as the selection would lose them.
  void _putAway(Iterable<Sheet> far) {
    if (far.every((s) => s.words?.element.parentNode == null)) return;
    if (!(web.window.getSelection()?.isCollapsed ?? true)) return;
    for (final s in far) {
      s.words?.element.remove();
    }
  }

  /// What is being drawn on the user's other devices.
  void showComing([Sheet? only]) {
    final coming = reader.coming;
    for (final s in only == null ? sheets.values : [only]) {
      final now = coming.onPage(s.number);
      // The mark that it became would be missing for a moment where the marks are not all drawn yet.
      if (!s.marksDone && s.marks.losesComing(now)) s.marksDone = s.marks.show(reader.onPage(s.number));
      s.marks.showComing(now, coming.gone);
    }
  }

  /// After a change of the marks.
  void showMarks() {
    for (final s in sheets.values) {
      if (s.marksDone) Timings.busy('drawing marks of a page', () => s.marks.show(reader.onPage(s.number)));
    }
    _work();
  }
}
