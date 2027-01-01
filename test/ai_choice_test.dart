// The model and how long it thinks: chosen in the chat, kept on the device, sent with the question.
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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
  String get title => 'A paper';
  @override
  Future<List<String>> texts() async {
    onTexts?.call();
    return const ['The first page speaks about heat in chips, at length so that it is no scan.'];
  }

  void Function()? onTexts;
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
