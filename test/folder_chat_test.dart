import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/ai/ai.dart';
import 'package:paperdesk/ai/chat.dart';
import 'package:paperdesk/ai/chats.dart';
import 'package:paperdesk/ai/folder_paper.dart';
import 'package:paperdesk/ai/privacy.dart';
import 'package:paperdesk/ai/quotes.dart';
import 'package:paperdesk/core/records.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/core/store.dart';
import 'package:sqlite3/sqlite3.dart';

class FakeAi implements Ai {
  final sent = <Talk>[];
  StreamController<String>? planner;
  @override
  String get id => 'fake';
  @override
  String get name => 'Fake';
  @override
  String? get missing => null;
  @override
  bool get signedIn => true;
  @override
  List<AiModel> get models => [];
  @override
  Stream<String> answer(Talk talk) async* {
    talk.check();
    sent.add(talk);
    if (planner != null && talk.instructions.contains('Return only JSON')) {
      yield* planner!.stream;
      return;
    }
    yield 'Measured on real hardware [[1 p1|We measure latency on actual hardware using timers]].';
  }

  @override
  void leave(String chat) {}
  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Store s;
  setUp(() {
    s = Store(sqlite3.openInMemory());
  });
  tearDown(() => s.close());
  String add(String name, String folder, String text) {
    final id = s.addPdf(name: name, path: name, size: 1, md5: name);
    s.folders.place(id, s.folders.tree[folder]);
    s.cacheAiText(name, [text]);
    return id;
  }

  FolderPaper subject(String folder) {
    final p = FolderPaper(s, folder);
    addTearDown(p.reader.dispose);
    return p;
  }

  test('folder history syncs by ID, survives rename, keeps citation maps and is in all chats', () {
    final id = s.folders.create('Physics'), b = ChatBook(s), doc = 'folder:$id';
    final q = b.ask(doc, 'c', text: 'Which hardware?', parts: [], paper: true, ai: 'fake');
    final a = b.begin(doc, q, by: 'fake');
    a.sources['3'] = 'paper-id';
    b.finish(doc, a.now(AnswerState.done, 'A result [[3 p5|quoted words from the paper]].'));
    s.folders.rename(id, 'Renamed');
    final other = Store(sqlite3.openInMemory());
    addTearDown(other.close);
    final file = jsonDecode(utf8.decode(s.folders.file())) as Map;
    other.folders.merge([for (final r in file['records'] as List) Rec.fromJson(r)]);
    final restored = ChatBook(other).of(doc).single;
    expect(restored.turns.single.answers.single.sources, {'3': 'paper-id'});
    expect(ChatBook(other).all().single.doc, doc);
    expect(other.folders.tree[id]!.name, 'Renamed');
    expect(other.folders.tree.top.length, 1);
    b.delete(doc, 'c');
    expect(b.of(doc), isEmpty);
  });
  test('descendants are included, scans and private titles never leave, cache stays local', () async {
    final root = s.folders.create('Physics'), child = s.folders.create('Optics', parent: s.folders.tree[root]);
    add(
      'allowed.pdf',
      child,
      'We measure latency on actual hardware using timers. More than enough text to read. Cache-only sentinel.',
    );
    final secret = add('SECRET.pdf', root, 'SECRET TEXT which must never leave this device.');
    AiPrivacy(s).setPaper(secret, true);
    add('scan.pdf', root, '');
    final p = subject(root), ai = FakeAi(), chats = AiChats(s, [ai]);
    addTearDown(chats.dispose);
    await chats.ask(p, 'c', text: 'Which measure latency?', parts: [], whole: true, by: ai);
    expect(ai.sent.length, 1);
    expect(ai.sent.single.paper, contains('allowed.pdf'));
    expect(ai.sent.single.paper, isNot(contains('SECRET')));
    expect(ai.sent.single.paper, isNot(contains('scan.pdf')));
    expect(p.excluded.length, 2);
    expect(chats.book.of(p.doc).single.turns.single.answers.single.sources.length, 1);
    expect(utf8.decode(s.folders.file()), isNot(contains('Cache-only sentinel')));
  });
  test('privacy is checked again immediately before send', () async {
    final root = s.folders.create('Physics');
    final id = add(
      'allowed.pdf',
      root,
      'We measure latency on actual hardware using timers. Enough text to avoid being a scan.',
    );
    final p = subject(root), b = ChatBook(s), ai = FakeAi();
    final q = b.ask(p.doc, 'c', text: 'Why?', parts: [], paper: true, ai: ai.id),
        a = b.begin(p.doc, b.of(p.doc).single.turns.single.question!, by: ai.id);
    final talk = await p.prepare(
      q,
      a,
      null,
      null,
      [],
      stopped: () => false,
      progress: (_) {},
      plan: (t) => ai.answer(t).join(),
    );
    AiPrivacy(s).setPaper(id, true);
    expect(talk.check, throwsA(isA<AiProblem>().having((e) => e.trouble, 'trouble', Trouble.closed)));
  });

