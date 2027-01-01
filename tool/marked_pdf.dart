/// Makes PDFs to test with: papers, and papers with Paperdesk's marks in them as a later version will put them into Drive. The app
/// writes no such files yet. The format is described in lib/core/pdf_contents.dart.
///
///   dart run tool/marked_pdf.dart paper OUT.pdf [--pages=3] [--word=Paper]     a paper that says this word on each page
///   dart run tool/marked_pdf.dart mark IN.pdf OUT.pdf NOTES.json... [--as=KIND]  a copy with the marks of these notes files in it
///   dart run tool/marked_pdf.dart drive ADDRESS [--name=…] [--as=KIND] [--hint]   the same in the stand-in Drive (tool/fake_drive.dart): takes the
///                                                                  paper and its notes files there, and puts the PDF with the marks in place
///   dart run tool/marked_pdf.dart put ADDRESS FILE.pdf [--name=…]      puts another PDF there, as if another program had changed it
///
/// The marks in the file are drawn as plain lines and frames in GREEN, whatever their own colour, so that one can see whether a mark comes from the
/// file or from the app. Only in PDFs that are written openly, like the ones of "paper"; in others the marks are listed but not drawn.
///
/// --as= one of: good (as it should be), other-digest, other-length (the base is not what the file says), other-format (one that this version
/// does not know), no-list (the list of marks cannot be read), added (another program has added something behind it), plain (no list and no end
/// line: only the annotations with their IDs, as in an exported copy).
/// --hint also tells Drive what the base is, as the later version will, which spares devices that have it the download.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const kinds = ['good', 'other-digest', 'other-length', 'other-format', 'no-list', 'added', 'plain'];

Uint8List _bytes(String s) => latin1.encode(s);

