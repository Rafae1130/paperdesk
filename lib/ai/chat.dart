/// Chats about a paper, kept as records of that paper, so that they sync like everything else about it.
///
/// Unlike marks, nothing is ever edited by two devices: each question and each attempt at an answer is a record of its own with a
/// permanent number, written once by the device where it was made. So answers that came at the same time on two devices both stay.
library;

import 'dart:convert';
import 'dart:math' as math;

import '../core/annotation.dart';
import '../core/records.dart';
import '../core/store.dart';
import 'ai.dart';

/// Record IDs. They begin with `meta:`, so earlier versions of the app keep and pass them on.
abstract final class ChatRec {
  static const chat = 'meta:chat:', message = 'meta:msg:';
}

/// Something of the paper that a question is about.
sealed class Part {
  const Part(this.page);

  /// 1-based, the PDF's own count.
  final int page;
  Map<String, Object?> toJson();

  static Part? fromJson(Object? j) {
    try {
      final m = (j! as Map).cast<String, Object?>(), page = m['p']! as int;
      return switch (m['k']) {
        'words' => Passage(
          page,
          m['t']! as String,
          lines: [for (final l in m['l'] as List? ?? const []) Box.fromJson(l)],
          mark: m['m'] as String?,
        ),
        'figure' => Figure(page, Box.fromJson(m['b']), whole: m['w'] == true),
        _ => null,
      };
    } catch (_) {
      return null; // of a later version
    }
  }
}

/// Words on a page; [mark] is the highlight they came from. The words are kept here too, so that the chat does not need the highlight.
class Passage extends Part {
  const Passage(super.page, this.text, {this.lines = const [], this.mark});
  final String text;
  final List<Box> lines;
  final String? mark;

  @override
  Map<String, Object?> toJson() => {
    'k': 'words',
    'p': page,
    't': text,
    if (lines.isNotEmpty) 'l': [for (final l in lines) l.toJson()],
    'm': ?mark,
  };
}

/// An area of a page, sent as a picture. Only the place is kept; the picture is made from the PDF.
class Figure extends Part {
  const Figure(super.page, this.box, {this.whole = false});
  final Box box;

  /// The page itself was chosen, and nothing marked on it.
  final bool whole;

  @override
  Map<String, Object?> toJson() => {'k': 'figure', 'p': page, 'b': box.toJson(), if (whole) 'w': true};
}

class Question {
  const Question({
    required this.id,
    required this.chat,
    required this.follows,
    required this.at,
    required this.text,
    this.parts = const [],
    this.paper = true,
    this.spoken = false,
    this.base,
  });

  final String id, chat, text;

  /// The message before this one.
  final String? follows;

  /// Milliseconds; always later than what it follows.
  final int at;
  final List<Part> parts;

  /// The text of the paper goes along.
  final bool paper;

  /// It was asked by voice, and the answer is read aloud.
  final bool spoken;

  /// Which PDF it was asked about (its MD5).
  final String? base;

  Map<String, Object?> toJson() => {
    'k': 'q',
    'chat': chat,
    'f': ?follows,
    'at': at,
    't': text,
    if (parts.isNotEmpty) 'parts': [for (final p in parts) p.toJson()],
    'paper': paper,
    if (spoken) 'spoken': true,
    'base': ?base,
  };
}

/// [coming] is only known to the device where it comes in.
enum AnswerState { coming, done, stopped, broken }

/// An attempt at an answer. It is kept however it ended, also if not a word came: [text] is empty then.
class Answer {
  const Answer({
    required this.id,
    required this.chat,
    required this.follows,
    required this.at,
    required this.by,
    this.model,
    this.strength,
    this.text = '',
    this.state = AnswerState.coming,
    this.problem,
    this.sources = const {},
  });

  final String id, chat, text;

  /// The question.
  final String follows;
  final int at;

  /// Which AI, its model, and how long it was to think; null if that was not chosen.
  final String by;
  final String? model, strength;
  final AnswerState state;

  /// Why it broke off.
  final AiProblem? problem;

