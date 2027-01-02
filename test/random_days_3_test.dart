import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'sync_support.dart';

// One of eight files, so that they run side by side.
void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('paperdesk_random'));
  tearDown(() => tmp.deleteSync(recursive: true));

  for (var seed = 120; seed < 140; seed++) {
    test('random day $seed', () => randomDay(seed));
    test('random day $seed, with changes by hand in Drive', () => randomDay(seed, byHand: true));
  }
}
