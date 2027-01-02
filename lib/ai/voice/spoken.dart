import '../quotes.dart';

/// An answer that is coming in, as sentences to be read aloud.
class SpokenAnswer {
  int _at = 0;

  /// What can be read since the last time: whole sentences only, unless it is [done].
  List<String> more(String answer, {bool done = false}) {
    final text = splitAnswer(answer, coming: !done).whereType<String>().join();
    final out = <String>[];
    for (final m in _end.allMatches(text, _at)) {
      if (m.start < _at || _short.hasMatch(text.substring(_at, m.start + 1))) continue;
      out.add(text.substring(_at, m.end));
      _at = m.end;
    }
    if (done && _at < text.length) {
      out.add(text.substring(_at));
      _at = text.length;
    }
    return [
      for (final s in out)
        if (_plain(s) case final p when p.contains(RegExp(r'[\p{L}\p{N}]', unicode: true))) p,
    ];
  }

  static final _end = RegExp(r'[.!?:;]["”’)]*\s+|\n+');

  /// A point that ends no sentence: "Fig. 2", "et al. show", "3. Then".
  static final _short = RegExp(
    r'(^|[\s(])(e\.g|i\.e|cf|vs|al|etc|Figs?|Eqs?|Secs?|Tabs?|Refs?|Nos?|Dr|Prof|approx|\p{L})\.$|^\s*\d+\.$',
    unicode: true,
  );

  static String _plain(String s) => s
      .replaceAll(RegExp(r'\*\*|`|^\s*#+\s*'), '')
      .replaceFirst(RegExp(r'^\s*([-•]|\d+\.)\s+'), '')
      .replaceAllMapped(RegExp(r'\s+([.,;:!?])'), (m) => m[1]!)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
