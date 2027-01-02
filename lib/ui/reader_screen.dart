import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:path/path.dart' as path;
import 'package:pdfrx/pdfrx.dart';

import '../ai/ai.dart' show chatOn;
import '../ai/chat.dart' show Figure, Part, Passage;
import '../ai/chat_panel.dart';
import '../ai/voice_bar.dart';
import '../ai/paper.dart';
import '../app_services.dart';
import '../core/annotation.dart';
import '../core/pdf_export.dart' if (dart.library.js_interop) '../core/pdf_export_web.dart';
import '../core/problem_log.dart';
import '../core/store.dart';
import '../platform/platform.dart';
import 'broken_paper.dart';
import 'glass/chat_pane.dart';
import 'glass/glass.dart';
import 'glass/paper_route.dart';
import 'glass/side_panel.dart';
import 'glass/themes.dart';
import 'glass/tool_bar.dart';
import 'glass/top_bar.dart';
import 'mark_list.dart';
import 'mark_text.dart';
import 'message.dart';
import 'new_version_button.dart';
import 'options_card.dart';
import 'page_map.dart';
import 'pages_control.dart';
import 'paper_search.dart';
import 'reader_controller.dart';
import 'save_copy.dart';
import 'search_bar.dart';
import 'sync_badge.dart';
import 'viewer_pages.dart';
import 'web_pages.dart';

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.app, required this.docId, this.chat, this.page, this.quote});
  final AppServices app;
  final String docId;

  /// A chat to begin with.
  final String? chat;
  final int? page;
  final String? quote;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  late final _reader = ReaderController(widget.app.store, widget.docId, live: widget.app.live);

  final _pages = PagesControl();

  /// Whether the pages move, for the glass over them.
  final _motion = PageMotion();
  final _pageShown = ValueNotifier<int?>(null);
  final _toolBar = GlobalKey<GlassToolBarState>();

  /// In an installed app, for its viewer.
  final _viewer = PdfViewerController();
  PdfDocumentRef? _pdf;
  PdfDocumentListenable? _held;
  static void _hold() {}

  /// In the web version, where the browser scrolls the pages.
  PdfDocument? _paper;

  late final PaperSearch _search = (kIsWeb ? TextSearch() : ViewerSearch(_viewer))..addListener(_refresh);
  final _searchField = TextEditingController();
  final _searchFocus = FocusNode();
  bool _searching = false, _listing = false, _exporting = false;
  int? _page;
  Timer? _pageSaver;

  String _file = '';
  bool get _open => _pdf != null || _paper != null;

  /// Why the pages cannot be shown.
  Object? _broken;
  final _download = ValueNotifier<double?>(null);

  Store get _store => widget.app.store;

  /// What this screen shows of the marks and tools. Most strokes change nothing of it, and then it is not built anew.
  late final _shown = ValueNotifier(_look());
  Object _look() => (
    (_reader.tool, _reader.folded, _reader.colour, _reader.penWidth),
    (_reader.selected, _reader.selectionLow),
    (_reader.canUndo, _reader.canRedo),
    _listing ? Object() : null, // the list shows every mark
  );
  void _changed() => _shown.value = _look();

  @override
  void initState() {
    super.initState();
    problems.watch(Doing.opensPaper, const Duration(seconds: 2));
    _reader.addListener(_changed);
    _pages
      ..addListener(_refresh)
      ..onAsk = _askSelection;
    _reader.mapOf = (page) {
      final pages = (_paper ?? _held?.document)?.pages ?? const [];
      return page > pages.length ? null : PageMap.points(pages[page - 1]);
    };
    _reader.onKept = () {
      if (mounted) ScaffoldMessenger.of(context).say('Left as it is: another device has changed it since.');
    };
    _reader.onAsked = (page, lines, text) =>
        _ask([text.isEmpty ? Figure(page, lines.single) : Passage(page, text, lines: lines)]);
    if (widget.chat case final c?) _desk.open(c);
    _chatting = chatOn && (widget.chat != null || widget.app.chats.panelOpen);
    if (!kIsWeb) _viewer.addListener(_moved);
    widget.app.pdfs.opened(widget.docId);
    widget.app.live.opened(widget.docId);
    _load().then((_) => _initialPlace());
  }

  /// To the passage that the reader was opened for.
  Future<void> _initialPlace() async {
    if (widget.page == null) return;
    for (var n = 0; n < 100 && mounted; n++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final paper = _forChat;
      if (paper == null || _pages.showPassage == null) continue;
      final place = widget.quote?.isNotEmpty == true ? await paper.find(widget.page!, widget.quote!) : null;
      if (mounted) _showPlace(widget.page!, place);
      return;
    }
  }

  // The chat beside the paper (lib/ai)

  late final _desk = ChatDesk(widget.app.chats, widget.docId);
  bool _chatting = false;
  final _chatButton = GlobalKey(), _listButton = GlobalKey(), _blob = GlobalKey<VoiceBlobState>();

  /// What the panel at the side shows, or showed last: it can be pulled back while it goes away.
  bool _chatLast = false;

  /// As the chat uses it; null until it is there.
  OpenPaper? _openPaper;
  OpenPaper? get _forChat {
    final pdf = _paper ?? _held?.document;
    if (pdf == null || _openPaper != null) return _openPaper;
    return _openPaper = OpenPaper(_reader, pdf.pages)
      ..page = _page ?? widget.page ?? _store.meta(widget.docId, Meta.lastPage) as int? ?? 1;
  }

  void _chat(bool on) {
    _reader.stopAsking();
    setState(() {
      _chatting = on;
      if (on) _listing = false;
    });
    widget.app.chats.panelOpen = on;
    if (!on) _pages.takeKeyboard?.call();
  }

  /// The list of marks, in the place of the chat.
  void _list(bool on) {
    if (on && _chatting) _chat(false);
    setState(() => _listing = on);
  }

  void _ask(List<Part> parts) {
    if (!_chatting) _chat(true);
    _desk
      ..add(parts)
      ..focus.requestFocus();
    // The chat may just have come to lie over what is asked about.
    final (page, place) = switch (parts.first) {
      Passage(:final page, :final lines) => (page, lines.isEmpty ? null : lines.reduce((a, b) => a.join(b))),
      Figure(:final page, :final box) => (page, box),
    };
    if (place == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _pages.uncover?.call(page, place));
  }

  /// The words that are selected on the page now. If there are none, the user can mark some.
  Future<void> _askSelection() async {
    final parts = <Part>[];
    if (kIsWeb) {
      await _withWords((page, m) => parts.add(Passage(page, m.text, lines: m.lines)));
      _pages.unselect?.call();
    } else {
      for (final w in await _pages.selection?.call() ?? const []) {
        parts.add(Passage(w.page, w.text, lines: w.lines));
      }
    }
    if (!mounted) return;
    parts.isEmpty ? _mark(Tool.askWords) : _ask(parts);
  }

  /// For a question; once more ends it.
  void _mark(Tool t) => _reader.tool == t ? _reader.stopAsking() : _reader.tool = t;

  void _askMark(Annotation a) => _ask([
    switch (a) {
      Highlight(:final text, :final lines) when text.isNotEmpty => Passage(a.page, text, lines: lines, mark: a.id),
      Note(:final text) || TextBox(:final text) => Passage(a.page, text, lines: [a.bounds], mark: a.id),
      _ => Figure(a.page, a.bounds),
    },
  ]);

  void _showPlace(int page, [Place? place]) {
    if (MediaQuery.sizeOf(context).width < 700) _chat(false); // the panel lies over the page
    _pages.showPassage?.call(place?.page ?? page, place?.lines ?? const []);
  }

  void _keepNote(String text, int page, Place? place) {
    final pdf = _paper ?? _held?.document;
    if (pdf == null) return;
    final map = PageMap.points(pdf.pages[page - 1]), lines = place?.lines ?? const <Box>[];
    final beside = lines.isEmpty ? null : map.viewRect(lines.reduce((a, b) => a.join(b)));
    var at = beside == null ? Offset(map.size.width - 40, 24) : Offset(beside.left - Note.size - 4, beside.top);
    // Not exactly over another one.
    final taken = [for (final n in _reader.onPage(page).whereType<Note>()) map.viewRect(n.bounds).topLeft];
    while (taken.any((t) => (t - at).distance < 12) && at.dy < map.size.height - 2 * Note.size) {
      at += const Offset(0, Note.size + 4);
    }
    _reader.add(map.noteAt(at, id: Store.newId(), text: text));
  }

  /// [floating]: on a panel that has a ground of its own.
  Widget _chatPanel({required bool floating}) => ChatPane(
    ground: !floating,
    child: ChatPanel(
      desk: _desk,
      paper: _forChat,
      onClose: () => _chat(false),
      goTo: _showPlace,
      onWords: _reader.tool == Tool.askWords ? _reader.stopAsking : _askSelection,
      onFigure: () => _mark(Tool.askFigure),
      marksWords: _reader.tool == Tool.askWords,
      marksFigure: _reader.tool == Tool.askFigure,
      onKeep: _keepNote,
    ),
  );

  void _moved() {
    problems.doing(Doing.scrolls);
    if (_viewer.isReady) _motion.scrolled(_viewer.visibleRect.top * _viewer.currentZoom);
  }

  Future<void> _load() async {
    try {
      final (:file, :why) = await widget.app.open(
        widget.docId,
        onProgress: (d, t) => mounted && t > 0 ? _download.value = d / t : null,
      );
      _file = file;
      // A browser cannot open a file by name.
      final bytes = kIsWeb ? await readFile(_file) : null;
      if (!mounted) return;
      _tell(why);
      // Setting up the pages takes a moment, which would make the screen change stutter.
      final arriving = PaperRoute.of(context)?.animation;
      while (mounted && arriving != null && !arriving.isCompleted) {
        await WidgetsBinding.instance.endOfFrame;
      }
      if (!mounted) return;
      if (bytes != null) return await _openInBrowser(bytes);
      final pdf = PdfDocumentRefFile(_file);
      _held = pdf.resolveListenable()..addListener(_hold); // the viewer would close it at once when it goes
      setState(() => _pdf = pdf);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not open this paper: $e')));
      Navigator.of(context).pop();
    }
  }

  /// Whether it has been said that Drive has another PDF than the one on the screen.
  bool _saidOld = false;

  /// [why] this is not the PDF that is in Drive now.
  void _tell(String? why) {
    final messenger = ScaffoldMessenger.of(context), printed = _store.doc(widget.docId)!.printed.keys.toSet();
    if (printed.isNotEmpty) _reader.printed = printed;
    final n = printed.where((id) => _store.rec(widget.docId, id)?.deleted == false).length;
    _saidOld = why != null;
    final news = [
      ?why,
      if (n == 1) 'One of your marks is part of this PDF itself, so Paperdesk cannot change it here.',
      if (n > 1) '$n of your marks are part of this PDF itself, so Paperdesk cannot change them here.',
    ];
    if (news.isNotEmpty) messenger.say(news.join(' '));
    _news = _store.changes.where((id) => id == widget.docId).listen((_) {
      if (_saidOld || _store.doc(widget.docId)?.outdated != true) return;
      _saidOld = true;
      messenger.say('The PDF of this paper has just been changed in Drive. Open the paper again to see the new one.');
    });
  }

  StreamSubscription<String>? _news;

  Future<void> _openInBrowser(Uint8List bytes) async {
    PdfDocument? paper;
    try {
      paper = await PdfDocument.openData(bytes, sourceName: _file, allowDataOwnershipTransfer: true);
      if (paper.pages.isEmpty) throw StateError('No pages');
    } catch (e) {
      await paper?.dispose();
      if (mounted) setState(() => _broken = e);
      return;
    }
    if (!mounted) return paper.dispose();
    setState(() => _paper = paper);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  /// Kept so any device can carry on from here; only written when it changed.
  void _savePage() {
    if (_page != null && _page != _store.meta(widget.docId, Meta.lastPage)) {
      _store.setMeta(widget.docId, Meta.lastPage, _page!);
    }
  }

  @override
  void dispose() {
    problems.watch(Doing.closesPaper, const Duration(seconds: 1));
    _pageSaver?.cancel();
    _news?.cancel();
    _savePage();
    for (final a in widget.app.chats.ais) {
      a.leave(_desk.chat);
    }
    _desk.dispose();
    widget.app.pdfs.closed(widget.docId);
    widget.app.live.closed(widget.docId);
    _download.dispose();
    _search.dispose();
    _pages.dispose();
    if (!kIsWeb) _viewer.removeListener(_moved);
    _motion.dispose();
    _pageShown.dispose();
    _searchField.dispose();
    _searchFocus.dispose();
    _reader.dispose();
    // A highlight may still wait for the words under it, and only an open PDF has them.
    final paper = _paper, held = _held;
    _openPaper?.close();
    _reader.settled.whenComplete(() {
      paper?.dispose().ignore();
      held?.removeListener(_hold);
    }).ignore();
    _shown.dispose();
    super.dispose();
  }

  /// Only for the web version: there the browser selects the words.
  Future<void> _withWords(void Function(int page, ({List<Box> lines, String text}) words) use) async {
    final words = _pages.wordsJustNow, paper = _paper;
    if (paper == null) return;
    for (final w in words) {
      final text = await _reader.textOf(paper.pages[w.page - 1]);
      use(w.page, text.between(w.from, w.to - 1));
    }
  }

  Future<void> _highlightWords() async {
    await _withWords((page, m) => _reader.highlight(page, m.lines, m.text));
    _pages.unselect?.call();
  }

  Future<void> _copyWords() async {
    final messenger = ScaffoldMessenger.of(context), parts = <String>[];
    try {
      await _withWords((_, m) => parts.add(m.text));
      await Clipboard.setData(ClipboardData(text: parts.join(' ')));
    } catch (_) {
      return messenger.say('The words were not copied: this browser does not allow it.');
    }
    _pages.unselect?.call();
  }

  /// One at a time: a double click would open two save dialogs.
  Future<void> _export() async {
    if (_exporting) return;
    _exporting = true;
    try {
      await _exportCopy();
    } finally {
      _exporting = false;
    }
  }

  Future<void> _exportCopy() async {
    final messenger = ScaffoldMessenger.of(context);
    final title = _store.title(_store.doc(widget.docId)!);
    try {
      late ExportResult r;
      final saved = await saveCopy('${path.basenameWithoutExtension(title)} (annotated).pdf', (target) async {
        r = await exportPdf(source: _file, target: target, annotations: _reader.all);
      });
      if (saved == null) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Saved ${r.written} marks to $saved'
            '${r.unsupportedText > 0 ? '. ${r.unsupportedText} text boxes have characters the PDF font lacks; they show as "?"' : ''}',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not export: $e')));
    }
  }

  void _toggleSearch() {
    setState(() => _searching = !_searching);
    if (_searching) {
      _searchFocus.requestFocus();
    } else {
      _search.stop();
      _pages.takeKeyboard?.call();
    }
  }

  void _escape() {
    if (_reader.tool.asks) return _reader.stopAsking();
    if (_searching) return _toggleSearch();
    _pages.unselect?.call();
    _reader.tool = Tool.browse;
  }

  void _rewrite(Annotation a) {
    final pdf = _paper ?? _held?.document;
    if (pdf != null) rewriteMark(context, _reader, PageMap.points(pdf.pages[a.page - 1]), a).ignore();
  }

  void _delete() {
    if (_reader.selected case final a?) _reader.remove([a]);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final size = widget.app.chats.size,
        chatWidth = SidePanel.widthOn(MediaQuery.sizeOf(context).width, size.width),
        less = GlassScope.lessOf(context),
        spot = widget.app.chats.spot;
    if (_chatting || _listing) _chatLast = _chatting;
    _pages.beside = !wide
        ? 0
        : _chatting
        ? (spot == null ? chatWidth : 0) // moved elsewhere, it is the user's to keep out of the way
        : _listing
        ? _listWidth
        : 0;
    // The tools stay in the middle of what can be seen of the page.
    Widget beside(Widget tools) => Positioned.fill(
      child: AnimatedPadding(
        duration: less ? Duration.zero : const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(right: _pages.beside),
        child: tools,
      ),
    );
    return CallbackShortcuts(
      bindings: {
        if (_open) ...{
          for (final meta in [false, true]) ...{
            SingleActivator(LogicalKeyboardKey.keyZ, control: !meta, meta: meta): _reader.undo,
            SingleActivator(LogicalKeyboardKey.keyZ, control: !meta, meta: meta, shift: true): _reader.redo,
            SingleActivator(LogicalKeyboardKey.keyF, control: !meta, meta: meta): _toggleSearch,
          },
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): _reader.redo,
          const SingleActivator(LogicalKeyboardKey.escape): _escape,
          if (!_searching) const SingleActivator(LogicalKeyboardKey.delete): _delete,
        },
      },
      child: ListenableBuilder(
        listenable: _shown,
        builder: (context, _) {
          // In here, as it also changes with the tool: the chat makes room while something is marked for it.
          _pages.covered = _chatting && !wide && !_reader.tool.asks;
          return HintArea(
            child: GlassScaffold(
              motion: _motion,
              body: BelowTopBar(
                bar: GlassTopBar(
                  titleSpacing: 0,
                  title: _title(),
                  actions: _barButtons([
                    if (wide) const NewVersionButton(behind: Behind.pages),
                    if (MediaQuery.sizeOf(context).width >= ThemeButton.room) const ThemeButton(behind: Behind.pages),
                    IconButton(
                      tooltip: 'Undo',
                      onPressed: _reader.canUndo ? _reader.undo : null,
                      icon: const Icon(Icons.undo),
                    ),
                    IconButton(
                      tooltip: 'Redo',
                      onPressed: _reader.canRedo ? _reader.redo : null,
                      icon: const Icon(Icons.redo),
                    ),
                    IconButton(tooltip: 'Search', onPressed: _toggleSearch, icon: const Icon(Icons.search)),
                    IconButton(
                      key: _listButton,
                      tooltip: 'List of marks',
                      isSelected: _listing,
                      onPressed: () => _list(!_listing),
                      icon: const Icon(Icons.list_alt),
                    ),
                    if (chatOn)
                      IconButton(
                        key: _chatButton,
                        tooltip: 'Ask an AI about this paper',
                        isSelected: _chatting,
                        onPressed: () => _chat(!_chatting),
                        icon: const Icon(Icons.forum_outlined),
                      ),
                    if (!kIsWeb)
                      IconButton(
                        tooltip: 'Export a copy with the marks in it',
                        onPressed: _export,
                        icon: const Icon(Icons.ios_share),
                      ),
                    SyncBadge(app: widget.app, docId: widget.docId, button: wide),
                  ]),
                ),
                child: Column(
                  children: [
                    if (_searching)
                      FindBar(
                        search: _search,
                        field: _searchField,
                        focus: _searchFocus,
                        control: _pages,
                        onClose: _toggleSearch,
                      ),
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: SidePanel(
                              open: (_chatting || _listing) && wide,
                              chat: _chatting,
                              onOpen: _chatLast ? _chat : _list,
                              width: _chatting ? chatWidth : _listWidth,
                              surface: _chatting ? GlassLook.of(context).chat : null,
                              opacity: _chatting ? SidePanel.chatOpacity : SidePanel.listOpacity,
                              spot: _chatting ? spot : null,
                              onSpot: _chatting ? (to) => setState(() => widget.app.chats.spot = to) : null,
                              high: _chatting ? size.high : null,
                              onSize: _chatting
                                  ? (width, high) => setState(() => widget.app.chats.resize(width, high))
                                  : null,
                              button: () =>
                                  (_chatLast ? _blob.currentState?.place : null) ??
                                  placeOf(_chatLast ? _chatButton : _listButton),
                              panel: _chatting
                                  ? _chatPanel(floating: true)
                                  : _listing
                                  ? _markList()
                                  : const SizedBox.shrink(),
                              // Floating, so the page does not jump when a tool is picked. The web version's pages have the bar in them.
                              page: Stack(
                                children: [
                                  Positioned.fill(child: _paperPages()),
                                  if (_offers() case final o? when !kIsWeb)
                                    beside(
                                      Align(
                                        alignment: o.atTop ? Alignment.topCenter : Alignment.bottomCenter,
                                        child: SafeArea(
                                          child: ExcludeFocus(
                                            child: OptionsCard(o, button: () => _toolBar.currentState?.inUse),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (!kIsWeb && _open)
                                    beside(
                                      Align(
                                        alignment: Alignment.bottomCenter,
                                        child: SafeArea(
                                          minimum: const EdgeInsets.only(bottom: GlassToolBar.edge),
                                          child: ExcludeFocus(
                                            child: GlassToolBar(
                                              key: _toolBar,
                                              tools: _tools(),
                                              motion: _motion,
                                              page: _pageShown,
                                              pages: () => _viewer.isReady ? _viewer.pageCount : null,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (_chatting && !wide && !_reader.tool.asks)
                                    Positioned.fill(child: _chatPanel(floating: false)),
                                ],
                              ),
                            ),
                          ),
                          Positioned.fill(
                            child: VoiceBlob(
                              key: _blob,
                              voice: widget.app.chats.voice,
                              desk: _desk,
                              small: !_chatting,
                              onOpen: () => _chat(true),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_listing && !wide) SizedBox(height: 220, child: _markList()),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Held for three seconds, it shows how long scrolling and writing take on this device, in the web version.
  Widget _title() {
    final title = Watch(
      changes: _store.changes.where((id) => id == widget.docId),
      read: () => _store.title(_store.doc(widget.docId)!),
      builder: (context, title) => Text(title, overflow: TextOverflow.ellipsis),
    );
    if (!kIsWeb) return title;
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(duration: const Duration(seconds: 3)),
          (g) => g.onLongPress = () => _pages.timings?.call(),
        ),
      },
      child: title,
    );
  }

  /// The page keeps the keyboard when a button is clicked, so that Page Down and zooming still work.
  List<Widget> _barButtons(List<Widget> buttons) => [
    for (final b in buttons)
      ExcludeFocus(
        child: IgnorePointer(ignoring: !_open, child: b),
      ),
  ];

  List<ToolChoice> _tools() => [
    for (final (tool, icon, name, hint) in const [
      (Tool.browse, Icons.pan_tool_alt_outlined, 'Read', 'Read and select'),
      (Tool.highlight, Icons.border_color_outlined, 'Highlight', 'Highlight'),
      (Tool.pen, Icons.draw_outlined, 'Pen', 'Pen'),
      (Tool.text, Icons.title, 'Text', 'Text'),
      (Tool.note, Icons.sticky_note_2_outlined, 'Note', 'Note'),
      (Tool.eraser, Icons.auto_fix_normal_outlined, 'Eraser', 'Eraser'),
    ])
      (
        icon: icon,
        name: name,
        hint: hint,
        on: _reader.tool == tool,
        colour: _reader.tool != tool || !_reader.folded
            ? null
            : tool == Tool.highlight
            ? _reader.highlightColour
            : _reader.inkColour,
        onTap: () => _reader.press(tool),
      ),
  ];

  /// What can be chosen for the tool, the selected mark or the selected words.
  BarOptions? _offers() {
    if (_pages.words.isNotEmpty) {
      return BarOptions(
        actions: [
          (icon: Icons.border_color_outlined, label: 'Highlight', onTap: _highlightWords),
          (icon: Icons.copy, label: 'Copy', onTap: _copyWords),
          if (chatOn) (icon: Icons.forum_outlined, label: 'Ask', onTap: _askSelection),
        ],
      );
    }
    final sel = _reader.selected, tool = _reader.tool;
    if (tool.asks) {
      final fingers = const {TargetPlatform.iOS, TargetPlatform.android}.contains(defaultTargetPlatform);
      return BarOptions(
        actions: [(icon: Icons.close, label: 'Cancel', onTap: _reader.stopAsking)],
        hint:
            '${tool == Tool.askWords ? 'Drag over the words you mean.' : 'Draw a box around the figure.'}'
            '${fingers ? '\nTwo fingers move the page.' : ''}',
      );
    }
    final colours = sel != null ? sel is! Note : tool.coloured;
    if (sel == null && !colours) return null;
    final asked = chatOn && sel != null ? widget.app.chats.book.about(widget.docId, sel.id) : null;
    return BarOptions(
      colours: colours ? _reader.colours : const [],
      colour: _reader.colour,
      onColour: _reader.pickColour,
      width: tool == Tool.pen ? _reader.penWidth : null,
      onWidth: _reader.setPenWidth,
      actions: [
        if (sel is Note || sel is TextBox) (icon: Icons.edit_outlined, label: 'Edit', onTap: () => _rewrite(sel!)),
        if (chatOn && sel != null && sel is! Ink)
          (icon: Icons.forum_outlined, label: 'Ask', onTap: () => _askMark(sel)),
        if (asked != null)
          (
            icon: Icons.question_answer_outlined,
            label: 'In chat',
            onTap: () {
              if (!_chatting) _chat(true);
              _desk.open(asked.chat.id, question: asked.question);
            },
          ),
        if (sel != null) (icon: Icons.delete_outline, label: 'Delete', onTap: _delete),
      ],
      hint: switch (sel) {
        Note() || TextBox() => 'Drag to move',
        _ => null,
      },
      atTop: sel != null && _reader.selectionLow,
      folded: sel == null ? _reader.folded : null,
    );
  }

  Widget _paperPages() {
    if (_broken case final why?) return BrokenPaper(why);
    if (_paper case final paper?) return _browserPages(paper);
    if (kIsWeb) return ArrivingPaper(_download);
    return ViewerPages(
      pdf: _pdf,
      viewer: _viewer,
      reader: _reader,
      search: _search as ViewerSearch,
      control: _pages,
      motion: _motion,
      firstPage: widget.page ?? _store.meta(widget.docId, Meta.lastPage) as int? ?? 1,
      onPage: (n) => _pageTurned(n ?? _page ?? 1),
      download: _download,
    );
  }

  static const _listWidth = 300.0;

  Widget _markList() => MarkList(
    marks: _reader.all,
    selected: _reader.selected,
    onTap: (a) {
      _reader
        ..tool = Tool.browse
        ..select(a);
      _pages.goTo?.call(a.page, a.bounds);
    },
  );

  Widget _browserPages(PdfDocument paper) => WebPages(
    paper: paper,
    reader: _reader,
    search: _search as TextSearch,
    control: _pages,
    firstPage: widget.page ?? _store.meta(widget.docId, Meta.lastPage) as int? ?? 1,
    options: _offers(),
    tools: _tools(),
    motion: _motion,
    onPage: _pageTurned,
    onTouched: widget.app.sync.touched,
  );

  /// Not only on closing: a tablet ends apps without telling them. Late enough to skip pages leafed through.
  void _pageTurned(int page) {
    _page = page;
    _openPaper?.page = page;
    _pageShown.value = page;
    _pageSaver?.cancel();
    _pageSaver = Timer(const Duration(seconds: 2), _savePage);
  }
}

/// Shows a paper at once; the reader then reads its PDF, or downloads it first when this device does not have it yet.
Future<void> openPaper(BuildContext context, AppServices app, String docId, {String? chat, int? page, String? quote}) {
  final less = GlassScope.lessOf(context);
  return Navigator.of(context).push(
    PaperRoute(
      docId: docId,
      less: less,
      paper: ReaderScreen(app: app, docId: docId, chat: chat, page: page, quote: quote),
    ),
  );
}
