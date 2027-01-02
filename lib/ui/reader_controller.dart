import 'dart:async';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/annotation.dart';
import '../core/problem_log.dart';
import '../core/records.dart';
import '../core/store.dart';
import '../core/timings.dart';
import '../live/drawn_now.dart';
import '../live/live_papers.dart';
import 'page_map.dart';
import 'page_text.dart';

export 'page_text.dart';

/// The last two mark something for a question to an AI.
enum Tool { browse, highlight, pen, text, note, eraser, askWords, askFigure }

extension HowToolsWork on Tool {
  /// With these the pen, or whatever draws, never scrolls.
  bool get draws => switch (this) {
    Tool.pen || Tool.highlight || Tool.eraser || Tool.askWords || Tool.askFigure => true,
    Tool.browse || Tool.text || Tool.note => false,
  };

  /// For a question, and by a finger too, even where a pen is in use.
  bool get asks => this == Tool.askWords || this == Tool.askFigure;

  /// Has colours to choose from.
  bool get coloured => this == Tool.highlight || this == Tool.pen || this == Tool.text;

  /// Marks from one place to another.
  bool get marksAlong => this == Tool.highlight || asks;
}

class _Edit {
  _Edit(this.id, {this.before, this.after});
  final String id;
  final Map<String, Object?>? before, after;

  /// Another device, or something else in the app, has written this mark since. Then it is no longer this edit's to take back.
  bool stale = false;
}

/// The open paper: its marks, the active tool and undo. Every change is saved as it is made.
class ReaderController extends ChangeNotifier {
  /// With [live] the user's other devices see here what is being drawn there, and the other way round.
  ReaderController(this.store, this.docId, {LivePapers? live}) : telling = DrawnHere(live, docId) {
    Timings.busy('arranging the marks', _readAll);
    _sub = store.changes.where((id) => id == docId).listen((_) => _look());
    _news = live?.drawn.listen(_drawnThere);
  }

  void _look() {
    if (store.revision(docId) == _seen) return; // an edit made here, or only news about the file
    Timings.busy('arranging the marks', _catchUp);
    notifyListeners();
  }

  static const highlightColours = [0x66FFD600, 0x6600E676, 0x6640C4FF, 0x66FF80AB, 0x66FF9100];
  static const inkColours = [0xFFD32F2F, 0xFF1565C0, 0xFF2E7D32, 0xFF000000, 0xFF6A1B9A];

  final Store store;
  final String docId;
  late final StreamSubscription<String> _sub;
  late final StreamSubscription<DrawnNews>? _news;

  /// For what is being drawn here right now, and there. The screen listens to [coming] by itself: it changes many times a second.
  final DrawnHere telling;
  final coming = DrawnThere();

  void _drawnThere(DrawnNews n) {
    final what = n.what;
    if (what == null) return coming.dropAllOf(n.device);
    if (n.docId != docId) return;
    _look(); // what was written there before
    if (_known.containsKey(what['id'])) return;
    try {
      Timings.busy('a stroke of another device', () => coming.take(n.device, what));
    } catch (e) {
      debugPrint('Cannot show what is being drawn: $e'); // a later version
    }
  }

  /// From bottom to top; a tap takes the topmost.
  final _byPage = <int, List<Annotation>>{};
  List<Annotation> onPage(int page) {
    if (_rough.contains(page)) _measure(page);
    return _byPage[page] ?? const [];
  }

  /// A page of the open PDF as it is shown; null until it is open.
  PageMap? Function(int page)? mapOf;

  /// The pages with a text that got words where the page was not known ([TextBox.measured]).
  final _rough = <int>{};
  void _measure(int page) {
    final map = mapOf?.call(page);
    if (map == null) return;
    _rough.remove(page);
    _byPage[page] = [
      for (final a in _byPage[page] ?? const <Annotation>[])
        if (a is TextBox && !a.measured)
          (_known[a.id] = (clock: _known[a.id]!.clock, mark: _fitted(a, map))).mark
        else
          a,
    ];
  }

  static TextBox _fitted(TextBox a, PageMap map) =>
      a.withText(a.text, map.boxFor(map.viewRect(a.box).topLeft, a.text, a.fontSize));

