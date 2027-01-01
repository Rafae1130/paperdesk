// The model and how long it thinks: chosen in the chat, kept on the device, sent with the question.
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:paperdesk/core/annotation.dart' show Box;
import 'package:paperdesk/ai/ai.dart';
import 'package:paperdesk/ai/chat.dart';
import 'package:paperdesk/ai/chat_panel.dart';
import 'package:paperdesk/ai/chats.dart';
import 'package:paperdesk/ai/gpt.dart';
import 'package:paperdesk/ai/gpt_access.dart';
import 'package:paperdesk/ai/paper.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/ui/field_rim.dart';
import 'package:paperdesk/ui/glass/glass_look.dart';
import 'package:paperdesk/ui/reader_controller.dart';
import 'package:pdfrx/pdfrx.dart' show PdfPage;
import 'package:sqlite3/sqlite3.dart';

class _Ai implements Ai {
  _Ai(this.id, this.name, this.models);
  @override
  final String id, name;
  @override
  List<AiModel> models;
  final talks = <Talk>[];
  @override
  String? get missing => null;
  @override
  bool get signedIn => true;
  @override
  Stream<String> answer(Talk talk) {
    talks.add(talk);
    return Stream.value('Because.');
  }

  @override
  void leave(String chat) {}
  @override
  void close() {}
}

/// Signed in, with a list of models that is on its way.
class _SlowGpt extends Gpt {
  _SlowGpt(super.access);
  final list = <Completer<List<AiModel>>>[];
  @override
  bool get signedIn => true;
  @override
  Future<List<AiModel>> look() => (list..add(Completer())).last.future;
}

class _Paper implements OpenPaper {
  _Paper(this.store, this.doc);
  @override
  final Store store;
  @override
  final String doc;
  @override
  String? base = 'x';
  @override
  int page = 1;
  @override
  final pageNow = ValueNotifier(1);
  @override
  String get title => 'A paper';
  @override
  Future<List<String>> texts() async {
    onTexts?.call();
    return const ['The first page speaks about heat in chips, at length so that it is no scan.'];
  }

  void Function()? onTexts;
  @override
  final sent = ValueNotifier<TextSent?>(null);
  @override
  Future<void> measure() async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late Store store;
  late String doc;
  late _Ai gpt, claude;
  late AiChats chats;
  setUp(() {
    store = Store(sqlite3.openInMemory());
    doc = store.addPdf(name: 'a.pdf', path: 'a.pdf', size: 1, md5: 'x');
    gpt = _Ai('gpt', 'GPT', const [
      AiModel('sol', 'GPT-6.2-Sol', strengths: ['low', 'medium', 'high', 'xhigh', 'max']),
      AiModel('mini', 'GPT-6.2 Mini', strengths: ['low', 'medium']),
    ]);
    claude = _Ai('claude', 'Claude', const [
      AiModel('sonnet', 'Sonnet', strengths: ['low', 'high'], usual: 'low'),
      AiModel('opus', 'Opus', strengths: ['low', 'high'], usual: 'low'),
    ]);
    chats = AiChats(store, [gpt, claude]);
  });
  _measuring();
  tearDown(() {
    chats.dispose();
    store.close();
  });

  Future<Talk> ask(_Ai ai) async {
    await chats.ask(_Paper(store, doc), 'c', text: 'Why?', parts: const [], whole: true, by: ai);
    return ai.talks.last;
  }

  test('each AI keeps its own, the next question takes it along, and the answer says so', () async {
    var t = await ask(gpt);
    expect((t.model, t.strength), ('sol', null), reason: 'nothing chosen: the first one, as OpenAI presets it');
    chats.setStrength(gpt, 'max');
    expect((chats.strengthOf(gpt), chats.strengthOf(claude)), ('max', 'low'));
    t = await ask(gpt);
    expect(t.strength, 'max');
    expect((await ask(claude)).strength, 'low');
    final again = ChatBook(store).of(doc).single.turns;
    expect([for (final t in again) t.answers.single.strength], [null, 'max', 'low']);
    chats.setStrength(gpt, null);
    expect(chats.strengthOf(gpt), null);
  });

