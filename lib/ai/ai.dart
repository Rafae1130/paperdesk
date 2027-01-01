/// What the chat needs from an AI. Each of them is a part of its own; the chat knows only this.
library;

import 'dart:typed_data';

/// The whole chat can be left out of a build: `--dart-define=CHAT=false`. Chats that are there stay, and go on syncing.
const chatOn = bool.fromEnvironment('CHAT', defaultValue: true);

enum Trouble {
  /// No connection, or nobody answers.
  offline,

  /// Needs the user to sign in.
  signIn,

  /// The allowance of the subscription is used up.
  limit,

  /// The AI or its maker will not answer this.
  refused,

  /// It began, and broke off.
  broken,

  /// Not there on this device.
  missing,

  /// "Never send to an AI".
  closed,
}

/// [message] is a plain sentence for the user. Never with a part of a question, an answer, a paper or a sign-in in it.
class AiProblem implements Exception {
  const AiProblem(this.trouble, this.message, {this.until});
  final Trouble trouble;
  final String message;

  /// When the allowance is back, if that is known.
  final DateTime? until;
  @override
  String toString() => message;
}

/// One message of the talk as the AI gets it.
class Said {
  const Said(this.id, {required this.byReader, required this.text, this.pictures = const []});
  final String id;
  final bool byReader;
  final String text;

  /// PNG.
  final List<Uint8List> pictures;
}

/// Everything that goes to the AI for one answer.
class Talk {
  const Talk({
    required this.chat,
    required this.answer,
    required this.instructions,
    required this.paper,
    required this.before,
    required this.question,
    required this.check,
    this.model,
  });

  /// [answer] is the number that the answer will have.
  final String chat, answer, instructions;

  /// The text of the paper, or of some of its pages; null if it does not go along.
  final String? paper;
  final List<Said> before;
  final Said question;
  final String? model;

  /// Call right before something is sent. Throws if nothing may be sent any more.
  final void Function() check;
}

typedef AiModel = ({String id, String name});

abstract class Ai {
  /// As it is kept in the chats.
  String get id;
  String get name;

  /// Why it cannot be used on this device at all, in one sentence; null if it can.
  String? get missing;

  /// False if the user has to sign in first, as far as is known.
  bool get signedIn;

  /// What the user can choose; the first is preset.
  List<AiModel> get models;

  /// The answer, word by word. Ends by itself only if the answer is complete; otherwise with an [AiProblem]. Cancelling stops it.
  Stream<String> answer(Talk talk);

  /// The chat is no longer on the screen.
  void leave(String chat) {}
  void close() {}
}
