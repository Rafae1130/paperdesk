import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:material_ui/material_ui.dart';

import 'glass.dart';
import 'spring.dart';
import 'springy.dart';

/// A menu of glass that grows out of its button. Used like a [PopupMenuButton], with the same entries.
class GlassMenuButton<T> extends StatelessWidget {
  const GlassMenuButton({
    super.key,
    this.tooltip,
    this.icon,
    this.onSelected,
    this.behind = Behind.app,
    required this.itemBuilder,
  });

  final String? tooltip;
  final Widget? icon;
  final void Function(T value)? onSelected;
  final Behind behind;
  final List<PopupMenuEntry<T>> Function(BuildContext context) itemBuilder;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox, overlay = Navigator.of(context).overlay!.context;
    final from = box.localToGlobal(Offset.zero, ancestor: overlay.findRenderObject()) & box.size;
    final value = await showGlassMenu<T>(context, from: from, items: itemBuilder(context), behind: behind);
    if (value != null) onSelected?.call(value);
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip ?? MaterialLocalizations.of(context).showMenuTooltip,
    icon: icon ?? const Icon(Icons.more_horiz),
    onPressed: () => _open(context),
  );
}

/// An entry that is on or off. Its tick stands at the end, so that the words begin where those of the other entries do, which
/// [CheckedPopupMenuItem] does not do.
PopupMenuItem<T> tickedMenuItem<T>({
  required bool ticked,
  required T value,
  bool enabled = true,
  required String name,
}) => PopupMenuItem(
  value: value,
  enabled: enabled,
  child: Semantics(
    checked: ticked,
    child: Row(
      children: [
        Expanded(child: Text(name)),
        if (ticked) const Padding(padding: EdgeInsets.only(left: 12), child: Icon(Icons.check, size: 20)),
      ],
    ),
  ),
);

/// Opens a menu beside [from], a place on the navigator. If the last one at this place is still closing, the new one goes on from there.
/// [waits]: until it is gone, for a choice that keeps the app so busy that the menu would stick on its way.
Future<T?> showGlassMenu<T>(
  BuildContext context, {
  required Rect from,
  required List<PopupMenuEntry<T>> items,
  Behind behind = Behind.app,
  bool waits = false,
}) async {
  final before = _GlassMenuRoute._last;
  final route = _GlassMenuRoute<T>(
    from: from,
    items: items,
    behind: behind,
    less: GlassScope.lessOf(context),
    themes: InheritedTheme.capture(from: context, to: Navigator.of(context).context),
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    before: before != null && before.closing && before.from.overlaps(from) ? before : null,
  );
  _GlassMenuRoute._last = route;
  final value = await Navigator.of(context).push(route);
  if (waits) await route._gone.future;
  return value;
}

class _GlassMenuRoute<T> extends PopupRoute<T> {
  _GlassMenuRoute({
    required this.from,
    required this.items,
    required this.behind,
    required this.less,
    required this.themes,
    required this.barrierLabel,
    this.before,
  });

  static _GlassMenuRoute<Object?>? _last;

  final Rect from;
  final List<PopupMenuEntry<T>> items;
  final Behind behind;
  final bool less;
  final CapturedThemes themes;
  final _GlassMenuRoute<Object?>? before;

  bool get closing => controller?.status == AnimationStatus.reverse;
  final _replaced = ValueNotifier(false);

  /// Nothing of it is to be seen any more.
  final _gone = Completer<void>();
  void _look() {
    if (closing && controller!.value < 0.03 && !_gone.isCompleted) _gone.complete();
  }

  @override
  final String barrierLabel;
  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  @override
  AnimationController createAnimationController() =>
      AnimationController.unbounded(vsync: navigator!)..addListener(_look);

  @override
  Simulation createSimulation({required bool forward}) {
    if (less) return _AtOnce(forward ? 1 : 0);
    final c = controller!;
    var at = c.value, speed = c.velocity;
    if (before case final b? when forward && b.closing) {
      (at, speed) = (b.controller!.value, b.controller!.velocity);
      b._replaced.value = true;
    }
    return Unhurried(GlassSprings.towards(GlassSprings.menu, at, forward ? 1 : 0, speed));
  }

  @override
  void dispose() {
    if (_last == this) _last = null;
    if (!_gone.isCompleted) _gone.complete();
    _replaced.dispose();
    super.dispose();
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final media = MediaQuery.of(context), size = media.size;
    final below = from.center.dy < size.height / 2, right = from.center.dx > size.width / 2;
    final corner = Alignment(right ? 1 : -1, below ? -1 : 1);
    return ValueListenableBuilder(
      valueListenable: _replaced,
      builder: (context, replaced, child) => Visibility(visible: !replaced, child: child!),
      child: themes.wrap(
        CustomSingleChildLayout(
          delegate: _BesideButton(from, media.padding, below: below, right: right),
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, entries) => Transform.scale(
              scale: math.max(0.02, 0.14 + 0.86 * animation.value),
              alignment: corner,
              child: Glass(
                surface: GlassLook.of(context).menu,
                behind: behind,
                opacity: (animation.value * 2.6).clamp(0, 1),
                child: entries!,
              ),
            ),
            // One picture that stays the same while the menu grows.
            child: RepaintBoundary(
              child: IntrinsicWidth(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 200),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(7),
                    child: Semantics(
                      role: SemanticsRole.menu,
                      explicitChildNodes: true,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [for (final i in items) i is PopupMenuDivider ? i : Springy(child: i)],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// There, or gone, without a way in between: for less movement.
class _AtOnce extends Simulation {
  _AtOnce(this.place);
  final double place;

  @override
  double x(double time) => place;
  @override
  double dx(double time) => 0;
  @override
  bool isDone(double time) => true;
}

class _BesideButton extends SingleChildLayoutDelegate {
  _BesideButton(this.from, this.covered, {required this.below, required this.right});
  final Rect from;
  final EdgeInsets covered;
  final bool below, right;
  static const _gap = 6.0, _edge = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final room = below ? constraints.maxHeight - from.bottom - _gap - covered.bottom : from.top - _gap - covered.top;
    return BoxConstraints(maxWidth: math.min(360, constraints.maxWidth - 2 * _edge), maxHeight: room - _edge);
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final x = right ? from.right - child.width : from.left;
    return Offset(
      x.clamp(_edge, math.max(_edge, size.width - _edge - child.width)),
      below ? from.bottom + _gap : from.top - _gap - child.height,
    );
  }

  @override
  bool shouldRelayout(_BesideButton old) => from != old.from || covered != old.covered;
}
