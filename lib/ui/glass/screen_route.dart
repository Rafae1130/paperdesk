import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import 'glass_scope.dart';
import 'spring.dart';

/// A window as large as the screen over the library: the chats, a folder's chat. It fades in and out, as a paper does. The usual way pushes
/// two whole screens aside, glass and all, and the library must be made ready at the same moment: on a tablet that stuck.
class ScreenRoute<T> extends PageRoute<T> {
  ScreenRoute({required this.builder});
  final WidgetBuilder builder;

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 170);

  @override
  Simulation createSimulation({required bool forward}) {
    final from = controller!.value, to = forward ? 1.0 : 0.0, less = GlassScope.lessOf(navigator!.context);
    return Unhurried(_Fade(from, to, less ? 0 : transitionDuration.inMilliseconds / 1000 * (to - from).abs()));
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      Semantics(scopesRoute: true, explicitChildNodes: true, child: builder(context));

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> _, Widget child) =>
      FadeTransition(
        opacity: animation,
        child: defaultTargetPlatform != TargetPlatform.iOS
            ? child
            : Stack(
                children: [
                  Positioned.fill(child: child),
                  // A swipe from the left edge goes back, as everywhere on an iPad.
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: 18,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      excludeFromSemantics: true,
                      onHorizontalDragEnd: (d) {
                        if (d.velocity.pixelsPerSecond.dx > 200 && isCurrent) navigator?.maybePop();
                      },
                    ),
                  ),
                ],
              ),
      );
}

class _Fade extends Simulation {
  _Fade(this.from, this.to, this.time);
  final double from, to, time;

  @override
  double x(double t) => t >= time ? to : from + (to - from) * Curves.easeOut.transform(t / time);
  @override
  double dx(double t) => t >= time ? 0 : (to - from) / time;
  @override
  bool isDone(double t) => t >= time;
}
