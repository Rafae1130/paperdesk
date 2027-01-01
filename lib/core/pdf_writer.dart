/// Writes marks into a PDF as standard annotations, by appending to it: the paper's own bytes stay as they are, in front. The result has
/// the form that pdf_contents.dart describes, so that every device can take the paper out again. Plain Dart, the same in a browser.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../platform/platform.dart';
import '../platform/text_picture.dart';
import 'annotation.dart';
import 'fingerprint.dart';
import 'md5_sum.dart';
import 'pdf_file.dart';
import 'pdf_marks.dart';
import 'text_layout.dart';

typedef DatedMark = ({Annotation mark, String clock});

class MarkedPdf {
  const MarkedPdf(this.base, this.whole, this.tail, this.left);

  /// The paper, and the paper with [tail] behind it.
  final Fingerprint base, whole;
  final Uint8List tail;

  /// Marks on pages that the paper does not have.
  final int left;
}

/// Lets the app answer pen and finger in between: every few milliseconds of work it gives way.
class Breather {
  final _clock = Stopwatch()..start();
  Future<void> call() async {
    if (_clock.elapsedMilliseconds < 6) return;
    await Future<void>.delayed(Duration.zero);
    _clock.reset();
  }
}

/// Order on the page: highlights lowest, notes on top, as on the screen.
int _level(Annotation a) => switch (a) {
  Highlight() => 0,
  Note() => 2,
  _ => 1,
};

/// What [paper] becomes with these [marks] in it. Throws [PdfRefused] if it must stay as it is. [base] is what the paper should be.
Future<MarkedPdf> writeMarks(Uint8List paper, Fingerprint base, List<DatedMark> marks) async {
  final rest = Breather(), sum = Md5Sum();
  // The sum of the whole file begins with that of the paper, so the paper is gone through only once.
  const step = 128 << 10;
  for (var i = 0; i < paper.length; i += step) {
    final to = i + step < paper.length ? i + step : paper.length;
    sum.add(Uint8List.sublistView(paper, i, to));
    if (_signed(paper, i, to)) throw const PdfRefused(PdfRefusal.signed);
    await rest();
  }
  if (paper.length != base.size || sum.copy().close() != base.md5) {
    throw const PdfRefused(PdfRefusal.damaged, 'not the paper it should be');
  }
  if (marks.isEmpty) return MarkedPdf(base, base, Uint8List(0), 0);
  final file = await PdfFile.read(paper), pages = await file.pages(rest.call);
  final w = _Writer(file, rest);
  final sorted = [...marks]
    ..sort((a, b) {
      final l = _level(a.mark).compareTo(_level(b.mark));
      return l != 0 ? l : a.clock.compareTo(b.clock);
    });
  final byPage = <int, List<DatedMark>>{};
  var left = 0;
  for (final m in sorted) {
    m.mark.page >= 1 && m.mark.page <= pages.length ? (byPage[m.mark.page] ??= []).add(m) : left++;
  }
  for (final n in byPage.keys.toList()..sort()) {
    await w.page(pages[n - 1], byPage[n]!);
  }
  final tail = w.finish(base, {
    for (final list in byPage.values)
      for (final m in list) m.mark.id: m.clock,
  });
  sum.add(tail);
  return MarkedPdf(base, (size: paper.length + tail.length, md5: sum.close()), tail, left);
}

/// Whether a signature begins between two places. It names the bytes it covers, and always openly.
bool _signed(Uint8List b, int from, int to) {
  const word = '/ByteRange';
  for (var i = b.indexOf(0x2f, from); i >= 0 && i < to; i = b.indexOf(0x2f, i + 1)) {
    if (i + word.length > b.length || b[i + 1] != 0x42) continue;
    if (PdfReader(b, i).isAt(word)) return true;
  }
  return false;
}

String _n(double v) {
  final s = v.toStringAsFixed(2);
  return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
}

String _box(Box b) => '[${_n(b.l)} ${_n(b.b)} ${_n(b.r)} ${_n(b.t)}]';

/// A text that is not drawn: for letters beyond the simplest, two bytes each.
String _text(String s) {
  if (s.codeUnits.every((c) => c >= 0x20 && c < 0x7f)) return pdfString(s);
  return '<FEFF${s.codeUnits.map((c) => c.toRadixString(16).padLeft(4, '0')).join()}>';
}

bool _standard(String s) => !s.runes.any((c) => c >= 0x20 && pdfByte(c) == null);

class _Writer {
  _Writer(this.file, this.rest) : _next = file.size, _length = file.bytes.length;
  final PdfFile file;
  final Breather rest;
  final _out = BytesBuilder();
  int _next, _length;
  final _at = <int, ({int at, int gen})>{};
  int? _font;

  void _add(List<int> bytes) {
    _out.add(bytes);
    _length += bytes.length;
  }

  void _say(String s) => _add(latin1.encode(s));

  void _begin(int number, [int gen = 0]) {
    if (_out.isEmpty) _say('\n'); // the paper may end without one
    _at[number] = (at: _length, gen: gen);
    _say('$number $gen obj\n');
  }

