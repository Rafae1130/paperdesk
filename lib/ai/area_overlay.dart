import 'dart:async';

import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:pdfrx/pdfrx.dart';

import '../core/annotation.dart';
import '../ui/page_map.dart';
import '../ui/pages_control.dart';

/// Over the pages of an installed app: lets the user draw a box around a figure. The web version has `ui/web/area_picker.dart`.
class AreaOverlay extends StatefulWidget {
  const AreaOverlay({super.key, required this.control, required this.viewer});
  final PagesControl control;
  final PdfViewerController viewer;

  @override
  State<AreaOverlay> createState() => _AreaOverlayState();
}

class _AreaOverlayState extends State<AreaOverlay> {
  Completer<({int page, Box box})?>? _wanted;
  Offset? _from, _to;

  @override
  void initState() {
    super.initState();
    widget.control
      ..pickArea = _pick
      ..stopPicking = _stop;
  }

  @override
  void dispose() {
    widget.control
      ..pickArea = null
      ..stopPicking = null;
    _wanted?.complete(null);
    super.dispose();
  }

  Future<({int page, Box box})?> _pick() {
    _wanted?.complete(null);
    final w = Completer<({int page, Box box})?>();
    setState(() => _wanted = w);
    return w.future;
  }

  void _stop() => _done(null);
  void _done(({int page, Box box})? got) {
    final w = _wanted;
    if (w == null) return;
    _wanted = null;
    _from = _to = null;
    if (mounted) setState(() {});
    w.complete(got);
  }

  /// On the page where it began; what lies beside that page is left out.
  ({int page, Box box})? _area(Offset a, Offset b) {
    final v = widget.viewer, box = context.findRenderObject()! as RenderBox;
    if (!v.isReady) return null;
    final from = v.globalToDocument(box.localToGlobal(a)), to = v.globalToDocument(box.localToGlobal(b));
    if (from == null || to == null) return null;
    final drawn = Rect.fromPoints(from, to);
    for (final (i, r) in v.layout.pageLayouts.indexed) {
      final on = drawn.intersect(r);
      if (!r.inflate(8).contains(from) || on.width <= 0 || on.height <= 0) continue;
      final map = PageMap(v.pages[i], r.size);
      return (page: i + 1, box: map.pageBox(on.shift(-r.topLeft)));
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (_wanted == null) return const SizedBox.shrink();
    final c = Theme.of(context).colorScheme.primary;
    return MouseRegion(
      cursor: SystemMouseCursors.precise,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => setState(() => _from = _to = e.localPosition),
        onPointerMove: (e) => setState(() => _to = e.localPosition),
        onPointerCancel: (_) => setState(() => _from = _to = null),
        onPointerUp: (e) {
          final from = _from;
          if (from == null) return;
          // A tap is not an area yet.
          if ((e.localPosition - from).distance < 12) return setState(() => _from = _to = null);
          _done(_area(from, e.localPosition));
        },
        child: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: c.withValues(alpha: 0.06))),
            if (_from case final a?)
              Positioned.fromRect(
                rect: Rect.fromPoints(a, _to!),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.withValues(alpha: 0.12),
                    border: Border.all(color: c, width: 2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
