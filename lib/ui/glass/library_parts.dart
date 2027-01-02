import 'package:flutter/rendering.dart' show BoxHitTestResult, RenderProxyBox;
import 'package:material_ui/material_ui.dart';

import 'glass.dart';

/// A panel of glass beside the papers.
class GlassSide extends StatelessWidget {
  const GlassSide({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Glass(
    margin: const EdgeInsets.fromLTRB(14, 6, 6, 14),
    surface: GlassLook.of(context).side,
    behind: Behind.ground,
    child: child,
  );
}

/// What the rows below it are.
class PlacesTitle extends StatelessWidget {
  const PlacesTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: GlassLook.of(context).side.soft),
    ),
  );
}

/// One paper of the list. Plain and without a shadow: there can be hundreds.
class PaperCard extends StatelessWidget {
  const PaperCard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Glass(
    margin: const EdgeInsets.fromLTRB(8, 5, 14, 5),
    surface: GlassLook.of(context).card,
    behind: Behind.ground,
    child: child,
  );
}

/// Takes no touches as long as [deaf] says so. Asked at each touch, so nothing need be built anew for it.
class DeafWhile extends SingleChildRenderObjectWidget {
  const DeafWhile(this.deaf, {super.key, super.child});
  final bool Function() deaf;

  @override
  RenderObject createRenderObject(BuildContext context) => _Deaf(deaf);
  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) =>
      (renderObject as _Deaf).deaf = deaf;
}

class _Deaf extends RenderProxyBox {
  _Deaf(this.deaf);
  bool Function() deaf;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      !deaf() && super.hitTest(result, position: position);
}
