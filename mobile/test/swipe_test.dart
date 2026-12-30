// A title swept away with a finger: what moves, what stands there after, and
// what must not happen on the way.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/data/models.dart';

import 'stage.dart';

const third = 'Harness Engineering for Self-Improvement', fourth = 'Self-Reinforcing Safety Failures in LLM Agents: When Models Confirm Themselves';
const spare = 'Frontier AI arrives in laptop-sized open models approximately 11 months later';
const long = 'The Goodhart mirage: how frontier benchmarks distort rankings';

/// A morning with titles waiting behind it. The second has a sentence that
/// fills its last line to the end.
Stage withSpares([int count = 2]) {
  final s = Stage();
  final Json from = s.items[7];
  s.morning['spares'] = <Json>[
    {...from, 'id': 'spare-1', 'title': spare, 'source': 'epoch.ai', 'authors': <String>[], 'minutes': 2, 'line': null, 'cuts': <int>[]},
    {
      ...from,
      'id': 'spare-2',
      'title': long,
      'source': 'Quanta Magazine',
      'minutes': 12,
      'line': 'Every ranking that is worth a prize is bent by those who want it most of all.',
      'cuts': <int>[],
    },
  ].take(count).toList();
  return s;
}

/// Puts a finger on a title and moves it sideways. The first move is what it
/// takes for the phone to know which way the finger goes.
Future<TestGesture> pull(WidgetTester t, String title, double dx) async {
  final g = await t.startGesture(t.getCenter(find.text(title)));
  await g.moveBy(Offset(dx.sign * 30, 0));
  await g.moveBy(Offset(dx, 0));
  await t.pump();
  return g;
}

Future<void> sweep(WidgetTester t, String title) async {
  final g = await pull(t, title, -168);
  await g.up();
  await t.pumpAndSettle();
}

List<Json> swaps(Stage s) => [
      ...s.events.where((e) => e['type'] == 'swap'),
      ...s.library.queue.pending.where((e) => e.type == 'swap').map((e) => e.json),
    ];

