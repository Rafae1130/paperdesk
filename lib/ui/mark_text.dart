import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart' hide Ink;

import '../core/annotation.dart';
import '../core/store.dart';
import '../core/words.dart';
import 'message.dart';
import 'page_map.dart';
import 'reader_controller.dart';
import 'write_window.dart' if (dart.library.js_interop) 'web/write_window.dart';

// Notes and text over the page: the same in the installed apps and in the web version.

/// For a tap at [at] on the page with the tool for notes or the one for text. On [there], a note or text that lies at that place, it opens
/// that one; anywhere else it asks for the words of a new one. Either way the mark is chosen afterwards and can be moved, and the tool is
/// put away: with it still in the hand, the next tap on the same note would make another, empty one. [map] is the page as it is now:
/// opening the keyboard can resize the page while the window is up.
Future<void> writeMark(
  BuildContext context,
  ReaderController reader,
  PageMap map,
  Offset at, {
  required Annotation? there,
  required bool Function(Annotation a) isLow,
}) async {
  void choose(Annotation a) => reader
    ..tool = Tool.browse
    ..selectionLow = isLow(a)
    ..select(a);
  if (there is Note || there is TextBox) {
    choose(there!);
    return rewriteMark(context, reader, map, there);
  }
  final note = reader.tool == Tool.note;
  final text = await editText(context, title: note ? 'Note' : 'Text', action: 'Add');
  if (text == null || text.isEmpty) return;
  final id = Store.newId();
  final mark = note
      ? map.noteAt(at, id: id, text: text)
      : TextBox(
          id: id,
          page: map.page.pageNumber,
          color: reader.inkColour,
          text: text,
          fontSize: 12,
          box: map.boxFor(at, text, 12),
        );
  reader.add(mark);
  choose(mark);
}

/// Shows the words of [a], to read, change or delete. Only notes and text have words of their own.
Future<void> rewriteMark(BuildContext context, ReaderController reader, PageMap map, Annotation a) async {
  final (title, old) = switch (a) {
    Note(:final text) => ('Note', text),
    TextBox(:final text) => ('Text', text),
    Highlight() || Ink() => (null, ''),
  };
  if (title == null) return;
  // A note is often only read: then a tablet's keyboard would be in the way.
  final touch = const {TargetPlatform.iOS, TargetPlatform.android}.contains(defaultTargetPlatform);
  final text = await editText(
    context,
    title: title,
    action: 'Save',
    initial: old,
    delete: true,
    write: a is! Note || !touch,
  );
  if (text == null || text == old) return;
  // While the window was open another device may have moved it, or given it another colour or other words.
  final now = reader.current(a);
  final theirs = switch (now) {
    Note(:final text) || TextBox(:final text) => text,
    _ => old,
  };
  if (text.isEmpty) {
    if (now == null) return;
    if (theirs == old) return reader.remove([now]);
    if (context.mounted) ScaffoldMessenger.of(context).say('Not deleted: another device has just changed it.');
    return;
  }
  // Nobody's words are lost: not theirs, and not those just written if the mark was deleted there.
  final words = theirs == old || theirs == text ? text : bothWords(text, theirs, known: old);
  reader.update(switch (now ?? a) {
    final Note n => n.withText(words),
    final TextBox b => b.withText(words, map.boxFor(map.viewRect(b.box).topLeft, words, b.fontSize)),
    final other => other,
  });
}

/// Null when cancelled. [write]: the cursor is in the field from the start.
Future<String?> editText(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  bool multiline = true,
  bool delete = false,
  bool write = true,
}) => askForWords(
  context,
  title: title,
  action: action,
  initial: initial,
  multiline: multiline,
  delete: delete,
  write: write,
);
