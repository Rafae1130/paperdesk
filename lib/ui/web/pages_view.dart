import 'dart:async';
import 'dart:js_interop';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:pdfrx/pdfrx.dart';
import 'package:web/web.dart' as web;

import '../../core/annotation.dart';
import '../../core/timings.dart';
import '../glass/glass.dart';
import '../glass/tool_bar.dart';
import '../glass/paper_route.dart';
import '../glass/themes.dart' show AppTheme, ThemeSample, pagesAhead;
import '../glass/web/page_tools.dart';
import '../mark_text.dart';
import '../message.dart';
import '../page_map.dart';
import '../pages_control.dart';
import '../paper_search.dart';
import '../reader_controller.dart';
import 'hand.dart';
import 'options_bar.dart';
import 'page_bar.dart';
import 'page_message.dart';
import 'page_stack.dart';
import 'timing_box.dart';
import 'words_view.dart';

export 'hint_area.dart';
export 'hover_end.dart' show watchHover;

/// The pages of a paper as part of the web page itself. See [PageStack].
class WebPages extends StatefulWidget {
  const WebPages({
    super.key,
    required this.paper,
    required this.reader,
    required this.search,
    required this.control,
    required this.firstPage,
    required this.options,
    required this.tools,
    required this.motion,
    required this.onPage,
    required this.onTouched,
  });

  final PdfDocument paper;
  final ReaderController reader;
  final TextSearch search;
  final PagesControl control;
  final int firstPage;

  /// For the bar over the pages; null if there is none.
  final BarOptions? options;
  final List<ToolChoice> tools;
  final PageMotion motion;
  final void Function(int page) onPage;
  final VoidCallback onTouched;

  @override
  State<WebPages> createState() => _WebPagesState();
}

class _WebPagesState extends State<WebPages> {
  ReaderController get _reader => widget.reader;

  late final PageStack _stack;
  late final TimingBox _times;
  late final Hand _hand;
  final _keyboard = FocusNode(debugLabel: 'pages');
  final _bar = OptionsBar();
  final _message = PageMessage();
  late final _tools = PageTools(widget.motion);
  late final PageBar _edge;
  late final JSExportedDartFunction _selection = ((web.Event _) => _selecting()).toJS;
  late final JSExportedDartFunction _copy = _copied.toJS;

