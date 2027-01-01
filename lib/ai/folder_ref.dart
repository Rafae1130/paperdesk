import 'package:material_ui/material_ui.dart';

import 'answer_view.dart';
import 'folder_paper.dart';
import 'quotes.dart';

/// A place in one of the folder's papers that an answer names. The same as in a chat about one paper, with the paper's title.
class FolderRef extends StatefulWidget {
  const FolderRef(this.ref, {super.key, required this.folder, required this.sources});
  final Ref ref;
  final FolderPaper folder;

  /// See [Answer.sources].
  final Map<String, String> sources;
  @override
  State<FolderRef> createState() => _FolderRefState();
}

class _FolderRefState extends State<FolderRef> {
  late Future<({int page, bool? found})> _place = _look();

  String? get _key => widget.sources['${widget.ref.paper}'];
  Future<({int page, bool? found})> _look() => switch (_key) {
    final key? => widget.folder.verify(key, widget.ref),
    null => Future.value((page: widget.ref.page, found: false)),
  };

  @override
  void didUpdateWidget(FolderRef old) {
    super.didUpdateWidget(old);
    final a = old.ref, b = widget.ref;
    if (a.page != b.page || a.quote != b.quote || a.paper != b.paper) _place = _look();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _place,
    builder: (context, now) {
      final r = widget.ref, d = widget.folder.entry(_key), place = now.data, page = place?.page ?? r.page;
      final name = d == null ? 'A paper that is not here' : widget.folder.store.title(d);
      final short = name.length > 32 ? '${name.substring(0, 30).trimRight()}…' : name;
      final where = place?.found == false
          ? 'p. ${r.page}: passage not found there'
          : page == r.page
          ? 'p. $page'
          : 'p. $page (not ${r.page})';
      return Tooltip(
        message: name,
        child: PlaceButton(
          '$short, $where',
          label: '$name, $where',
          wrong: place?.found == false,
          onTap: d == null ? null : () => widget.folder.openRef?.call(d.id, page, r.quote),
        ),
      );
    },
  );
}
