import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_services.dart';
import '../core/folders.dart';
import '../core/store.dart';
import '../ui/field_rim.dart';
import 'download_source.dart';
import 'paper_search.dart';

/// [folder] is the number of the one that is open, or null.
Future<void> findPapers(BuildContext context, AppServices app, String? folder) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => FindPapers(app: app, folder: folder),
);

class FindPapers extends StatefulWidget {
  const FindPapers({super.key, required this.app, required this.folder, this.createClient = http.Client.new});
  final AppServices app;
  final String? folder;
  final http.Client Function() createClient;
  @override
  State<FindPapers> createState() => _FindPapersState();
}

class _FindPapersState extends State<FindPapers> {
  Store get store => widget.app.store;
  Folder? get _into => store.folders.tree.near(widget.folder);
  final _topic = TextEditingController();
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _key = TextEditingController();
  late final _client = widget.createClient();
  String _sort = 'relevance_score';
  bool _free = false, _busy = false, _more = false, _importing = false;
  int _page = 0, _generation = 0;
  String? _message, _active;
  double? _progress;
  PdfDownload? _download;
  List<FoundPaper> _papers = [];
  Map<String, dynamic>? _searched;
  final _paperMessages = <String, String>{};

  @override
  void initState() {
    super.initState();
    _key.text = store.kv('find:key') ?? '';
    try {
      final saved = jsonDecode(store.kv('find:last') ?? '{}') as Map;
      _topic.text = saved['topic'] as String? ?? '';
      _from.text = saved['from'] as String? ?? '';
      _to.text = saved['to'] as String? ?? '';
      _sort = saved['sort'] as String? ?? _sort;
      _free = saved['free'] == true;
      _page = saved['page'] as int? ?? 0;
      _more = saved['more'] == true;
      _searched = (saved['searched'] as Map?)?.cast<String, dynamic>();
      _papers = FoundPaper.all(saved['papers']);
    } catch (_) {
      /* A lost cache must not stop access to the library. */
    }
  }

  Map<String, dynamic> get _settings => {
    'topic': _topic.text.trim(),
    'from': _from.text.trim(),
    'to': _to.text.trim(),
    'sort': _sort,
    'free': _free,
  };
  void _save() => store.setKv(
    'find:last',
    jsonEncode({
      ..._settings,
      'page': _page,
      'more': _more,
      'searched': _searched,
      'papers': _papers.map((p) => p.json).toList(),
    }),
  );

