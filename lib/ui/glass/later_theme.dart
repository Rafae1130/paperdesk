import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// What lies out of sight under a paper takes another theme a little later: so the paper need not wait until the library has changed as
/// well. If it is seen again before that, it has it at once.
class LaterTheme extends StatefulWidget {
  const LaterTheme({super.key, required this.child});
  final Widget child;

  static const wait = Duration(seconds: 1);

  @override
  State<LaterTheme> createState() => _LaterThemeState();
}

class _LaterThemeState extends State<LaterTheme> {
  ThemeData? _has;
  late CapturedThemes _all;

  /// The same widget as long as nothing changes: everything in a new one would be built anew.
  late Widget _shown;
  Timer? _later;

  @override
  void didUpdateWidget(LaterTheme old) {
    super.didUpdateWidget(old);
    _shown = _all.wrap(widget.child);
  }

  @override
  void dispose() {
    _later?.cancel();
    super.dispose();
  }

  /// A theme is several things that are passed down, and one of them alone is enough to have everything built anew. So all are held.
  void _take(ThemeData t) {
    _has = t;
    _all = InheritedTheme.capture(from: context, to: null);
    _shown = _all.wrap(widget.child);
  }

  @override
  Widget build(BuildContext context) {
    final now = Theme.of(context);
    _later?.cancel();
    if (_has == null || TickerMode.valuesOf(context).enabled) {
      if (!identical(_has, now)) _take(now);
    } else if (!identical(_has, now)) {
      _later = Timer(LaterTheme.wait, () => setState(() => _take(Theme.of(this.context))));
    }
    return _shown;
  }
}