  /// What [ai] gets for one more question in a chat.
  Future<Talk> next(AiChats chats, FakeAi ai, FolderPaper p, String text) async {
    await chats.ask(p, 'c', text: text, parts: [], whole: true, by: ai);
    return ai.sent.last;
  }

  (FakeAi, AiChats) chatting() {
    final ai = FakeAi(), chats = AiChats(s, [ai]);
    addTearDown(chats.dispose);
    return (ai, chats);
  }

  test(
    'an answer that had a paper which is closed by now is not told again; later ones are, and numbers stay',
    () async {
      final root = s.folders.create('Physics');
      final secret = add(
        'SECRET.pdf',
        root,
        'A secret research result with enough words to count as a real text paper.',
      );
      add('allowed.pdf', root, 'A public research result with enough words to count as a real text paper.');
      final p = subject(root);
      final (ai, chats) = chatting();
      expect((await next(chats, ai, p, 'Compare them')).paper, contains('SECRET'));
      final first = chats.book.of(p.doc).single.turns.single.answers.single.sources;
      AiPrivacy(s).setPaper(secret, true);
      final second = await next(chats, ai, p, 'Now the public one');
      expect(second.before, isEmpty);
      expect(second.paper, isNot(contains('SECRET')));
      final third = await next(chats, ai, p, 'And more');
      expect([for (final b in third.before) b.text], hasLength(2), reason: 'the second question and its answer');
      final sources = chats.book.of(p.doc).single.turns.last.answers.single.sources;
      expect(sources, hasLength(1));
      expect(first[sources.keys.single], 'allowed.pdf');
    },
  );

  test('a paper closed in one of its two places in the library does not go out from the other', () async {
    final root = s.folders.create('Physics'), other = s.folders.create('Other');
    add('SECRET', root, 'A secret research result with enough words to count as a real text paper.');
    final twin = s.addPdf(name: 'twin', path: 'twin', size: 1, md5: 'SECRET');
    s.folders.place(twin, s.folders.tree[other]);
    AiPrivacy(s).setFolder(s.folders.tree[other]!, true);
    add('allowed.pdf', root, 'A public research result with enough words to count as a real text paper.');
    final p = subject(root);
    final (ai, chats) = chatting();
    expect((await next(chats, ai, p, 'What?')).paper, isNot(contains('SECRET')));
    expect(p.excluded, ['SECRET: Never send to an AI']);
  });

