import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/services.dart' show Color, SystemChrome, SystemUiOverlayStyle;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/common.dart';
import 'package:sqlite3/sqlite3.dart';

import 'already_open.dart';
import 'watch_io.dart' show markAt;

/// What the user's other devices call this one.
String deviceName() {
  if (!Platform.isAndroid) return Platform.localHostname;
  try {
    // The host name is "localhost" on all of them.
    final model = '${Process.runSync('getprop', ['ro.product.model']).stdout}'.trim();
    if (model.isNotEmpty) return model;
  } catch (_) {
    // Any Android device, then.
  }
  return 'Android device';
}

// Kept for as long as the app runs: the system frees the lock when the app ends, also after a crash.
@pragma('vm:entry-point') // nothing reads it, so the compiler would drop it, and the lock with it
RandomAccessFile? libraryLock;

/// Opens the library in [dataDir], or in the app's own folder. PDFs go into `pdfs` under the returned root.
Future<({CommonDatabase db, String root})> openLibrary(String? dataDir) async {
  final root = dataDir ?? (await getApplicationSupportDirectory()).path;
  await Directory(path.join(root, 'pdfs')).create(recursive: true);
  final lock = await File(path.join(root, 'library.lock')).open(mode: FileMode.write);
  for (var tries = 0; ; tries++) {
    try {
      libraryLock = await lock.lock();
      break;
    } on FileSystemException {
      if (tries == 10) throw const AlreadyOpen();
      await Future<void>.delayed(const Duration(milliseconds: 100)); // perhaps it is just closing
    }
  }
  markAt(path.join(root, 'in_use.json'));
  return (db: sqlite3.open(path.join(root, 'library.db')), root: root);
}

Future<bool> fileExists(String file) async => File(file).existsSync();
Future<Uint8List> readFile(String file) => File(file).readAsBytes();
Future<void> keepCopy(XFile source, String target) => File(source.path).copy(target);
Future<int> fileLength(String file) => File(file).length();
Stream<List<int>> readPart(String file, int from, int to) => File(file).openRead(from, to);
Future<String> fileMd5(String file) async => '${await md5.bind(File(file).openRead()).first}';
Future<void> moveFile(String from, String to) => File(from).rename(to);
Future<void> deleteFile(String file) => File(file).delete();

Future<void> writeFile(String file, Stream<List<int>> bytes) async {
  final out = File(file).openWrite();
  try {
    await out.addStream(bytes);
    await out.flush();
  } finally {
    await out.close();
  }
}

Future<Uint8List> deflate(Uint8List bytes) async => Uint8List.fromList(zlib.encode(bytes));

/// Only for browsers, see platform_web.dart: installed apps send files in parts.
Future<({int status, String body})> sendJoined(
  Uri to,
  Map<String, String> headers,
  String file,
  int size,
  Uint8List tail,
) => throw UnsupportedError('Only in a browser');

/// Unpacks what zlib has packed. Of something damaged, as much as can be read.
Future<Uint8List> inflate(Uint8List packed) async {
  final out = BytesBuilder(copy: false);
  try {
    ZLibDecoder().startChunkedConversion(ByteConversionSink.from(_Into(out)))
      ..add(packed)
      ..close();
  } catch (_) {
    // What came before the damage is there.
  }
  return out.takeBytes();
}

class _Into implements Sink<List<int>> {
  _Into(this.to);
  final BytesBuilder to;
  @override
  void add(List<int> data) => to.add(data);
  @override
  void close() {}
}

/// Only the web version has a page around it. Android's status bar needs to know whether its signs must be light.
void showGround(Color colour, {required bool dark}) {
  if (!Platform.isAndroid) return;
  SystemChrome.setSystemUIOverlayStyle(dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark);
}