  test('a strength that the model does not have is not sent, and is back with a model that has it', () async {
    chats
      ..setStrength(gpt, 'max')
      ..remember(gpt, 'mini');
    expect((await ask(gpt)).strength, null);
    chats.remember(gpt, 'sol');
    expect((await ask(gpt)).strength, 'max');
  });

  test('another list of models while the question is being prepared changes neither model nor strength', () async {
    chats.setStrength(gpt, 'max');
    final paper = _Paper(store, doc)..onTexts = () => gpt.models = [gpt.models.last];
    await chats.ask(paper, 'c', text: 'Why?', parts: const [], whole: true, by: gpt);
    final a = ChatBook(store).of(doc).single.turns.single.answers.single, t = gpt.talks.single;
    expect((t.model, t.strength, a.model, a.strength), ('sol', 'max', 'sol', 'max'));
  });

  test('a model that is no longer offered gives way to the preset one', () async {
    chats.remember(gpt, 'mini');
    gpt.models = [gpt.models.first];
    expect((chats.modelOf(gpt), chats.modelNow(gpt)!.id), (null, 'sol'));
    gpt.models = const [];
    expect((chats.modelOf(gpt), chats.modelNow(gpt), chats.strengthOf(gpt)), ('mini', null, null));
  });

  testWidgets('all of the box around the question belongs to the field', (tester) async {
    final desk = ChatDesk(chats, doc);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: ChatPanel(desk: desk, paper: _Paper(store, doc), onClose: () {}),
        ),
      ),
    );
    // A finger counts like a mouse only in a browser.
    Future<void> tap(Offset at) async {
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
    }

    final box = tester.getRect(find.byType(FieldRim)), send = tester.getRect(find.byTooltip('Send the question'));
    final rim = {
      'left': Offset(box.left + 3, box.center.dy),
      'top': Offset(box.center.dx, box.top + 2),
      'bottom': Offset(box.center.dx, box.bottom - 2),
      'beside the button': Offset(send.left - 2, box.center.dy),
      'below the button': Offset(send.center.dx, box.bottom - 2),
    };
    for (final MapEntry(key: where, value: at) in rim.entries) {
      await tap(box.topCenter - const Offset(0, 40));
      expect(desk.focus.hasFocus, false, reason: 'a tap beside the box ends the typing');
      await tap(at);
      expect(desk.focus.hasFocus, true, reason: '$where: brings the keyboard');
      await tap(at);
      expect(desk.focus.hasFocus, true, reason: '$where: and keeps it');
    }
    await tap(send.center);
    expect(desk.focus.hasFocus, false, reason: 'sending puts the keyboard away');
    await tester.pumpWidget(const SizedBox());
    desk.dispose();
  });

  testWidgets('it says what goes along with a question', (tester) async {
    final desk = ChatDesk(chats, doc);
    String said() => tester.widget<Text>(find.textContaining('Sent to')).data!;
    Future<void> show() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: ChatPanel(key: UniqueKey(), desk: desk, paper: _Paper(store, doc), onClose: () {}),
          ),
        ),
      );
      await tester.pump();
    }

    await show();
    expect(said(), "Sent to ${gpt.name}: the paper's text");
    await chats.ask(_Paper(store, doc), desk.chat, text: 'Why?', parts: const [], whole: true, by: gpt);
    await show();
    expect(said(), "Sent to ${gpt.name}: the paper's text, this chat");
    expect(find.text("With the paper's text"), findsOneWidget);
    await chats.ask(_Paper(store, doc), desk.chat, text: 'And?', parts: const [], whole: false, by: gpt);
    await show();
    expect(find.text('With the chat so far'), findsOneWidget, reason: 'the first question went along');
    final shown = [const Figure(1, Box(0, 0, 9, 9))];
    try {
      await chats.ask(_Paper(store, doc), desk.chat, text: 'What is this?', parts: shown, whole: true, by: gpt);
    } on AiProblem {
      // No picture is made here.
    }
    await show();
    expect(said(), "Sent to ${gpt.name}: the paper's text, this chat and its pictures");
    await tester.pumpWidget(const SizedBox());
    desk.dispose();
  });

  testWidgets('it does not claim that more goes along than does', (tester) async {
    final desk = ChatDesk(chats, doc), paper = _Paper(store, doc);
    String said() => tester.widget<Text>(find.textContaining('Sent to')).data!;
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: ChatPanel(desk: desk, paper: paper, onClose: () {}),
        ),
      ),
    );
    expect(said(), endsWith(": the paper's text"));
    paper.sent.value = TextSent.some;
    await tester.pump();
    expect(said(), endsWith(': as much of its text as fits'));
    paper.sent.value = TextSent.none;
    await tester.pump();
    expect(said(), endsWith(': no text, as it is a scan'));
    await tester.pumpWidget(const SizedBox());
    desk.dispose();
  });

  test('whether the text of the paper goes along is kept with what is being written', () {
    final desk = ChatDesk(chats, doc)
      ..field.text = 'Why?'
      ..keep()
      ..takePaper(false);
    desk.dispose(); // the paper is closed at once
    final again = ChatDesk(chats, doc);
    expect((again.field.text, again.whole), ('Why?', false));
    again
      ..field.clear()
      ..keep()
      ..dispose();
    final empty = ChatDesk(chats, doc);
    expect(empty.whole, false, reason: 'also before anything is written');
    empty.dispose();
  });

  test('what another device asked only becomes known after "Send" does not go along', () async {
    final paper = _Paper(store, doc), other = Store(sqlite3.openInMemory(), now: () => 1700000000000);
    addTearDown(other.close);
    await chats.ask(paper, 'c', text: 'First', parts: const [], whole: true, by: gpt);
    final there = other.addPdf(name: 'a.pdf', path: 'a.pdf', size: 1, md5: 'x');
    other.merge(there, store.recs(doc));
    ChatBook(other)
        .ask(there, 'c', text: 'Asked elsewhere', parts: const [], paper: true, ai: 'gpt', model: null, base: 'x');
    paper.onTexts = () => store.merge(doc, other.recs(there));
    await chats.ask(paper, 'c', text: 'Second', parts: const [], whole: true, by: gpt);
    expect(chats.book.chat(doc, 'c')!.turns.map((t) => t.question!.text), contains('Asked elsewhere'));
    String sent(Talk t) => t.before.map((s) => s.text).join('\n');
    expect(sent(gpt.talks.last), contains('First'));
    expect(sent(gpt.talks.last), isNot(contains('Asked elsewhere')));
    paper.onTexts = null;
    await chats.ask(paper, 'c', text: 'Third', parts: const [], whole: true, by: gpt);
    expect(sent(gpt.talks.last), contains('Asked elsewhere'), reason: 'now it was on the screen');
  });

  testWidgets('in the lowest window everything about the question can be reached', (tester) async {
    for (final high in [380.0, 260.0]) {
      final desk = ChatDesk(chats, doc)
        ..field.text = 'One\ntwo\nthree\nfour\nfive\nsix\nseven'
        ..parts = [for (var n = 1; n < 4; n++) Passage(n, 'Some words from page $n, and a few more to fill the line')];
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 420, // the letters of a test are wider than real ones
              height: high,
              child: Material(
                child: ChatPanel(desk: desk, paper: _Paper(store, doc), onClose: () {}),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'nothing sticks out');
      final foot = find.ancestor(of: find.byType(TextField), matching: find.byType(SingleChildScrollView)).last;
      expect(tester.getRect(foot).top, greaterThan(110), reason: 'some lines of the talk stay above it');
      for (final what in [find.byTooltip('Send the question'), find.textContaining('Sent to'), find.text('Figure')]) {
        await tester.ensureVisible(what);
        await tester.pump();
        final at = tester.getRect(what);
        expect(at.top >= 0 && at.bottom <= high, true, reason: '$what at $at in $high');
        expect(what.hitTestable(), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
      desk.dispose();
    }
  });

  testWidgets('the chat is closed while the list of models is on its way', (tester) async {
    final slow = _SlowGpt(GptDeskAccess(store, http.Client(), File('nowhere')));
    final desk = ChatDesk(AiChats(store, [slow]), doc);
    Future<void> show() => tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: ChatPanel(desk: desk, paper: _Paper(store, doc), onClose: () {}),
        ),
      ),
    );
    Future<void> update() async {
      await tester.tap(find.text('Model'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Update the list of models'), warnIfMissed: false);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }

    await show();
    expect(slow.list.length, 1, reason: 'asked for by itself, as there is none yet');
    await update();
    slow.list[0].completeError(const AiProblem(Trouble.offline, 'No connection.'));
    slow.list[1].complete(const []);
    await show();
    await update();
    slow.list[2].complete(const []);
    slow.list[3].completeError(const AiProblem(Trouble.offline, 'No connection.'));
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), null);
    desk.chats.dispose();
  });

  for (final width in [370.0, 480.0]) {
    testWidgets('both are chosen under the question, $width wide', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: GlassLook.light.chatTheme,
          home: Align(
            child: SizedBox(
              width: width,
              child: Material(
                child: ChatPanel(desk: ChatDesk(chats, doc), paper: _Paper(store, doc), onClose: () {}),
              ),
            ),
          ),
        ),
      );
      Future<void> choose(String open, String take) async {
        await tester.tap(find.text(open));
        await tester.pumpAndSettle();
        await tester.tap(find.text(take).last, warnIfMissed: false); // a menu takes the tap around its text
        await tester.pumpAndSettle();
      }

      await choose('Strength: Default', 'Extra high');
      expect(chats.strengthOf(gpt), 'xhigh');
      expect(find.text('Strength: Extra high'), findsOneWidget);
      await choose('GPT-6.2-Sol', 'GPT-6.2 Mini');
      expect((chats.modelOf(gpt), chats.strengthOf(gpt)), ('mini', null));
      expect(find.text('Strength: Default'), findsOneWidget);
      await choose('GPT-6.2 Mini', 'GPT-6.2-Sol');
      await choose('Strength: Extra high', 'Default');
      expect(chats.strengthOf(gpt), null);
      await tester.tap(find.text('Claude'));
      await tester.pumpAndSettle();
      await choose('Strength: Low', 'High');
      await choose('Sonnet', 'Opus');
      expect((chats.modelOf(claude), chats.strengthOf(claude)), ('opus', 'high'));
      expect(find.text('Strength: High'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });
  }
}

