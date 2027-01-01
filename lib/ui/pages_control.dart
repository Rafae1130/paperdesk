import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show IconData, VoidCallback;

import '../core/annotation.dart';

/// Letters [from] to [to], the last one not included, of a page's text.
typedef Words = ({int page, int from, int to});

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
    _words = w;
    notifyListeners();
  }

  // For the chat.

  /// Goes to a passage and marks it for a few seconds.
  void Function(int page, List<Box> lines)? showPassage;

  /// Lets the user draw a box on a page; null if that was given up. [stopPicking] ends it.
  Future<({int page, Box box})?> Function()? pickArea;
  void Function()? stopPicking;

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
