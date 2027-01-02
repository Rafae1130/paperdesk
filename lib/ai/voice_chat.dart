import 'package:flutter/widgets.dart';

import '../core/problem_log.dart';
import 'ai.dart';
import 'chat.dart';
import 'chat_panel.dart' show ChatDesk;
import 'chats.dart';
import 'paper.dart';
import 'voice/spoken.dart';
import 'voice/voice.dart';

/// What goes on in a talk.
enum VoiceStep {
  /// What turns speech into text is being fetched, or started.
  begins,
  listens,
  needsTap,

  /// Somebody speaks.
  hears,

  /// The user has sent it, and the last of it is being written down.
  sends,

  /// The AI has the question.
  thinks,

  /// The answer is read aloud.
  speaks,
}

/// Talking with the AI: what the user says becomes a question in the chat, its answer is read aloud, and then the user is listened to again.
/// It goes on while the chat is closed. One at a time.
class VoiceChat extends ChangeNotifier implements VoiceNews {
  VoiceChat(this.chats, this._voice);

  final AiChats chats;
  final Voice? _voice;

  /// Whether this device can do it.
  bool get offered => _voice != null;

  VoiceStep? _step;
  VoiceStep? get step => _step;
  ChatDesk? _desk;
  OpenPaper? _paper;

  /// How much is fetched, while it [VoiceStep.begins]; null when there is nothing to fetch.
  double? part;

  /// Why it ended, if the user did not end it. To be shown once.
  String? problem;

  /// How loud the user is, 0 to 1, for the picture only.
  final level = ValueNotifier<double>(0);

  bool on(ChatDesk desk) => _step != null && _desk == desk;

  /// An iPad takes the microphone away from an app that is not in front.
  AppLifecycleListener? _life;

  bool get _listening => const {VoiceStep.listens, VoiceStep.hears, VoiceStep.sends}.contains(_step);

  void _go(VoiceStep to) {
    if (_step == to) return;
    _step = to;
    _voice!.listen(_listening);
    if (_listening) problems.doing(Doing.listens);
    if (to == VoiceStep.speaks) problems.doing(Doing.reads);
    if (to != VoiceStep.hears) level.value = 0;
    notifyListeners();
  }

  /// To be called at once when the user presses the button (see [Voice.open]).
  void start(ChatDesk desk, OpenPaper paper) {
    if (_voice == null) return;
    end();
    _desk = desk;
    _paper = paper;
    part = problem = null;
    _voice.open(this);
    _go(VoiceStep.begins);
    chats.addListener(_follow);
    _life = AppLifecycleListener(onHide: end);
  }

  void end() {
    if (_step == null) return;
    _life?.dispose();
    _life = null;
    chats.removeListener(_follow);
    _step = null;
    _desk = _paper = _answer = null;
    _asked++;
    level.value = 0;
    _voice!.close();
    notifyListeners();
  }

  /// The chat is gone from the screen for good.
  void left(ChatDesk desk) {
    if (on(desk)) end();
  }

  @override
  void needsTap() {
    if (!_listening) return;
    _go(VoiceStep.needsTap);
    _voice!.close();
  }

  void goOn() {
    if (_step != VoiceStep.needsTap) return;
    part = null;
    _voice!.open(this);
    _go(VoiceStep.begins);
  }

  /// Sends what was said so far, without waiting for a pause.
  void send() {
    if (_step != VoiceStep.hears) return;
    _go(VoiceStep.sends);
    _voice!.finish();
  }

  /// Ends the answer, and listens again.
  void interrupt() {
    final desk = _desk;
    if (desk == null || _step != VoiceStep.thinks && _step != VoiceStep.speaks) return;
    _asked++;
    _answer = null;
    _voice!.hush();
    chats.stop(desk.chat);
    _go(VoiceStep.listens);
  }

  // What the device tells

  @override
  void getting(double part) {
    if (_step != VoiceStep.begins) return;
    this.part = part;
    notifyListeners();
  }

  @override
  void ready() {
    if (_step == VoiceStep.begins) _go(VoiceStep.listens);
  }

  @override
  void speaks(bool on) {
    if (on && _step == VoiceStep.listens) _go(VoiceStep.hears);
    if (!on && (_step == VoiceStep.hears || _step == VoiceStep.sends)) _go(VoiceStep.listens);
  }

  @override
  void loud(double level) {
    if (_step == VoiceStep.sends) return;
    // Ordinary speech is about 0.05 to 0.2.
    final now = (level * 6).clamp(0.0, 1.0);
    this.level.value += (now - this.level.value) * (now > this.level.value ? 0.6 : 0.25);
  }

  @override
  void failed(String why) {
    if (_step == null) return;
    problems.errorText('VoiceChatEnded', why, null);
    problem = why;
    end();
  }

  /// Counts the questions, so that what belongs to an earlier one is not taken for this one.
  int _asked = 0;
  SpokenAnswer? _answer;
  bool _written = false;

  @override
  Future<void> said(String text) async {
    final desk = _desk, paper = _paper;
    if (desk == null || paper == null || !_listening) return;
    final ask = ++_asked, chat = desk.chat;
    _answer = SpokenAnswer();
    _written = false;
    _go(VoiceStep.thinks);
    Answer? last;
    try {
      await desk.ask(paper, text, spoken: true);
      if (ask != _asked) return;
      last = chats.book.chat(desk.doc, chat)?.turns.lastOrNull?.answers.lastOrNull;
      if (last?.state == AnswerState.broken) throw last!.problem ?? const AiProblem(Trouble.broken, 'No answer came.');
    } on AiProblem catch (e) {
      if (ask == _asked) failed(e.message);
      return;
    }
    _written = true;
    _read(last?.text ?? '');
    if (_step == VoiceStep.thinks) _go(VoiceStep.listens); // nothing in it to be read aloud
  }

  void _follow() {
    if (_answer == null || _written) return;
    if (chats.coming[_desk!.chat] case final c? when c.answer.text.isNotEmpty) _read(c.answer.text);
  }

  void _read(String text) {
    for (final s in _answer!.more(text, done: _written)) {
      _go(VoiceStep.speaks);
      _voice!.say(s);
    }
  }

  @override
  void silent() {
    // Otherwise more of the answer is still to come.
    if (_step == VoiceStep.speaks) _go(_written ? VoiceStep.listens : VoiceStep.thinks);
  }

  @override
  void dispose() {
    end();
    level.dispose();
    super.dispose();
  }
}
