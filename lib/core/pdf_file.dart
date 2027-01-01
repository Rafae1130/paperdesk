/// Reads as much of a PDF's structure as is needed to append something to it: where its objects are, and its pages. Old and new
/// cross-reference tables, packed objects, earlier revisions and linearized files. Nothing is repaired: a file that is not in order, and
/// one that is encrypted or signed, is refused.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../platform/platform.dart';

/// Why a PDF is left as it is.
enum PdfRefusal { encrypted, signed, damaged }

class PdfRefused implements Exception {
  const PdfRefused(this.why, [this.detail = '']);
  final PdfRefusal why;
  final String detail;
  @override
  String toString() => 'PDF refused: ${why.name} $detail';
}

Never _damaged(String detail) => throw PdfRefused(PdfRefusal.damaged, detail);

typedef PdfRef = ({int number, int gen});

class PdfName {
  const PdfName(this.name);
  final String name;
  @override
  bool operator ==(Object other) => other is PdfName && other.name == name;
  @override
  int get hashCode => name.hashCode;
}

/// A dictionary, and where each entry stands in the bytes that it was read from.
class PdfDict {
  final values = <String, Object?>{};
  final spans = <String, ({int from, int to})>{};
  Object? operator [](String key) => values[key];
}

/// Reads values from [b], beginning at [at].
class PdfReader {
  PdfReader(this.b, this.at);
  final Uint8List b;
  int at;

  static bool _space(int c) => c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0;
  static bool _ends(int c) =>
      _space(c) ||
      c == 0x28 ||
      c == 0x29 ||
      c == 0x3c ||
      c == 0x3e ||
      c == 0x5b ||
      c == 0x5d ||
      c == 0x7b ||
      c == 0x7d ||
      c == 0x2f ||
      c == 0x25;

  void skip() {
    while (at < b.length) {
      if (_space(b[at])) {
        at++;
      } else if (b[at] == 0x25) {
        while (at < b.length && b[at] != 10 && b[at] != 13) {
          at++;
        }
      } else {
        return;
      }
    }
  }

  bool isAt(String word) {
    if (at + word.length > b.length) return false;
    for (var i = 0; i < word.length; i++) {
      if (b[at + i] != word.codeUnitAt(i)) return false;
    }
    return true;
  }

  /// Passes [word] if it stands here.
  bool take(String word) {
    skip();
    if (!isAt(word)) return false;
    at += word.length;
    return true;
  }

  String _word() {
    final from = at;
    while (at < b.length && !_ends(b[at])) {
      at++;
    }
    return latin1.decode(Uint8List.sublistView(b, from, at));
  }

  int? integer() {
    skip();
    final from = at, n = int.tryParse(_word());
    if (n == null) at = from;
    return n;
  }

  /// Names, numbers, [PdfRef]s, [PdfDict]s, lists, booleans and null. Of a string, its bytes.
  Object? value([int depth = 0]) {
    if (depth > 60) _damaged('nested too deeply');
    skip();
    if (at >= b.length) _damaged('ends too early');
    final c = b[at];
    if (c == 0x2f) {
      at++;
      return PdfName(_unescaped(_word()));
    }
    if (c == 0x28) return _string();
    if (c == 0x5b) {
      at++;
      final list = <Object?>[];
      while (!take(']')) {
        list.add(value(depth + 1));
      }
      return list;
    }
    if (c == 0x3c) {
      if (at + 1 < b.length && b[at + 1] == 0x3c) return _dict(depth);
      final end = b.indexOf(0x3e, at);
      if (end < 0) _damaged('open string');
      final digits = latin1.decode(Uint8List.sublistView(b, at + 1, end)).replaceAll(RegExp(r'\s'), '');
      at = end + 1;
      return Uint8List.fromList([
        for (var i = 0; i < digits.length; i += 2)
          int.tryParse(digits.substring(i, math.min(i + 2, digits.length)).padRight(2, '0'), radix: 16) ?? 0,
      ]);
    }
    final word = _word();
    switch (word) {
      case 'true':
        return true;
      case 'false':
        return false;
      case 'null':
        return null;
      case '':
        _damaged('unexpected character');
    }
    final n = num.tryParse(word);
    if (n == null) {
      // Written by careless programs, such as "--5" or "1.2.3"; as a value nobody here looks at, it does no harm.
      if (RegExp(r'^[-+.\d]+$').hasMatch(word)) return 0;
      _damaged('unknown word');
    }
    if (n is int && n >= 0) {
      final after = at, gen = integer();
      if (gen != null && gen >= 0) {
        skip();
        if (at < b.length && b[at] == 0x52 && (at + 1 == b.length || _ends(b[at + 1]))) {
          at++;
          return (number: n, gen: gen);
        }
      }
      at = after;
    }
    return n;
  }

