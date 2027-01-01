import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

Uri? httpsAddress(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty && uri.userInfo.isEmpty ? uri : null;
}

class FoundPaper {
  FoundPaper(this.json);
  final Map<String, dynamic> json;

  /// Those of [list] that can be shown. One with something unexpected in it is left out, so that the others can be.
  static List<FoundPaper> all(Object? list) => [for (final p in list is List ? list : const []) ?_readable(p)];

  static FoundPaper? _readable(Object? json) {
    try {
      final p = FoundPaper(Map<String, dynamic>.from(json as Map));
      (p.id, p.title, p.doi, p.year, p.citations, p.authors, p.publication, p.pdf, p.isOpenAccess, p.page, p.summary);
      return p;
    } catch (_) {
      return null;
    }
  }

  String get id => json['id'] as String? ?? '';
  String get title => json['title'] as String? ?? 'Untitled paper';
  String get doi => (json['doi'] as String? ?? '').toLowerCase();
  int? get year => json['publication_year'] as int?;
  int get citations => json['cited_by_count'] as int? ?? 0;
  String get authors => ((json['authorships'] as List?) ?? [])
      .map((a) => a['author']?['display_name'] ?? '')
      .where((a) => a != '')
      .join(', ');
  String get publication => json['primary_location']?['source']?['display_name'] as String? ?? 'Unknown publication';
  List<dynamic> get locations => [
    if (json['best_oa_location'] != null) json['best_oa_location'],
    if (json['primary_location'] != null) json['primary_location'],
    ...?json['locations'] as List?,
  ];
  Uri? get pdf {
    final candidates = <Uri>[];
    final identified = arxivPdf(json['ids']?['arxiv']);
    if (identified != null) candidates.add(identified);
    for (final location in locations) {
      final repository = arxivPdf(location['pdf_url']) ?? arxivPdf(location['landing_page_url']);
      if (repository != null) candidates.add(repository);
      if (location['is_oa'] != true && location != json['best_oa_location']) continue;
      final direct = httpsAddress(location['pdf_url']);
      if (direct != null) candidates.add(direct);
    }
    return candidates.where(isArxivPdf).firstOrNull ?? candidates.firstOrNull;
  }

  bool get isOpenAccess =>
      pdf != null || json['open_access']?['is_oa'] == true || locations.any((l) => l['is_oa'] == true);
  Uri? get page =>
      httpsAddress(json['primary_location']?['landing_page_url']) ??
      httpsAddress(json['doi']) ??
      locations
          .map((l) => httpsAddress(l['landing_page_url']) ?? arxivPdf(l['landing_page_url']))
          .nonNulls
          .firstOrNull ??
      httpsAddress(json['open_access']?['oa_url']);
  String get summary {
    final inverted = json['abstract_inverted_index'];
    if (inverted is! Map) return 'No summary is available.';
    final words = <int, String>{};
    for (final entry in inverted.entries) {
      if (entry.value is! List) continue;
      for (final position in entry.value as List) {
        if (position is int && position >= 0 && position < 20000) words[position] = '${entry.key}';
      }
    }
    final positions = words.keys.toList()..sort();
    return positions.isEmpty ? 'No summary is available.' : positions.map((p) => words[p]).join(' ');
  }
}

/// Only known arXiv addresses may be upgraded from HTTP. Always use its non-redirecting PDF form.
Uri? arxivPdf(Object? value) {
  if (value is! String) return null;
  final address = Uri.tryParse(value);
  var number = value;
  if (address != null && address.hasScheme) {
    if (!['http', 'https'].contains(address.scheme) ||
        address.host != 'arxiv.org' ||
        address.userInfo.isNotEmpty ||
        address.hasPort ||
        !(address.path.startsWith('/abs/') || address.path.startsWith('/pdf/'))) {
      return null;
    }
    number = address.path.replaceFirst(RegExp(r'^/(abs|pdf)/'), '');
  }
  number = number.replaceFirst(RegExp(r'\.pdf$'), '');
  if (!RegExp(r'^(\d{4}\.\d{4,5}|[a-zA-Z.-]+/\d{7})(v\d+)?$').hasMatch(number)) return null;
  return Uri.https('arxiv.org', '/pdf/$number');
}

bool isArxivPdf(Uri uri) => uri.scheme == 'https' && uri.host == 'arxiv.org' && uri.path.startsWith('/pdf/');

