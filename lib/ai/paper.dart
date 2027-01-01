import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageByteFormat, Rect;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:pdfrx/pdfrx.dart';

import '../core/annotation.dart';
import '../core/store.dart';
import '../ui/page_map.dart';
import '../ui/reader_controller.dart';
import 'chat.dart';
import 'prompt.dart';
import 'quotes.dart';

/// Where a passage stands.
typedef Place = ({int page, List<Box> lines});

/// What of a paper's text goes along with a question: all of it, as many pages as fit, or nothing as it is a scan.
enum TextSent { all, some, none }

/// The paper that is open in the reader, as the chat uses it: its text, pictures of its figures, and where a passage stands.
class OpenPaper {
  OpenPaper(this.reader, this.pages);
  final ReaderController reader;
  final List<PdfPage> pages;

  String get doc => reader.docId;
  Store get store => reader.store;
  String get title => store.title(store.doc(doc)!);

  /// Which PDF this is.
  String? get base => store.doc(doc)?.base?.md5;

  /// The page that is being read.
  int get page => pageNow.value;
  set page(int n) => pageNow.value = n;
  final pageNow = ValueNotifier(1);

  final _texts = <int, Future<String>>{};

  /// As it is sent. The library's own text of the page, without the place of each letter.
  Future<String> textOf(int page) =>
      _texts[page] ??= pages[page - 1].loadStructuredText().then((t) => cleanPage(t.fullText));

  /// Null until it is known.
  final sent = ValueNotifier<TextSent?>(null);
  TextSent _sentOf(List<String> texts) => isScan(texts)
      ? TextSent.none
      : texts.fold(0, (n, t) => n + t.length + 20) <= mostLetters
      ? TextSent.all
      : TextSent.some;

  /// Finds out [sent] before the first question. A long book is only read for a question, as that takes long beside the pen; until then it
  /// is not promised that all of its text goes along, or that none does.
  Future<void> measure() async {
    if (sent.value != null) return;
    if (pages.length > 60 && (base == null || store.aiText(base!) == null)) {
      sent.value = TextSent.some;
      return;
    }
    try {
      await texts();
    } catch (_) {
      // Then it is found out with the first question.
    }
  }

  /// The PDF is about to be closed. What a closed one says of its text is not kept.
  void close() => _closed = true;
  bool _closed = false;

  Future<List<String>>? _all;

  /// Page after page, with room in between for the pen and the finger.
  Future<List<String>> texts() => _all ??= _readTexts()
      .then((all) {
        if (!_closed) sent.value = _sentOf(all);
        return all;
      })
      .whenComplete(() => _all = null);

  Future<List<String>> _readTexts() async {
    final md5 = base;
    if (md5 != null) {
      final cached = store.aiText(md5);
      if (cached != null && cached.length == pages.length) return cached;
    }
    final out = <String>[];
    var whole = true;
    for (var n = 1; n <= pages.length; n++) {
      if (_closed) throw StateError('The paper was closed');
      String text;
      try {
        text = await textOf(n);
      } catch (_) {
        text = ''; // a page whose text cannot be read
        whole = false;
      }
      out.add(text);
      await Future<void>.delayed(Duration.zero);
    }
    if (md5 != null && whole && !_closed) store.cacheAiText(md5, out);
    return out;
  }

  /// A scan without text has next to no letters.
  static bool isScan(List<String> texts) => texts.fold(0, (n, t) => n + t.length) < 40 * math.min(texts.length, 5);

  final _squeezed = <int, Future<Squeezed>>{};
  Future<Squeezed> _squeeze(int page) =>
      _squeezed[page] ??= reader.textOf(pages[page - 1]).then((t) => Squeezed(t.text));

  final _places = <(int, String), Future<Place?>>{};

  /// Looks the passage up on that page; if it is not there, in the rest of the paper. Null if it is nowhere.
  Future<Place?> find(int page, String quote) => _places[(page, quote)] ??= _find(page, quote).onError<Object>((_, _) {
    _places.remove((page, quote));
    return null;
  });

  Future<Place?> _find(int page, String quote) async {
    Future<Place?> on(int n) async {
      if (n < 1 || n > pages.length) return null;
      final at = findQuote(quote, await _squeeze(n), n < pages.length ? await _squeeze(n + 1) : null);
      if (at == null) return null;
      return (page: n, lines: (await reader.textOf(pages[n - 1])).between(at.from, at.to).lines);
    }

    if (await on(page) case final found?) return found;
    if (Squeezed(quote).letters.length < 12) return null; // a word or two stands in many places
    // Nearby first, and not through a whole book.
    for (var d = 1; d <= 40; d++) {
      if (await on(page + d) ?? await on(page - d) case final found?) return found;
    }
    return null;
  }

  /// An area of a page as PNG, as sharp as is useful for small print.
  Future<Uint8List> picture(Figure f, {double longest = 1600}) async {
    final page = pages[f.page - 1], r = PageMap.points(page).viewRect(f.box);
    final on = r.intersect(Rect.fromLTWH(0, 0, page.width, page.height));
    if (on.width < 1 || on.height < 1) throw StateError('Not on the page');
    final k = math.min(3.0, longest / math.max(on.width, on.height));
    final image = await page.render(
      x: (on.left * k).round(),
      y: (on.top * k).round(),
      width: math.max(1, (on.width * k).round()),
      height: math.max(1, (on.height * k).round()),
      fullWidth: page.width * k,
      fullHeight: page.height * k,
      backgroundColor: 0xFFFFFFFF,
    );
    if (image == null) throw StateError('Not drawn');
    try {
      final drawn = await image.createImage();
      final png = await drawn.toByteData(format: ImageByteFormat.png);
      drawn.dispose();
      return png!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  /// The whole of a page, for scans.
  Figure whole(int page) {
    final map = PageMap.points(pages[page - 1]);
    return Figure(page, map.pageBox(Rect.fromLTWH(0, 0, map.size.width, map.size.height)), whole: true);
  }
}
