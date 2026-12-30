// Sweeping titles away: on the phone alone, and against a server that lays
// swaps over its list as the real one does (server/papilio/db.py, standing).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';

import 'data_test.dart' show piece;
import 'stage.dart' show Box, TestPhone, fixture, paired;

class SwapServer {
  bool up = true;
  int eventsStatus = 200;
  String date = '2026-12-28';
  List<String> first = ['a', 'b', 'c'], spares = ['s1', 's2', 's3', 's4'];

  /// A server from before there were spares.
  bool old = false;
  final List<Json> events = [], visits = [], seen = [];
  final List<String> asked = [], codes = [];
  final Set<String> refuseOnce = {};
  final Map<String, String> votes = {};

  Map<String, String?> get _swaps {
    final sorted = events.where((e) => e['type'] == 'swap').toList()..sort((a, b) => '${a['at']}'.compareTo('${b['at']}'));
    return {for (final e in sorted) e['piece'] as String: e['value'] as String?};
  }

  (List<String>, List<String>) get standing {
    final swaps = {..._swaps}..removeWhere((_, v) => v == null), out = <String>[];
    for (var i in first) {
      while (swaps.containsKey(i)) {
        i = swaps[i]!;
      }
      out.add(i);
    }
    return (out.where((i) => i != '').toList(), spares.where((s) => !out.contains(s) && !swaps.containsKey(s)).toList());
  }

  String? _wrong(Json e) {
    if (e['type'] != 'swap') return null;
    final p = e['piece'], v = e['value'];
    final shown = {...first, ..._swaps.values.whereType<String>(), for (final x in events) x['value']};
    if (!shown.contains(p)) return 'unknown_piece';
    if (v == null || v == '') return null;
    if (refuseOnce.remove(v)) return 'bad_value';
    return spares.contains(v) && !_swaps.entries.any((x) => x.value == v && x.key != p) ? null : 'bad_value';
  }

  Json _piece(String id) => {...piece(id), 'vote': votes[id]};

  late final client = MockClient((r) async {
    if (!up) throw const SocketException('no connection');
    asked.add(r.url.path);
    http.Response json(Json j, [int status = 200]) =>
        http.Response(jsonEncode(j), status, headers: {'content-type': 'application/json; charset=utf-8'});
    final path = r.url.path;
    if (path == '/v1/morning') {
      final (items, left) = standing;
      return json({
        'date': date, 'today': date, 'ready': true, 'ready_at': null, //
        'items': [for (final i in items) _piece(i)],
        if (!old) 'spares': [for (final i in left) _piece(i)],
      });
    }
    if (path == '/v1/garden') return json({'flowers': [], 'learned': [], 'check': null});
    if (path == '/v1/events') {
      if (eventsStatus != 200) return json({'error': {'code': 'x'}}, eventsStatus);
      final yes = [], no = [];
      for (final e in ((jsonDecode(r.body) as Json)['events'] as List).cast<Json>()) {
        final bad = _wrong(e);
        if (bad == null) {
          events.add(e);
          if (e['type'] == 'vote') votes[e['piece'] as String] = '${e['value']}';
          yes.add(e['id']);
        } else {
          codes.add(bad);
          no.add({'id': e['id'], 'code': bad});
        }
      }
      return json({'accepted': yes, 'rejected': no});
    }
    if (path == '/v1/history') {
      final j = jsonDecode(r.body) as Json, v = (j['visits'] as List).cast<Json>(), s = (j['seen'] as List).cast<Json>();
      visits.addAll(v);
      seen.addAll(s);
      return json({'accepted': [for (final x in v) x['id'], for (final x in s) '${x['morning']}/${x['piece']}'], 'rejected': []});
    }
    if (path.startsWith('/v1/media/')) return http.Response.bytes([1, 2, 3], 200);
    final id = r.url.pathSegments.last;
    return json({..._piece(id), 'body': [{'b': 'p', 't': [{'t': 'Text of $id.'}]}], 'images': ['/v1/media/$id.png']});
  });
}

