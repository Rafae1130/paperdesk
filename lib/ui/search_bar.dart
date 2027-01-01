import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart' hide Ink;

import 'field_rim.dart';
import 'glass/top_bar.dart';
import 'pages_control.dart';
import 'paper_search.dart';

/// Finds words in the open paper. The reader builds it anew whenever [search] has news.
class FindBar extends StatelessWidget {
  const FindBar({
    super.key,
    required this.search,
    required this.field,
    required this.focus,
    required this.control,
    required this.onClose,
  });

  final PaperSearch search;
  final TextEditingController field;
  final FocusNode focus;
  final PagesControl control;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final n = search.count;
    final at = search.current;
    final typed = field.text.isNotEmpty;
    return GlassStrip(
      child: Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Row(
          children: [
            Expanded(
              child: FieldRim(
                focus: focus,
                child: Padding(
                  padding: const EdgeInsets.only(left: 18),
                  child: TextField(
                    cursorOpacityAnimates: cursorFades,
                    controller: field,
                    focusNode: focus,
                    decoration: const InputDecoration(hintText: 'Find in this paper', border: InputBorder.none),
                    onChanged: (t) => t.isEmpty ? search.stop() : search.start(t),
                    onSubmitted: (_) {
                      search.next();
                      if (kIsWeb) control.takeKeyboard?.call(); // else no key would do anything any more
                    },
                  ),
                ),
              ),
            ),
            if (typed) Text(n == 0 ? (search.searching ? 'Searching…' : 'Not found') : '${(at ?? 0) + 1} of $n'),
            IconButton(
              tooltip: 'Previous match',
              onPressed: n == 0 ? null : search.previous,
              icon: const Icon(Icons.keyboard_arrow_up),
            ),
            IconButton(
              tooltip: 'Next match',
              onPressed: n == 0 ? null : search.next,
              icon: const Icon(Icons.keyboard_arrow_down),
            ),
            IconButton(tooltip: 'Close search', onPressed: onClose, icon: const Icon(Icons.close)),
          ],
        ),
      ),
    );
  }
}
