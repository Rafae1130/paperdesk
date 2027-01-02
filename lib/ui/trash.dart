import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../core/store.dart';
import 'glass/glass_look.dart';
import 'message.dart';

/// What can be done with papers in the Trash, and what is said about it.
class Trash {
  Trash(this.context, this.app);
  final BuildContext context;
  final AppServices app;
  Store get _store => app.store;

  static const _days = Store.trashDays;

  /// Whether Google Drive keeps a deleted paper in its own Trash, or will.
  bool _inDrive(Doc d) => !d.remoteGone && (d.uploaded || app.connected);

  List<Doc> get papers => [
    for (final d in _store.docs())
      if (_store.isTrashed(d)) d,
  ];

  void put(Doc d) {
    _store.setMeta(d.id, Meta.trashed, true);
    // Several one after the other: each is said at once.
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..say('“${_store.title(d)}” is in the Trash for $_days days');
  }

  void restore(Doc d) => _store.setMeta(d.id, Meta.trashed, false);

  /// Asks first. Without [one] all of them.
  Future<void> delete([Doc? one]) async {
    final all = one == null ? papers : [one], lost = all.where((d) => !_inDrive(d)).length;
    final what = one != null ? '“${_store.title(one)}”' : '${all.length} ${all.length == 1 ? 'paper' : 'papers'}';
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $what?'),
        content: SizedBox(
          width: 380,
          child: Text(
            [
              if (lost < all.length)
                '${all.length == 1 ? 'It goes' : 'They go'} to the Trash of Google Drive, which keeps '
                    '${all.length == 1 ? 'it' : 'them'} for another $_days days.',
              if (lost > 0)
                lost == all.length
                    ? 'Google Drive does not have ${lost == 1 ? 'it' : 'them'}, so ${lost == 1 ? 'it' : 'they'} cannot be brought back.'
                    : '$lost of them ${lost == 1 ? 'is' : 'are'} not in Google Drive and cannot be brought back.',
            ].join(' '),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (sure != true) return;
    // Meanwhile another device may have brought one back.
    for (final d in all) {
      if (_store.doc(d.id) case final now? when _store.isTrashed(now)) _store.delete(now, forGood: !app.connected);
    }
  }
}

/// Above the papers in the Trash: how long they stay, and the button that empties it.
class TrashHeader extends StatelessWidget {
  const TrashHeader({super.key, required this.app});
  final AppServices app;

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context), trash = Trash(context, app);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 18, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Papers stay here for ${Store.trashDays} days and are then deleted.'
              '${app.connected ? ' Google Drive keeps what is deleted in its own Trash for another ${Store.trashDays} days.' : ''}',
              style: TextStyle(color: look.soft),
            ),
          ),
          const SizedBox(width: 12),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: look.link),
            onPressed: trash.papers.isEmpty ? null : trash.delete,
            icon: const Icon(Icons.delete_forever_outlined),
            label: const Text('Empty Trash'),
          ),
        ],
      ),
    );
  }
}
