import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:pdfrx/pdfrx.dart';

import '../core/annotation.dart';
import '../ai/ai.dart' show chatOn;
import 'broken_paper.dart';
import 'glass/glass_look.dart';
import 'glass/glass_scope.dart';
import 'page_bar.dart';
import 'page_colours.dart';
import 'page_layer.dart';
import 'page_map.dart';
import 'pages_control.dart';
import 'paper_search.dart';
import 'reader_controller.dart';
import 'web/page_places.dart' show PagePlaces, besidePanel;

/// The pages of a paper in an installed app, in the PDF library's viewer. The web version has its own: `web/pages_view.dart`.
class ViewerPages extends StatefulWidget {
  const ViewerPages({
    super.key,
    required this.pdf,
    required this.viewer,
    required this.reader,
    required this.search,
    required this.control,
    required this.motion,
    required this.firstPage,
    required this.onPage,
    required this.download,
  });

  /// Null until the file is there.
  final PdfDocumentRef? pdf;
  final PdfViewerController viewer;
  final ReaderController reader;
  final ViewerSearch search;
  final PagesControl control;
  final PageMotion motion;
  final int firstPage;

  /// Without a number: still the one before.
  final void Function(int? page) onPage;

  /// How much of the file has come, from 0 to 1.
  final ValueListenable<double?> download;

  @override
  State<ViewerPages> createState() => _ViewerPagesState();
}

/// In place of the pages while the file is on its way.
class ArrivingPaper extends StatelessWidget {
  const ArrivingPaper(this.download, {super.key});

  /// How much of it has come, from 0 to 1. Null if all of it is there.
  final ValueListenable<double?>? download;

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: Align(
      alignment: Alignment.topCenter,
      child: switch (download) {
        final d? => ValueListenableBuilder(
          valueListenable: d,
          builder: (_, done, _) => done == null ? const SizedBox.shrink() : LinearProgressIndicator(value: done),
        ),
        null => null,
      },
    ),
  );
}

class _ViewerPagesState extends State<ViewerPages> with SingleTickerProviderStateMixin {
  ReaderController get _reader => widget.reader;
  PdfViewerController get _viewer => widget.viewer;

  late final _page = ValueNotifier(widget.firstPage);
  void _turned(int? page) {
    if (page != null) _page.value = page;
    widget.onPage(page);
  }

  /// The page is on the screen, no longer just a blank sheet.
  bool _drawn = false;

  @override
  void initState() {
    super.initState();
    widget.control
      ..goTo = _goTo
      ..takeKeyboard = _takeKeyboard
      ..selection = _selection
      ..showPassage = _showPassage
      ..uncover = _uncover;
    if (widget.pdf != null) _wait();
  }

  @override
  void didUpdateWidget(ViewerPages old) {
    super.didUpdateWidget(old);
    if (old.pdf == null && widget.pdf != null) _wait();
    final to = widget.control.beside;
    if (to != _beside) {
      _beside = to;
      WidgetsBinding.instance.addPostFrameCallback((_) => _leaveBeside());
    }
  }

  // A panel may lie over the right side of the pages

  late double _beside = widget.control.beside;

  /// How far the pages can be pushed out from under it, in pixels. When it goes, pages that were pushed come back with it.
  late final _room = AnimationController.unbounded(vsync: this, value: _beside)
    ..addListener(() {
      if (_viewer.isReady) _viewer.value = _viewer.value;
    });

