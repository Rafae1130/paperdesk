import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/ai/ai.dart';
import 'package:paperdesk/ai/chat_panel.dart';
import 'package:paperdesk/ai/chats.dart';
import 'package:paperdesk/ai/paper.dart';
import 'package:paperdesk/ai/prompt.dart';
import 'package:paperdesk/ai/voice/spoken.dart';
import 'package:paperdesk/ai/voice/voice.dart';
import 'package:paperdesk/ai/voice_bar.dart';
import 'package:paperdesk/ai/voice_chat.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/ui/orb.dart';
import 'package:sqlite3/sqlite3.dart';

/// Answers as the test wants it.
class _Ai implements Ai {
  final talks = <Talk>[];
  late StreamController<String> out;
  @override
  String get id => 'gpt';
  @override
  String get name => 'GPT';
  @override
  String? get missing => null;
  @override
  bool get signedIn => true;
  @override
  List<AiModel> get models => const [AiModel('m', 'M')];
  @override
  Stream<String> answer(Talk talk) {
    talks.add(talk);
    return (out = StreamController()).stream;
  }

  @override
  void leave(String chat) {}
  @override
  void close() {}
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
  Future<List<String>> texts() async => const [
    'The first page speaks about heat in chips, at length so that it is no scan.',
  ];
  @override
  final sent = ValueNotifier<TextSent?>(null);
  @override
  Future<void> measure() async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Voice implements Voice {
  VoiceNews? news;
  bool hears = false;
  final read = <String>[];
  int hushed = 0, finished = 0;
  @override
  void open(VoiceNews news) => this.news = news;
  @override
  void listen(bool on) => hears = on;
  @override
  void finish() => finished++;
  @override
  void say(String text) => read.add(text);
  @override
  void hush() => hushed++;
  @override
  void close() {
    news = null;
    hears = false;
  }
}

void main() {
  late Store store;
  late String doc;
  late _Ai ai;
  late _Voice device;
  late AiChats chats;
  late ChatDesk desk;
  setUp(() {
    store = Store(sqlite3.openInMemory());
    doc = store.addPdf(name: 'a.pdf', path: 'a.pdf', size: 1, md5: 'x');
    (ai, device) = (_Ai(), _Voice());
    chats = AiChats(store, [ai], device: () => device);
  });
  VoiceChat voice() => chats.voice;
  Future<void> soon() => Future<void>.delayed(const Duration(milliseconds: 200));

  void end() {
    chats.dispose();
    store.close();
  }

  group('a talk', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      desk = ChatDesk(chats, doc);
      addTearDown(() {
        desk.dispose();
        end();
      });
      voice().start(desk, _Paper(store, doc));
    });

    test('what is said is asked, the answer is read aloud as it comes, and then it listens again', () async {
      expect((voice().step, device.hears), (VoiceStep.begins, false));
      device.news!.ready();
      expect((voice().step, device.hears), (VoiceStep.listens, true));
      device.news!.speaks(true);
      expect(voice().step, VoiceStep.hears);
      device.news!
        ..speaks(false)
        ..said('What is new here?');
      expect((voice().step, device.hears), (VoiceStep.thinks, false));
      await soon();
      expect(ai.talks.single.question.text, allOf(contains('What is new here?'), contains('read out')));
      ai.out.add('It is cooler [[p1|heat in chips]]. And it is fas');
      await soon();
      expect([voice().step, ...device.read], [VoiceStep.speaks, 'It is cooler.']);
      device.news!.silent();
      expect(voice().step, VoiceStep.thinks, reason: 'the rest is still to come');
      ai.out.add('ter');
      await ai.out.close();
      await soon();
      expect((voice().step, device.read.last), (VoiceStep.speaks, 'And it is faster'));
      device.news!.silent();
      expect((voice().step, device.hears), (VoiceStep.listens, true));
      final turn = desk.now!.turns.single;
      expect((turn.question!.text, turn.question!.spoken), ('What is new here?', true));
    });

    test('what was said can be sent without waiting for a pause', () async {
      device.news!.ready();
      voice().send(); // nothing was said yet
      expect((voice().step, device.finished), (VoiceStep.listens, 0));
      device.news!.speaks(true);
      voice()
        ..send()
        ..send();
      expect((voice().step, device.finished, device.hears), (VoiceStep.sends, 1, true));
      device.news!
        ..speaks(false)
        ..said('What is new here?');
      expect((voice().step, device.hears), (VoiceStep.thinks, false));
      await soon();
      expect(ai.talks.single.question.text, contains('What is new here?'));
    });

    test('when nothing could be understood of what was sent, it listens on', () async {
      device.news!
        ..ready()
        ..speaks(true);
      voice().send();
      device.news!.speaks(false);
      await soon();
      expect((voice().step, device.hears, ai.talks.length), (VoiceStep.listens, true, 0));
    });

    test('a tap ends the answer, and what still comes of it is not read', () async {
      device.news!
        ..ready()
        ..said('Why?');
      await soon();
      ai.out.add('Because of this. ');
      await soon();
      voice().interrupt();
      expect((voice().step, device.hears, device.hushed > 0), (VoiceStep.listens, true, true));
      await soon();
      expect([voice().step, ...device.read], [VoiceStep.listens, 'Because of this.']);
      device.news!.said('And then?');
      await soon();
      expect((ai.talks.length, voice().step), (2, VoiceStep.thinks));
    });

