/// The browser has no access to the PDF library's native functions that pdf_export.dart uses.
library;

import 'annotation.dart';
import 'pdf_marks.dart';

export 'pdf_marks.dart' show ExportResult;

Future<ExportResult> exportPdf({
  required String source,
  required String target,
  required List<Annotation> annotations,
}) => throw UnsupportedError('Exporting does not work in the browser yet');