  void _leaveBeside() {
    if (!mounted) return;
    if (_beside >= _room.value || GlassScope.lessOf(context)) {
      _room.value = _beside;
    } else {
      _room.animateTo(_beside, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    }
  }

  Matrix4 _within(Matrix4 to, Size view, PdfPageLayout layout, PdfViewerController? viewer) {
    if (viewer == null) return to;
    final usual = viewer.calcMatrixForClampedToNearestBoundary(to, viewSize: view);
    final x = math.max(to.storage[12], usual.storage[12] - _room.value);
    return x < usual.storage[12] ? (usual.clone()..storage[12] = x) : usual;
  }

  /// [to], but pushed aside as far as needed to show [place] beside the panel.
  Matrix4 _besidePanel(Matrix4 to, int page, Box place) {
    final on = _viewer.layout.pageLayouts[page - 1], zoom = to.storage[0];
    final r = PageMap(_viewer.pages[page - 1], on.size).viewRect(place).shift(on.topLeft);
    final x = besidePanel(
      -_viewer.value.storage[12],
      r.left * zoom,
      r.right * zoom,
      free: _viewer.viewSize.width - _beside,
      edge: PagePlaces.gap * zoom,
    );
    return to.clone()..storage[12] = -x;
  }

  void _uncover(int page, Box place) {
    if (!mounted || !_viewer.isReady || _beside == 0) return;
    _leaveBeside();
    final to = _besidePanel(_viewer.value, page, place);
    if (to != _viewer.value) _viewer.goTo(to).ignore();
  }

  @override
  void dispose() {
    _passageOver?.cancel();
    _room.dispose();
    _page.dispose();
    _viewer.visibleRenderState.removeListener(_whenDrawn);
    super.dispose();
  }

  /// While the paper is still being read there is nothing to give it to.
  void _takeKeyboard() {
    if (_viewer.isReady) _viewer.requestFocus();
  }

  void _wait() {
    _viewer.visibleRenderState.addListener(_whenDrawn);
    // Whatever happens, do not hide the viewer for good: it may have an error to show.
    Timer(const Duration(seconds: 2), _show);
  }

  void _whenDrawn() {
    if (_viewer.visibleRenderState.value case PdfVisibleRenderState.ready || PdfVisibleRenderState.failed) _show();
  }

  void _show() {
    _viewer.visibleRenderState.removeListener(_whenDrawn);
    if (mounted && !_drawn) setState(() => _drawn = true);
  }

  /// [place] ends up a little below the upper edge.
  void _goTo(int page, [Box? place]) {
    if (place == null) return _viewer.goToPage(pageNumber: page).ignore();
    final rect = PdfRect(place.l, place.t + 80, place.r, place.b);
    if (_beside == 0) {
      return _viewer.goToRectInsidePage(pageNumber: page, rect: rect, anchor: PdfPageAnchor.top).ignore();
    }
    final to = _viewer.calcMatrixForRectInsidePage(pageNumber: page, rect: rect, anchor: PdfPageAnchor.top);
    _viewer.goTo(_besidePanel(to, page, place)).ignore();
  }

  // For the chat

  Future<List<({int page, String text, List<Box> lines})>> _selection() async {
    final selection = _viewer.textSelectionDelegate;
    final out = <({int page, String text, List<Box> lines})>[];
    for (final range in await selection.getSelectedTextRanges()) {
      if (range.end <= range.start) continue;
      final m = PageText(range.pageText).between(range.start, range.end - 1);
      if (m.text.isNotEmpty) out.add((page: range.pageNumber, text: m.text, lines: m.lines));
    }
    await selection.clearTextSelection();
    return out;
  }

  ({int page, List<Box> lines})? _passage;
  Timer? _passageOver;
  void _showPassage(int page, List<Box> lines) {
    _goTo(page, lines.isEmpty ? null : lines.reduce((a, b) => a.join(b)));
    _passage = lines.isEmpty ? null : (page: page, lines: lines);
    _viewer.invalidate();
    _passageOver?.cancel();
    _passageOver = Timer(const Duration(seconds: 8), () {
      _passage = null;
      if (mounted && _viewer.isReady) _viewer.invalidate();
    });
  }

  void _paintPassage(Canvas canvas, Rect rect, PdfPage page) {
    final p = _passage;
    if (p == null || p.page != page.pageNumber) return;
    final map = PageMap(page, rect.size), paint = Paint()..color = const Color(0x66FF9100);
    for (final l in p.lines) {
      canvas.drawRect(map.viewRect(l).shift(rect.topLeft), paint);
    }
  }

  Future<void> _highlightSelection() async {
    final selection = _viewer.textSelectionDelegate;
    for (final range in await selection.getSelectedTextRanges()) {
      if (range.end <= range.start) continue;
      final m = PageText(range.pageText).between(range.start, range.end - 1);
      _reader.highlight(range.pageNumber, m.lines, m.text);
    }
    await selection.clearTextSelection();
  }

  final _fingers = <int>{};
  int? _pen;
  Duration _penLifted = Duration.zero;

  /// In an installed app; the web version has its own way (`web/hand.dart`), without a waiting time.
  /// A hand rests on the screen while its pen writes. It must not move the page then, nor in the moment between two strokes.
  void _down(PointerDownEvent e) {
    final marking = _reader.tool != Tool.browse;
    if (e.kind == PointerDeviceKind.stylus && marking) {
      _pen = e.pointer;
      // At once, before anything else hears of the pen: the viewer would take both for one touch with two fingers.
      for (final hand in _fingers.toList()) {
        GestureBinding.instance.handlePointerEvent(PointerCancelEvent(pointer: hand));
      }
      if (_viewer.isReady) _viewer.stopInteractiveViewerAnimation(); // the glide of a swipe just before
    } else if (e.kind == PointerDeviceKind.touch) {
      if (_pen != null || marking && e.timeStamp - _penLifted < const Duration(milliseconds: 400)) {
        GestureBinding.instance.cancelPointer(e.pointer);
      } else {
        _fingers.add(e.pointer);
      }
    }
  }

  void _lifted(PointerEvent e) {
    _fingers.remove(e.pointer);
    if (e.pointer != _pen) return;
    _pen = null;
    _penLifted = e.timeStamp;
  }

  /// Fades in when the page is ready, rather than flashing a blank sheet.
  @override
  Widget build(BuildContext context) => Stack(
    children: [
      if (widget.pdf case final pdf?) Positioned.fill(child: _pagesOf(pdf)),
      Positioned.fill(
        child: IgnorePointer(
          ignoring: widget.pdf != null,
          child: AnimatedOpacity(
            opacity: _drawn ? 0 : 1,
            duration: const Duration(milliseconds: 120),
            child: ArrivingPaper(widget.pdf == null ? widget.download : null),
          ),
        ),
      ),
      Positioned.fill(
        child: PageBar(viewer: _viewer, motion: widget.motion, page: _page, beside: _beside),
      ),
      // On top, so that it hears of a touch before the pages do; it lets everything through.
      Positioned.fill(
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _down,
          onPointerUp: _lifted,
          onPointerCancel: _lifted,
        ),
      ),
    ],
  );

