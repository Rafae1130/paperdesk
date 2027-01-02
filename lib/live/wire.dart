/// A direct line between two devices on the same network.
library;

import 'dart:async';
import 'dart:collection';

import 'package:flutter_webrtc/flutter_webrtc.dart';

/// One end of it. One side makes an [offer], the other an [answer] to it, and the first [accept]s that. How these three texts get
/// across is not the line's business.
abstract class Wire {
  void Function()? onOpen;
  void Function(String text)? onText;

  /// Once, when the line is gone or could not be made; not after [close].
  void Function()? onClosed;

  /// Nothing comes from the other side any more, or something does again. It may be asleep for a moment.
  void Function(bool quiet)? onQuiet;

  Future<String> offer();
  Future<String> answer(String offer);
  Future<void> accept(String answer);

  /// Arrives whole and in order, or the line closes.
  void send(String text);

  /// When nothing that was sent waits here any more. Whoever has much to send asks for it in between, so that the pen need not wait for that.
  Future<void> room() async {}

  /// Grows as long as something gets through, in either direction. Then the line is good, however long an answer takes.
  int moved = 0;
  void close();
}

/// Uses what every browser has built in, and the same library in the installed apps. What goes over it is encrypted, and only the two
/// that exchanged offer and answer can read it. No server is asked for anything, so it is made only where the devices can reach each
/// other themselves.
class RtcWire extends Wire {
  RTCPeerConnection? _pc;
  RTCDataChannel? _channel;
  final _gathered = Completer<void>();
  Timer? _lost;
  bool _closed = false;

  Future<RTCPeerConnection> _make() async {
    final pc = _pc = await createPeerConnection({
      'iceServers': <Object>[],
      // Waiting for TCP connections makes Windows ask the user about its firewall.
      'tcpCandidatePolicy': 'disabled',
    });
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete && !_gathered.isCompleted) _gathered.complete();
    };
    pc.onIceConnectionState = (s) {
      _lost?.cancel();
      switch (s) {
        case RTCIceConnectionState.RTCIceConnectionStateFailed || RTCIceConnectionState.RTCIceConnectionStateClosed:
          _end();
        case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
          // The Wi-Fi may only have skipped a beat, or the other device sleeps: one that is back soon takes all that was sent meanwhile.
          _lost = Timer(const Duration(seconds: 40), _end);
        default:
      }
      if (!_closed) onQuiet?.call(s == RTCIceConnectionState.RTCIceConnectionStateDisconnected);
    };
    return pc;
  }

  void _use(RTCDataChannel c) {
    _channel = c;
    c.onMessage = (m) {
      moved++;
      onText?.call(m.text);
    };
    void state(RTCDataChannelState? s) {
      if (s == RTCDataChannelState.RTCDataChannelOpen) onOpen?.call();
      if (s == RTCDataChannelState.RTCDataChannelClosed) _end();
    }

    c.onDataChannelState = state;
  }

  /// The description with all the ways to reach this device in it, so that it takes only one message.
  Future<String> _say(RTCPeerConnection pc, RTCSessionDescription d) async {
    await pc.setLocalDescription(d);
    await _gathered.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    return (await pc.getLocalDescription())!.sdp!;
  }

  @override
  Future<String> offer() async {
    final pc = await _make();
    _use(await pc.createDataChannel('paperdesk', RTCDataChannelInit()));
    return _say(pc, await pc.createOffer());
  }

  @override
  Future<String> answer(String offer) async {
    final pc = await _make();
    pc.onDataChannel = _use;
    await pc.setRemoteDescription(RTCSessionDescription(offer, 'offer'));
    return _say(pc, await pc.createAnswer());
  }

  @override
  Future<void> accept(String answer) => _pc!.setRemoteDescription(RTCSessionDescription(answer, 'answer'));

  /// What is sent waits in the library's buffer of 16 MB until the other side has it. What no longer fits is lost, and in the installed apps
  /// the library does not say so. So no more than a small part of it is ever filled.
  static const _most = 1 << 17;
  final _waiting = Queue<String>();
  bool _sending = false;
  int _since = 0;
  Completer<void>? _free;

  @override
  Future<void> room() => _sending ? (_free ??= Completer()).future : Future.value();

  @override
  void send(String text) {
    _waiting.add(text);
    if (!_sending) _sendAll();
  }

  Future<int> _full() async => await _channel?.getBufferedAmount() ?? 0;

  Future<void> _sendAll() async {
    _sending = true;
    try {
      while (_waiting.isNotEmpty) {
        final text = _waiting.removeFirst();
        await _channel?.send(RTCDataChannelMessage(text));
        if ((_since += text.length) < _most) continue;
        _since = 0;
        for (var full = await _full(); full > _most;) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          final now = await _full();
          if (now < full) moved++;
          full = now;
        }
      }
    } catch (_) {
      _end();
    }
    _sending = false;
    _free?.complete();
    _free = null;
  }

  void _end() {
    if (_closed) return;
    close();
    onClosed?.call();
  }

  @override
  void close() {
    _closed = true;
    _lost?.cancel();
    _waiting.clear();
    final pc = _pc;
    _pc = _channel = null;
    pc?.close().whenComplete(pc.dispose).ignore();
  }
}
