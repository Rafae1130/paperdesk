import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

const _files = MethodChannel('paperdesk/files'); // see MainActivity.kt

/// Asks where to save a PDF and has [write] make it. Returns the file's name, or null when cancelled.
Future<String?> saveCopy(String name, Future<void> Function(String target) write) async {
  if (!Platform.isAndroid) {
    final target = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: const [
        XTypeGroup(label: 'PDF', extensions: ['pdf'], uniformTypeIdentifiers: ['com.adobe.pdf']),
      ],
    );
    if (target == null) return null;
    await write(target.path);
    return path.basename(target.path);
  }
  // Android hands out a place to write to, not a path: make the file first, then have it copied there.
  final dir = await (await getTemporaryDirectory()).createTemp('export');
  try {
    final file = path.join(dir.path, 'copy.pdf');
    await write(file);
    return await _files.invokeMethod<String>('save', {'path': file, 'name': name});
  } finally {
    await dir.delete(recursive: true);
  }
}
