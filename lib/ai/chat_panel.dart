import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/store.dart';
import '../ui/glass/glass_look.dart';
import '../ui/glass/list_bar.dart';
import '../ui/glass/springy.dart';
import '../ui/glass/writing_room.dart';
import '../ui/field_rim.dart';
import '../ui/list_glide.dart';
import '../ui/mark_text.dart' show editText;
import '../ui/message.dart';
import '../ui/seen_column.dart';
import 'ai.dart';
import 'answer_view.dart';
import 'ask_field.dart';
import 'chat.dart';
import 'chats.dart';
import 'folder_paper.dart';
import 'folder_ref.dart';
import 'gpt.dart';
import 'gpt_sign_in.dart';
import 'paper.dart';
import 'part_choices.dart';
import 'quotes.dart';
import 'voice_bar.dart';

/// What the reader and the panel tell each other.
class ChatDesk extends ChangeNotifier {
  ChatDesk(this.chats, this.doc) {
    final saved = chats.draft(doc);
    if (saved != null) {
      try {
        final j = jsonDecode(saved) as Map;
        field.text = j['t'] as String;
        parts = [for (final p in j['parts'] as List) ?Part.fromJson(p)];
        whole = j['whole'] != false;
      } catch (_) {
        // Nothing worth keeping.
      }
    }
    chat = chats.lastOpen(doc) ?? Store.newId();
    field.addListener(_keepSoon);
    _life; // starts listening
  }

  /// An iPad may end an app that is not in front.
  late final _life = AppLifecycleListener(onHide: () => _keeper == null ? null : keep());

  final AiChats chats;
  final String doc;
  final field = TextEditingController();
  final focus = FocusNode();

  /// The chat on the screen; one that nothing was said in yet is not in the library.
  late String chat;
  List<Part> parts = [];

  /// The text of the paper goes along with the next question.
  bool whole = true;
  bool listing = false, signingIn = false;

  /// A question to bring into view.
  String? show;

  Chat? get now => chats.book.chat(doc, chat);

  Ai? _chosen;

  /// The AI for the next question: the one of this chat, if it can be used on this device.
  Ai get ai {
    final c = _chosen ?? chats.ai(now?.ai ?? chats.usual.id);
    return c.missing == null || _chosen != null ? c : chats.usual;
  }

  void update(void Function() change) {
    change();
    notifyListeners();
  }

  void choose(Ai a, String? model) {
    _chosen = a;
    if (now != null) chats.book.choose(doc, chat, a.id, model);
    chats.remember(a, model);
    notifyListeners();
  }

  void open(String id, {String? question}) => update(() {
    chat = id;
    _chosen = null;
    listing = false;
    show = question;
    chats.setOpen(doc, id);
  });

  void begin() => update(() {
    chat = Store.newId();
    _chosen = null;
    listing = false;
    chats.setOpen(doc, chat);
  });

  void add(List<Part> more) {
    update(() {
      listing = false;
      parts = [...parts, ...more];
    });
    _keepSoon();
  }

  void remove(Part p) {
    update(() => parts = [...parts]..remove(p));
    _keepSoon();
  }

  void takePaper(bool on) {
    update(() => whole = on);
    _keepSoon();
  }

  // The question that is being written is never lost.

  Timer? _keeper;
  void _keepSoon() {
    _keeper?.cancel();
    _keeper = Timer(const Duration(milliseconds: 400), keep);
  }

  void keep() {
    _keeper?.cancel();
    _keeper = null;
    chats.setDraft(
      doc,
      field.text.trim().isEmpty && parts.isEmpty && whole
          ? null
          : jsonEncode({
              't': field.text,
              'parts': [for (final p in parts) p.toJson()],
              'whole': whole,
            }),
    );
  }

  /// Sends a question, with the parts that were chosen for it. Throws if nothing may be sent.
  Future<void> ask(OpenPaper paper, String text, {bool spoken = false}) {
    final answer = chats.ask(
      paper,
      chat,
      text: text,
      parts: [for (final p in parts) p is Figure && paper.isWhole(p) ? Figure(p.page, p.box, whole: true) : p],
      whole: whole,
      by: ai,
      spoken: spoken,
    );
    // Saved in the chat now, so the field can be emptied.
    update(() {
      if (!spoken) field.clear();
      parts = [];
    });
    keep();
    return answer;
  }

  @override
  void dispose() {
    chats.voice.left(this);
    if (_keeper != null) keep();
    _life.dispose();
    field.dispose();
    focus.dispose();
    super.dispose();
  }
}

String _date(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms), now = DateTime.now();
  String two(int n) => '$n'.padLeft(2, '0');
  final time = '${two(t.hour)}:${two(t.minute)}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return 'Today $time';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${t.day} ${months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}, $time';
}

/// The chats about the open paper, beside it.
class ChatPanel extends StatefulWidget {
  const ChatPanel({
    super.key,
    required this.desk,
    required this.paper,
    required this.onClose,
    this.goTo,
    this.onWords,
    this.onFigure,
    this.marksWords = false,
    this.marksFigure = false,
    this.onKeep,
  });