class FindFailure implements Exception {
  const FindFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

class SearchPage {
  SearchPage(this.papers, this.more);
  final List<FoundPaper> papers;
  final bool more;
}

class PaperSearch {
  PaperSearch(this.client);
  final http.Client client;
  Future<SearchPage> search(
    String topic, {
    String key = '',
    String sort = 'relevance_score',
    int? from,
    int? to,
    bool freeOnly = false,
    int page = 1,
  }) async {
    final query = <String, String>{
      if (sort == 'relevance_score') 'search': topic,
      'per-page': '20',
      'page': '$page',
      'sort': '$sort:desc',
      'select': 'id,title,authorships,publication_year,cited_by_count,open_access,best_oa_location,primary_location,doi,ids,abstract_inverted_index,locations',
      if (sort != 'relevance_score' || from != null || to != null || freeOnly)
        'filter': [
          if (sort != 'relevance_score') 'title_and_abstract.search:${topic.replaceAll(',', ' ')}',
          if (from != null || to != null) 'publication_year:${from ?? 1000}-${to ?? 9999}',
          if (freeOnly) 'open_access.is_oa:true,has_pdf_url:true',
        ].join(','),
    };
    try {
      final request = http.Request('GET', Uri.https('api.openalex.org', '/works', query))..followRedirects = false;
      if (key.isNotEmpty) request.headers['Authorization'] = 'Bearer $key';
      final response = await client.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 25));
      if (response.statusCode == 429 || response.statusCode == 402) {
        throw const FindFailure(
          'The search limit for today has been reached. Try again tomorrow or add your own OpenAlex key.',
        );
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const FindFailure('OpenAlex could not accept this key. Check it or remove it and try again.');
      }
      if (response.statusCode != 200) {
        throw const FindFailure('The paper search is unavailable. Please try again later.');
      }
      final data = jsonDecode(response.body) as Map;
      final results = data['results'] as List, count = data['meta']?['count'] as int? ?? 0;
      return SearchPage(FoundPaper.all(results), results.isNotEmpty && page * 20 < count && page < 500);
    } on FindFailure {
      rethrow;
    } catch (_) {
      // Never surface HTTP exceptions or response bodies in the UI or logs.
      throw const FindFailure('Could not reach the paper search. Check your internet connection and try again.');
    }
  }
}

class PdfDownload {
  PdfDownload(this.client);
  final http.Client client;
  bool cancelled = false;
  void cancel() {
    cancelled = true;
    client.close();
  }

  Future<Uint8List> fetch(Uri uri, void Function(int, int?) progress) async {
    if (httpsAddress(uri.toString()) == null) {
      throw const FindFailure('This PDF address is not secure. Open the paper page instead.');
    }
    try {
      // Follow redirects ourselves on installed apps, refusing a downgrade to HTTP.
      var at = uri;
      http.StreamedResponse response;
      for (var redirects = 0; ; redirects++) {
        final request = http.Request('GET', at)..followRedirects = false;
        response = await client.send(request).timeout(const Duration(seconds: 30));
        if (![301, 302, 303, 307, 308].contains(response.statusCode)) break;
        final next = response.headers['location'];
        if (redirects >= 5 || next == null || httpsAddress(at.resolve(next).toString()) == null) {
          throw const FindFailure('The PDF redirected to an unusable address. Open the paper page instead.');
        }
        await response.stream.drain<void>().timeout(const Duration(seconds: 30));
        at = at.resolve(next);
      }
      if (response.statusCode != 200) {
        throw const FindFailure('The free PDF could not be downloaded. Open the paper page instead.');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
        if (cancelled) throw const FindFailure('Download cancelled.');
        bytes.add(chunk);
        if (bytes.length > 100 * 1024 * 1024) {
          throw const FindFailure('This PDF is over 100 MB. Download it from the paper page and use Add PDFs.');
        }
        progress(bytes.length, response.contentLength);
      }
      if (cancelled) throw const FindFailure('Download cancelled.');
      final result = bytes.takeBytes();
      if (result.length < 5 || ascii.decode(result.sublist(0, 5), allowInvalid: true) != '%PDF-') {
        throw const FindFailure('The website sent a page instead of a PDF. Open the paper page and use Add PDFs.');
      }
      return result;
    } on FindFailure {
      rethrow;
    } catch (_) {
      throw FindFailure(
        cancelled
            ? 'Download cancelled.'
            : 'Could not download the PDF. Check your internet connection, or open the paper page.',
      );
    } finally {
      client.close();
    }
  }
}
