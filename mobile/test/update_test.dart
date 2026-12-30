// 1.1 over 1.0: starts on a disk and a key written by 1.0's own code (the
// folder fixtures/from-1.0, all of it made up).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/app.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/ui/home.dart';
import 'package:papilio/ui/pairing.dart';

import 'data_test.dart' show Server, piece;
import 'stage.dart';

const from = 'test/fixtures/from-1.0';

void main() {
  late Directory dir;
  late Box box;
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

  testWidgets('offline: still paired, the list and a text open, nothing is asked', (t) async {
    final s = Server()..up = false, key = box.value;
    final l = Library(disk: Disk(dir), keys: box, client: s.client, phone: StagePhone(t));
    await t.pumpWidget(PapilioApp(library: l));
    await t.pumpAndSettle();
    expect(find.byType(PairingScreen), findsNothing);
    expect(find.byType(Home), findsOneWidget);
    expect(box.value, key);
    expect(l.morning!.items.map((p) => [p.id, p.read, p.vote]), [['a', true, null], ['b', true, 'love'], ['c', false, null]]);
    expect(l.flowers!.map((p) => p.id), ['b', 'z']);
    await open(t, 'Title c');
    expect(find.text('Text.'), findsOneWidget);
    await leave(t);
    expect(l.pictureNow('/v1/media/c.png'), [1, 2, 3]);
    expect(await l.pdf(l.stored('c')!), endsWith('pdf/c.pdf'));
    l.dispose(); // or it would try again in half a minute
  });

  test("1.0's queue and a new visit wait together: the old events go first, unchanged", () async {
    final s = Server()..up = false;
    final l = Library(disk: Disk(dir), keys: box, client: s.client, phone: TestPhone());
    addTearDown(l.dispose);
    final old = [for (final e in l.queue.pending) {...e.json}];
    await l.start();
    l.leave(l.open('c', garden: false));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(l.queue.pending.map((e) => e.json), old);
    s.up = true;
    await l.refresh();
    expect(s.asked.where((a) => a.startsWith('POST')), ['POST /v1/events', 'POST /v1/history']);
    expect(s.got, old);
    expect(s.visits.single['piece'], 'c');
    expect(l.queue.pending, isEmpty);
    expect(l.history.waits, isFalse);
  });

  test("1.0's queue is sent as it was, read and finished too, before anything new", () async {
    final s = Server()..items = [piece('a', vote: 'like', read: true), piece('b'), piece('c')];
    final l = Library(disk: Disk(dir), keys: box, client: s.client, phone: TestPhone());
    addTearDown(l.dispose);
    final ids = l.queue.pending.map((e) => e.id).toList();
    await l.start();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(s.got.map((e) => e['id']), ids);
    expect(s.got.map((e) => [e['type'], e['value']]), [
      ['read', true], ['finished', true], ['vote', 'love'], ['subject', 'less'], ['vote', null], //
    ]);
    expect(l.queue.pending, isEmpty);
    expect(l.door, Door.open);
    expect(s.asked, isNot(contains('POST /v1/pair')));
    l.leave(l.open('b', garden: false));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(s.visits.single['piece'], 'b');
    expect(s.got, hasLength(5), reason: 'and no such events again');
    expect(l.disk.json('marks.json'), {'opened': ['a', 'b'], 'finished': ['b']}, reason: "1.0's own notes stay");
  });
}