  @override
  void initState() {
    super.initState();
    _stack = PageStack(
      pages: widget.paper.pages,
      reader: _reader,
      onPage: (n) {
        _tools.page = _edge.page = '$n / ${widget.paper.pages.length}';
        widget.onPage(n);
      },
      onDrawn: () => _stack.root.style.opacity = '1',
    );
    // Whatever happens, do not hide the pages for good.
    Timer(const Duration(seconds: 2), () => _stack.root.style.opacity = '1');
    _times = TimingBox(_stack);
    _edge = PageBar(_stack, widget.motion)..page = '${widget.firstPage} / ${widget.paper.pages.length}';
    _hand = Hand(
      _stack,
      _reader,
      _times,
      onTouched: () {
        _touched = Timings.now;
        widget.onTouched();
        if (!_keyboard.hasFocus) _keyboard.requestFocus();
      },
      onPlace: (s, at, there, isLow) =>
          writeMark(context, _reader, s.marks.map, at, there: there, isLow: isLow).ignore(),
      onEdit: _edit,
    );
    _stack
      ..onSheetMade = (s) {
        _stack.showComing(s);
        _showNow(s);
        _showHits(s);
        _hand.placeGrip(s);
      }
      ..onZoomed = () => _stack.sheets.values.forEach(_showNow);

    _hand.hearWheel(_edge.element);
    _stack.root
      ..append(_edge.element)
      ..append(_bar.element)
      ..append(_message.element);
    _tools
      ..putInto(_stack.root)
      ..page = '${widget.firstPage} / ${widget.paper.pages.length}';
    _followPages();
    // Not before this frame is over: one from the library may have to go for it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) sayOverPages = _message.show;
    });

    _reader.addListener(_changed);
    _reader.coming.addListener(_stack.showComing);
    pagesAhead = _ahead;
    widget.search
      ..pages = widget.paper.pages
      ..show = _showFound
      ..addListener(_found);
    widget.control
      ..goTo = _goTo
      ..takeKeyboard = _keyboard.requestFocus
      ..unselect = _unselect
      ..timings = _times.toggle
      ..showPassage = _showPassage
      ..uncover = _uncover;
    web.document
      ..addEventListener('selectionchange', _selection)
      ..addEventListener('copy', _copy);
    WidgetsBinding.instance.addTimingsCallback(_drawn);
    _prepare();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeTimingsCallback(_drawn);
    web.document
      ..removeEventListener('selectionchange', _selection)
      ..removeEventListener('copy', _copy);
    _unselect();
    _passageOver?.cancel();
    _selectionRest?.cancel();
    _idle?.cancel();
    widget.search.removeListener(_found);
    _reader.removeListener(_changed);
    _reader.coming.removeListener(_stack.showComing);
    _hand.close();
    _times.close();
    _stack.close();
    _tools.close();
    _bar.close();
    _edge.close();
    widget.motion.moving.removeListener(_plain);
    web.document
      ..removeEventListener('pointerup', _penUp, true.toJS)
      ..removeEventListener('pointercancel', _penUp, true.toJS);
    _keyboard.dispose();
    sayOverPages = null;
    // Should the iPad have left the page pushed up without a word, this puts it back (see _followPush).
    void look() => web.window.visualViewport?.dispatchEvent(web.Event('scroll'));
    look();
    Timer(const Duration(milliseconds: 400), look);
    if (pagesAhead == _ahead) pagesAhead = null;
    super.dispose();
  }

  // Glass over the pages. Blurring is work for every picture, so it waits while the pages move or the pen writes.

  bool _less = false, _penDown = false;
  late final JSExportedDartFunction _penUp = ((web.PointerEvent e) {
    if (e.pointerType != 'pen') return;
    _penDown = false;
    widget.motion.release();
  }).toJS;

  void _followPages() {
    final motion = widget.motion, quiet = web.AddEventListenerOptions(passive: true);
    motion.moving.addListener(_plain);
    _stack
      ..onZooming = () {
        motion.moved();
        _edge.hide();
      }
      ..scroller.addEventListener(
        'scroll',
        ((web.Event _) {
          if (_stack.zooming || _stack.closed) return;
          final top = _stack.top;
          motion.scrolled(top);
          _edge.scrolled(top);
        }).toJS,
        quiet,
      )
      ..scroller.addEventListener(
        'pointerdown',
        ((web.PointerEvent e) {
          if (e.pointerType != 'pen') return;
          _penDown = true;
          // The first ink goes first.
          afterPicture(() {
            if (_penDown && mounted) motion.hold();
          });
        }).toJS,
        quiet,
      );
    // On the way down: [Hand] lets nothing of the pen come up to here.
    web.document
      ..addEventListener('pointerup', _penUp, true.toJS)
      ..addEventListener('pointercancel', _penUp, true.toJS);
  }

  void _plain() {
    final on = _less || widget.motion.moving.value;
    _tools.plain(on);
    for (final e in [_bar.element, _message.element]) {
      e.classList.toggle('plain', on);
    }
  }

  /// The app's own pictures, such as of the bar, also take time.
  void _drawn(List<ui.FrameTiming> frames) {
    if (!Timings.on) return;
    final shift = Timings.now - web.window.performance.now();
    for (final f in frames) {
      double at(ui.FramePhase p) => f.timestampInMicroseconds(p) / 1000 + shift;
      Timings.add('drawing the bar and buttons', at(ui.FramePhase.buildStart), at(ui.FramePhase.rasterFinish));
    }
  }

  late final _ahead = (
    learn: () {
      if (_stack.ready) _stack.pictures.learn();
    },
    draw: _stack.pictures.ahead,
  );

  // Menus over the pages

  /// What is still to be done before the first menu opens.
  static final _first = [
    for (final t in AppTheme.all) (BuildContext _) => t.look.theme,
    (BuildContext context) {
      final trial = OverlayEntry(builder: (_) => const _Unseen()), frames = WidgetsBinding.instance;
      Overlay.of(context).insert(trial);
      frames.endOfFrame.then((_) => frames.endOfFrame).then((_) => trial.remove());
    },
  ];
  Timer? _idle;

  /// What the app shows over the pages is drawn on a second canvas. To make that, with all letters and shapes, takes longer than anything
  /// else when a menu opens for the first time. So it is made beforehand, in a moment when the user only reads; the app's engine keeps it.
  void _prepare() => _idle = Timer.periodic(const Duration(milliseconds: 200), (t) {
    if (_first.isEmpty) return t.cancel();
    if (!_busy && Timings.now - _touched > 1000) _first.removeLast()(context);
  });

  double _touched = Timings.now;
  bool get _busy =>
      !_stack.ready || _penDown || widget.motion.moving.value || _stack.covered || !_stack.pictures.state().sharp;

  // Marks

  Tool? _tool;
  Annotation? _selected;

  void _changed() {
    _stack.showMarks();
    if (_reader.tool != _tool) {
      _tool = _reader.tool;
      if (_hand.marking) _unselect();
      _stack.look();
    }
    _hand.toolChanged();
    final sel = _reader.selected;
    if (!identical(sel, _selected)) {
      _selected = sel;
      _stack.sheets.values.forEach(_showNow);
    }
  }

  /// The frame around the selected mark.
  void _showNow(Sheet s) {
    final sel = _reader.selected;
    s.marks.showNow(null, framed: sel?.page == s.number ? sel : null, scale: _stack.scale);
  }

  void _edit(Annotation a) {
    if (_stack.sheets[a.page]?.marks.map case final map?) rewriteMark(context, _reader, map, a);
  }

  // Finding places

  /// [place] ends up a little below the upper edge.
  void _goTo(int page, [Box? place]) {
    if (place == null) return _stack.goTo(page);
    final p = widget.paper.pages[page.clamp(1, widget.paper.pages.length) - 1];
    final r = PageMap.points(p).viewRect(place);
    _stack.goTo(page, y: r.top - 80, across: (from: r.left, to: r.right), glide: true);
  }

  void _uncover(int page, Box place) {
    final r = PageMap.points(widget.paper.pages[page - 1]).viewRect(place);
    _stack.uncover(page, r.left, r.right);
  }

  void _showFound(Found f) {
    if (f.lines.isEmpty) return _stack.goTo(f.page);
    final all = f.lines.reduce((a, b) => a.join(b)), r = PageMap.points(widget.paper.pages[f.page - 1]).viewRect(all);
    final s = _stack.sheets[f.page];
    if (s != null) {
      // Already well in view.
      final on = ui.Rect.fromPoints(r.topLeft * _stack.scale, r.bottomRight * _stack.scale).shift(s.place.topLeft);
      final w = _stack.window, seen = on.left >= w.left && on.right <= w.right - _stack.beside;
      if (seen && on.top > w.top + 20 && on.bottom < w.bottom - 20) return;
    }
    final y = r.center.dy - _stack.view.height / _stack.scale * 0.35;
    _stack.goTo(f.page, y: y, across: (from: r.left, to: r.right), glide: true);
  }

  /// Shown for a moment, in the way of a place that was searched for.
  ({int page, List<Box> lines})? _passage;
  Timer? _passageOver;
  void _showPassage(int page, List<Box> lines) {
    _passage = lines.isEmpty ? null : (page: page, lines: lines);
    _goTo(page, lines.isEmpty ? null : lines.reduce((a, b) => a.join(b)));
    _found();
    _passageOver?.cancel();
    _passageOver = Timer(const Duration(seconds: 8), () {
      _passage = null;
      _found();
    });
  }

  void _found() => _stack.sheets.values.forEach(_showHits);

  void _showHits(Sheet s) {
    final search = widget.search;
    s.marks.showHits([
      for (final (i, f) in search.found.indexed)
        if (f.page == s.number) (lines: f.lines, current: i == search.current),
      if (_passage case final p? when p.page == s.number) (lines: p.lines, current: true),
    ]);
  }

  // Selected words

  Timer? _selectionRest;

  void _selecting() {
    _selectionRest?.cancel();
    _selectionRest = Timer(const Duration(milliseconds: 150), () => widget.control.words = selectedWords());
  }

  void _unselect() {
    if (selectedWords().isNotEmpty) web.window.getSelection()?.removeAllRanges();
    widget.control.forgetWords();
  }

  /// Copies the words as they stand in the text, and not with a line end after each.
  void _copied(web.ClipboardEvent e) {
    final words = selectedWords();
    if (words.isEmpty) return;
    final parts = <String>[];
    for (final w in words) {
      final layer = _stack.sheets[w.page]?.words?.text;
      if (layer != null) parts.add(layer.between(w.from, w.to - 1).text);
    }
    if (parts.isEmpty) return;
    e.clipboardData?.setData('text/plain', parts.join(' '));
    e.preventDefault();
  }

  // Keyboard

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent || !_stack.ready) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance, command = keys.isControlPressed || keys.isMetaPressed;
    final middle = _stack.view.center(Offset.zero);
    switch (e.logicalKey) {
      case LogicalKeyboardKey.pageDown:
        _turn(1);
      case LogicalKeyboardKey.pageUp:
        _turn(-1);
      case LogicalKeyboardKey.space:
        _turn(keys.isShiftPressed ? -1 : 1);
      case LogicalKeyboardKey.home:
        _stack.goTo(1);
      case LogicalKeyboardKey.end:
        _stack.goTo(widget.paper.pages.length, y: 1e6);
      case LogicalKeyboardKey.equal || LogicalKeyboardKey.add || LogicalKeyboardKey.numpadAdd when command:
        _stack.zoomBy(1.25, middle);
      case LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract when command:
        _stack.zoomBy(0.8, middle);
      case LogicalKeyboardKey.arrowDown:
        _stack.scrollBy(0, 60);
      case LogicalKeyboardKey.arrowUp:
        _stack.scrollBy(0, -60);
      case LogicalKeyboardKey.arrowLeft:
        _stack.scrollBy(-60, 0);
      case LogicalKeyboardKey.arrowRight:
        _stack.scrollBy(60, 0);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _turn(int by) => _stack.goTo(_stack.current + by, glide: true);

  bool _begun = false;
  late final _view = HtmlElementView.fromTagName(
    tagName: 'div',
    onElementCreated: (element) {
      (element as web.HTMLElement).append(_stack.frame);
      if (_begun) return;
      _begun = true;
      _stack.begin(widget.firstPage);
    },
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PaperRoute.of(context) case final r?) {
      r.fly = (to) {
        if (!_stack.ready) return false;
        _stack.fly(to);
        return true;
      };
    }
  }

  @override
  Widget build(BuildContext context) {
    final colours = Theme.of(context).colorScheme, room = MediaQuery.paddingOf(context);
    final look = GlassLook.of(context);
    _less = GlassScope.lessOf(context);
    _stack.colours = look.page;
    _stack.leaveBeside(widget.control.beside, atOnce: _less);
    _stack.root.style
      ..setProperty('--beside', '${widget.control.beside}px')
      ..setProperty('--aside', _less ? 'none' : 'translate 320ms cubic-bezier(.2, .8, .2, 1)');
    _tools.show(widget.tools, look, room, less: _less, beside: widget.control.beside);
    _bar.show(widget.options, colours, room, look, button: _tools.inUse, less: _less);
    _message.look(look, room);
    _edge.look(look, room, beside: widget.control.beside);
    _plain();
    return Focus(
      focusNode: _keyboard,
      autofocus: true,
      onKeyEvent: _key,
      // Only this is built anew for a menu, and not all of the above.
      child: Builder(
        builder: (context) {
          // Under a dialog or a menu the pages take no touches; the app then hears of them and closes the menu.
          _stack.covered = !(ModalRoute.isCurrentOf(context) ?? true) || widget.control.covered;
          return _view;
        },
      ),
    );
  }
}

/// The letters and shapes of a menu, so faint that nobody sees them.
class _Unseen extends StatelessWidget {
  const _Unseen();

  @override
  Widget build(BuildContext context) => Center(
    child: IgnorePointer(
      child: ExcludeSemantics(
        child: Opacity(
          opacity: 0.004,
          child: Glass(
            surface: GlassLook.of(context).menu,
            behind: Behind.drawn,
            child: SizedBox(
              width: 200,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final t in AppTheme.all)
                    PopupMenuItem<void>(
                      child: Row(
                        children: [ThemeSample(t, chosen: true), Text(t.name), const Icon(Icons.check, size: 20)],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