  @override
  void dispose() {
    _generation++;
    _download?.cancel();
    _client.close();
    _save();
    for (final c in [_topic, _from, _to, _key]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _search({bool more = false}) async {
    final settings = more ? _searched : _settings;
    if (settings == null) return;
    final topic = settings['topic'] as String;
    final fromText = settings['from'] as String, toText = settings['to'] as String;
    final from = int.tryParse(fromText), to = int.tryParse(toText);
    if (topic.isEmpty) {
      setState(() => _message = 'Enter a topic to find papers.');
      return;
    }
    bool invalid(String text, int? year) => text.isNotEmpty && (year == null || year < 1000 || year > 9999);
    if (invalid(fromText, from) || invalid(toText, to) || (from != null && to != null && from > to)) {
      setState(() => _message = 'Enter valid years, with the first year before the last.');
      return;
    }
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final next = more ? _page + 1 : 1;
      final result = await PaperSearch(_client).search(
        topic,
        key: _key.text.trim(),
        sort: settings['sort'] as String,
        from: from,
        to: to,
        freeOnly: settings['free'] == true,
        page: next,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        final seen = more ? _papers.map((p) => p.id).toSet() : <String>{};
        _papers = [if (more) ..._papers, ...result.papers.where((p) => seen.add(p.id))];
        _page = next;
        _more = result.more;
        _searched = settings;
        if (_papers.isEmpty) _message = 'No papers found. Try different search words or fewer filters.';
      });
      _save();
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() => _message = e is FindFailure ? e.message : 'The paper search is unavailable. Try again later.');
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Doc? _existing(FoundPaper paper) {
    return store.docs().where((d) {
      final source = store.meta(d.id, 'meta:find') as Map?;
      return (paper.id.isNotEmpty && source?['id'] == paper.id) ||
          (paper.doi.isNotEmpty && source?['doi'] == paper.doi);
    }).firstOrNull;
  }

  /// One that the user added, so that nothing but its title is known of it: probably this paper, but it may be another with the same title.
  Doc? _sameTitle(FoundPaper paper) {
    String plain(String t) => t
        .toLowerCase()
        .replaceFirst(RegExp(r'\.pdf$'), '')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();
    final title = plain(paper.title);
    if (title.isEmpty || title == plain('Untitled paper')) return null;
    return store
        .docs()
        .where((d) => store.meta(d.id, 'meta:find') == null && plain(store.title(d)) == title)
        .firstOrNull;
  }

  Future<void> _get(FoundPaper paper) async {
    if (_download != null || _importing || _existing(paper) != null) return;
    final uri = paper.pdf;
    if (uri == null || (kIsWeb && !isArxivPdf(uri))) return;
    final download = PdfDownload(widget.createClient());
    setState(() {
      _download = download;
      _active = paper.id;
      _progress = null;
      _message = null;
      _paperMessages.remove(paper.id);
    });
    try {
      final bytes = await download.fetch(uri, (done, total) {
        if (mounted) setState(() => _progress = total != null && total > 0 ? done / total : null);
      });
      if (!mounted || download.cancelled) return;
      setState(() {
        _importing = true;
        _progress = null;
      });
      // File fingerprinting in the normal import path also catches copies with different names.
      final before = store.docs().map((d) => d.id).toSet();
      var stem = paper.title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
      stem = String.fromCharCodes(stem.runes.take(100));
      if (stem.isEmpty ||
          RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)', caseSensitive: false).hasMatch(stem)) {
        stem = 'paper_$stem';
      }
      final id = await withDownloadedPdf(bytes, '$stem.pdf', widget.app.import);
      final created = !before.contains(id) && !store.doc(id)!.uploaded;
      store.atomically(() {
        if (created) {
          store.setMeta(id, Meta.title, paper.title);
          if (_into case final f?) store.folders.place(id, f);
        }
        store.setMeta(id, 'meta:find', {'id': paper.id, 'doi': paper.doi});
      });
      if (mounted) {
        setState(() {
          _message = !created
              ? 'This paper is already in your library.'
              : 'Added to ${_into?.path ?? 'All papers'}. It will sync as usual.';
          _paperMessages[paper.id] = _message!;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _message = e is FindFailure ? e.message : 'Could not add this PDF. Open the paper page and use Add PDFs.';
          _paperMessages[paper.id] = _message!;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _download = null;
          _active = null;
          _importing = false;
        });
      }
    }
  }

