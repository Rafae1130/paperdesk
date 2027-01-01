import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../core/drive_pdf.dart';
import '../pdf_schedule.dart';
import 'sync_badge.dart';

/// In front of a paper in the library: a green tick once Google Drive has its marks, also in the PDF itself. A tap says more.
class SyncSign extends StatelessWidget {
  const SyncSign({super.key, required this.app, required this.docId});
  final AppServices app;
  final String docId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app.pdfs,
    builder: (context, _) => Watch(
      changes: app.store.changes.where((id) => id == docId),
      read: () => switch (app.store.doc(docId)) {
        final d? => (app.pdfs.sign(d), DrivePdfs.stand(app.store, d).$2, PdfNote.of(app.store, docId).left),
        null => null,
      },
      builder: (context, now) => now == null ? const SizedBox(width: 40) : _button(context, now.$1, now.$2, now.$3),
    ),
  );

  Widget _button(BuildContext context, PaperSign sign, PdfStop? stop, int left) {
    final colours = Theme.of(context).colorScheme, dark = colours.brightness == Brightness.dark;
    final green = Color(dark ? 0xFF7FD58A : 0xFF2E7D32), amber = Color(dark ? 0xFFFFBE5C : 0xFFB26A00);
    final (icon, colour, short, long) = switch (sign) {
      PaperSign.done when left > 0 => (
        Icons.error_outline,
        amber,
        'Synced, but not all marks are in the PDF',
        '${left == 1 ? 'One mark is' : '$left marks are'} on a page that this PDF does not have. Everything else is in the PDF in '
            'Google Drive.',
      ),
      PaperSign.done => (
        Icons.check_circle,
        green,
        'Synced',
        'Google Drive has everything, and the PDF there shows all your marks.',
      ),
      PaperSign.waiting => (
        Icons.sync,
        colours.onSurfaceVariant,
        'Not synced yet',
        'Something still has to be sent to Google Drive. The PDF there gets your marks shortly after you close the paper, or after about a '
            'minute without a new mark.',
      ),
      PaperSign.sending => (
        Icons.cloud_upload_outlined,
        colours.onSurfaceVariant,
        'The PDF in Google Drive is being updated',
        'You can go on reading and writing meanwhile.',
      ),
      PaperSign.offline => (
        Icons.cloud_off_outlined,
        colours.onSurfaceVariant,
        'Not synced: no connection',
        'Your changes are kept on this device and sent as soon as Google Drive can be reached.',
      ),
      PaperSign.signedOut => (
        Icons.no_accounts_outlined,
        colours.onSurfaceVariant,
        'Not synced: signed out',
        'Google wants you to sign in again. Your changes are kept on this device until then.',
      ),
      PaperSign.off => (
        Icons.cloud_off_outlined,
        colours.onSurfaceVariant,
        'Only on this device',
        'Google Drive is not connected.',
      ),
      PaperSign.stopped => (Icons.error_outline, amber, 'Marks synced, but not in the PDF', _why(stop)),
      PaperSign.otherDevice => (
        Icons.sync_problem,
        amber,
        'Waiting for your other device to be updated',
        'Your marks are synced, but not yet in the PDF in Google Drive. ${_others(context)} still has an earlier version of Paperdesk, which '
            'would show the marks twice. Open Paperdesk there while it is online, so that it updates.\n\nIf you no longer use it, you need '
            'not wait. After 30 days without use it is no longer waited for.',
      ),
      PaperSign.gone => (
        Icons.cloud_off_outlined,
        colours.onSurfaceVariant,
        'Deleted from Google Drive',
        'This paper is only on this device now.',
      ),
    };
    return IconButton(
      tooltip: short,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, color: colour, size: 22),
      onPressed: () => _tell(context, sign, stop, short, long),
    );
  }

  String _others(BuildContext context) {
    final l = MaterialLocalizations.of(context),
        seen = [
          for (final t in app.pdfs.oldDevices) '${l.formatMediumDate(t)}, ${TimeOfDay.fromDateTime(t).format(context)}',
        ];
    return seen.length == 1
        ? 'The device last used on ${seen.single}'
        : 'Each device last used on ${seen.join(' and ')}';
  }

  static String _why(PdfStop? stop) => switch (stop) {
    PdfStop.encrypted => 'This PDF is encrypted, so Paperdesk leaves the file in Google Drive as it is. Your marks still sync between your devices.',
    PdfStop.signed =>
      'This PDF has a digital signature, which marks in it would break. So the file in Google Drive stays as it is. Your marks still sync '
          'between your devices.',
    PdfStop.damaged =>
      'This PDF is not quite in order inside, and writing into it could make it worse. So the file in Google Drive stays as it is. Your marks '
          'still sync between your devices.',
    PdfStop.changed =>
      'Another program has changed this PDF in Google Drive, so Paperdesk does not write into it any more. Your marks still sync between '
          'your devices.\n\nYou can go on with the changed PDF: Paperdesk then shows that one and puts your marks into it.',
    PdfStop.inside =>
      'Another program has saved this PDF with marks of Paperdesk in it. They cannot be taken out, and would be there twice. So the file in '
          'Google Drive stays as it is. Your marks still sync between your devices.',
    PdfStop.newer => 'Some marks were made with a later version of Paperdesk. Update Paperdesk on this device, or open the paper on the other one.',
    null => '',
  };

  Future<void> _tell(BuildContext context, PaperSign sign, PdfStop? stop, String short, String long) async {
    final (String, VoidCallback)? action = switch (sign) {
      PaperSign.waiting => ('Update now', () => app.pdfs.tryNow(docId)),
      PaperSign.offline => ('Try now', () => app.sync.atOnce().ignore()),
      PaperSign.otherDevice => ('Do not wait', app.pdfs.leaveOut),
      PaperSign.stopped when stop == PdfStop.changed => (
        'Use the changed PDF',
        () {
          PdfNote.accept(app.store, docId);
          app.pdfs.tryNow(docId);
        },
      ),
      PaperSign.signedOut || PaperSign.off => ('Connect', () => connectDrive(context, app)),
      _ => null,
    };
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(short),
        content: SizedBox(width: 420, child: Text(long)),
        actions: [
          if (action != null) TextButton(onPressed: () => Navigator.pop(context, true), child: Text(action.$1)),
          FilledButton(onPressed: () => Navigator.pop(context, false), child: const Text('OK')),
        ],
      ),
    );
    if (go ?? false) action!.$2();
  }
}