  /// In a chat about a folder: the papers that went along, by the numbers that the answer names them with. What a paper is called here is
  /// [Doc.content], which is the same on all devices.
  final Map<String, String> sources;

  Answer now(AnswerState state, String text, [AiProblem? problem]) => Answer(
    id: id,
    chat: chat,
    follows: follows,
    at: at,
    by: by,
    model: model,
    strength: strength,
    text: text,
    state: state,
    problem: problem,
    sources: sources,
  );

  Map<String, Object?> toJson() => {
    'k': 'a',
    'chat': chat,
    'f': follows,
    'at': at,
    'by': by,
    'model': ?model,
    'strength': ?strength,
    't': text,
    'state': state.name,
    if (problem case final p?) ...{
      'why': p.message,
      'trouble': p.trouble.name,
      'until': ?p.until?.millisecondsSinceEpoch,
    },
    if (sources.isNotEmpty) 'sources': sources,
  };
}

/// A question with every attempt at an answer.
class Turn {
  Turn(this.question);

  /// Null if it was deleted, or has not arrived yet.
  final Question? question;
  final answers = <Answer>[];

  /// What counts when the talk goes on.
  Answer? get answer =>
      answers.where((a) => a.state == AnswerState.done).lastOrNull ??
      answers.where((a) => a.text.isNotEmpty).lastOrNull;
  int get at => question?.at ?? answers.first.at;

  /// Attempts without a word at a question that is not there, such as one that another device deleted meanwhile. Nothing to show.
  bool get silent => question == null && answers.every((a) => a.text.isEmpty);
}

class Chat {
  Chat(this.doc, this.id, this.turns, {this.name, this.ai, this.model, required this.at});
  final String doc, id;

  /// As changed by the user.
  final String? name;

  /// The AI chosen for it.
  final String? ai, model;

  /// When something was last said.
  final int at;
  final List<Turn> turns;

  String? get last => turns.where((t) => !t.silent).lastOrNull?.let((t) => t.answer?.id ?? t.question?.id);

  String get title {
    if (name case final n? when n.isNotEmpty) return n;
    final q = turns.map((t) => t.question).nonNulls.firstOrNull;
    final from = q == null
        ? turns.map((t) => t.answer?.text).nonNulls.firstOrNull ?? ''
        : q.text.isNotEmpty
        ? q.text
        : switch (q.parts.firstOrNull) {
            Passage(:final text) => text,
            Figure(:final page, :final whole) => whole ? 'Page $page' : 'Figure on page $page',
            null => '',
          };
    final line = from.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.isEmpty
        ? 'New chat'
        : line.length <= 70
        ? line
        : '${line.substring(0, 68).trimRight()}…';
  }

  /// The AI that answered last, or is chosen.
  String? get by => turns.reversed.map((t) => t.answer?.by).nonNulls.firstOrNull ?? ai;

  bool contains(String words) {
    final w = words.toLowerCase();
    bool has(String? s) => s != null && s.toLowerCase().contains(w);
    return has(title) ||
        turns.any(
          (t) =>
              has(t.question?.text) ||
              (t.question?.parts.any((p) => p is Passage && has(p.text)) ?? false) ||
              t.answers.any((a) => has(a.text)),
        );
  }
}

extension<T> on T {
  R let<R>(R Function(T it) f) => f(this);
}

