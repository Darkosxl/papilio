// ignore_for_file: avoid_print
// The app's own client and models against the REAL server. Not part of the
// normal run: it needs a pairing code and leaves test votes behind for a
// moment. Run on purpose, from mobile/:
//   PAPILIO_LIVE=1 PAPILIO_BASE=... PAPILIO_CODE=... flutter test test/live/live_api_test.dart
// It pairs as device "simulator", reads the morning and every piece with all
// pictures, sends read / love / Undo and one visit as the app does, and checks the
// garden. The visit and the seen title STAY in the server's history.
// The second test sweeps a title away, brings it back and asks one question,
// which STAYS too and costs an answer. A code works once: both tests share it
// in one run; for one alone (--plain-name swap) give it a new code.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:papilio/data/api.dart';
import 'package:papilio/data/asking.dart';
import 'package:papilio/data/blocks.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/events.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/data/phone.dart';

/// Notes the lines of each answer as they come in.
class Listening extends http.BaseClient {
  final _inner = http.Client();
  final List<List<({Duration at, Json line})>> answers = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final clock = Stopwatch()..start(), r = await _inner.send(request);
    if (!request.url.path.endsWith('/v1/ask') || r.statusCode != 200) return r;
    final lines = <({Duration at, Json line})>[];
    answers.add(lines);
    var open = <int>[];
    final heard = r.stream.map((bytes) {
      for (final b in bytes) {
        if (b != 10) {
          open.add(b);
          continue;
        }
        if (open.isNotEmpty) lines.add((at: clock.elapsed, line: jsonDecode(utf8.decode(open)) as Json));
        open = [];
      }
      return bytes;
    });
    return http.StreamedResponse(heard, r.statusCode, headers: r.headers, request: r.request, reasonPhrase: r.reasonPhrase);
  }

  @override
  void close() => _inner.close();
}

class OneKey implements KeyBox {
  OneKey(this.value);
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
  @override
  Future<void> clear() async => value = null;
}

