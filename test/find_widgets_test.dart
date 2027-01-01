import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdesk/app_services.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/find/find_papers.dart';

import '../tool/marked_pdf.dart' show makePaper;
import 'find_papers_test.dart' show work;

void main() {
  late Directory dir;
  late AppServices app;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('paperdesk_find');
    app = await AppServices.start(Options(['--data-dir=${dir.path}/library']));
  });
  tearDown(() {
    app.dispose();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // A Windows SQLite handle may still be closing; this is a temporary test library.
    }
  });

  String research() =>
      app.store.folders.tree.top.where((f) => f.name == 'Research').firstOrNull?.id ??
      app.store.folders.create('Research');

  Future<void> until(WidgetTester t, bool Function() ready) async {
    for (var i = 0; i < 150 && !ready(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(ready(), isTrue);
  }

  testWidgets('search, download to current folder, prevent duplicates, restore last results with no key in cache', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1280, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final requests = <http.Request>[];
    final data = work();
    app.store.setKv('find:key', 'local-only-test-key');
    app.store.setKv('find:key', 'local-only-test-key');
    http.Client client() => MockClient((request) async {
      requests.add(request);
      if (request.url.host == 'api.openalex.org') {
        expect(request.url.toString(), isNot(contains('local-only-test-key')));
        expect(request.headers['Authorization'], 'Bearer local-only-test-key');
        expect(request.url.toString(), isNot(contains('local-only-test-key')));
        expect(request.headers['Authorization'], 'Bearer local-only-test-key');
        return http.Response(
          jsonEncode({
            'meta': {'count': 1},
            'results': [data],
          }),
          200,
        );
      }
      expect(request.url.host, 'arxiv.org');
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request.headers.containsKey('Authorization'), isFalse);
      return http.Response.bytes(makePaper(), 200);
    });
    Future<void> show() async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FindPapers(app: app, folder: research(), createClient: client),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    await show();
    expect(find.text('Downloads go to: Research'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'climate science');
    await t.tap(find.text('Search'));
    await until(t, () => find.text('A research paper').evaluate().isNotEmpty);
    expect(find.text('Example Author'), findsOneWidget);
    expect(find.textContaining('42 citations'), findsOneWidget);
    await t.tap(find.text('Summary'));
    await t.pumpAndSettle();
    expect(find.text('This is a paper.'), findsOneWidget);
    await t.ensureVisible(find.text('Download'));
    await t.tap(find.text('Download'));
    await until(
      t,
      () => app.store.docs().isNotEmpty && app.store.meta(app.store.docs().single.id, Meta.title) == 'A research paper',
    );
    await t.pumpAndSettle();
    final doc = app.store.docs().single;
    expect(app.store.title(doc), 'A research paper');
    expect(app.store.folders.tree.of(doc.id)?.path, 'Research');
    expect(doc.fileName, 'A research paper.pdf');
    expect(find.text('Download'), findsNothing);
    expect(requests.where((r) => r.url.host == 'arxiv.org').length, 1);
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    await t.pumpAndSettle();
    expect(app.store.kv('find:last'), isNot(contains('Authorization')));
    expect(app.store.kv('find:last'), isNot(contains('local-only-test-key')));
    expect(utf8.decode(app.store.notesFile(doc.id)), isNot(contains('local-only-test-key')));
    expect(app.store.kv('find:last'), isNot(contains('local-only-test-key')));
    expect(utf8.decode(app.store.notesFile(doc.id)), isNot(contains('local-only-test-key')));
    await show();
    expect(find.text('A research paper'), findsOneWidget);
    expect(find.textContaining('Already in library'), findsOneWidget);
    expect(requests.where((r) => r.url.host == 'api.openalex.org').length, 1);
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    await t.pumpAndSettle();
  });

  testWidgets('a paper that the user added is recognised by its title, and can be downloaded anyway', (t) async {
    final file = File('${dir.path}/Topic discovery - paper.pdf')..writeAsBytesSync(makePaper());
    final id = (await t.runAsync(() => app.import(XFile(file.path))))!;
    final folder = research();
    app.store.folders.place(id, app.store.folders.tree[folder]);
    http.Client client() => MockClient(
      (_) async => http.Response(
        jsonEncode({
          'meta': {'count': 1},
          'results': [
            {...work(), 'title': 'Topic Discovery: Paper'},
          ],
        }),
        200,
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FindPapers(app: app, folder: null, createClient: client),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'topic');
    await t.tap(find.text('Search'));
    await until(t, () => find.text('Download anyway').evaluate().isNotEmpty);
    expect(find.text('A paper with this title is in your library — Research'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
  });

  testWidgets('the same PDF under another title keeps its existing folder and marks', (t) async {
    t.view
      ..physicalSize = const Size(1280, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final bytes = makePaper();
    final file = File('${dir.path}/Original.pdf')..writeAsBytesSync(bytes);
    final id = (await t.runAsync(() => app.import(XFile(file.path))))!;
    final old = app.store.folders.create('Old folder');
    app.store.folders.place(id, app.store.folders.tree[old]);
    app.store.setMeta(id, Meta.favourite, true);
    app.store.put(id, 'a-note', {'k': 'note', 't': 'Keep this note'});
    http.Client client() => MockClient(
      (request) async => request.url.host == 'api.openalex.org'
          ? http.Response(
              jsonEncode({
                'meta': {'count': 1},
                'results': [work()],
              }),
              200,
            )
          : http.Response.bytes(bytes, 200),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FindPapers(app: app, folder: app.store.folders.create('New folder'), createClient: client),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'topic');
    await t.tap(find.text('Search'));
    await until(t, () => find.text('Download').evaluate().isNotEmpty);
    await t.ensureVisible(find.text('Download'));
    await t.tap(find.text('Download'));
    await until(t, () => app.store.meta(id, 'meta:find') != null);
    await t.pumpAndSettle();
    expect(app.store.docs().length, 1);
    expect(app.store.title(app.store.doc(id)!), 'Original.pdf');
    expect(app.store.folders.tree.of(id)?.path, 'Old folder');
    expect(app.store.meta(id, Meta.favourite), true);
    expect(app.store.rec(id, 'a-note')!.data!['t'], 'Keep this note');
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    await t.pumpAndSettle();
  });

  testWidgets('an HTML download is refused with feedback beside its result', (t) async {
    t.view
      ..physicalSize = const Size(1280, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    http.Client client() => MockClient(
      (request) async => request.url.host == 'api.openalex.org'
          ? http.Response(
              jsonEncode({
                'meta': {'count': 1},
                'results': [work()],
              }),
              200,
            )
          : http.Response('<html>not a PDF</html>', 200, headers: {'content-type': 'application/pdf'}),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FindPapers(app: app, folder: research(), createClient: client),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'topic');
    await t.tap(find.text('Search'));
    await until(t, () => find.text('Download').evaluate().isNotEmpty);
    await t.ensureVisible(find.text('Download'));
    await t.tap(find.text('Download'));
    await until(t, () => find.textContaining('instead of a PDF').evaluate().length == 2);
    expect(app.store.docs(), isEmpty);
    expect(Directory(app.pdfDir).listSync(), isEmpty);
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    await t.pumpAndSettle();
  });
  for (final title in ['Deep learning', 'Untitled paper']) {
    testWidgets('different papers named $title remain downloadable', (t) async {
      t.view
        ..physicalSize = const Size(1280, 1000)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final file = File('${dir.path}/seed.pdf')..writeAsBytesSync(makePaper(word: 'First paper'));
      final id = (await t.runAsync(() => app.import(XFile(file.path))))!;
      app.store.setMeta(id, Meta.title, title);
      app.store.setMeta(id, 'meta:find', {'id': 'https://openalex.org/W1', 'doi': 'https://doi.org/10.1/W1'});
      final data = work(id: 'W2', title: title);
      if (title == 'Untitled paper') data['title'] = null;
      http.Client client() => MockClient(
        (request) async => request.url.host == 'api.openalex.org'
            ? http.Response(
                jsonEncode({
                  'meta': {'count': 1},
                  'results': [data],
                }),
                200,
              )
            : http.Response.bytes(makePaper(word: 'Second paper'), 200),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FindPapers(app: app, folder: research(), createClient: client),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'topic');
      await t.tap(find.text('Search'));
      await until(t, () => find.text('Download').evaluate().isNotEmpty);
      await t.ensureVisible(find.text('Download'));
      await t.tap(find.text('Download'));
      await until(
        t,
        () =>
            app.store.docs().length == 2 &&
            app.store.docs().any(
              (d) =>
                  app.store.meta(d.id, 'meta:find') is Map &&
                  (app.store.meta(d.id, 'meta:find') as Map)['id'] == 'https://openalex.org/W2',
            ),
      );
      expect(app.store.docs().length, 2);
      await t.pumpWidget(const MaterialApp(home: SizedBox()));
      await t.pumpAndSettle();
    });
  }
  testWidgets('free reading without addresses has honest labels and no impossible instruction', (t) async {
    http.Client client() => MockClient(
      (_) async => http.Response(
        jsonEncode({
          'meta': {'count': 1},
          'results': [
            {
              'id': 'W-free',
              'title': 'Open paper',
              'open_access': {'is_oa': true},
            },
          ],
        }),
        200,
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FindPapers(app: app, folder: null, createClient: client),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'topic');
    await t.tap(find.text('Search'));
    await until(t, () => find.text('Free to read — no direct PDF').evaluate().isNotEmpty);
    expect(find.text('Not free'), findsNothing);
    expect(find.text('Open the page'), findsNothing);
    expect(find.text('No usable paper page or PDF address is available for this result.'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    await t.pumpAndSettle();
  });
}
