import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperdesk/find/paper_search.dart';

Map<String, dynamic> work({String id = 'W1', String title = 'A research paper'}) => {
  'id': 'https://openalex.org/$id',
  'title': title,
  'doi': 'https://doi.org/10.1/$id',
  'publication_year': 2025,
  'cited_by_count': 42,
  'authorships': [
    {
      'author': {'display_name': 'Example Author'},
    },
  ],
  'primary_location': {
    'source': {'display_name': 'Example Journal'},
    'landing_page_url': 'https://publisher.example/paper',
  },
  'best_oa_location': {'is_oa': true, 'pdf_url': 'https://publisher.example/paper.pdf'},
  'locations': [
    {'is_oa': true, 'landing_page_url': 'https://arxiv.org/abs/2501.12345'},
  ],
  'abstract_inverted_index': {
    'paper.': [3],
    'This': [0],
    'a': [2],
    'is': [1],
  },
};

void main() {
  test('metadata, ordered summary and arXiv preference', () {
    // One broken result must not take the others with it.
    final broken = [
      null,
      'text',
      {
        'locations': [null],
      },
      {
        'authorships': ['name'],
      },
      {'cited_by_count': '12'},
      {'title': 7},
    ];
    expect(FoundPaper.all([...broken, work(), ...broken]).map((p) => p.title), [FoundPaper(work()).title]);
    expect(FoundPaper.all(null), isEmpty);
    final p = FoundPaper(work());
    expect(p.title, 'A research paper');
    expect(p.authors, 'Example Author');
    expect(p.publication, 'Example Journal');
    expect(p.citations, 42);
    expect(p.summary, 'This is a paper.');
    expect(p.pdf.toString(), 'https://arxiv.org/pdf/2501.12345');
    expect(p.page.toString(), 'https://publisher.example/paper');
  });
  test('external addresses accept only HTTPS, without user credentials', () {
    for (final url in [
      'http://example.org',
      'javascript:alert(1)',
      'data:text/html,test',
      '//example.org',
      'https://u:p@example.org',
    ]) {
      expect(httpsAddress(url), isNull);
    }
    expect(isArxivPdf(Uri.parse('https://arxiv.org.evil.example/pdf/1')), isFalse);
    final p = FoundPaper({
      'title': '<script>text only</script>',
      'primary_location': {'landing_page_url': 'javascript:alert(1)'},
    });
    expect(p.page, isNull);
    expect(p.pdf, isNull);
    expect(p.summary, 'No summary is available.');
  });
  test('arXiv ID also supplies the preferred repository copy', () {
    final p = FoundPaper(
      work()
        ..['locations'] = []
        ..['ids'] = {'arxiv': 'https://arxiv.org/abs/2501.12345v2'},
    );
    expect(p.pdf.toString(), 'https://arxiv.org/pdf/2501.12345v2');
  });
  test('search sends words, sorting, year range and page; no library information', () async {
    final search = PaperSearch(
      MockClient((request) async {
        expect(request.url.host, 'api.openalex.org');
        expect(request.url.queryParameters.containsKey('search'), isFalse);
        expect(request.url.queryParameters['sort'], 'cited_by_count:desc');
        expect(
          request.url.queryParameters['filter'],
          'title_and_abstract.search:climate science,publication_year:2020-2026,open_access.is_oa:true,has_pdf_url:true',
        );
        expect(request.url.queryParameters['page'], '2');
        expect(request.url.queryParameters.containsKey('api_key'), isFalse);
        expect(request.headers['Authorization'], 'Bearer fake-test-key');
        expect(request.followRedirects, isFalse);
        expect(request.body, isEmpty);
        return http.Response(
          jsonEncode({
            'meta': {'count': 42},
            'results': [work()],
          }),
          200,
        );
      }),
    );
    final result = await search.search(
      'climate science',
      key: 'fake-test-key',
      sort: 'cited_by_count',
      from: 2020,
      to: 2026,
      freeOnly: true,
      page: 2,
    );
    expect(result.more, isTrue);
    expect(result.papers.single.year, 2025);
  });
  test('both non-relevance sorts constrain topic on every page', () async {
    for (final sort in ['publication_date', 'cited_by_count']) {
      for (final page in [1, 2]) {
        await PaperSearch(
          MockClient((request) async {
            expect(request.url.queryParameters['filter'], 'title_and_abstract.search:dark matter');
            expect(request.url.queryParameters['sort'], '$sort:desc');
            expect(request.url.queryParameters['page'], '$page');
            expect(request.url.queryParameters.containsKey('search'), isFalse);
            return http.Response('{"meta":{"count":0},"results":[]}', 200);
          }),
        ).search('dark matter', sort: sort, page: page);
      }
    }
  });
  test('free reading and canonical arXiv copies are recognized without weakening HTTPS rules', () {
    final free = FoundPaper({
      'open_access': {'is_oa': true},
    });
    expect(free.isOpenAccess, isTrue);
    expect(free.pdf, isNull);
    for (final url in ['http://arxiv.org/abs/2501.12345', 'https://arxiv.org/pdf/2501.12345.pdf']) {
      final p = FoundPaper({
        'locations': [
          {'is_oa': true, 'pdf_url': url},
        ],
      });
      expect(p.pdf.toString(), 'https://arxiv.org/pdf/2501.12345');
    }
    expect(arxivPdf('http://arxiv.org.evil.example/pdf/2501.12345'), isNull);
    expect(httpsAddress('http://publisher.example/paper'), isNull);
  });
  test('empty result and daily limit have distinct outcomes', () async {
    final empty = await PaperSearch(MockClient((_) async => http.Response('{"meta":{"count":0},"results":[]}', 200)))
        .search('no match');
    expect(empty.papers, isEmpty);
    expect(empty.more, isFalse);
    for (final code in [402, 429]) {
      await expectLater(
        PaperSearch(MockClient((_) async => http.Response('not shown', code))).search('topic'),
        throwsA(isA<FindFailure>().having((e) => e.message, 'message', contains('limit for today'))),
      );
    }
  });
  test('connection failures and bad keys never expose URL or key', () async {
    final search = PaperSearch(MockClient((request) async => throw http.ClientException('secret detail', request.url)));
    await expectLater(
      search.search('topic', key: 'fake-test-key'),
      throwsA(
        isA<FindFailure>()
            .having((e) => e.message, 'plain message', contains('internet'))
            .having((e) => e.message, 'no key', isNot(contains('fake-test-key')))
            .having((e) => e.message, 'no URL', isNot(contains('https:'))),
      ),
    );
  });
  test('download checks actual first bytes, not content type', () async {
    final pdf = utf8.encode('%PDF-1.4\nexample');
    final got = await PdfDownload(
      MockClient((_) async => http.Response.bytes(pdf, 200, headers: {'content-type': 'text/plain'})),
    ).fetch(Uri.parse('https://arxiv.org/pdf/1'), (_, _) {});
    expect(got, pdf);
    for (final bad in ['<html>Error</html>', '<html>%PDF-1.4', '', 'oops']) {
      await expectLater(
        PdfDownload(MockClient((_) async => http.Response(bad, 200, headers: {'content-type': 'application/pdf'})))
            .fetch(Uri.parse('https://arxiv.org/pdf/1'), (_, _) {}),
        throwsA(isA<FindFailure>().having((e) => e.message, 'reason', contains('instead of a PDF'))),
      );
    }
  });
  test('redirects cannot downgrade HTTPS or loop forever', () async {
    final seen = <Uri>[];
    final download = PdfDownload(
      MockClient((request) async {
        seen.add(request.url);
        return http.Response('', 302, headers: {'location': 'http://unsafe.example/file.pdf'});
      }),
    );
    await expectLater(download.fetch(Uri.parse('https://safe.example/paper'), (_, _) {}), throwsA(isA<FindFailure>()));
    expect(seen.length, 1);
  });
  test('progress and cancellation stop a download before importing', () async {
    final chunks = StreamController<List<int>>();
    final client = MockClient.streaming((_, _) async => http.StreamedResponse(chunks.stream, 200, contentLength: 20));
    final download = PdfDownload(client);
    final result = download.fetch(Uri.parse('https://arxiv.org/pdf/1'), (done, total) {
      expect(done, 8);
      expect(total, 20);
      download.cancel();
    });
    final check = expectLater(
      result,
      throwsA(isA<FindFailure>().having((e) => e.message, 'cancelled', 'Download cancelled.')),
    );
    chunks.add(utf8.encode('%PDF-1.4'));
    await chunks.close();
    await check;
  });
}
