/// Two devices may change the same note before they hear of each other. Of everything else the newer version simply wins. But nobody's
/// words may be lost, so here the two versions are put together: the place and the colour of the newer one, and the words of both.
///
/// For that, each version of a note or a text says in [Rec.seen] what its writer knew: of every other device the newest version of this
/// mark, as the first part of its clock. Under "" are the whole clocks of the versions that its words are from, if they are not its own:
/// after a move, or when two versions were put together. Every device comes to the same words, whatever it hears of first.
///
/// Earlier versions of the app say nothing of that. Whoever wrote there is taken to have known everything older, except what its writer
/// had not sent yet. A version written over such a one inherits that: under "*" is the time up to which it holds.
library;

import 'records.dart';

typedef MarkData = Map<String, Object?>;

/// Whether [data] is of a mark with words that the user wrote.
bool hasWords(MarkData? data) => data != null && (data['k'] == 'note' || data['k'] == 'text');

/// Whether [r] is, or was, such a mark, as far as it says.
bool ofWords(Rec r) => r.seen != null || hasWords(r.data);

/// The versions that the words of [r] are from; for a deleted one, the deletion.
List<String> _from(Rec r) => r.seen?['']?.split(' ') ?? [r.clock];

/// [unsent]: whether a version has never left this device.
bool _knows(Rec r, String clock, bool Function(String clock)? unsent) {
  final by = Rec.authorOf(clock), at = Rec.timeOf(clock);
  return by == r.author && at.compareTo(r.time) <= 0 ||
      at.compareTo(r.seen?[by] ?? '') <= 0 ||
      _from(r).contains(clock) ||
      at.compareTo(r.seen == null ? r.time : r.seen!['*'] ?? '') <= 0 && !(unsent?.call(clock) ?? false);
}

/// Everything that either of them knew, and both themselves.
Map<String, String> _allSeen(Rec a, Rec b) {
  final all = {...?a.seen}..remove('');
  void add(String by, String at) => by.isNotEmpty && at.compareTo(all[by] ?? '') > 0 ? all[by] = at : null;
  b.seen?.forEach(add);
  for (final r in [a, b]) {
    add(r.author, r.time);
    if (r.seen == null) add('*', r.time);
  }
  return all;
}

/// What [Rec.seen] is for a new version with [data], written by [device] over [before]. Null for marks without words.
Map<String, String>? seenIn(MarkData? data, {required Rec? before, required String device}) {
  if (!hasWords(data) && !(before != null && ofWords(before))) return null;
  final seen = {...?before?.seen}..remove('');
  if (before != null) {
    if (before.seen == null) seen['*'] = before.time;
    seen[before.author] = before.time;
    if (hasWords(data) && hasWords(before.data) && data!['t'] == before.data!['t']) seen[''] = _from(before).join(' ');
  }
  return seen..remove(device);
}

/// What [older] and [newer], two versions of the same mark, come to. [same] if that is what [newer] is already. [unsent]: whether a
/// version has never left this device.
({MarkData? data, Map<String, String> seen, bool same}) together(
  Rec older,
  Rec newer, {
  bool Function(String clock)? unsent,
}) {
  final seen = _allSeen(older, newer);
  ({MarkData? data, Map<String, String> seen, bool same}) words(
    MarkData? data,
    Iterable<String> from, {
    bool same = false,
  }) => (
    data: data,
    seen: {
      ...seen,
      '': (({...from}.toList()..sort()).join(' ')),
    },
    same: same,
  );
  final ofNewer = _from(newer), ofOlder = _from(older), stands = words(newer.data, ofNewer, same: true);

  // Nothing new in the older one.
  if (ofOlder.every((c) => _knows(newer, c, unsent))) return stands;

  final a = older.data, b = newer.data;
  // The newer one was only moved, or given another colour, by somebody who had not heard that there are other words, or none any more.
  if (ofNewer.every((c) => _knows(older, c, unsent))) {
    return words(a == null || b == null ? a : _with(b, '${a['t']}'), ofOlder, same: a == null && b == null);
  }

  // Both wrote.
  if (!hasWords(a)) return words(b, ofNewer, same: true);
  if (b == null) return words(a, ofOlder);
  final now = bothWords('${b['t']}', '${a!['t']}');
  return words(now == b['t'] ? b : _with(b, now), [...ofNewer, ...ofOlder], same: now == b['t']);
}

/// The words of [first], and after them the paragraphs of [second] that are not among them. Only whole paragraphs count as the same: "5 mg"
/// is no part of "0.5 mg". Those of [known] are not added either.
String bothWords(String first, String second, {String known = ''}) {
  String plain(String p) => p.trim().replaceAll(RegExp(r'\s+'), ' ');
  final there = {'', for (final p in '$first\n\n$known'.split('\n\n')) plain(p)};
  return [first, ...second.split('\n\n').where((p) => !there.contains(plain(p)))].join('\n\n');
}

/// The box of a text on the page is measured where the size of the page is known.
MarkData _with(MarkData data, String words) => {...data, 't': words, if (data['k'] == 'text') 'u': true};
