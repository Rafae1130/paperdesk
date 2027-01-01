import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:pdfrx/pdfrx.dart';

import '../core/store.dart';
import '../platform/platform.dart';
import '../ui/reader_controller.dart';
import 'ai.dart';
import 'chat.dart';
import 'paper.dart';
import 'privacy.dart';
import 'prompt.dart';
import 'quotes.dart';

/// A paper of the folder as it may be sent. [key] is its [Doc.content].
typedef FolderText = ({String key, String title, List<String> pages});

/// All papers in a folder and its subfolders, as what a chat is about. What needs a page on the screen is never asked of it.
class FolderPaper extends OpenPaper {
  FolderPaper(Store store, this.folder) : super(ReaderController(store, 'folder:$folder'), const []);
  final String folder;

  // For the panel: what was found when the folder was read last.

  /// How many papers there are, and which of them are left out and why.
  int total = 0;
  List<String> excluded = const [];

  /// Those of them that could be sent if their PDF were here.
  List<String> missing = const [];

  /// Empty when nothing is being read.
  String doing = '';
  void Function()? changed;
  void Function(String doc, int page, String quote)? openRef;

  /// Downloads the PDF of a paper.
  Future<void> Function(String doc)? fetch;

  @override
  String get title => store.folders.tree.nameOf(folder);
  @override
  String? get base => null;

  late final _privacy = AiPrivacy(store);

  String? get closed {
    final f = store.folders.tree[folder];
    if (f == null) return 'This folder has been deleted.';
    return _privacy.closedAbove(f) == null ? null : 'This folder is marked "Never send to an AI".';
  }

