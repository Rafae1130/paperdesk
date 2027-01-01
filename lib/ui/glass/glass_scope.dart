import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Whether the page moves, and which way. Blurring what is behind glass anew for every picture of a scroll costs the graphics chip a lot,
/// so glass is a plain surface for that time.
class PageMotion {
  /// The page moves, or a pen writes on it.
  final moving = ValueNotifier(false);

  /// Scrolled on: the tools make room for the page.
  final small = ValueNotifier(false);

  static const rest = Duration(milliseconds: 160);
  Timer? _rest;
  bool _held = false;
  double? _last;
  double _sum = 0;

  /// [top] is how far the page is scrolled now, in pixels of the screen.
  void scrolled(double top) {
    moved();
    final by = top - (_last ?? top); // the first time it is the page where reading goes on
    _last = top;
    _sum = by.sign == _sum.sign ? _sum + by : by;
    if (top < 30) {
      small.value = false;
    } else if (_sum > 26) {
      small.value = true;
    } else if (_sum < -40) {
      small.value = false;
    }
  }

  void moved() {
    moving.value = true;
    _rest?.cancel();
    if (!_held) _rest = Timer(rest, () => moving.value = false);
  }

  /// From when the pen comes down until [release].
  void hold() {
    _held = true;
    moved();
  }

  void release() {
    if (!_held) return;
    _held = false;
    moved();
  }

  void dispose() {
    _rest?.cancel();
    moving.dispose();
    small.dispose();
  }
}

/// For all glass below it: whether the page behind it moves.
class GlassScope extends InheritedWidget {
  const GlassScope({super.key, required this.motion, required super.child});
  final PageMotion motion;

  static ValueListenable<bool> movingOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassScope>()?.motion.moving ?? _still;
  static final _still = ValueNotifier(false);

  /// No blur, and movements only fade: by the app's own switch, or because the device is set so.
  static bool lessOf(BuildContext context) =>
      (context.dependOnInheritedWidgetOfExactType<LessGlass>()?.notifier?.value ?? false) ||
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  bool updateShouldNotify(GlassScope old) => motion != old.motion;
}

/// The switch "Less movement and glass", above the whole app.
class LessGlass extends InheritedNotifier<ValueNotifier<bool>> {
  const LessGlass({super.key, required ValueNotifier<bool> value, required super.child}) : super(notifier: value);

  static ValueNotifier<bool>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LessGlass>()?.notifier;
}

/// Glass over a list stays plain while that list scrolls.
class ScrollMotion extends StatefulWidget {
  const ScrollMotion({super.key, required this.child});
  final Widget child;

  @override
  State<ScrollMotion> createState() => _ScrollMotionState();
}

class _ScrollMotionState extends State<ScrollMotion> {
  final _motion = PageMotion();

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GlassScope(
    motion: _motion,
    child: NotificationListener<ScrollUpdateNotification>(
      onNotification: (_) {
        _motion.moved();
        return false;
      },
      child: widget.child,
    ),
  );
}
