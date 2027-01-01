import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:pdfrx/pdfrx.dart';

/// In place of the pages when they cannot be shown.
class BrokenPaper extends StatelessWidget {
  const BrokenPaper(this.error, {super.key});
  final Object error;

  String get _why => error is PdfPasswordException
      ? 'This PDF is protected with a password. Paperdesk cannot open it.'
      : 'This PDF file is damaged, so its pages cannot be shown.\n\n'
            'Your marks are kept. Get the paper again from where you had it, and add that copy to the library.';

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.broken_image_outlined, size: 48, color: Theme.of(context).colorScheme.error),
              const SizedBox(height: 16),
              Text(_why, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
            ],
          ),
        ),
      ),
    ),
  );
}