  /// The topmost mark at [p], or one no farther away than [reach], in points.
  Annotation? markAt(int page, Pt p, double reach) => onPage(page).reversed.where((a) => a.hit(p, reach)).firstOrNull;
  List<Annotation> get all => [for (final page in _byPage.keys.toList()..sort()) ...onPage(page)];

  final _known = <String, ({String clock, Annotation? mark})>{};

  /// The store's revision that the marks here show.
  int _seen = -1;

  /// The marks that the PDF's own pages show already. They are not drawn again, and cannot be chosen.
  Set<String> _printed = const {};
  set printed(Set<String> ids) {
    _printed = ids;
    _byPage.clear();
    _known.clear();
    _readAll();
    notifyListeners();
  }

  Annotation? _load(Rec r) {
    if (_printed.contains(r.id)) return null;
    try {
      return Annotation.fromJson(r.id, r.data!);
    } catch (e) {
      debugPrint('Cannot show ${r.id}: $e');
      return null;
    }
  }

  /// Once, when the paper is opened. After that only marks that were written are read: on a paper full of handwriting, going through
  /// all of them took long enough to hold up the pen or a finger.
  void _readAll() {
    _seen = store.revision(docId);
    final recs = store.recs(docId).where((r) => !r.deleted && !Meta.isMeta(r.id)).toList()
      ..sort((a, b) => a.clock.compareTo(b.clock));
    for (final r in recs) {
      final a = _load(r);
      _known[r.id] = (clock: r.clock, mark: a);
      if (a is TextBox && !a.measured) _rough.add(a.page);
      if (a != null) _byPage.putIfAbsent(a.page, () => []).add(a);
    }
    for (final marks in _byPage.values) {
      mergeSort(marks, compare: (a, b) => _layer(a) - _layer(b)); // keeps the order in time within a layer
    }
  }

  /// Shows what others wrote since: another device, or something else in this app.
  void _catchUp() {
    final ids = store.writtenSince(docId, _seen);
    for (final e in [..._undo, ..._redo].expand((edits) => edits)) {
      if (ids.contains(e.id)) e.stale = true;
    }
    _seen = store.revision(docId);
    for (final id in ids) {
      final r = store.rec(docId, id);
      if (r != null) _show(r, r.deleted ? null : _load(r));
    }
    coming.drop(ids); // in the same step, so that none is missing for a moment or seen twice
    // Another device may have deleted it.
    if (_selectedId != null && selected == null) _selectedId = null;
  }

  /// Highlights go below everything and note icons on top, so none hides another from the eye or the finger.
  static int _layer(Annotation a) => switch (a) {
    Highlight() => 0,
    Ink() || TextBox() => 1,
    Note() => 2,
  };

  /// Shows one mark as it was [saved], where [_readAll] would show it too.
  void _show(Rec saved, Annotation? now) {
    final before = _known.remove(saved.id)?.mark;
    // New lists, so that whoever holds the old one notices.
    if (before != null) _byPage[before.page] = [..._byPage[before.page]!.where((a) => a.id != saved.id)];
    if (saved.deleted) return;
    _known[saved.id] = (clock: saved.clock, mark: now);
    if (now == null) return;
    if (now is TextBox && !now.measured) _rough.add(now.page);
    // Above all that are in a lower layer, or older and in the same one. An edit made here is the newest.
    bool under(Annotation a) =>
        _layer(a) < _layer(now) || _layer(a) == _layer(now) && _known[a.id]!.clock.compareTo(saved.clock) < 0;
    final marks = [...?_byPage[now.page]];
    _byPage[now.page] = marks..insert(marks.lastIndexWhere(under) + 1, now);
  }

  // Tool

  Tool _tool = Tool.browse;
  Tool get tool => _tool;
  set tool(Tool t) {
    if (!_tool.asks) _before = _tool;
    _tool = t;
    _selectedId = null;
    notifyListeners();
  }

  /// Whether the bar with the colours of the tool in use is put away, into the button of the tool.
  bool get folded => _folded && _tool.coloured;
  bool _folded = false;

