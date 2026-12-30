// The server's real pieces. They hold other people's texts, so they stay in
// ../server/fixtures, outside the repo; without that folder these are skipped.
// Pictures go to test/goldens/real, which git ignores.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/data/blocks.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/ui/blocks_view.dart';
import 'package:papilio/ui/grid.dart';

import 'stage.dart';

const real = '../server/fixtures';

void main() {
  final there = File('$real/paper.json').existsSync();
  setUpAll(loadFonts);

  void show(String what, Future<void> Function(WidgetTester t, Stage s, FullPiece paper) body) =>
      testWidgets(what, skip: !there, (t) async {
        final s = Stage(folder: real);
        final paper = FullPiece(fixture('paper', real));
        // the fixture pieces may not be of the fixture morning
        for (final p in s.pieces.values) {
          if (!s.items.any((i) => i['id'] == p['id'])) s.items.insert(0, {...p}..removeWhere((k, _) => k == 'body'));
        }
        await body(t, s, paper);
      });

  // goldens that exist only on this machine are written, not compared, the first time
  Future<void> snap(WidgetTester t, String name) async {
    final was = autoUpdateGoldenFiles;
    if (!File('test/goldens/real/$name.png').existsSync()) autoUpdateGoldenFiles = true;
    await picture(t, 'real/$name');
    autoUpdateGoldenFiles = was;
  }

  show('morning', (t, s, paper) async {
    await s.show(t);
    await snap(t, 'morning');
  });

  show('essay', (t, s, paper) async {
    await s.show(t);
    await open(t, fixture('essay', real)['title'] as String);
    await snap(t, 'essay-top');
    await toEnd(t);
    expect(find.text('Love'), findsOneWidget);
    await snap(t, 'essay-end');
  });

  show('a long paper opens fast, is built as it is read, and can be finished', (t, s, paper) async {
    await s.show(t);
    final clock = Stopwatch()..start();
    await open(t, paper.title);
    debugPrint('opened in ${clock.elapsedMilliseconds} ms, ${paper.body.length} blocks');
    expect(clock.elapsedMilliseconds, lessThan(3000));
    expect(find.text('Love'), findsNothing);
    expect(find.byType(RichText, skipOffstage: false).evaluate().length, lessThan(120), reason: 'only what is near the screen is built');
    await snap(t, 'paper-top');
    clock.reset();
    final p = article(t);
    while (p.pixels < p.maxScrollExtent) {
      p.jumpTo((p.pixels + 700).clamp(0, p.maxScrollExtent));
      await t.pump();
    }
    await toEnd(t);
    debugPrint('read through in ${clock.elapsedMilliseconds} ms');
    expect(find.text('Love'), findsOneWidget);
    await snap(t, 'paper-end');
    await leave(t);
    expect(s.events, isEmpty, reason: 'a visit says all of it');
    expect([s.visits.single['furthest'], s.visits.single['end']], [100, true]);
  });

  show('a formula, a table, a figure, a fold', (t, s, paper) async {
    await s.show(t);
    await open(t, paper.title);
    // the night's paper may lack one or the other
    Future<void> look(bool has, Finder what, String name, double from) async {
      if (!has) return;
      article(t).jumpTo(0);
      await t.pumpAndSettle();
      await bring(t, what, from: from);
      await snap(t, name);
    }

    final body = paper.body;
    await look(body.any((b) => b is Formula), find.byWidgetPredicate((w) => w is Math && w.mathStyle == MathStyle.display), 'paper-formula', 300);
    await look(body.any((b) => b is TableBlock), find.byType(Grid), 'paper-table', 200);
    await look(body.any((b) => b is Figure), find.byType(PictureView), 'paper-figure', 80);
    final folds = body.any((b) => b is Fold);
    await look(folds, find.byType(FoldView), 'paper-fold-closed', 300);
    if (!folds) return;
    await t.tapAt(t.getTopLeft(find.byType(FoldView).first) + const Offset(60, 22));
    await t.pumpAndSettle();
    await snap(t, 'paper-fold-open');
  });

  test('how many formulas can be drawn', skip: !there, () {
    var all = 0;
    final bad = <String>{};
    void tex(String s) {
      all++;
      if (Math.tex(s).parseError != null) bad.add(s);
    }

    void inline(Inline t) => t.where((r) => r.tex != null).forEach((r) => tex(r.tex!));
    void walk(List<Block> blocks) {
      for (final b in blocks) {
        switch (b) {
          case Formula():
            tex(b.tex);
          case Heading(:final text) || Paragraph(:final text):
            inline(text);
          case ListBlock():
            b.items.forEach(walk);
          case Quote():
            walk(b.blocks);
          case Fold():
            walk(b.blocks);
          case Figure():
            inline(b.caption);
          case TableBlock():
            b.rows.expand((r) => r).forEach((c) => inline(c.text));
          default:
        }
      }
    }

    walk(FullPiece(fixture('paper', real)).body);
    debugPrint('formulas: $all, not drawn: ${bad.length} $bad');
    expect(bad.length, lessThan(all / 10));
  });
}
