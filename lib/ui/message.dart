import 'package:material_ui/material_ui.dart';

/// Messages at the bottom of the screen, for a few seconds.
extension Message on ScaffoldMessengerState {
  void say(String text) {
    if (_overPages case final show?) return show(text);
    final bar = showSnackBar(SnackBar(content: Text(text)));
    _now = (this, text);
    bar.closed.whenComplete(() {
      if (_now?.$2 == text) _now = null;
    });
  }
}

(ScaffoldMessengerState, String)? _now;
void Function(String text)? _overPages;

/// While the web version shows a paper, it shows the messages by itself, as a part of the web page: what the app draws over the pages makes
/// swipes wait for the app (see OptionsBar). One that is still there from before moves over.
set sayOverPages(void Function(String text)? show) {
  _overPages = show;
  if (_now case (final messenger, final text) when show != null) {
    messenger.clearSnackBars();
    show(text);
  }
}
