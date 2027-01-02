// ignore_for_file: avoid_print
// The app's lessons against a REAL server. Not part of the normal run. From
// mobile/, with a server whose teacher may be asked (a throwaway one with a
// scripted teacher costs nothing; a real one costs what a lesson costs):
//   PAPILIO_LIVE=1 PAPILIO_BASE=... PAPILIO_CODE=... flutter test test/live/live_learn_test.dart
// It pairs as device "simulator", begins one lesson, answers what is asked and
// writes when it is its turn, for a few moves. The lesson STAYS on the server.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:papilio/data/api.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/learn.dart';
import 'package:papilio/data/library.dart';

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
  final env = Platform.environment, live = env['PAPILIO_LIVE'] == '1';

  test('a lesson from its first word: every line is taken, every item is known', () async {
    final pairing = await ApiClient.pair(http.Client(), env['PAPILIO_BASE']!, env['PAPILIO_CODE']!, 'simulator');
    final dir = Directory.systemTemp.createTempSync('papilio-live');
    final client = http.Client();
    final l = Library(disk: Disk(dir), keys: OneKey(jsonEncode({'base': pairing.base, 'token': pairing.token})), client: client);
    addTearDown(() {
      l.dispose();
      dir.deleteSync(recursive: true);
    });
    await l.start();
    expect(await l.learning.refresh(), isTrue);
    print('ready ${l.learning.ready}, ${l.learning.lessons.length} lessons before');
    expect(l.learning.ready, isTrue, reason: l.learning.note ?? '');

    Future<void> rest(Teaching t) async {
      var seen = '';
      for (var i = 0; t.turn == Turn.teacher && i < 1200; i++) {
        final now = '${t.items.length} items${t.doing == null ? '' : ', ${t.doing}'}${t.coming.isEmpty ? '' : ', ${t.coming.length} letters coming'}';
        if (now != seen) print('  … ${seen = now}');
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(t.turn, isNot(Turn.teacher), reason: 'the move did not end');
    }

    final t = l.learning.start('How do tides work?')!;
    for (var move = 0; move < 6; move++) {
      await rest(t);
      // the phone knows every kind the server sent
      final there = (await ApiClient(pairing, client).get('/v1/learn/${t.id}')).json!;
      expect(t.items.length, (there['items'] as List).length, reason: 'an item of a kind this app does not draw');
      print('move $move: ${t.turn.name}, ${[for (final i in t.items) i.runtimeType].join(' ')}${t.said == null ? '' : ' | said: ${t.said}'}');
      final last = t.items.isEmpty ? null : t.items.last;
      if (t.turn == Turn.card && last is Card) {
        expect(last.question, isNotEmpty);
        final picked = last.options.isEmpty ? <String>[] : [last.options.first.value];
        expect(await t.answer(picked, note: last.options.isEmpty ? 'For sailing.' : null), isTrue);
      } else if (t.turn == Turn.reader) {
        expect(await t.write('Yes, go on.'), isTrue);
      } else if (t.turn == Turn.stopped) {
        expect(await t.goOn(), isTrue);
      } else {
        fail('it stands at ${t.turn.name}: ${t.code} ${t.said}');
      }
    }
    await rest(t);
    for (final i in t.items.whereType<Card>()) {
      if (i.answer case final Reply a when i.quiz) print('quiz ${i.n}: right ${a.right}, correct ${a.correct}, explained in ${a.explanation.length} blocks');
    }
    print('pictures: ${l.learning.pictures}');
    for (final p in l.learning.pictures) {
      expect(await l.picture(p), isNotNull, reason: 'the picture $p did not come');
    }
    expect(await l.learning.refresh(), isTrue);
    expect(l.learning.lessons.first.id, t.id);
    // the whole lesson as the file he can save
    final file = await t.log();
    expect(file, isNotNull, reason: 'the Markdown file did not come');
    final text = file!.readAsStringSync();
    print('the file: ${file.uri.pathSegments.last}, ${text.length} characters');
    expect(text, startsWith('# '));
    expect(text, contains('> **You:** '));
  }, skip: !live, timeout: const Timeout(Duration(minutes: 10)));
}
