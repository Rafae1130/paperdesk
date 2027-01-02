import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/core/pdf_contents.dart';
import 'package:paperdesk/core/remote.dart';
import 'package:paperdesk/core/store.dart';
import 'package:paperdesk/core/timings.dart';
import 'package:paperdesk/live/live_papers.dart';
import 'package:paperdesk/live/wire.dart';

import 'fake_remote.dart';
import 'sync_support.dart';

/// The network that the devices are in. Lines exist only inside it.
class Net {
  final ends = <String, FakeWire>{};
  final up = <FakeWire>{};
  int made = 0;
  bool together = true;
  FakeWire wire() => FakeWire(this, 'end${made++}');

  /// A tablet was put to sleep: its lines are dead, and only the other side notices.
  void cut(FakeWire w) => w.dead = true;

  /// A tablet fell asleep for a moment: what is sent waits until [wake].
  void sleep() {
    for (final w in up) {
      w
        ..held = []
        ..onQuiet?.call(true);
    }
  }

  void wake() {
    for (final w in up) {
      final held = w.held!;
      w
        ..held = null
        ..onQuiet?.call(false);
      held.forEach(w.send);
    }
  }

  /// The Wi-Fi is gone, and everybody notices.
  void part() {
    together = false;
    for (final w in up.toList()) {
      w.closed = true;
      up.remove(w);
      scheduleMicrotask(() => w.onClosed?.call());
    }
  }
}

class FakeWire extends Wire {
  FakeWire(this.net, this.id);
  final Net net;
  final String id;
  FakeWire? other;
  bool closed = false, dead = false;

  final sent = <String>[];
  List<String>? held;
  int get pings => sent.where((t) => t == '.{"t":"ping"}').length;

  /// While the Wi-Fi is slow: what is sent piles up, and arrives late.
  Completer<void>? busy;
  Duration? late;

  @override
  Future<void> room() => busy?.future ?? Future.value();

  @override
  Future<String> offer() async {
    net.ends[id] = this;
    return 'offer $id';
  }

  @override
  Future<String> answer(String offer) async {
    net.ends[id] = this;
    other = net.ends[offer.split(' ').last];
    return 'answer $id';
  }

  @override
  Future<void> accept(String answer) async {
    final o = net.ends[answer.split(' ').last]!;
    if (!net.together || o.closed) return;
    other = o;
    o.other = this;
    net.up.addAll([this, o]);
    scheduleMicrotask(() {
      onOpen?.call();
      o.onOpen?.call();
    });
  }

  @override
  void send(String text) {
    expect(text.length, lessThan(16000), reason: 'longer messages do not get through everywhere');
    if (held case final h?) return h.add(text);
    final o = other!;
    sent.add(text);
    if (dead || o.dead) return;
    final there = utf8.decode(utf8.encode(text)); // what a browser does with half an emoji, too
    void arrive() => o.closed ? null : o.onText?.call(there);
    late == null ? scheduleMicrotask(arrive) : Timer(late!, arrive);
  }

  @override
  void close() {
    if (closed) return;
    closed = true;
    net.up.remove(this);
    final o = other;
    if (o == null || o.closed || dead || o.dead) return;
    scheduleMicrotask(() {
      if (o.closed) return;
      o.close();
      o.onClosed?.call();
    });
  }
}

class Live {
  Live(this.d, this.net) {
    live = LivePapers(
      d.store,
      wire: net.wire,
      name: 'name of ${d.name}',
      hurry: () => hurries++,
      now: () => clock,
      carryAfter: wait,
    );
    d.engine.onLive = live.heard;
    live.begin(d.remote);
    addTearDown(live.dispose);
  }
  static DateTime clock = DateTime(2027);
  static Duration wait = const Duration(seconds: 30);
  final Device d;
  final Net net;
  late final LivePapers live;
  int hurries = 0;
  Store get store => d.store;
  List<String> get found => [for (final x in live.devices) '${x.name} ${x.state.name}'];
}

