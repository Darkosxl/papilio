import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:papilio/data/api.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/events.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/words.dart';

import 'stage.dart' show Box, TestPhone, paired;

Json piece(String id, {String? vote, bool read = false, String rev = 'r1'}) => {
      'id': id, 'kind': 'essay', 'source': 'Paul Graham', 'title': 'Title $id', 'url': 'https://example.org/$id', //
      'wing': {'u': List.filled(10, .5), 'kind': 'essay', 'size': 1}, 'read': read, 'vote': vote, 'text': 'full', 'rev': rev,
    };

/// A small server with API.md's behaviour, and a switch for the connection.
class Server {
  bool up = true, knowsKey = true;
  int eventsStatus = 200;
  List<Json> items = [piece('a'), piece('b')], flowers = [];
  final List<Json> got = [], visits = [], seen = [];
  int historyStatus = 200;

  /// It takes the history, but the connection breaks before it says so.
  bool loseAnswer = false;
  final List<String> asked = [];
  final Map<String, String> _latest = {};
  String? refuse;

  /// A whole history call with this piece in it is a 400.
  String? poison;

  /// A whole events call with this value in it is a 400.
  String? poisonVote;

  /// These paths never answer, or answer with something that is no list.
  final Set<String> silent = {}, nonsense = {};

  /// How many records each history call had.
  final List<int> sizes = [];
  String pdf = '';

  late final client = MockClient((r) async {
    if (!up) throw const SocketException('no connection');
    asked.add('${r.method} ${r.url.path}');
    if (r.url.path == '/v1/pair') {
      final ok = (jsonDecode(r.body) as Json)['code'] == 'good';
      return ok ? _json({'token': 'new'}) : _json({'error': {'code': 'bad_code'}}, 403);
    }
    if (silent.contains(r.url.path)) return Completer<http.Response>().future;
    if (nonsense.contains(r.url.path)) return _json({'accepted': 3, 'rejected': 'x'});
    if (!knowsKey || r.headers['authorization'] == null) return _json({'error': {'code': 'no_key'}}, 401);
    switch (r.url.path) {
      case '/v1/morning':
        final tag = '"${jsonEncode(items).hashCode}"';
        if (r.headers['if-none-match'] == tag) return http.Response('', 304);
        return _json({'date': '2026-12-28', 'today': '2026-12-28', 'ready': true, 'ready_at': null, 'items': items}, 200, tag);
      case '/v1/garden':
        return _json({'flowers': flowers, 'learned': [], 'check': null});
      case '/v1/events':
        if (eventsStatus != 200) return _json({'error': {'code': 'bad_request'}}, eventsStatus);
        final all = ((jsonDecode(r.body) as Json)['events'] as List).cast<Json>();
        if (poisonVote != null && all.any((e) => e['value'] == poisonVote)) return _json({'error': {'code': 'bad_request'}}, 400);
        final ok = all.where((e) => refuse == null || e['piece'] != refuse).toList();
        got.addAll(ok);
        for (final e in ok) {
          // the latest time wins, in whatever order they arrive
          final key = '${e['type']} ${e['piece']}', at = e['at'] as String;
          if (at.compareTo(_latest[key] ?? '') < 0) continue;
          _latest[key] = at;
          for (final i in items) {
            if (i['id'] == e['piece'] && e['type'] != 'finished') i[e['type'] as String] = e['value'];
          }
        }
        return _json({
          'accepted': [for (final e in ok) e['id']],
          'rejected': [for (final e in all) if (!ok.contains(e)) {'id': e['id'], 'code': 'unknown_piece'}],
        });
    }
    if (r.url.path == '/v1/history') {
      if (historyStatus != 200) return _json({'error': {'code': 'bad_request'}}, historyStatus);
      final j = jsonDecode(r.body) as Json;
      final v = (j['visits'] as List).cast<Json>(), s = (j['seen'] as List).cast<Json>();
      sizes.add(v.length + s.length);
      if (v.any((x) => x['piece'] == poison)) return _json({'error': {'code': 'bad_request'}}, 400);
      visits.addAll(v);
      seen.addAll(s);
      if (loseAnswer) throw const SocketException('gone');
      for (final i in items) {
        for (final x in v.where((x) => x['piece'] == i['id'])) {
          i.addAll({'read': true, 'place': x['place'] ?? i['place'], 'progress': math.max(i['progress'] as int? ?? 0, x['furthest'] as int)});
        }
      }
      return _json({
        'accepted': [for (final x in v) if (x['piece'] != refuse) x['id'], for (final x in s) '${x['morning']}/${x['piece']}'],
        'rejected': [for (final x in v) if (x['piece'] == refuse) {'id': x['id'], 'code': 'unknown_piece'}],
      });
    }
    if (r.url.path.endsWith('/pdf')) return http.Response(pdf, 200);
    if (r.url.path.startsWith('/v1/pieces/')) {
      final id = Uri.decodeComponent(r.url.pathSegments.last);
      final rev = items.where((i) => i['id'] == id).firstOrNull?['rev'] as String? ?? 'r1';
      if (id == 'old') return _json({'error': {'code': 'gone', 'piece': piece('old')}}, 410);
      return _json({...piece(id, rev: rev), 'body': [{'b': 'p', 't': [{'t': 'Text.'}]}], 'images': ['/v1/media/$id.png']});
    }
    if (r.url.path.startsWith('/v1/media/')) return http.Response.bytes([1, 2, 3], 200);
    return _json({'error': {'code': 'not_found'}}, 404);
  });