  List<Doc> _papers() {
    final tree = store.folders.tree, f = tree[folder];
    if (f == null) return const [];
    return [
      for (final d in store.docs())
        if (!store.isTrashed(d) && (tree.of(d.id)?.isIn(f) ?? false)) d,
    ]..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Nothing of a paper with this content may be sent: one that is in the library twice and closed once, or not known here, is closed.
  bool _shut(String key) {
    final all = store.withContent(key);
    return all.every(store.isTrashed) || all.any((d) => _privacy.closed(d.id));
  }

  /// Changes when the papers, or what may be sent of them, do.
  String get state => [for (final d in _papers()) '${d.content} ${d.isHere} ${_privacy.closed(d.id)}'].join('\n');

  int _looks = 0;
  Future<void> _last = Future.value();

  /// Reads the folder for the panel, until [leave].
  Future<void> look() async {
    final n = ++_looks;
    await _read(() => n != _looks);
  }

  void leave() => _looks++;

  bool getting = false;

  /// Downloads what is missing, one after the other, and reads the folder again. [leave] ends it.
  Future<void> getMissing() async {
    final n = ++_looks, all = missing, get = fetch;
    if (get == null) return;
    getting = true;
    try {
      for (final (i, doc) in all.indexed) {
        doing = 'Getting ${i + 1} of ${all.length}';
        changed?.call();
        try {
          await get(doc);
        } catch (_) {
          // It stays on the list of those left out.
        }
        if (n != _looks) break;
      }
    } finally {
      getting = false;
      doing = '';
      changed?.call();
    }
    if (n == _looks) await look();
  }

  /// The text of every paper that may be sent; null if it was [over] before. One reading after the other: the second finds what the first
  /// one has read.
  Future<List<FolderText>?> _read(bool Function() over) {
    final work = _last.then((_) => over() ? null : _readNow(over));
    _last = work.then((_) {}, onError: (_) {});
    return work;
  }

  Future<List<FolderText>?> _readNow(bool Function() over) async {
    final found = <FolderText>[], out = <String>[], away = <String>[], papers = _papers();
    void say(String s) {
      doing = s;
      changed?.call();
    }

    total = papers.length;
    _reads++;
    store.tidyAiText();
    try {
      for (final (i, d) in papers.indexed) {
        say('Reading ${i + 1} of $total');
        final key = d.content, name = store.title(d);
        if (found.any((t) => t.key == key)) continue; // the same paper twice
        if (_shut(key)) {
          out.add('$name: Never send to an AI');
        } else if (!d.isHere) {
          out.add('$name: Not on this device');
          away.add(d.id);
        } else {
          try {
            final pages = store.aiText(key) ?? await _textOf(d, over);
            if (pages == null) return null;
            if (OpenPaper.isScan(pages)) {
              out.add('$name: Scan without text');
            } else {
              found.add((key: key, title: name, pages: pages));
            }
          } catch (_) {
            out.add('$name: The PDF could not be read');
          }
        }
        await _rest();
        if (over()) return null;
      }
      excluded = out;
      missing = away;
      return found;
    } finally {
      say('');
    }
  }

  /// Room for the pen and the finger.
  static Future<void> _rest() => Future.delayed(const Duration(milliseconds: 1));

  Future<List<String>?> _textOf(Doc d, bool Function() over) async {
    final pdf = await PdfDocument.openData(await readFile(d.path!), sourceName: d.path!), pages = <String>[];
    try {
      for (final page in pdf.pages) {
        if (over()) return null;
        pages.add(cleanPage((await page.loadStructuredText()).fullText));
        await _rest();
      }
    } finally {
      await pdf.dispose();
    }
    store.cacheAiText(d.content, pages);
    return pages;
  }

  /// What an AI is told of the talk so far, and the papers that its numbers stand for. An earlier answer may quote or name every paper that
  /// went along with it. If one of them is closed by now, it is not told again. Neither is one in which a number stands for another paper than
  /// before: two devices that went on with the chat without knowing of each other may have given the same one.
  ({List<Turn> turns, Map<String, String> sources}) told(List<Turn> turns) {
    final shut = {
      for (final t in turns)
        for (final a in t.answers) ...a.sources.values,
    }.where(_shut).toSet();
    final out = <Turn>[], all = <String, String>{};
    for (final t in turns) {
      final now = {...all};
      bool fits(Answer a) =>
          a.sources.isNotEmpty &&
          a.sources.entries.every((e) => !shut.contains(e.value) && now.putIfAbsent(e.key, () => e.value) == e.value);
      if (!t.answers.where((a) => a.text.isNotEmpty).every(fits)) continue;
      all.addAll(now);
      out.add(t);
    }
    return (turns: out, sources: all);
  }

  int _reads = 0;
  Object? _untoldOf;
  bool _untold = false;

  /// Whether some of it is not told. For the panel, which asks with every letter that comes: looked up again only after the folder was read,
  /// since that takes a tenth of a second with hundreds of papers.
  bool untold(List<Turn> turns) {
    final now = (turns.firstOrNull?.question?.id, turns.length, _reads);
    if (now != _untoldOf) {
      _untoldOf = now;
      _untold = told(turns).turns.length < turns.length;
    }
    return _untold;
  }

  /// Right before something with these papers in it is sent.
  void _check(Iterable<String> keys, bool Function() stopped) {
    if (stopped()) throw const AiProblem(Trouble.broken, 'Stopped. Nothing more was sent.');
    if (closed case final why?) throw AiProblem(Trouble.closed, '$why Nothing was sent.');
    if (keys.any(_shut)) {
      throw const AiProblem(
        Trouble.closed,
        'A paper of this folder was closed to AIs or deleted just now, so nothing was sent. Ask again to go on without it.',
      );
    }
  }

  /// What is sent for an answer: as many pages as fit, chosen with the help of [plan], which asks the AI for words to look for. Writes
  /// into [answer] which papers went along.
  Future<Talk> prepare(
    Question q,
    Answer answer,
    String? model,
    String? strength,
    List<Turn> turns, {
    required bool Function() stopped,
    required void Function(String) progress,
    required Future<String> Function(Talk) plan,
  }) async {
    _check(const [], stopped);
    final papers = await _read(stopped);
    _check(const [], stopped);
    if (papers == null || papers.isEmpty) {
      throw AiProblem(
        Trouble.refused,
        total == 0
            ? 'There is no paper in this folder yet.'
            : 'None of the papers in this folder can be sent. Above it says why under "left out".',
      );
    }

    // A paper keeps its number for the whole chat, and no other one gets it on this device.
    final (turns: kept, :sources) = told(turns);
    final before = talkBefore(kept);
    final known = {...sources};
    for (final t in turns) {
      for (final a in t.answers) {
        a.sources.forEach((n, key) => known.putIfAbsent(n, () => key));
      }
    }
    var last = known.keys.map(int.parse).fold(0, math.max);
    final numbers = <String, int>{};
    known.forEach((n, key) => numbers.putIfAbsent(key, () => int.parse(n)));
    final texts = {for (final p in papers) numbers[p.key] ?? ++last: p};
    answer.sources.addAll({...sources, for (final MapEntry(key: n, value: p) in texts.entries) '$n': p.key});
    final keys = {...answer.sources.values};
    void check() => _check(keys, stopped);

    String name(int n) => cleanPage(texts[n]!.title).replaceAll(RegExp(r'\s+'), ' ');
    var words = q.text;
    final wanted = <int, Set<int>>{};
    final all = {for (final e in texts.entries) e.key: e.value.pages};
    if (!fits(all.values)) {
      progress('Looking for the right pages …');
      final each = math.min(1200, mostLetters ~/ 2 ~/ texts.length);
      final talk = Talk(
        // Not in the chat itself: an AI that remembers it would take this for a part of it.
        chat: '${q.chat}:search',
        answer: '${answer.id}:search',
        instructions: searchInstructions,
        paper: [
          for (final MapEntry(key: n, value: p) in texts.entries)
            'Paper $n: ${name(n)}; ${p.pages.length} pages\n${p.pages.join('\n').cut(each)}',
        ].join('\n\n'),
        before: before,
        question: Said(q.id, byReader: true, text: questionText(q)),
        model: model, // without the strength: nobody should wait long for a few words
        check: check,
      );
      try {
        final reply = await plan(talk);
        final j = jsonDecode(reply.substring(reply.indexOf('{'), reply.lastIndexOf('}') + 1)) as Map;
        words = [words, ...(j['words'] as List? ?? const []).whereType<String>().take(30)].join(' ');
        for (final p in j['pages'] as List? ?? const []) {
          if (p case {'paper': final int n, 'page': final int page}) (wanted[n] ??= {}).add(page);
        }
        for (final n in (j['papers'] as List? ?? const []).whereType<int>()) {
          wanted[n] ??= {1};
        }
      } on AiProblem catch (e) {
        if (const {Trouble.signIn, Trouble.limit, Trouble.offline, Trouble.closed}.contains(e.trouble)) rethrow;
      } catch (_) {
        // Not in the form that was asked for: the words of the question have to do.
      }
      check();
    }
    final chosen = await choosePagesOfAll(all, words, wanted: wanted);
    return Talk(
      chat: q.chat,
      answer: answer.id,
      instructions: folderInstructions,
      paper: [
        'The papers:',
        for (final MapEntry(key: n, value: p) in texts.entries)
          'Paper $n: ${name(n)} (${p.pages.length} pages${chosen.containsKey(n) ? '' : ', none of them given here'})',
        for (final MapEntry(key: n, value: pages) in chosen.entries)
          '\n[Paper $n]\n${paperText(texts[n]!.title, texts[n]!.pages, pages)}',
      ].join('\n'),
      before: before,
      question: Said(q.id, byReader: true, text: questionText(q)),
      model: model,
      strength: strength,
      check: check,
    );
  }

  /// The entry here of a paper that an answer names, the one in this folder first.
  Doc? entry(String? key) {
    if (key == null) return null;
    final all = [
      for (final d in store.withContent(key))
        if (!store.isTrashed(d)) d,
    ];
    final tree = store.folders.tree, f = tree[folder];
    return all.where((d) => f != null && (tree.of(d.id)?.isIn(f) ?? false)).firstOrNull ?? all.firstOrNull;
  }

  /// Where the passage really stands; [found] is null if the paper's text is not on this device.
  Future<({int page, bool? found})> verify(String key, Ref ref) async {
    var texts = store.aiText(key);
    if (texts == null) {
      await _last; // it may be read just now
      texts = store.aiText(key);
    }
    if (texts == null) return (page: ref.page, found: null);
    final pages = texts;
    bool on(int n) =>
        n >= 1 &&
        n <= pages.length &&
        (ref.quote.isEmpty ||
            findQuote(ref.quote, Squeezed(pages[n - 1]), n < pages.length ? Squeezed(pages[n]) : null) != null);
    if (on(ref.page)) return (page: ref.page, found: true);
    if (Squeezed(ref.quote).letters.length >= 12) {
      for (var by = 1; by <= 40; by++) {
        if (on(ref.page + by)) return (page: ref.page + by, found: true);
        if (on(ref.page - by)) return (page: ref.page - by, found: true);
      }
    }
    return (page: ref.page, found: false);
  }
}

extension on String {
  String cut(int most) => length <= most ? this : substring(0, most);
}

int _size(String page) => page.length + 40;

/// Whether all pages of all papers can go along.
bool fits(Iterable<List<String>> papers, {int most = mostLetters}) =>
    papers.fold(0, (n, p) => n + p.fold(0, (n, t) => n + _size(t))) <= most;

/// The pages that go along, by paper. All of them if they fit. Otherwise those with the words of [question], of which rare ones count more,
/// and the [wanted] ones before them; in turns, so that no paper takes the room of the others.
Future<Map<int, List<int>>> choosePagesOfAll(
  Map<int, List<String>> papers,
  String question, {
  int most = mostLetters,
  Map<int, Set<int>> wanted = const {},
}) async {
  if (fits(papers.values, most: most)) {
    return papers.map((n, p) => MapEntry(n, [for (var i = 1; i <= p.length; i++) i]));
  }
  final words = {for (final m in RegExp(r'[\p{L}\p{N}]{3,}', unicode: true).allMatches(question.toLowerCase())) m[0]!}
      .toList();
  final pages = <({int paper, int page, int size, List<int> words})>[], on = List.filled(words.length, 0);
  for (final MapEntry(key: n, value: texts) in papers.entries) {
    for (final (i, t) in texts.indexed) {
      final low = t.toLowerCase();
      final has = [
        for (var w = 0; w < words.length; w++)
          if (low.contains(words[w])) w,
      ];
      for (final w in has) {
        on[w]++;
      }
      pages.add((paper: n, page: i + 1, size: _size(t), words: has));
      if (pages.length % 40 == 0) await FolderPaper._rest();
    }
  }
  final score = {
    for (final p in pages)
      p:
          p.words.fold(0.0, (sum, w) => sum + pages.length / on[w]) +
          ((wanted[p.paper]?.contains(p.page) ?? false) ? 1e6 : 0),
  };
  final queues = [
    for (final n in papers.keys)
      [
        for (final p in pages)
          if (p.paper == n) p,
      ]..sort((a, b) => score[b] != score[a] ? score[b]!.compareTo(score[a]!) : a.page - b.page),
  ]..sort((a, b) => a.isEmpty || b.isEmpty ? a.length - b.length : score[b.first]!.compareTo(score[a.first]!));
  final out = <int, List<int>>{}, cap = papers.length == 1 ? most : most * 2 ~/ 3;
  var room = most;
  final used = <int, int>{};
  for (var turn = 0; queues.any((q) => turn < q.length); turn++) {
    for (final q in queues) {
      if (turn >= q.length) continue;
      final p = q[turn], has = used[p.paper] ?? 0;
      if (p.size > room || has + p.size > cap) continue;
      used[p.paper] = has + p.size;
      room -= p.size;
      (out[p.paper] ??= []).add(p.page);
    }
  }
  for (final pages in out.values) {
    pages.sort();
  }
  return {for (final n in papers.keys) n: ?out[n]};
}