/// The chats in the library.
class ChatBook {
  ChatBook(this.store, {int Function()? now}) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);
  final Store store;
  final int Function() _now;

  final _known = <String, (int, List<Chat>)>{};

  List<({String doc, Rec rec})> _recs(String prefix, {String? docId}) => docId?.startsWith('folder:') == true
      ? store.folders.chatRecords(prefix, doc: docId)
      : [...store.recsWith(prefix, docId: docId), if (docId == null) ...store.folders.chatRecords(prefix)];

  void _put(String doc, String id, Map<String, Object?>? data) =>
      doc.startsWith('folder:') ? store.folders.putChat(doc, id, data) : store.put(doc, id, data);
  Rec? _rec(String doc, String id) => doc.startsWith('folder:')
      ? _recs(id, docId: doc).where((r) => r.rec.id == id).firstOrNull?.rec
      : store.rec(doc, id);

  /// Of one paper, the one used last first.
  List<Chat> of(String doc) {
    final facts = doc.startsWith('folder:') ? store.folders.chatEdits : store.facts(doc), known = _known[doc];
    if (known != null && known.$1 == facts) return known.$2;
    final chats = _read(_recs(ChatRec.chat, docId: doc), _recs(ChatRec.message, docId: doc));
    _known[doc] = (facts, chats);
    return chats;
  }

  /// Of all papers, without those in the trash.
  List<Chat> all() {
    final gone = {
      for (final d in store.docs())
        if (store.isTrashed(d)) d.id,
    };
    return _read(_recs(ChatRec.chat), _recs(ChatRec.message)).where((c) => !gone.contains(c.doc)).toList();
  }

  Chat? chat(String doc, String id) => of(doc).where((c) => c.id == id).firstOrNull;

  static List<Chat> _read(List<({String doc, Rec rec})> heads, List<({String doc, Rec rec})> messages) {
    final turns = <(String doc, String chat), Map<String, Turn>>{};
    final waiting = <(String, Answer)>[];
    for (final (:doc, :rec) in messages) {
      final m = rec.data;
      if (m == null) continue;
      final id = rec.id.substring(ChatRec.message.length);
      try {
        final chat = m['chat']! as String, at = m['at']! as int;
        if (m['k'] == 'q') {
          (turns[(doc, chat)] ??= {})[id] = Turn(
            Question(
              id: id,
              chat: chat,
              follows: m['f'] as String?,
              at: at,
              text: m['t'] as String? ?? '',
              parts: [for (final p in m['parts'] as List? ?? const []) ?Part.fromJson(p)],
              paper: m['paper'] != false,
              spoken: m['spoken'] == true,
              base: m['base'] as String?,
            ),
          );
        } else if (m['k'] == 'a') {
          waiting.add((doc, _answer(id, m)));
        }
      } catch (_) {
        // Written by a later version: kept, not shown.
      }
    }
    for (final (doc, a) in waiting) {
      ((turns[(doc, a.chat)] ??= {})[a.follows] ??= Turn(null)).answers.add(a);
    }
    final head = {
      for (final h in heads)
        if (h.rec.data != null) (h.doc, h.rec.id.substring(ChatRec.chat.length)): h.rec.data!,
    };
    return [
        for (final MapEntry(key: (doc, id), value: t) in turns.entries)
          () {
            for (final turn in t.values) {
              turn.answers.sort((a, b) => a.at != b.at ? a.at - b.at : a.id.compareTo(b.id));
            }
            final list = t.entries.toList()
              ..sort((a, b) => a.value.at != b.value.at ? a.value.at - b.value.at : a.key.compareTo(b.key));
            final h = head[(doc, id)];
            String? text(String key) => h?[key] is String ? h![key]! as String : null;
            return Chat(
              doc,
              id,
              [for (final e in list) e.value],
              name: text('title'),
              ai: text('ai'),
              model: text('model'),
              at: [
                for (final e in list) e.value.at,
                for (final e in list) ...e.value.answers.map((a) => a.at),
              ].reduce(math.max),
            );
          }(),
      ].where((c) => !c.turns.every((t) => t.silent)).toList()
      ..sort((a, b) => b.at != a.at ? b.at - a.at : a.id.compareTo(b.id));
  }

  static Answer _answer(String id, Map<String, Object?> m) => Answer(
    id: id,
    chat: m['chat']! as String,
    follows: m['f']! as String,
    at: m['at']! as int,
    by: m['by'] as String? ?? '',
    model: m['model'] as String?,
    strength: m['strength'] as String?,
    text: m['t'] as String? ?? '',
    state: AnswerState.values.asNameMap()[m['state']] ?? AnswerState.done,
    problem: switch (m['why']) {
      final String why => AiProblem(
        Trouble.values.asNameMap()[m['trouble']] ?? Trouble.broken,
        why,
        until: m['until'] is int ? DateTime.fromMillisecondsSinceEpoch(m['until']! as int) : null,
      ),
      _ => null,
    },
    sources: {
      if (m['sources'] case final Map s)
        for (final MapEntry(:key, :value) in s.entries)
          if (key is String && int.tryParse(key) != null && value is String) key: value,
    },
  );

  /// Later than anything in the chat, also if another device's clock is ahead.
  int _after(Chat? c) => math.max(_now(), (c?.at ?? 0) + 1);

  /// Saves a question, before anything is sent. The first one begins the chat.
  Question ask(
    String doc,
    String chat, {
    required String text,
    required List<Part> parts,
    required bool paper,
    required String ai,
    String? model,
    String? base,
    bool spoken = false,
  }) {
    final before = this.chat(doc, chat);
    final q = Question(
      id: Store.newId(),
      chat: chat,
      follows: before?.last,
      at: _after(before),
      text: text,
      parts: parts,
      paper: paper,
      spoken: spoken,
      base: base,
    );
    store.atomically(() {
      if (_rec(doc, ChatRec.chat + chat)?.data == null) {
        _put(doc, ChatRec.chat + chat, {'k': 'chat', 'ai': ai, 'model': ?model, 'at': q.at});
      }
      _put(doc, ChatRec.message + q.id, q.toJson());
    });
    return q;
  }

  // Answers

  static const _live = 'chat_live:';

  /// Begins another attempt at an answer. Until it is over it is kept on this device only, apart from what syncs: sending the paper's
  /// notes file again with every few words would be work that pen and finger can feel.
  Answer begin(String doc, Question q, {required String by, String? model, String? strength}) {
    final a = Answer(
      id: Store.newId(),
      chat: q.chat,
      follows: q.id,
      at: _after(chat(doc, q.chat)),
      by: by,
      model: model,
      strength: strength,
      sources: {},
    );
    saveComing(doc, a);
    return a;
  }

  void saveComing(String doc, Answer a) =>
      store.setKv(_live + a.id, jsonEncode({'doc': doc, 'id': a.id, 'a': a.toJson()}));

  /// It is over, one way or the other, and is kept with how it ended.
  void finish(String doc, Answer a) => store.atomically(() {
    _put(doc, ChatRec.message + a.id, a.toJson());
    store.dropKv(_live + a.id);
  });

  /// Answers that were coming in when the app ended.
  void recover() {
    for (final MapEntry(:key, :value) in store.kvWith(_live).entries) {
      try {
        final j = jsonDecode(value) as Map;
        final a = _answer(j['id'] as String, (j['a'] as Map).cast());
        final why = a.text.isEmpty ? 'before an answer came' : 'while the answer came in';
        finish(
          j['doc'] as String,
          a.now(AnswerState.broken, a.text, AiProblem(Trouble.broken, 'Paperdesk was closed $why.')),
        );
      } catch (_) {
        store.dropKv(key);
      }
    }
  }

  // The chat itself

  void _change(String doc, String id, Map<String, Object?> fields) {
    final old = _rec(doc, ChatRec.chat + id)?.data ?? {'k': 'chat'};
    _put(doc, ChatRec.chat + id, {...old, ...fields});
  }

  void rename(String doc, String id, String title) => _change(doc, id, {'title': title});
  void choose(String doc, String id, String ai, String? model) => _change(doc, id, {'ai': ai, 'model': model});

  /// Deletes what is known of it here. Something that another device has added meanwhile stays, as a chat with only that.
  void delete(String doc, String id) => store.atomically(() {
    for (final t in chat(doc, id)?.turns ?? const <Turn>[]) {
      for (final m in [?t.question?.id, for (final a in t.answers) a.id]) {
        _put(doc, ChatRec.message + m, null);
      }
    }
    _put(doc, ChatRec.chat + id, null);
  });

  /// Where a highlight was asked about last.
  ({Chat chat, String question})? about(String doc, String mark) {
    for (final c in of(doc)) {
      for (final t in c.turns.reversed) {
        if (t.question?.parts.any((p) => p is Passage && p.mark == mark) ?? false) {
          return (chat: c, question: t.question!.id);
        }
      }
    }
    return null;
  }
}
