import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The strip of the page above the keyboard. Without a height from Safari, allow for a tall keyboard and its bar.
class WritingView {
  const WritingView(this.top, this.height);
  final double top, height;

  Rect fit(Rect home, double origin, double available) {
    // At least one line with its buttons, a divider and the panel margins. The head can give way too.
    final least = math.min(82.0, available);
    final start = (top - origin).clamp(0.0, available - least);
    final high = math.min(home.height, (top + height - origin - start).clamp(least, available - start));
    return Rect.fromLTWH(home.left, start, home.width, high);
  }
}

/// Only the panel (or the chat on its own page) follows the field.
class WritingRoom extends InheritedWidget {
  const WritingRoom({super.key, required this.writing, required this.change, required super.child});
  final bool writing;
  final ValueChanged<WritingView?> change;

  static WritingRoom? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<WritingRoom>();

  @override
  bool updateShouldNotify(WritingRoom old) => writing != old.writing || change != old.change;
}

class WritingLayout extends StatefulWidget {
  const WritingLayout({super.key, required this.builder, required this.child, this.leaves = false});
  final Widget child;

  /// It is on its way out, and keeps the size that it has: laying it out anew would take the time of the first pictures of that way.
  final bool leaves;
  final Widget Function(BuildContext, Size, Rect Function(Rect), WritingRoom) builder;

  @override
  State<WritingLayout> createState() => _WritingLayoutState();
}

class _WritingLayoutState extends State<WritingLayout> {
  WritingView? _view;
  Timer? _back;

  /// A tap on the button that closes it takes the cursor out of the field first. So it waits a moment before it is large again.
  void _change(WritingView? view) {
    _back?.cancel();
    if (!mounted || _view == view) return;
    if (view == null) {
      _back = Timer(const Duration(milliseconds: 250), _large);
    } else {
      setState(() => _view = view);
    }
  }

  void _large() {
    if (mounted && !widget.leaves && _view != null) setState(() => _view = null);
  }

  @override
  void didUpdateWidget(WritingLayout old) {
    super.didUpdateWidget(old);
    // Away, or wanted after all. If the field still has the cursor, it says so again.
    if (old.leaves && !widget.leaves && !(_back?.isActive ?? false)) _view = null;
  }

  @override
  void dispose() {
    _back?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final size = room.biggest;
      Rect fit(Rect home) {
        final view = _view;
        if (view == null) return home;
        final box = context.findRenderObject()! as RenderBox;
        return view.fit(home, box.localToGlobal(Offset.zero).dy, size.height);
      }

      return widget.builder(
        context,
        size,
        fit,
        WritingRoom(writing: _view != null, change: _change, child: widget.child),
      );
    },
  );
}
