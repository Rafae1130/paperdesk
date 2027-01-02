import 'dart:async';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

import '../core/folders.dart';
import '../core/problem_log.dart';
import '../core/store.dart';
import 'ai.dart';
import 'chat.dart';
import 'folder_paper.dart';
import 'paper.dart';
import 'privacy.dart';
import 'prompt.dart';
import 'voice/voice.dart';
import 'voice_chat.dart';

/// An answer that is coming in.
class Coming {
  Coming(this.doc, this.answer);

  /// A paper or a folder.
  final String doc;
  Answer answer;

  /// What is being done until the first word is there.
  late String doing = doc.startsWith('folder:') ? 'Reading the papers …' : 'Reading the paper …';
  String _without = '';
  StreamSubscription<String>? _words;
  Completer<void>? _done;
  bool _over = false;
}

/// The chats, and the answers that are coming in. Belongs to the app and not to the panel: an answer goes on when the paper is closed.
class AiChats extends ChangeNotifier {
  AiChats(this.store, this.ais, {this.device}) : book = ChatBook(store), privacy = AiPrivacy(store) {
    book.recover();
    _seen = {for (final d in store.docs()) d.id: store.facts(d.id)};
    _sub = store.changes.listen(_changed);
    _spreadSoon();
  }

  /// Talking instead of writing.
  late final voice = VoiceChat(this, device?.call());
  final Voice? Function()? device;

  final Store store;
  final List<Ai> ais;
  final ChatBook book;
  final AiPrivacy privacy;
  late final StreamSubscription<String> _sub;
  late final Map<String, int> _seen;
  Timer? _spread;

  /// Marks are written all the time and change nothing here.
  void _changed(String doc) {
    if (doc == Folders.changed) return notifyListeners();
    final facts = store.facts(doc);
    if (_seen[doc] == facts) return;
    _seen[doc] = facts;
    _spreadSoon();
    notifyListeners();
  }

  void _spreadSoon() {
    _spread?.cancel();
    _spread = Timer(const Duration(seconds: 2), privacy.spread);
  }

  Ai ai(String? id) => ais.where((a) => a.id == id).firstOrNull ?? ais.first;

  // What is remembered on this device

  static const _last = 'chat_ai',
      _model = 'chat_model:',
      _strength = 'chat_strength:',
      _open = 'chat_open:',
      _draft = 'chat_draft:',
      _panel = 'chat_panel',
      _spot = 'chat_spot',
      _size = 'chat_size';

  /// The AI for a new chat: the one chosen last, if it can be used here.
  Ai get usual {
    final last = ai(store.kv(_last));
    return last.missing == null ? last : ais.firstWhere((a) => a.missing == null, orElse: () => ais.first);
  }

  /// The model that was chosen last, if it is still offered; null for the one that is preset.
  String? modelOf(Ai a) {
    final id = store.kv(_model + a.id), all = a.models;
    return all.isEmpty || all.any((m) => m.id == id) ? id : null;
  }

  /// The model that answers the next question, as far as the list is known.
  AiModel? modelNow(Ai a) {
    final id = modelOf(a);
    return a.models.where((m) => id == null || m.id == id).firstOrNull;
  }

  /// The strength that was chosen last, if the model of now has it; otherwise the model's usual one.
  String? strengthOf(Ai a) {
    final m = modelNow(a), s = store.kv(_strength + a.id);
    return m != null && m.strengths.contains(s) ? s : m?.usual;
  }

  void remember(Ai a, String? model) {
    store.setKv(_last, a.id);
    if (model != null) store.setKv(_model + a.id, model);
    notifyListeners();
  }

  /// Null for what the maker of the AI presets.
  void setStrength(Ai a, String? strength) {
    strength == null ? store.dropKv(_strength + a.id) : store.setKv(_strength + a.id, strength);
    notifyListeners();
  }

  /// The chat that was open last in a paper; null for a new one that nothing was said in.
  String? lastOpen(String doc) => store.kv(_open + doc) ?? book.of(doc).firstOrNull?.id;
  void setOpen(String doc, String chat) {
    if (store.kv(_open + doc) != chat) store.setKv(_open + doc, chat);
  }

  String? draft(String doc) => store.kv(_draft + doc);
  void setDraft(String doc, String? text) =>
      text == null ? store.dropKv(_draft + doc) : store.setKv(_draft + doc, text);

