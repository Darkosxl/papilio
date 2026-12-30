// A list that stays over days, or is only topped up: what the app as released
// in 1.2 makes of it, for both ways a server could send it (under the date it
// first came, or under each new day).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/words.dart';

import 'data_test.dart' show piece;
import 'stage.dart' show Box, TestPhone, paired;

/// A server that keeps what he did by piece, and whose list a test changes.
class Days {
  String date = '2026-12-28';
  List<String> items = [for (final c in 'abcdefghijkl'.split('')) c], spares = ['s1', 's2', 's3', 's4'];
  final Map<String, Json> marks = {};
  final List<Json> events = [], visits = [], seen = [];
  final List<int> mornings = [];
  bool up = true;

  /// How many came in the night of [date], as a server that keeps lists says it.
  Object? came, cameFar;

  Json _piece(String id) => {...piece(id), 'progress': 0, 'place': null, ...?marks[id]};
  Json get _morning => {'date': date, 'today': date, 'ready': true, 'ready_at': null, 'items': items.map(_piece).toList(), 'spares': spares.map(_piece).toList(), 'came': ?came, 'came_far': ?cameFar};

  late final client = MockClient((r) async {
    if (!up) throw const SocketException('no connection');
    http.Response json(Object j, [int status = 200, String? tag]) =>
        http.Response(jsonEncode(j), status, headers: {'content-type': 'application/json; charset=utf-8', 'etag': ?tag});
    final path = r.url.path;
    if (path == '/v1/morning') {
      final tag = '"${jsonEncode(_morning).hashCode}"';
      mornings.add(r.headers['if-none-match'] == tag ? 304 : 200);
      return mornings.last == 304 ? http.Response('', 304) : json(_morning, 200, tag);
    }
    if (path == '/v1/garden') return json({'flowers': [], 'learned': [], 'check': null});
    if (path == '/v1/events') {
      final all = ((jsonDecode(r.body) as Json)['events'] as List).cast<Json>();
      events.addAll(all);
      for (final e in all) {
        final id = e['piece'] as String?;
        if (e['type'] == 'vote') marks[id!] = {...?marks[id], 'vote': e['value'], 'read': true};
        if (e['type'] == 'swap' && e['value'] is String && (e['value'] as String).isNotEmpty) {
          items[items.indexOf(id!)] = e['value'] as String;
          spares.remove(e['value']);
        }
        if (e['type'] == 'swap' && e['value'] == null) {
          final last = events.lastWhere((x) => x['type'] == 'swap' && x['piece'] == id && x['value'] is String);
          items[items.indexOf(last['value'] as String)] = id!;
          spares.insert(0, last['value'] as String);
        }
      }
      return json({'accepted': [for (final e in all) e['id']], 'rejected': []});
    }
    if (path == '/v1/history') {
      final j = jsonDecode(r.body) as Json, v = (j['visits'] as List).cast<Json>(), s = (j['seen'] as List).cast<Json>();
      visits.addAll(v);
      seen.addAll(s);
      for (final x in v) {
        final id = x['piece'] as String;
        marks[id] = {...?marks[id], 'read': true, 'progress': x['furthest'], 'place': x['place']};
      }
      return json({'accepted': [for (final x in v) x['id'], for (final x in s) '${x['morning']}/${x['piece']}'], 'rejected': []});
    }
    final id = r.url.pathSegments.last;
    return json({
      ..._piece(id),
      'abstract': [],
      'images': [],
      'body': [for (var i = 0; i < 12; i++) {'b': 'p', 't': [{'t': 'Paragraph $i of $id.'}]}],
    });
  });
}

