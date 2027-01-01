import 'package:material_ui/material_ui.dart' hide Ink;

import '../core/annotation.dart';
import 'glass/glass_look.dart';

/// All marks of the paper, to go to one of them.
class MarkList extends StatelessWidget {
  const MarkList({super.key, required this.marks, required this.selected, required this.onTap});
  final List<Annotation> marks;
  final Annotation? selected;
  final void Function(Annotation a) onTap;

  @override
  Widget build(BuildContext context) {
    if (marks.isEmpty) return const Center(child: Text('No marks yet'));
    return ListView.builder(
      itemCount: marks.length,
      itemBuilder: (context, i) {
        final a = marks[i];
        final (icon, text) = switch (a) {
          Highlight(:final text) => (Icons.border_color, text.isEmpty ? 'Highlighted area' : text),
          Ink() => (Icons.draw, 'Drawing'),
          Note(:final text) => (Icons.sticky_note_2, text),
          TextBox(:final text) => (Icons.title, text),
        };
        return ListTile(
          dense: true,
          selected: a.id == selected?.id,
          leading: Icon(
            icon,
            color: Color((a is Note ? a.color : GlassLook.of(context).page.shown(a.color)) | 0xFF000000),
          ),
          title: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
          subtitle: Text('Page ${a.page}'),
          onTap: () => onTap(a),
        );
      },
    );
  }
}