  final ChatDesk desk;

  /// Null while it is not open: then the chats can only be read.
  final OpenPaper? paper;
  final VoidCallback onClose;
  final GoTo? goTo;

  /// Takes the words that are selected on the page, or lets the user mark some; [marksWords] while that goes on.
  final VoidCallback? onWords;

  /// Begins or ends marking an area on the page; [marksFigure] while that goes on.
  final VoidCallback? onFigure;
  final bool marksWords, marksFigure;

  /// Puts a text beside a place in the paper, as a note.
  final void Function(String text, int page, Place? place)? onKeep;

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  ChatDesk get _desk => widget.desk;
  AiChats get _chats => _desk.chats;
  FolderPaper? get _folder => widget.paper is FolderPaper ? widget.paper as FolderPaper : null;
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _turnKeys = <String, GlobalKey>{};
  late final Listenable _news = Listenable.merge([_chats, _desk, _chats.voice]);

  /// The part of an answer that is selected, by the answer's number.
  final _selected = <String, String>{};

  @override
  void initState() {
    super.initState();
    _news.addListener(_follow);
    WidgetsBinding.instance.addPostFrameCallback((_) => _toEnd());
    _getModels();
    _measure(null);
  }

  @override
  void didUpdateWidget(ChatPanel old) {
    super.didUpdateWidget(old);
    if (old.paper != widget.paper) _measure(old.paper);
  }

  /// What can be sent of the paper's text is said before anything is asked.
  void _measure(OpenPaper? old) {
    old?.sent.removeListener(_measured);
    final paper = widget.paper;
    if (paper == null || paper is FolderPaper) return;
    paper
      ..sent.addListener(_measured)
      ..measure().ignore();
  }

  void _measured() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.paper?.sent.removeListener(_measured);
    _news.removeListener(_follow);
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Keeps the end in view while an answer comes in, unless the reader has scrolled up.
  bool _atEnd = true;
  late String _shown = _desk.chat;
  bool _scrolled(Notification n) {
    if (n is UserScrollNotification && n.direction != ScrollDirection.idle) _atEnd = false;
    if (n is ScrollEndNotification) _atEnd = n.metrics.extentAfter < 60;
    // The chat gets longer also after it was opened: the panel is still on its way in, and quotations are being looked up.
    if (n is ScrollMetricsNotification && n.depth == 0 && _atEnd && n.metrics.extentAfter > 0) _toEnd();
    return false;
  }