  test('two devices that gave one number to two papers: only one of the answers is told again', () async {
    final root = s.folders.create('Physics');
    String text(String what) => 'A result about $what, with enough words on this page to count as a real text paper.';
    add('one', root, text('one'));
    final (ai, chats) = chatting();
    final p = subject(root);
    await next(chats, ai, p, 'What?');

    final there = Store(sqlite3.openInMemory()), otherAi = FakeAi(), others = AiChats(there, [otherAi]);
    addTearDown(there.close);
    addTearDown(others.dispose);
    void sync(Store from, Store to) => to.folders.merge([
      for (final r in (jsonDecode(utf8.decode(from.folders.file())) as Map)['records'] as List) Rec.fromJson(r),
    ]);
    sync(s, there);
    for (final name in ['one', 'three']) {
      final id = there.addPdf(name: name, path: name, size: 1, md5: name);
      there.folders.place(id, there.folders.tree[root]);
      there.cacheAiText(name, [text(name)]);
    }
    add('two', root, text('two'));
    final q = FolderPaper(there, root);
    addTearDown(q.reader.dispose);
    await next(chats, ai, p, 'And the second?');
    await next(others, otherAi, q, 'And the third?');
    sync(there, s);
    final three = add('three', root, text('three'));

    List<Turn> turns() => chats.book.of(p.doc).single.turns;
    expect({for (final t in turns()) t.answers.single.sources['2']}, {null, 'two', 'three'});
    final talk = await next(chats, ai, p, 'Compare all');
    final asked = [for (final b in talk.before.where((b) => b.byReader)) b.text];
    expect(asked, hasLength(2), reason: 'the first question and one of the two');
    final told = turns()[1].answers.single.sources['2']!, other = told == 'two' ? 'three' : 'two';
    expect(asked.last, contains(told == 'two' ? 'second' : 'third'));
    expect(turns().last.answers.single.sources, {'1': 'one', '2': told, '3': other});
    for (final name in ['one', 'two', 'three']) {
      final n = {'one': 1, told: 2, other: 3}[name];
      expect(talk.paper, contains('Paper $n: $name'));
    }

    // Closed, a paper takes every answer with it that may have something of it.
    AiPrivacy(s).setPaper(three, true);
    final later = await next(chats, ai, p, 'And now?');
    expect([for (final b in later.before) b.text].join(), isNot(contains('Compare all')));
    expect(later.paper, isNot(contains('three')));
  });

  test('another device knows which papers an answer means, though they have other IDs there', () async {
    final root = s.folders.create('Physics');
    add('one', root, 'We measure latency on actual hardware using timers, as the first page of this paper says.');
    final p = subject(root);
    final (ai, chats) = chatting();
    await next(chats, ai, p, 'What?');
    final there = Store(sqlite3.openInMemory());
    addTearDown(there.close);
    final file = jsonDecode(utf8.decode(s.folders.file())) as Map;
    there.folders.merge([for (final r in file['records'] as List) Rec.fromJson(r)]);
    final id = there.addPdf(name: 'x', path: 'x', size: 1, md5: 'one');
    final q = FolderPaper(there, root);
    addTearDown(q.reader.dispose);
    final a = ChatBook(there).of(q.doc).single.turns.single.answers.single;
    final ref = splitAnswer(a.text).whereType<Ref>().single, key = a.sources['${ref.paper}']!;
    expect(q.entry(key)!.id, id);
    expect((await q.verify(key, ref)).found, null, reason: 'its text was not read there yet');
    there.cacheAiText('one', ['Something else.', 'We measure latency on actual hardware using timers, as it says.']);
    expect(await q.verify(key, ref), (page: 2, found: true));
  });

  test('closing the panel does not cut short what an answer is made of; "Stop" while reading sends nothing', () async {
    final root = s.folders.create('Physics');
    for (var i = 0; i < 9; i++) {
      add('p$i', root, 'Paper $i has enough words on its only page to count as a real text paper.');
    }
    final p = subject(root);
    final (ai, chats) = chatting();
    final looking = p.look(), asked = next(chats, ai, p, 'What?');
    p.leave();
    final talk = await asked;
    await looking;
    expect([for (var i = 0; i < 9; i++) talk.paper!.contains('Paper $i has enough')], everyElement(true));
    final more = chats.ask(p, 'c', text: 'And?', parts: [], whole: true, by: ai);
    await Future<void>.delayed(const Duration(milliseconds: 3));
    chats.stop('c');
    await more;
    expect(ai.sent, hasLength(1));
    expect(chats.book.of(p.doc).single.turns.last.answers.single.state, AnswerState.stopped);
  });