void main() {
  late Directory dir;
  late Disk disk;
  late TestPhone phone;
  late SwapServer s;
  setUp(() {
    disk = Disk(dir = Directory.systemTemp.createTempSync('papilio'));
    phone = TestPhone();
    s = SwapServer();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Library library() {
    final l = Library(disk: disk, keys: Box(paired), client: s.client, phone: phone);
    addTearDown(l.dispose);
    return l;
  }

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 30));
  String list(Library l) => l.morning!.items.map((p) => p.id).join(' ');
  String server() => s.standing.$1.join(' ');

  Future<Library> started() async {
    final l = library();
    await l.start();
    await settle();
    return l;
  }

  test('offline: at once, after a restart, and sent later; the server then says the same', () async {
    var l = await started();
    s.up = false;
    expect(l.swap('b'), isTrue);
    expect(list(l), 'a s1 c');
    expect(l.stored('s1')!.body, hasLength(1), reason: 'its text was here before');
    expect(l.pictureNow('/v1/media/s1.png'), isNotNull);
    expect(l.swap('nobody'), isFalse);
    await settle();
    l = library();
    expect(list(l), 'a s1 c');
    expect(server(), 'a b c');
    s.up = true;
    await l.start();
    await settle();
    expect(s.events.map((e) => [e['type'], e['piece'], e['value']]), [['swap', 'b', 's1']]);
    expect(l.queue.pending, isEmpty);
    expect([list(l), server()], ['a s1 c', 'a s1 c']);
    s.up = false;
    expect(list(library()), 'a s1 c', reason: 'without the queue too');
  });

  test('a chain of three, undone from its end, with and without the server in between', () async {
    for (final online in [true, false]) {
      disk = Disk(dir..deleteSync(recursive: true));
      s = SwapServer();
      var l = await started();
      s.up = online;
      l.swap('b');
      await settle();
      l.swap('s1');
      await settle();
      l.swap('s2');
      await settle();
      expect(list(l), 'a s3 c');
      expect(l.undoSwap('b'), isFalse, reason: 'the later ones first');
      expect(l.undoSwap('s1'), isFalse);
      l = library(); // the app was away in between
      unawaited(l.start());
      await settle();
      expect(l.undoSwap('s2'), isTrue);
      expect(list(l), 'a s2 c');
      expect(l.undoSwap('s1'), isTrue);
      expect(l.undoSwap('b'), isTrue);
      expect(l.undoSwap('b'), isFalse);
      expect(list(l), 'a b c');
      expect(l.swap('a'), isTrue);
      expect(list(l), 's1 b c', reason: 'the spares are back, in their order');
      await settle();
      s.up = true;
      await l.refresh();
      await settle();
      expect(s.codes, isEmpty, reason: 'the server took every one');
      expect([list(l), server()], ['s1 b c', 's1 b c'], reason: 'online: $online');
    }
  });

  test('a spare that came back is used again for another row', () async {
    final l = await started();
    l.swap('a');
    await settle();
    s.up = false;
    l
      ..undoSwap('a')
      ..swap('b')
      ..swap('a');
    expect(list(l), 's2 s1 c');
    s.up = true;
    await l.refresh();
    await settle();
    expect(s.codes, isEmpty);
    expect([list(l), server()], ['s2 s1 c', 's2 s1 c']);
  });

  test('no spare left: the row closes, and Undo opens it where it was', () async {
    s.spares = ['s1'];
    final l = await started();
    l
      ..swap('b')
      ..swap('a')
      ..swap('s1');
    expect(list(l), 'c');
    await settle();
    expect(s.events.map((e) => e['value']), ['s1', '', '']);
    expect(list(l), 'c');
    expect(l.morning!.came, 3, reason: 'three came, whatever he sweeps');
    expect(library().morning!.came, 3);
    await l.refresh();
    expect(l.morning!.came, 3);
    expect(list(l), 'c');
    expect(l.undoSwap('s1'), isTrue);
    expect(list(l), 's1 c');
    expect(l.undoSwap('a'), isTrue);
    expect(list(l), 'a s1 c');
    l.swap('c');
    expect(list(l), 'a s1');
    await settle();
    expect([server(), s.codes], ['a s1', isEmpty]);
  });

  test('the server refuses the spare: what he swept stays away, with the next one', () async {
    final l = await started();
    s.up = false;
    l.swap('b');
    s
      ..up = true
      ..spares = ['s2', 's3']; // the night has other spares now
    await l.refresh();
    await settle();
    expect(s.codes, ['bad_value']);
    expect(s.events.single['value'], 's2');
    expect([list(l), server()], ['a s2 c', 'a s2 c']);
    expect(l.queue.pending, isEmpty);
  });

  test('refused twice: the server\'s list as it is, no circle', () async {
    final l = await started();
    s.refuseOnce.addAll(['s1', 's2']);
    s.spares = ['s1', 's2'];
    l.swap('b');
    await settle();
    s.refuseOnce.add('s1');
    await l.refresh();
    await settle();
    expect(s.codes.length, lessThanOrEqualTo(2));
    expect(list(l), server());
    expect(l.queue.pending, isEmpty);
  });

  test('after failed calls the swaps still go in their order', () async {
    final l = await started();
    s.eventsStatus = 500;
    l.swap('b');
    await settle();
    l.vote('a', 'like');
    await settle();
    l.swap('s1'); // s1 stands in the server's list only once the first came
    await settle();
    await l.refresh();
    s.eventsStatus = 200;
    for (var i = 0; i < 4; i++) {
      await l.refresh();
    }
    await settle();
    expect(s.codes, isEmpty);
    expect([list(l), server()], ['a s2 c', 'a s2 c']);
  });

  test('another morning begins anew', () async {
    final l = await started();
    l.swap('b');
    await settle();
    s
      ..date = '2026-12-29'
      ..events.clear()
      ..first = ['x', 'y']
      ..spares = ['z'];
    await l.refresh();
    await settle();
    expect(list(l), 'x y');
    expect(l.undoSwap('b'), isFalse);
    expect([l.has('b'), l.has('z')], [false, true], reason: 'texts of yesterday he never opened are gone');
    l.swap('x');
    expect(list(l), 'z y');
  });

  test('spares that never entered the list go two days after their morning, with their pictures', () async {
    final l = await started();
    l
      ..swap('b') // s1 enters the list, and he does not open it
      ..swap('c'); // s2 too, and he opens that
    l.leave(l.open('s2', garden: false));
    await settle();
    String here() => [for (final i in ['s1', 's2', 's3', 's4']) if (l.has(i) && l.pictureNow('/v1/media/$i.png') != null) i].join(' ');
    expect(here(), 's1 s2 s3 s4');
    Future<void> day(String date, List<String> first, List<String> spares) async {
      s
        ..date = date
        ..first = first
        ..spares = spares;
      await l.refresh();
      await settle();
    }

    await day('2026-12-29', ['x'], ['s4', 'z']);
    expect(here(), 's2 s3 s4', reason: 's1 goes as every title of a morning does that he never opened');
    await day('2026-12-30', ['y'], ['z']);
    expect(here(), 's2 s4', reason: 's4 was a spare again yesterday');
    await day('2026-12-31', ['w'], []);
    expect(here(), 's2');
    expect(l.has('z'), isTrue);
    expect(disk.json('spares.json'), {'z': '2026-12-30'});
  });

  test('votes, visits and seen work for a replacement, with its row', () async {
    final l = await started();
    l
      ..swap('b')
      ..saw('s1')
      ..saw('b');
    l.leave(l.open('s1', garden: false));
    l.vote('s1', 'love');
    expect(l.flowers!.map((p) => p.id), ['s1']);
    await settle();
    expect(s.seen.map((x) => [x['piece'], x['position']]), [['s1', 1]]);
    expect(s.visits.map((x) => [x['piece'], x['from'], x['position']]), [['s1', 'morning', 1]]);
    await l.refresh();
    expect(l.morning!.items[1].vote, 'love');
    l.undoSwap('b');
    expect(list(l), 'a b c');
    expect(l.piece('s1')!.vote, 'love', reason: 'a vote stays, also for one that went back to the spares');
  });

  test('on a morning that 1.1 stored without spares nothing can be swept; one with them works offline', () async {
    s.old = true;
    var l = await started();
    s.up = false;
    l = library();
    expect(list(l), 'a b c');
    expect([l.canSwap, l.swap('b')], [false, false]);
    expect(l.queue.pending, isEmpty);
    // 1.1 kept whatever the server sent, spares too, and knew nothing of them
    s
      ..up = true
      ..old = false;
    await l.start();
    await settle();
    expect(disk.has('swaps.json'), isFalse);
    s.up = false;
    l = library();
    expect(l.swap('b'), isTrue);
    expect(list(l), 'a s1 c');
    s.up = true;
    await l.start();
    await settle();
    expect(server(), 'a s1 c');
  });

  test('order of loading; on mobile data a spare has its pictures only once it stands in the list', () async {
    phone.wifi = false;
    final l = await started();
    final got = s.asked.where((p) => p.startsWith('/v1/pieces') || p.startsWith('/v1/media')).toList();
    expect(got, [
      for (final i in ['a', 'b', 'c']) ...['/v1/pieces/$i', '/v1/media/$i.png'],
      for (final i in ['s1', 's2', 's3', 's4']) '/v1/pieces/$i',
    ]);
    s.asked.clear();
    l.swap('b');
    await settle();
    expect(s.asked.where((p) => p.startsWith('/v1/media')), ['/v1/media/s1.png']);
    phone.wifi = true;
    s.asked.clear();
    await l.refresh();
    await settle();
    expect(s.asked.where((p) => p.startsWith('/v1/media')), ['/v1/media/s2.png', '/v1/media/s3.png', '/v1/media/s4.png']);
  });

  const real = '../server/fixtures';
  test('what a morning weighs on the phone', skip: !File('$real/paper.json').existsSync(), () async {
    // only two real texts are at hand: each paper is taken to be as the one,
    // each other piece as the other, by its number of words
    int size(String f) => utf8.encode(jsonEncode(f == 'morning' ? fixture(f, real) : {...fixture(f, real)})).length;
    int pictures(Json p) => [for (final i in p['images'] as List) File('$real/media/${'$i'.split('/').last}')].fold(0, (a, f) => a + (f.existsSync() ? f.lengthSync() : 0));
    final paper = fixture('paper', real), essay = fixture('essay', real), m = fixture('morning', real);
    var text = [0.0, 0.0], pics = [0.0, 0.0];
    for (final (i, part) in ['items', 'spares'].indexed) {
      for (final p in (m[part] as List).cast<Json>()) {
        final like = p['kind'] == 'arxiv' ? paper : essay, name = p['kind'] == 'arxiv' ? 'paper' : 'essay';
        final share = (p['words'] as num? ?? like['words'] as num) / (like['words'] as num);
        text[i] += size(name) * share;
        pics[i] += pictures(like) * share;
      }
    }
    String mb(double b) => (b / 1e6).toStringAsFixed(1);
    debugPrint('twelve: texts ${mb(text[0])} MB, pictures ${mb(pics[0])} MB; thirty: texts ${mb(text[1])} MB, pictures ${mb(pics[1])} MB');
  });
}

