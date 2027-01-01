import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:url_launcher/url_launcher.dart';

import 'paper.dart';
import 'quotes.dart';

/// Goes to a page, or to a passage on it, and shows it.
typedef GoTo = void Function(int page, [Place? place]);

/// What an AI has written: as text, whatever is in it. Nothing is loaded from it, and a link opens only after a question.
class AnswerView extends StatefulWidget {
  const AnswerView(this.text, {super.key, this.coming = false, this.paper, this.goTo, this.reference});
  final String text;
  final bool coming;

  /// To look up what the answer quotes; null if the paper is not open.
  final OpenPaper? paper;
  final GoTo? goTo;

  /// In a chat about a folder: what stands for a place. Otherwise it is one in [paper].
  final Widget Function(Ref)? reference;

  @override
  State<AnswerView> createState() => _AnswerViewState();
}

class _AnswerViewState extends State<AnswerView> {
  final _taps = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  void _forget() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  Future<void> _open(String address) async {
    final uri = Uri.tryParse(address);
    if (uri == null || !const {'http', 'https'}.contains(uri.scheme)) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Open this address?'),
        content: SizedBox(width: 380, child: SelectableText('$uri')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open')),
        ],
      ),
    );
    if (yes ?? false) launchUrl(uri, mode: LaunchMode.externalApplication).ignore();
  }

  static final _marked = RegExp(r'\*\*(.+?)\*\*|`([^`\n]+)`|(https?://[^\s<>"\)\]]+)');

  /// Bold, code and addresses. Everything else stays as it is written.
  List<InlineSpan> _inline(String text, ThemeData theme) {
    final out = <InlineSpan>[];
    var from = 0;
    for (final m in _marked.allMatches(text)) {
      if (m.start > from) out.add(TextSpan(text: text.substring(from, m.start)));
      if (m[1] case final bold?) {
        out.add(
          TextSpan(
            text: bold,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        );
      } else if (m[2] case final code?) {
        out.add(
          TextSpan(
            text: code,
            style: TextStyle(backgroundColor: theme.colorScheme.surfaceContainerHighest),
          ),
        );
      } else if (m[3] case final address?) {
        final tap = TapGestureRecognizer()..onTap = () => _open(address);
        _taps.add(tap);
        out.add(
          TextSpan(
            text: address,
            recognizer: tap,
            style: TextStyle(color: theme.colorScheme.primary, decoration: TextDecoration.underline),
          ),
        );
      }
      from = m.end;
    }
    if (from < text.length) out.add(TextSpan(text: text.substring(from)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    _forget();
    final theme = Theme.of(context), paragraphs = <Widget>[];
    var line = <InlineSpan>[];
    var head = '';
    void end() {
      if (line.isEmpty) return;
      final list = RegExp(r'^(\s*)([-*•]|\d+[.)])\s+').firstMatch(head), title = head.startsWith('#');
      final text = Text.rich(
        TextSpan(
          children: line,
          style: title ? const TextStyle(fontWeight: FontWeight.w600) : null,
        ),
        style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
      );
      paragraphs.add(
        Padding(
          padding: EdgeInsets.only(bottom: 6, left: list == null ? 0 : 4.0 + 6 * list[1]!.length.clamp(0, 6)),
          child: list == null
              ? text
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text(
                        list[2]!.length == 1 ? '•' : list[2]!,
                        style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
                      ),
                    ),
                    Expanded(child: text),
                  ],
                ),
        ),
      );
      line = [];
      head = '';
    }

    void add(String text) {
      var t = text;
      if (line.isEmpty) {
        head = t;
        t = t.replaceFirst(RegExp(r'^\s*([-*•]|\d+[.)])\s+'), '').replaceFirst(RegExp(r'^#+\s*'), '');
      }
      if (t.isNotEmpty) line.addAll(_inline(t, theme));
    }

    for (final part in splitAnswer(widget.text, coming: widget.coming)) {
      if (part is Ref) {
        line.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: widget.reference?.call(part) ?? _RefButton(part, paper: widget.paper, goTo: widget.goTo),
          ),
        );
        continue;
      }
      for (final (i, l) in (part as String).split('\n').indexed) {
        if (i > 0) end();
        if (l.trim().isNotEmpty || line.isNotEmpty) add(l);
      }
    }
    end();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: paragraphs);
  }
}

/// A page that the answer names. Paperdesk itself looks whether the passage is there.
class _RefButton extends StatefulWidget {
  const _RefButton(this.place, {required this.paper, required this.goTo});
  final Ref place;
  final OpenPaper? paper;
  final GoTo? goTo;

  @override
  State<_RefButton> createState() => _RefButtonState();
}

class _RefButtonState extends State<_RefButton> {
  Place? _found;
  bool _looked = false;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(_RefButton old) {
    super.didUpdateWidget(old);
    if (old.place.page == widget.place.page && old.place.quote == widget.place.quote && old.paper == widget.paper) {
      return;
    }
    _found = null;
    _looked = false;
    _look();
  }

  Future<void> _look() async {
    final r = widget.place, paper = widget.paper;
    if (paper == null || r.quote.isEmpty) return;
    final found = await paper.find(r.page, r.quote);
    if (!mounted || widget.place.quote != r.quote || widget.place.page != r.page) return;
    setState(() {
      _found = found;
      _looked = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.place, paper = widget.paper;
    final outside = paper != null && (r.page < 1 || r.page > paper.pages.length);
    final elsewhere = _found != null && _found!.page != r.page;
    final wrong = outside || _looked && _found == null;
    final to = _found?.page ?? r.page;
    final text = outside
        ? 'p. ${r.page}: there is no such page'
        : wrong
        ? 'p. ${r.page}: passage not found there'
        : elsewhere
        ? 'p. $to (not ${r.page})'
        : paper != null && r.quote.isNotEmpty && !_looked
        ? 'p. ${r.page}: looking it up …'
        : 'p. ${r.page}';
    return PlaceButton(
      text,
      label: 'Page $to',
      wrong: wrong,
      onTap: outside || widget.goTo == null ? null : () => widget.goTo!(to, _found),
    );
  }
}

/// A place in a paper, small enough to stand in the text.
class PlaceButton extends StatelessWidget {
  const PlaceButton(this.text, {super.key, required this.label, required this.wrong, this.onTap});

  /// [label] is for a screen reader.
  final String text, label;
  final bool wrong;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme, colour = wrong ? c.onErrorContainer : c.onSecondaryContainer;
    return Semantics(
      button: true,
      label: label,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
        child: Material(
          color: wrong ? c.errorContainer : c.secondaryContainer,
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (wrong) ...[Icon(Icons.warning_amber, size: 13, color: colour), const SizedBox(width: 3)],
                  Flexible(
                    child: Text(text, style: TextStyle(fontSize: 12, height: 1.4, color: colour)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
