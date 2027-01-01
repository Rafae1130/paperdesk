import 'dart:async';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/annotation.dart';
import '../core/records.dart';
import '../core/store.dart';
import '../core/timings.dart';
import 'page_map.dart';
import 'page_text.dart';

export 'page_text.dart';

enum Tool { browse, highlight, pen, text, note, eraser }

typedef _Edit = ({String id, Map<String, Object?>? before, Map<String, Object?>? after});

/// The open paper: its marks, the active tool and undo. Every change is saved as it is made.
class ReaderController extends ChangeNotifier {
  ReaderController(this.store, this.docId) {
    Timings.busy('arranging the marks', _readAll);
    _sub = store.changes.where((id) => id == docId).listen((_) {
      if (store.revision(docId) == _seen) return; // an edit made here, or only news about the file
      Timings.busy('arranging the marks', _catchUp);
      notifyListeners();
    });
  }

  static const highlightColours = [0x66FFD600, 0x6600E676, 0x6640C4FF, 0x66FF80AB, 0x66FF9100];
  static const inkColours = [0xFFD32F2F, 0xFF1565C0, 0xFF2E7D32, 0xFF000000, 0xFF6A1B9A];

  final Store store;
  final String docId;
  late final StreamSubscription<String> _sub;

  /// From bottom to top; a tap takes the topmost.
  final _byPage = <int, List<Annotation>>{};
  List<Annotation> onPage(int page) => _byPage[page] ?? const [];

  /// The topmost mark at [p], or one no farther away than [reach], in points.
  Annotation? markAt(int page, Pt p, double reach) => onPage(page).reversed.where((a) => a.hit(p, reach)).firstOrNull;
  List<Annotation> get all => [for (final page in _byPage.keys.toList()..sort()) ..._byPage[page]!];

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
      if (a != null) _byPage.putIfAbsent(a.page, () => []).add(a);
    }
    for (final marks in _byPage.values) {
      mergeSort(marks, compare: (a, b) => _layer(a) - _layer(b)); // keeps the order in time within a layer
    }
  }

  /// Shows what others wrote since: another device, or something else in this app.
  void _catchUp() {
    final ids = store.writtenSince(docId, _seen);
    _seen = store.revision(docId);
    for (final id in ids) {
      final r = store.rec(docId, id);
      if (r != null) _show(r, r.deleted ? null : _load(r));
    }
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
    if (before != null) _byPage[before.page] = [...onPage(before.page).where((a) => a.id != saved.id)];
    if (saved.deleted) return;
    _known[saved.id] = (clock: saved.clock, mark: now);
    if (now == null) return;
    // Above all that are in a lower layer, or older and in the same one. An edit made here is the newest.
    bool under(Annotation a) =>
        _layer(a) < _layer(now) || _layer(a) == _layer(now) && _known[a.id]!.clock.compareTo(saved.clock) < 0;
    final marks = [...onPage(now.page)];
    _byPage[now.page] = marks..insert(marks.lastIndexWhere(under) + 1, now);
  }

  // Tool

  Tool _tool = Tool.browse;
  Tool get tool => _tool;
  set tool(Tool t) {
    _tool = t;
    _selectedId = null;
    notifyListeners();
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
      update(s.recoloured(c));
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

  /// A tap on [a], or beside all marks, while browsing. The first one selects; one more on the same mark is for [edit].
  void tap(Annotation? a, {required bool Function(Annotation a) isLow, required void Function(Annotation a) edit}) {
    if (a == null) {
      if (_selectedId != null) select(null);
    } else if (a.id == _selectedId) {
      edit(a);
    } else {
      selectionLow = isLow(a);
      select(a);
    }
  }

  // Edits

  final _undo = <List<_Edit>>[], _redo = <List<_Edit>>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void add(Annotation a) => _commit([(id: a.id, before: null, after: a.toJson())], a);
  void update(Annotation a) => _commit([(id: a.id, before: store.rec(docId, a.id)?.data, after: a.toJson())], a);
  void remove(Iterable<Annotation> gone) =>
      _commit([for (final a in gone) (id: a.id, before: store.rec(docId, a.id)?.data, after: null)]);

  void _commit(List<_Edit> edits, [Annotation? shown]) {
    if (edits.isEmpty) return;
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

  void undo() {
    if (_undo.isEmpty) return;
    final edits = _undo.removeLast();
    _save([for (final e in edits.reversed) (e.id, e.before)]);
    _redo.add(edits);
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty) return;
    final edits = _redo.removeLast();
    _save([for (final e in edits) (e.id, e.after)]);
    _undo.add(edits);
    notifyListeners();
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

  void highlight(int page, List<Box> lines, String text, {int? colour}) {
    if (lines.isEmpty) return;
    final mark = Highlight(id: Store.newId(), page: page, color: colour ?? highlightColour, lines: lines, text: text);
    _closed ? store.put(docId, mark.id, mark.toJson()) : add(mark);
  }

  /// Marks what lies between two places on a page, as [map] shows it now. The page's text may still be on its way, and the paper may
  /// be closed before it comes: the highlight is saved all the same.
  Future<void> highlightAlong(PdfPage page, PageMap map, Offset from, Offset to, {required int colour}) {
    Future<void> work() async {
      PageText? text;
      try {
        text = await textOf(page);
      } catch (_) {
        // A page whose text cannot be read is marked by area instead.
      }
      final m = map.marked(text, from, to);
      if (m != null) highlight(page.pageNumber, m.lines, m.text, colour: colour);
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
    super.dispose();
  }
}
