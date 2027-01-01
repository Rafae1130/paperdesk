import 'package:material_ui/material_ui.dart' hide Ink;

import '../core/annotation.dart';
import '../core/store.dart';
import 'page_map.dart';
import 'reader_controller.dart';

// Notes and text over the page: the same in the installed apps and in the web version.

/// Asks for the words of a new note or text, and puts it at [at] on the page. [map] is the page as it is now: opening the keyboard can
/// resize the page while the dialog is up.
Future<void> writeMark(BuildContext context, ReaderController reader, PageMap map, Offset at) async {
  final note = reader.tool == Tool.note;
  final text = await editText(context, title: note ? 'Note' : 'Text', action: 'Add');
  if (text == null || text.isEmpty) return;
  final id = Store.newId();
  reader.add(
    note
        ? map.noteAt(at, id: id, text: text)
        : TextBox(
            id: id,
            page: map.page.pageNumber,
            color: reader.inkColour,
            text: text,
            fontSize: 12,
            box: map.boxFor(at, text, 12),
          ),
  );
}

/// Asks for other words for [a]; without any it goes away. Only notes and text have words of their own.
Future<void> rewriteMark(BuildContext context, ReaderController reader, PageMap map, Annotation a) async {
  final (title, old) = switch (a) {
    Note(:final text) => ('Note', text),
    TextBox(:final text) => ('Text', text),
    Highlight() || Ink() => (null, ''),
  };
  if (title == null) return;
  final text = await editText(context, title: title, action: 'Save', initial: old);
  if (text == null || text == old) return;
  if (text.isEmpty) return reader.remove([a]);
  reader.update(switch (a) {
    Note() => a.withText(text),
    TextBox() => a.withText(text, map.boxFor(map.viewRect(a.box).topLeft, text, a.fontSize)),
    Highlight() || Ink() => a,
  });
}

/// Null when cancelled.
Future<String?> editText(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  bool multiline = true,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextDialog(title: title, action: action, initial: initial, multiline: multiline),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.title, required this.action, required this.initial, required this.multiline});
  final String title, action, initial;
  final bool multiline;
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
        controller: _field,
        autofocus: true,
        minLines: 1,
        maxLines: widget.multiline ? 8 : 1,
        onSubmitted: widget.multiline ? null : (_) => _done(),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _done, child: Text(widget.action)),
    ],
  );
}