/// A paper of [pages] pages with nothing packed, so that the marks can be put in by hand.
Uint8List makePaper({int pages = 3, String word = 'Paper'}) {
  final kids = [for (var i = 0; i < pages; i++) '${4 + 2 * i} 0 R'].join(' ');
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [$kids] /Count $pages >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    for (var i = 1; i <= pages; i++) ...[
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents ${3 + 2 * i} 0 R /Resources << /Font << /F 3 0 R >> >> >>',
      () {
        final text =
            'BT /F 40 Tf 72 680 Td ($word, page $i) Tj /F 14 Tf 0 -60 Td (Some words to read and to mark on page $i.) Tj ET';
        return '<< /Length ${text.length} >>\nstream\n$text\nendstream';
      }(),
    ],
  ];
  final out = StringBuffer('%PDF-1.4\n'), at = <int>[];
  for (final (i, o) in objects.indexed) {
    at.add(out.length);
    out.write('${i + 1} 0 obj\n$o\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final a in at) {
    out.write('${'$a'.padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return _bytes('$out');
}

/// The marks of notes files, the newest of each: ID, clock, contents.
List<(String, String, Map<String, Object?>)> marksOf(Iterable<String> notes) {
  final newest = <String, (String, String, Map<String, Object?>?)>{};
  for (final n in notes) {
    for (final r in ((jsonDecode(n) as Map)['records'] as List).cast<Map<String, Object?>>()) {
      final id = r['id']! as String, clock = r['c']! as String;
      if (id.startsWith('meta:') || clock.compareTo(newest[id]?.$2 ?? '') <= 0) continue;
      newest[id] = (id, clock, r['d'] as Map<String, Object?>?);
    }
  }
  return [
    for (final (id, clock, data) in newest.values)
      if (data != null) (id, clock, data),
  ];
}

/// How a mark looks in the file: a frame around it, and the drawing itself.
({List<double> box, String look}) _drawn(Map<String, Object?> m) {
  List<double> n(Object? v) => [for (final x in v! as List) (x as num).toDouble()];
  String frame(List<double> b) => '${b[0]} ${b[1]} ${b[2] - b[0]} ${b[3] - b[1]} re S';
  switch (m['k']) {
    case 'ink':
      final w = (m['w']! as num).toDouble(), strokes = [for (final s in m['s']! as List) n(s)];
      final xs = [
        for (final s in strokes)
          for (var i = 0; i < s.length; i += 2) s[i],
      ]..sort();
      final ys = [
        for (final s in strokes)
          for (var i = 1; i < s.length; i += 2) s[i],
      ]..sort();
      final look = [
        for (final s in strokes) ...[
          '${s[0]} ${s[1]} m',
          for (var i = 0; i < s.length; i += 2) '${s[i]} ${s[i + 1]} l',
          'S',
        ],
      ];
      return (box: [xs.first - w, ys.first - w, xs.last + w, ys.last + w], look: '$w w 1 J 1 j ${look.join(' ')}');
    case 'highlight':
      final lines = [for (final l in m['l']! as List) n(l)];
      return (
        box: [
          for (final (i, pick) in const [(0, 0), (1, 0), (2, 1), (3, 1)])
            ([for (final l in lines) l[i]]..sort())[pick == 0 ? 0 : lines.length - 1],
        ],
        look: '2 w ${lines.map(frame).join(' ')}',
      );
    case 'note':
      final a = n(m['a']);
      final b = [a[0], a[1], a[0] + 18, a[1] + 18];
      return (box: b, look: '2 w ${frame(b)}');
    default:
      final b = n(m['b']);
      return (box: b, look: '2 w ${frame(b)}');
  }
}

Uint8List withMarks(Uint8List paper, List<(String, String, Map<String, Object?>)> marks, {String kind = 'good'}) {
  if (!kinds.contains(kind)) throw ArgumentError('--as= one of: ${kinds.join(', ')}');
  final text = latin1.decode(paper);
  final prev = int.parse(RegExp(r'startxref\s+(\d+)\s+%%EOF\s*$').firstMatch(text)![1]!);
  final table = text.startsWith('xref', prev);
  final about = table
      ? text.substring(text.lastIndexOf('trailer'))
      : text.substring(prev, text.indexOf('stream', prev));
  final root = RegExp(r'/Root\s+(\d+ \d+ R)').firstMatch(about)![1]!;
  var next = int.parse(RegExp(r'/Size\s+(\d+)').firstMatch(about)![1]!);

  final out = BytesBuilder()..add(paper);
  if (paper.last != 0x0a) out.add(_bytes('\n'));
  final at = <int, int>{};
  void object(int number, String contents) {
    at[number] = out.length;
    out.add(_bytes('$number 0 obj\n$contents\nendobj\n'));
  }

  final pages = RegExp(r'(\d+) 0 obj\s*<<((?:(?!endobj)[\s\S])*)>>\s*endobj')
      .allMatches(text)
      .where((o) => RegExp(r'/Type\s*/Page\b').hasMatch(o[2]!))
      .toList();
  for (final (n, page) in pages.indexed) {
    final refs = <String>[];
    for (final (id, _, m) in marks.where((m) => m.$3['p'] == n + 1)) {
      final (:box, :look) = _drawn(m);
      final form = next++, annot = next++;
      final draw = '0 .6 0 RG $look';
      object(
        form,
        '<< /Type /XObject /Subtype /Form /BBox [${box.join(' ')}] /Length ${draw.length} >>\nstream\n$draw\nendstream',
      );
      object(
        annot,
        '<< /Type /Annot /Subtype /Stamp /Rect [${box.join(' ')}] /F 4 /NM ($id) /AP << /N $form 0 R >> >>',
      );
      refs.add('$annot 0 R');
    }
    if (refs.isNotEmpty) object(int.parse(page[1]!), '<<${page[2]!} /Annots [${refs.join(' ')}] >>');
  }

  var list = _bytes(
    jsonEncode({
      'v': kind == 'other-format' ? 2 : 1,
      'base': {
        'size': kind == 'other-length' ? paper.length - 1 : paper.length,
        'md5': digestOf(kind == 'other-digest' ? _bytes('another paper') : paper),
      },
      'marks': {for (final (id, clock, _) in marks) id: clock},
    }),
  );
  if (kind == 'no-list') list = _bytes('{"v":1,"base":');
  var from = 0;
  if (kind != 'plain') {
    final head = '<< /Type /PaperdeskMarks /Length ${list.length} >>\nstream\n';
    from = out.length + '$next 0 obj\n$head'.length;
    object(next++, '$head${latin1.decode(list)}\nendstream');
  }
  _finish(
    out,
    at,
    table: table,
    prev: prev,
    root: root,
    size: next,
    line: kind == 'plain' ? '' : '%PaperdeskMarks ${kind == 'other-format' ? 2 : 1} $from ${list.length}\n',
  );
  if (kind != 'added') return out.takeBytes();

  // Another program has written something behind it, with an end of its own.
  final marked = out.toBytes(), all = latin1.decode(marked);
  final again = int.parse(RegExp(r'startxref\s+(\d+)\s+%%EOF\s*$').firstMatch(all)![1]!);
  at.clear();
  object(next, '<< /Producer (Another program) >>');
  _finish(out, at, table: table, prev: again, root: root, size: next + 1, line: '');
  return out.takeBytes();
}

String digestOf(List<int> bytes) => '${md5.convert(bytes)}';

/// The list of where the new objects are, in the way the paper itself has it.
void _finish(
  BytesBuilder out,
  Map<int, int> at, {
  required bool table,
  required int prev,
  required String root,
  required int size,
  required String line,
}) {
  final numbers = at.keys.toList()..sort();
  final start = out.length;
  if (table) {
    out.add(_bytes('xref\n'));
    for (final n in numbers) {
      out.add(_bytes('$n 1\n${'${at[n]}'.padLeft(10, '0')} 00000 n \n'));
    }
    out.add(_bytes('trailer\n<< /Size $size /Root $root /Prev $prev >>\n'));
  } else {
    at[size] = start;
    final rows = BytesBuilder();
    for (final n in [...numbers, size]) {
      rows.add([
        1,
        for (final shift in [24, 16, 8, 0]) (at[n]! >> shift) & 255,
        0,
      ]);
    }
    final index = [
      for (final n in [...numbers, size]) '$n 1',
    ].join(' ');
    out
      ..add(
        _bytes(
          '$size 0 obj\n<< /Type /XRef /Size ${size + 1} /Root $root /Prev $prev /W [1 4 1] /Index [$index] /Length ${rows.length} >>\nstream\n',
        ),
      )
      ..add(rows.takeBytes())
      ..add(_bytes('\nendstream\nendobj\n'));
  }
  out.add(_bytes('${line}startxref\n$start\n%%EOF\n'));
}

/// The stand-in for Drive.
class Drive {
  Drive(this.address);
  final String address;
  final _http = HttpClient();

  Future<Uint8List> _ask(String method, String path, [List<int>? body, String type = 'application/pdf']) async {
    final r = await _http.openUrl(method, Uri.parse('$address$path'));
    r.headers.set('Authorization', 'Bearer test');
    if (body != null) {
      r.headers.set('Content-Type', type);
      r.add(body);
    }
    final a = await r.close(), all = BytesBuilder();
    await a.forEach(all.add);
    if (a.statusCode != 200) throw HttpException('${a.statusCode} ${utf8.decode(all.takeBytes())}');
    return all.takeBytes();
  }

  Future<List<Map<String, Object?>>> files() async =>
      (jsonDecode(utf8.decode(await _ask('GET', '/debug'))) as List).cast();
  Future<Uint8List> read(String id) => _ask('GET', '/drive/v3/files/$id?alt=media');
  Future<void> write(String id, List<int> bytes) => _ask('PATCH', '/upload/drive/v3/files/$id?uploadType=media', bytes);
  Future<void> properties(String id, Map<String, String> p) =>
      _ask('PATCH', '/drive/v3/files/$id', utf8.encode(jsonEncode({'appProperties': p})), 'application/json');
  void close() => _http.close();

  static Map<String, Object?> props(Map<String, Object?> f) => (f['appProperties'] as Map?)?.cast() ?? const {};
}

Future<void> main(List<String> args) async {
  String? option(String name) => args.where((a) => a.startsWith('--$name=')).firstOrNull?.substring('--$name='.length);
  final a = args.where((a) => !a.startsWith('--')).toList(), kind = option('as') ?? 'good';
  switch (a) {
    case ['paper', final out]:
      File(out).writeAsBytesSync(makePaper(pages: int.parse(option('pages') ?? '3'), word: option('word') ?? 'Paper'));
    case ['mark', final paper, final out, ...final notes]:
      final marks = marksOf([for (final n in notes) File(n).readAsStringSync()]);
      File(out).writeAsBytesSync(withMarks(File(paper).readAsBytesSync(), marks, kind: kind));
    case ['drive' || 'put', final address, ...final file]:
      final drive = Drive(address), files = await drive.files();
      final paper = files.firstWhere(
        (f) => Drive.props(f)['pdKind'] == 'pdf' && (option('name') == null || f['name'] == option('name')),
      );
      final id = paper['id']! as String;
      if (a.first == 'put') {
        await drive.write(id, File(file.single).readAsBytesSync());
      } else {
        var bytes = await drive.read(id);
        // The one from the last time gives way.
        final last = RegExp(r'"base":\{"size":(\d+),').firstMatch(latin1.decode(bytes));
        if (last != null) bytes = Uint8List.sublistView(bytes, 0, int.parse(last[1]!));
        final marks = marksOf([
          for (final f in files)
            if (Drive.props(f)['pdPdf'] == id) utf8.decode(await drive.read(f['id']! as String)),
        ]);
        final marked = withMarks(bytes, marks, kind: kind);
        final hint = '${bytes.length}-${digestOf(bytes)}-${digestOf(marked)}';
        if (args.contains('--hint')) await drive.properties(id, {...Drive.props(paper).cast(), 'pdBase': hint});
        await drive.write(id, marked);
        stdout.writeln('${marks.length} marks in ${paper['name']}, ${marked.length} bytes');
      }
      drive.close();
    default:
      stderr.writeln('See the beginning of tool/marked_pdf.dart');
      exitCode = 2;
  }
}
