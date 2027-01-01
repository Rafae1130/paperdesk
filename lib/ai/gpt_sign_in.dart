import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'gpt.dart';
import 'gpt_access.dart';
import 'paste_field.dart';

/// Signing in to ChatGPT, in the chat's panel.
class GptSignIn extends StatefulWidget {
  const GptSignIn({super.key, required this.gpt, required this.onDone});
  final Gpt gpt;
  final VoidCallback onDone;

  @override
  State<GptSignIn> createState() => _GptSignInState();
}

class _GptSignInState extends State<GptSignIn> {
  GptAccess get _access => widget.gpt.access;
  String? _problem;
  bool _busy = false, _opened = false;

  /// For the web version. Made before the button is tapped: a browser opens a page only right at the tap.
  late Attempt _try;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) return;
    final going = _access.attempt;
    _opened = going != null; // the iPad has loaded the app anew meanwhile
    _try = going ?? _access.newAttempt(GptWebAccess.back);
  }

  @override
  void dispose() {
    if (_access case final GptDeskAccess a) a.cancel().ignore();
    super.dispose();
  }

  void _again() {
    _try = _access.newAttempt(GptWebAccess.back);
    _opened = false;
  }

  Future<void> _desk(GptDeskAccess access) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await access.signIn((page) async {
        final mode = Platform.isAndroid ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication;
        if (!await launchUrl(page, mode: mode)) throw const SignInProblem('The browser could not be opened.');
      });
      _done();
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _done() {
    widget.gpt.look().then((_) {}, onError: (Object _) {});
    if (mounted) widget.onDone();
  }

  void _openPage() {
    if (_try.over) _again();
    launchUrl(_try.page(_access.auth, _access.host)).ignore();
    setState(() {
      _opened = true;
      _problem = null;
    });
  }

  /// True if the address is the right one. While someone types, nothing is said yet.
  bool _pasted(String text) {
    if (_busy || text.trim().isEmpty) return false;
    try {
      _try.read(text);
    } on SignInProblem catch (e) {
      setState(() => _problem = e.message);
      return false;
    }
    _finish(text);
    return true;
  }

  Future<void> _finish(String address) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await _access.finish(_try, address);
      _done();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_access.attempt == null) _again();
        _problem = '$e';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), small = theme.textTheme.bodySmall;
    Widget step(String n, String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(radius: 11, child: Text(n, style: small)),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Sign in to ChatGPT', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          const Text(
            'Your questions are then paid by the ChatGPT plan that you have. Paperdesk cannot see your other chats there. '
            'Nothing of a paper is sent until you ask.',
          ),
          if (!kIsWeb) ...[
            const SizedBox(height: 16),
            if (_busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              const Text('Sign in on the page that your browser shows, then come back here.'),
              TextButton(onPressed: () => (_access as GptDeskAccess).cancel(), child: const Text('Cancel')),
            ] else
              FilledButton(
                onPressed: () => _desk(_access as GptDeskAccess),
                child: const Text('Continue with ChatGPT'),
              ),
          ] else ...[
            step('1', 'Open ChatGPT\'s page, sign in there and allow the use of your plan.'),
            FilledButton(onPressed: _busy ? null : _openPage, child: const Text('Continue with ChatGPT')),
            step(
              '2',
              'Afterwards the browser shows a page that cannot be opened. That is right. Copy its whole address: in Chrome with Share, then Copy; '
                  'in Safari tap the address, then Copy. It begins with 127.0.0.1.',
            ),
            step('3', 'Come back here and paste it:'),
            if (_busy)
              const Padding(padding: EdgeInsets.symmetric(vertical: 38), child: LinearProgressIndicator())
            else
              PasteField(onText: _pasted),
            if (_opened && !_busy)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => setState(_again), child: const Text('Begin again')),
              ),
          ],
          if (_problem case final p?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(p, style: TextStyle(color: theme.colorScheme.error)),
            ),
        ],
      ),
    );
  }
}
