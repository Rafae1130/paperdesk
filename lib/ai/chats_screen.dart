import 'package:material_ui/material_ui.dart' hide Ink;

import '../app_services.dart';
import '../core/store.dart';
import '../ui/field_rim.dart';
import '../ui/glass/chat_pane.dart';
import '../ui/glass/glass.dart';
import '../ui/glass/library_parts.dart';
import '../ui/glass/screen_route.dart';
import '../ui/glass/top_bar.dart';
import '../ui/mark_text.dart' show editText;
import '../ui/reader_screen.dart';
import 'chat.dart';
import 'chat_panel.dart';
import 'folder_chat.dart';

/// The chats of all papers.
class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key, required this.app});
  final AppServices app;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  String _words = '';
  Store get _store => widget.app.store;

  Future<void> _open(Chat c) async {
    if (c.doc.startsWith('folder:')) return openFolderChat(context, widget.app, c.doc.substring(7), chat: c.id);
    // Without the PDF, perhaps without internet, it can still be read.
    if (_store.doc(c.doc)?.isHere ?? false) return openPaper(context, widget.app, c.doc, chat: c.id);
    await Navigator.of(context).push(
      ScreenRoute<void>(
        builder: (_) => ChatReader(app: widget.app, doc: c.doc, chat: c.id),
      ),
    );
  }

  Future<void> _rename(Chat c) async {
    final t = await editText(context, title: 'Title of this chat', action: 'Save', initial: c.title, multiline: false);
    if (t != null && t.isNotEmpty && t != c.title) widget.app.chats.book.rename(c.doc, c.id, t);
  }

  Future<void> _delete(Chat c) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this chat?'),
        content: Text('"${c.title}" goes away on all your devices. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true) return;
    widget.app.chats
      ..stop(c.id)
      ..book.delete(c.doc, c.id);
  }

  @override
  Widget build(BuildContext context) => GlassScaffold(
    appBar: GlassTopBar(
      titleSpacing: 0,
      title: TextField(
        cursorOpacityAnimates: cursorFades,
        decoration: const InputDecoration(
          hintText: 'Search chats of papers and folders',
          prefixIcon: Icon(Icons.search),
          border: InputBorder.none,
        ),
        onChanged: (t) => setState(() => _words = t.trim()),
      ),
    ),
    body: ListenableBuilder(
      listenable: widget.app.chats,
      builder: (context, _) {
        String paper(Chat c) => c.doc.startsWith('folder:')
            ? 'Folder: ${_store.folders.tree[c.doc.substring(7)]?.path ?? _store.folders.tree.nameOf(c.doc.substring(7))}'
            : switch (_store.doc(c.doc)) {
                final d? => _store.title(d),
                null => '',
              };
        final all = widget.app.chats.book.all();
        final shown = [
          for (final c in all)
            if (_words.isEmpty || c.contains(_words) || paper(c).toLowerCase().contains(_words.toLowerCase())) c,
        ];
        if (shown.isEmpty) {
          return Center(child: Text(all.isEmpty ? 'No chats yet. Open a paper and choose "Ask".' : 'Nothing found'));
        }
        return ListView.builder(
          padding: const EdgeInsets.only(left: 6, top: 4, bottom: 24),
          itemCount: shown.length,
          itemBuilder: (_, i) {
            final c = shown[i];
            return PaperCard(
              child: ChatRow(
                c,
                paper: paper(c),
                ai: widget.app.chats.ai(c.by).name,
                onTap: () => _open(c),
                onRename: () => _rename(c),
                onDelete: () => _delete(c),
              ),
            );
          },
        );
      },
    ),
  );
}

/// A chat about a paper whose PDF is not on this device.
class ChatReader extends StatefulWidget {
  const ChatReader({super.key, required this.app, required this.doc, required this.chat});
  final AppServices app;
  final String doc, chat;

  @override
  State<ChatReader> createState() => _ChatReaderState();
}

class _ChatReaderState extends State<ChatReader> {
  late final _desk = ChatDesk(widget.app.chats, widget.doc)..chat = widget.chat;

  @override
  void dispose() {
    _desk.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GlassScaffold(
    appBar: GlassTopBar(
      titleSpacing: 0,
      title: Text(widget.app.store.title(widget.app.store.doc(widget.doc)!), overflow: TextOverflow.ellipsis),
      actions: [
        TextButton(
          onPressed: () => openPaper(context, widget.app, widget.doc, chat: _desk.chat),
          child: const Text('Open the paper to go on'),
        ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Glass(
          margin: const EdgeInsets.fromLTRB(14, 6, 14, 14),
          surface: GlassLook.of(context).chat,
          behind: Behind.ground,
          child: ChatPane(
            child: ChatPanel(desk: _desk, paper: null, onClose: () => Navigator.pop(context)),
          ),
        ),
      ),
    ),
  );
}