  int _object(String contents) {
    _begin(_next);
    _say('$contents\nendobj\n');
    return _next++;
  }

  Future<int> _stream(String about, Uint8List data) async {
    var filter = '';
    if (data.length > 200) {
      final packed = await deflate(data);
      if (packed.length < data.length) (data, filter) = (packed, '/Filter/FlateDecode');
    }
    _begin(_next);
    _say('<<$about$filter/Length ${data.length}>>\nstream\n');
    _add(data);
    _say('\nendstream\nendobj\n');
    return _next++;
  }

  Future<void> page(PdfPagePlace page, List<DatedMark> marks) async {
    final refs = <String>[];
    for (final m in marks) {
      refs.add('${await _mark(page, m)} 0 R');
      await rest();
    }
    final o = (await file.object(page.ref.number))!, d = o.value! as PdfDict;
    final (:bytes, :from, :to) = await _inside(o, d);
    final span = d.spans['Annots'];
    _begin(page.ref.number, page.ref.gen);
    _add(Uint8List.sublistView(o.bytes, o.from, span?.from ?? o.to - 2));
    if (span != null) _add(Uint8List.sublistView(o.bytes, span.to, o.to - 2));
    _say('\n/Annots [');
    _add(Uint8List.sublistView(bytes, from, to));
    _say('\n${refs.join(' ')}]\n>>\nendobj\n');
  }

  /// What the page's list of annotations has in it already.
  Future<({Uint8List bytes, int from, int to})> _inside(PdfObject page, PdfDict d) async {
    final none = (bytes: Uint8List(0), from: 0, to: 0), v = d['Annots'];
    if (v == null) return none;
    if (v is List) {
      final span = d.spans['Annots']!, r = PdfReader(page.bytes, span.from);
      r
        ..value()
        ..skip();
      return (bytes: page.bytes, from: r.at + 1, to: span.to - 1);
    }
    var ref = v as PdfRef;
    for (var i = 0; i < 20; i++) {
      final o = await file.object(ref.number);
      if (o == null || o.value == null) return none;
      if (o.value is List) return (bytes: o.bytes, from: o.from + 1, to: o.to - 1);
      if (o.value is! PdfRef) break;
      ref = o.value! as PdfRef;
    }
    throw const PdfRefused(PdfRefusal.damaged, 'annotations');
  }

  Future<int> _mark(PdfPagePlace page, DatedMark dated) async {
    final a = switch (dated.mark) {
      final TextBox t when !t.measured => measured(t, page.wide, page.high, page.turns),
      final other => other,
    };
    final m = PdfMark.of(a, dx: page.left, dy: page.bottom, turns: page.turns);
    var rect = m.rect, draw = m.appearance, resources = '';
    final c = m.colour ?? 0xFF000000, alpha = _n((c >>> 24) / 255);
    final colour = [16, 8, 0].map((s) => ((c >> s & 0xFF) / 255).toStringAsFixed(4)).join(' ');
    if (m.type == PdfMarkType.highlight) {
      draw = '$colour rg ${m.lines.map((l) => '${_n(l.l)} ${_n(l.b)} ${_n(l.width)} ${_n(l.height)} re').join(' ')} f';
      resources = '/ExtGState<</G<</Type/ExtGState/BM/Multiply/ca $alpha/CA $alpha>>>>';
    } else if (c >>> 24 != 0xFF) {
      resources = '/ExtGState<</G<</Type/ExtGState/ca $alpha/CA $alpha>>>>';
    }
    if (resources.isNotEmpty) draw = '/G gs $draw';
    if (a is TextBox) {
      if (_standard(a.text)) {
        _font ??= _object('<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>');
        resources = '/Font<</Helv $_font 0 R>>';
      } else {
        final int picture;
        (rect, draw, picture) = await _picture(a, rect, page.turns);
        resources = '/XObject<</I $picture 0 R>>';
      }
    }
    final form = await _stream(
      '/Type/XObject/Subtype/Form/BBox${_box(rect)}/Resources<<$resources>>',
      latin1.encode(draw!),
    );
    final time = DateTime.fromMillisecondsSinceEpoch(int.parse(dated.clock.substring(0, 13)), isUtc: true);
    final date = time.toIso8601String().replaceAll(RegExp('[-:T]'), '').substring(0, 14);
    return _object(
      [
        '<</Type/Annot/Subtype/',
        switch (m.type) {
          PdfMarkType.highlight => 'Highlight',
          PdfMarkType.ink => 'Ink',
          PdfMarkType.text => 'Text/Name/Note',
          PdfMarkType.freeText => 'FreeText',
        },
        '/Rect${_box(rect)}/F 4/NM${_text(m.id)}/M(D:${date}Z)/P ${page.ref.number} ${page.ref.gen} R',
        if (m.colour != null) '/C[$colour]/CA $alpha',
        if (m.lines.isNotEmpty)
          '/QuadPoints[${m.lines.map((l) => [l.l, l.t, l.r, l.t, l.l, l.b, l.r, l.b].map(_n).join(' ')).join(' ')}]',
        if (m.type == PdfMarkType.ink)
          '/InkList[${m.strokes.map((s) => '[${s.map((p) => '${_n(p.x)} ${_n(p.y)}').join(' ')}]').join()}]',
        if (m.width case final w?) '/BS<</W ${_n(w)}>>',
        if (m.contents case final t?) '/Contents${_text(t)}',
        if (m.font case final f?) '/DA${_text(f)}',
        '/AP<</N $form 0 R>>>>',
      ].join(),
    );
  }

