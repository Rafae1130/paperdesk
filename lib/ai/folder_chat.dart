import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../ui/glass/chat_pane.dart';
import '../ui/glass/glass_look.dart';
import '../ui/glass/screen_route.dart';
import '../ui/reader_screen.dart';
import 'chat_panel.dart';
import 'folder_paper.dart';
import 'voice_chat.dart';

/// A folder that is talked about, with its chats.
class FolderDesk {
  FolderDesk(AppServices app, this.folder) : paper = FolderPaper(app.store, folder) {
    desk = ChatDesk(app.chats, paper.doc);
  }
  final String folder;
  final FolderPaper paper;
  late final ChatDesk desk;

  void dispose() {
    // An answer that is coming goes on, with what it reads.
    paper
      ..changed = null
      ..openRef = null
      ..leave();
    desk.dispose();
    paper.reader.dispose();
  }
}

/// Keeps the folder that the user goes on talking about with the AI while its chat is closed.
class KeptFolder extends ChangeNotifier {
  KeptFolder(this._voice) {
    _voice.addListener(_look);
  }
  final VoiceChat _voice;
  FolderDesk? _kept;
  FolderDesk? get kept => _kept;

  /// For a chat that opens: this one, if it is about [folder].
  FolderDesk? _take(String folder) {
    if (_kept?.folder != folder) return null;
    final out = _kept;
    _kept = null;
    return out;
  }

  void _give(FolderDesk d) {
    _voice.on(d.desk) ? _kept = d : d.dispose();
    // The chat is being taken from the screen just now.
    scheduleMicrotask(notifyListeners);
  }

  void _look() {
    final d = _kept;
    if (d == null || _voice.on(d.desk)) return;
    _kept = null;
    d.dispose();
    notifyListeners();
  }

  @override
  void notifyListeners() => _over ? null : super.notifyListeners();
  bool _over = false;

  @override
  void dispose() {
    _over = true;
    _voice.removeListener(_look);
    _kept?.dispose();
    super.dispose();
  }
}

/// The chats about a folder, in the same panel as those about a paper. It stays below the reader when a place in a paper is opened.
class FolderChat extends StatefulWidget {
  const FolderChat({super.key, required this.app, required this.folder, required this.onClose, this.chat, this.keeper});
  final AppServices app;
  final String folder;

  /// Where it is kept while it is closed and the user still talks with the AI. Without one the talk ends then.
  final KeptFolder? keeper;

  /// One to begin with.
  final String? chat;
  final VoidCallback onClose;

  @override
  State<FolderChat> createState() => _FolderChatState();
}

class _FolderChatState extends State<FolderChat> {
  late final _about = widget.keeper?._take(widget.folder) ?? FolderDesk(widget.app, widget.folder);
  late final _paper = _about.paper;
  late final _desk = _about.desk;
  late final StreamSubscription<String> _changes;
  Timer? _soon;
  String _state = '';
  bool _shown = true;

  @override
  void initState() {
    super.initState();
    if (widget.chat case final c?) _desk.open(c);
    _paper
      ..changed = () {
        if (mounted) _desk.update(() {});
      }
      ..openRef = ((id, page, quote) => openPaper(context, widget.app, id, page: page, quote: quote))
      ..fetch = widget.app.open;
    _changes = widget.app.store.changes.listen((_) => _lookSoon());
    _look();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
    if (_shown) _lookSoon();
  }

  void _look() {
    _state = _paper.state;
    _paper.look();
  }

  /// Papers come and go, and may be closed to AIs. Not behind a paper: looking takes time that the pen needs.
  void _lookSoon() {
    if (!_shown) return;
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 1), () {
      if (_shown && !_paper.getting && _paper.state != _state) _look();
    });
  }

  @override
  void dispose() {
    _soon?.cancel();
    _changes.cancel();
    _paper.changed = null;
    final keeper = widget.keeper;
    keeper == null ? _about.dispose() : keeper._give(_about);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ChatPane(
    child: SafeArea(
      child: PrimaryScrollController.none(
        child: ChatPanel(desk: _desk, paper: _paper, onClose: widget.onClose),
      ),
    ),
  );
}

/// On a page of its own: from the list of all chats, and where there is no room beside the library.
Future<void> openFolderChat(BuildContext context, AppServices app, String folder, {String? chat}) =>
    Navigator.of(context).push(
      ScreenRoute<void>(
        builder: (context) => Scaffold(
          backgroundColor: GlassLook.of(context).chat.solid,
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760), // longer lines are hard to read
              child: FolderChat(app: app, folder: folder, chat: chat, onClose: () => Navigator.pop(context)),
            ),
          ),
        ),
      ),
    );