  static http.Response _json(Json j, [int status = 200, String? tag]) =>
      http.Response(jsonEncode(j), status, headers: {'content-type': 'application/json; charset=utf-8', 'etag': ?tag});
}

void main() {
  late Directory dir;
  late Disk disk;
  setUp(() => disk = Disk(dir = Directory.systemTemp.createTempSync('papilio')));
  tearDown(() => dir.deleteSync(recursive: true));

  Library open(Server s, [Box? box]) {
    final l = Library(disk: disk, keys: box ?? Box(paired), client: s.client, phone: TestPhone());
    addTearDown(l.dispose);
    return l;
  }

  // lets the calls started in the background finish
  Future<void> settle() => Future.delayed(const Duration(milliseconds: 20));

  group('event queue', () {
    test('the latest wins for one piece and type, even when the clock stands still', () {
      final q = EventQueue(disk, now: () => DateTime.utc(2026, 12, 28, 5));
      q.add('vote', 'a', 'love');
      q.add('read', 'a', true);
      q.add('vote', 'b', 'no');
      q.add('vote', 'a', null);
      expect(q.latest('vote', 'a')!.value, isNull);
      expect(q.latest('vote', 'b')!.value, 'no');
      expect(q.pending.map((e) => e.at).toSet(), hasLength(4));
      expect(q.pending.first.at, '2026-12-28T05:00:00.000Z');
    });

    test('has the agreed shape and its own uuid', () {
      final q = EventQueue(disk);
      final v = q.add('vote', 'a', 'love'), s = q.add('subject', 'AI agents', 'less');
      expect(v.json.keys, ['id', 'at', 'type', 'piece', 'value']);
      expect(s.json['subject'], 'AI agents');
      expect(s.json.containsKey('piece'), isFalse);
      expect(v.id, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect(v.id, isNot(s.id));
    });

    test('survives a restart, and an id saved twice counts once', () {
      final e = EventQueue(disk).add('vote', 'a', 'love');
      disk.writeJson('queue.json', [e.json, e.json]);
      final again = EventQueue(disk);
      expect(again.pending.single.id, e.id);
      again.drop(accepted: {e.id});
      expect(EventQueue(disk).pending, isEmpty);
    });
  });

  group('library', () {
    test('a vote made offline shows at once, survives a restart and is sent later', () async {
      final s = Server();
      var l = open(s);
      await l.start();
      await settle();
      s.up = false;
      l.leave(l.open('a', garden: false));
      l.vote('a', 'love');
      await settle();
      expect(l.piece('a')!.vote, 'love');
      expect(l.flowers!.single.id, 'a');
      expect(s.got, isEmpty);

      l = open(s);
      expect(l.morning!.items.first.vote, 'love', reason: 'read from disk, before any connection');
      s.up = true;
      await l.start();
      await settle();
      expect(s.got.map((e) => [e['type'], e['value']]), [['vote', 'love']]);
      expect(l.queue.pending, isEmpty);
      expect(l.piece('a')!.vote, 'love');
      expect(l.piece('a')!.read, isTrue);
    });

    test('after the server took it, it stays without the queue and offline', () async {
      final s = Server();
      final l = open(s);
      await l.start();
      l.vote('b', 'no');
      await settle();
      s.up = false;
      expect(l.queue.pending, isEmpty);
      expect(open(s).morning!.items[1].vote, 'no');
    });

    test('Undo wins over an earlier love', () async {
      final s = Server();
      final l = open(s);
      await l.start();
      s.up = false;
      l.vote('a', 'love');
      l.vote('a', null);
      expect(l.piece('a')!.vote, isNull);
      expect(l.flowers, isEmpty);
    });

    test('refused events are dropped too', () async {
      final s = Server()..refuse = 'a';
      final l = open(s);
      await l.start();
      l.vote('a', 'love');
      await settle();
      expect(l.queue.pending, isEmpty);
      expect(l.piece('a')!.vote, isNull);
    });

    for (final status in [400, 404, 413, 500]) {
      test('a $status drops no vote', () async {
        final s = Server()..eventsStatus = status;
        final l = open(s);
        await l.start();
        l
          ..vote('a', 'love')
          ..less('AI agents', true);
        final did = [for (final e in l.queue.pending) e.json];
        for (var i = 0; i < 12; i++) {
          await l.refresh();
        }
        expect([for (final e in l.queue.pending) e.json], did);
        expect(l.piece('a')!.vote, 'love');
        s.eventsStatus = 200;
        await l.refresh();
        expect(s.got, unorderedEquals(did), reason: 'unchanged');
        expect(l.queue.pending, isEmpty);
      });
    }

    test('one event that always fails does not hold up the others, and is kept', () async {
      final s = Server()..items = [for (var i = 0; i < 12; i++) piece('p$i')];
      final l = open(s);
      await l.start();
      await settle();
      s
        ..up = false
        ..poisonVote = 'no';
      for (var i = 0; i < 12; i++) {
        l.vote('p$i', i == 3 ? 'no' : 'like');
      }
      await settle();
      s.up = true;
      for (var i = 0; i < 12 && s.got.length < 11; i++) {
        await l.refresh();
      }
      expect(s.got, hasLength(11));
      expect(l.queue.pending.single.about, 'p3');
      l.vote('p5', 'love');
      await settle();
      expect(s.got.last['piece'], 'p5', reason: 'a later one passes it at once');
      s.poisonVote = null;
      await l.refresh();
      expect(s.got.last['value'], 'no');
      expect(l.queue.pending, isEmpty);
    });

    test('a later vote that passed a stuck one for the same piece is the one that counts', () async {
      final s = Server()..poisonVote = 'love';
      var l = open(s);
      await l.start();
      l.vote('a', 'love');
      await settle();
      l.vote('a', 'no');
      await settle();
      expect(s.got.single['value'], 'no');
      expect(l.queue.pending.single.value, 'love');
      void check(String when) {
        expect(l.piece('a')!.vote, 'no', reason: when);
        expect(l.flowers, isEmpty, reason: when);
      }

      check('at once');
      l = open(s);
      check('after a restart');
      s.poisonVote = null;
      await l.start();
      await settle();
      expect(l.queue.pending, isEmpty);
      s.up = false;
      l = open(s);
      check('and once the old one is taken too');
    });

    test('a server that cannot take votes does not hold up the morning', () async {
      final s = Server()..eventsStatus = 500;
      final l = open(s);
      l.queue.add('vote', 'a', 'love');
      await l.start();
      expect(l.morning!.items, hasLength(2));
      expect(l.queue.pending, hasLength(1));
    });

    test('401 goes back to pairing and keeps what was not sent', () async {
      final s = Server(), box = Box(paired);
      final l = open(s, box);
      await l.start();
      s.knowsKey = false;
      l.vote('a', 'like');
      await settle();
      expect(l.door, Door.closed);
      expect(box.value, isNull);
      expect(l.queue.pending.single.value, 'like');
      s.knowsKey = true;
      expect(await l.pair('https://p.example/', 'bad'), isNotNull);
      expect(l.door, Door.closed);
      expect(await l.pair('https://p.example/', 'good'), isNull);
      await settle();
      expect(l.door, Door.open);
      expect(s.got.single['value'], 'like');
    });

    test('the day is brought in for offline, and asked for again only with a new rev', () async {
      final s = Server();
      final l = open(s);
      await l.start();
      await settle();
      expect(l.stored('a')!.body, hasLength(1));
      expect(l.pictureNow('/v1/media/b.png'), [1, 2, 3]);
      s.asked.clear();
      await l.refresh();
      await settle();
      expect(s.asked, ['GET /v1/morning', 'GET /v1/garden']);
      s.items = [piece('a', rev: 'r2'), piece('b')];
      s.asked.clear();
      await l.refresh();
      await settle();
      expect(s.asked, contains('GET /v1/pieces/a'));
      expect(l.stored('a')!.rev, 'r2', reason: 'the new text replaced the one on disk');
      expect(s.asked, isNot(contains('GET /v1/pieces/b')));
    });

    test('a new morning clears what he never opened, keeps what he did', () async {
      final s = Server();
      final l = open(s);
      await l.start();
      await settle();
      l.leave(l.open('a', garden: false));
      s.items = [piece('c')];
      await l.refresh();
      await settle();
      expect([l.has('a'), l.has('b'), l.has('c')], [true, false, true]);
      expect(l.pictureNow('/v1/media/b.png'), isNull);
      expect(l.pictureNow('/v1/media/a.png'), isNotNull);
    });

    test('410 leaves the title and the link', () async {
      final s = Server();
      final l = open(s);
      await l.start();
      final p = await l.load('old');
      expect(p!.gone, isTrue);
      expect(p.title, 'Title old');
      expect(p.body, isEmpty);
    });

    test('a PDF is kept once it came, an error page is not, and a new rev fetches it again', () async {
      final s = Server();
      final l = open(s);
      await l.start();
      await settle();
      final p = FullPiece({...l.stored('a')!.json, 'pdf': '/v1/pieces/a/pdf'});
      s.pdf = '<html>';
      expect(await l.pdf(p), isNull);
      s.pdf = '%PDF-1.7 one';
      final path = await l.pdf(p);
      s.up = false;
      expect(await l.pdf(p), path);
      s
        ..up = true
        ..items = [piece('a', rev: 'r2')]
        ..pdf = '%PDF-1.7 two';
      await l.refresh();
      await settle();
      expect(File((await l.pdf(p))!).readAsStringSync(), '%PDF-1.7 two');
    });

    test('the key never leaves for another host', () {
      final c = ApiClient(const Pairing('https://p.example', 't'), Server().client);
      expect(c.get('https://evil.example/x'), throwsA(isA<ApiError>()));
      expect(c.bytes('//evil.example/x'), throwsA(isA<ApiError>()));
      expect(c.bytes('@evil.example/x'), throwsA(isA<ApiError>()));
    });
  });

  test('pairing links', () {
    expect(readPairingLink('papilio://pair?base=https%3A%2F%2Fp.example&code=ab-12'), (base: 'https://p.example', code: 'ab-12'));
    expect(readPairingLink(' https://p.example/x/open#ab-12 '), (base: 'https://p.example/x', code: 'ab-12'));
    expect(readPairingLink('papilio://pair?base=http%3A%2F%2Fp.example&code=x'), isNull);
    expect(readPairingLink('papilio://pair?code=x'), isNull);
    expect(cleanBase('p.example/'), 'https://p.example');
  });

  test('length: pages for papers, else minutes', () {
    String length(String kind, int? pages, int? minutes) => Piece({...piece('a'), 'kind': kind, 'pages': pages, 'minutes': minutes}).length;
    expect(length('arxiv', 13, 34), '13 pages');
    expect(length('arxiv', null, 31), '31 min');
    expect(length('essay', null, 29), '29 min');
    expect(length('arxiv', null, null), '');
  });

  test('abstract: its runs with formulas when they come, else the plain words', () {
    FullPiece full(Json more) => FullPiece({...piece('a'), 'abstract': 'Plain x.', ...more});
    final runs = full({'abstract_t': [{'t': 'With '}, {'tex': r'x^2', 'alt': 'x²'}, {'t': '.'}]}).abstract;
    expect([for (final r in runs) (r.text, r.tex)], [('With ', null), ('x²', r'x^2'), ('.', null)]);
    for (final none in [<String, dynamic>{}, {'abstract_t': null}, {'abstract_t': []}]) {
      expect(full(none).abstract.single.text, 'Plain x.');
    }
    expect(full({'abstract': null}).abstract, isEmpty);
  });

  test("a piece's own line: whole, or cut where it may be, or not at all", () {
    const line = 'Yahoo had two problems Google didn\u2019t: easy money, and "ambivalence" about being a technology company.';
    bool upTo(int n, String s) => s.length <= n;
    // whole when it fits, and then exactly as it came
    expect(fitted(line, [36, 48], (s) => upTo(200, s)), line);
    // else the furthest cut that fits, whatever order they come in
    expect(fitted(line, [48, 36, 10], (s) => upTo(60, s)), 'Yahoo had two problems Google didn\u2019t: easy money\u2026');
    expect(fitted(line, [10, 36, 48], (s) => upTo(40, s)), 'Yahoo had two problems Google didn\u2019t\u2026');
    // a cut that lands behind the mark loses the mark, not a letter
    expect(fitted(line, [37], (s) => upTo(40, s)), 'Yahoo had two problems Google didn\u2019t\u2026');
    // nothing fits, no cuts, cuts outside the line, no line
    expect(fitted(line, [36], (s) => upTo(20, s)), isNull);
    expect(fitted(line, [], (s) => upTo(60, s)), isNull);
    expect(fitted(line, [0, -3, 400], (s) => upTo(60, s)), isNull);
    expect(fitted(null, [3], (s) => true), isNull);
    expect(fitted('  ', [1], (s) => true), isNull);
    // counted in characters, not in halves of them
    expect(fitted('\u{1D4D0}\u{1D4D1} is a set, and so on and on', [11], (s) => upTo(14, s)), '\u{1D4D0}\u{1D4D1} is a set\u2026');
  });

  test('what a piece says about its line and date', () {
    Piece p(Json more) => Piece({...piece('a'), ...more});
    expect(p({'line': 'did it work', 'cuts': [3, 7.0, 'x']}).line, 'did it work');
    expect(p({'line': 'did it work', 'cuts': [3, 7.0, 'x']}).cuts, [3, 7]);
    expect(p({'line': ' '}).line, isNull);
    expect(p({}).line, isNull);
    expect(p({}).cuts, isEmpty);
    expect(p({'date_by': 'month'}).monthOnly, isTrue);
    expect(p({'date_by': 'day'}).monthOnly, isFalse);
    expect(p({}).monthOnly, isFalse);
  });

  test('sentences', () {
    expect(fullDate(DateTime(2026, 12, 21)), '21 December 2026');
    expect(countLine(12, 2), 'Twelve came overnight. Two from far away.');
    expect(countLine(1, 0), 'One came overnight.');
    expect(countLine(0, 0), 'Nothing came overnight.');
    expect(flowerLine(1), 'One flower');
    expect(flowerLine(9), 'Nine flowers');
    expect(flowerLine(12), 'Twelve flowers');
    expect(flowerLine(13), '13 flowers');
    expect(monthAndYear(DateTime(2010, 8)), 'August 2010');
    final now = DateTime(2026, 12, 28, 6);
    expect(notReadyLine(DateTime(2026, 12, 28, 7), now), "Today's is not here yet. It should be by 07:00.");
    expect(notReadyLine(DateTime(2026, 12, 28, 5), now), "Today's is not here yet.");
    expect(authorLine(['A', 'B', 'C', 'D', 'E', 'F', 'G']), 'A, B, C, D, E, F and 1 more');
  });
}
