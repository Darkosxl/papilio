// Every screen as a picture, at the size the design was drawn in.
// Write them with: flutter test --update-goldens test/golden_test.dart
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/ui/pdf.dart';
import 'package:pdfrx/pdfrx.dart';

import 'stage.dart';

const paper = 'arxiv-2612.36745';
const paperTitle = 'Measuring and Improving Sparse Autoencoder Monosemanticity';

void main() {
  setUpAll(loadFonts);

  testWidgets('pairing', (t) async {
    await Stage().show(t, paired_: false);
    await picture(t, 'pairing');
  });

  testWidgets('morning, fresh', (t) async {
    await Stage().show(t);
    await picture(t, 'morning-fresh');
  });

  testWidgets('morning, on a phone with a notch', (t) async {
    await Stage().show(t, inset: const EdgeInsets.only(top: 59, bottom: 34));
    await t.drag(find.byType(CustomScrollView), const Offset(0, -130));
    await picture(t, 'morning-notch');
  });

  testWidgets('morning, one read, one loved, one not for him', (t) async {
    final s = Stage();
    s.items[0]['read'] = true;
    s.items[1].addAll({'read': true, 'vote': 'love'});
    s.items[3].addAll({'read': true, 'vote': 'no'});
    await s.show(t);
    await picture(t, 'morning-voted');
  });

  testWidgets('morning, one begun, one finished', (t) async {
    final s = Stage();
    s.items[0].addAll({'read': true, 'progress': 100});
    s.items[1].addAll({'read': true, 'progress': 40, 'place': 5});
    s.items[2].addAll({'read': true, 'progress': 62, 'vote': 'no'});
    await s.show(t);
    await picture(t, 'morning-begun');
  });

  testWidgets('morning, one begun, large text on a narrow phone', (t) async {
    final s = Stage();
    for (final i in s.items) {
      i.addAll({'read': true, 'progress': 40});
    }
    await s.show(t, size: const Size(320, 568), text: 1.6);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -260));
    await picture(t, 'morning-begun-320-large');
  });

  testWidgets('morning, a night with eight: they end, and nothing fills up', (t) async {
    final s = Stage();
    s.items.removeRange(8, 12);
    await s.show(t);
    expect(find.textContaining('Eight came overnight.'), findsOneWidget);
    await picture(t, 'morning-eight');
    await t.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await t.pumpAndSettle();
    final last = t.getRect(find.text(s.items.last['title'] as String)), end = t.getRect(find.text('That is all for today.'));
    expect(end.top - last.bottom, inInclusiveRange(20, 120), reason: 'right after the eighth');
    await picture(t, 'morning-eight-end');
  });

  testWidgets('morning, its end', (t) async {
    await Stage().show(t);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await picture(t, 'morning-end');
  });

  testWidgets('morning, not there yet', (t) async {
    final s = Stage();
    s.morning.addAll({'today': '2026-12-25', 'ready': false, 'note': "Today's is not here yet. It should be by 07:00."});
    await s.show(t);
    await picture(t, 'morning-not-ready');
  });

  testWidgets('morning, the very first day', (t) async {
    final s = Stage();
    s.morning.addAll({'date': null, 'items': [], 'ready': false, 'ready_at': DateTime(2026, 12, 25, 7).toUtc().toIso8601String()});
    await s.show(t);
    await picture(t, 'morning-first-day');
  });

  testWidgets('morning, 320 wide', (t) async {
    await Stage().show(t, size: const Size(320, 568));
    await picture(t, 'morning-320');
  });

  testWidgets('morning, large text', (t) async {
    await Stage().show(t, text: 1.6);
    await picture(t, 'morning-large-text');
  });

  testWidgets('reader, top', (t) async {
    await Stage().show(t);
    await open(t, paperTitle);
    await picture(t, 'reader-top');
  });

  testWidgets('reader, body', (t) async {
    await Stage().show(t);
    await open(t, paperTitle);
    await bring(t, find.textContaining('fires on some words'), from: 120);
    await picture(t, 'reader-body');
    await bring(t, find.textContaining('A feature should stand'));
    await picture(t, 'reader-body-2');
  });

  testWidgets('reader, the votes, Love, Undo', (t) async {
    final s = Stage();
    await s.show(t);
    await open(t, paperTitle);
    expect(find.text('Love'), findsNothing);
    await toEnd(t);
    await picture(t, 'reader-end-votes');
    final place = t.getTopLeft(find.text('Love'));
    await t.tap(find.text('Love'));
    await t.pumpAndSettle();
    expect(find.text('Love'), findsNothing);
    expect(t.getRect(find.text('Planted.')).center.dy, closeTo(place.dy + 12, 4));
    await picture(t, 'reader-end-loved');
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('Love')), place);
    for (final (word, said) in [('Like', 'Resting here today.'), ('Not for me', 'Flown.')]) {
      await t.tap(find.text(word));
      await t.pumpAndSettle();
      expect(find.text(said), findsOneWidget);
      await t.tap(find.text('Undo'));
      await t.pumpAndSettle();
    }
    expect([for (final e in s.events) [e['type'], e['value']]], [
      ['vote', 'love'], ['vote', null], ['vote', 'like'], ['vote', null], ['vote', 'no'], ['vote', null], //
    ]);
  });

  testWidgets('reader, an appendix opens in place and closes again', (t) async {
    await Stage().show(t);
    await open(t, paperTitle);
    await toEnd(t);
    final line = find.text('APPENDIX A HOW THE WORDS WERE CHOSEN');
    expect(find.textContaining('Only for those'), findsNothing);
    await picture(t, 'reader-fold-closed');
    await t.tap(line);
    await t.pumpAndSettle();
    expect(find.textContaining('Only for those'), findsOneWidget);
    await picture(t, 'reader-fold-open');
    await t.tap(line);
    await t.pumpAndSettle();
    expect(find.textContaining('Only for those'), findsNothing);
  });

  testWidgets('reader, an essay', (t) async {
    final s = Stage();
    await s.show(t);
    await open(t, 'Making Startups Powerful');
    await picture(t, 'reader-essay');
  });

  testWidgets('a night without a line under the titles', (t) async {
    final s = Stage();
    for (final (i, p) in s.items.indexed) {
      i.isEven ? p['line'] = null : p.remove('line');
    }
    await s.show(t);
    await picture(t, 'morning-no-line');
  });

  testWidgets('reader, a paper with only a PDF: its pages, then the votes', (t) async {
    final s = Stage();
    s.pieces[paper]!.addAll({'text': 'pdf', 'body': [], 'images': []});
    await s.show(t);
    await open(t, paperTitle);
    await pages(t);
    expect(find.textContaining('ABSTRACT'), findsNothing);
    expect(find.text('Love'), findsNothing);
    await picture(t, 'reader-pdf-top');
    final p = article(t);
    var most = 0;
    while (p.pixels < p.maxScrollExtent) {
      p.jumpTo((p.pixels + 600).clamp(0, p.maxScrollExtent));
      await pages(t, once: true);
      most = math.max(most, find.byType(PdfPageView, skipOffstage: false).evaluate().length);
    }
    expect(most, inInclusiveRange(2, 6), reason: 'of forty pages only the near ones are held');
    await toEnd(t);
    await pages(t);
    expect(find.text('Love'), findsOneWidget);
    await picture(t, 'reader-pdf-end');
  });

  testWidgets('a PDF page: two fingers enlarge it, one finger moves it, pinching brings it back', (t) async {
    final s = Stage();
    s.pieces[paper]!.addAll({'text': 'pdf', 'body': [], 'images': []});
    await s.show(t);
    await open(t, paperTitle);
    await pages(t);
    final p = article(t)..jumpTo(260);
    await pages(t, once: true);
    final page = find.byType(PdfPageZoom).first;
    PdfPageZoomState zoom() => t.state<PdfPageZoomState>(page);
    final box = t.getRect(page), mid = box.center;
    final at = p.pixels;

    // one finger on a page at its own size moves the article, not the page
    await t.dragFrom(mid, const Offset(0, -80));
    await t.pump();
    expect(zoom().scale, 1);
    expect(p.pixels, greaterThan(at));
    p.jumpTo(at);
    await t.pump();

    // two fingers apart: larger, the article stands still, the page keeps its frame
    final a = await t.startGesture(mid - const Offset(20, 0), pointer: 1);
    final b = await t.startGesture(mid + const Offset(20, 0), pointer: 2);
    for (var i = 1; i <= 10; i++) {
      await a.moveBy(const Offset(-8, -3));
      await b.moveBy(const Offset(8, 3));
      await t.pump();
    }
    await a.up();
    await b.up();
    await t.pump();
    expect(zoom().scale, closeTo(5, .01), reason: 'not beyond five times');
    expect(p.pixels, at);
    expect(t.getRect(page), box);
    final shift = zoom().shift;
    expect(shift.dx, closeTo(-box.width * 2, 30), reason: 'enlarged around the place between the fingers');
    await pages(t, once: true);
    await picture(t, 'reader-pdf-enlarged');

    // enlarged, one finger moves the page sideways and the article stays
    await t.dragFrom(mid, const Offset(60, 0));
    await t.pump();
    expect(zoom().shift.dx, closeTo(shift.dx + 60, 1));
    expect(p.pixels, at);
    // at its edge it stops
    await t.dragFrom(mid, const Offset(5000, 0));
    await t.pump();
    expect(zoom().shift.dx, 0);
    // what goes beyond the page's top edge moves the article
    final top = zoom().shift.dy;
    await t.dragFrom(mid, Offset(0, -top + 90));
    await t.pump();
    expect(zoom().shift.dy, 0);
    expect(p.pixels, closeTo(at - 90, 1));

    // two fingers together: back to its own size and place
    final c = await t.startGesture(mid - const Offset(150, 0), pointer: 3);
    final d = await t.startGesture(mid + const Offset(150, 0), pointer: 4);
    for (var i = 1; i <= 10; i++) {
      await c.moveBy(const Offset(14, 0));
      await d.moveBy(const Offset(-14, 0));
      await t.pump();
    }
    await c.up();
    await d.up();
    await t.pump();
    expect(zoom().scale, 1);
    expect(zoom().shift, Offset.zero);
  });

  testWidgets('reader, a PDF that did not come', (t) async {
    final s = Stage()..pdf = null;
    s.pieces[paper]!.addAll({'text': 'pdf', 'body': [], 'images': []});
    await s.show(t);
    await open(t, paperTitle);
    expect(find.textContaining('The PDF did not come'), findsOneWidget);
    expect(find.text('Love'), findsOneWidget);
    await picture(t, 'reader-pdf-missing');
  });

  testWidgets('reader, only the link', (t) async {
    final s = Stage();
    s.pieces[paper]!.addAll({'text': 'link', 'body': [], 'images': []});
    await s.show(t);
    await open(t, paperTitle);
    expect(find.textContaining('ABSTRACT'), findsNothing);
    expect(find.bySemanticsLabel('The paper at arXiv'), findsOneWidget);
    await picture(t, 'reader-link');
  });

  testWidgets('reader, large text on a narrow phone', (t) async {
    await Stage().show(t, size: const Size(320, 568), text: 1.6);
    await open(t, paperTitle);
    await picture(t, 'reader-top-320-large');
    for (var i = 0; i < 12; i++) {
      await t.drag(find.byType(SelectionArea), const Offset(0, -500)); // an overflow anywhere fails the test
      await t.pumpAndSettle();
    }
    await toEnd(t);
    await picture(t, 'reader-end-320-large');
  });

  testWidgets('garden, empty', (t) async {
    await Stage().show(t);
    await t.tap(find.text('GARDEN'));
    await picture(t, 'garden-empty');
  });

  testWidgets('garden, nine flowers, one named, one word crossed out', (t) async {
    final s = Stage()..garden = fixture('garden');
    await s.show(t);
    await t.tap(find.text('GARDEN'));
    await picture(t, 'garden-nine');
    await t.tap(find.bySemanticsLabel('Harness Engineering for Self-Improvement'));
    await picture(t, 'garden-one-named');
    await t.tap(find.text('startups'));
    await t.pumpAndSettle();
    expect([s.events.single['subject'], s.events.single['value']], ['startups', 'less']);
    await picture(t, 'garden-crossed-out');
  });

  testWidgets('garden, large text on a narrow phone', (t) async {
    await (Stage()..garden = fixture('garden')).show(t, size: const Size(320, 568), text: 1.6);
    await t.tap(find.text('GARDEN'));
    await t.pumpAndSettle();
    await t.drag(find.byType(SingleChildScrollView), const Offset(0, -900));
    await picture(t, 'garden-320-large');
  });
}