    test('while waiting for a tap it ignores speech, and a late tap cannot restart a closed talk', () async {
      final news = device.news!;
      news
        ..ready()
        ..needsTap()
        ..said('Still there?')
        ..ready();
      expect((voice().step, device.hears), (VoiceStep.needsTap, false));
      voice()
        ..end()
        ..goOn();
      await soon();
      expect((voice().step, device.news, ai.talks.length), (null, null, 0));
    });

    test('when no answer comes, it ends and says why', () async {
      device.news!
        ..ready()
        ..said('Why?');
      await soon();
      ai.out.addError(const AiProblem(Trouble.limit, 'Used up.'));
      await soon();
      expect((voice().step, voice().problem, device.news), (null, 'Used up.', null));
    });

    test('it ends with the chat that it belongs to, and not with another one', () {
      final other = ChatDesk(chats, doc)..dispose();
      expect((voice().on(other), voice().on(desk)), (false, true));
      voice().left(desk);
      expect((voice().step, device.news), (null, null));
    });
  });

  test('an answer is read in whole sentences, without places and signs', () {
    List<String> all(String text) => SpokenAnswer().more(text, done: true);
    expect(
      all(
        'It uses **8 lanes** [[p3|eight lanes]]. See Fig. 2 and Kim et al. for more! In section 3. Then:\n- one\n- two\n\n3. last',
      ),
      ['It uses 8 lanes.', 'See Fig. 2 and Kim et al. for more!', 'In section 3.', 'Then:', 'one', 'two', 'last'],
    );
    final s = SpokenAnswer();
    expect(s.more('It is 3.5 times'), isEmpty);
    expect(s.more('It is 3.5 times faster. Th'), ['It is 3.5 times faster.']);
    expect(s.more('It is 3.5 times faster. This [[p2'), isEmpty);
    expect(s.more('It is 3.5 times faster. This [[p2|a b]] too.', done: true), ['This too.']);
  });

  testWidgets('the button begins to talk, the chat can be made small, and the blob opens it again', (t) async {
    desk = ChatDesk(chats, doc);
    final paper = _Paper(store, doc);
    var small = false;
    t.view
      ..physicalSize = const Size(1000, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, change) => Stack(
              children: [
                if (!small)
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: 380,
                    child: ChatPanel(desk: desk, paper: paper, onClose: () => change(() => small = true)),
                  ),
                Positioned.fill(
                  child: VoiceBlob(voice: voice(), desk: desk, small: small, onOpen: () => change(() => small = false)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    const step = Duration(milliseconds: 400); // the blob never rests
    await t.tap(find.byTooltip('Talk instead of writing'));
    await t.pump(step);
    expect(find.text('Getting ready …'), findsOneWidget);
    device.news!.getting(0.43);
    await t.pump(step);
    expect(find.textContaining('43 %'), findsOneWidget);
    device.news!.ready();
    await t.pump(step);
    expect(find.text('Listening …'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    final send = find.byTooltip('Send what I said');
    await t.tap(send);
    expect(device.finished, 0, reason: 'nothing was said yet');
    device.news!.speaks(true);
    await t.pump(step);
    await t.tap(send);
    await t.pump(step);
    expect((device.finished, send.evaluate().length, find.text('Thinking …').evaluate().length), (1, 0, 1));
    device.news!.speaks(false);
    await t.pump(step);
    expect(send, findsOneWidget);

    device.news!
      ..speaks(true)
      ..needsTap();
    await t.pump(step);
    expect((voice().step, device.news, device.hears), (VoiceStep.needsTap, null, false));
    expect(find.text('Tap the circle to go on'), findsOneWidget);
    await t.tap(find.byType(Orb));
    await t.pump(step);
    expect(voice().step, VoiceStep.begins);
    device.news!.ready();
    await t.pump(step);
    expect((voice().step, device.hears), (VoiceStep.listens, true));

    await t.tap(find.byTooltip('Make the chat small').first);
    await t.pump(step);
    expect((find.byType(ChatPanel).evaluate().length, voice().step), (0, VoiceStep.listens));
    final blob = find.byType(FloatingOrb);
    final there = t.getCenter(blob);
    await t.drag(blob, const Offset(-300, -200));
    await t.pump(step);
    expect((t.getCenter(blob) - there).dx, lessThan(-200));
    await t.tap(blob);
    await t.pump(step);
    expect(find.byType(ChatPanel), findsOneWidget);
    expect(blob, findsNothing);

    await t.tap(find.byTooltip('End the talk'));
    await t.pump(step);
    expect((voice().step, device.news), (null, null));
    expect(find.byType(TextField), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    desk.dispose();
    end();
  });

  test('only a spoken question says so', () {
    final q = chats.book.ask(doc, 'c', text: 'Why?', parts: const [], paper: true, ai: 'gpt');
    expect(questionText(q), isNot(contains('aloud')));
    end();
  });
}
