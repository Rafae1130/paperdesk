import 'package:flutter/widgets.dart';

/// For every text field: the cursor blinks. On an iPad Flutter would let it fade, for which all is drawn anew sixty times a second as long as
/// the field is in use, and a field that goes away in the same picture in which a fading ends leaves an error behind.
const cursorFades = false;

/// Makes all of the visible box around a text field part of that field. Flutter ends the typing at a tap beside the field (in a browser
/// also at one of a finger), and the rim of a box around it counts as beside: what was typed on was lost.
class FieldRim extends StatelessWidget {
  const FieldRim({super.key, required this.focus, required this.child});

  /// That of the field.
  final FocusNode focus;
  final Widget child;

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: focus.requestFocus,
      child: child,
    ),
  );
}
