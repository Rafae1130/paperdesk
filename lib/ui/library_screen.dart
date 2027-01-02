import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai.dart' show chatOn;
import '../ai/chats_screen.dart';
import '../ai/folder_chat.dart';
import '../ai/privacy.dart';
import '../ai/voice_bar.dart';
import '../app_services.dart';
import '../core/folders.dart';
import '../core/store.dart';
import '../find/find_papers.dart';
import 'field_rim.dart';
import 'folder_tree.dart';
import 'glass/glass.dart';
import 'glass/glass_menu.dart';
import 'glass/library_parts.dart';
import 'glass/list_bar.dart';
import 'glass/paper_route.dart';
import 'glass/screen_route.dart';
import 'glass/side_panel.dart';
import 'glass/springy.dart';
import 'glass/themes.dart';
import 'glass/top_bar.dart';
import 'mark_text.dart' show editText;
import 'message.dart';
import 'new_version_button.dart';
import 'reader_screen.dart';
import 'sync_badge.dart';
import 'sync_sign.dart';
import 'trash.dart';

enum _Show { all, favourites, trash, folder }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.app, this.openAtStart = const []});
  final AppServices app;
  final List<String> openAtStart;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  _Show _show = _Show.all;

  /// The number of the folder that is open.
  String? _folder;
  String _query = '';
  bool _asking = false;
  late final _kept = KeptFolder(_app.chats.voice);
  final _blob = GlobalKey<VoiceBlobState>();

  AppServices get _app => widget.app;
  Store get _store => _app.store;

  Folder? _folderOf(Doc d) => _store.folders.tree.of(d.id);

  /// The folder that is open. If another device has deleted it meanwhile, the one above it.
  Folder? get _open => _show == _Show.folder ? _store.folders.tree.near(_folder) : null;

  void _openFolder(String? id) => setState(() {
    _show = id == null ? _Show.all : _Show.folder;
    _folder = id;
    _asking = false;
  });
  List<String> _tagsOf(Doc d) => (_store.meta(d.id, Meta.tags) as List?)?.cast<String>() ?? const [];
  bool _isFavourite(Doc d) => _store.meta(d.id, Meta.favourite) == true;

  @override
  void initState() {
    super.initState();
    _counts = _store.changes.listen((_) => _changes++);
    if (widget.openAtStart.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _import([for (final f in widget.openAtStart) XFile(f)], open: true),
      );
    }
  }

  Future<void> _import(List<XFile> files, {bool open = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    final into = _open;
    final trashed = {
      for (final d in _store.docs())
        if (_store.isTrashed(d)) d.id,
    };
    String? last;
    for (final f in files) {
      try {
        final id = last = await _app.import(f);
        if (into == null) continue;
        final d = _store.doc(id)!, there = _folderOf(d);
        if (there == null || trashed.contains(id)) {
          _store.folders.place(id, into);
        } else if (there.id != into.id) {
          messenger.say('“${_store.title(d)}” is in your library already, in “${there.path}”');
        }
      } catch (e) {
        messenger.say('Could not add this file: ${e is FormatException ? e.message : e}');
      }
    }
    if (open && last != null && mounted) await openPaper(context, _app, last);
  }

  Future<void> _pick() async {
    final files = await openFiles(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'PDF',
          extensions: ['pdf'],
          mimeTypes: ['application/pdf'],
          uniformTypeIdentifiers: ['com.adobe.pdf'],
        ),
      ],
    );
    await _import(files);
  }

  List<Doc> _visible(List<Doc> docs) {
    final q = _query.toLowerCase(), open = _open;
    return [
      for (final d in docs)
        if (_store.isTrashed(d) == (_show == _Show.trash) &&
            (_show != _Show.favourites || _isFavourite(d)) &&
            // Searching a folder also finds what is in its subfolders.
            (open == null || _folderOf(d)?.id == open.id || q.isNotEmpty && (_folderOf(d)?.isIn(open) ?? false)) &&
            (q.isEmpty ||
                '${_store.title(d)} ${_tagsOf(d).join(' ')} ${_folderOf(d)?.path ?? ''}'.toLowerCase().contains(q)))
          d,
    ]..sort((a, b) => _store.title(a).toLowerCase().compareTo(_store.title(b).toLowerCase()));
  }

  Widget? _last;
  bool _hidden = false;

  /// Something changed while it was hidden.
  bool _stale = false;

  /// What [_last] was made from, as far as no one tells of it by building this anew.
  Object? _from;
  int _changes = 0;
  late final StreamSubscription<String> _counts;
  Object get _now => (_changes, _app.chats.spot, _app.chats.size);

  /// Runs for a moment once the library is back. The second of two quick taps on "Back" comes to the search field, which is in the same
  /// place, and on a tablet the keyboard would open.
  Timer? _justBack;

  @override
  void dispose() {
    _counts.cancel();
    _kept.dispose();
    _justBack?.cancel();
    super.dispose();
  }

  final _scaffold = GlobalKey<ScaffoldState>(), _askButton = GlobalKey();

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: _store.changes,
    builder: (context, _) {
      // Hidden behind a paper it need not follow every stroke. It is built anew when it comes back, if there is anything new.
      final hidden = !TickerMode.valuesOf(context).enabled, was = _hidden;
      _hidden = hidden;
      if (hidden && _last != null) {
        _stale |= was; // the first time it is only told that it is hidden now
        return _last!;
      }
      if (was) {
        _justBack?.cancel();
        _justBack = Timer(const Duration(milliseconds: 400), () {});
        if (!_stale && _from == _now) return _last!;
      }
      _stale = false;
      _from = _now;
      return _last = _screen(context);
    },
  );

  Widget _screen(BuildContext context) {
    final docs = _store.docs();
    final open = _open;
    if (_show == _Show.folder && open == null) _show = _Show.all;
    final inside = open == null || _query.isNotEmpty ? const <Folder>[] : open.children;
    final width = MediaQuery.sizeOf(context).width, wide = width >= 700, size = _app.chats.size;
    final chat = SidePanel.widthOn(width, size.width);
    final asking = _asking && wide && open != null, docked = asking && _app.chats.spot == null;
    final places = _places(wide);
    final shown = _visible(docs);
    return GlassScaffold(
      scaffold: _scaffold,
      appBar: GlassTopBar(
        title: DeafWhile(
          () => _justBack?.isActive ?? false,
          child: TextField(
            cursorOpacityAnimates: cursorFades,
            decoration: const InputDecoration(
              hintText: 'Search titles, tags and folders',
              prefixIcon: Icon(Icons.search),
              border: InputBorder.none,
            ),
            onChanged: (t) => setState(() => _query = t),
          ),
        ),
        actions: [
          const NewVersionButton(),
          if (wide)
            TextButton.icon(
              onPressed: () => findPapers(context, _app, _open?.id),
              icon: const Icon(Icons.travel_explore),
              label: const Text('Find papers'),
            )
          else
            IconButton(
              tooltip: 'Find papers',
              onPressed: () => findPapers(context, _app, _open?.id),
              icon: const Icon(Icons.travel_explore),
            ),
          // In a folder there is "New subfolder", and the search needs the room.
          if (!wide && open == null)
            IconButton(
              tooltip: 'New folder',
              icon: const Icon(Icons.create_new_folder_outlined),
              onPressed: () async {
                final made = await newFolder(context, _store);
                if (made != null && mounted) _openFolder(made);
              },
            ),
          if (chatOn && open != null)
            if (wide)
              TextButton.icon(
                key: _askButton,
                onPressed: () => setState(() => _asking = !_asking),
                icon: const Icon(Icons.forum_outlined),
                label: const Text('Ask'),
              )
            else
              IconButton(
                tooltip: 'Ask about this folder',
                onPressed: () => openFolderChat(context, _app, open.id),
                icon: const Icon(Icons.forum_outlined),
              ),
          if (wide) const ThemeButton(),
          SyncBadge(app: _app),
          const SizedBox(width: 8),
        ],
      ),
      drawer: wide
          ? null
          : Drawer(
              child: SafeArea(
                child: Padding(padding: const EdgeInsets.all(10), child: places),
              ),
            ),
      floatingActionButton: AnimatedPadding(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(right: docked ? chat : 0),
        child: Springy(
          child: FloatingActionButton.extended(
            onPressed: _pick,
            splashColor: Colors.transparent,
            icon: const Icon(Icons.add),
            label: const Text('Add PDFs'),
          ),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: SidePanel(
              open: asking,
              chat: true,
              floats: false, // over the list it would hide the signs at the right
              onOpen: (on) => setState(() => _asking = on),
              width: chat,
              surface: GlassLook.of(context).chat,
              spot: _app.chats.spot,
              onSpot: (to) => setState(() => _app.chats.spot = to),
              high: size.high,
              onSize: (width, high) => setState(() => _app.chats.resize(width, high)),
              button: () => _blob.currentState?.place ?? placeOf(_askButton),
              panel: open == null
                  ? const SizedBox.shrink()
                  : FolderChat(
                      key: ValueKey(open.id),
                      app: _app,
                      folder: open.id,
                      keeper: _kept,
                      onClose: () => setState(() => _asking = false),
                    ),
              page: Row(
                children: [
                  if (wide && (!docked || width >= 1100))
                    SizedBox(
                      width: 300,
                      child: GlassSide(
                        child: Padding(padding: const EdgeInsets.all(10), child: places),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      children: [
                        if (open != null) FolderHeader(store: _store, folder: open, onOpen: _openFolder),
                        if (_show == _Show.trash) TrashHeader(app: _app),
                        Expanded(
                          child: shown.isEmpty && inside.isEmpty
                              ? Center(
                                  child: Text(
                                    open != null && _query.isEmpty
                                        ? 'This folder is empty. PDFs you add now go into it.'
                                        : docs.isEmpty
                                        ? 'Add a PDF to start your library'
                                        : 'Nothing here',
                                  ),
                                )
                              : ListBar(
                                  child: ListView.builder(
                                    padding: const EdgeInsets.only(bottom: 96),
                                    itemCount: inside.length + shown.length,
                                    itemBuilder: (context, i) => PaperCard(
                                      child: i < inside.length ? _folderRow(inside[i]) : _row(shown[i - inside.length]),
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned.fill(
            child: ListenableBuilder(
              listenable: _kept,
              builder: (context, _) => VoiceBlob(
                key: _blob,
                voice: _app.chats.voice,
                desk: _kept.kept?.desk,
                small: true,
                above: 72, // the button for new PDFs
                onOpen: () {
                  _openFolder(_kept.kept!.folder);
                  setState(() => _asking = true);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _places(bool wide) {
    ListTile place(_Show show, IconData icon, String name) => ListTile(
      dense: true,
      leading: Icon(icon),
      title: Text(name, overflow: TextOverflow.ellipsis),
      selected: _show == show,
      onTap: () {
        setState(() => _show = show);
        _scaffold.currentState?.closeDrawer();
      },
    );
    return ListView(
      primary: false, // the keys scroll the papers
      children: [
        place(_Show.all, Icons.library_books_outlined, 'All papers'),
        place(_Show.favourites, Icons.star_outline, 'Favourites'),
        place(_Show.trash, Icons.delete_outline, 'Trash'),
        if (chatOn)
          ListTile(
            dense: true,
            leading: const Icon(Icons.forum_outlined),
            title: const Text('Chats'),
            onTap: () {
              Scaffold.maybeOf(context)?.closeDrawer();
              Navigator.of(context).push(ScreenRoute<void>(builder: (_) => ChatsScreen(app: _app)));
            },
          ),
        // Otherwise it is in the bar, which has no room for it here.
        if (!wide)
          Builder(
            builder: (context) => ListTile(
              dense: true,
              leading: const Icon(Icons.palette_outlined),
              title: const Text('Theme'),
              onTap: () => chooseTheme(context),
            ),
          ),
        const PlacesTitle('Folders'),
        FolderTiles(
          store: _store,
          shown: _open,
          onOpen: (id) {
            _openFolder(id);
            _scaffold.currentState?.closeDrawer();
          },
        ),
      ],
    );
  }

  Widget _folderRow(Folder f) => ListTile(
    leading: const Icon(Icons.folder_outlined),
    title: Text(f.name, overflow: TextOverflow.ellipsis),
    onTap: () => _openFolder(f.id),
    trailing: FolderMenu(store: _store, folder: f, onOpen: _openFolder),
  );

  AiPrivacy get _privacy => _app.chats.privacy;
  Trash get _trash => Trash(context, _app);

  /// Opening a paper does not help while its folder is closed.
  void _togglePrivacy(Doc d) {
    _privacy.setPaper(d.id, !_privacy.closed(d.id));
    if (_privacy.why(d.id) case final why? when _privacy.closedAbove(_folderOf(d)) != null) {
      ScaffoldMessenger.of(context).say('$why Change it at the folder.');
    }
  }

  Widget _row(Doc d) {
    final marks = _store.marks(d.id), trashed = _store.isTrashed(d), days = trashed ? _store.daysLeft(d) : 0;
    final details = [
      if (trashed) '$days ${days == 1 ? 'day' : 'days'} left',
      if (_folderOf(d) case final f? when f.id != _open?.id) f.path,
      ..._tagsOf(d).map((t) => '#$t'),
      if (marks > 0) '$marks ${marks == 1 ? 'mark' : 'marks'}',
      if (!d.isHere) 'Not downloaded',
      if (d.state == DocState.gone) 'Deleted from Drive, kept here',
      if (chatOn && _privacy.closed(d.id)) 'Never sent to an AI',
    ];
    return ListTile(
      leading: KeyedSubtree(
        key: PaperPlace(d.id),
        child: SyncSign(app: _app, docId: d.id),
      ),
      title: Text(_store.title(d), overflow: TextOverflow.ellipsis),
      subtitle: details.isEmpty ? null : Text(details.join(' · '), overflow: TextOverflow.ellipsis),
      onTap: trashed ? null : () => openPaper(context, _app, d.id),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!trashed)
            IconButton(
              tooltip: _isFavourite(d) ? 'Remove from favourites' : 'Add to favourites',
              icon: Icon(_isFavourite(d) ? Icons.star : Icons.star_outline),
              onPressed: () => _store.setMeta(d.id, Meta.favourite, !_isFavourite(d)),
            ),
          GlassMenuButton<VoidCallback>(
            onSelected: (f) => f(),
            itemBuilder: (_) => [
              if (trashed) ...[
                PopupMenuItem(value: () => _trash.restore(d), child: const Text('Restore')),
                PopupMenuItem(value: () => _trash.delete(d), child: const Text('Delete now')),
              ] else ...[
                PopupMenuItem(value: () => _rename(d), child: const Text('Rename')),
                PopupMenuItem(value: () => _move(d), child: const Text('Move to folder')),
                PopupMenuItem(value: () => _tag(d), child: const Text('Tags')),
                if (chatOn)
                  tickedMenuItem(
                    ticked: _privacy.closed(d.id),
                    value: () => _togglePrivacy(d),
                    name: 'Never send to an AI',
                  ),
                PopupMenuItem(value: () => _trash.put(d), child: const Text('Delete')),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _rename(Doc d) async {
    final t = await editText(context, title: 'Rename', action: 'Save', initial: _store.title(d), multiline: false);
    if (t != null && t.isNotEmpty && t != _store.title(d)) _store.setMeta(d.id, Meta.title, t);
  }

  Future<void> _move(Doc d) async {
    final to = await chooseFolder(context, _store, title: 'Move “${_store.title(d)}” to', now: _folderOf(d));
    if (to != null && to.folder?.id != _folderOf(d)?.id) _store.folders.place(d.id, to.folder);
  }

  Future<void> _tag(Doc d) async {
    final t = await editText(
      context,
      title: 'Tags, separated by commas',
      action: 'Save',
      initial: _tagsOf(d).join(', '),
      multiline: false,
    );
    if (t == null) return;
    _store.setMeta(d.id, Meta.tags, [
      for (final tag in t.split(','))
        if (tag.trim().isNotEmpty) tag.trim(),
    ]);
  }
}