/// Everybody looks into the cloud, a few times over.
Future<void> rounds(List<Live> all, [int n = 5]) async {
  for (var i = 0; i < n; i++) {
    for (final l in all) {
      await pumpEventQueue();
      await l.d.engine.sync();
    }
    await pumpEventQueue();
    Live.clock = Live.clock.add(const Duration(seconds: 1));
  }
}

Map<String, Object?> ink(String text) => {'type': 'note', 'text': text};

void main() {
  late FakeCloud cloud;
  late Net net;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('live');
    cloud = FakeCloud();
    net = Net();
    Live.wait = const Duration(seconds: 30);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// Devices that all have the paper "p" and have heard of it through the cloud.
  Future<(List<Live>, List<String>)> devices(int n) async {
    final all = [for (var i = 0; i < n; i++) Live(Device('d$i', cloud), net)];
    all.first.d.add('p');
    for (final l in all) {
      await l.d.engine.sync();
    }
    return (all, [for (final l in all) l.store.docs().single.id]);
  }

  test('two devices with a paper open find each other, and a mark arrives without the cloud', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    expect([a.live.connected, b.live.connected], [1, 1]);
    expect(a.found, ['name of d1 connected']);
    expect(b.found, ['name of d0 connected']);

    final before = cloud.logLength;
    a.store.put(pa, 'm1', ink('from a'));
    b.store.put(pb, 'm2', ink('from b'));
    await pumpEventQueue();
    expect(b.store.rec(pb, 'm1')?.data, ink('from a'));
    expect(a.store.rec(pa, 'm2')?.data, ink('from b'));
    a.store.put(pa, 'm2', null);
    await pumpEventQueue();
    expect(b.store.rec(pb, 'm2')!.deleted, isTrue);
    expect(cloud.logLength, before);

    // The cloud says the same later, and nobody sends the marks of the other.
    await rounds([a, b], 2);
    expect(a.d.visible(), b.d.visible());
    expect(b.store.doc(pb)!.pending, isFalse);
  });

  test('what came from the other is not sent back', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    final texts = <String>[];
    for (final w in net.up.toList()) {
      final was = w.onText!;
      w.onText = (t) {
        if (t.contains('marks')) texts.add(t);
        was(t);
      };
    }
    a.store.put(pa, 'm1', ink('x'));
    await pumpEventQueue();
    expect(texts, hasLength(1));
    expect(b.store.rec(pb, 'm1'), isNotNull);
  });

  test('what was written before there was a line follows when there is one, also a very long mark', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    a.store.put(pa, 'long', ink('ü' * 50000));
    for (var i = 0; i < 120; i++) {
      a.store.put(pa, 'n$i', ink('$i'));
    }
    b.store.put(pb, 'mine', ink('b'));
    b.d.engine.sync().ignore();
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    expect(a.live.connected, 1);
    expect(b.store.rec(pb, 'long')?.data, ink('ü' * 50000));
    expect(b.store.marks(pb), 122);
    expect(a.store.marks(pa), 122);
  });

  test('a paper that is opened later is brought up to date over the line', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    a.live.search();
    b.live.search();
    await rounds([a, b]);
    expect(a.live.connected, 1);
    a.store.restate(pa, a.store.put(pa, 'm', ink('1')));
    await pumpEventQueue();
    b.live.opened(pb);
    await pumpEventQueue();
    expect(b.store.rec(pb, 'm')?.data, ink('1'));
  });

  test('many older marks go one portion after the other, as fast as the line takes them', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    a.live.search();
    b.live.search();
    await rounds([a, b]);
    final slow = Completer<void>();
    for (final w in net.up) {
      w.dead = true;
    }
    for (var i = 0; i < 200; i++) {
      a.store.put(pa, 'n$i', ink('$i'));
    }
    await pumpEventQueue();
    for (final w in net.up) {
      w
        ..dead = false
        ..busy = slow;
    }
    int portions() => [for (final w in net.up) ...w.sent.where((t) => t.contains('"t":"marks"'))].length;
    final before = portions();
    b.live.opened(pb);
    await pumpEventQueue();
    expect((portions() - before, b.store.marks(pb)), (1, 40));
    b.live
      ..closed(pb)
      ..opened(pb);
    await pumpEventQueue();
    expect(portions() - before, 1, reason: 'asked for again, it waits for its turn');
    slow.complete();
    await pumpEventQueue();
    expect((portions() - before, b.store.marks(pb)), (5 + 4, 200), reason: 'the second time without the first portion');
  });

  test('a line that is slow to answer is kept as long as something gets through', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    final up = net.up.toList(), made = net.made;
    for (final w in up) {
      w.late = const Duration(milliseconds: 1300);
    }
    final moving = Timer.periodic(const Duration(milliseconds: 500), (_) {
      for (final w in up) {
        w.moved++;
      }
    });
    addTearDown(moving.cancel);
    await a.live.woken();
    expect((a.live.connected, net.made, up.any((w) => w.closed)), (1, made, false));
  });

  test('the button finds a device that has only its library open', () async {
    final ([a, b], _) = await devices(2);
    await rounds([a, b], 2);
    expect(cloud.count(RemoteKind.live), 0);
    a.live.search();
    await rounds([a, b]);
    expect([a.live.connected, b.live.connected], [1, 1]);
    b.live.search();
    await rounds([a, b]);
    expect([a.live.connected, b.live.connected], [1, 1]);
  });

  test('on Android the app may see the state of the network, or WebRTC ends it', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>'));
  });

  test('three devices', () async {
    final (all, ids) = await devices(3);
    for (final (i, l) in all.indexed) {
      l.live.opened(ids[i]);
      await rounds(all, 2);
    }
    await rounds(all);
    expect([for (final l in all) l.live.connected], [2, 2, 2]);
    all[1].store.put(ids[1], 'm', ink('1'));
    await pumpEventQueue();
    expect([for (final (i, l) in all.indexed) l.store.rec(ids[i], 'm')?.data], List.filled(3, ink('1')));
    // One goes and comes back; the line between the two others stays.
    final kept = net.made;
    all[2].live.search();
    await rounds(all);
    expect([for (final l in all) l.live.connected], [2, 2, 2]);
    expect(net.made - kept, lessThanOrEqualTo(4));
  });

  test('a tablet that slept finds the others again', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    net.up.toList().forEach(net.cut);
    a.store.put(pa, 'm', ink('while it slept'));
    await Future.wait([b.live.woken(), a.live.woken()]);
    Live.clock = Live.clock.add(const Duration(minutes: 1));
    a.live.search();
    b.live.search();
    await rounds([a, b]);
    expect([a.live.connected, b.live.connected], [1, 1]);
    expect(b.store.rec(pb, 'm')?.data, ink('while it slept'));
  });

  /// Two devices that are connected: the one that calls comes first.
  Future<(List<Live>, List<FakeWire>, Map<Live, String>)> connected() async {
    final (all, ids) = await devices(2);
    for (final (i, l) in all.indexed) {
      l.live.opened(ids[i]);
    }
    final papers = {for (final (i, l) in all.indexed) l: ids[i]};
    await rounds(all);
    expect([for (final l in all) l.live.connected], [1, 1]);
    all.sort((a, b) => a.store.device.compareTo(b.store.device));
    return (all, net.up.toList(), papers);
  }

  for (final calls in [true, false]) {
    final who = calls ? 'calls' : 'is called';
    for (final atOnce in [true, false]) {
      test('a tablet that $who slept so long that the other gave the line up, and hears of that '
          '${atOnce ? 'while' : 'after'} it asks the old line', () async {
        final (all, ends, _) = await connected();
        final [tablet, pc] = calls ? all : all.reversed.toList();
        ends.forEach(net.cut);
        ends[calls ? 1 : 0].onClosed!();
        Live.clock = Live.clock.add(const Duration(minutes: 1));
        await rounds([pc], 2);
        expect(pc.live.connected, 0);
        Live.clock = Live.clock.add(const Duration(minutes: 1));
        final woken = tablet.live.woken();
        if (!atOnce) await woken;
        await tablet.d.engine.sync();
        await woken;
        for (var i = 0; i < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 1600));
          await rounds(all, 4);
        }
        expect([for (final l in all) l.live.connected], [1, 1]);
      });
    }

    test('a tablet that $who finds its line dead while the other still waits for it', () async {
      final (all, ends, _) = await connected();
      final [tablet, pc] = calls ? all : all.reversed.toList();
      ends.forEach(net.cut);
      ends[calls ? 1 : 0].onQuiet!(true);
      Live.clock = Live.clock.add(const Duration(minutes: 1));
      await tablet.live.woken();
      // Without asking the dead line again, which would take a second and a half.
      await rounds([tablet, pc], 4);
      expect([for (final l in all) l.live.connected], [1, 1]);
      expect(pc.hurries + tablet.hurries, lessThanOrEqualTo(6));
    });
  }

  test(
    'a device that is asleep does not count as connected, holds nothing up, and gets all of it when it wakes',
    () async {
      final ([a, b], ends, papers) = await connected();
      net.sleep();
      expect(
        [a.live.connected, a.found],
        [
          0,
          ['name of ${b.d.name} connecting'],
        ],
      );
      a.store.put(papers[a]!, 'm1', ink('1'));
      a.store.put(papers[a]!, 'm2', ink('2'));
      await a.d.engine.sync();
      expect(a.store.doc(papers[a]!)!.pending, isFalse);
      expect(
        [
          for (final f in cloud.notes)
            for (final r in f['records']! as List) (r as Map)['id'],
        ],
        ['m1', 'm2'],
      );
      expect(b.store.marks(papers[b]!), 0);
      final before = cloud.logLength;
      net.wake();
      await pumpEventQueue();
      expect(b.store.marks(papers[b]!), 2);
      expect([a.live.connected, b.live.connected, net.up.length, net.up.containsAll(ends)], [1, 1, 2, true]);
      expect(cloud.logLength, before);
    },
  );

  test('pings follow a mark until one is answered, and then it is silent', () async {
    final ([a, b], [end, _], papers) = await connected();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final before = end.pings;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(end.pings, before, reason: 'nobody writes');

    a.store.put(papers[a]!, 'm1', ink('1'));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(end.pings - before, 1);

    // While the pen moves, the next point shows that one is missing.
    final drawing = end.pings;
    for (var i = 0; i < 20; i++) {
      a.live.draw(papers[a]!, {'id': 'ink', 'n': i});
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(end.pings - drawing, lessThan(5));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(end.pings - drawing, inInclusiveRange(1, 6), reason: 'it rests');

    // Answers take a while: several marks in a row have the same pings.
    end.other!.late = const Duration(milliseconds: 300);
    final slow = end.pings;
    for (var i = 0; i < 10; i++) {
      a.store.put(papers[a]!, 'n$i', ink('1'));
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(end.pings - slow, inInclusiveRange(3, 20));
    expect(b.store.marks(papers[b]!), 11);

    end.dead = true;
    final dead = end.pings;
    for (var i = 0; i < 5; i++) {
      a.store.put(papers[a]!, 'o$i', ink('1'));
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    expect(end.pings - dead, inInclusiveRange(50, 100), reason: 'without an answer it stops after two seconds');
  });

  test('the pings tell how long the way to the other device and back takes', () async {
    Timings.on = true;
    addTearDown(() {
      Timings.on = false;
      Timings.trips.clear();
    });
    final ([a, _], [end, _], papers) = await connected();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    Timings.trips.clear();
    end.late = const Duration(milliseconds: 50);
    a.store.put(papers[a]!, 'm1', ink('1'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(Timings.trips.single, inInclusiveRange(49, 120));
  });

  test('on different networks the cloud does it alone, without endless attempts', () async {
    net.together = false;
    final ([a, b], [pa, pb]) = await devices(2);
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    final before = cloud.logLength;
    await rounds([a, b], 20);
    expect(cloud.logLength, before);
    expect([a.live.connected, b.live.connected], [0, 0]);
    a.store.put(pa, 'm', ink('1'));
    await rounds([a, b], 2);
    expect(b.store.rec(pb, 'm')?.data, ink('1'));
  });

  test('a mark is sent to the cloud by the one that got it, if the one that made it is gone', () async {
    Live.wait = Duration.zero;
    final ([a, b, c], [pa, pb, pc]) = await devices(3);
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    a.store.put(pa, 'm1', ink('1'));
    a.store.put(pa, 'm2', ink('2'));
    await pumpEventQueue();
    b.store.put(pb, 'm2', ink('two')); // changed since, so that is B's own
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(b.store.doc(pb)!.pending, isTrue);
    await b.d.engine.sync();
    await c.d.engine.sync();
    expect([c.store.rec(pc, 'm1')?.data, c.store.rec(pc, 'm2')?.data], [ink('1'), ink('two')]);
    expect(c.store.rec(pc, 'm1')!.author, a.store.device);

    List<String> inFile(Live l) => [
      for (final f in cloud.notes.where((f) => f['device'] == l.store.device))
        for (final r in f['records']! as List) (r as Map)['id'] as String,
    ];
    expect(inFile(b)..sort(), ['m1', 'm2']);
    // Once it is in its maker's own file, it need not be in this one.
    await rounds([a, b], 2);
    b.store.put(pb, 'm3', ink('3'));
    await b.d.engine.sync();
    expect(inFile(a), contains('m1'));
    expect(inFile(b)..sort(), ['m2', 'm3']);
    expect(b.store.carrying, isEmpty);
  });

  test('marks that their maker sends are not sent twice', () async {
    Live.wait = const Duration(milliseconds: 300);
    final ([a, b], [pa, pb]) = await devices(2);
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    a.store.put(pa, 'm1', ink('1'));
    await rounds([a, b], 2);
    expect(b.store.carrying, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(b.store.doc(pb)!.pending, isFalse);
  });

  test('half an emoji never travels alone', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    for (final shift in ['', 'x']) {
      a.store.put(pa, 'm$shift', ink('$shift${'😀' * 20000}'));
      await pumpEventQueue();
      expect(b.store.rec(pb, 'm$shift')?.data, ink('$shift${'😀' * 20000}'));
    }
  });

  test('a device that was on another network is found when it wakes here', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    net.together = false;
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    net.together = true;
    Live.clock = Live.clock.add(const Duration(hours: 1));
    for (final l in [a, b]) {
      await l.live.woken();
      await rounds([a, b]);
      expect([a.live.connected, b.live.connected], [1, 1], reason: l.d.name);
      net.part();
      await rounds([a, b]);
      expect(a.live.connected, 0);
      net.together = true;
      Live.clock = Live.clock.add(const Duration(hours: 1));
    }
  });

  test('a paper opened again looks again, if nobody was found', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    net.together = false;
    a.live.opened(pa);
    b.live.opened(pb);
    await rounds([a, b]);
    for (final p in net.ends.values.toList()) {
      p.onClosed?.call(); // given up
    }
    net.together = true;
    Live.clock = Live.clock.add(const Duration(minutes: 2));
    await rounds([a, b], 2);
    expect(a.live.connected, 0);
    b.live.closed(pb);
    b.live.opened(pb);
    await rounds([a, b]);
    expect([a.live.connected, b.live.connected], [1, 1]);
    // And not when somebody is there.
    final before = cloud.logLength;
    a.live.closed(pa);
    a.live.opened(pa);
    await rounds([a, b], 2);
    expect(cloud.logLength, before);
  });

  test('one that waited all night is found in the morning, whichever it was', () async {
    final (all, ids) = await devices(2);
    for (final (first, second) in [(0, 1), (1, 0)]) {
      all[first].live.opened(ids[first]);
      await rounds([all[first]]);
      Live.clock = Live.clock.add(const Duration(hours: 14));
      all[second].live.opened(ids[second]);
      if (first == 1) all[second].live.search();
      await rounds(all);
      expect([for (final l in all) l.live.connected], [1, 1]);
      net.part();
      await rounds(all);
      net.together = true;
    }
  });

  test('a paper opened again after a day looks again too, and the cloud is not written each time', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    for (final (late, doc) in [(a, pa), (b, pb)]) {
      net.together = false;
      a.live.opened(pa);
      b.live.opened(pb);
      await rounds([a, b]);
      for (final p in net.ends.values.toList()) {
        p.onClosed?.call();
      }
      net.together = true;
      Live.clock = Live.clock.add(const Duration(hours: 20));
      await rounds([a, b], 2);
      expect(a.live.connected, 0);
      late.live.closed(doc);
      late.live.opened(doc);
      await rounds([a, b]);
      expect([a.live.connected, b.live.connected], [1, 1], reason: 'opened again on ${late.d.name}');
      net.part();
      await rounds([a, b]);
    }
    net.together = false;
    Live.clock = Live.clock.add(const Duration(hours: 20));
    a.live.opened(pa);
    await rounds([a], 2);
    final before = cloud.logLength;
    for (var i = 0; i < 4; i++) {
      a.live.opened(pa);
      await rounds([a], 2);
    }
    expect(cloud.logLength, before);
  });

  test('its note says which marked PDFs it reads, so that none waits for a device that only the line knows', () async {
    final ([a, b], [pa, _]) = await devices(2);
    a.live.opened(pa);
    await pumpEventQueue();
    final note = utf8.encode(
      jsonEncode({
        'v': 1,
        'device': 'zz',
        'name': 'third',
        'session': 's',
        'reads': PdfContents.reads,
        'at': 0,
        'to': <String, Object?>{},
      }),
    );
    b.live.heard(note);
    expect(b.store.devices()['zz'], PdfContents.reads);
    await rounds([a, b], 2);
    expect(b.store.devices()[a.store.device], PdfContents.reads);
  });

  test('a line that only one side knows to be dead is made anew', () async {
    final ([a, b], [pa, pb]) = await devices(2);
    a.live.opened(pa);
    b.live.opened(pb);
    for (final l in [a, b]) {
      await rounds([a, b]);
      expect([a.live.connected, b.live.connected], [1, 1]);
      net.up.toList().forEach(net.cut);
      Live.clock = Live.clock.add(const Duration(minutes: 1));
      await l.live.woken();
      for (var i = 0; i < 3; i++) {
        await rounds([a, b], 2);
        await Future<void>.delayed(const Duration(milliseconds: 1600));
      }
      await rounds([a, b]);
      expect([a.live.connected, b.live.connected], [1, 1], reason: 'seen by ${l.d.name}');
    }
  });

  test('old and strange notes are passed over', () async {
    final ([a, b], [pa, _]) = await devices(2);
    b.live.search();
    await rounds([b], 2);
    Live.clock = Live.clock.add(const Duration(days: 2));
    a.live.opened(pa);
    await rounds([a], 2);
    expect(net.made, 0);
    a.live.heard(utf8.encode('{"v":2,"device":"x"}'));
    a.live.heard([1, 2, 255]);
    a.live.heard(utf8.encode('{"v":1,"device":"x"}'));
    expect(a.found, ['name of d1 away']);
  });

  test('its file in the cloud is made once, and again when somebody deletes it', () async {
    final ([a, b], [pa, _]) = await devices(2);
    a.live.opened(pa);
    await rounds([a, b], 2);
    expect(cloud.count(RemoteKind.live), 2); // the other answers
    for (var i = 0; i < 3; i++) {
      Live.clock = Live.clock.add(const Duration(minutes: 1));
      a.live.search();
      await rounds([a, b], 2);
    }
    expect(cloud.count(RemoteKind.live), 2);
    cloud.deleteForever(a.store.kv('live_file')!);
    Live.clock = Live.clock.add(const Duration(minutes: 1));
    a.live.search();
    await rounds([a, b], 2);
    expect(cloud.count(RemoteKind.live), 2);
  });
}