  void _follow() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_desk.chat != _shown) {
        _shown = _desk.chat;
        _atEnd = true;
      }
      if (_desk.show case final q?) {
        _desk.show = null;
        if (_turnKeys[q]?.currentContext case final at?) {
          _atEnd = false;
          Scrollable.ensureVisible(at, duration: const Duration(milliseconds: 200)).then((_) {
            if (mounted && _scroll.hasClients) _atEnd = _scroll.position.extentAfter < 60;
          }).ignore();
          return;
        }
      }
      if (_atEnd) _toEnd();
    });
  }

  void _toEnd() {
    if (mounted && _scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  void _say(String text) => ScaffoldMessenger.of(context).say(text);

  /// What was meant to be sent when the sign-in was missing. It goes out by itself once that is there.
  VoidCallback? _then;

  void _signInFirst(VoidCallback then) {
    _then = then;
    _desk
      ..keep() // an iPad may throw the app out of its memory while the sign-in page is open
      ..update(() => _desk.signingIn = true);
  }

  /// Gets the list of models that can be chosen, if it is missing. Without a connection it comes the next time.
  void _getModels() {
    for (final g in _chats.ais.whereType<Gpt>()) {
      if (g.signedIn && g.outdated) g.look().then((_) => mounted ? setState(() {}) : null, onError: (Object _) {});
    }
  }

  void _signedIn() {
    _getModels();
    final then = _then;
    _then = null;
    _desk.update(() => _desk.signingIn = false);
    then?.call();
  }

  /// The button lies in the box of the field, but the keyboard goes away with it, so that the answer can be seen.
  void _pressed(VoidCallback what) {
    _desk.focus.unfocus();
    what();
  }

  Future<void> _send() async {
    final paper = widget.paper, d = _desk, text = d.field.text.trim();
    if (paper == null || text.isEmpty && d.parts.isEmpty || _chats.coming.containsKey(d.chat)) return;
    final ai = d.ai;
    if (!ai.signedIn) return _signInFirst(_send);
    try {
      final answer = d.ask(paper, text);
      _atEnd = true;
      _follow();
      await answer;
    } on AiProblem catch (e) {
      if (mounted) _say(e.message);
    }
  }

  void _voice(Ai ai, OpenPaper paper) {
    // The button must be pressed once more then: only a press opens the microphone.
    if (!ai.signedIn) return _signInFirst(() {});
    _atEnd = true;
    _chats.voice.start(_desk, paper);
  }

  void _retry(Question q, Ai ai) {
    final paper = widget.paper;
    if (paper == null) return;
    if (!ai.signedIn) return _signInFirst(() => _retry(q, ai));
    if (ai != _desk.ai) _desk.choose(ai, _chats.modelOf(ai));
    _chats.answer(paper, q, by: ai).ignore();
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
    _chats.stop(c.id);
    _chats.book.delete(c.doc, c.id);
    if (c.id == _desk.chat) {
      _desk
        ..begin()
        ..update(() => _desk.listing = true);
    }
  }

  Future<void> _rename(Chat c) async {
    final t = await editText(context, title: 'Title of this chat', action: 'Save', initial: c.title, multiline: false);
    if (t != null && t.isNotEmpty && t != c.title) _chats.book.rename(c.doc, c.id, t);
  }

  Future<void> _signOut(Gpt gpt) async {
    try {
      final sure = await gpt.access.signOut();
      _say(
        sure ? 'Signed out of ChatGPT. Your chats stay.' : 'Signed out here, but OpenAI did not confirm it. To be sure, disconnect Paperdesk in ChatGPT\'s settings.',
      );
    } on AiProblem catch (e) {
      _say('Not signed out: ${e.message}');
    }
    _desk.update(() {});
  }

  // What is shown

  @override
  Widget build(BuildContext context) {
    if (WritingRoom.of(context) != null) return _panel(context);
    // On a page of its own, without a side panel.
    return WritingLayout(
      builder: (_, size, fit, child) {
        final at = fit(Offset.zero & size);
        return Padding(
          padding: EdgeInsets.only(top: at.top, bottom: math.max(0, size.height - at.bottom)),
          child: child,
        );
      },
      child: Builder(builder: _panel),
    );
  }

  Widget _panel(BuildContext context) {
    final writing = WritingRoom.of(context)!.writing;
    // Built anew for another height only where that changes anything, and not with every step while the window is being resized.
    (double, Widget)? last;
    return DefaultTextEditingShortcuts(
      // Nearer than the reader's own shortcuts, so that the Delete key deletes letters here and not a mark.
      child: Material(
        type: MaterialType.transparency, // on the look's own ground
        child: LayoutBuilder(
          builder: (context, space) {
            if (writing && space.maxHeight < 440) {
              final head = space.maxHeight >= 120;
              final room = space.maxHeight - (head ? 58 : 1);
              return QuickTouch(child: _whole(room, 0, compact: true, head: head));
            }
            // The head, what is said about a folder, and always some lines of the talk.
            final about = _folder == null ? 0.0 : math.min(_why ? 240.0 : 62.0, space.maxHeight * 0.35);
            final room = (space.maxHeight - 58 - about - 64).clamp(0.0, 560.0);
            if (last case (final now, final shown) when now == room && _folder == null) return shown;
            final shown = QuickTouch(child: _whole(room, about));
            last = (room, shown);
            return shown;
          },
        ),
      ),
    );
  }

  /// [room]: how high the question and its buttons can be; [about]: what is said about a folder.
  Widget _whole(double room, double about, {bool compact = false, bool head = true}) => ListenableBuilder(
    listenable: _news,
    builder: (context, _) {
      final f = _folder, closed = f != null ? f.closed : _chats.privacy.why(_desk.doc), ai = _desk.ai;
      final signIn = ai is Gpt && closed == null && widget.paper != null && (_desk.signingIn && !ai.signedIn);
      return Column(
        children: [
          if (head) ...[_head(ai), const Divider(height: 1)],
          if (f != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: about),
              child: SingleChildScrollView(child: _about(f)),
            ),
          Expanded(
            child: _desk.listing
                ? _list()
                : signIn
                ? GptSignIn(gpt: ai, onDone: _signedIn)
                : _talk(closed),
          ),
          if (!_desk.listing && !signIn) ...[
            const Divider(height: 1),
            // In a low window the talk makes room for the question, and then the parts of the question scroll.
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: room),
              child: SingleChildScrollView(child: _foot(ai, closed, room, compact)),
            ),
          ],
        ],
      );
    },
  );

  bool _why = false;

  /// What a question about a folder goes to, and what is left out.
  Widget _about(FolderPaper f) {
    final theme = Theme.of(context), small = theme.textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 36,
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    container: true, // or it is lost among what scrolls
                    child: Text(
                      '${f.title}, ${f.total == 1 ? '1 paper' : '${f.total} papers'}',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                ),
                if (f.doing.isNotEmpty) ...[
                  Text(f.doing, style: small),
                  TextButton(
                    onPressed: () {
                      _chats.stop(_desk.chat);
                      f.leave();
                    },
                    child: const Text('Stop'),
                  ),
                ] else if (f.excluded.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _why = !_why),
                    child: Text('${f.excluded.length} left out'),
                  ),
              ],
            ),
          ),
          if (_why && f.excluded.isNotEmpty) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final why in f.excluded)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6, right: 8),
                        child: Text(why, style: small),
                      ),
                  ],
                ),
              ),
            ),
            if (f.missing.isNotEmpty && f.doing.isEmpty)
              TextButton.icon(
                onPressed: f.getMissing,
                icon: const Icon(Icons.download),
                label: Text(
                  f.missing.length == 1 ? 'Download the missing one' : 'Download the ${f.missing.length} missing',
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _head(Ai ai) => SizedBox(
    height: 56,
    child: Row(
      children: [
        const SizedBox(width: 12),
        DecoratedBox(
          decoration: BoxDecoration(color: _look.well, borderRadius: BorderRadius.circular(13)),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final a in _chats.ais)
                  if (a == ai)
                    _aiMenu(a)
                  else if (a.missing == null)
                    Tooltip(
                      message: 'Ask ${a.name}',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _desk.choose(a, _chats.modelOf(a)),
                        child: Springy(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                            child: Text(a.name, style: TextStyle(fontSize: 14.5, color: _look.ink)),
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),
        const Spacer(),
        IconButton(
          tooltip: _folder == null ? 'Chats of this paper' : 'Chats of this folder',
          isSelected: _desk.listing,
          onPressed: () => _desk.update(() => _desk.listing = !_desk.listing),
          icon: const Icon(Icons.schedule),
        ),
        IconButton(tooltip: 'New chat', onPressed: _desk.begin, icon: const Icon(Icons.add)),
        _chats.voice.on(_desk)
            ? IconButton(tooltip: 'Make the chat small', onPressed: widget.onClose, icon: const Icon(Icons.remove))
            : IconButton(tooltip: 'Close the chat', onPressed: widget.onClose, icon: const Icon(Icons.close)),
        const SizedBox(width: 4),
      ],
    ),
  );

  ChatLook get _look => GlassLook.of(context).chatLook;

  /// A button with a menu that stays within the chat. One of its own would open over the paper, as the chat is at the right edge.
  Widget _menu(
    String hint,
    List<PopupMenuEntry<VoidCallback>> Function() items, {
    Color? light,
    required Widget child,
  }) => Builder(
    // For a screen reader a button of its own. It would otherwise reach over all the words around it, and over the field of the browser.
    builder: (button) => Semantics(
      container: true,
      child: Tooltip(
        message: hint,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () async {
            final screen = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
            Rect place(BuildContext c) {
              final box = c.findRenderObject()! as RenderBox;
              return box.localToGlobal(Offset.zero, ancestor: screen) & box.size;
            }

            final chat = place(context).deflate(8), at = place(button);
            final chosen = await showMenu(
              context: context,
              position: RelativeRect.fromLTRB(
                chat.left,
                at.top,
                screen.size.width - chat.right,
                screen.size.height - at.bottom,
              ),
              constraints: BoxConstraints(minWidth: 112, maxWidth: math.min(chat.width, 300)),
              items: items(),
            );
            if (mounted) chosen?.call();
          },
          child: Springy(light: light, above: true, round: 10, child: child),
        ),
      ),
    ),
  );

  /// The AI in use, with its account.
  Widget _aiMenu(Ai ai) {
    return _menu(
      'Account',
      () => [
        for (final a in _chats.ais)
          if (a.missing case final why?) ...[
            PopupMenuItem(enabled: false, child: Text(why, style: Theme.of(context).textTheme.bodySmall)),
            const PopupMenuDivider(),
          ],
        for (final g in _chats.ais.whereType<Gpt>()) ...[
          if (g.signedIn) ...[
            PopupMenuItem(
              value: () => launchUrl(
                Uri.parse('https://chatgpt.com/settings/usage'),
                mode: LaunchMode.externalApplication,
              ).ignore(),
              child: const Text('Allowance at ChatGPT'),
            ),
            PopupMenuItem(value: () => _signOut(g), child: const Text('Sign out of ChatGPT')),
          ] else
            PopupMenuItem(
              value: () {
                _desk.choose(g, _chats.modelOf(g));
                _desk.update(() {
                  _desk.signingIn = true;
                  _desk.listing = false;
                });
              },
              child: const Text('Sign in to ChatGPT'),
            ),
        ],
      ],
      light: _look.onChosen.withValues(alpha: 0.45),
      child: Container(
        padding: const EdgeInsets.fromLTRB(13, 6, 5, 6),
        decoration: BoxDecoration(color: _look.chosen, borderRadius: BorderRadius.circular(10)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              ai.name,
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: _look.onChosen),
            ),
            Icon(Icons.arrow_drop_down, size: 20, color: _look.onChosen),
          ],
        ),
      ),
    );
  }

  /// Which model answers the next question, and how long it thinks about it.
  Widget _choices(Ai ai) {
    final model = _chats.modelNow(ai), strength = _chats.strengthOf(ai);
    Widget choice(String hint, String now, List<PopupMenuEntry<VoidCallback>> Function() items) => _menu(
      hint,
      items,
      child: Container(
        padding: const EdgeInsets.fromLTRB(11, 5, 4, 5),
        decoration: BoxDecoration(
          color: _look.field,
          border: Border.all(color: _look.fieldEdge),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                now,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: _look.ink),
              ),
            ),
            Icon(Icons.arrow_drop_down, size: 18, color: _look.soft),
          ],
        ),
      ),
    );
    PopupMenuEntry<VoidCallback> row(bool now, VoidCallback take, String name, [String? more]) => CheckedPopupMenuItem(
      checked: now,
      value: take,
      child: more == null
          ? Text(name)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name),
                Text(
                  more,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: _look.soft),
                ),
              ],
            ),
    );
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        if (model != null || ai is Gpt && ai.signedIn)
          choice(
            'Choose the model',
            model?.name ?? 'Model',
            () => [
              for (final m in ai.models) row(m.id == model?.id, () => _desk.choose(ai, m.id), m.name),
              if (ai is Gpt) ...[
                if (model != null) const PopupMenuDivider(),
                PopupMenuItem(
                  value: () => ai.look().then(
                    (_) => mounted ? setState(() {}) : null,
                    onError: (Object e) => mounted ? _say('$e') : null,
                  ),
                  child: const Text('Update the list of models'),
                ),
              ],
            ],
          ),
        if (model != null && model.strengths.isNotEmpty)
          choice(
            'Choose how long it thinks',
            'Strength: ${strengthNames[strength] ?? 'Default'}',
            () => [
              if (model.usual == null)
                row(
                  strength == null,
                  () => _chats.setStrength(ai, null),
                  'Default',
                  'What ${ai.name} itself sets for this model',
                ),
              for (final s in model.strengths)
                row(s == strength, () => _chats.setStrength(ai, s), strengthNames[s]!, switch (s) {
                  'low' => 'Quickest answers',
                  'medium' => 'For most questions',
                  'high' => 'Thinks longer, for hard questions',
                  'xhigh' => 'Can take minutes',
                  _ => 'Slowest, uses the most of your allowance',
                }),
            ],
          ),
      ],
    );
  }

  Widget _list() {
    final words = _search.text.trim();
    final chats = [
      for (final c in _chats.book.of(_desk.doc))
        if (words.isEmpty || c.contains(words)) c,
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            cursorOpacityAnimates: cursorFades,
            controller: _search,
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search),
              hintText: 'Search questions and answers',
              filled: true,
              fillColor: _look.field,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        Expanded(
          child: chats.isEmpty
              ? Center(child: Text(words.isEmpty ? 'No chats yet' : 'Nothing found'))
              : ListView(
                  children: [
                    for (final c in chats)
                      ChatRow(
                        c,
                        ai: _chats.ai(c.by).name,
                        selected: c.id == _desk.chat,
                        onTap: () => _desk.open(c.id),
                        onRename: () => _rename(c),
                        onDelete: () => _delete(c),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _talk(String? closed) {
    final chat = _desk.now, theme = Theme.of(context);
    if (chat == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            closed != null
                ? '$closed So nothing of it is sent, and it cannot be asked about here.'
                : widget.paper == null
                ? 'The paper is still on its way.'
                : _folder != null
                ? 'Ask across the papers in this folder and its subfolders. Nothing is sent before you ask.'
                : 'Ask about the paper. For a passage or a figure, choose "Words" or "Figure" below and mark it on the page. '
                      'Nothing is sent before you ask.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      );
    }
    final base = widget.paper?.base;
    var said = false;
    return NotificationListener(
      onNotification: _scrolled,
      child: ListBar(
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: SeenColumn(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final t in chat.turns.where((t) => !t.silent)) ...[
                if (!said && base != null && t.question?.base != null && t.question!.base != base)
                  () {
                    said = true;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        'The PDF has changed since this was asked. Pages may have moved; passages are looked up in the PDF as it is now.',
                        style: theme.textTheme.bodySmall,
                      ),
                    );
                  }(),
                RepaintBoundary(
                  key: _turnKeys[t.question?.id ?? t.answers.first.id] ??= GlobalKey(),
                  child: _turn(chat, t, last: t == chat.turns.last),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _turn(Chat chat, Turn t, {required bool last}) {
    final theme = Theme.of(context), c = theme.colorScheme, q = t.question, small = theme.textTheme.bodySmall;
    final coming = _chats.coming[chat.id];
    final mine = coming != null && coming.answer.follows == q?.id ? coming : null;
    final open = mine == null && q != null && t.answers.every((a) => a.state != AnswerState.done);
    final earlier = chat.turns.any((o) => o.question != null && o != t && q != null && o.at < q.at);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (q != null)
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(left: 32, bottom: 12),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(color: c.primaryContainer, borderRadius: _look.questionShape),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final p in q.parts) _PartView(p, onTap: () => _goToPart(p)),
                  if (q.text.isNotEmpty)
                    SelectableText(q.text, style: theme.textTheme.bodyMedium?.copyWith(color: c.onPrimaryContainer)),
                  const SizedBox(height: 4),
                  Text(
                    _folder != null
                        ? 'With the papers in this folder${!earlier
                              ? ''
                              : _folder!.untold(chat.turns)
                              ? ' and what may go of the chat so far'
                              : ' and the chat so far'}'
                        : 'With ${_along(q.paper, q.parts, earlier ? 'the chat so far' : null)}',
                    style: small?.copyWith(color: _look.questionSoft),
                  ),
                ],
              ),
            ),
          ),
        for (final a in t.answers) _answer(a, open: open && a == t.answers.last),
        if (mine != null) ...[
          if (mine.answer.text.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(mine.doing, style: small)),
                ],
              ),
            )
          else
            AnswerView(
              mine.answer.text,
              coming: true,
              paper: widget.paper,
              goTo: widget.goTo,
              reference: _references(mine.answer),
            ),
        ],
        if (open) _notAnswered(q, t.answers.lastOrNull),
      ],
    );
  }

  /// The ways to go on; [last] says itself how it ended.
  Widget _notAnswered(Question q, Answer? last) {
    final theme = Theme.of(context), ai = _desk.ai;
    final others = [
      for (final a in _chats.ais)
        if (a != ai && a.missing == null) a,
    ];
    final busy = _chats.coming.containsKey(q.chat);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (last == null) Text('Not answered yet. The question is kept.', style: theme.textTheme.bodySmall),
          if (widget.paper != null && !busy)
            Wrap(
              spacing: 8,
              children: [
                if (last?.problem?.trouble == Trouble.signIn && ai is Gpt && !ai.signedIn)
                  TextButton(onPressed: () => _signInFirst(() => _retry(q, ai)), child: const Text('Sign in')),
                TextButton(onPressed: () => _retry(q, ai), child: Text('Ask ${ai.name} again')),
                for (final a in others) TextButton(onPressed: () => _retry(q, a), child: Text('Ask ${a.name} instead')),
              ],
            ),
        ],
      ),
    );
  }

  String? Function(int)? _titleIn(Answer a) => switch (_folder) {
    final f? => (n) => switch (f.entry(a.sources['$n'])) {
      final d? => f.store.title(d),
      null => null,
    },
    null => null,
  };

  Widget Function(Ref)? _references(Answer a) =>
      _folder == null ? null : (r) => FolderRef(r, folder: _folder!, sources: a.sources);

  /// [open]: the last attempt at a question that still has no whole answer.
  Widget _answer(Answer a, {required bool open}) {
    final theme = Theme.of(context),
        small = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final ai = _chats.ai(a.by);
    final model = ai.models.where((m) => m.id == a.model).firstOrNull?.name ?? a.model;
    final until = a.problem?.until;
    final ended = switch (a.state) {
      AnswerState.stopped => a.text.isEmpty ? 'Stopped before an answer came.' : 'Stopped.',
      AnswerState.broken => [
        a.problem?.message ?? 'This answer broke off.',
        if (until != null && until.isAfter(DateTime.now()))
          'It is back ${_date(until.millisecondsSinceEpoch).replaceFirst('Today', 'today at')}.',
      ].join(' '),
      _ => null,
    };
    final end = ended == null
        ? null
        : Text(ended, style: open && a.state == AnswerState.broken ? TextStyle(color: theme.colorScheme.error) : small);
    final who = Text(
      [ai.name, ?model, ?strengthNames[a.strength], _date(a.at)].join(' · '),
      overflow: TextOverflow.ellipsis,
      style: small,
    );
    if (a.text.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [?end, who]),
      );
    }
    final chosen = _selected[a.id];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionArea(
            onSelectionChanged: (s) {
              final text = s?.plainText.trim() ?? '';
              if (text == (_selected[a.id] ?? '')) return;
              setState(() => text.isEmpty ? _selected.remove(a.id) : _selected[a.id] = text);
            },
            child: AnswerView(a.text, paper: widget.paper, goTo: widget.goTo, reference: _references(a)),
          ),
          ?end,
          const SizedBox(height: 4),
          who,
          Wrap(
            children: [
              if (widget.onKeep != null)
                _small(
                  Icons.sticky_note_2_outlined,
                  chosen == null ? 'Keep as note' : 'Keep selection',
                  () => _keep(a, chosen),
                ),
              _small(Icons.copy, 'Copy', () async {
                try {
                  await Clipboard.setData(ClipboardData(text: chosen ?? plainAnswer(a.text, title: _titleIn(a))));
                  _say('Copied');
                } catch (_) {
                  _say('Not copied: this browser does not allow it.');
                }
              }),
            ],
          ),
        ],
      ),
    );
  }

  /// The keyboard stays where it is.
  Widget _small(IconData icon, String text, VoidCallback onPressed) => ExcludeFocus(
    child: TextButton.icon(
      style: TextButton.styleFrom(
        foregroundColor: _look.link,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        visualDensity: VisualDensity.compact,
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 17),
      label: Text(text),
    ),
  );

  /// Beside the first place that the answer names, or that was asked about; otherwise on the page that is being read.
  Future<void> _keep(Answer a, String? part) async {
    final paper = widget.paper;
    if (paper == null) return;
    final asked = _desk.now?.turns.where((t) => t.question?.id == a.follows).firstOrNull?.question?.parts.firstOrNull;
    Place? place;
    var page = paper.page;
    final refs = splitAnswer(a.text).whereType<Ref>().where((r) => r.page >= 1 && r.page <= paper.pages.length);
    if (asked != null) {
      page = asked.page;
      place = (
        page: page,
        lines: switch (asked) {
          Passage(:final lines) => lines,
          Figure(:final box) => [box],
        },
      );
    } else if (refs.firstOrNull case final r?) {
      place = r.quote.isEmpty ? null : await paper.find(r.page, r.quote);
      page = place?.page ?? r.page;
    }
    if (!mounted) return;
    widget.onKeep!('${part ?? plainAnswer(a.text)}\n(${_chats.ai(a.by).name})', page, place);
    _say('Kept as a note on page $page');
  }

  void _goToPart(Part p) => widget.goTo?.call(p.page, (
    page: p.page,
    lines: switch (p) {
      Passage(:final lines) => lines,
      Figure(:final box) => [box],
    },
  ));

  String _subject(List<Part> parts) => switch (parts) {
    _ when _folder != null => 'this folder',
    [] => 'this paper',
    [Passage()] => 'this passage',
    [final Figure f] => widget.paper?.isWhole(f) ?? f.whole ? 'this page' : 'this figure',
    _ => 'these parts',
  };

  /// What was asked before goes along, and the pictures of the last questions.
  String? _earlier(Chat? c) {
    final turns = c?.turns ?? const <Turn>[];
    if (turns.every((t) => t.question == null)) return null;
    return AiChats.picturedAgain(turns, widget.paper?.base).isEmpty ? 'this chat' : 'this chat and its pictures';
  }

  /// "the paper's text, 1 picture, this chat". Short, in one line: a second one would push up the buttons above it, under the finger
  /// that is about to press them.
  String _along(bool paper, List<Part> parts, [String? earlier]) {
    final pictures = parts.whereType<Figure>().length, passages = parts.length - pictures;
    final all = [
      if (paper)
        switch (widget.paper?.sent.value) {
          null || TextSent.all => 'the paper\'s text',
          TextSent.some => 'as much of its text as fits',
          TextSent.none => 'no text, as it is a scan',
        },
      if (pictures > 0) pictures == 1 ? '1 picture' : '$pictures pictures',
      if (passages > 0) passages == 1 ? '1 passage' : '$passages passages',
      ?earlier,
    ];
    return all.isEmpty ? 'only the question' : all.join(', ');
  }

  /// [room]: how high it can be.
  Widget _foot(Ai ai, String? closed, double room, bool compact) {
    final d = _desk, theme = Theme.of(context), paper = widget.paper, coming = _chats.coming[d.chat];
    final why = closed != null ? '$closed Nothing of it is sent.' : ai.missing;
    if (why != null) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Expanded(child: Text(why, style: theme.textTheme.bodySmall)),
            if (coming != null) SendButton('Stop the answer', Icons.stop_rounded, () => _chats.stop(d.chat)),
          ],
        ),
      );
    }
    if (paper == null) return const SizedBox(height: 8);
    if (_chats.voice.on(d)) return VoiceBar(voice: _chats.voice, onSmall: widget.onClose);
    final untold = _folder?.untold(d.now?.turns ?? const []) ?? false;
    // What is left beside a question of one line and all the buttons.
    final spare = room - 210;
    final parts = d.parts.isEmpty || compact && room < 170 ? 0.0 : (spare * 0.6).clamp(44.0, 130.0);
    // One line takes 46, its rim 8 and the outer padding at least 8. Further lines scroll inside the field.
    final most = compact ? 1 + ((room - parts - 62) ~/ 24).clamp(0, 5) : ((spare - parts) ~/ 22 + 1).clamp(2, 6);
    final inset = compact ? ((room - parts - 54 - (most - 1) * 24) / 2).clamp(0.0, 10.0) : 10.0;
    return SafeArea(
      top: false,
      left: false,
      bottom: !compact,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: inset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (d.parts.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: parts),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final p in d.parts)
                        _PartView(
                          p,
                          key: ObjectKey(p),
                          paper: paper,
                          onTap: () => _goToPart(p),
                          onRemove: () => d.remove(p),
                        ),
                    ],
                  ),
                ),
              ),
            FieldRim(
              focus: d.focus,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _look.field,
                  border: Border.all(color: _look.fieldEdge),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(15, 4, 4, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: CallbackShortcuts(
                          bindings: {
                            const SingleActivator(LogicalKeyboardKey.enter): () {
                              // While a word is still being put together (Chinese, Japanese), Enter belongs to that.
                              if (!d.field.value.composing.isValid || d.field.value.composing.isCollapsed) _send();
                            },
                          },
                          child: AskField(
                            text: d.field,
                            focus: d.focus,
                            most: most,
                            hint: 'Ask about ${_subject(d.parts)}',
                            onSend: _send,
                          ),
                        ),
                      ),
                      if (coming == null && _chats.voice.offered) ...[
                        const SizedBox(width: 6),
                        SizedBox.square(
                          dimension: 40,
                          child: IconButton(
                            tooltip: 'Talk instead of writing',
                            padding: EdgeInsets.zero,
                            onPressed: () => _pressed(() => _voice(ai, paper)),
                            icon: const Icon(Icons.mic_none_rounded),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      if (coming != null)
                        SendButton('Stop the answer', Icons.stop_rounded, () => _pressed(() => _chats.stop(d.chat)))
                      else
                        SendButton('Send the question', Icons.arrow_upward_rounded, () => _pressed(_send)),
                    ],
                  ),
                ),
              ),
            ),
            if (!compact) ...[
              const SizedBox(height: 8),
              _choices(ai),
              const SizedBox(height: 8),
              if (_folder == null)
                PartChoices(
                  paper: paper,
                  whole: d.whole,
                  parts: d.parts,
                  sent: paper.sent.value,
                  onWhole: d.takePaper,
                  onAdd: (p) => d.add([p]),
                  onRemove: d.remove,
                  onWords: widget.onWords,
                  onFigure: widget.onFigure,
                  marksWords: widget.marksWords,
                  marksFigure: widget.marksFigure,
                ),
              const SizedBox(height: 7),
              // Beside the signs in the corners, which say that the window can be made larger.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  _folder != null
                      ? 'To ${ai.name} goes the text of the papers, without those left out.'
                            '${untold ? ' Some earlier answers do not go along: a paper was closed or deleted since, or two devices asked at once.' : ''}'
                      : 'Sent to ${ai.name}: ${_along(d.whole, d.parts, _earlier(d.now))}',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// At the end of the field, and below the circle of a talk. Pale without [onTap].
class SendButton extends StatelessWidget {
  const SendButton(this.hint, this.icon, this.onTap, {super.key});
  final String hint;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context).chatLook;
    const shape = BorderRadius.all(Radius.circular(15));
    return Tooltip(
      message: hint,
      child: Semantics(
        button: true,
        enabled: onTap != null,
        // On a surface of its own: on the panel's, the dark field would lie over it.
        child: Springy(
          child: Material(
            type: MaterialType.transparency,
            child: Ink(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                borderRadius: shape,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    for (final c in [look.accentTop, look.accent]) c.withValues(alpha: onTap == null ? 0.35 : 1),
                  ],
                ),
              ),
              child: InkWell(
                onTap: onTap,
                borderRadius: shape,
                splashFactory: NoSplash.splashFactory,
                child: Icon(icon, size: 22, color: look.onAccent.withValues(alpha: onTap == null ? 0.6 : 1)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A passage or a figure that a question is about. With [onRemove] it belongs to the question that is being written.
class _PartView extends StatelessWidget {
  const _PartView(this.part, {super.key, this.paper, required this.onTap, this.onRemove});
  final Part part;

  /// For a small picture of a figure.
  final OpenPaper? paper;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context).chatLook;
    final theme = Theme.of(context), p = part, writing = onRemove != null;
    final colour = writing ? look.onQuote : look.questionSoft;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(writing ? 9 : 0),
          child: Container(
            padding: EdgeInsets.fromLTRB(10, writing ? 7 : 1, 4, writing ? 7 : 1),
            decoration: BoxDecoration(
              color: writing ? look.quote : null,
              border: Border(left: BorderSide(color: look.stripe, width: 3)),
            ),
            child: Row(
              mainAxisSize: writing ? MainAxisSize.max : MainAxisSize.min,
              children: [
                if (p is Figure && paper != null) ...[PartPicture(paper!, p), const SizedBox(width: 10)],
                Flexible(
                  fit: writing ? FlexFit.tight : FlexFit.loose,
                  child: Text(
                    switch (p) {
                      Passage(:final text) => '"$text"',
                      final Figure f => paper?.isWhole(f) ?? f.whole ? 'The whole page' : 'Marked figure',
                    },
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: colour),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'p. ${p.page}',
                  style: theme.textTheme.labelSmall?.copyWith(color: colour, fontWeight: FontWeight.w700),
                ),
                if (writing)
                  IconButton(
                    tooltip: 'Take away',
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    onPressed: onRemove,
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One chat in a list.
class ChatRow extends StatelessWidget {
  const ChatRow(
    this.chat, {
    super.key,
    required this.ai,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
    this.paper,
    this.selected = false,
  });
  final Chat chat;
  final String ai;

  /// Its title, where the list has chats of several.
  final String? paper;
  final bool selected;
  final VoidCallback onTap, onRename, onDelete;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    selected: selected,
    title: Text(chat.title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text([?paper, _date(chat.at), ai].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
    onTap: onTap,
    trailing: PopupMenuButton<VoidCallback>(
      tooltip: 'More',
      onSelected: (f) => f(),
      itemBuilder: (_) => [
        PopupMenuItem(value: onRename, child: const Text('Change the title')),
        PopupMenuItem(value: onDelete, child: const Text('Delete')),
      ],
    ),
  );
}
