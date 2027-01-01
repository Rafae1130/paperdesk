/// Synced records and the clock that orders them.
///
/// Everything a user can change about a paper (an annotation, its title, its folder) is one [Rec].
/// Two devices holding different versions of the same record keep the one with the larger clock, so
/// merging gives the same result in any order and any number of times.
library;

import 'dart:math' as math;

class Rec {
  const Rec(this.id, this.clock, this.data, {this.seen});

  factory Rec.fromJson(Map<String, Object?> j) {
    final clock = j['c']! as String;
    if (!_clockShape.hasMatch(clock)) throw FormatException('Bad clock', clock);
    return Rec(
      j['id']! as String,
      clock,
      (j['d'] as Map?)?.cast<String, Object?>(),
      seen: (j['s'] as Map?)?.cast<String, String>(),
    );
  }

  final String id;

  /// `<13-digit ms>-<6-digit counter>-<device>`; plain string order is time order.
  final String clock;

  /// Null once deleted. The record itself stays, so a deletion also wins over older edits.
  final Map<String, Object?>? data;

  /// Only for marks with words: which versions of other devices this one was written in the knowledge of (words.dart).
  final Map<String, String>? seen;

  bool get deleted => data == null;
  String get author => authorOf(clock);

  /// The first part of the clock: when it was written.
  String get time => timeOf(clock);
  static String timeOf(String clock) => clock.substring(0, HlcClock.prefixLength);
  static String authorOf(String clock) => clock.substring(HlcClock.prefixLength + 1);

  Map<String, Object?> toJson() => {'id': id, 'c': clock, 'd': data, 's': ?seen};
}

final _clockShape = RegExp(r'^\d{13}-\d{6}-.+$');

/// Hybrid logical clock: wall time, but never behind anything this device has already seen. An edit
/// made after seeing another device's edit therefore always wins, even if this device's time is slow.
class HlcClock {
  HlcClock(this.device, [this.last = '0000000000000-000000']);

  static const prefixLength = 20;

  final String device;

  /// Largest `<ms>-<counter>` issued or seen; must be persisted.
  String last;

  String next(int nowMs) {
    final seenMs = int.parse(last.substring(0, 13));
    final seenCount = int.parse(last.substring(14));
    var ms = math.max(nowMs, seenMs);
    var count = ms == seenMs ? seenCount + 1 : 0;
    if (count > 999999) {
      ms++;
      count = 0;
    }
    last = '${'$ms'.padLeft(13, '0')}-${'$count'.padLeft(6, '0')}';
    return '$last-$device';
  }

  void observe(String clock) {
    final prefix = clock.substring(0, prefixLength);
    if (prefix.compareTo(last) > 0) last = prefix;
  }
}
