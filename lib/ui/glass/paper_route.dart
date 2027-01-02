import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'genie.dart';
import 'side_panel.dart' show placeOf;

/// Goes around the sign in front of a paper in the library: the paper goes in there when it is closed.
class PaperPlace extends GlobalKey {
  const PaperPlace(this.docId) : super.constructor();
  final String docId;

  @override
  bool operator ==(Object other) => other is PaperPlace && other.docId == docId;
  @override
  int get hashCode => docId.hashCode;
}

/// A paper over the library. It fades in, and is drawn into its row when it is closed.
class PaperRoute extends PageRouteBuilder<void> {
  PaperRoute({required this.docId, required Widget paper, required this.less})
    : super(
        transitionDuration: less ? Duration.zero : const Duration(milliseconds: 160),
        reverseTransitionDuration: less
            ? Duration.zero
            : kIsWeb
            ? const Duration(milliseconds: 130)
            : genieTime,
        pageBuilder: (_, _, _) => paper,
      );

  final String docId;
  final bool less;

  /// The one that [context] is in. Who asks the library's own way (`ModalRoute.of`) is built anew for every menu that opens or closes over
  /// the paper: that was the whole screen of it, and the menu waited.
  static PaperRoute? of(BuildContext context) => context.getInheritedWidgetOfExactType<_InPaper>()?.route;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      _InPaper(route: this, child: super.buildPage(context, animation, secondaryAnimation));

  /// In the web version: the pages leave the app and go into the place by themselves, once the library is there again. False if there are
  /// none yet.
  bool Function(Rect Function() to)? fly;

  /// On the screen; its middle if the paper's row is not to be seen.
  static Rect _goal(Size screen, String docId) {
    final all = Offset.zero & screen, row = placeOf(PaperPlace(docId));
    return row != null && all.deflate(8).contains(row.center)
        ? row
        : Rect.fromCenter(center: all.center, width: screen.width * 0.25, height: screen.height * 0.25);
  }

  @override
  bool didPop(void result) {
    final screen = MediaQuery.sizeOf(navigator!.context);
    if (!less && (fly?.call(() => _goal(screen, docId)) ?? false)) controller!.reverseDuration = Duration.zero;
    return super.didPop(result);
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> _, Widget child) =>
      kIsWeb ? FadeTransition(opacity: animation, child: child) : _IntoRow(animation, docId, child: child);
}

class _InPaper extends InheritedWidget {
  const _InPaper({required this.route, required super.child});
  final PaperRoute route;

  @override
  bool updateShouldNotify(_InPaper old) => route != old.route;
}

class _IntoRow extends StatefulWidget {
  const _IntoRow(this.animation, this.docId, {required this.child});
  final Animation<double> animation;
  final String docId;
  final Widget child;

  @override
  State<_IntoRow> createState() => _IntoRowState();
}

class _IntoRowState extends State<_IntoRow> {
  /// On its way the paper is one picture.
  final _picture = SnapshotController();
  Rect? _goal;

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_turned);
  }

  void _turned(AnimationStatus s) => _picture.allowSnapshotting = s == AnimationStatus.reverse;

  @override
  void dispose() {
    widget.animation.removeStatusListener(_turned);
    _picture.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.animation,
    builder: (context, paper) {
      final at = widget.animation.value, closes = widget.animation.status == AnimationStatus.reverse;
      final screen = MediaQuery.sizeOf(context);
      if (!closes) _goal = null;
      final to = closes ? _goal ??= PaperRoute._goal(screen, widget.docId) : Rect.zero;
      return Opacity(
        opacity: closes ? genieShown(1 - at) : at,
        child: Transform(
          transform: closes ? genie(Offset.zero & screen, to, 1 - at) : Matrix4.identity(),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            clipBehavior: closes ? Clip.antiAlias : Clip.none,
            child: paper,
          ),
        ),
      );
    },
    child: SnapshotWidget(controller: _picture, mode: SnapshotMode.permissive, child: widget.child),
  );
}
