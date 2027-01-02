import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'ear.dart';
import 'onnx.dart';

/// An [Ear] beside the app, so that the app does not wait for it. What it needs is fetched at the first use and kept in [folder].
class Ears {
  Ears(String folder, this.onNews, {String? engine}) {
    final news = ReceivePort();
    _news = news.listen((m) {
      if (m is SendPort) {
        _to = m;
        _told.forEach(m.send);
        _told.clear();
      } else if (m case final EarNews n when !_closed) {
        onNews(n);
      } else if (m is List) {
        onNews((kind: 'error', value: '${m.first}')); // it broke off
      }
    });
    Isolate.spawn(
      _work,
      (news.sendPort, folder, engine ?? _engine()),
      onError: news.sendPort,
      debugName: 'ears',
    ).then((i) => _closed ? i.kill() : null, onError: (Object e) => onNews((kind: 'error', value: '$e')));
  }

  final void Function(EarNews) onNews;
  late final StreamSubscription<Object?> _news;
  SendPort? _to;
  final _told = <Object>[];
  bool _closed = false;

  void _tell(Object what) => _to == null ? _told.add(what) : _to!.send(what);
  void listen(bool on) => _tell(on);
  void hear(Float32List sound) => _tell(sound);
  void finish() => _tell('finish');

  void close() {
    _closed = true;
    _tell('close');
    Timer(const Duration(seconds: 5), _news.cancel);
  }
}

/// "got" (0 to 1), "ready", "speaks" (bool), "text" or "error".
typedef EarNews = ({String kind, Object? value});

/// The same files as those of the web version (tool/get_speech.sh), by their SHA-256.
const _host = 'https://huggingface.co/onnx-community';
const _model = '$_host/moonshine-base-ONNX/resolve/b1e9b6aae3c3c7298f10c3798393fdf38e8fbbad';
const earFiles = [
  (
    name: 'vad.onnx',
    size: 2243022,
    sha: 'a4a068cd6cf1ea8355b84327595838ca748ec29a25bc91fc82e6c299ccdc5808',
    at: '$_host/silero-vad/resolve/e71cae966052b992a7eca6b17738916ce0eca4ec/onnx/model.onnx',
  ),
  (
    name: 'tokenizer.json',
    size: 0,
    sha: '7b913404bdd039af4756783218af4440bc07fb7d6d8258d677e34f95b3ec416f',
    at: '$_model/tokenizer.json',
  ),
  (
    name: 'encoder.onnx',
    size: 20513063,
    sha: '1dd9ab0a7f987113d30affcba5a068d11c8f90fa0223caa3e491ade431ad9751',
    at: '$_model/onnx/encoder_model_quantized.onnx',
  ),
  (
    name: 'decoder.onnx',
    size: 42498870,
    sha: 'cc9f3cd6698a369c6008b41aa60aa3fb3322e7f03c9bdf19d8e6b7200afca4f3',
    at: '$_model/onnx/decoder_model_merged_quantized.onnx',
  ),
];

Future<void> _fetch(String folder, void Function(double part) got) async {
  await Directory(folder).create(recursive: true);
  final missing = [
    for (final f in earFiles)
      if (!File('$folder/${f.name}').existsSync()) f,
  ];
  if (missing.isEmpty) return;
  final all = missing.fold(0, (n, f) => n + f.size);
  var here = 0, told = -1;
  final net = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    for (final f in missing) {
      final part = File('$folder/${f.name}.part'), out = part.openWrite();
      try {
        final answer = await (await net.getUrl(Uri.parse(f.at))).close();
        if (answer.statusCode != 200) throw HttpException('${f.name}: ${answer.statusCode}');
        await out.addStream(
          answer.timeout(const Duration(seconds: 30)).map((b) {
            if (f.size > 0) here += b.length;
            if (here * 100 ~/ all != told) got((told = here * 100 ~/ all) / 100);
            return b;
          }),
        );
      } finally {
        await out.close();
      }
      if ('${await sha256.bind(part.openRead()).first}' != f.sha) {
        await part.delete();
        throw HttpException('${f.name} is not what it should be');
      }
      await part.rename('$folder/${f.name}');
    }
  } finally {
    net.close(force: true);
  }
}

/// Windows has an old one of its own in its system folder, which would be taken by the name alone.
String _engine() => switch (Platform.operatingSystem) {
  'windows' => '${File(Platform.resolvedExecutable).parent.path}\\onnxruntime.dll',
  'linux' => 'libonnxruntime.so.1.22.0',
  _ => 'libonnxruntime.so',
};

Future<void> _work((SendPort, String, String) from) async {
  final (to, folder, engine) = from;
  final asked = ReceivePort();
  void tell(String kind, [Object? value]) => to.send((kind: kind, value: value));
  to.send(asked.sendPort);
  Ear? ear;
  bool on = false, closed = false;
  asked.listen((m) {
    switch (m) {
      case final bool b:
        on = b;
        ear?.listen(b);
      case final Float32List sound:
        ear?.hear(sound);
      case 'finish':
        ear?.finish();
      default:
        closed = true;
        ear?.close();
        asked.close();
    }
  });
  try {
    await _fetch(folder, (part) => tell('got', part));
    if (closed) return;
    Uint8List read(String name) => File('$folder/$name').readAsBytesSync();
    final made = Ear(
      Onnx(DynamicLibrary.open(engine)),
      vad: read('vad.onnx'),
      encoder: read('encoder.onnx'),
      decoder: read('decoder.onnx'),
      words: Ear.wordsOf(File('$folder/tokenizer.json').readAsStringSync()),
      threads: Platform.numberOfProcessors > 4 ? 2 : 1,
      onSpeaks: (on) => tell('speaks', on),
      onText: (text) => tell('text', text),
    );
    await made.warm();
    if (closed) return made.close();
    ear = made..listen(on);
    tell('ready');
  } catch (e) {
    tell('error', '$e');
    asked.close();
  }
}
