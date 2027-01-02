import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/problem_log.dart';

void main() {
  var now = DateTime(2027, 1, 2, 16);
  late ProblemLog log;
  String? saved;
  setUp(() {
    now = DateTime(2027, 1, 2, 16);
    saved = null;
    log = ProblemLog(clock: () => now)..begin(save: (s) => saved = s);
  });
  tearDown(() => log.end());
  void pass(int ms) => now = now.add(Duration(milliseconds: ms));

  test('a lag is kept with what the app did before, and is there after the next start', () {
    log
      ..doing(Doing.answers)
      ..doing(Doing.closesChat);
    pass(2400);
    log
      ..stoodStill(2400)
      ..moved([16, 17, 400, 16])
      ..shown(false); // writes what waits
    expect(
      [for (final p in log.all) p.title],
      ['Stood still for 2.4 s', 'Not smooth: 0.40 s for one picture, 1 of 4 too late'],
    );
    expect(log.all.first.before.take(2), [(Doing.closesChat, 2.4), (Doing.answers, 2.4)]);

    final next = ProblemLog(clock: () => now)..begin(saved: saved, save: (_) {});
    addTearDown(next.end);
    expect(next.text, log.text);
    expect(next.text, contains('before: closed the chat 2.4 s, got an answer 2.4 s'));
  });

  test('what is smooth, or nearly, is no problem', () {
    log
      ..moved([])
      ..moved([for (var i = 0; i < 60; i++) 16.7, 60, 55]);
    expect(log.all, isEmpty);
  });

  test('nothing of the user gets in with an error', () {
    final trace = StackTrace.fromString(
      '#0  Shelf.open (package:paperdesk/core/pdf_shelf.dart:12:3)\n'
      'aB@https://example.org/main.dart.js:123:456\n'
      '#1  main (file:///D:/People/Jane Doe/app/lib/main.dart:7:1)',
    );
    for (final e in <Object>[
      const FormatException('"My secret thesis.pdf" is not a PDF'),
      StateError('No pages in My thesis.pdf'),
      StateError('Not read my secret thesis'),
      StateError('Jane said: "why?"'),
      StateError('jane@example.org'),
      ArgumentError.value('My secret thesis', 'name'),
      Exception('My secret thesis'),
      'My secret thesis',
    ]) {
      log.error(e, trace);
    }
    for (final secret in ['secret', 'thesis', 'Jane', 'jane', 'People', 'example.org', 'why']) {
      expect(log.text, isNot(contains(secret)));
      expect(jsonEncode(log.all), isNot(contains(secret)));
    }
    expect(log.text, contains('FormatException'));
    expect(log.text, contains('package:paperdesk/core/pdf_shelf.dart:12:3 main.dart.js:123:456 main.dart:7:1'));
  });

  test('errors of the program say what they are', () {
    String? of(void Function() f) {
      try {
        f();
      } catch (e, s) {
        log.error(e, s);
      }
      return log.all.last.title;
    }

    expect(of(() => <int>[].first), 'Bad state: No element');
    expect(of(() => <int>[1][3]), startsWith('RangeError'));
    expect(of(() => (null as dynamic)!), 'Null check operator used on a null value');
    expect(of(() => ('a' as dynamic) as int), "type 'String' is not a subtype of type 'int'");
  });

  test('the same error over and over is one entry, and the list does not grow without end', () {
    for (var i = 0; i < 1000; i++) {
      log.error(StateError('No element'));
    }
    expect((log.all.length, log.all.single.times), (1, 1000));
    for (var i = 0; i < 1000; i++) {
      log.stoodStill(600 + i);
    }
    expect(log.all.length, 150);
    log.clear();
    expect((log.all.length, saved), (0, '[]'));
  });

  test('a list that cannot be read does not stop the app', () {
    final other = ProblemLog()..begin(saved: '{"no', save: (_) {});
    addTearDown(other.end);
    expect(other.all, isEmpty);
  });
}
