// 1.2 over 1.1: starts on a disk and a key written by 1.1's own code as it
// was released (the folder fixtures/from-1.1, all of it made up). He had read
// "a" to its sixth paragraph and loved "b", and the server knows; then, with
// no connection, he liked "c", read some of "b", and the title of "d" stood
// on the screen. Those three wait on the phone.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/app.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/ui/home.dart';
import 'package:papilio/ui/pairing.dart';

import 'data_test.dart' show Server, piece;
import 'stage.dart';

const from = 'test/fixtures/from-1.1';

void main() {
  late Directory dir;
  late Box box;
  setUpAll(loadFonts);
  setUp(() {
    dir = Directory.systemTemp.createTempSync('papilio');
    for (final f in Directory('$from/disk').listSync(recursive: true).whereType<File>()) {
      File('${dir.path}${f.path.substring('$from/disk'.length)}')
        ..createSync(recursive: true)
        ..writeAsBytesSync(f.readAsBytesSync());
    }
    box = Box(File('$from/keychain.txt').readAsStringSync());
  });
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets('offline: still signed in; votes, what he read and how far are there; a begun article opens where he stopped', (t) async {
    t.view
      ..physicalSize = const Size(390, 844) * 2
      ..devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final s = Server()..up = false, key = box.value;
    final l = Library(disk: Disk(dir), keys: box, client: s.client, phone: StagePhone(t));
    await t.pumpWidget(PapilioApp(library: l));
    await t.pumpAndSettle();
    expect(find.byType(PairingScreen), findsNothing);
    expect(find.byType(Home), findsOneWidget);
    expect(box.value, key);
    expect(l.morning!.items.map((p) => [p.id, p.read, p.vote, p.begun, p.place]), [
      ['a', true, null, '41 %', 5],
      ['b', true, 'love', '30 %', 3],
      ['c', false, 'like', null, null],
      ['d', false, null, null, null],
    ]);
    expect(find.textContaining('41\u00A0%'), findsOneWidget);
    // a list that 1.1 stored has no titles waiting behind it: nothing can be swept away
    expect(l.canSwap, isFalse);
    final before = t.getTopLeft(find.text('Title c')), g = await t.startGesture(t.getCenter(find.text('Title c')));
    await g.moveBy(const Offset(-30, 0));
    await g.moveBy(const Offset(-160, 0));
    await t.pump();
    expect(t.getTopLeft(find.text('Title c')), before);
    await g.up();
    await t.pumpAndSettle();
    // the article he had begun, from the phone, at his place
    await open(t, 'Title a');
    expect(find.textContaining('Paragraph 5 of a'), findsOneWidget);
    expect(t.getTopLeft(find.textContaining('Paragraph 5 of a')).dy, lessThan(60), reason: 'the paragraph he stopped at is at the top');
    expect(find.textContaining('Paragraph 0 of a'), findsNothing);
    expect(find.text('\u2039'), findsOneWidget, reason: 'and the article has its mark for questions');
    await leave(t);
    l.dispose(); // or it would try again in half a minute
  });

  test("1.1's unsent vote, visit and seen title go first and unchanged, then what 1.2 adds", () async {
    final s = Server()
      ..up = false
      ..items = [for (final i in const ['a', 'b', 'c', 'd']) piece(i)];
    final l = Library(disk: Disk(dir), keys: box, client: s.client, phone: TestPhone());
    addTearDown(l.dispose);
    final events = [for (final e in l.queue.pending) {...e.json}];
    final Json history = l.disk.json('history.json') as Json;
    final visits = (history['visits'] as List).cast<Json>(), seen = (history['seen'] as List).cast<Json>();
    expect([events.length, visits.length, seen.length], [1, 1, 1]);
    await l.start();
    l.leave(l.open('d', garden: false));
    l.vote('d', 'like');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(l.queue.pending.first.json, events.single, reason: 'untouched while it waits');
    s.up = true;
    await l.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(s.got.first, events.single);
    expect(s.got.map((e) => [e['piece'], e['value']]), [['c', 'like'], ['d', 'like']]);
    expect(s.visits.first, visits.single);
    expect(s.visits.map((v) => v['piece']), ['b', 'd']);
    expect(s.seen, seen);
    expect(l.queue.pending, isEmpty);
    expect(l.history.waits, isFalse);
    expect(l.door, Door.open);
    expect(s.asked, isNot(contains('POST /v1/pair')), reason: 'with the key he had');
  });
}