  /// Pages are drawn sharp enough to fill the width of the screen, so that a scroll only moves finished pictures.
  /// Only when zoomed in further does the viewer draw the visible part anew. The limit keeps large screens and pages
  /// from using too much memory.
  static double _sharpness(BuildContext context, PdfPage page, PdfViewerController _, double usual) {
    const mostPixels = 10e6;
    final fit = MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context) / page.width;
    return math.min(math.max(usual, fit), math.sqrt(mostPixels / (page.width * page.height)));
  }

  final _layers = <int, PageLayer>{};

  /// The same widget as long as nothing changed, which spares rebuilding it at every step of a scroll. The viewer's sizes
  /// differ by tiny rounding errors.
  PageLayer _layerOf(PdfPage page, Size size) {
    final old = _layers[page.pageNumber];
    if (old != null && old.page == page && (old.size.width - size.width).abs() < 0.01) return old;
    return _layers[page.pageNumber] = PageLayer(
      key: ValueKey('page${page.pageNumber}'),
      page: page,
      size: size,
      reader: _reader,
    );
  }

  static bool get _touchDevice => switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.android => true,
    _ => false,
  };

  PageColours get _colours => GlassLook.of(context).page;

  /// How light each page is; looked at only once a dark theme needs it.
  final _light = <int, PageLight?>{};

  /// How the whole paper is drawn, by its first pages. A page that is light all the same is turned after it was drawn. That alone would
  /// show every page of a scanned book in white for a moment.
  Darkening _darkening = Darkening.recolour;
  bool _askedDarkening = false;
  Future<void> _askDarkening() async {
    if (_askedDarkening || !_dark || !_viewer.isReady) return;
    _askedDarkening = true;
    final first = [for (final p in _viewer.pages.take(3).toList()) await Darkening.of(p)];
    for (final d in [Darkening.turn, Darkening.none]) {
      if (mounted && first.where((f) => f == d).length * 2 > first.length) setState(() => _darkening = d);
    }
  }

  void _turnPage(Canvas canvas, Rect at, PdfPage page) {
    if (!_dark) return;
    final n = page.pageNumber;
    if (!_light.containsKey(n)) {
      _light[n] = null;
      PageLight.of(page).then((light) {
        _light[n] = light;
        if (light.after(_darkening) && mounted && _viewer.isReady) _viewer.invalidate();
      }).ignore();
    }
    if (!(_light[n]?.after(_darkening) ?? false)) return;
    canvas.drawRect(
      at,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..blendMode = BlendMode.difference,
    );
  }

  /// For the painting, which has no business with the widgets above.
  bool _dark = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dark = _colours.dark;
    _askDarkening().ignore();
  }

  Widget _pagesOf(PdfDocumentRef pdf) => PdfViewer(
    pdf,
    controller: _viewer,
    initialPageNumber: widget.firstPage,
    params: PdfViewerParams(
      keyHandlerParams: const PdfViewerKeyHandlerParams(autofocus: true),
      backgroundColor: Colors.transparent,
      darkMode: _colours.dark && _darkening != Darkening.none
          ? PdfDarkModeSettings(toneCurve: _colours.curve, excludeImages: _darkening == Darkening.recolour)
          : null,
      pageImageColorFilter: _colours.filter,
      // The glide after a swipe that the device's other apps have; the viewer's own one stops short.
      scrollPhysics: _touchDevice ? PdfViewerParams.getScrollPhysics(context) : null,
      normalizeMatrix: _room.value > 0 || _beside > 0 ? _within : null,
      // All of a notch of the wheel, not a fifth of it, and gliding there as in a browser. See also [AppBinding].
      scrollByMouseWheel: 1,
      interactionDelegateProvider: GlassScope.lessOf(context)
          ? const PdfViewerScrollInteractionDelegateProviderInstant()
          : const PdfViewerScrollInteractionDelegateProviderPhysics(),
      getPageRenderingScale: _sharpness,
      maxImageBytesCachedOnMemory: 360 << 20,
      textSelectionParams: PdfTextSelectionParams(enabled: _reader.tool == Tool.browse),
      pagePaintCallbacks: [_turnPage, widget.search.paint, _paintPassage],
      errorBannerBuilder: (_, error, _, _) => BrokenPaper(error),
      // It tells the first page before it knows how many there are; that one is told when it does.
      onPageChanged: (n) => _viewer.isReady ? _turned(n) : null,
      onViewerReady: (_, viewer) {
        if (viewer.pageNumber case final n?) _turned(n);
        _askDarkening().ignore();
      },
      customizeContextMenuItems: (params, items) {
        if (!params.textSelectionDelegate.hasSelectedText) return;
        items.insert(
          0,
          ContextMenuButtonItem(
            label: 'Highlight',
            onPressed: () {
              params.dismissContextMenu();
              _highlightSelection();
            },
          ),
        );
        if (!chatOn) return;
        items.insert(
          1,
          ContextMenuButtonItem(
            label: 'Ask',
            onPressed: () {
              params.dismissContextMenu();
              widget.control.onAsk?.call();
            },
          ),
        );
      },
      onGeneralTap: (context, controller, details) {
        // A tap on a mark is taken by its page layer before it gets here.
        if (details.type == PdfViewerGeneralTapType.tap && _reader.selected != null) _reader.select(null);
        return false;
      },
      pageOverlaysBuilder: (context, rect, page) => [_layerOf(page, rect.size)],
    ),
  );
}