void main() {
  final env = Platform.environment;
  final live = env['PAPILIO_LIVE'] == '1';

  // the code works once, so both tests share what it gives
  late final paired = ApiClient.pair(http.Client(), env['PAPILIO_BASE']!, env['PAPILIO_CODE']!, 'simulator');

  test('pair, morning, every piece, pictures, votes, garden', () async {
    final client = http.Client();
    final pairing = await paired;
    final api = ApiClient(pairing, client);

    final first = await api.get('/v1/morning');
    final m = first.json!;
    final items = [for (final j in m['items'] as List) Piece(j as Json)];
    print('morning ${m['date']} ready=${m['ready']} items=${items.length} etag=${first.etag != null}');
    expect(items.length, inInclusiveRange(1, 12)); // as many as were good enough
    final again = await api.get('/v1/morning', etag: first.etag);
    expect(again.json, isNull, reason: '304 with the same ETag');

    var blocks = 0, pictures = 0, bytes = 0, formulas = 0;
    final kinds = <String, int>{};
    void count(List<Block> bs) {
      for (final b in bs) {
        blocks++;
        kinds[b.runtimeType.toString()] = (kinds[b.runtimeType.toString()] ?? 0) + 1;
        if (b is Formula) formulas++;
        if (b is Fold) count(b.blocks);
        if (b is Quote) count(b.blocks);
        if (b is ListBlock) b.items.forEach(count);
      }
    }

    // Every run of text the piece holds, block by block, as he would read it.
    String flat(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
    void texts(Object? j, List<String> into) {
      if (j is List && j.isNotEmpty && j.every((e) => e is Map && (e['t'] is String || e['tex'] is String))) {
        into.add(flat([for (final e in j.cast<Map>()) e['t'] ?? e['alt'] ?? ''].join()));
      } else if (j is List) {
        for (final e in j) {
          texts(e, into);
        }
      } else if (j is Map) {
        for (final e in j.values) {
          texts(e, into);
        }
      }
    }

    final notTheirs = <String>[];
    var lines = 0;
    for (final p in items) {
      final full = FullPiece((await api.get('/v1/pieces/${p.json['id']}')).json!);
      for (final j in [p.json, full.json]) {
        expect(j.keys, isNot(anyOf(contains('summary'), contains('why'))), reason: 'nothing written about the piece is sent');
      }
      if (p.line case final String line) {
        lines++;
        final own = <String>[flat('${full.json['abstract'] ?? ''}')];
        texts(full.json['abstract_t'], own);
        texts(full.json['body'], own);
        if (p.text == 'full' && !own.any((t) => t.contains(flat(line)))) notTheirs.add('${p.id}: $line');
        expect(p.cuts.every((c) => c > 0 && c < line.runes.length), isTrue, reason: 'cuts inside the line, ${p.id}');
      }
      final before = blocks;
      count(full.body);
      for (final src in full.images) {
        final data = await api.bytes(src);
        expect(data.length, greaterThan(100), reason: src);
        pictures++;
        bytes += data.length;
      }
      print('${'${p.json['id']}'.padRight(28)} ${'${p.json['kind']}'.padRight(6)} text=${p.json['text']} blocks=${blocks - before} pictures=${full.images.length}');
      if (p.json['text'] == 'full') expect(full.body, isNotEmpty);
    }
    print('lines under titles: $lines of ${items.length}; not found word for word in the piece: ${notTheirs.length}');
    notTheirs.forEach(print);
    print('blocks $blocks, formulas(display) $formulas, pictures $pictures (${(bytes / 1e6).toStringAsFixed(1)} MB), kinds $kinds');

    // what he does: read, love, the same event twice, then Undo
    final id = '${items.first.json['id']}';
    String at(int s) => DateTime.now().toUtc().add(Duration(seconds: s)).toIso8601String();
    final love = {'id': 'live-test-love-${DateTime.now().microsecondsSinceEpoch}', 'at': at(0), 'type': 'vote', 'piece': id, 'value': 'love'};
    final sent = await api.events([
      {'id': 'live-test-read-${DateTime.now().microsecondsSinceEpoch}', 'at': at(-1), 'type': 'read', 'piece': id, 'value': true},
      love,
      love,
      {'id': 'live-test-bad', 'at': at(0), 'type': 'vote', 'piece': 'no-such-piece', 'value': 'love'},
    ]);
    print('events accepted=${sent.accepted.length} rejected=${sent.rejected.length}');
    expect(sent.rejected, contains('live-test-bad'));
    var garden = (await api.get('/v1/garden')).json!;
    expect((garden['flowers'] as List).length, 1);
    expect(((garden['flowers'] as List).first as Map)['id'], id);
    print('garden after love: flowers=1 learned=${(garden['learned'] as List).map((e) => (e as Map)['subject']).toList()}');
    final mid = (await api.get('/v1/morning')).json!;
    final row = (mid['items'] as List).cast<Map>().firstWhere((e) => e['id'] == id);
    expect(row['vote'], 'love');
    expect(row['read'], true);

    await api.events([
      {'id': 'live-test-undo-${DateTime.now().microsecondsSinceEpoch}', 'at': at(2), 'type': 'vote', 'piece': id, 'value': null},
      {'id': 'live-test-unread-${DateTime.now().microsecondsSinceEpoch}', 'at': at(2), 'type': 'read', 'piece': id, 'value': false},
    ]);
    garden = (await api.get('/v1/garden')).json!;
    expect(garden['flowers'], isEmpty, reason: 'Undo takes the flower away');
    print('garden after Undo: flowers=0');

    // the history: one visit sent in two states and twice, one seen title. The
    // server keeps both for ever; there is no way to take them back.
    final day = '${m['date']}', visitId = uuid(), opened = DateTime.now(), offset = opened.timeZoneOffset;
    Json visit(int n, int active, String? closed) => {
          'id': visitId, 'n': n, 'piece': id, 'rev': items.first.rev, 'opened_at': stamp(opened, offset), 'closed_at': closed, //
          'zone': 'Europe/Istanbul', 'from': 'morning', 'morning': day, 'position': 0, 'start': 0, 'stop': 3, 'furthest': 3, 'place': 1, //
          'active': active, 'twentieths': [active, ...List.filled(19, 0)], 'end': false, 'original': false,
        };
    final seen = {'morning': day, 'piece': id, 'position': 0, 'at': stamp(opened, offset), 'zone': 'Europe/Istanbul'};
    final whole = visit(2, 2, stamp(DateTime.now(), offset));
    final one = await api.history(visits: [visit(1, 1, null)], seen: [seen]);
    expect(one.accepted, {visitId, '$day/$id'});
    final two = await api.history(visits: [whole, whole], seen: [seen]);
    expect(two.accepted, {visitId, '$day/$id'});
    expect(two.rejected, isEmpty);
    final after = Piece((((await api.get('/v1/morning')).json!)['items'] as List).cast<Json>().firstWhere((e) => e['id'] == id));
    expect([after.read, after.place], [true, 1]);
    expect(after.progress, greaterThanOrEqualTo(3));
    expect(after.json['seconds'] as int, (items.first.json['seconds'] as int) + 2, reason: 'sent three times, counted once');
    print('history: one visit, one seen title, progress ${after.progress} place ${after.place}');

    // without the key: 401
    try {
      await ApiClient(Pairing(pairing.base, 'not-a-key'), client).get('/v1/morning');
      fail('a wrong key was let in');
    } on ApiError catch (e) {
      expect(e.status, 401);
      print('wrong key: ${e.status} ${e.code}');
    }
    client.close();
  }, skip: !live, timeout: const Timeout(Duration(minutes: 10)));

  test('swap and Undo, and one question', () async {
    final pairing = await paired, client = Listening(), api = ApiClient(pairing, http.Client());
    final dir = Directory.systemTemp.createTempSync('papilio-live');
    final l = Library(disk: Disk(dir), keys: OneKey(jsonEncode({'base': pairing.base, 'token': pairing.token})), client: client);
    addTearDown(() {
      l.dispose();
      dir.deleteSync(recursive: true);
    });
    await l.start();
    expect(l.door, Door.open);

    Future<({List<String> items, List<String> spares})> server() async {
      final m = (await api.get('/v1/morning')).json!;
      List<String> ids(String name) => [for (final p in m[name] as List) (p as Json)['id'] as String];
      return (items: ids('items'), spares: ids('spares'));
    }

    Future<void> until(String what, bool Function() done, {int seconds = 60}) async {
      final clock = Stopwatch()..start();
      while (!done()) {
        if (clock.elapsed.inSeconds > seconds) fail('waited $seconds s for: $what');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    List<String> phone() => [for (final p in l.morning!.items) p.id];

    // the third title goes, and comes back
    final before = await server();
    print('morning: ${before.items.length} items, ${before.spares.length} spares');
    expect(before.items.length, greaterThanOrEqualTo(3));
    expect(before.spares, isNotEmpty);
    expect(phone(), before.items);
    final third = before.items[2], next = before.spares.first;
    expect(l.swap(third), isTrue);
    expect(phone()[2], next);
    await until('the swap to be sent', () => l.queue.pending.isEmpty);
    final swapped = await server();
    expect(swapped.items, [...before.items]..[2] = next);
    expect(swapped.spares, before.spares.sublist(1));
    await l.refresh();
    expect(phone(), swapped.items);
    print('swap: $next stands in the place of $third, ${swapped.spares.length} spares left');
    expect(l.undoSwap(third), isTrue);
    await until('the Undo to be sent', () => l.queue.pending.isEmpty);
    final back = await server();
    expect(back.items, before.items);
    expect(back.spares, before.spares);
    await l.refresh();
    expect(phone(), before.items);
    print('Undo: as before');

    // one question
    final piece = l.morning!.items.firstWhere((p) => p.text == 'full'), text = (await l.load(piece.id))!;
    final talk = l.conversation(piece.id), clock = Stopwatch()..start();
    Duration? first;
    talk.addListener(() {
      if (talk.questions.last.state == Asked.answering) first ??= clock.elapsed;
    });
    final q = talk.ask('What is the main claim, in one sentence?')!;
    await until('the answer', () => q.state != Asked.waiting && q.state != Asked.answering, seconds: 240);
    final all = clock.elapsed;
    print('asked about ${piece.id}: ${q.state.name} ${q.code ?? ''} ${q.message ?? ''}');
    expect(q.state, Asked.answered);
    String s(Duration? d) => d == null ? 'never' : '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
    final passages = [for (final p in q.parts) ...p.passages];
    print('first word after ${s(first)}, the end after ${s(all)}; parts: ${[for (final p in q.parts) p.basis.name]}; passages: ${passages.length}');
    for (final p in passages) {
      final at = p.placeIn(text);
      print('  block ${p.block}${p.inner == null ? '' : '.${p.inner}'}: ${at == null ? 'NOT FOUND in the piece on the phone' : 'found at ${at.block}${at.inner == null ? '' : '.${at.inner}'}'}');
    }
    final bits = [for (final x in client.answers.first) if (x.line.containsKey('text')) x.at];
    print('text lines: ${bits.length}, from ${s(bits.firstOrNull)} to ${s(bits.lastOrNull)}; calls: ${client.answers.length}');

    // the same id again: the kept answer, at once
    clock.reset();
    final lines = await (await api.ask({'id': q.id, 'piece': piece.id, 'question': q.question, 'passage': null, 'at': stamp(DateTime.now(), DateTime.now().timeZoneOffset)})).toList();
    print('the same id again: ${lines.length} line after ${s(clock.elapsed)}');
    expect(lines.single['done'], isTrue);
    final asks = (await api.get('/v1/pieces/${Uri.encodeComponent(piece.id)}/asks')).json!['asks'] as List;
    expect(asks.where((a) => (a as Json)['id'] == q.id), hasLength(1));
    expect(jsonEncode(lines.single['answer']), jsonEncode((asks.firstWhere((a) => (a as Json)['id'] == q.id) as Json)['answer']));
    await talk.refresh();
    expect(talk.questions.where((x) => x.id == q.id), hasLength(1));
  }, skip: !live, timeout: const Timeout(Duration(minutes: 10)));
}