/// A paper whose pages have [letters] each.
class _Long extends OpenPaper {
  _Long(Store store, String doc, int pages, this.letters)
    : super(ReaderController(store, doc), List.filled(pages, _Page()));
  final int letters;
  final read = <int>[];
  @override
  Future<String> textOf(int page) async {
    read.add(page);
    return 'x' * letters;
  }
}

class _Page extends Fake implements PdfPage {}

void _measuring() {
  for (final (pages, letters, sent, read) in [
    (12, 3000, TextSent.all, 12),
    (50, 9000, TextSent.some, 50),
    (12, 3, TextSent.none, 12),
    (400, 3000, TextSent.some, 0),
  ]) {
    test('of $pages pages with $letters letters goes along: ${sent.name}', () async {
      final store = Store(sqlite3.openInMemory());
      addTearDown(store.close);
      final doc = store.addPdf(name: 'a.pdf', path: 'a.pdf', size: 1, md5: 'x');
      final paper = _Long(store, doc, pages, letters);
      addTearDown(paper.reader.dispose);
      await paper.measure();
      expect((paper.sent.value, paper.read.length), (sent, read));
      await (paper.texts(), paper.texts()).wait;
      expect(paper.sent.value, sent);
      expect(paper.read.length, pages, reason: 'asked for several times, it is read once');
    });
  }
  test('closed while it is being read, nothing of it is kept', () async {
    final store = Store(sqlite3.openInMemory());
    addTearDown(store.close);
    final doc = store.addPdf(name: 'a.pdf', path: 'a.pdf', size: 1, md5: 'x');
    final paper = _Long(store, doc, 12, 3000);
    addTearDown(paper.reader.dispose);
    final reading = paper.measure();
    await Future<void>.delayed(Duration.zero);
    paper.close();
    await reading;
    expect((paper.sent.value, paper.base, store.aiText('x')), (null, 'x', null));
  });
}
