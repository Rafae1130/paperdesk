import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_services.dart';
import '../core/store.dart' show DocState;
import '../drive/web_auth.dart';
import '../sync_schedule.dart';
import 'glass/glass.dart';
import 'glass/glass_menu.dart';
import 'glass/themes.dart';
import 'message.dart';
import 'near_devices.dart';
import 'problems.dart';

/// Whether edits have reached the cloud, for one paper or for the whole library without [docId], and a button to sync now.
class SyncBadge extends StatelessWidget {
  const SyncBadge({super.key, required this.app, this.docId, this.button = true});
  final AppServices app;
  final String? docId;

  /// Without it, "Sync now" and the devices nearby are only in the menu.
  final bool button;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (button) NearDevicesButton(app: app),
      if (button) _SyncButton(app: app),
      ValueListenableBuilder(
        valueListenable: app.sync.state,
        // Drawn anew only when it says something else, not at every stroke.
        builder: (context, state, _) => Watch(
          changes: app.store.changes,
          read: () => _status(state),
          builder: (context, status) => _button(context, state, status.$1, status.$2),
        ),
      ),
    ],
  );

  (IconData, String) _status(SyncState state) {
    final docs = docId == null ? app.store.allDocs() : [?app.store.doc(docId!)];
    final waiting = docs.where((d) => d.pending).length + (docId == null && app.store.folders.pending ? 1 : 0);
    return switch (state) {
      SyncState.off => (Icons.cloud_off_outlined, 'Only on this device. Connect Google Drive'),
      SyncState.signedOut => (Icons.no_accounts_outlined, 'Not syncing. Sign in to Google again'),
      _ when docId != null && docs.any((d) => d.state == DocState.gone) => (
        Icons.cloud_off_outlined,
        'Deleted from Google Drive; kept on this device',
      ),
      SyncState.offline => (Icons.cloud_off_outlined, 'Offline: ${app.sync.problem}. $waiting waiting'),
      SyncState.problem => (Icons.error_outline, 'Sync problem: ${app.sync.problem}'),
      _ when waiting > 0 => (Icons.cloud_upload_outlined, 'Sending changes'),
      _ => (Icons.cloud_done_outlined, 'Synced'),
    };
  }

  Widget _button(BuildContext context, SyncState state, IconData icon, String text) {
    // Over a paper in a narrow window there is no room for the button with the themes.
    final off = state == SyncState.off || state == SyncState.signedOut;
    final theme = docId != null && MediaQuery.sizeOf(context).width < ThemeButton.room;
    if (off && !theme) {
      return IconButton(tooltip: text, icon: Icon(icon), onPressed: () => connectDrive(context, app));
    }
    return GlassMenuButton<VoidCallback>(
      behind: docId == null ? Behind.app : Behind.pages,
      tooltip: text,
      icon: Icon(icon),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        PopupMenuItem(enabled: false, child: Text(text)),
        if (app.sync.last case final t?)
          PopupMenuItem(enabled: false, child: Text('Last synced at ${TimeOfDay.fromDateTime(t).format(context)}')),
        const PopupMenuDivider(),
        if (!off) PopupMenuItem(value: () => app.sync.atOnce().ignore(), child: const Text('Sync now')),
        if (!off && !button)
          PopupMenuItem(value: () => showNearDevices(context, app), child: const Text('Devices on this network')),
        if (theme)
          PopupMenuItem(
            value: () => chooseTheme(context, behind: Behind.pages),
            child: const Text('Theme'),
          ),
        PopupMenuItem(
          value: () => connectDrive(context, app),
          child: Text(state == SyncState.off ? 'Connect Google Drive' : 'Sign in to Google again'),
        ),
        PopupMenuItem(value: () => showProblems(context), child: const Text('Problems on this device')),
      ],
    );
  }
}

/// Shows something the library knows, and draws it anew only when that has changed.
class Watch<T> extends StatefulWidget {
  const Watch({super.key, required this.changes, required this.read, required this.builder});
  final Stream<Object?> changes;
  final T Function() read;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<Watch<T>> createState() => _WatchState<T>();
}

class _WatchState<T> extends State<Watch<T>> {
  late final StreamSubscription<Object?> _changes;
  late T _value = widget.read();