  /// For the button of a tool. Once more on the one in use, it puts that bar away or brings it back; any other tool begins with its bar.
  void press(Tool t) {
    _folded = t == _tool && selected == null && !_folded;
    tool = t;
  }

  // For a question: a part of the page is marked once, then the tool from before is back

  Tool _before = Tool.browse;
  void stopAsking() {
    if (_tool.asks) tool = _before;
  }

  /// Hears what was marked: [lines] on a page with their words, or without any an area of it.
  void Function(int page, List<Box> lines, String text)? onAsked;

  /// Takes what lies between two places on a page, as [map] shows it now. If nothing does, the user can try again.
  Future<void> askAlong(PdfPage page, PageMap map, Offset from, Offset to, {required Tool tool}) async {
    PageText? text;
    try {
      if (tool == Tool.askWords) text = await textOf(page);
    } catch (_) {
      // Its area then, as a picture.
    }
    if (_closed || _tool != tool) return;
    final m = tool == Tool.askFigure ? map.area(from, to) : map.marked(text, from, to, words: true);
    if (m == null || m.lines.isEmpty) return;
    stopAsking();
    onAsked?.call(page.pageNumber, m.lines, m.text);
  }

  int _highlight = 0, _ink = 0;
  bool get _marksHighlights => selected is Highlight || (selected == null && _tool == Tool.highlight);
  List<int> get colours => _marksHighlights ? highlightColours : inkColours;
  int get highlightColour => highlightColours[_highlight];
  int get inkColour => inkColours[_ink];
  int get colour => selected?.color ?? (_marksHighlights ? highlightColour : inkColour);

  void pickColour(int c) {
    if (highlightColours.contains(c)) {
      _highlight = highlightColours.indexOf(c);
    } else {
      _ink = inkColours.indexOf(c);
    }
    if (selected case final s?) {
      if (current(s) case final now?) update(now.recoloured(c));
    } else {
      notifyListeners();
    }
  }

  /// Whether the selected mark is so low on the screen that the options should go to the top.
  bool selectionLow = false;

  double penWidth = 1.5;
  void setPenWidth(double w) {
    penWidth = w;
    notifyListeners();
  }

  /// Set once a stylus touches the screen: from then on, in every paper, fingers scroll and only the stylus draws.
  static bool stylusSeen = false;

  String? _selectedId;
  Annotation? get selected => _known[_selectedId]?.mark;
  void select(Annotation? a) {
    _selectedId = a?.id;
    notifyListeners();
  }

  /// A tap on [a], or beside all marks, while browsing. The first one selects; one more on the same mark is for [edit]. A note shows
  /// nothing of its words on the page, so it opens at once.
  void tap(Annotation? a, {required bool Function(Annotation a) isLow, required void Function(Annotation a) edit}) {
    if (a == null) {
      if (_selectedId != null) select(null);
    } else if (a.id == _selectedId) {
      edit(a);
    } else {
      selectionLow = isLow(a);
      select(a);
      if (a is Note) edit(a);
    }
  }

  // Edits

  final _undo = <List<_Edit>>[], _redo = <List<_Edit>>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void add(Annotation a) => _commit([_Edit(a.id, after: a.toJson())], a);
  void update(Annotation a) => _commit([_Edit(a.id, before: store.rec(docId, a.id)?.data, after: a.toJson())], a);
  void remove(Iterable<Annotation> gone) =>
      _commit([for (final a in gone) _Edit(a.id, before: store.rec(docId, a.id)?.data)]);

  /// Deletes what the eraser went over, but not what another device has made of it since: the user has not seen that.
  void erase(Iterable<Annotation> gone) {
    if (store.revision(docId) != _seen) _catchUp();
    final same = [
      for (final a in gone)
        if (identical(_known[a.id]?.mark, a)) a,
    ];
    remove(same);
    if (same.length == gone.length) return;
    notifyListeners();
    onKept?.call();
  }