  /// Where the chat was put on the screen, as [SidePanel.spot] has it; null at the right edge.
  Offset? get spot {
    final at = (store.kv(_spot) ?? '').split(' ').map(double.tryParse).nonNulls.toList();
    return at.length == 2 ? Offset(at[0].clamp(0, 1).toDouble(), at[1].clamp(0, 1).toDouble()) : null;
  }

  set spot(Offset? to) {
    to == null ? store.dropKv(_spot) : store.setKv(_spot, '${to.dx} ${to.dy}');
    notifyListeners();
  }

  /// How large the user has made the chat: its width, and its height away from the edge. Null where that was never changed.
  ({double? width, double? high}) get size {
    final at = (store.kv(_size) ?? '').split(' ').map(double.tryParse).toList();
    return (width: at.first, high: at.length > 1 ? at[1] : null);
  }

  void resize(double width, double? high) {
    store.setKv(_size, '$width ${high ?? size.high ?? ''}');
    notifyListeners();
  }

  bool get panelOpen => store.kv(_panel) == '1';
  set panelOpen(bool on) => store.setKv(_panel, on ? '1' : '0');

  // Asking

  /// By chat. One at a time in each.
  final coming = <String, Coming>{};

  void _check(OpenPaper paper) {
    if (paper is FolderPaper ? paper.closed : privacy.why(paper.doc) case final why?) {
      throw AiProblem(Trouble.closed, '$why Nothing was sent.');
    }
  }

  /// Saves the question and gets an answer to it. Throws, without having saved anything, if nothing of this paper may be sent.
  Future<void> ask(
    OpenPaper paper,
    String chat, {
    required String text,
    required List<Part> parts,
    required bool whole,
    required Ai by,
    bool spoken = false,
  }) {
    _check(paper);
    problems.doing(Doing.asks);
    final q = book.ask(
      paper.doc,
      chat,
      text: text,
      parts: parts,
      paper: whole,
      ai: by.id,
      model: modelOf(by),
      base: paper.base,
      spoken: spoken,
    );
    setOpen(paper.doc, chat);
    return answer(paper, q, by: by);
  }

  /// Another attempt at an answer.
  Future<void> answer(OpenPaper paper, Question q, {required Ai by}) async {
    if (coming.containsKey(q.chat)) return;
    // Settled now, as the list of models may change until the question goes out, and the talk too: what another device asked and this one
    // hears of only then was not on the screen when the user pressed "Send".
    final doc = paper.doc, model = modelOf(by) ?? modelNow(by)?.id, strength = strengthOf(by), before = _before(doc, q);
    final c = coming[q.chat] = Coming(doc, book.begin(doc, q, by: by.id, model: model, strength: strength));
    notifyListeners();
    try {
      if (by.missing case final why?) throw AiProblem(Trouble.missing, why);
      _check(paper);
      final talk = paper is FolderPaper
          ? await paper.prepare(
              q,
              c.answer,
              model,
              strength,
              before,
              stopped: () => c._over,
              plan: (talk) => _plan(by, talk, c),
              progress: (s) {
                c.doing = s;
                notifyListeners();
              },
            )
          : await _talk(paper, q, c, before, model, strength);
      if (c._over) return;
      c.doing = 'Waiting for ${by.name} …${c._without}';
      notifyListeners();
      var saved = DateTime.now();
      final done = Completer<void>();
      c._words = by
          .answer(talk)
          .listen(
            (w) {
              problems.doing(Doing.answers);
              c.answer = c.answer.now(AnswerState.coming, c.answer.text + w);
              final now = DateTime.now();
              if (now.difference(saved) > const Duration(milliseconds: 1500)) {
                saved = now;
                book.saveComing(doc, c.answer);
              }
              _soon();
            },
            onError: done.completeError,
            onDone: done.complete,
            cancelOnError: true,
          );
      c._done = done;
      await done.future;
      if (c.answer.text.isEmpty) throw const AiProblem(Trouble.broken, 'The answer came back empty. Try again.');
      _finish(c, AnswerState.done);
    } catch (e, s) {
      if (e is! AiProblem) problems.error(e, s);
      _finish(
        c,
        AnswerState.broken,
        e is AiProblem ? e : const AiProblem(Trouble.broken, 'The question could not be sent. Try again.'),
      );
    }
  }

