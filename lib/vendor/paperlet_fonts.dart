// From paperlet 0.4.0 (https://pub.dev/packages/paperlet), MIT; see paperlet_LICENSE.
import 'dart:convert' show latin1;
import 'dart:math' as math;
import 'dart:typed_data';

/// PDFium stores the free-text appearances Paperlet writes without the font they use (its
/// FPDFAnnot_SetAP adds no /Resources), and Apple PDFKit then draws nothing. Adds a Helvetica
/// resource to them as an incremental update (a port of paperlet_core's `add_fonts`). Files it
/// can't read this way (encrypted, xref streams, malformed) come back unchanged.
Uint8List addFonts(Uint8List pdf) {
  try {
    return _fontsAdded(pdf) ?? pdf;
  } on Object {
    return pdf; // a fix-up must never cost the user their save
  }
}

Uint8List? _fontsAdded(Uint8List pdf) {
  // Latin-1 maps bytes to chars one to one, so string offsets are byte offsets.
  final s = latin1.decode(pdf);
  final sx = s.lastIndexOf('startxref');
  final prevXref = _int(s.substring(sx + 9, math.min(s.length, sx + 40)))!;
  final offsets = <int, int>{};
  String? trailer;
  // Newest section first: the first offset seen for an object wins.
  for (int? at = prevXref; at != null;) {
    if (!s.startsWith('xref', at)) return null; // compressed xref stream
    final t = s.indexOf('trailer', at);
    final rows = s.substring(at + 4, t).split(RegExp(r'[\r\n]+')).map((r) => r.trim()).where((r) => r.isNotEmpty);
    final it = rows.iterator;
    while (it.moveNext()) {
      final head = it.current.split(RegExp(r'\s+'));
      final first = int.parse(head[0]);
      for (var k = 0; k < int.parse(head[1]); k++) {
        it.moveNext();
        final f = it.current.split(RegExp(r'\s+'));
        if (f[2] == 'n') offsets.putIfAbsent(first + k, () => int.parse(f[0]));
      }
    }
    final d = s.indexOf('<<', t);
    final dict = s.substring(d, _dictEnd(s, d));
    trailer ??= dict;
    at = _int(_value(dict, 'Prev'));
  }
  if (trailer == null || _value(trailer, 'Encrypt') != null) return null;
  final size = _int(_value(trailer, 'Size'))!;

  /// The body (between `obj` and `endobj`) of object [n].
  String? object(int n) {
    final o = offsets[n];
    if (o == null) return null;
    final start = s.indexOf('obj', o) + 3;
    var end = start;
    // Skip a stream's data by its /Length: binary data may contain "endobj".
    final d = _skip(s, start);
    if (s.startsWith('<<', d)) {
      final de = _dictEnd(s, d);
      final length = _value(s.substring(d, de), 'Length');
      final data = _skip(s, de);
      if (s.startsWith('stream', data) && length != null && !length.endsWith('R')) end = data + _int(length)!;
    }
    return s.substring(start, s.indexOf('endobj', end)).trim();
  }

  final updates = <int, String>{};
  int? font;
  for (final n in offsets.keys.toList()..sort()) {
    final body = object(n);
    if (body == null || !body.startsWith('<<')) continue;
    final dict = body.substring(0, _dictEnd(body, 0));
    if (_value(dict, 'Subtype') != '/FreeText') continue;
    final ap = _value(dict, 'AP');
    final stream = ap != null && ap.startsWith('<<') ? _ref(_value(ap, 'N')) : null;
    final sb = stream == null ? null : updates[stream] ?? object(stream);
    final d = sb?.indexOf('<<') ?? -1;
    if (sb == null || d < 0) continue;
    final end = _dictEnd(sb, d);
    if (_value(sb.substring(d, end), 'Resources') != null) continue;
    font ??= size;
    updates[font] = '<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>';
    updates[stream!] = '${sb.substring(0, end - 2)}/Resources<</Font<</Helv $font 0 R>>>>>>${sb.substring(end)}';
  }
  if (font == null) return null;

  final out = StringBuffer(s);
  if (!s.endsWith('\n')) out.write('\n');
  final at = <int, int>{};
  for (final n in updates.keys.toList()..sort()) {
    at[n] = out.length;
    out.write('$n 0 obj\n${updates[n]}\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n');
  for (final MapEntry(key: n, value: o) in at.entries) {
    out.write('$n 1\n${o.toString().padLeft(10, '0')} 00000 n\r\n');
  }
  out.write('trailer\n<</Size ${math.max(size, font + 1)}/Prev $prevXref');
  for (final k in ['Root', 'Info', 'ID']) {
    if (_value(trailer, k) case final v?) out.write('/$k $v');
  }
  out.write('>>\nstartxref\n$xref\n%%EOF\n');
  return latin1.encode(out.toString());
}

int? _int(String? s) => s == null ? null : int.tryParse(RegExp(r'^\s*(\d+)').firstMatch(s)?.group(1) ?? '');

/// The object number of the first `n g R` in [v].
int? _ref(String? v) => v == null ? null : _int(RegExp(r'(\d+)\s+\d+\s+R').firstMatch(v)?.group(1));

/// Raw text of top-level key [key] in [dict] (`<<...>>`), or null.
String? _value(String dict, String key) {
  var i = dict.indexOf('<<') + 2;
  while (true) {
    i = _skip(dict, i);
    if (i >= dict.length || dict.startsWith('>>', i)) return null;
    if (dict[i] != '/') throw FormatException('Bad dictionary key', dict, i);
    final keyEnd = _tokenEnd(dict, i + 1);
    final start = _skip(dict, keyEnd);
    final end = _valueEnd(dict, start);
    if (dict.substring(i + 1, keyEnd) == key) return dict.substring(start, end).trim();
    i = end;
  }
}

bool _isSpace(String c) => ' \t\r\n\f\x00'.contains(c);

int _skip(String s, int i) {
  while (i < s.length) {
    if (s[i] == '%') {
      while (i < s.length && s[i] != '\n' && s[i] != '\r') {
        i++;
      }
    } else if (_isSpace(s[i])) {
      i++;
    } else {
      break;
    }
  }
  return i;
}

int _tokenEnd(String s, int i) {
  while (i < s.length && !_isSpace(s[i]) && !'/[]<>()%{}'.contains(s[i])) {
    i++;
  }
  return i;
}

final _refAt = RegExp(r'\d+\s+\d+\s+R');

int _valueEnd(String s, int i) {
  if (s.startsWith('<<', i)) return _dictEnd(s, i);
  switch (s[i]) {
    case '<':
      return s.indexOf('>', i) + 1;
    case '(':
      var depth = 0;
      for (var j = i; j < s.length; j++) {
        if (s[j] == '\\') {
          j++;
        } else if (s[j] == '(') {
          depth++;
        } else if (s[j] == ')' && --depth == 0) {
          return j + 1;
        }
      }
      throw const FormatException('Unterminated string');
    case '[':
      var j = i + 1;
      while (true) {
        j = _skip(s, j);
        if (s[j] == ']') return j + 1;
        final next = _valueEnd(s, j);
        if (next <= j) throw FormatException('Bad array', s, j);
        j = next;
      }
    case '/':
      return _tokenEnd(s, i + 1);
    default: // reference, number, true/false/null
      return _refAt.matchAsPrefix(s, i)?.end ?? _tokenEnd(s, i);
  }
}

/// Index just past the `>>` matching the `<<` at [i].
int _dictEnd(String s, int i) {
  var j = i + 2;
  while (true) {
    j = _skip(s, j);
    if (s.startsWith('>>', j)) return j + 2;
    final next = _valueEnd(s, j);
    if (next <= j) throw FormatException('Bad dictionary', s, j);
    j = next;
  }
}
