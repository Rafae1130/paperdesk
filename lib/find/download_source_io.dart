import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:path/path.dart' as path;

/// The installed import path copies files by path, so stage this download privately first.
Future<T> withDownloadedPdf<T>(Uint8List bytes, String name, Future<T> Function(XFile) use) async {
  final temporary = await Directory.systemTemp.createTemp('paperdesk_find_');
  try {
    final file = File(path.join(temporary.path, name));
    await file.writeAsBytes(bytes, flush: true);
    return await use(XFile(file.path));
  } finally {
    await temporary.delete(recursive: true);
  }
}