  /// An answer that is not for the reader. "Stop" ends it too.
  Future<String> _plan(Ai ai, Talk talk, Coming c) async {
    final done = c._done = Completer<void>(), text = StringBuffer();
    c._words = ai
        .answer(talk)
        .listen(text.write, onError: done.completeError, onDone: done.complete, cancelOnError: true);
    try {
      await done.future;
    } finally {
      c._words = null;
      c._done = null;
      ai.leave(talk.chat);
    }
    return text.toString();
  }

  List<Turn> _before(String doc, Question q) => [
    for (final t in book.chat(doc, q.chat)?.turns ?? const <Turn>[])
      if (t.question?.id != q.id && t.at < q.at) t,
  ];

  /// The last questions whose pictures go along again, or a follow-up could not be about them. Not those about an earlier PDF of the paper:
  /// the same places may show something else in the one it has now, [base].
  static Iterable<Question> picturedAgain(List<Turn> turns, String? base) => turns.reversed
      .take(3)
      .map((t) => t.question)
      .nonNulls
      .where((q) => q.base == base && q.parts.any((p) => p is Figure));

  Future<Talk> _talk(OpenPaper paper, Question q, Coming c, List<Turn> turns, String? model, String? strength) async {
    String? text;
    final near = [for (final p in q.parts) p.page];
    if (q.paper) {
      final texts = await paper.texts();
      if (OpenPaper.isScan(texts)) {
        if (!q.parts.any((p) => p is Figure)) {
          throw const AiProblem(
            Trouble.refused,
            'This paper is a scan: it has no text that could be sent. Use "Page" or "Figure" below and ask about the picture.',
          );
        }
      } else {
        text = paperText(paper.title, texts, choosePages(texts, q.text, near.isEmpty ? [paper.page] : near));
      }
    }
    final pictures = <String, List<Uint8List>>{};
    Future<void> draw(Question of) async {
      final figures = of.parts.whereType<Figure>();
      if (figures.isEmpty || of.base != paper.base) return;
      pictures[of.id] = [for (final f in figures) await paper.picture(f)];
    }

    try {
      await draw(q);
    } catch (_) {
      throw const AiProblem(Trouble.broken, 'The picture could not be made. Open the paper and try again.');
    }
    if (q.parts.any((p) => p is Figure) && !pictures.containsKey(q.id)) {
      throw const AiProblem(Trouble.refused, 'The PDF has changed since this was marked. Mark the figure again.');
    }
    for (final earlier in picturedAgain(turns, paper.base)) {
      try {
        await draw(earlier);
      } catch (_) {
        c._without = ' An earlier picture could not be made and does not go along.';
      }
    }
    return Talk(
      chat: q.chat,
      answer: c.answer.id,
      instructions: instructions,
      paper: text,
      before: talkBefore(turns, pictures: pictures),
      question: Said(q.id, byReader: true, text: questionText(q), pictures: pictures[q.id] ?? const []),
      model: model,
      strength: strength,
      check: () => _check(paper),
    );
  }

  void _finish(Coming c, AnswerState state, [AiProblem? problem]) {
    if (c._over) return;
    c._over = true;
    coming.remove(c.answer.chat);
    _later?.cancel();
    _later = null;
    book.finish(c.doc, c.answer.now(state, c.answer.text, problem));
    notifyListeners();
  }

  /// What has come so far stays.
  void stop(String chat) {
    final c = coming[chat];
    if (c == null) return;
    _finish(c, AnswerState.stopped);
    c._words?.cancel().ignore();
    if (c._done case final d? when !d.isCompleted) d.complete();
  }

  Timer? _later;

  /// The words come in quicker than anybody reads. Drawing each one would be work that the pen can feel.
  void _soon() => _later ??= Timer(const Duration(milliseconds: 150), () {
    _later = null;
    notifyListeners();
  });

  @override
  void dispose() {
    voice.dispose();
    for (final chat in [...coming.keys]) {
      stop(chat);
    }
    for (final a in ais) {
      a.close();
    }
    _later?.cancel();
    _spread?.cancel();
    _sub.cancel();
    super.dispose();
  }
}
