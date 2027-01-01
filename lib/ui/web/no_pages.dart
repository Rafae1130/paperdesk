import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

import '../glass/glass_scope.dart';
import '../glass/tool_bar.dart';
import '../pages_control.dart';
import '../paper_search.dart';
import '../reader_controller.dart';

/// Never shown: only a browser has web pages.
class WebPages extends StatelessWidget {
  const WebPages({
    super.key,
    required this.paper,
    required this.reader,
    required this.search,
    required this.control,
    required this.firstPage,
    required this.options,
    required this.tools,
    required this.motion,
    required this.onPage,
    required this.onTouched,
  });

  final PdfDocument paper;
  final ReaderController reader;
  final TextSearch search;
  final PagesControl control;
  final int firstPage;
  final BarOptions? options;
  final List<ToolChoice> tools;
  final PageMotion motion;
  final void Function(int page) onPage;
  final VoidCallback onTouched;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// An installed app is told of every pointer that leaves.
void watchHover() {}

/// The library's own hints do no harm there.
class HintArea extends StatelessWidget {
  const HintArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
