// The record of a visit and its queue, on a phone whose time stands still
// until the test moves it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/history.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/data/phone.dart';
import 'package:papilio/data/visit.dart';

import 'data_test.dart' show Server, piece;
import 'stage.dart' show Box, FullDisk, StagePhone, TestPhone, paired;

const s1 = Duration(seconds: 1), minute = Duration(minutes: 1);

Standing at(double middle, {double? bottom, int place = 0, bool end = false}) => (bottom: bottom ?? middle, middle: middle, place: place, end: end);

void main() {
  late Directory dir;
  late Disk disk;
  late TestPhone phone;
  setUp(() {
    disk = Disk(dir = Directory.systemTemp.createTempSync('papilio'));
    phone = TestPhone();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Library library(Server s) {
    final l = Library(disk: disk, keys: Box(paired), client: s.client, phone: phone);
    addTearDown(l.dispose);
    return l;
  }

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 20));

  Visit unread() => History(disk, phone).open(piece: 'a', rev: 'r1', from: 'morning', morning: '2026-12-28', position: 4);
  Visit visit() => unread()..stands(at(0)); // the text is there
  int sum(Json v) => (v['twentieths'] as List).cast<int>().fold(0, (a, b) => a + b);

  group('active seconds', () {
    test('stop two minutes after the last touch, and go on with the next', () {
      final v = visit();
      phone.pass(minute * 5);
      expect(v.json['active'], 120);
      v.touched();
      phone.pass(minute);
      v.touched();
      phone.pass(minute * 10);
      expect(v.json['active'], 120 + 60 + 120);
    });

    for (final runs in [true, false]) {
      test('are not counted while locked, nor after it without a touch, when the clock ${runs ? 'runs on' : 'stands still'} in sleep', () {
        phone.runsAsleep = runs;
        final v = visit();
        phone.pass(s1 * 30);
        v.front(false);
        phone.pass(const Duration(hours: 3), asleep: true);
        v
          ..touched() // on the way back, before the app is in front
          ..front(true);
        phone.pass(s1 * 40);
        expect(v.json['active'], 30);
        v.touched();
        phone.pass(s1 * 5);
        expect(v.json['active'], 35);
      });
    }

    test('do not begin before the text is there', () {
      final v = unread();
      phone.pass(s1 * 25);
      v.touched();
      phone.pass(s1 * 5);
      expect([v.json['active'], sum(v.json), v.json['place']], [0, 0, null]);
      v.stands(at(52));
      phone.pass(s1 * 4);
      expect([v.json['active'], (v.json['twentieths'] as List)[10]], [4, 4]);
    });

    test('do not follow the clock on the wall', () {
      final v = visit();
      phone.pass(s1 * 10);
      phone.time = phone.time.subtract(const Duration(hours: 5));
      expect(v.json['active'], 10);
    });

    test('stay right when he lands in another zone; each time keeps its own offset', () {
      final h = History(disk, phone);
      final v = h.open(piece: 'a', rev: 'r1', from: 'garden')..stands(at(0));
      phone.pass(s1 * 90);
      phone
        ..offset = const Duration(hours: 1)
        ..zone = 'Europe/Berlin';
      h.close(v);
      final j = h.batch().visits.single;
      expect(j['active'], 90);
      expect(j['opened_at'], endsWith('+03:00'));
      expect(j['closed_at'], endsWith('+01:00'));
      expect(j['zone'], 'Europe/Istanbul', reason: 'one name, that of the opening');
    });

    test('go to the twentieth in the middle of the screen, and add up exactly', () {
      final v = visit();
      for (final (percent, ms) in [(0.0, 1400), (4.9, 1400), (5.0, 2600), (52.0, 700), (100.0, 900)]) {
        v
          ..touched()
          ..stands(at(percent));
        phone.pass(Duration(milliseconds: ms));
      }
      final j = v.json, t = j['twentieths'] as List;
      expect(t, hasLength(20));
      expect(j['active'], 7);
      expect(sum(j), 7);
      expect([t[0], t[1], t[10], t[19]], [3, 2, 1, 1]);
    });
  });

  test('start, stop, furthest, place; the end and the original stay true', () {
    final v = unread()
      ..stands(at(3, bottom: 8.7))
      ..stands(at(90, bottom: 100, place: 50, end: true))
      ..original()
      ..stands(at(60, bottom: 71.9, place: 37));
    final j = v.json;
    expect([j['start'], j['stop'], j['furthest'], j['place'], j['end'], j['original']], [8, 71, 100, 37, true, true]);
  });

  test('the agreed shape', () {
    final h = History(disk, phone);
    final v = h.open(piece: 'a', rev: 'r1', from: 'morning', morning: '2026-12-28', position: 4);
    Json saved() => ((disk.json('history.json') as Json)['visits'] as List).single as Json;
    expect(saved()['closed_at'], isNull);
    h.close(v);
    expect(saved().keys, [
      'id', 'n', 'piece', 'rev', 'opened_at', 'closed_at', 'zone', 'from', 'morning', 'position', 'start', 'stop', 'furthest', 'place', //
      'active', 'twentieths', 'end', 'original',
    ]);
    expect(saved()['opened_at'], matches(RegExp(r'^2026-12-28T08:00:00\+03:00$')));
    expect(saved()['zone'], 'Europe/Istanbul');
  });

  test('a time with its offset', () {
    final t = DateTime.utc(2026, 12, 28, 5, 12, 9, 700);
    expect(stamp(t, const Duration(hours: 3)), '2026-12-28T08:12:09+03:00');
    expect(stamp(t, const Duration(hours: -9, minutes: -30)), '2026-12-27T19:42:09-09:30');
    expect(stamp(t, Duration.zero), '2026-12-28T05:12:09+00:00');
  });

  group('the queue', () {
    test('every save has a larger n and the same id is there once', () {
      final h = History(disk, phone);
      final v = h.open(piece: 'a', rev: 'r1', from: 'garden')..stands(at(0));
      for (var i = 0; i < 3; i++) {
        phone.pass(s1 * 15);
        v.touched();
        h.save();
      }
      final all = (disk.json('history.json') as Json)['visits'] as List;
      expect([(all.single as Json)['id'], (all.single as Json)['n'], (all.single as Json)['active']], [v.id, 4, 45]);
      h.save();
      expect(((disk.json('history.json') as Json)['visits'] as List).single['n'], 4, reason: 'nothing was new');
    });

    test('the running visit is not sent before it is due', () {
      final h = History(disk, phone);
      h.open(piece: 'a', rev: 'r1', from: 'garden');
      expect(h.waits, isFalse);
      h.save(due: true);
      expect(h.waits, isTrue);
    });

    test('a save does not take back what is to be sent', () {
      final h = History(disk, phone);
      final v = h.open(piece: 'a', rev: 'r1', from: 'garden');
      h.save(due: true);
      phone.pass(s1);
      v.stands(at(3));
      h.save();
      expect(h.batch().visits.single['n'], 2, reason: 'the newest state goes in its place');
      h.drop(h.batch(), {v.id});
      v.stands(at(9));
      h.save();
      expect(h.waits, isFalse, reason: 'answered: from here on it waits again until it is due');
    });

    test('an answer for an older state does not drop the newer one', () {
      final h = History(disk, phone);
      final v = h.open(piece: 'a', rev: 'r1', from: 'garden');
      h.save(due: true);
      final sent = h.batch();
      phone.pass(s1);
      h.close(v);
      h.drop(sent, {v.id});
      expect(h.batch().visits.single['n'], 2);
      h.drop(h.batch(), {v.id});
      expect(h.waits, isFalse);
    });

    test('at most 200 together', () {
      final h = History(disk, phone);
      for (var i = 0; i < 150; i++) {
        h.close(h.open(piece: 'p$i', rev: null, from: 'garden'));
        h.saw(morning: '2026-12-28', piece: 'p$i', position: i);
      }
      final b = h.batch();
      expect([b.visits.length, b.seen.length], [150, 50]);
    });

    test('a spoilt file is an empty one', () {
      for (final bad in ['nonsense', '[]', '{"visits": 3, "seen": [1], "told": {"x": 2}}']) {
        disk.writeBytes('history.json', bad.codeUnits);
        expect(History(disk, phone).waits, isFalse);
      }
    });
  });

  group('a full disk', () {
    late FullDisk small;
    setUp(() => disk = small = FullDisk(dir));

    test('stops neither opening nor leaving, and the next save writes what is here', () {
      final h = History(disk, phone);
      small.full = true;
      final v = h.open(piece: 'a', rev: 'r1', from: 'garden');
      expect(h.running, v);
      small.full = false;
      h.save();
      expect(((disk.json('history.json') as Json)['visits'] as List).single['id'], v.id, reason: 'nothing was new, but nothing was written either');
      small.full = true;
      h.close(v);
      expect(h.running, isNull);
      final next = h.open(piece: 'b', rev: 'r1', from: 'garden');
      small.full = false;
      h.close(next);
      expect(((disk.json('history.json') as Json)['visits'] as List).map((x) => [x['piece'], x['closed_at'] != null]), [['a', true], ['b', true]]);
    });

    test('a visit that could never be saved is sent all the same', () async {
      final s = Server(), l = library(s);
      await l.start();
      await settle();
      small.full = true;
      final v = l.open('a', garden: false);
      l
        ..saw('b')
        ..leave(v);
      await settle();
      expect(s.visits.map((x) => x['id']), [v.id]);
      expect(s.seen, hasLength(1));
      expect(l.history.waits, isFalse);
      expect(l.history.running, isNull);
    });
  });

  group('sending', () {
    test('when he leaves, and twice the same article is two visits', () async {
      final s = Server(), l = library(s);
      await l.start();
      await settle();
      final one = l.open('b', garden: false);
      await settle();
      expect(l.piece('b')!.read, isTrue, reason: 'at once');
      expect(s.visits, isEmpty);
      l.leave(one);
      await settle();
      l.leave(l.open('b', garden: true));
      await settle();
      expect(s.visits.map((v) => [v['piece'], v['from'], v['morning'], v['position']]), [
        ['b', 'morning', '2026-12-28', 1],
        ['b', 'garden', null, null],
      ]);
      expect(s.visits.map((v) => v['id']).toSet(), hasLength(2));
      expect(s.got, isEmpty, reason: 'no read, no finished any more');
      expect(l.history.waits, isFalse);
      expect(l.piece('b')!.read, isTrue);
    });

    test('in the background too, and the same visit goes on after it', () async {
      final s = Server(), l = library(s);
      await l.start();
      final v = l.open('a', garden: false)..stands(at(0));
      phone.pass(s1 * 20);
      l.toBackground();
      await settle();
      expect([s.visits.single['active'], s.visits.single['closed_at']], [20, null]);
      phone.pass(const Duration(hours: 8));
      l.toFront();
      v.touched();
      phone.pass(s1 * 7);
      l.leave(v);
      await settle();
      expect(s.visits, hasLength(2));
      expect(s.visits.last['id'], v.id);
      expect(s.visits.last['n'], greaterThan(s.visits.first['n'] as int));
      expect(s.visits.last['active'], 27);
      expect(s.visits.last['closed_at'], isNotNull);
    });

    test('a killed app sends what was left, once', () async {
      final s = Server();
      var l = library(s);
      await l.start();
      final v = l.open('a', garden: false)..stands(at(40, bottom: 50, place: 3));
      phone.pass(s1 * 15);
      l.history.save();
      phone.pass(s1 * 9); // lost with the app
      l = library(s);
      expect(l.piece('a')!.read, isTrue);
      expect(l.piece('a')!.place, 3);
      await l.start();
      await settle();
      expect(s.visits.map((x) => [x['id'], x['active'], x['closed_at']]), [[v.id, 15, null]]);
      l = library(s);
      await l.start();
      await settle();
      expect(s.visits, hasLength(1));
      expect(l.piece('a')!.place, 3);
    });

    test('a whole day offline: all of it arrives once, in order', () async {
      final s = Server()..items = [for (var i = 0; i < 12; i++) piece('p$i')];
      var l = library(s);
      await l.start();
      await settle();
      s.up = false;
      final ids = <String>[];
      for (var i = 0; i < 12; i++) {
        l.saw('p$i');
        final v = l.open('p$i', garden: false)..stands(at(0));
        ids.add(v.id);
        phone.pass(minute);
        if (i == 5) l.toBackground();
        if (i == 5) l.toFront();
        l.leave(v);
        if (i == 7) l = library(s); // and the app was restarted
        if (i == 7) await l.start();
        phone.pass(const Duration(hours: 1));
      }
      await settle();
      expect(s.visits, isEmpty);
      expect(l.piece('p3')!.read, isTrue);
      s.up = true;
      await l.refresh();
      await l.refresh();
      expect(s.visits.map((v) => v['id']), ids);
      expect(s.visits.map((v) => v['active']).toSet(), {60});
      expect(s.seen.map((x) => x['piece']), [for (var i = 0; i < 12; i++) 'p$i']);
      expect(l.history.waits, isFalse);
    });

    test('an answer that got lost: the same record again, with the same id and n', () async {
      final s = Server()..loseAnswer = true;
      final l = library(s);
      await l.start();
      l.leave(l.open('a', garden: false));
      await settle();
      expect(l.history.waits, isTrue);
      s.loseAnswer = false;
      await l.refresh();
      expect(s.visits, hasLength(2));
      expect(s.visits.first, s.visits.last, reason: 'the server keeps one for one id');
      expect(l.history.waits, isFalse);
    });

    test('how far he came shows offline, and the larger number counts', () async {
      final s = Server()..items = [piece('a')..['progress'] = 40, piece('b')];
      final l = library(s);
      await l.start();
      await settle();
      expect([l.piece('a')!.begun, l.piece('b')!.begun], ['40 %', null]);
      s.up = false;
      l
        ..leave(l.open('a', garden: false)..stands(at(10, bottom: 20)))
        ..leave(l.open('b', garden: false)..stands(at(10, bottom: 20)));
      expect([l.piece('a')!.begun, l.piece('b')!.begun], ['40 %', '20 %']);
      l.leave(l.open('b', garden: false)..stands(at(90, bottom: 100, end: true)));
      expect(l.piece('b')!.begun, isNull, reason: 'finished');
      l.vote('a', 'no');
      expect(l.piece('a')!.begun, isNull, reason: 'not for him');
      await settle();
      s.up = true;
      await l.refresh();
      expect(l.piece('b')!.progress, 100);
    });

    test('is repeated until answered, and holds up neither votes nor the morning', () async {
      final s = Server()..historyStatus = 500;
      final l = library(s);
      await l.start();
      l.leave(l.open('a', garden: false));
      l.vote('a', 'like');
      await settle();
      expect(s.got.single['value'], 'like');
      expect(l.history.waits, isTrue);
      s.items = [piece('c')];
      await l.refresh();
      expect(l.morning!.items.single.id, 'c');
      s.historyStatus = 200;
      await l.refresh();
      expect(s.visits, hasLength(1));
      expect(l.history.waits, isFalse);
    });

    for (final status in [400, 404, 413, 500, 503]) {
      test('a $status drops nothing', () async {
        final s = Server()..historyStatus = status;
        final l = library(s);
        await l.start();
        l
          ..saw('b')
          ..leave(l.open('a', garden: false));
        await settle();
        for (var i = 0; i < 12; i++) {
          await l.refresh();
        }
        expect([l.history.batch().visits.length, l.history.batch().seen.length], [1, 0], reason: 'one alone by now');
        s.historyStatus = 200;
        await l.refresh();
        expect([s.visits.length, s.seen.length], [1, 1]);
        expect(l.history.waits, isFalse);
      });
    }

    test('one record that always fails stands behind the good ones, and is never dropped', () async {
      final s = Server()..up = false;
      final l = library(s);
      await l.start();
      for (var i = 0; i < 50; i++) {
        l.leave(l.open(i == 7 ? 'bad' : 'p$i', garden: true));
      }
      await settle();
      s
        ..up = true
        ..poison = 'bad';
      var rounds = 0;
      for (; s.visits.length < 49; rounds++) {
        expect(rounds, lessThan(12));
        await l.refresh();
      }
      expect(s.visits.map((v) => v['id']).toSet(), hasLength(49));
      expect(l.history.batch().visits.single['piece'], 'bad');
      l.leave(l.open('new', garden: true));
      await settle();
      expect(s.visits.last['piece'], 'new', reason: 'a later one passes it at once');
      s.poison = null;
      await l.refresh();
      expect(s.visits.last['piece'], 'bad');
      expect(l.history.waits, isFalse);
    });

    test('more than 200 go in several calls, each once and in order', () async {
      final s = Server(), l = library(s);
      final ids = <String>[];
      for (var i = 0; i < 450; i++) {
        final v = l.history.open(piece: 'p$i', rev: null, from: 'garden');
        l.history.close(v);
        ids.add(v.id);
      }
      l.history.saw(morning: '2026-12-28', piece: 'a', position: 0);
      await l.start();
      expect(s.sizes, [200, 200, 51]);
      expect(s.visits.map((v) => v['id']), ids);
      expect(s.seen, hasLength(1));
      expect(l.history.waits, isFalse);
    });

    test('events and history do not stop each other, nor the morning and the garden', () async {
      for (final broken in ['/v1/events', '/v1/history']) {
        for (final how in ['status', 'nonsense']) {
          final s = Server();
          final l = library(s);
          await l.start();
          await settle();
          if (how == 'nonsense') s.nonsense.add(broken);
          if (how == 'status') broken.endsWith('events') ? s.eventsStatus = 503 : s.historyStatus = 503;
          l
            ..vote('a', 'like')
            ..leave(l.open('b', garden: false));
          s.items = [piece('c')];
          s.flowers = [piece('z', vote: 'love')];
          await l.refresh();
          expect(s.got.length, broken.endsWith('events') ? 0 : 1, reason: '$broken $how');
          expect(s.visits.length, broken.endsWith('events') ? 1 : 0, reason: '$broken $how');
          expect(l.morning!.items.single.id, 'c', reason: '$broken $how');
          expect(l.flowers!.map((p) => p.id), contains('z'), reason: '$broken $how');
          s
            ..eventsStatus = 200
            ..historyStatus = 200
            ..nonsense.clear();
          await l.refresh();
          expect([s.got.length, s.visits.length], [1, 1], reason: '$broken $how');
          disk = Disk(dir..deleteSync(recursive: true)); // a new phone for the next
        }
      }
    });

    testWidgets('a call that never answers keeps neither the votes nor the morning', (t) async {
      final s = Server()..silent.add('/v1/history');
      final l = Library(disk: disk, keys: Box(paired), client: s.client, phone: StagePhone(t));
      l.start();
      await t.pump(s1);
      l.leave(l.open('a', garden: false));
      await t.pump(s1);
      l.vote('a', 'like');
      s.items = [piece('c')];
      l.refresh();
      await t.pump(s1);
      expect(s.got, isEmpty, reason: 'one call after the other');
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(seconds: 26));
      }
      expect(s.got.single['value'], 'like');
      expect(l.morning!.items.single.id, 'c');
      s.silent.clear();
      await t.pump(const Duration(minutes: 20)); // by itself, in the end
      expect(s.visits, hasLength(1));
      expect(l.history.waits, isFalse);
      l.dispose();
    });

    test('what is refused is dropped', () async {
      final s = Server()..refuse = 'a';
      final l = library(s);
      await l.start();
      l.leave(l.open('a', garden: false));
      await settle();
      expect(l.history.waits, isFalse);
    });

    test('a refused key keeps the visit for the next one', () async {
      final s = Server(), l = library(s);
      await l.start();
      s.knowsKey = false;
      l.leave(l.open('a', garden: false));
      await settle();
      expect(l.door, Door.closed);
      s.knowsKey = true;
      expect(await l.pair('https://p.example/', 'good'), isNull);
      await settle();
      expect(s.visits, hasLength(1));
    });

    test('a seen title goes once for its morning, also after a restart', () async {
      final s = Server();
      var l = library(s);
      await l.start();
      l
        ..saw('b')
        ..saw('b')
        ..saw('not-in-the-list');
      expect(s.seen, isEmpty, reason: 'it goes with the next visit');
      l.toBackground();
      await settle();
      expect(s.seen.map((x) => [x['morning'], x['piece'], x['position'], x['zone']]), [['2026-12-28', 'b', 1, 'Europe/Istanbul']]);
      l = library(s)..saw('b');
      await l.start();
      await settle();
      expect(s.seen, hasLength(1));
    });
  });
}
