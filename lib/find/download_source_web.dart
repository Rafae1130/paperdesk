import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show XFile;

Future<T> withDownloadedPdf<T>(Uint8List bytes, String name, Future<T> Function(XFile) use) =>
    use(XFile.fromData(bytes, name: name, mimeType: 'application/pdf'));