  test(
    'missing papers are downloaded one after the other, one that fails stays on the list, and leaving ends it',
    () async {
      final root = s.folders.create('Physics');
      for (final n in ['a', 'b', 'c']) {
        final id = s.applyRemotePdf(
          RemoteFile(id: 'r$n', name: '$n.pdf', version: '1', kind: RemoteKind.pdf, md5: n, size: 1),
        );
        s.folders.place(id, s.folders.tree[root]);
      }
      final p = subject(root), asked = <String>[];
      p.fetch = (id) async {
        final n = s.doc(id)!.driveMd5!;
        asked.add(n);
        if (n == 'b') throw Exception('no connection');
        s.setStored(id, n, file: (size: 1, md5: n), base: (size: 1, md5: n), from: n);
        s.cacheAiText(n, ['Paper $n has enough words on its only page to count as a real text paper.']);
      };
      await p.look();
      expect(p.missing, hasLength(3));
      await p.getMissing();
      expect(asked..sort(), ['a', 'b', 'c']);
      expect(p.excluded, ['b.pdf: Not on this device']);
      expect(p.doing, '');
      asked.clear();
      final getting = p.getMissing();
      p.leave();
      await getting;
      expect(asked, hasLength(1));
    },
  );

  test('a deleted folder: its chats can be read and deleted, and nothing is sent', () async {
    final root = s.folders.create('Physics');
    add('one', root, 'We measure latency on actual hardware using timers, as the first page of this paper says.');
    final p = subject(root);
    final (ai, chats) = chatting();
    await next(chats, ai, p, 'What?');
    s.folders.delete(root);
    expect(p.title, 'Physics (deleted)');
    expect(chats.book.all().single.title, 'What?');
    expect(() => chats.ask(p, 'c', text: 'More?', parts: [], whole: true, by: ai), throwsA(isA<AiProblem>()));
    expect(ai.sent, hasLength(1));
    chats.book.delete(p.doc, 'c');
    expect(chats.book.all(), isEmpty);
  });

  test('a long chat leaves the folders as they are, and its size in the file', () {
    final root = s.folders.create('Physics'), b = ChatBook(s), doc = 'folder:$root', tree = s.folders.tree;
    for (var i = 0; i < 200; i++) {
      final q = b.ask(doc, 'c', text: 'Question number $i about these papers?', parts: [], paper: true, ai: 'fake');
      final a = b.begin(doc, q, by: 'fake')..sources.addAll({for (var n = 1; n <= 20; n++) '$n': 'm' * 32});
      b.finish(doc, a.now(AnswerState.done, 'word ' * 400));
    }
    expect(identical(s.folders.tree, tree), true);
    final time = Stopwatch()..start(), file = s.folders.file();
    final wrote = time.elapsedMilliseconds, other = Store(sqlite3.openInMemory());
    addTearDown(other.close);
    time.reset();
    other.folders.merge([for (final r in (jsonDecode(utf8.decode(file)) as Map)['records'] as List) Rec.fromJson(r)]);
    printOnFailure('${file.length} bytes, written in $wrote ms, taken in in ${time.elapsedMilliseconds} ms');
    // ignore: avoid_print
    print(
      '200 answers of 2,000 letters: ${file.length ~/ 1000} kB, written in $wrote ms, taken in in ${time.elapsedMilliseconds} ms',
    );
    expect(other.folders.tree.top.single.name, 'Physics');
    expect(ChatBook(other).of(doc).single.turns, hasLength(200));
  });

