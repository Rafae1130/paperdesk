import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../ai/ai.dart' show chatOn;
import '../ai/privacy.dart';
import '../core/folders.dart';
import '../core/store.dart';
import 'field_rim.dart';
import 'glass/glass.dart';
import 'glass/glass_menu.dart';
import 'message.dart';

// The folders in the library: the tree, what can be done with a folder, and the questions that are asked for it.

/// The rows of a tree, with what is in closed folders left out.
List<Widget> _rows(List<Folder> folders, bool Function(Folder) isOpen, Widget Function(Folder) row) => [
  for (final f in folders) ...[row(f), if (isOpen(f)) ..._rows(f.children, isOpen, row)],
];

class _Row extends StatelessWidget {
  const _Row({
    required this.folder,
    required this.open,
    required this.onOpen,
    required this.selected,
    required this.onTap,
    this.menu,
  });
  final Folder folder;
  final bool open, selected;
  final VoidCallback onOpen;
  final VoidCallback? onTap;
  final Widget? menu;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.only(left: 4 + 16.0 * math.min(folder.depth, 6)),
    horizontalTitleGap: 6,
    leading: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (folder.children.isEmpty)
          const SizedBox(width: 48)
        else
          IconButton(
            tooltip: open ? 'Close ${folder.name}' : 'Show folders in ${folder.name}',
            icon: Icon(open ? Icons.expand_more : Icons.chevron_right),
            onPressed: onOpen,
          ),
        Icon(open && folder.children.isNotEmpty ? Icons.folder_open_outlined : Icons.folder_outlined),
      ],
    ),
    title: Text(folder.name, overflow: TextOverflow.ellipsis),
    enabled: onTap != null,
    selected: selected,
    onTap: onTap,
    trailing: menu,
  );
}

/// What can be done with a folder.
class FolderMenu extends StatelessWidget {
  const FolderMenu({super.key, required this.store, required this.folder, required this.onOpen});
  final Store store;
  final Folder folder;

  /// Shows a folder, or all papers.
  final void Function(String? id) onOpen;

  @override
  Widget build(BuildContext context) => GlassMenuButton<VoidCallback>(
    tooltip: 'Change folder ${folder.name}',
    onSelected: (f) => f(),
    itemBuilder: (_) => [
      PopupMenuItem(value: () => newFolder(context, store, folder), child: const Text('New subfolder')),
      PopupMenuItem(value: () => _rename(context), child: const Text('Rename')),
      PopupMenuItem(value: () => _move(context), child: const Text('Move')),
      if (chatOn) _privacy(),
      PopupMenuItem(value: () => _delete(context), child: const Text('Delete folder')),
    ],
  );

  PopupMenuItem<VoidCallback> _privacy() {
    final privacy = AiPrivacy(store), by = privacy.closedAbove(folder), here = by == null || by.id == folder.id;
    return tickedMenuItem(
      ticked: by != null,
      enabled: here,
      value: () => privacy.setFolder(folder, by == null),
      name: here ? 'Never send to an AI' : 'Never send to an AI (set for "${by.name}")',
    );
  }

  Future<void> _rename(BuildContext context) async {
    final name = await _askName(context, store, folder.parent, title: 'Rename folder', action: 'Save', folder: folder);
    if (name != null && name != folder.name) store.folders.rename(folder.id, name);
  }

  Future<void> _move(BuildContext context) async {
    final to = await chooseFolder(
      context,
      store,
      title: 'Move “${folder.name}” into',
      now: folder.parent,
      moving: folder,
    );
    if (to != null && to.folder?.id != folder.parent?.id) store.folders.move(folder.id, to.folder);
  }