  /// Text with letters that the PDF's standard font lacks goes in as a picture that this device draws, so it looks as on the screen. The
  /// words themselves are in the annotation. Wider than its box if the letters are.
  Future<(Box, String, int)> _picture(TextBox a, Box b, int turns) async {
    final (x, y, rx, ry, dx, dy) = switch (turns % 4) {
      1 => (b.l, b.b, 0, 1, 1, 0),
      2 => (b.r, b.b, -1, 0, 0, 1),
      3 => (b.r, b.t, 0, -1, -1, 0),
      _ => (b.l, b.t, 1, 0, 0, -1),
    };
    final across = turns.isOdd ? b.height : b.width, down = turns.isOdd ? b.width : b.height;
    final p = await drawText(wrapText(a.text, a.fontSize, across), a.fontSize, a.color, across, down);
    final pixels = p.width * p.height, rgb = Uint8List(pixels * 3), see = Uint8List(pixels);
    for (var i = 0; i < pixels; i++) {
      see[i] = p.rgba[i * 4 + 3];
      if (see[i] == 0) continue;
      rgb
        ..[i * 3] = p.rgba[i * 4]
        ..[i * 3 + 1] = p.rgba[i * 4 + 1]
        ..[i * 3 + 2] = p.rgba[i * 4 + 2];
    }
    final about = '/Type/XObject/Subtype/Image/Width ${p.width}/Height ${p.height}/BitsPerComponent 8';
    final mask = await _stream('$about/ColorSpace/DeviceGray', see);
    final image = await _stream('$about/ColorSpace/DeviceRGB/SMask $mask 0 R', rgb);
    final w = p.across, far = (x: x + rx * w + dx * down, y: y + ry * w + dy * down);
    final draw =
        'q ${_n(rx * w)} ${_n(ry * w)} ${_n(-dx * down)} ${_n(-dy * down)} ${_n(x + dx * down)} ${_n(y + dy * down)} cm /I Do Q';
    return (Box.around([(x: x, y: y), far]), draw, image);
  }

  /// The list of the marks, where the new objects are, and the end by which Paperdesk knows its files.
  Uint8List finish(Fingerprint base, Map<String, String> marks) {
    final ids = marks.keys.toList()..sort();
    final list = utf8.encode(
      jsonEncode({
        'v': 1,
        'base': {'size': base.size, 'md5': base.md5},
        'marks': {for (final id in ids) id: marks[id]},
      }),
    );
    _begin(_next++);
    _say('<< /Type /PaperdeskMarks /Length ${list.length} >>\nstream\n');
    final from = _length;
    _add(list);
    _say('\nendstream\nendobj\n');

    final about = [
      for (final key in const ['Root', 'Info'])
        if (file.trailer[key] case final PdfRef r) '/$key ${r.number} ${r.gen} R',
      if (file.trailer.spans['ID'] case final s?) latin1.decode(Uint8List.sublistView(file.bytes, s.from, s.to)),
      '/Prev ${file.lastTable}',
    ].join(' ');
    final start = _length;
    if (file.packedTable) _at[_next] = (at: start, gen: 0);
    final numbers = _at.keys.toList()..sort(), runs = <List<int>>[];
    for (final n in numbers) {
      runs.isNotEmpty && runs.last.last == n - 1 ? runs.last.add(n) : runs.add([n]);
    }
    if (file.packedTable) {
      final rows = BytesBuilder();
      for (final n in numbers) {
        final (:at, :gen) = _at[n]!;
        rows.add([1, at >> 24 & 255, at >> 16 & 255, at >> 8 & 255, at & 255, gen >> 8 & 255, gen & 255]);
      }
      final index = runs.map((r) => '${r.first} ${r.length}').join(' ');
      _say(
        '$_next 0 obj\n<</Type/XRef/Size ${_next + 1} $about /W[1 4 2]/Index[$index]/Length ${rows.length}>>\nstream\n',
      );
      _add(rows.takeBytes());
      _say('\nendstream\nendobj\n');
    } else {
      _say('xref\n0 1\n0000000000 65535 f \n'); // some programs expect a table to begin with this
      for (final r in runs) {
        _say('${r.first} ${r.length}\n');
        for (final n in r) {
          final (:at, :gen) = _at[n]!;
          _say('${'$at'.padLeft(10, '0')} ${'$gen'.padLeft(5, '0')} n \n');
        }
      }
      _say('trailer\n<</Size $_next $about>>\n');
    }
    _say('%PaperdeskMarks 1 $from ${list.length}\nstartxref\n$start\n%%EOF\n');
    return _out.takeBytes();
  }
}
