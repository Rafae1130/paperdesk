@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/ai/voice/ear.dart';
import 'package:paperdesk/ai/voice/mic.dart';
import 'package:paperdesk/ai/voice/mouth.dart';
import 'package:paperdesk/ai/voice/voice.dart';

/// With the models and the recorded questions, in SPEECH=folder: as "speech" of tool/get_speech.sh, with one.wav and two.wav. Otherwise only
/// what goes without them is tried. ENGINE=the library of ONNX Runtime.
final _speech = Platform.environment['SPEECH'];

class _News implements VoiceNews {
  final all = <String>[];
  final _said = StreamController<String>.broadcast();
  @override
  void getting(double part) => all.add('getting');
  @override
  void ready() => _tell('ready');
  @override
  void speaks(bool on) => all.add('speaks $on');
  @override
  void loud(double level) {}
  @override
  void said(String text) => _tell('said $text');
  @override
  void silent() => _tell('silent');
  @override
  void needsTap() => _tell('needs tap');
  @override
  void failed(String why) => _tell('failed $why');
  void _tell(String what) {
    all.add(what);
    _said.add(what);
  }

  Future<String> next(String start) async => all.any((a) => a.startsWith(start))
      ? all.lastWhere((a) => a.startsWith(start))
      : _said.stream.firstWhere((a) => a.startsWith(start)).timeout(const Duration(seconds: 25));
}

class _Mic implements Mic {
  late void Function(Float32List) heard;
  late void Function() gone;
  bool closed = false;
  Object? trouble;
  @override
  Future<void> open(void Function(Float32List sound) heard, void Function() gone) async {
    if (trouble case final t?) throw t;
    this.heard = heard;
    this.gone = gone;
  }

  @override
  void close() => closed = true;
}

Float32List _wav(String name) {
  final d = ByteData.sublistView(File('$_speech/$name').readAsBytesSync(), 44);
  return Float32List.fromList([for (var i = 0; i + 1 < d.lengthInBytes; i += 2) d.getInt16(i, Endian.little) / 32768]);
}

void main() {
  test('why it does not hear: the connection, or what the device says', () {
    for (final no in [
      null,
      'Load failed',
      'TypeError: Failed to fetch',
      'SocketException: Failed host lookup',
      'HttpException: vad.onnx: 503',
    ]) {
      expect(noEars(no), contains('needs the internet'));
    }
    expect(
      noEars('no available backend found. ERR: [wasm] RangeError: Out of memory'),
      endsWith('RangeError: Out of memory'),
    );
  });

  test('sentences are read one after the other, and it tells when it is silent', () async {
    final read = <String>[], goes = <Completer<void>>[];
    var silent = 0, stopped = 0;
    final mouth = Mouth(
      (t) {
        read.add(t);
        return (goes..add(Completer())).last.future;
      },
      () => stopped++,
      () => silent++,
    );
    mouth
      ..say('One.')
      ..say('Two.');
    expect(read, ['One.']);
    goes[0].complete();
    await pumpEventQueue();
    expect((read.length, silent), (2, 0));
    goes[1].completeError('broken'); // goes on all the same
    await pumpEventQueue();
    expect(silent, 1);

    // Ended by the user: the rest is not read, and nothing says "silent" later on.
    mouth
      ..say('Three.')
      ..say('Four.')
      ..hush();
    goes[2].complete();
    await pumpEventQueue();
    expect((read.length, stopped, silent), (3, 1, 1));
    mouth.say('Five.');
    goes[3].complete();
    await pumpEventQueue();
    expect((read.last, silent), ('Five.', 2));
  });

  test('a microphone that may not be used, or is unplugged', () async {
    final news = _News(), mic = _Mic()..trouble = const MicTrouble('Allow it.');
    final voice = DeviceVoice('nowhere', () => mic, (s) => Mouth((_) async {}, () {}, s))..open(news);
    await pumpEventQueue();
    expect(news.all, ['failed Allow it.']);
    expect(mic.closed, true);
    voice.close();
  });

  test('the words of a model', () {
    final words = Ear.wordsOf(
      '{"model":{"vocab":{"<s>":0,"\u2581the":1,"<0x0A>":2}},"added_tokens":[{"id":0,"content":"<s>","special":true},{"id":4,"content":"x","special":false}]}',
    );
    expect(words, [null, '\u2581the', '<0x0A>', null, 'x']);
  });

  test('what is said becomes text on this device', skip: _speech == null, () async {
    final news = _News(), mic = _Mic();
    // Without the internet: the files are there already.
    final folder = Directory.systemTemp.createTempSync('ears');
    for (final f in ['vad.onnx', 'encoder.onnx', 'decoder.onnx', 'tokenizer.json']) {
      File('$_speech/$f').copySync('${folder.path}/$f');
    }
    final voice = DeviceVoice(
      folder.path,
      () => mic,
      (s) => Mouth((_) async {}, () {}, s),
      engine: Platform.environment['ENGINE'],
    );
    voice
      ..open(news)
      ..listen(true);
    await news.next('ready');
    Future<void> play(List<String> names) async {
      final all = [for (final n in names) ..._wav(n), ...Float32List(16000 * 2)];
      for (var i = 0; i + Mic.piece <= all.length; i += Mic.piece) {
        mic.heard(Float32List.fromList(all.sublist(i, i + Mic.piece)));
        await Future<void>.delayed(const Duration(milliseconds: 100)); // as it is spoken
      }
    }

    final two = news.next('said');
    await play(['two.wav']);
    expect((await two).toLowerCase(), contains('explain figure 2 in simple words'));
    expect(news.all.where((a) => a.startsWith('speaks')), ['speaks true', 'speaks false']);

    // What is heard while an answer is read does not count.
    voice.listen(false);
    await play(['two.wav']);
    expect(news.all.where((a) => a.startsWith('said')).length, 1);

    news.all.clear();
    voice.listen(true);
    final one = news.next('said');
    await play(['one.wav']);
    expect((await one).toLowerCase(), contains('main contribution of this paper'));

    // Sent by the user: no pause after it, and what is said from then on does not belong to it.
    news.all.clear();
    final sent = news.next('said'), all = _wav('two.wav');
    for (var i = 0; i + Mic.piece <= all.length; i += Mic.piece) {
      mic.heard(Float32List.fromList(all.sublist(i, i + Mic.piece)));
    }
    voice.finish();
    final more = _wav('one.wav');
    for (var i = 0; i + Mic.piece <= more.length; i += Mic.piece) {
      mic.heard(Float32List.fromList(more.sublist(i, i + Mic.piece)));
    }
    expect(
      (await sent).toLowerCase(),
      allOf(contains('explain figure 2 in simple words'), isNot(contains('contribution'))),
    );

    // And without anything said before, it goes on listening.
    news.all.clear();
    voice
      ..listen(false)
      ..listen(true)
      ..finish();
    final again = news.next('said');
    await play(['two.wav']);
    expect((await again).toLowerCase(), contains('explain figure 2 in simple words'));
    voice.close();
    expect(mic.closed, true);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
