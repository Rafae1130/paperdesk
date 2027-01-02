import 'package:material_ui/material_ui.dart';

import '../ui/field_rim.dart';

class AskField extends StatelessWidget {
  const AskField({
    super.key,
    required this.text,
    required this.focus,
    required this.most,
    required this.hint,
    required this.onSend,
  });

  final TextEditingController text;
  final FocusNode focus;

  /// So many lines are shown at most.
  final int most;
  final String hint;

  /// For the key Enter, where the field sees it itself.
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) => TextField(
    cursorOpacityAnimates: cursorFades,
    controller: text,
    focusNode: focus,
    minLines: 1,
    maxLines: most,
    textCapitalization: TextCapitalization.sentences,
    decoration: InputDecoration(
      hintText: hint,
      border: InputBorder.none,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(vertical: 11),
    ),
  );
}
