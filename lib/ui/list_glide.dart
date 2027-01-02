import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'glass/glass_scope.dart';

/// Glides on in the first picture after the finger has gone. The library's glide stands still in that one, as its clock only begins there.
class AtOnce extends ScrollPhysics {
  const AtOnce({super.parent});

  @override
  AtOnce applyTo(ScrollPhysics? ancestor) => AtOnce(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    final way = super.createBallisticSimulation(position, velocity);
    // While a picture is being made the clock runs already: the list became longer on the way, and the glide begins anew.
    final waits = SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle;
    return way != null && waits ? _Ahead(way) : way;
  }
}

/// [way], one picture ahead.
class _Ahead extends Simulation {
  _Ahead(this.way);
  final Simulation way;
  static const _by = 1 / 60;

  @override
  double x(double time) => way.x(time + _by);

  @override
  double dx(double time) => way.dx(time + _by);

  @override
  bool isDone(double time) => way.isDone(time + _by);
}

/// Lets a notch of the mouse wheel glide in the [list] that [child] shows, as it does over the pages. A touch pad moves the list itself.
class WheelGlide extends StatefulWidget {
  const WheelGlide({super.key, required this.list, required this.child});
  final ScrollController list;
  final Widget child;

  @override
  State<WheelGlide> createState() => _WheelGlideState();
}

class _WheelGlideState extends State<WheelGlide> {
  _Glide? _now;

  void _turned(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || e.kind != PointerDeviceKind.mouse || GlassScope.lessOf(context)) return;
    final at = widget.list.position;
    if (at is! ScrollPositionWithSingleContext) return;
    double within(double to) => to.clamp(at.minScrollExtent, at.maxScrollExtent).toDouble();
    if (within(at.pixels + e.scrollDelta.dy) == at.pixels) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      // Another notch on the way goes on from where the last one was to end.
      final from = switch (_now) {
        _Glide(over: false, :final goal) => goal,
        _ => at.pixels,
      };
      at.beginActivity(_now = _Glide(at, within(from + e.scrollDelta.dy)));
      e.respond(allowPlatformDefault: false);
    });
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      widget.child,
      // Above the list: the first to ask gets the notch, and the list itself would jump.
      Positioned.fill(
        child: Listener(behavior: HitTestBehavior.translucent, onPointerSignal: _turned),
      ),
    ],
  );
}

class _Glide extends BallisticScrollActivity {
  _Glide(ScrollPositionWithSingleContext list, this.goal)
    : super(list, _Ahead(_Nearing(list.pixels, goal)), list.context.vsync, false);
  final double goal;
  bool over = false;

  @override
  bool applyMoveTo(double value) {
    final list = delegate as ScrollPositionWithSingleContext;
    // As the user's own move, so that the chat does not go to its end while an answer comes.
    final by = list.pixels - value.clamp(list.minScrollExtent, list.maxScrollExtent);
    if (by != 0) list.applyUserOffset(by);
    return true;
  }

  /// The list got longer: no reason to go elsewhere.
  @override
  void applyNewDimensions() {}

  @override
  void dispose() {
    over = true;
    super.dispose();
  }
}

/// The way that the pages go after a notch: pdfrx' `PdfViewerScrollInteractionDelegateProviderPhysics`.
class _Nearing extends Simulation {
  _Nearing(this.from, this.goal);
  final double from, goal;

  double _left(double time) => (from - goal) * math.exp(-12 * time);

  @override
  double x(double time) => isDone(time) ? goal : goal + _left(time);

  @override
  double dx(double time) => -12 * _left(time);

  @override
  bool isDone(double time) => _left(time).abs() < 0.5;
}

/// What is in [child] scrolls once a finger has gone 10 points, as in the iPad's own apps. The library waits for 18.
class QuickTouch extends StatelessWidget {
  const QuickTouch({super.key, required this.child});
  final Widget child;
  static const way = 10.0;

  @override
  Widget build(BuildContext context) {
    final all = MediaQuery.of(context), usual = all.gestureSettings.touchSlop ?? kTouchSlop;
    return MediaQuery(
      data: all.copyWith(gestureSettings: DeviceGestureSettings(touchSlop: math.min(usual, way))),
      child: child,
    );
  }
}