  static String _unescaped(String name) => !name.contains('#')
      ? name
      : name.replaceAllMapped(RegExp('#([0-9a-fA-F]{2})'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)));

  Uint8List _string() {
    final out = BytesBuilder();
    var open = 0;
    while (at < b.length) {
      final c = b[at++];
      if (c == 0x5c) {
        if (at < b.length) out.addByte(b[at++]); // only the length matters here, not what the escape means
        continue;
      }
      if (c == 0x28 && open++ == 0) continue;
      if (c == 0x29 && --open == 0) return out.takeBytes();
      out.addByte(c);
    }
    _damaged('open string');
  }

  PdfDict _dict(int depth) {
    at += 2;
    final d = PdfDict();
    while (true) {
      skip();
      if (take('>>')) return d;
      final from = at;
      if (at >= b.length || b[at] != 0x2f) _damaged('dictionary');
      final key = (value(depth + 1)! as PdfName).name, v = value(depth + 1);
      d.values[key] = v;
      d.spans[key] = (from: from, to: at);
    }
  }
}

/// An object as it stands in the file, or in the unpacked stream it lies in.
class PdfObject {
  const PdfObject(this.bytes, this.from, this.to, this.value, this.gen);
  final Uint8List bytes;
  final int from, to, gen;
  final Object? value;
}

/// A page as the one who adds annotations needs it.
class PdfPagePlace {
  const PdfPagePlace(this.ref, this.left, this.bottom, this.wide, this.high, this.turns);
  final PdfRef ref;

  /// The corner of the visible page, from where marks are counted, and its size as it is stored, not as it is shown turned.
  final double left, bottom, wide, high;
  final int turns;
}

class PdfFile {
  PdfFile._(this.bytes);
  final Uint8List bytes;

  /// Where each object is: at a place in the file, or packed in a stream. Null for those no longer there.
  final _places = <int, ({int at, int gen, int? packedIn})?>{};
  late final PdfDict trailer;
  late final int lastTable;

  /// Whether the newest cross-reference table is a stream.
  late final bool packedTable;
  int size = 0;
  final _unpacked = <int, ({Uint8List data, Map<int, int> at})>{};

  static Future<PdfFile> read(Uint8List bytes) async {
    final f = PdfFile._(bytes);
    try {
      await f._readTables();
    } on PdfRefused {
      rethrow;
    } catch (e) {
      _damaged('$e'); // whatever it is, this file is not one to write into
    }
    return f;
  }

  Future<void> _readTables() async {
    if (!latin1.decode(Uint8List.sublistView(bytes, 0, math.min(8, bytes.length))).startsWith('%PDF-')) {
      _damaged('does not begin as a PDF');
    }
    final tail = math.max(0, bytes.length - 2048), end = latin1.decode(Uint8List.sublistView(bytes, tail));
    final m = RegExp(r'startxref\s+(\d+)\s+%%EOF').allMatches(end).lastOrNull;
    if (m == null) _damaged('no end');
    lastTable = int.parse(m[1]!);
    PdfDict? first;
    final seen = <int>{}, next = [lastTable];
    while (next.isNotEmpty) {
      final at = next.removeAt(0);
      if (!seen.add(at)) continue;
      if (at < 0 || at >= bytes.length) _damaged('table out of reach');
      final r = PdfReader(bytes, at);
      final PdfDict about;
      if (r.take('xref')) {
        about = _table(r);
        if (first == null) packedTable = false;
        if (about['XRefStm'] case final int packed) next.insert(0, packed);
      } else {
        about = await _packedTable(at);
        if (first == null) packedTable = true;
      }
      first ??= about;
      if (about['Encrypt'] != null) throw const PdfRefused(PdfRefusal.encrypted);
      if (about['Size'] case final int s) size = math.max(size, s);
      if (about['Prev'] case final num prev) next.add(prev.toInt());
    }
    trailer = first!;
    if (trailer['Root'] is! PdfRef) _damaged('no root');
    for (final n in _places.keys) {
      if (n >= size) size = n + 1;
    }
  }