  /// As it is now: another device may have changed [a] since it was shown, or deleted it.
  Annotation? current(Annotation a) {
    final r = store.rec(docId, a.id), shown = _known[a.id];
    if (r == null || r.deleted) return null;
    if (shown?.clock == r.clock) return shown!.mark;
    final now = _load(r);
    if (now is! TextBox || now.measured) return now;
    final map = mapOf?.call(now.page);
    return map == null ? now : _fitted(now, map);
  }

  void _commit(List<_Edit> edits, [Annotation? shown]) {
    if (edits.isEmpty) return;
    problems.doing(Doing.marks);
    if (_closed) {
      for (final e in edits) {
        store.put(docId, e.id, e.after);
      }
      return;
    }
    _save([for (final e in edits) (e.id, e.after)], shown);
    _undo.add(edits);
    _redo.clear();
    notifyListeners();
  }

  void _save(List<(String id, Map<String, Object?>? data)> edits, [Annotation? shown]) =>
      Timings.busy('saving a mark', () {
        if (store.revision(docId) != _seen) _catchUp();
        final saved = store.atomically(() => [for (final (id, data) in edits) store.put(docId, id, data)]);
        for (final r in saved) {
          _show(r, r.deleted ? null : shown ?? _load(r));
        }
        _seen = store.revision(docId);
        if (_selectedId != null && selected == null) _selectedId = null;
      });

  /// Hears that something could not be undone, or done again, as another device has changed it since.
  VoidCallback? onKept;

  void undo() => _turn(_undo, _redo, (e) => e.before);
  void redo() => _turn(_redo, _undo, (e) => e.after);

  /// Takes back the last of [from]. What another device has made of a mark since is not touched.
  void _turn(List<List<_Edit>> from, List<List<_Edit>> to, Map<String, Object?>? Function(_Edit e) now) {
    if (from.isEmpty) return;
    if (store.revision(docId) != _seen) _catchUp();
    final edits = from.removeLast(), free = edits.where((e) => !e.stale).toList();
    if (free.isNotEmpty) {
      _save([for (final e in free) (e.id, now(e))]);
      to.add(free);
    }
    notifyListeners();
    if (free.length < edits.length) onKept?.call();
  }

  // Page text, for highlighting

  /// Of the pages used last: the texts of a whole book, with a place for each letter, take too much memory.
  final _texts = <int, Future<PageText>>{};
  Future<PageText> textOf(PdfPage page) {
    final known = _texts.remove(page.pageNumber);
    if (known == null && _texts.length >= 20) _texts.remove(_texts.keys.first);
    return _texts[page.pageNumber] =
        known ??
        page.loadStructuredText().then(PageText.new).onError<Object>((e, s) {
          _texts.remove(page.pageNumber)?.ignore();
          Error.throwWithStackTrace(e, s);
        });
  }

  void highlight(int page, List<Box> lines, String text, {int? colour, String? id}) {
    if (lines.isEmpty) return;
    add(Highlight(id: id ?? Store.newId(), page: page, color: colour ?? highlightColour, lines: lines, text: text));
  }

  /// Marks what lies between two places on a page, as [map] shows it now. The page's text may still be on its way, and the paper may
  /// be closed before it comes: the highlight is saved all the same, under this [id].
  Future<void> highlightAlong(
    PdfPage page,
    PageMap map,
    Offset from,
    Offset to, {
    required int colour,
    required String id,
  }) {
    Future<void> work() async {
      PageText? text;
      try {
        text = await textOf(page);
      } catch (_) {
        // A page whose text cannot be read is marked by area instead.
      }
      final m = map.marked(text, from, to);
      if (m == null || m.lines.isEmpty) return telling.off(id);
      highlight(page.pageNumber, m.lines, m.text, colour: colour, id: id);
    }

    final job = work();
    _late.add(job);
    return job.whenComplete(() => _late.remove(job));
  }

  final _late = <Future<void>>{};

  /// Done when every highlight has its words. Until then the PDF must stay open: a closed one has no text, and says so without an error.
  Future<void> get settled => Future.wait([..._late]);

  bool _closed = false;

  @override
  void dispose() {
    _closed = true;
    _sub.cancel();
    _news?.cancel();
    telling.close();
    coming.dispose();
    super.dispose();
  }
}