void main() {
  setUpAll(loadFonts);

  testWidgets('a finger takes a title along to the left, and it fades', (t) async {
    final s = withSpares();
    await s.show(t);
    final before = t.getTopLeft(find.text(third)), below = t.getTopLeft(find.text(fourth));
    final g = await pull(t, third, -168);
    expect(t.getTopLeft(find.text(third)).dx, before.dx - 168);
    expect(t.getTopLeft(find.text(fourth)), below, reason: 'nothing else moves');
    expect(find.text('Undo'), findsNothing);
    await picture(t, 'swap-moving');
    // let go: it leaves, the next best stands there, with Undo on its small line
    await g.up();
    await t.pumpAndSettle();
    expect(find.text(third), findsNothing);
    expect(t.getTopLeft(find.text(spare)), before);
    expect(find.text('Undo'), findsOneWidget);
    expect(find.textContaining('Twelve came overnight.'), findsOneWidget);
    expect(swaps(s).single, containsPair('value', 'spare-1'));
    await picture(t, 'swap-done');
  });

  testWidgets('let go too early: it comes back, and nothing is sent', (t) async {
    final s = withSpares();
    await s.show(t);
    final before = t.getTopLeft(find.text(third));
    final g = await pull(t, third, -70);
    expect(t.getTopLeft(find.text(third)).dx, before.dx - 70);
    await g.up();
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text(third)), before);
    expect(swaps(s), isEmpty);
  });

  testWidgets('a short flick is enough', (t) async {
    final s = withSpares();
    await s.show(t);
    await t.fling(find.text(third), const Offset(-60, 0), 1500);
    await t.pumpAndSettle();
    expect(find.text(third), findsNothing);
    expect(find.text(spare), findsOneWidget);
  });

  testWidgets('to the right nothing moves; up and down the list scrolls; a swipe never opens the article', (t) async {
    final s = withSpares();
    await s.show(t);
    final before = t.getTopLeft(find.text(third));
    var g = await pull(t, third, 120);
    expect(t.getTopLeft(find.text(third)), before);
    await g.up();
    await t.pumpAndSettle();
    expect(swaps(s), isEmpty);
    // a finger that starts on a title and goes up moves the list
    g = await t.startGesture(t.getCenter(find.text(third)));
    await g.moveBy(const Offset(0, -30));
    await g.moveBy(const Offset(0, -100));
    await t.pump();
    expect(t.getTopLeft(find.text(third)).dy, before.dy - 100);
    await g.up();
    await t.pumpAndSettle();
    // the same finger going left sweeps, and no article opened on the way
    await sweep(t, third);
    expect(find.text('MORNING'), findsOneWidget, reason: 'still the list, not an article with its way back');
    expect(s.library.history.running, isNull);
    // and a tap still opens
    await t.tap(find.text(spare));
    await t.pumpAndSettle();
    expect(s.library.history.running, isNotNull);
  });

  testWidgets('Undo brings the title back to its place, and goes by itself after a while without anything moving', (t) async {
    final s = withSpares();
    await s.show(t);
    final before = t.getTopLeft(find.text(third)), below = t.getTopLeft(find.text(fourth));
    await sweep(t, third);
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text(third)), before);
    expect(find.text(spare), findsNothing);
    expect(find.text('Undo'), findsNothing);
    expect(t.getTopLeft(find.text(fourth)), below);
    expect(swaps(s).last['value'], isNull, reason: 'the Undo is told too');
    expect(s.library.history.running, isNull, reason: 'the tap on Undo did not open the article');
    // again, and this time he leaves it
    await sweep(t, third);
    final there = t.getRect(find.text(spare)), next = t.getTopLeft(find.text(fourth));
    await t.pump(const Duration(seconds: 5));
    expect(find.text('Undo'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Undo'), findsNothing);
    expect(t.getRect(find.text(spare)), there);
    expect(t.getTopLeft(find.text(fourth)), next);
    await picture(t, 'swap-after');
  });

  testWidgets('Undo never adds a line, also where the small line is full, on a narrow phone with large text', (t) async {
    for (final (size, text) in const [(Size(390, 844), 1.0), (Size(320, 568), 1.6), (Size(320, 568), 1.0), (Size(430, 932), 1.3)]) {
      final s = withSpares();
      await s.show(t, size: size, text: text);
      for (final (from, to) in const [(third, spare), (spare, long)]) {
        await t.ensureVisible(find.text(from));
        await t.pumpAndSettle();
        await sweep(t, from);
        final row = find.ancestor(of: find.text(to), matching: find.byType(Row)).first;
        final withUndo = t.getSize(row), undo = t.getRect(find.text('Undo'));
        expect(undo.right, lessThanOrEqualTo(size.width - 22 + .01), reason: '$size $text: Undo stays on the page');
        // the small line is lower than the word, whose foot may reach a little under it
        expect(undo.bottom, lessThanOrEqualTo(t.getRect(row).bottom + 3 * text), reason: '$size $text: and on the last line');
        if (from == third) {
          await t.pump(const Duration(seconds: 7));
          expect(t.getSize(row), withUndo, reason: '$size $text: the row is as high without it');
        }
      }
      if (size.width == 320 && text == 1.6) await picture(t, 'swap-done-320-large');
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('no title waits any more: the row closes, the head line stays', (t) async {
    final s = withSpares(1);
    await s.show(t);
    await sweep(t, third);
    expect(find.text(spare), findsOneWidget);
    await t.pump(const Duration(seconds: 7));
    final above = t.getTopLeft(find.text(spare)), g = await pull(t, fourth, -168);
    await g.up();
    await t.pump(const Duration(milliseconds: 250));
    final fifth = find.text(s.items[4]['title'] as String);
    final onTheWay = t.getTopLeft(fifth).dy;
    await t.pumpAndSettle();
    expect(find.text(fourth), findsNothing);
    expect(find.text('Undo'), findsNothing);
    expect(find.textContaining('Twelve came overnight.'), findsOneWidget);
    expect(t.getTopLeft(find.text(spare)), above);
    final after = t.getTopLeft(fifth).dy;
    expect(onTheWay, greaterThan(after), reason: 'the rows below glide up, they do not jump');
    expect(swaps(s).last, containsPair('value', ''));
    await picture(t, 'swap-closed');
    await t.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await t.pumpAndSettle();
    expect(find.text('That is all for today.'), findsOneWidget);
  });

  testWidgets('a morning stored before there were spares: the row does not move at all', (t) async {
    final s = Stage();
    await s.show(t);
    expect(s.library.canSwap, isFalse);
    final before = t.getTopLeft(find.text(third));
    final g = await pull(t, third, -168);
    expect(t.getTopLeft(find.text(third)), before);
    await g.up();
    await t.pumpAndSettle();
    expect(find.text(third), findsOneWidget);
    expect(swaps(s), isEmpty);
  });

  testWidgets('without sight: the row can be swapped and brought back by name', (t) async {
    final handle = t.ensureSemantics();
    final s = withSpares();
    await s.show(t);
    void act(String title, String name) {
      final node = t.getSemantics(find.bySemanticsLabel(RegExp('^${RegExp.escape(title)}')));
      final action = CustomSemanticsAction(label: name);
      expect(node.getSemanticsData().customSemanticsActionIds, contains(CustomSemanticsAction.getIdentifier(action)));
      t.binding.performSemanticsAction(SemanticsActionEvent(type: SemanticsAction.customAction, nodeId: node.id, viewId: t.view.viewId, arguments: CustomSemanticsAction.getIdentifier(action)));
    }

    act(third, 'Swap for another');
    await t.pumpAndSettle();
    expect(find.text(spare), findsOneWidget);
    act(spare, 'Undo');
    await t.pumpAndSettle();
    expect(find.text(third), findsOneWidget);
    expect(find.text(spare), findsNothing);
    handle.dispose();
  });

  testWidgets('with reduced motion nothing slides: the row is simply another', (t) async {
    final s = withSpares();
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await s.show(t);
    final before = t.getTopLeft(find.text(third));
    final g = await pull(t, third, -168);
    await g.up();
    await t.pump();
    await t.pump();
    expect(find.text(third), findsNothing);
    expect(t.getTopLeft(find.text(spare)), before);
    expect(t.hasRunningAnimations, isFalse);
  });
}
