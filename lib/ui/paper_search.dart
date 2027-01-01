import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/annotation.dart';
import '../core/timings.dart';
import 'reader_controller.dart';

/// Finding words in the open paper: what the search bar needs.
abstract class PaperSearch extends ChangeNotifier {
  /// How many places are found so far.
  int get count;

  /// The place shown now, from 0.
  int? get current;
  bool get searching;
  void start(String words);
  void stop();
  void next();
  void previous();
}

/// The search of the library's own viewer.
class ViewerSearch extends PaperSearch {
  ViewerSearch(PdfViewerController viewer) {
    _search = PdfTextSearcher(viewer)..addListener(notifyListeners);
  }

  late final PdfTextSearcher _search;
  PdfViewerPagePaintCallback get paint => _search.pageTextMatchPaintCallback;

  @override
  int get count => _search.matches.length;
  @override
  int? get current => _search.currentIndex;
  @override
  bool get searching => _search.isSearching;
  @override
  void start(String words) => _search.startTextSearch(words);
  @override
  void stop() => _search.resetTextSearch();
  @override
  void next() => _search.goToNextMatch();
  @override
  void previous() => _search.goToPrevMatch();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }
}

/// A place where the words were found: one box per line.
typedef Found = ({int page, List<Box> lines});

/// Goes through the pages one after the other, for the reader that does without the library's viewer.
class TextSearch extends PaperSearch {
  TextSearch({this.wait = const Duration(milliseconds: 500)});

  /// After the last key, so that not every letter starts a search.
  final Duration wait;

  List<PdfPage> pages = const [];
  Future<PageText> Function(PdfPage page) textOf = (page) => page.loadStructuredText().then(PageText.new);

  /// Told to bring a place into view.
  void Function(Found place)? show;

  final found = <Found>[];
  final _words = <int, String>{};
  Timer? _timer;
  int _run = 0;
  bool _searching = false;
  int? _current;

  @override
  int get count => found.length;
  @override
  int? get current => _current;
  @override
  bool get searching => _searching;

  @override
  void start(String words) {
    _timer?.cancel();
    _timer = Timer(wait, () => _go(words.toLowerCase()));
  }

  @override
  void stop() {
    _timer?.cancel();
    _run++;
    _clear();
    _searching = false;
    notifyListeners();
  }

  void _clear() {
    found.clear();
    _current = null;
  }

  Future<void> _go(String words) async {
    final run = ++_run;
    _clear();
    _searching = true;
    notifyListeners();
    for (final page in pages) {
      final n = page.pageNumber;
      try {
        // The words of all pages are kept, the place of each letter only where it is needed.
        final text = _words[n] ??= (await textOf(page)).text.toLowerCase();
        if (run != _run) return;
        if (!text.contains(words)) continue;
        final chars = await textOf(page);
        if (run != _run) return;
        Timings.busy('searching', () {
          for (final m in words.allMatches(text)) {
            if (m.end <= chars.chars.length) found.add((page: n, lines: chars.between(m.start, m.end - 1).lines));
          }
        });
      } catch (_) {
        if (run != _run) return;
        continue; // a page whose text cannot be read
      }
      if (_current == null && found.isNotEmpty) _goTo(0);
      notifyListeners();
    }
    if (run != _run) return;
    _searching = false;
    notifyListeners();
  }

  void _goTo(int i) {
    _current = i;
    notifyListeners();
    show?.call(found[i]);
  }

  @override
  void next() {
    if (found.isNotEmpty) _goTo(((_current ?? -1) + 1) % found.length);
  }

  @override
  void previous() {
    if (found.isNotEmpty) _goTo(((_current ?? 0) - 1) % found.length);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _run++;
    super.dispose();
  }
}