  /// Behind a paper the library need not follow every stroke. It reads anew when it comes back.
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    _changes = widget.changes.listen((_) {
      if (!mounted || _hidden) return;
      final now = widget.read();
      if (now != _value) setState(() => _value = now);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hidden = !TickerMode.valuesOf(context).enabled;
    if (!_hidden) _value = widget.read();
  }

  @override
  void didUpdateWidget(Watch<T> old) {
    super.didUpdateWidget(old);
    if (!_hidden) _value = widget.read();
  }

  @override
  void dispose() {
    _changes.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}

/// Turns while it works, then shows a tick, or says what went wrong.
class _SyncButton extends StatefulWidget {
  const _SyncButton({required this.app});
  final AppServices app;

  @override
  State<_SyncButton> createState() => _SyncButtonState();
}

class _SyncButtonState extends State<_SyncButton> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  bool _done = false;

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  Future<void> _sync() async {
    final app = widget.app;
    if (_turn.isAnimating) return;
    if (app.sync.state.value case SyncState.off || SyncState.signedOut) return connectDrive(context, app);
    final messenger = ScaffoldMessenger.of(context);
    unawaited(_turn.repeat());
    // At least half a second, or a quick sync would look as if nothing happened.
    await Future.wait([app.sync.atOnce(), Future<void>.delayed(const Duration(milliseconds: 500))]);
    if (!mounted) return;
    _turn.reset();
    if (app.sync.problem case final problem?) {
      messenger.say('Not synced: $problem');
      return;
    }
    setState(() => _done = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _done = false);
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Sync now',
    onPressed: _sync,
    icon: _done ? const Icon(Icons.check) : RotationTransition(turns: _turn, child: const Icon(Icons.sync)),
  );
}

const _sameAccount = 'Use the same Google account on all your devices.';

/// Signs in to Google, for the first time or again, and starts syncing.
Future<void> connectDrive(BuildContext context, AppServices app) async {
  final messenger = ScaffoldMessenger.of(context);
  if (kIsWeb) {
    final connected = await showDialog<bool>(
      context: context,
      builder: (_) => _EnterCode(app: app),
    );
    if (connected ?? false) messenger.say('Google Drive is connected');
    return;
  }
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Connect Google Drive'),
      content: SizedBox(
        width: 420,
        child: Text(
          '${app.hasClient ? '' : 'First choose the client file you downloaded from the Google Cloud console. '}'
          'Your browser then opens Google\'s sign-in page. $_sameAccount Paperdesk can only see the files it adds itself, '
          'not the rest of your Drive.',
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(app.hasClient ? 'Open browser' : 'Choose file'),
        ),
      ],
    ),
  );
  if (go != true) return;
  try {
    String? client;
    if (!app.hasClient) {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'JSON',
            extensions: ['json'],
            mimeTypes: ['application/json'],
            uniformTypeIdentifiers: ['public.json'],
          ),
        ],
      );
      if (file == null) return;
      client = await file.readAsString();
    }
    await app.connect((uri) async {
      // On Android the page opens on top of the app, which could otherwise be put to sleep before Google answers.
      final mode = Platform.isAndroid ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication;
      if (!await launchUrl(uri, mode: mode)) throw 'The browser could not be opened';
    }, clientJson: client);
    messenger.say('Google Drive is connected');
  } catch (e) {
    messenger.say('Not connected: $e');
  }
}

/// In a browser: shows the code to enter at Google, and waits until that has been done.
class _EnterCode extends StatefulWidget {
  const _EnterCode({required this.app});
  final AppServices app;

  @override
  State<_EnterCode> createState() => _EnterCodeState();
}

class _EnterCodeState extends State<_EnterCode> {
  SignInCode? _code;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _connect();
  }

  Future<void> _connect() async {
    setState(() => _code = _problem = null);
    try {
      final code = await widget.app.webCode();
      if (!mounted) return;
      setState(() => _code = code);
      if (await widget.app.webConnect(code, () => !mounted) && mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    return AlertDialog(
      title: const Text('Connect Google Drive'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_problem case final p?)
              Text('Not connected: $p')
            else if (code == null)
              const Center(child: CircularProgressIndicator())
            else ...[
              Text(
                'Open ${code.page.host.replaceFirst('www.', '')}${code.page.path}, here or on any other device, and enter this code:',
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(child: SelectableText(code.code, style: Theme.of(context).textTheme.headlineMedium)),
              ),
              const Text(
                'Then come back here. $_sameAccount Paperdesk can only see the files it adds itself, not the rest of your Drive.',
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        if (_problem != null)
          FilledButton(onPressed: _connect, child: const Text('Try again'))
        else
          FilledButton(
            onPressed: code == null
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: code.code)).ignore();
                    launchUrl(code.page).ignore();
                  },
            child: const Text('Copy code and open Google'),
          ),
      ],
    );
  }
}
