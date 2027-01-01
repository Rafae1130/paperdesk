/// What a PDF file is made of: the paper itself, called its base, and marks of Paperdesk that a program has written into it.
///
/// This version writes no such files. It reads them, so that a later one can put them into Drive. Format 1:
///
///     <the paper's own bytes, unchanged>                         the base
///     <incremental update: the marks as annotations, each with its ID as /NM, and this object>
///     N 0 obj
///     << /Type /PaperdeskMarks /Length L >>                      never compressed or encrypted
///     stream
///     {"v":1,"base":{"size":S,"md5":"…"},"marks":{"<ID>":"<clock>",…}}
///     endstream
///     endobj
///     <cross-reference table or stream>
///     %PaperdeskMarks 1 <where the JSON begins in the file> <its length>
///     startxref
///     <number>
///     %%EOF
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../platform/platform.dart';
import 'fingerprint.dart';

class PdfContents {
  const PdfContents._(this.whole, {this.base, this.marks = const {}, this.unsure = false});

  /// The format this version can read. Each device says so in its notes files.
  static const reads = 1;

  final Fingerprint whole;

  /// The paper without the marks, the first bytes of the file. Null unless the file ends as Paperdesk writes it and the base is unharmed:
  /// then nothing can be taken out.
  final Fingerprint? base;

  /// The marks that are in the file, with their clocks where it tells them.
  final Map<String, String?> marks;

  /// Paperdesk's marks are in it, but which ones cannot be read.
  final bool unsure;

  static Future<PdfContents> read(String file) async => of(await readFile(file));

  static Future<PdfContents> of(Uint8List bytes) async {
    final whole = fingerprintOf(bytes);
    if (_atEnd(bytes) case (:final base, :final marks)) return PdfContents._(whole, base: base, marks: marks);
    final traces = _Traces();
    await traces.look(bytes);
    return PdfContents._(whole, marks: traces.marks, unsure: traces.unsure);
  }

  static final _end = RegExp(r'%PaperdeskMarks 1 (\d{1,12}) (\d{1,12})\r?\nstartxref\s+\d+\s+%%EOF\s*$');

  static ({Fingerprint base, Map<String, String?> marks})? _atEnd(Uint8List bytes) {
    final end = latin1.decode(Uint8List.sublistView(bytes, math.max(0, bytes.length - 200)));
    final m = _end.firstMatch(end);
    if (m == null) return null;
    final from = int.parse(m[1]!), to = from + int.parse(m[2]!);
    if (to > bytes.length) return null;
    final list = _list(Uint8List.sublistView(bytes, from, to));
    if (list?.base case final base? when base.size > 0 && base.size <= from) {
      if (fingerprintOf(Uint8List.sublistView(bytes, 0, base.size)) == base) return (base: base, marks: list!.marks);
    }
    return null;
  }

  static ({Fingerprint? base, Map<String, String?> marks})? _list(List<int> json) {
    try {
      final j = jsonDecode(utf8.decode(json)) as Map;
      if (j['v'] != 1) return null;
      final marks = (j['marks'] as Map).cast<String, String?>();
      return (
        base: switch (j['base']) {
          {'size': final int size, 'md5': final String md5} => (size: size, md5: md5),
          _ => null,
        },
        marks: {...marks},
      );
    } catch (_) {
      return null;
    }
  }
}

/// Looks for Paperdesk's marks in a file that does not end as Paperdesk writes it: another program may have saved it anew, or somebody
/// put an exported copy in the place of the original. Each mark carries its ID as its /NM, in exported copies too.
class _Traces {
  final marks = <String, String?>{};
  bool _found = false, _listed = false;
  bool get unsure => _found && !_listed && marks.isEmpty;

  static final _id = RegExp(r'^[0-9a-f]{32}$'); // as Store.newId makes them

  Future<void> look(Uint8List bytes) async {
    // Objects may lie packed together in streams.
    for (final at in _names(bytes)) {
      if (await _stream(bytes, at) case final unpacked?) _names(unpacked);
    }
  }

  /// Takes in what stands there openly. Returns where packed objects, or a packed list, begin.
  List<int> _names(Uint8List b) {
    final packed = <int>[];
    for (var i = b.indexOf(0x2f); i >= 0 && i + 4 < b.length; i = b.indexOf(0x2f, i + 1)) {
      if (b[i + 1] == 0x4e && b[i + 2] == 0x4d) {
        final name = _string(b, i + 3);
        if (_id.hasMatch(name)) marks.putIfAbsent(name, () => null);
      } else if (_isAt(b, i + 1, 'ObjStm')) {
        packed.add(i);
      } else if (_isAt(b, i + 1, 'PaperdeskMarks')) {
        _found = true;
        packed.add(i);
      }
    }
    return packed;
  }

  static bool _isAt(Uint8List b, int at, String word) {
    if (at + word.length > b.length) return false;
    for (var i = 0; i < word.length; i++) {
      if (b[at + i] != word.codeUnitAt(i)) return false;
    }
    return true;
  }

  /// The text that begins at [at], in one of the two ways of writing it. Only as good as needed to read an ID.
  static String _string(Uint8List b, int at) {
    while (at < b.length && b[at] <= 0x20) {
      at++;
    }
    if (at >= b.length) return '';
    final hex = b[at] == 0x3c;
    if (!hex && b[at] != 0x28) return '';
    final end = b.indexOf(hex ? 0x3e : 0x29, at + 1);
    if (end < 0 || end - at > 200) return '';
    List<int> text = Uint8List.sublistView(b, at + 1, end);
    if (hex) {
      final digits = latin1.decode(text).replaceAll(RegExp(r'\s'), '');
      text = [for (var i = 0; i + 1 < digits.length; i += 2) int.tryParse(digits.substring(i, i + 2), radix: 16) ?? 0];
    }
    // Two bytes for each letter, with a mark in front, is allowed too.
    return latin1.decode([
      for (final c in text)
        if (c != 0 && c < 0x80) c,
    ]);
  }

  /// Unpacks the stream whose description has a name at [at].
  Future<Uint8List?> _stream(Uint8List b, int at) async {
    var i = at;
    while (i < b.length && i < at + 2000 && !_isAt(b, i, 'stream')) {
      if (_isAt(b, i, 'endobj')) return null;
      i++;
    }
    if (!_isAt(b, i, 'stream')) return null;
    final about = latin1.decode(Uint8List.sublistView(b, math.max(0, at - 500), i));
    final own = about.substring(about.lastIndexOf('obj', about.length) + 1);
    var from = i + 6;
    if (from < b.length && b[from] == 0x0d) from++;
    if (from < b.length && b[from] == 0x0a) from++;
    var to = b.length;
    if (RegExp(r'/Length\s+(\d+)(?!\s+\d+\s+R|\d)').firstMatch(own)?[1] case final length?) {
      to = math.min(to, from + int.parse(length));
    } else {
      for (var e = from; e < b.length; e++) {
        if (b[e] == 0x65 && _isAt(b, e, 'endstream')) {
          to = e;
          break;
        }
      }
    }
    var data = Uint8List.sublistView(b, from, to);
    if (own.contains('/FlateDecode')) {
      data = await inflate(data);
    } else if (own.contains('/Filter')) {
      return null;
    }
    if (_isAt(b, at + 1, 'ObjStm')) return data;
    if (PdfContents._list(data) case final list?) {
      _listed = true;
      marks.addAll(list.marks);
    }
    return null;
  }
}
