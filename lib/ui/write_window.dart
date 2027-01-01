import 'field_rim.dart';

import 'package:material_ui/material_ui.dart';

/// Asks for words, in an installed app. Null when cancelled; nothing in it, or [delete], gives an empty text. The web version has a window
/// of its own: `web/write_window.dart`.
Future<String?> askForWords(
  BuildContext context, {
  required String title,
  required String action,
  required String initial,
  required bool multiline,
  required bool delete,
  required bool write,
}) => showDialog<String>(
  context: context,
  builder: (_) =>
      _TextDialog(title: title, action: action, initial: initial, multiline: multiline, delete: delete, write: write),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.action,
    required this.initial,
    required this.multiline,
    required this.delete,
    required this.write,
  });
  final String title, action, initial;
  final bool multiline, delete, write;
  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _field = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _field.text.trim());

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _field,
    // A tap beside it must not throw away what was typed. "Cancel" still does.
    builder: (context, child) => PopScope(canPop: _field.text.trim() == widget.initial.trim(), child: child!),
    child: _dialog(context),
  );

  Widget _dialog(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 380,
      child: TextField(
        cursorOpacityAnimates: cursorFades,
        controller: _field,
        autofocus: widget.write,
        minLines: widget.multiline ? 3 : 1,
        maxLines: widget.multiline ? 8 : 1,
        decoration: InputDecoration(
          border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(14))),
          hintText: widget.multiline ? 'Write here' : null,
        ),
        onSubmitted: widget.multiline ? null : (_) => _done(),
      ),
    ),
    actionsAlignment: widget.delete ? MainAxisAlignment.spaceBetween : null,
    actions: [
      if (widget.delete)
        TextButton(
          style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Delete'),
        ),
      Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _done, child: Text(widget.action)),
        ],
      ),
    ],
  );
}