  Future<void> _open(Uri? uri) async {
    if (uri == null) return;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      /* Plain feedback, never an address or exception. */
    }
    if (mounted) setState(() => _message = 'Could not open the browser. Please try again.');
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_importing,
    child: Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: SizedBox(
        width: 900,
        height: 850,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  const Expanded(child: Text('Find papers', style: TextStyle(fontSize: 22))),
                  IconButton(
                    tooltip: 'Close search',
                    onPressed: _importing ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text('Downloads go to: ${_into?.path ?? 'All papers (no folder)'}'),
                  const Text('Search words and filters go to OpenAlex. Your library is not sent.'),
                  const SizedBox(height: 12),
                  TextField(
                    cursorOpacityAnimates: cursorFades,
                    controller: _topic,
                    decoration: const InputDecoration(labelText: 'Topic', border: OutlineInputBorder()),
                    onSubmitted: (_) {
                      if (!_busy) _search();
                    },
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 170,
                        child: DropdownButtonFormField<String>(
                          initialValue: _sort,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Sort'),
                          items: const [
                            DropdownMenuItem(value: 'relevance_score', child: Text('Relevance')),
                            DropdownMenuItem(value: 'publication_date', child: Text('Newest')),
                            DropdownMenuItem(value: 'cited_by_count', child: Text('Most cited')),
                          ],
                          onChanged: (v) => setState(() => _sort = v!),
                        ),
                      ),
                      SizedBox(
                        width: 110,
                        child: TextField(
                          cursorOpacityAnimates: cursorFades,
                          controller: _from,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'From year'),
                        ),
                      ),
                      SizedBox(
                        width: 110,
                        child: TextField(
                          cursorOpacityAnimates: cursorFades,
                          controller: _to,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'To year'),
                        ),
                      ),
                      FilterChip(
                        label: const Text('Free PDF only'),
                        selected: _free,
                        onSelected: (v) => setState(() => _free = v),
                      ),
                      FilledButton(onPressed: _busy ? null : () => _search(), child: const Text('Search')),
                    ],
                  ),
                  ExpansionTile(
                    title: const Text('Optional OpenAlex key'),
                    children: [
                      const Text('Stored on this device only. A free key gives a larger daily search allowance.'),
                      TextField(
                        cursorOpacityAnimates: cursorFades,
                        controller: _key,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(labelText: 'API key (optional)'),
                        onChanged: (value) => store.setKv('find:key', value.trim().isEmpty ? null : value.trim()),
                      ),
                      TextButton(
                        onPressed: () => _open(Uri.https('openalex.org', '/settings/api')),
                        child: const Text('Get a free key'),
                      ),
                    ],
                  ),
                  if (_busy) const LinearProgressIndicator(),
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(_message!, semanticsLabel: _message),
                    ),
                  if (_papers.isNotEmpty && _searched != null) Text('Results for: ${_searched!['topic']}'),
                  ..._papers.map(_result),
                  if (_more)
                    TextButton(onPressed: _busy ? null : () => _search(more: true), child: const Text('More results')),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _result(FoundPaper paper) {
    final existing = _existing(paper), alike = existing == null ? _sameTitle(paper) : null, pdf = paper.pdf;
    final available = pdf != null;
    final canDownload = available && (!kIsWeb || isArxivPdf(pdf));
    String where(Doc d) =>
        '${store.isTrashed(d) ? 'Trash; ' : ''}${store.folders.tree.of(d.id)?.path ?? 'All papers (no folder)'}';
    final active = _active == paper.id;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(paper.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            Text(paper.authors.isEmpty ? 'Unknown authors' : paper.authors),
            Text('${paper.year ?? 'Unknown year'} · ${paper.publication} · ${paper.citations} citations'),
            Text(
              existing != null
                  ? 'Already in library — ${where(existing)}'
                  : alike != null
                  ? 'A paper with this title is in your library — ${where(alike)}'
                  : available
                  ? 'Free PDF'
                  : paper.isOpenAccess
                  ? 'Free to read — no direct PDF'
                  : 'Not free',
            ),
            ExpansionTile(tilePadding: EdgeInsets.zero, title: const Text('Summary'), children: [Text(paper.summary)]),
            if (_paperMessages[paper.id] case final message?) Text(message),
            if (active) ...[
              LinearProgressIndicator(value: _progress),
              Text(
                _importing
                    ? 'Adding PDF…'
                    : 'Downloading…${_progress == null ? '' : ' ${(_progress! * 100).round()}%'}',
              ),
              TextButton(
                onPressed: _importing ? null : () => _download?.cancel(),
                child: const Text('Cancel download'),
              ),
            ] else
              Wrap(
                spacing: 8,
                children: [
                  if (existing == null && canDownload)
                    FilledButton(
                      onPressed: _download == null && !_importing ? () => _get(paper) : null,
                      child: Text(alike == null ? 'Download' : 'Download anyway'),
                    ),
                  if (paper.page != null || pdf != null)
                    TextButton(onPressed: () => _open(paper.page ?? pdf), child: const Text('Open the page')),
                ],
              ),
            if (existing == null && alike == null && !canDownload)
              Text(
                available
                    ? 'In this browser, open the page to download this PDF, then use Add PDFs.'
                    : paper.page == null
                    ? 'No usable paper page or PDF address is available for this result.'
                    : 'Open the paper page, download it there if you have access, then use Add PDFs.',
              ),
          ],
        ),
      ),
    );
  }
}