  PdfDict _table(PdfReader r) {
    while (true) {
      if (r.take('trailer')) break;
      final from = r.integer(), count = r.integer();
      if (from == null || count == null) _damaged('table');
      for (var i = 0; i < count; i++) {
        final at = r.integer(), gen = r.integer();
        if (at == null || gen == null) _damaged('table row');
        final used = r.take('n');
        if (!used && !r.take('f')) _damaged('table row');
        _places.putIfAbsent(from + i, () => used && at > 0 ? (at: at, gen: gen, packedIn: null) : null);
      }
    }
    final about = r.value();
    return about is PdfDict ? about : _damaged('no trailer');
  }

  Future<PdfDict> _packedTable(int at) async {
    final o = _objectAt(at, null), about = o.value;
    if (about is! PdfDict || about['Type'] != const PdfName('XRef')) _damaged('no table where one should be');
    final data = await _stream(o);
    final w = (about['W']! as List).cast<int>();
    final index = (about['Index'] as List?)?.cast<int>() ?? [0, about['Size']! as int];
    final row = w[0] + w[1] + w[2];
    if (row <= 0) _damaged('table rows');
    var i = 0;
    int field(int width, int fallback) {
      if (width == 0) return fallback;
      var v = 0;
      for (var k = 0; k < width; k++) {
        v = v * 256 + data[i++];
      }
      return v;
    }

    for (var s = 0; s + 1 < index.length; s += 2) {
      for (var n = index[s]; n < index[s] + index[s + 1]; n++) {
        if (i + row > data.length) _damaged('table too short');
        final kind = field(w[0], 1), a = field(w[1], 0), b = field(w[2], 0);
        _places.putIfAbsent(
          n,
          () => switch (kind) {
            1 => (at: a, gen: b, packedIn: null),
            2 => (at: b, gen: 0, packedIn: a),
            _ => null,
          },
        );
      }
    }
    return about;
  }

  /// The object at a place in the file. It must be there, with its number, or the table is wrong.
  PdfObject _objectAt(int at, int? number) {
    final r = PdfReader(bytes, at), n = r.integer(), gen = r.integer();
    if (n == null || gen == null || number != null && n != number || !r.take('obj')) _damaged('object $number');
    r.skip();
    final from = r.at, value = r.value();
    return PdfObject(bytes, from, r.at, value, gen);
  }

  Future<PdfObject?> object(int number) async {
    final place = _places[number];
    if (place == null) return null;
    final packed = place.packedIn;
    if (packed == null) return _objectAt(place.at, number);
    final stream = _unpacked[packed] ??= await _unpack(packed);
    final at = stream.at[number];
    if (at == null) _damaged('packed object $number');
    final r = PdfReader(stream.data, at)..skip();
    final from = r.at, value = r.value();
    return PdfObject(stream.data, from, r.at, value, 0);
  }

  Future<({Uint8List data, Map<int, int> at})> _unpack(int number) async {
    final place = _places[number];
    if (place == null || place.packedIn != null) _damaged('packed objects');
    final o = _objectAt(place.at, number), about = o.value as PdfDict, data = await _stream(o);
    final r = PdfReader(data, 0), first = about['First']! as int, at = <int, int>{};
    for (var i = 0; i < (about['N']! as int); i++) {
      final n = r.integer(), offset = r.integer();
      if (n == null || offset == null) _damaged('packed objects');
      at[n] = first + offset;
    }
    return (data: data, at: at);
  }

  /// Follows references.
  Future<Object?> resolve(Object? v) async {
    for (var i = 0; v is PdfRef; i++) {
      if (i == 20) _damaged('references in a circle');
      v = (await object(v.number))?.value;
    }
    return v;
  }

  Future<Uint8List> _stream(PdfObject o) async {
    final about = o.value as PdfDict, r = PdfReader(bytes, o.to);
    if (!r.take('stream')) _damaged('no stream');
    var from = r.at;
    if (from < bytes.length && bytes[from] == 13) from++;
    if (from < bytes.length && bytes[from] == 10) from++;
    final length = await resolve(about['Length']);
    if (length is! int || from + length > bytes.length) _damaged('stream length');
    final end = PdfReader(bytes, from + length);
    if (!end.take('endstream')) _damaged('stream end');
    final data = Uint8List.sublistView(bytes, from, from + length);
    var filter = about['Filter'], how = about['DecodeParms'];
    if (filter is List) filter = filter.length == 1 ? filter.single : (filter.isEmpty ? null : _damaged('filters'));
    if (how is List) how = how.firstOrNull;
    if (filter == null) return data;
    if (filter != const PdfName('FlateDecode')) _damaged('filter');
    final out = await inflate(data);
    how = await resolve(how);
    if (how is! PdfDict) return out;
    final predictor = how['Predictor'] as int? ?? 1;
    if (predictor < 2) return out;
    if (predictor < 10) _damaged('predictor');
    return _rows(
      out,
      ((how['Colors'] as int? ?? 1) * (how['BitsPerComponent'] as int? ?? 8) + 7) ~/ 8,
      how['Columns'] as int? ?? 1,
    );
  }

