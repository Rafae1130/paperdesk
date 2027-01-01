import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'app_services.dart';
import 'platform/already_open.dart';
import 'platform/wheel.dart';
import 'platform/platform.dart' show showGround;
import 'ui/glass/glass.dart';
import 'ui/glass/themes.dart';
import 'ui/library_screen.dart';

Future<void> main(List<String> args) async {
  AppBinding();
  await pdfrxFlutterInitialize();
  final options = Options(args);
  // For tests on this computer only; nobody should be able to send the app elsewhere with a link.
  if (kIsWeb && Uri.base.host == 'localhost') {
    options.driveServer = Uri.tryParse(Uri.base.queryParameters['drive'] ?? '');
    if (!(options.driveServer?.hasAuthority ?? false)) options.driveServer = null;
    options.openaiServer = Uri.tryParse(Uri.base.queryParameters['openai'] ?? '');
    if (!(options.openaiServer?.hasAuthority ?? false)) options.openaiServer = null;
    if (int.tryParse(Uri.base.queryParameters['idle'] ?? '') case final s?) options.pdfIdle = Duration(seconds: s);
  }
  final AppServices app;
  try {
    app = await AppServices.start(options);
  } on AlreadyOpen {
    return runApp(
      const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: Center(child: Text('Paperdesk is already open in another window.'))),
      ),
    );
  }
  runApp(PaperdeskApp(app: app, openAtStart: options.files));
}

class PaperdeskApp extends StatefulWidget {
  const PaperdeskApp({super.key, required this.app, this.openAtStart = const []});
  final AppServices app;
  final List<String> openAtStart;

  @override
  State<PaperdeskApp> createState() => _PaperdeskAppState();
}

class _PaperdeskAppState extends State<PaperdeskApp> {
  late final _life = AppLifecycleListener(
    onResume: widget.app.sync.now,
    onHide: () {
      widget.app.sync.now(); // a tablet soon stops an app that is not in front
      widget.app.pdfs.hidden();
    },
  );

  /// "Less movement and glass", for this device only.
  late final ValueNotifier<bool> _less = ValueNotifier(widget.app.store.kv('less_glass') == '1')
    ..addListener(() => widget.app.store.setKv('less_glass', _less.value ? '1' : '0'));

  /// For this device only as well: a tablet may be used in bed, and the PC in the sun.
  late final ValueNotifier<String> _theme = ValueNotifier(AppTheme.of(widget.app.store.kv('theme')).id)
    ..addListener(() {
      widget.app.store.setKv('theme', _theme.value);
      _showGround();
    });

  void _showGround() {
    final look = AppTheme.of(_theme.value).look();
    showGround(look.strip, dark: look.dark);
  }

  /// A hint that is shown ("Pen", where the mouse rests) takes the Escape key for itself as long as it is there, also while it fades, and
  /// the search or a window would only be closed by a second press. So the hint goes first, and then the key does what it is for.
  static KeyEventResult _closeHints(KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape || !Tooltip.dismissAllToolTips()) {
      return KeyEventResult.ignored;
    }
    final at = FocusManager.instance.primaryFocus;
    Timer.periodic(const Duration(milliseconds: 40), (t) {
      if (Tooltip.dismissAllToolTips() && t.tick < 10) return; // still fading
      t.cancel();
      if (FocusManager.instance.primaryFocus != at) return; // what it was for has been closed meanwhile
      for (final node in [?at, ...?at?.ancestors]) {
        if ((node.onKeyEvent?.call(node, e) ?? KeyEventResult.ignored) != KeyEventResult.ignored) return;
      }
    });
    return KeyEventResult.handled;
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_closeHints);
    _life; // starts listening
    _showGround();
  }

  @override
  void dispose() {
    _life.dispose();
    FocusManager.instance.removeEarlyKeyEventHandler(_closeHints);
    _less.dispose();
    _theme.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) => widget.app.sync.touched(),
    child: ListenableBuilder(
      listenable: Listenable.merge([_less, _theme]),
      builder: (context, home) => MaterialApp(
        title: 'Paperdesk',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.of(_theme.value).look(less: _less.value).theme,
        themeAnimationDuration: Duration.zero,
        builder: (context, screen) => LessGlass(
          value: _less,
          child: ThemeChoice(
            value: _theme,
            child: MediaQuery(
              // So Flutter's own windows and lists know it as well.
              data: MediaQuery.of(context)
                  .copyWith(disableAnimations: _less.value || MediaQuery.disableAnimationsOf(context)),
              child: screen!,
            ),
          ),
        ),
        home: home,
      ),
      child: LibraryScreen(app: widget.app, openAtStart: widget.openAtStart),
    ),
  );
}
