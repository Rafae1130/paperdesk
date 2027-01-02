import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Around a field that is not Flutter's but the browser's own.
class OwnField extends StatelessWidget {
  const OwnField({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// Takes the cursor from the text field that has it, so that nothing gives it back later. False if none has it.
bool leaveField() {
  final at = FocusManager.instance.primaryFocus;
  final on = at?.context;
  if (on == null) return false;
  if (on.findAncestorStateOfType<EditableTextState>() == null && on.findAncestorWidgetOfExactType<OwnField>() == null) {
    return false;
  }
  at!.unfocus();
  FocusManager.instance.applyFocusChangesIfNeeded(); // before Flutter remembers the field
  return true;
}

/// Before something opens over the app: when it closes, the field from before has the cursor again, and a tablet shows its keyboard. Not if
/// the user had put that away.
void leaveFieldWithoutKeyboard() {
  final tablet = defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android;
  final keyboard = WidgetsBinding.instance.platformDispatcher.implicitView?.viewInsets.bottom ?? 0;
  if (tablet && keyboard == 0) leaveField();
}

/// Every menu and every window of the app.
class KeyboardStaysAway extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => leaveFieldWithoutKeyboard();
}

/// On an iPad the web page loses the focus when the keyboard is put away. Flutter then remembers the field, gives it the cursor again at the
/// next tap anywhere, and the keyboard was back.
mixin LeavesField on WidgetsBinding {
  @protected
  bool get leaves => kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void handleAppLifecycleStateChanged(AppLifecycleState state) {
    if (leaves && state != AppLifecycleState.resumed) leaveField();
    super.handleAppLifecycleStateChanged(state);
  }

  @override
  void handleViewFocusChanged(ViewFocusEvent event) {
    if (leaves && event.state == ViewFocusState.unfocused) leaveField();
    super.handleViewFocusChanged(event);
  }
}