void main() {
  late Directory dir;
  late Days s;
  late TestPhone phone;
  late Library l;
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 40));
  List<String> ids() => [for (final p in l.morning!.items) p.id];
  List<Object?> row(String id) {
    final p = l.morning!.items.firstWhere((p) => p.id == id);
    return [p.read, p.vote, p.begun, p.place];
  }

  String head() => countLine(l.morning!.came, l.morning!.far);
  bool onPhone(String id) => l.stored(id) != null;

  /// The first day: he reads "a" to 40 %, likes "b", sweeps "c" away, and the
  /// title of "d" stands on the screen.
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('papilio');
    s = Days();
    phone = TestPhone();
    l = Library(disk: Disk(dir), keys: Box(paired), client: s.client, phone: phone);
    await l.start();
    await settle();
    final v = l.open('a', garden: false)
      ..kind = 'full'
      ..rev = 'r1';
    v.touched();
    v.stands((bottom: 40, middle: 31, place: 5, end: false));
    phone.pass(const Duration(seconds: 50));
    l.leave(v);
    l.vote('b', 'like');
    expect(l.swap('c'), isTrue);
    l.saw('d');
    l.leave(l.open('d', garden: false)); // a visit takes the seen titles along
    await settle();
    expect(ids().take(4), ['a', 'b', 's1', 'd']);
    expect(row('a'), [true, null, '40 %', 5]);
    expect(s.seen.map((x) => x['piece']), contains('d'));
  });
  tearDown(() {
    l.dispose();
    dir.deleteSync(recursive: true);
  });

  test('the same list under the same date on the next days: nothing is fetched anew and nothing is lost', () async {
    for (var day = 1; day <= 3; day++) {
      phone.pass(const Duration(days: 1));
      final seenBefore = s.seen.length;
      await l.refresh();
      await settle();
      expect(ids().take(4), ['a', 'b', 's1', 'd']);
      expect(row('a'), [true, null, '40 %', 5], reason: 'day $day: the half-read piece keeps its percent and its place');
      expect(row('b'), [true, 'like', null, null]);
      expect(head(), 'Twelve came overnight.');
      expect(l.sawAlready('d'), isTrue);
      l.saw('d');
      l.leave(l.open('e', garden: false));
      await settle();
      expect(s.seen.length, seenBefore, reason: 'day $day: a title is told as seen once for its date, not once a day');
    }
    // with nothing done in between the server only says "as it was"
    await l.refresh();
    await l.refresh();
    expect(s.mornings.last, 304);
    expect(row('a'), [true, null, '40 %', 5]);
    // he can still sweep and take it back
    expect(l.swap('f'), isTrue);
    expect(ids()[5], 's2');
    expect(l.undoSwap('f'), isTrue);
    await settle();
    expect(ids()[5], 'f');
    expect(s.items[5], 'f');
    for (final id in ['a', 'd', 'e', 'k', 's1', 's2']) {
      expect(onPhone(id), isTrue, reason: 'the text of $id is still on the phone');
    }
  });

  test('topped up under the same date: the new ones stand among the kept, the head line does not change', () async {
    phone.pass(const Duration(days: 1));
    s
      ..items[1] = 'n1' // in place of the one he voted on
      ..items[2] = 'n2' // and of what had come for the one he swept away
      ..spares = ['s2', 's3', 's4', 's5'];
    await l.refresh();
    await settle();
    expect(s.mornings.last, 200);
    expect(ids().take(4), ['a', 'n1', 'n2', 'd']);
    expect(row('a'), [true, null, '40 %', 5]);
    expect(row('n1'), [false, null, null, null]);
    expect(head(), 'Twelve came overnight.', reason: 'it still counts the list of the day it first saw, not the two that came');
    expect(l.sawAlready('d'), isTrue);
    expect(l.sawAlready('n1'), isFalse, reason: 'a new title is told as seen once');
    expect(onPhone('n1'), isTrue);
    // sweeping a new one, and a kept one, and taking both back
    expect(l.swap('n1'), isTrue);
    expect(l.swap('d'), isTrue);
    expect(ids().take(4), ['a', 's2', 'n2', 's3']);
    expect(l.undoSwap('d'), isTrue);
    expect(l.undoSwap('n1'), isTrue);
    await settle();
    expect(ids().take(4), ['a', 'n1', 'n2', 'd']);
    expect(s.items.take(4), ['a', 'n1', 'n2', 'd']);
    expect(onPhone('b'), isFalse, reason: 'what left the list unopened leaves the phone');
    expect(onPhone('a'), isTrue);
  });

  test('the same list under each new day: marks stay, the head line says twelve came, seen is told again', () async {
    phone.pass(const Duration(days: 1));
    s.date = '2026-12-29';
    await l.refresh();
    await settle();
    expect(s.mornings.last, 200);
    expect(l.morning!.date, DateTime(2026, 12, 29));
    expect(ids().take(4), ['a', 'b', 's1', 'd']);
    expect(row('a'), [true, null, '40 %', 5], reason: 'percent and place go by the piece, not by the day');
    expect(row('b'), [true, 'like', null, null]);
    expect(head(), 'Twelve came overnight.', reason: 'although none came: it counts the list');
    expect(l.sawAlready('d'), isFalse);
    l.saw('d');
    l.leave(l.open('e', garden: false));
    await settle();
    expect(s.seen.where((x) => x['piece'] == 'd').map((x) => x['morning']), ['2026-12-28', '2026-12-29']);
    expect(l.canUndoSwap('c'), isFalse, reason: 'what he swept away on another day cannot be taken back');
    expect(l.swap('f'), isTrue);
    expect(l.undoSwap('f'), isTrue);
    await settle();
    expect(s.items[5], 'f');
    expect(onPhone('a'), isTrue);
  });

  test('topped up under a new day, nine kept and three new: marks stay, the head line still says twelve', () async {
    phone.pass(const Duration(days: 1));
    s
      ..date = '2026-12-29'
      ..items = ['a', 'n1', 'n2', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'n3']
      ..spares = ['s2', 's5', 's6'];
    await l.refresh();
    await settle();
    expect(ids(), s.items);
    expect(row('a'), [true, null, '40 %', 5]);
    expect(head(), 'Twelve came overnight.', reason: 'three came; the app of 1.2 cannot say so');
    expect(l.swap('n3'), isTrue);
    await settle();
    expect(s.items.last, 's2');
    // after the app was closed and opened again, all of it stands as before
    l.dispose();
    l = Library(disk: Disk(dir), keys: Box(paired), client: s.client, phone: phone);
    await l.start();
    await settle();
    expect(ids(), s.items);
    expect(row('a'), [true, null, '40 %', 5]);
    expect(head(), 'Twelve came overnight.');
  });

  test('a list that shrinks to what is left, under the same date or a new one', () async {
    phone.pass(const Duration(days: 1));
    s.items = ['a', 'd', 'e', 'f', 'g'];
    await l.refresh();
    await settle();
    expect(ids(), s.items);
    expect(head(), 'Twelve came overnight.', reason: 'same date: the count of the first day');
    s.date = '2026-12-30';
    await l.refresh();
    await settle();
    expect(head(), 'Five came overnight.', reason: 'new date: the count of what stands there');
    expect(row('a'), [true, null, '40 %', 5]);
  });

  test('a server that says how many came: the head line says that, on quiet days too, and no sweep changes it', () async {
    phone.pass(const Duration(days: 1));
    s
      ..date = '2026-12-29'
      ..items = ['a', 'n1', 'n2', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'n3']
      ..spares = ['s2', 's5', 's6']
      ..came = 3
      ..cameFar = 1;
    await l.refresh();
    await settle();
    expect(ids(), s.items);
    expect(head(), 'Three came overnight. One from far away.');
    expect(l.swap('n3'), isTrue);
    await settle();
    expect(head(), 'Three came overnight. One from far away.', reason: 'the server does not count his sweeps, and neither does the line');
    // a quiet day: the date and the count stay, after a restart too
    phone.pass(const Duration(days: 1));
    l.dispose();
    l = Library(disk: Disk(dir), keys: Box(paired), client: s.client, phone: phone);
    await l.start();
    await settle();
    expect(l.morning!.date, DateTime(2026, 12, 29));
    expect(head(), 'Three came overnight. One from far away.');
    // the date moved and nothing was filled in
    s
      ..date = '2026-12-31'
      ..came = 0
      ..cameFar = null;
    await l.refresh();
    await settle();
    expect(ids().length, 12);
    expect(head(), 'Nothing came overnight.');
    s.came = 1;
    await l.refresh();
    await settle();
    expect(head(), 'One came overnight.');
  });

  test('without that word, or with one that is no count, the app counts as 1.2 did', () async {
    for (final (day, word) in <Object?>[null, '3', -1, 2.5].indexed) {
      phone.pass(const Duration(days: 1));
      s
        ..date = '2027-01-0${day + 1}'
        ..came = word
        ..cameFar = 7;
      await l.refresh();
      await settle();
      expect(head(), 'Twelve came overnight.', reason: 'came: $word');
    }
  });
}