  Future<void> _delete(BuildContext context) async {
    final it = store.folders.tree[folder.id];
    if (it == null) return;
    final tree = store.folders.tree;
    final within = [
      for (final d in store.docs())
        if ((tree.of(d.id)?.isIn(it) ?? false) && !store.isTrashed(d)) d,
    ];
    final papers = within.where((d) => tree.of(d.id)?.id == it.id).length;
    String many(int n, String what) => '$n $what${n == 1 ? '' : 's'}';
    final inside = [
      if (papers > 0) many(papers, 'paper'),
      if (it.children.isNotEmpty) many(it.children.length, 'subfolder'),
    ].join(' and ');
    final one = papers + it.children.length == 1;
    // True: with all the papers in it and in its subfolders.
    final withPapers = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete folder “${it.name}”?'),
        content: SizedBox(
          width: 380,
          child: Text(
            inside.isEmpty
                ? 'It is empty.'
                : 'Its $inside ${one ? 'moves' : 'move'} up ${it.parent == null ? 'and ${one ? 'is' : 'are'} then in no folder' : 'to “${it.parent!.name}”'}. '
                      'No paper is deleted.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          if (within.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('Delete with ${within.length == 1 ? 'its paper' : 'papers'}'),
            ),
          FilledButton(onPressed: () => Navigator.pop(context, false), child: const Text('Delete folder')),
        ],
      ),
    );
    if (withPapers == null) return;
    if (withPapers) {
      store.atomically(() {
        for (final d in within) {
          store.setMeta(d.id, Meta.trashed, true);
        }
        store.folders.deleteAll(it.id);
      });
      if (context.mounted) {
        final what = within.length == 1 ? 'Its paper is' : 'Its ${within.length} papers are';
        ScaffoldMessenger.of(context).say('$what in the Trash for ${Store.trashDays} days');
      }
    } else {
      store.folders.delete(it.id);
    }
    onOpen(it.parent?.id);
  }
}

/// Asks for a name and makes a folder in [parent], or at the top. Returns its number, or null when cancelled.
Future<String?> newFolder(BuildContext context, Store store, [Folder? parent]) async {
  final title = parent == null ? 'New folder' : 'New folder in “${parent.name}”';
  final name = await _askName(context, store, parent, title: title, action: 'Create');
  if (name == null) return null;
  if (parent != null) OpenFolders(store).set(parent.id, true);
  return store.folders.create(name, parent: parent);
}

/// The folder chosen, or none; null when cancelled. [now] is where it is now. Nothing can be moved into [moving] itself.
Future<({Folder? folder})?> chooseFolder(
  BuildContext context,
  Store store, {
  required String title,
  required Folder? now,
  Folder? moving,
}) => showDialog(
  context: context,
  builder: (_) => _ChooseFolder(store: store, title: title, now: now, moving: moving),
);

class _ChooseFolder extends StatefulWidget {
  const _ChooseFolder({required this.store, required this.title, required this.now, required this.moving});
  final Store store;
  final String title;
  final Folder? now, moving;
  @override
  State<_ChooseFolder> createState() => _ChooseFolderState();
}

class _ChooseFolderState extends State<_ChooseFolder> {
  late String? _chosen = widget.now?.id;
  final _closed = <String>{};