  /// Undoes what PNG does to each row before packing.
  static Uint8List _rows(Uint8List b, int pixel, int width) {
    final row = width * pixel, n = b.length ~/ (row + 1), out = Uint8List(n * row);
    for (var y = 0; y < n; y++) {
      final kind = b[y * (row + 1)], from = y * (row + 1) + 1, to = y * row;
      for (var x = 0; x < row; x++) {
        final left = x < pixel ? 0 : out[to + x - pixel], up = y == 0 ? 0 : out[to + x - row];
        final corner = x < pixel || y == 0 ? 0 : out[to + x - row - pixel];
        final guess = switch (kind) {
          0 => 0,
          1 => left,
          2 => up,
          3 => (left + up) ~/ 2,
          4 => _paeth(left, up, corner),
          _ => _damaged('row'),
        };
        out[to + x] = b[from + x] + guess;
      }
    }
    return out;
  }

  static int _paeth(int a, int b, int c) {
    final p = a + b - c, pa = (p - a).abs(), pb = (p - b).abs(), pc = (p - c).abs();
    return pa <= pb && pa <= pc ? a : (pb <= pc ? b : c);
  }

  /// All pages in order. [rest] is awaited now and then, so that the app stays quick.
  Future<List<PdfPagePlace>> pages(Future<void> Function() rest) async {
    try {
      final root = await resolve(trailer['Root']);
      if (root is! PdfDict) _damaged('no catalogue');
      // A permission or a signature that covers the file would be broken by adding to it.
      if (root['Perms'] != null) throw const PdfRefused(PdfRefusal.signed);
      if (await resolve(root['AcroForm']) case final PdfDict form) {
        if (await resolve(form['SigFlags']) case final int flags when flags & 1 != 0) {
          throw const PdfRefused(PdfRefusal.signed);
        }
      }
      final top = root['Pages'], out = <PdfPagePlace>[], seen = <int>{};
      if (top is! PdfRef) _damaged('no pages');
      Future<void> walk(PdfRef ref, Map<String, Object?> above, int depth) async {
        if (!seen.add(ref.number) || depth > 60) _damaged('pages in a circle');
        await rest();
        final o = await object(ref.number), d = o?.value;
        if (d is! PdfDict) _damaged('page ${ref.number}');
        final has = {
          ...above,
          for (final k in const ['MediaBox', 'CropBox', 'Rotate'])
            if (d[k] != null) k: d[k],
        };
        if (d['Kids'] case final kids? when d['Type'] != const PdfName('Page')) {
          for (final k in (await resolve(kids))! as List) {
            await walk(k as PdfRef, has, depth + 1);
          }
          return;
        }
        final media = await _box(has['MediaBox']) ?? const [0, 0, 612, 792], crop = await _box(has['CropBox']);
        final turn = await resolve(has['Rotate']);
        final left = crop == null ? media[0] : math.max(crop[0], media[0]);
        final bottom = crop == null ? media[1] : math.max(crop[1], media[1]);
        out.add(
          PdfPagePlace(
            (number: ref.number, gen: o!.gen),
            left.toDouble(),
            bottom.toDouble(),
            (crop == null ? media[2] : math.min(crop[2], media[2])).toDouble() - left,
            (crop == null ? media[3] : math.min(crop[3], media[3])).toDouble() - bottom,
            turn is num ? (turn ~/ 90) % 4 : 0,
          ),
        );
      }

      await walk(top, const {}, 0);
      final count = await resolve((await resolve(top) as PdfDict)['Count']);
      if (out.isEmpty || count != out.length) _damaged('number of pages');
      return out;
    } on PdfRefused {
      rethrow;
    } catch (e) {
      _damaged('$e');
    }
  }

  /// Left, bottom, right, top; null if there is no such area.
  Future<List<double>?> _box(Object? v) async {
    final list = await resolve(v);
    if (list is! List || list.length < 4) return null;
    final n = <double>[for (final x in list.take(4)) ((await resolve(x)) as num? ?? 0).toDouble()];
    final box = [math.min(n[0], n[2]), math.min(n[1], n[3]), math.max(n[0], n[2]), math.max(n[1], n[3])];
    return box[2] > box[0] && box[3] > box[1] ? box : null;
  }
}
