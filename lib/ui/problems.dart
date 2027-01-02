import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/problem_log.dart';

/// What went wrong on this device, the latest first. The user can read all of it, copy it to hand it on, and empty it.
Future<void> showProblems(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _Problems());

class _Problems extends StatefulWidget {
  const _Problems();

  @override
  State<_Problems> createState() => _ProblemsState();
}

class _ProblemsState extends State<_Problems> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: problems.text));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: problems,
    builder: (context, _) {
      final all = problems.all.reversed.toList(), theme = Theme.of(context);
      return AlertDialog(
        title: const Text('Problems on this device'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (all.isEmpty)
                const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('No crash, error or lag so far.'))
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: all.length,
                    itemBuilder: (_, i) => _ProblemRow(all[i]),
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                'This list stays on this device and is sent nowhere. It says when something went wrong and what Paperdesk was doing. '
                'It holds no names of papers or people, nothing that you write, ask or say, and nothing of your account.',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        actions: [
          if (all.isNotEmpty) ...[
            TextButton(onPressed: problems.clear, child: const Text('Empty the list')),
            TextButton(onPressed: _copy, child: Text(_copied ? 'Copied' : 'Copy')),
          ],
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
        ],
      );
    },
  );
}

class _ProblemRow extends StatelessWidget {
  const _ProblemRow(this.problem);
  final Problem problem;

  @override
  Widget build(BuildContext context) {
    final p = problem, colours = Theme.of(context).colorScheme, day = MaterialLocalizations.of(context);
    final time = '${day.formatShortMonthDay(p.at)}, ${TimeOfDay.fromDateTime(p.at).format(context)}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(switch (p.kind) {
        ProblemKind.crash => Icons.power_settings_new,
        ProblemKind.error => Icons.error_outline,
        ProblemKind.still => Icons.hourglass_empty,
        ProblemKind.jerk => Icons.timeline,
      }, color: p.kind == ProblemKind.crash || p.kind == ProblemKind.error ? colours.error : colours.outline),
      title: Text(p.times > 1 ? '${p.title} (${p.times} times)' : p.title),
      subtitle: Text(p.before.isEmpty ? time : '$time. Before that: ${p.did}'),
    );
  }
}
