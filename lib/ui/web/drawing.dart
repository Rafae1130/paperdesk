import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../../core/annotation.dart';
import '../../core/ink_path.dart';
import '../../core/store.dart';
import '../reader_controller.dart';
import '../stroke.dart';
import 'marks_view.dart';
import 'page_places.dart';
import 'page_stack.dart';

/// A stroke of the pen, the highlighter or the eraser on the pages: from its first point until it is saved. What draws it, and whether
/// it may, is for [Hand] to say. All places are on the pages' area as it is on the screen.
class Drawing {
  Drawing(this.stack, this.reader, {required this.onOver});

  final PageStack stack;
  final ReaderController reader;

  /// A stroke is over whose tool is no longer the chosen one.
  final void Function() onOver;

  /// The stroke that is being made, and the page it marks. It keeps its tool: another one chosen meanwhile is for the next.
  Stroke? _stroke;
  Sheet? _sheet;

  // For the pen. A stroke belongs to the first page that it touches; it may begin beside it or between two. One that touches none but only
  // just misses a page, such as a dot at its edge, is moved there. Only what will be kept is shown.

  /// The page nearest to it so far, and how far it is there; zero if it touches the page.
  (Sheet, Offset)? _nearest;

  /// How many points of the stroke have been looked at, and where the pages were then.
  int _looked = 0;
  Offset _pagesAt = Offset.zero;

  /// Where the stroke goes and how many pixels it is moved, or null if it is too far away from every page.
  (Sheet, Offset)? _goal(Stroke k) {
    final now = Offset(stack.left, stack.top);
    if (now != _pagesAt) {
      _pagesAt = now;
      _nearest = null;
      _looked = 0;
    }
    Offset at(int i) => Offset(k.line[i].x, k.line[i].y) * stack.scale;
    for (; _looked < k.line.length && _nearest?.$2 != Offset.zero; _looked++) {
      final to = at(_looked), from = _looked == 0 ? to : at(_looked - 1), steps = ((to - from).distance / 6).ceil();
      for (var i = steps == 0 ? 0 : 1; i <= steps && _nearest?.$2 != Offset.zero; i++) {
        final n = stack.nearest(steps == 0 ? to : Offset.lerp(from, to, i / steps)!);
        if (n != null && n.$2.distanceSquared < (_nearest?.$2.distanceSquared ?? double.infinity)) _nearest = n;
      }
    }
    final n = _nearest;
    if (n == null || n.$2 == Offset.zero) return n;
    if (n.$2.distance > math.max(PagePlaces.gap * stack.scale, 8)) return null;
    // So far that its whole width is on the page.
    final half = k.width / 2 * stack.scale;
    return (n.$1, n.$2 + Offset(n.$2.dx.sign, n.$2.dy.sign) * half);
  }

  Tool get tool => _stroke?.tool ?? reader.tool;

  /// A stroke is there whose tool is no longer the chosen one.
  bool get isLeft => _stroke != null && _stroke!.tool != reader.tool;

  void begin(Offset at) {
    final k = _stroke = Stroke(reader, at);
    _sheet = _nearest = null;
    _looked = 0;
    if (k.tool.marksAlong) {
      // For a question it may begin beside the page.
      final s = _sheet = (k.tool.asks ? stack.nearest(at) : stack.pageAt(at))?.$1;
      if (s == null) return;
      reader.textOf(s.page).then((t) {
        k.text = t;
        if (_stroke == k) _showMarked();
      }, onError: (Object _) {});
    }
    go([at]);
  }

  void go(List<Offset> to) {
    final k = _stroke;
    if (k == null || to.isEmpty) return;
    switch (k.tool) {
      case Tool.pen:
        var longer = false;
        for (final o in to) {
          // In points, from the upper left corner of the pages' area on the screen.
          if (k.write((o / stack.scale).pt)) longer = true;
        }
        if (longer) _showInk(k);
      case Tool.eraser:
        for (final o in to) {
          for (final p in k.way(o)) {
            _erase(k, p);
          }
        }
      case Tool.highlight || Tool.askWords || Tool.askFigure:
        k.at = to.last;
        _showMarked();
      default:
    }
  }

  void _showInk(Stroke k) {
    final goal = _goal(k);
    if (goal == null) return stack.ink.clear();
    stack.ink.draw(
      steady(k.line),
      colour: stack.colours.shown(k.colour),
      width: k.width,
      scale: stack.scale,
      by: goal.$2,
      within: stack.onScreen(goal.$1),
    );
  }

  void _erase(Stroke k, Offset at) {
    final on = stack.pageAt(at);
    if (on == null) return;
    final (s, o) = on;
    for (final a in k.erase(reader.onPage(s.number), s.marks.map.toPage(o), 8 / stack.scale)) {
      s.marks.hide(a.id, true);
    }
  }

  void _showMarked() {
    final k = _stroke, s = _sheet;
    if (k == null || s == null) return;
    final a = k.marked(s.marks.map, stack.onSheet(s, k.from), stack.onSheet(s, k.at));
    s.marks.showNow(a, framed: k.tool == Tool.askFigure ? a : null, scale: stack.scale, rim: 0);
  }

  /// The pen has been lifted.
  void end() {
    final k = _stroke, sheet = _sheet;
    if (k == null) return;
    switch (k.tool) {
      case Tool.pen:
        if (_goal(k) case (final s, final by)?) {
          final map = s.marks.map;
          final line = steady([
            for (final p in k.line) map.toPage(stack.onSheet(s, Offset(p.x, p.y) * stack.scale + by)),
          ]);
          final a = k.ink(line, page: s.number, id: Store.newId());
          // On the page at once; saved when the screen has shown it, so that the next stroke does not wait for that.
          s.marks.ahead(a);
          _unsaved.add(a);
          afterPicture(save);
        }
        stack.ink.clear();
      case Tool.eraser:
        save();
        for (final a in k.erased.values) {
          stack.sheets[a.page]?.marks.hide(a.id, false); // it may have to stay
        }
        reader.erase(k.erased.values);
      case Tool.highlight || Tool.askWords || Tool.askFigure:
        if (sheet != null) _keepMarked(k, sheet).ignore();
      default:
    }
    _over();
  }

  void _over() {
    final left = isLeft;
    _stroke = _sheet = null;
    if (left) onOver();
  }

  Future<void> _keepMarked(Stroke k, Sheet s) async {
    // As it was when the pen was lifted; the text may take a moment to come.
    final from = stack.onSheet(s, k.from), to = stack.onSheet(s, k.at);
    if (k.isTap) {
      // Not meant.
    } else if (k.tool.asks) {
      await reader.askAlong(s.page, s.marks.map, from, to, tool: k.tool);
    } else {
      await reader.highlightAlong(s.page, s.marks.map, from, to, colour: k.colour);
    }
    if (_sheet != s) s.marks.clearNow(); // unless the next one is there already
  }

  final _unsaved = <Annotation>[];

  void save() {
    if (_unsaved.isEmpty) return;
    final all = [..._unsaved];
    _unsaved.clear();
    all.forEach(reader.add);
  }

  /// Forgets the stroke.
  void drop() {
    stack.ink.clear();
    _sheet?.marks.clearNow();
    for (final a in _stroke?.erased.values ?? const <Annotation>[]) {
      stack.sheets[a.page]?.marks.hide(a.id, false);
    }
    _over();
  }
}
