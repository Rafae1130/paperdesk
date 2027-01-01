import '../ui/field_rim.dart';

import 'package:material_ui/material_ui.dart';

class PasteField extends StatefulWidget {
  const PasteField({super.key, required this.onText});

  /// What stands in the field. True if it was taken: then the field is emptied.
  final bool Function(String text) onText;

  @override
  State<PasteField> createState() => _PasteFieldState();
}

class _PasteFieldState extends State<PasteField> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    cursorOpacityAnimates: cursorFades,
    controller: _field,
    decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'Paste the address here'),
    onChanged: (t) {
      if (widget.onText(t)) _field.clear();
    },
  );
}
