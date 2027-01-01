/// What an answer says about places in the paper, and whether it is true.
library;

/// A place that an answer names: `[[p5|exact words]]`, or only `[[p5]]`.
class Ref {
  const Ref(this.page, this.quote, {this.paper});
  final int? paper;
  final int page;

  /// Empty if only the page is named.
  final String quote;
}

final _ref = RegExp(
  r'\[\[\s*(?:(\d{1,5})\s+)?p(?:ages?|\.)?\s*(\d{1,5})\s*(?:\|(.*?))?\]\](?!\])',
  caseSensitive: false,
  dotAll: true,
);

/// A place that an answer broke off in, wherever that was. Its words may have brackets of their own, as in "shown in [12]".
final _halfRef = RegExp(
  r'\[(?:\[\s*(?:\d{1,5}\s*)?(?:p(?:a(?:g(?:es?)?)?|\.)?\s*(?:\d{1,5}\s*(?:\|[^\[\]]*(?:\[[^\[\]]*\][^\[\]]*)*(?:\[[^\[\]]*)?)?\]?)?)?)?$',
  caseSensitive: false,
);

/// The answer as text ([String]) and places ([Ref]), in order. An unfinished place at its end is left out; while it still is [coming],
/// whatever may become one.
List<Object> splitAnswer(String text, {bool coming = false}) {
  final out = <Object>[];
  var from = 0;
  for (final m in _ref.allMatches(text)) {
    if (m.start > from) out.add(text.substring(from, m.start));
    out.add(Ref(int.parse(m[2]!), _bare(m[3] ?? ''), paper: m[1] == null ? null : int.parse(m[1]!)));
    from = m.end;
  }
  var rest = text.substring(from).replaceFirst(_halfRef, '');
  if (coming) {
    final open = rest.lastIndexOf('[[');
    if (open >= 0) {
      rest = rest.substring(0, open);
    } else if (rest.endsWith('[')) {
      rest = rest.substring(0, rest.length - 1);
    }
  }
  if (rest.isNotEmpty) out.add(rest);
  return out;
}

/// Without quotation marks around it.
String _bare(String s) => s.trim().replaceAll(RegExp('^["“”„\'‘’«»]+|["“”„\'‘’«»]+\$'), '').trim();

/// For the clipboard and for notes: places as "(p. 5)", with the [title] of the paper where there are several.
String plainAnswer(String text, {String? Function(int paper)? title}) => [
  for (final p in splitAnswer(text))
    if (p is Ref)
      '(${[if (p.paper case final n? when title != null) title(n) ?? 'a paper that is not here', 'p. ${p.page}'].join(', ')})'
    else
      (p as String).replaceAll('**', ''),
].join().trim();

/// A text reduced to its letters and digits, without what differs between a PDF's text and a quotation of it: spaces, line ends,
/// hyphens, quotation marks, capitals and letters drawn as one. [at] says where each of them stands in the text.
class Squeezed {
  Squeezed(String text) {
    final out = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (c >= 0xFB00 && c <= 0xFB06) {
        final letters = const ['ff', 'fi', 'fl', 'ffi', 'ffl', 'st', 'st'][c - 0xFB00];
        out.write(letters);
        at.addAll(List.filled(letters.length, i));
      } else if (_counts(c)) {
        final low = String.fromCharCode(c).toLowerCase();
        out.write(low);
        at.addAll(List.filled(low.length, i));
      }
    }
    letters = '$out';
  }

  late final String letters;
  final at = <int>[];

  static bool _counts(int c) =>
      c >= 0x61 && c <= 0x7A ||
      c >= 0x41 && c <= 0x5A ||
      c >= 0x30 && c <= 0x39 ||
      // Not spaces, signs and arrows, which are written in many ways, nor the two halves of rare characters.
      c >= 0xC0 &&
          c != 0xD7 &&
          c != 0xF7 &&
          !(c >= 0x2000 && c <= 0x2BFF) &&
          !(c >= 0x3000 && c <= 0x3003) &&
          !(c >= 0xD800 && c <= 0xF8FF) &&
          c < 0xFFF0;
}

/// Where [quote] stands in a page's text: from the first to the last letter, both included. A quotation may leave something out with
/// dots; then its pieces must follow each other. [next] is the page after it, where a passage may end.
({int from, int to})? findQuote(String quote, Squeezed page, [Squeezed? next]) {
  final pieces = [for (final p in quote.split(RegExp(r'\[?(?:…|\.\s?\.\s?\.)\]?'))) Squeezed(p).letters]
      .where((p) => p.isNotEmpty)
      .toList();
  if (pieces.isEmpty) return null;
  final all = next == null ? page.letters : page.letters + next.letters, here = page.letters.length;
  var start = all.indexOf(pieces.first);
  while (start >= 0 && start < here) {
    var end = start + pieces.first.length;
    var fits = true;
    for (final p in pieces.skip(1)) {
      final i = all.indexOf(p, end);
      if (i < 0) {
        fits = false;
        break;
      }
      end = i + p.length;
    }
    if (fits) return (from: page.at[start], to: page.at[(end < here ? end : here) - 1]);
    start = all.indexOf(pieces.first, start + 1);
  }
  return null;
}