  @override
  Widget build(BuildContext context) {
    final tree = widget.store.folders.tree, chosen = tree.near(_chosen);
    bool inItself(Folder f) => widget.moving != null && f.isIn(widget.moving!);
    return AlertDialog(
      title: Text(widget.title),
      contentPadding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      content: SizedBox(
        width: 400,
        height: 380,
        child: Material(
          type: MaterialType.transparency,
          child: ListView(
            children: [
              ListTile(
                dense: true,
                leading: const Icon(Icons.library_books_outlined),
                title: const Text('No folder'),
                selected: chosen == null,
                onTap: () => setState(() => _chosen = null),
              ),
              ..._rows(
                tree.top,
                (f) => !_closed.contains(f.id),
                (f) => _Row(
                  folder: f,
                  open: !_closed.contains(f.id),
                  onOpen: () => setState(() => _closed.remove(f.id) || _closed.add(f.id)),
                  selected: chosen?.id == f.id,
                  onTap: inItself(f) ? null : () => setState(() => _chosen = f.id),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            final made = await newFolder(context, widget.store, chosen);
            if (made != null && mounted) setState(() => _chosen = made);
          },
          child: const Text('New folder'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, (folder: chosen)), child: const Text('Move here')),
      ],
    );
  }
}

/// A name that is still free in [parent]. Null when cancelled.
Future<String?> _askName(
  BuildContext context,
  Store store,
  Folder? parent, {
  required String title,
  required String action,
  Folder? folder,
}) => showDialog<String>(
  context: context,
  builder: (_) => _AskName(store: store, parent: parent, title: title, action: action, folder: folder),
);

class _AskName extends StatefulWidget {
  const _AskName({
    required this.store,
    required this.parent,
    required this.title,
    required this.action,
    required this.folder,
  });
  final Store store;
  final Folder? parent, folder;
  final String title, action;
  @override
  State<_AskName> createState() => _AskNameState();
}

class _AskNameState extends State<_AskName> {
  late final _field = TextEditingController(text: widget.folder?.name);
  String? _wrong;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _done() {
    final name = _field.text.trim();
    if (name.isEmpty) return setState(() => _wrong = 'A folder needs a name');
    if (widget.store.folders.taken(name, widget.parent, except: widget.folder?.id)) {
      return setState(() => _wrong = 'There is a folder with this name here already');
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 380,
      child: TextField(
        cursorOpacityAnimates: cursorFades,
        controller: _field,
        autofocus: true,
        decoration: InputDecoration(labelText: 'Name', errorText: _wrong),
        onSubmitted: (_) => _done(),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _done, child: Text(widget.action)),
    ],
  );
}

/// Which folders of the tree are open. Each device remembers that for itself.
class OpenFolders {
  OpenFolders(this._store);
  final Store _store;
  static const _key = 'open_folders';

  Set<String> get _ids => (jsonDecode(_store.kv(_key) ?? '[]') as List).cast<String>().toSet();
  bool has(String id) => _ids.contains(id);

  void set(String id, bool open) {
    final ids = _ids;
    if (open ? ids.add(id) : ids.remove(id)) _store.setKv(_key, jsonEncode([...ids]));
  }
}

/// The tree beside the papers.
class FolderTiles extends StatefulWidget {
  const FolderTiles({super.key, required this.store, required this.shown, required this.onOpen});
  final Store store;

  /// The folder whose papers are shown.
  final Folder? shown;
  final void Function(String? id) onOpen;
  @override
  State<FolderTiles> createState() => _FolderTilesState();
}

class _FolderTilesState extends State<FolderTiles> {
  @override
  Widget build(BuildContext context) {
    final store = widget.store, open = OpenFolders(store)._ids;
    return Column(
      children: [
        ListTile(
          dense: true,
          iconColor: GlassLook.of(context).link,
          textColor: GlassLook.of(context).link,
          leading: const Icon(Icons.create_new_folder_outlined),
          title: const Text('New folder'),
          onTap: () async {
            final made = await newFolder(context, store);
            if (made != null) widget.onOpen(made);
          },
        ),
        ..._rows(
          store.folders.tree.top,
          (f) => open.contains(f.id),
          (f) => _Row(
            folder: f,
            open: open.contains(f.id),
            onOpen: () => setState(() => OpenFolders(store).set(f.id, !open.contains(f.id))),
            selected: widget.shown?.id == f.id,
            onTap: () {
              // Its subfolders are shown among its papers too; here they make clear where one is.
              OpenFolders(store).set(f.id, true);
              widget.onOpen(f.id);
            },
            menu: FolderMenu(store: store, folder: f, onOpen: widget.onOpen),
          ),
        ),
      ],
    );
  }
}

/// Above the papers of a folder: where it is, and what can be done with it.
class FolderHeader extends StatelessWidget {
  const FolderHeader({super.key, required this.store, required this.folder, required this.onOpen});
  final Store store;
  final Folder folder;
  final void Function(String? id) onOpen;

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context), above = <Folder>[];
    for (var f = folder.parent; f != null; f = f.parent) {
      above.insert(0, f);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 18, 4),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true, // if there is not room for all, the folder itself is what must be seen
                child: Row(
                  children: [
                    for (final f in above) ...[
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: look.soft),
                        onPressed: () => onOpen(f.id),
                        child: Text(f.name),
                      ),
                      Icon(Icons.chevron_right, size: 18, color: look.soft),
                    ],
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        folder.name,
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: look.link),
            onPressed: () => newFolder(context, store, folder),
            icon: const Icon(Icons.create_new_folder_outlined),
            label: const Text('New subfolder'),
          ),
          FolderMenu(store: store, folder: folder, onOpen: onOpen),
        ],
      ),
    );
  }
}
