import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/app.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/ui/home.dart';
import 'package:papilio/ui/pairing.dart';
import 'package:papilio/ui/reader.dart';
import 'package:papilio/wings/wing.dart';

import 'data_test.dart' show Server;
import 'stage.dart';

const title = 'Measuring and Improving Sparse Autoencoder Monosemanticity';

void main() {
  setUpAll(loadFonts);

  Butterfly mark(WidgetTester t, int row) => t.widget<Butterfly>(find.byType(Butterfly, skipOffstage: false).at(row));

  testWidgets('back from a piece: the list stands where it was, and only then its wings open', (t) async {
    await Stage().show(t);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -60));
    await t.pumpAndSettle();
    final place = t.getTopLeft(find.text(title));
    await open(t, title);
    expect(mark(t, 1).open, isFalse);
    await t.tap(find.text('MORNING').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(mark(t, 1).open, isFalse, reason: 'the page is still leaving');
    await t.pumpAndSettle();
    expect(mark(t, 1).open, isTrue);
    expect(mark(t, 0).open, isFalse);
    expect(t.getTopLeft(find.text(title)), place);
  });

  testWidgets('text can be selected, and a tap on it leads nowhere', (t) async {
    await Stage().show(t);
    await open(t, title);
    await t.tap(find.textContaining('Sparse autoencoders (SAEs)'));
    await t.pumpAndSettle();
    expect(find.byType(ReaderScreen), findsOneWidget);
    await t.longPressAt(t.getTopLeft(find.textContaining('Sparse autoencoders (SAEs)')) + const Offset(60, 60));
    await t.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a refused key leads back to pairing, even from the middle of a text', (t) async {
    final s = Server();
    final stage = Stage();
    await stage.show(t);
    final l = Library(disk: stage.library.disk, keys: Box(paired), client: s.client);
    addTearDown(l.dispose);
    await t.pumpWidget(PapilioApp(key: UniqueKey(), library: l));
    await t.pumpAndSettle();
    await open(t, 'Title a');
    s.knowsKey = false;
    await t.tap(find.text('Like'));
    await t.pumpAndSettle();
    expect(find.byType(ReaderScreen), findsNothing);
    expect(find.byType(PairingScreen), findsOneWidget);
    expect(l.queue.pending.map((e) => e.value), contains('like'));
  });

  testWidgets('the key is refused while he reads: the visit is closed, kept, and sent after signing in again', (t) async {
    final s = Server(), stage = Stage();
    await stage.show(t);
    final l = Library(disk: stage.library.disk, keys: Box(paired), client: s.client, phone: StagePhone(t));
    addTearDown(l.dispose);
    await t.pumpWidget(PapilioApp(key: UniqueKey(), library: l));
    await t.pumpAndSettle();
    await open(t, 'Title a');
    final id = l.history.running!.id;
    await t.pump(const Duration(seconds: 10));
    s.knowsKey = false;
    l.refresh();
    await t.pumpAndSettle();
    expect(find.byType(PairingScreen), findsOneWidget);
    expect(l.history.running, isNull);
    expect(l.history.batch().visits.single['closed_at'], isNotNull);
    s.knowsKey = true;
    await l.pair('https://p.example', 'good');
    await t.pumpAndSettle();
    expect(s.visits.map((v) => v['id']), [id]);
    expect(s.visits.single['active'], inInclusiveRange(10, 12));
    await open(t, 'Title a'); // and he can read on
    expect(find.byType(ReaderScreen), findsOneWidget);
  });

  testWidgets('pairing by the link, and by hand', (t) async {
    final s = Server(), stage = Stage();
    await stage.show(t, paired_: false);
    final links = StreamController<Uri>();
    addTearDown(links.close);
    final l = Library(disk: stage.library.disk, keys: Box(), client: s.client);
    addTearDown(l.dispose);
    await t.pumpWidget(PapilioApp(key: UniqueKey(), library: l, links: links.stream));
    await t.pumpAndSettle();
    links.add(Uri.parse('papilio://pair?base=https%3A%2F%2Fp.example&code=old'));
    await t.pumpAndSettle();
    expect(find.text('That code is used up or wrong. You need a new link.'), findsOneWidget);
    await t.enterText(find.byType(CupertinoTextField).first, 'https://p.example/open#good');
    await t.pump();
    expect(find.text('good'), findsOneWidget);
    await t.tap(find.text('Let me in'));
    await t.pumpAndSettle();
    expect(find.byType(Home), findsOneWidget);
  });

  testWidgets('without a connection a text that never came says so, and keeps the votes', (t) async {
    final s = Server();
    final stage = Stage();
    await stage.show(t);
    final l = Library(disk: stage.library.disk, keys: Box(paired), client: s.client);
    addTearDown(l.dispose);
    await t.pumpWidget(PapilioApp(key: UniqueKey(), library: l));
    await t.pumpAndSettle();
    l.disk.delete('pieces/a.json');
    s.up = false;
    await open(t, 'Title a');
    expect(find.textContaining('not on this phone yet'), findsOneWidget);
    expect(find.text('Love'), findsOneWidget);
    await t.tap(find.text('Like'));
    await t.pumpAndSettle();
    s.up = true;
    await t.pump(const Duration(seconds: 31)); // what he did is tried again by itself
    await t.pumpAndSettle();
    expect(l.queue.pending, isEmpty);
    expect(s.got.single['value'], 'like');
  });
}
