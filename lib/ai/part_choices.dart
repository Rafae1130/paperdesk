import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../ui/glass/glass_look.dart';
import '../ui/glass/springy.dart';
import '../core/annotation.dart';
import 'chat.dart';
import 'paper.dart';

/// What goes along with a question: four buttons of the same size, which stay where they are whatever is chosen.
class PartChoices extends StatelessWidget {
  const PartChoices({
    super.key,
    required this.paper,
    required this.whole,
    this.sent,
    required this.parts,
    required this.onWhole,
    required this.onAdd,
    required this.onRemove,
    required this.onWords,
    required this.onFigure,
    this.marksWords = false,
    this.marksFigure = false,
  });
  final OpenPaper paper;
  final bool whole;
  final TextSent? sent;
  final List<Part> parts;
  final void Function(bool on) onWhole;
  final void Function(Part p) onAdd, onRemove;
  final VoidCallback? onWords, onFigure;

  /// The user is about to mark some on the page.
  final bool marksWords, marksFigure;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 6,
    children: [
      _Choice(
        icon: Icons.article_outlined,
        name: 'Paper',
        hint: switch (sent) {
          TextSent.none => 'This paper is a scan: it has no text that could go along',
          TextSent.some when whole => 'As much of its text as fits goes along, first the pages that suit the question',
          _ => whole ? 'The text of the paper goes along' : 'Send the text of the paper along',
        },
        on: whole,
        onTap: () => onWhole(!whole),
      ),
      ValueListenableBuilder(
        valueListenable: paper.pageNow,
        builder: (context, page, _) {
          final now = parts.whereType<Figure>().where((f) => f.page == page && paper.isWhole(f)).firstOrNull;
          return _Choice(
            icon: Icons.insert_drive_file_outlined,
            name: 'Page $page',
            hint: now != null ? 'The picture of this page goes along' : 'Send a picture of this page along',
            on: now != null,
            onTap: () => now != null ? onRemove(now) : onAdd(paper.whole(page)),
          );
        },
      ),
      _Choice(
        icon: Icons.format_quote_rounded,
        name: 'Words',
        hint: 'Ask about some words: drag over them on the page',
        on: marksWords,
        busy: marksWords,
        onTap: onWords,
      ),
      _Choice(
        icon: Icons.crop_free_rounded,
        name: 'Figure',
        hint: 'Ask about a figure: draw a box around it on the page',
        on: marksFigure,
        busy: marksFigure,
        onTap: onFigure,
      ),
    ].map((c) => Expanded(child: c)).toList(),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.icon,
    required this.name,
    required this.hint,
    required this.on,
    this.busy = false,
    required this.onTap,
  });
  final IconData icon;
  final String name, hint;
  final bool on, busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context).chatLook;
    final ink = busy ? look.onAccent : look.ink;
    return Semantics(
      button: true,
      selected: on,
      hint: hint,
      child: Springy(
        on: onTap != null,
        child: Material(
          color: busy
              ? look.accent
              : on
              ? Color.alphaBlend(look.accent.withAlpha(0x38), look.field)
              : look.field,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: on ? look.accent : look.fieldEdge, width: 1.2),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            splashFactory: NoSplash.splashFactory,
            onTap: onTap,
            child: SizedBox(
              height: 50,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 20, color: ink),
                  const SizedBox(height: 2),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        name,
                        maxLines: 1,
                        style: TextStyle(fontSize: 12, height: 1.2, fontWeight: FontWeight.w600, color: ink),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What was marked, small, so that the user sees what goes along.
class PartPicture extends StatefulWidget {
  const PartPicture(this.paper, this.figure, {super.key});
  final OpenPaper paper;
  final Figure figure;

  @override
  State<PartPicture> createState() => _PartPictureState();
}

class _PartPictureState extends State<PartPicture> {
  late final Future<Uint8List> _picture = widget.paper.picture(widget.figure, longest: 320);

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(5),
    child: ColoredBox(
      color: Colors.white,
      child: SizedBox(
        width: 72,
        height: 48,
        child: FutureBuilder(
          future: _picture,
          builder: (context, got) => switch (got.data) {
            final png? => Image.memory(png, fit: BoxFit.contain, gaplessPlayback: true, excludeFromSemantics: true),
            null => const SizedBox.shrink(),
          },
        ),
      ),
    ),
  );
}

extension WholePage on OpenPaper {
  /// Also for one that an earlier version kept, which did not say so.
  bool isWhole(Figure f) {
    if (f.whole || f.page < 1 || f.page > pages.length) return f.whole;
    final Box(:l, :b, :r, :t) = whole(f.page).box;
    return [f.box.l - l, f.box.b - b, f.box.r - r, f.box.t - t].every((d) => d.abs() < 0.1);
  }
}
