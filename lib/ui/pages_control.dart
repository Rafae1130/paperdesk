import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Color, IconData, VoidCallback;

import '../core/annotation.dart';

/// Letters [from] to [to], the last one not included, of a page's text.
typedef Words = ({int page, int from, int to});

/// For a tick on a colour, so that it can be seen.
Color tickOn(int colour) =>
    Color(colour | 0xFF000000).computeLuminance() > 0.45 ? const Color(0xFF000000) : const Color(0xFFFFFFFF);

typedef BarAction = ({IconData icon, String label, VoidCallback onTap});

/// What the bar over the pages offers: for the tool, the selected mark or the selected words. The installed apps and the web version
/// draw it each in their own way.
class BarOptions {
  const BarOptions({
    this.colours = const [],
    this.colour,
    this.onColour,
    this.width,
    this.onWidth,
    this.actions = const [],
    this.hint,
    this.atTop = false,
    this.folded,
  });

  final List<int> colours;

  /// The one in use.
  final int? colour;
  final void Function(int colour)? onColour;

  /// Of the pen.
  final double? width;
  final void Function(double width)? onWidth;
  static const leastWidth = 0.5, mostWidth = 6.0, widthSteps = 11;

  final List<BarAction> actions;
  final String? hint;

  /// So that it does not cover the selected mark.
  final bool atTop;

  /// Whether it is put away, into the button of its tool; null for a bar that always shows.
  final bool? folded;
}

/// Between the reader's screen and the pages of the web version.
class PagesControl extends ChangeNotifier {
  /// Brings a page, or a place on it, into view.
  void Function(int page, [Box? place])? goTo;
  void Function()? takeKeyboard;
  void Function()? unselect;

  /// The words selected by hand.
  List<Words> get words => _words;
  List<Words> _words = const [];
  set words(List<Words> w) {
    if (listEquals(w, _words)) return;
    _left = w.isEmpty ? _words : const [];
    _since.reset();
    _words = w;
    notifyListeners();
  }

  /// Those that were selected until a moment ago: on a tablet a touch outside the pages ends the selection, also one on the button that
  /// wants to take it.
  List<Words> get wordsJustNow => _words.isEmpty && _since.elapsedMilliseconds < 1200 ? _left : _words;
  List<Words> _left = const [];
  final _since = Stopwatch()..start();

  void forgetWords() {
    words = const [];
    _left = const [];
  }

  // For the chat.

  /// Goes to a passage and marks it for a few seconds.
  void Function(int page, List<Box> lines)? showPassage;

  /// Something lies over all of the pages, so they take no touches.
  bool covered = false;

  /// How many pixels of the pages at the right are under a panel. They can be pushed out from under it by that much.
  double beside = 0;

  /// Pushes a place out from under that panel, if it is there.
  void Function(int page, Box place)? uncover;

  /// In an installed app: the words selected in its viewer.
  Future<List<({int page, String text, List<Box> lines})>> Function()? selection;

  /// In an installed app: the menu for selected words offers to ask about them.
  void Function()? onAsk;

  /// Shows or hides the timings.
  void Function()? timings;
}