  test('large corpus plans then falls back on question words', () async {
    final root = s.folders.create('Physics');
    add('large.pdf', root, List.filled(9000, 'We measure latency using actual hardware timers. ').join());
    final p = subject(root), ai = FakeAi(), chats = AiChats(s, [ai]);
    addTearDown(chats.dispose);
    // The fake planner emits prose, so parsing must fall back and the final request still runs.
    await chats.ask(p, 'c', text: 'latency', parts: [], whole: true, by: ai);
    expect(ai.sent.length, 2);
    expect(
      ai.sent.first.chat,
      isNot('c'),
      reason: 'an AI that remembers a chat must not take the search for a part of it',
    );
    expect(ai.sent.last.paper!.length, lessThan(301000));
  });
  test('hundreds of papers: the first request is limited too, and no name is missing in it', () async {
    final root = s.folders.create('Physics');
    for (var i = 0; i < 300; i++) {
      add('paper$i.pdf', root, 'We measure latency using actual hardware timers. ' * 60);
    }
    final p = subject(root), ai = FakeAi(), chats = AiChats(s, [ai]);
    addTearDown(chats.dispose);
    await chats.ask(p, 'c', text: 'latency', parts: [], whole: true, by: ai);
    expect(ai.sent, hasLength(2));
    for (final t in ai.sent) {
      expect(t.paper!.length, lessThan(330000));
      expect([for (var i = 0; i < 300; i++) t.paper!.contains('paper$i.pdf')], everyElement(true));
    }
  });
  test('the text of a paper is kept also when marks were put into its PDF, that of one whose PDF is gone is not', () {
    final id = s.applyRemotePdf(const RemoteFile(id: 'r', name: 'a.pdf', version: '1', kind: RemoteKind.pdf));
    s.setStored(id, 'a', file: (size: 2, md5: 'marked'), base: (size: 1, md5: 'clean'), from: 'drive');
    final key = s.doc(id)!.content;
    expect(key, 'clean');
    s.cacheAiText(key, ['Text']);
    s.cacheAiText('gone', ['Text']);
    s.tidyAiText();
    expect((s.aiText(key)?.length, s.aiText('gone')), (1, null));
  });
  test('Stop cancels an in-flight planner without sending the answer request', () async {
    final root = s.folders.create('Physics');
    add('large.pdf', root, List.filled(9000, 'We measure latency using actual hardware timers. ').join());
    final p = subject(root), ai = FakeAi()..planner = StreamController<String>(), chats = AiChats(s, []);
    chats.ais.add(ai);
    addTearDown(chats.dispose);
    final work = chats.ask(p, 'cancel', text: 'latency', parts: [], whole: true, by: ai);
    for (var i = 0; i < 100 && ai.sent.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ai.sent.length, 1);
    chats.stop('cancel');
    await work;
    expect(ai.sent.length, 1);
    expect(ai.planner!.hasListener, false);
  });
  test('rare-word retrieval is bounded and reserves room across papers', () async {
    final pages = {
      1: [for (var i = 0; i < 8; i++) '${'common ' * 30} page $i'],
      2: ['rare latency measurement ${'hardware ' * 20}'],
    };
    final selected = await choosePagesOfAll(pages, 'latency', most: 700);
    expect(selected[2], contains(1));
    expect(selected[1], isNotEmpty);
    expect(
      [
        for (final e in selected.entries)
          for (final n in e.value) pages[e.key]![n - 1].length + 40,
      ].fold(0, (a, b) => a + b),
      lessThanOrEqualTo(700),
    );
    final refs = splitAnswer('A [[3 p5|exact quoted words here]] and [[p2]].').whereType<Ref>().toList();
    expect((refs.first.paper, refs.first.page, refs.last.paper), (3, 5, null));
    expect(
      plainAnswer('A [[3 p5|words]], [[4 p1]].', title: (n) => n == 3 ? 'Heat' : null),
      'A (Heat, p. 5), (a paper that is not here, p. 1).',
    );
  });
}
