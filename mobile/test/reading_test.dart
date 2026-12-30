// Visits, places and seen titles on the screen itself. The phone's time is the
// test's own: pump moves it on.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/data/answer.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/ui/pdf.dart';
import 'package:papilio/ui/reader.dart';

import 'stage.dart';

const paper = 'arxiv-2612.36745';
const title = 'Measuring and Improving Sparse Autoencoder Monosemanticity';
const s1 = Duration(seconds: 1);

/// Seven hundred made-up paragraphs, each with its number.
List<Json> long([int count = 700]) => [
      for (var i = 0; i < count; i++)
        {
          'b': 'p',
          't': [{'t': 'Paragraph $i. ${'Some words that say nothing at all. ' * (1 + i * 7 % 13)}'}],
        },
    ];

/// Empty pages, by turns tall (300 by 900) and wide (600 by 300).
String mixedPdf(int count) {
  final out = StringBuffer('%PDF-1.4\n'), at = <int>[];
  void object(String s) {
    at.add(out.length);
    out.write('${at.length} 0 obj\n$s\nendobj\n');
  }

  object('<< /Type /Catalog /Pages 2 0 R >>');
  object('<< /Type /Pages /Count $count /Kids [${[for (var i = 0; i < count; i++) '${i + 3} 0 R'].join(' ')}] >>');
  for (var i = 0; i < count; i++) {
    object('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${i.isEven ? '300 900' : '600 300'}] >>');
  }
  final xref = out.length;
  out.write('xref\n0 ${at.length + 1}\n0000000000 65535 f \n');
  for (final a in at) {
    out.write('${'$a'.padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer\n<< /Size ${at.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return '$out';
}

Json p_(String text) => {'b': 'p', 't': [{'t': text}]};

void main() {
  setUpAll(loadFonts);

  Stage stage({List<Json>? body, int? place, String rev = 'r1'}) {
    final s = Stage();
    if (body != null) s.pieces[paper]!.addAll({'body': body, 'images': []});
    for (final p in [s.pieces[paper]!, s.items.firstWhere((i) => i['id'] == paper)]) {
      p.addAll({'place': place, 'rev': rev});
    }
    return s;
  }

  Json saved(Stage s) => (((s.library.disk.json('history.json') as Json)['visits']) as List).single as Json;

  void life(WidgetTester t, List<AppLifecycleState> states) => states.forEach(t.binding.handleAppLifecycleStateChanged);
  const away = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  const back = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

  double topOf(WidgetTester t, int n) => t.getTopLeft(find.textContaining('Paragraph $n. ')).dy;

  testWidgets('saved every 15 seconds; idle after two minutes; a drag wakes it', (t) async {
    final s = stage(body: long());
    await s.show(t);
    await open(t, title);
    final n = saved(s)['n'] as int;
    await t.pump(s1 * 16);
    expect(saved(s)['n'], n + 1);
    expect(saved(s)['active'], inInclusiveRange(14, 17));
    for (var i = 0; i < 20; i++) {
      await t.pump(s1 * 15);
    }
    expect(saved(s)['active'], inInclusiveRange(119, 122));
    final before = saved(s)['active'] as int;
    await t.drag(find.byType(SelectionArea), const Offset(0, -300));
    await t.pump(s1 * 31);
    expect(saved(s)['active'], greaterThanOrEqualTo(before + 15));
    expect((saved(s)['twentieths'] as List).cast<int>().reduce((a, b) => a + b), saved(s)['active']);
    expect(s.visits, isEmpty, reason: 'he is still reading');
  });

  testWidgets('the background stops the count, saves and sends; the visit goes on after it', (t) async {
    final s = stage(body: long());
    await s.show(t);
    await open(t, title);
    await t.pump(s1 * 10);
    life(t, away);
    await t.pumpAndSettle();
    final first = s.visits.single;
    expect(first['closed_at'], isNull);
    await t.pump(s1 * 100);
    life(t, back);
    await t.pump(s1 * 5);
    await t.tapAt(const Offset(200, 700));
    await t.pump(s1 * 5);
    await leave(t);
    expect(s.visits.map((v) => v['id']).toSet(), {first['id']});
    expect(s.visits.last['active'], (first['active'] as int) + 5, reason: 'neither the 100 seconds nor those before he touched it');
    expect(s.visits.last['closed_at'], isNotNull);
    expect([s.visits.last['from'], s.visits.last['morning'], s.visits.last['position']], ['morning', s.morning['date'], 1]);
  });

  testWidgets('opens at the block he stopped at, with only the text near it built', (t) async {
    final s = stage(body: long(), place: 437);
    await s.show(t, inset: const EdgeInsets.only(top: 59, bottom: 34));
    await t.tap(find.text(title));
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    expect(topOf(t, 437), closeTo(59 + 16, 1), reason: 'from the first picture on');
    await t.pumpAndSettle();
    expect(topOf(t, 437), closeTo(59 + 16, 1));
    expect(find.byType(RichText, skipOffstage: false).evaluate().length, lessThan(120));
    await leave(t);
    final v = s.visits.single;
    expect([v['place'], v['rev']], [437, 'r1'], reason: 'looking and leaving does not move the place');
    expect(v['start'], inInclusiveRange(60, 66));

    // and again from what the phone knows itself; upwards it goes to the title
    await open(t, title);
    expect(topOf(t, 437), closeTo(59 + 16, 1));
    await t.drag(find.byType(SelectionArea), const Offset(0, 400));
    await t.pumpAndSettle();
    expect(find.textContaining('Paragraph 436. '), findsOneWidget);
    final p = article(t);
    for (var last = double.infinity; p.pixels != last;) {
      last = p.pixels;
      p.jumpTo(p.minScrollExtent);
      await t.pumpAndSettle();
    }
    expect(find.text(title).hitTestable(), findsOneWidget);
    await leave(t);
    expect(s.visits.last['place'], 0);
    await open(t, title);
    expect(find.text(title).hitTestable(), findsOneWidget, reason: 'block 0 is the top, title and all');
  });

  testWidgets('the text comes only now: it still opens at the place', (t) async {
    final s = stage(body: long(), place: 200);
    await s.show(t);
    s.library.disk.delete('pieces/$paper.json');
    await open(t, title);
    expect(topOf(t, 200), closeTo(16, 1));
  });

  void atTop(WidgetTester t, Stage s) {
    expect(find.text(title).hitTestable(), findsOneWidget);
    expect(article(t).pixels, 0);
    final v = s.library.history.running!.json;
    expect([v['start'], v['end'], v['place']], [lessThan(40), false, 0], reason: 'he has read nothing of its end');
  }

  testWidgets('a place past the end of a changed text is the top', (t) async {
    final s = stage(body: long(40), place: 40, rev: 'r2');
    await s.show(t);
    await open(t, title);
    atTop(t, s);
    await leave(t);
    expect(s.visits.single['rev'], 'r2');
  });

  testWidgets('a place in the last blocks of a changed text is kept, without a gap below', (t) async {
    final s = stage(body: long(40), place: 39, rev: 'r2');
    await s.show(t);
    await open(t, title);
    expect(find.textContaining('Paragraph 39. '), findsOneWidget);
    expect(article(t).pixels, article(t).maxScrollExtent);
    expect(844 - t.getBottomLeft(find.text('Love')).dy, inInclusiveRange(90, 125));
  });

  testWidgets('the text on the phone is the older, longer one: the newer opens at the top', (t) async {
    final s = stage(body: long(), place: 437);
    await s.show(t);
    final old = s.pieces[paper]!;
    s.pieces[paper] = {...old, 'rev': 'r2', 'body': long(40)};
    s.items[1]['rev'] = 'r2';
    await s.library.refresh();
    await t.pumpAndSettle();
    s.library.disk.writeJson('pieces/$paper.json', old);
    s.wait = const Duration(seconds: 5); // it comes while he already stands in the old one
    await t.tap(find.text(title));
    await t.pump();
    await t.pump(s1);
    expect(topOf(t, 437), closeTo(16, 1));
    await t.pump(s1 * 5);
    await t.pumpAndSettle();
    expect(find.text(title).hitTestable(), findsOneWidget);
    expect(article(t).pixels, 0);
  });

  testWidgets('a page number is not a block number: from PDF to text and back it opens at the top', (t) async {
    final s = stage(body: long());
    final text = s.pieces[paper]!, pdf = {...text, 'text': 'pdf', 'body': [], 'images': [], 'rev': 'p1'};
    await s.show(t);
    void now(Json p) {
      s.pieces[paper] = p;
      s.items[1].addAll({'rev': p['rev'], 'text': p['text'], 'place': s.visits.isEmpty ? null : s.visits.last['place']});
    }

    now(pdf);
    await s.library.refresh();
    await open(t, title);
    await pages(t);
    article(t).jumpTo(9000);
    await pages(t);
    await leave(t);
    expect(s.visits.last['place'], greaterThan(10));

    now(text);
    await s.library.refresh();
    await t.pumpAndSettle();
    await open(t, title);
    atTop(t, s);
    article(t).jumpTo(4000);
    await t.pumpAndSettle();
    await leave(t);
    expect(s.visits.last['place'], inInclusiveRange(5, 39), reason: 'a page with this number exists too');

    now(pdf);
    await s.library.refresh();
    await t.pumpAndSettle();
    await open(t, title);
    await pages(t);
    atTop(t, s);
    await leave(t);
  });

  testWidgets('a PDF with fewer pages than before opens at the top', (t) async {
    final s = stage(place: 40);
    s.pieces[paper]!.addAll({'text': 'pdf', 'body': [], 'images': []});
    await s.show(t);
    await open(t, title);
    await pages(t);
    atTop(t, s);
  });

  testWidgets('pages of different sizes: their true heights are known when it opens', (t) async {
    final s = stage(place: 9);
    s.pieces[paper]!.addAll({'text': 'pdf', 'body': [], 'images': []});
    final file = File('${Directory.systemTemp.createTempSync('papilio').path}/mixed.pdf')..writeAsStringSync(mixedPdf(20));
    addTearDown(() => file.parent.deleteSync(recursive: true));
    s.pdf = file.path;
    await s.show(t);
    await open(t, title);
    await pages(t);
    final first = find.byType(PdfPageZoom).first;
    expect(t.widget<PdfPageZoom>(first).number, 10);
    expect(t.getTopLeft(first).dy, closeTo(8, .1));
    expect(t.getSize(first).height, closeTo(390 * 300 / 600, .1), reason: 'a wide one');
    await leave(t);
    expect(s.visits.single['place'], 9);
  });

  group('show a place', () {
    const third = 844 / 3;
    ReaderScreenState reader(WidgetTester t) => t.state(find.byType(ReaderScreen));
    Json fold(int count) => {
          'b': 'fold',
          't': [{'t': 'Appendix A'}],
          'blocks': [for (var i = 0; i < count; i++) {'b': 'p', 't': [{'t': 'Inside $i. ${'Words of the appendix. ' * 12}'}]}],
        };
    int built() => find.byType(RichText, skipOffstage: false).evaluate().length;

    testWidgets('far down in a long text, without building the way there', (t) async {
      final s = stage(body: long());
      await s.show(t);
      await open(t, title);
      article(t).jumpTo(3000);
      await t.pumpAndSettle();
      final before = s.library.history.running!.json;
      expect(reader(t).show(const Passage('Paragraph 612. Some words', 612, null)), isTrue);
      await t.pump();
      expect(topOf(t, 612), closeTo(third + 16, 1), reason: 'in the very next picture');
      expect(built(), lessThan(120));
      expect(reader(t).shown.value!.block, 612);
      await t.pumpAndSettle();
      expect(topOf(t, 612), closeTo(third + 16, 1));
      final v = s.library.history.running!.json;
      expect([v['start'], v['end']], [before['start'], false]);
      expect(v['stop'], inInclusiveRange(86, 90));
      expect(v['place'], inInclusiveRange(608, 611), reason: 'as after scrolling there: the block at the top');

      // the same place again after he scrolled on, and then one before it
      await t.drag(find.byType(SelectionArea), const Offset(0, -500));
      await t.pumpAndSettle();
      expect(reader(t).show(const Passage('Paragraph 612. Some words', 612, null)), isTrue);
      await t.pumpAndSettle();
      expect(topOf(t, 612), closeTo(third + 16, 1));
      expect(reader(t).show(const Passage('Paragraph 40. Some', 40, null)), isTrue);
      await t.pumpAndSettle();
      expect(topOf(t, 40), closeTo(third + 16, 1));
      expect(built(), lessThan(120));
      await toEnd(t);
      expect(find.text('Love'), findsOneWidget);
      expect(s.library.history.running!.json['end'], isTrue);
    });

    testWidgets('inside an appendix, closed and far away, and once more when it is open', (t) async {
      final s = stage(body: [...long(200), fold(30), p_('After it.')]);
      await s.show(t);
      await open(t, title);
      for (final i in [17, 3]) {
        expect(reader(t).show(Passage('Inside $i. Words', 200, i)), isTrue);
        await t.pump();
        expect(t.getTopLeft(find.textContaining('Inside $i. ')).dy, closeTo(third, 18));
        expect(reader(t).shown.value!.inner, i);
        await t.pumpAndSettle();
        expect(s.library.history.running!.json['end'], isFalse, reason: 'its last line is far below');
      }
      // and he can close it as before
      article(t).jumpTo(0);
      await t.pumpAndSettle();
      await t.tap(find.text('APPENDIX A'));
      await t.pumpAndSettle();
      expect(find.textContaining('Inside 3. '), findsNothing);
      expect(reader(t).show(const Passage('Inside 3. Words', 200, 3)), isTrue);
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.textContaining('Inside 3. ')).dy, closeTo(third, 18));
    });

    testWidgets('the abstract, and the first blocks: as far as the top allows', (t) async {
      final s = stage(body: long(), place: 300);
      await s.show(t);
      await open(t, title);
      expect(reader(t).show(const Passage('Sparse autoencoders (SAEs)', -1, null)), isTrue);
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.textContaining('Sparse autoencoders (SAEs)')).dy, inInclusiveRange(100, 500));
      expect(find.text('ABSTRACT'), findsOneWidget);
      expect(t.getTopLeft(find.text('ABSTRACT')).dy, lessThan(844 / 2));
      expect(s.library.history.running!.json['place'], 0);
      expect(article(t).pixels, greaterThanOrEqualTo(article(t).minScrollExtent));
    });

    testWidgets('the last blocks: no gap below', (t) async {
      final s = stage(body: long());
      await s.show(t);
      await open(t, title);
      expect(reader(t).show(const Passage('Paragraph 699. Some', 699, null)), isTrue);
      await t.pumpAndSettle();
      expect(find.textContaining('Paragraph 699. ').hitTestable(), findsOneWidget);
      expect(article(t).pixels, lessThanOrEqualTo(article(t).maxScrollExtent));
      expect(844 - t.getBottomLeft(find.text('Love')).dy, inInclusiveRange(90, 125));
    });

    testWidgets('words that are gone, or a PDF: nothing moves', (t) async {
      final s = stage(body: long());
      await s.show(t);
      await open(t, title);
      article(t).jumpTo(2500);
      await t.pumpAndSettle();
      final before = s.library.history.running!.json;
      expect(reader(t).show(const Passage('These words are nowhere', 612, null)), isFalse);
      expect(reader(t).showPlace(null), isFalse);
      await t.pumpAndSettle();
      expect([article(t).pixels, reader(t).shown.value], [2500, null]);
      expect(s.library.history.running!.json['furthest'], before['furthest']);
      await leave(t);

      s.pieces[paper] = {...s.pieces[paper]!, 'text': 'pdf', 'body': [], 'rev': 'p1'};
      s.items[1].addAll({'rev': 'p1', 'text': 'pdf'});
      await s.library.refresh();
      await open(t, title);
      await pages(t);
      expect(reader(t).show(const Passage('Paragraph 3. Some', 3, null)), isFalse);
      await leave(t);
    });
  });

  testWidgets('blocks this app does not know are counted, as the server counts them', (t) async {
    final body = long(300)..insertAll(5, [{'b': 'hologram'}, {'b': 'hologram'}]);
    final s = stage(body: body, place: 102);
    await s.show(t);
    await open(t, title);
    expect(topOf(t, 100), closeTo(16, 1));
    await leave(t);
    expect(s.visits.single['place'], 102);
  });

  testWidgets('the end is the last line, the link is noted', (t) async {
    final s = stage(body: long(30));
    await s.show(t);
    await open(t, title);
    await toEnd(t);
    await t.tapAt(t.getTopLeft(find.textContaining('The paper at arXiv')) + const Offset(30, 10));
    await t.pumpAndSettle();
    article(t).jumpTo(0);
    await t.pumpAndSettle();
    await leave(t);
    final v = s.visits.single;
    expect([v['end'], v['original'], v['furthest'], v['place']], [true, true, 100, 0]);
    expect(v['stop'], v['start']);
  });

  testWidgets('a PDF: the page at the top, and again from there', (t) async {
    final s = Stage();
    s.pieces[paper]!.addAll({'text': 'pdf', 'body': [], 'images': []});
    for (final p in [s.pieces[paper]!, s.items[1]]) {
      p['place'] = 24;
    }
    await s.show(t);
    await open(t, title);
    await pages(t);
    final shown = t.widgetList<PdfPageZoom>(find.byType(PdfPageZoom)).map((p) => p.number).toList();
    expect(shown.first, 25);
    expect(t.getTopLeft(find.byType(PdfPageZoom).first).dy, closeTo(8, .1));
    await leave(t);
    expect([s.visits.single['place'], s.visits.single['end']], [24, false]);
    expect(s.visits.single['start'], inInclusiveRange(60, 65));
  });

  for (final (what, change) in <(String, void Function(Stage))>[
    ('only the link', (s) => s.pieces[paper]!.addAll({'text': 'link', 'body': [], 'images': []})),
    ('a text that is gone', (s) => s.pieces[paper]!.addAll({'gone': true, 'body': [], 'images': []})),
    ('a text that is not here yet', (s) => s.pieces.remove(paper)),
    ('a PDF that did not come', (s) {
      s.pdf = null;
      s.pieces[paper]!.addAll({'text': 'pdf', 'body': [], 'images': []});
    }),
  ]) {
    testWidgets('$what: a visit, but no reading', (t) async {
      final s = stage();
      change(s);
      await s.show(t);
      await open(t, title);
      await t.pump(s1 * 20);
      final link = find.textContaining('The paper at arXiv');
      await t.tapAt(t.getTopLeft(link) + const Offset(30, 10));
      await t.pump(s1 * 20);
      await leave(t);
      final v = s.visits.single;
      expect([v['active'], v['place'], v['furthest'], v['end'], v['original']], [0, null, 0, false, true]);
      expect(v['twentieths'], List.filled(20, 0));
      expect(v['closed_at'], isNotNull);
    });
  }

  testWidgets('a PDF that is slow to come: reading begins with its pages', (t) async {
    final s = stage();
    s.pieces[paper]!.addAll({'text': 'pdf', 'body': [], 'images': []});
    await s.show(t);
    s.wait = const Duration(seconds: 30);
    await t.tap(find.text(title));
    for (var i = 0; i < 29; i++) {
      await t.pump(s1);
    }
    expect(s.library.history.running!.json['active'], 0);
    await t.pump(s1 * 3);
    await pages(t);
    final had = s.library.history.running!.json['active'] as int;
    expect(had, lessThan(3));
    await t.pump(s1 * 10);
    expect(s.library.history.running!.json['active'], had + 10);
    await leave(t);
  });

  testWidgets('back from an article he began, its row says how far he came', (t) async {
    final s = stage(body: long());
    await s.show(t);
    expect(find.textContaining('%'), findsNothing);
    await open(t, title);
    article(t).jumpTo(9000);
    await t.pumpAndSettle();
    article(t).jumpTo(2000);
    await t.pumpAndSettle();
    await leave(t);
    final most = s.visits.single['furthest'] as int;
    expect(most, greaterThan(s.visits.single['stop'] as int));
    expect(find.textContaining('ARXIV\u00A0·\u00A0$most\u00A0%'), findsOneWidget);
    expect(find.textContaining('%'), findsOneWidget);
  });

  testWidgets('the phone is locked in the middle of it: neither time nor visit is lost, none is won', (t) async {
    final s = stage(body: long());
    await s.show(t);
    await open(t, title);
    await t.pump(s1 * 20);
    life(t, away);
    await t.pumpAndSettle();
    final then = s.visits.single['active'];
    await t.pump(const Duration(hours: 1));
    life(t, back);
    await t.pump(s1 * 60); // it lies there, unlocked, untouched
    await leave(t);
    expect([s.visits.last['active'], s.visits.last['id']], [then, s.visits.first['id']]);
  });

  testWidgets('the 15 seconds come round in the background before it could be sent: it is still sent', (t) async {
    final s = stage(body: long());
    await s.show(t);
    await open(t, title);
    await t.pump(s1 * 5);
    s.up = false;
    life(t, away);
    await t.pump(s1);
    final n = saved(s)['n'];
    s.up = true;
    await t.pump(s1 * 28);
    expect(saved(s)['n'], n, reason: 'no saving in the background');
    expect(s.visits, isEmpty);
    await t.pump(s1 * 5);
    await t.pumpAndSettle();
    expect(s.visits.single['n'], n);
    life(t, back);
  });

  testWidgets('a full disk: the reader opens and closes, again and again', (t) async {
    final s = stage(body: long());
    await s.show(t);
    s.disk.full = true;
    for (var i = 0; i < 2; i++) {
      await open(t, title);
      expect(find.byType(SelectionArea), findsOneWidget);
      await leave(t);
      expect(find.byType(SelectionArea), findsNothing);
    }
    expect(s.visits.map((v) => v['id']).toSet(), hasLength(2));
  });

  testWidgets('something else in front for a moment is not reading, and sends nothing', (t) async {
    final s = stage(body: long());
    await s.show(t);
    await open(t, title);
    await t.pump(s1 * 5);
    life(t, [AppLifecycleState.inactive]);
    final then = saved(s)['active'];
    await t.pump(s1 * 40);
    expect(saved(s)['active'], then);
    expect(s.visits, isEmpty);
    life(t, [AppLifecycleState.resumed]);
    await t.tapAt(const Offset(200, 700));
    await t.pump(s1 * 5);
    await leave(t);
    expect(s.visits.single['active'], (then as int) + 5);
  });

  group('seen', () {
    testWidgets('half a row for a second, once', (t) async {
      final s = Stage();
      await s.show(t); // settles in less than a second
      expect(s.library.history.waits, isFalse);
      final screen = t.getRect(find.byType(CustomScrollView));
      final should = <String>[
        for (final i in s.items)
          if (find.text(i['title'] as String).evaluate().isNotEmpty)
            if (t.getRect(find.ancestor(of: find.text(i['title'] as String), matching: find.byWidgetPredicate((w) => w.key == ValueKey(i['id'] as String))).last)
                case final Rect r when r.intersect(screen).height >= r.height / 2)
              i['id'] as String,
      ];
      expect(should.length, inInclusiveRange(4, 11));
      await t.pump(s1);
      life(t, away);
      await t.pumpAndSettle();
      expect(s.seen.map((x) => x['piece']), should);
      expect(s.seen.map((x) => x['position']), List.generate(should.length, (i) => i));
      life(t, back);
      await t.pump(s1 * 3);
      life(t, away);
      await t.pumpAndSettle();
      expect(s.seen, hasLength(should.length));
      life(t, back);
    });

    testWidgets('not when it only runs past, nor under an article, nor in the garden', (t) async {
      final s = Stage();
      await s.show(t, size: const Size(390, 480));
      final list = t.state<ScrollableState>(find.byType(Scrollable).first).position;
      for (var i = 0; i < 6; i++) {
        list.jumpTo(i.isEven ? list.maxScrollExtent : 0); // no row stands in both
        await t.pump();
        await t.pump(const Duration(milliseconds: 600));
      }
      await t.tap(find.text('GARDEN'));
      await t.pump();
      await t.pump(s1 * 5);
      expect(s.library.history.waits, isFalse);
      await t.tap(find.text('MORNING'));
      await t.pump(const Duration(milliseconds: 100));
      await open(t, title);
      await t.pump(s1 * 5);
      expect(s.library.history.waits, isFalse);
      await leave(t);
      await t.pump(s1);
      expect(s.library.history.waits, isTrue);
    });
  });

  testWidgets('the morning is replaced while the list shows: each title counts for the day it stood under', (t) async {
    final s = Stage();
    await s.show(t);
    await t.pump(s1);
    final old = s.morning['date'];
    final first = s.items.first['id'];
    s.morning = {...s.morning, 'date': '2026-12-25', 'items': s.items.reversed.toList()..insert(0, s.items.first)..removeLast()};
    await s.library.refresh();
    await t.pumpAndSettle();
    await t.pump(s1 * 2);
    life(t, away);
    await t.pumpAndSettle();
    final days = {for (final d in [old, '2026-12-25']) d: s.seen.where((x) => x['morning'] == d).toList()};
    expect(days[old]!.map((x) => x['piece']), contains(first));
    expect(days['2026-12-25']!.map((x) => x['piece']), contains(first), reason: 'one per piece and morning');
    for (final x in days['2026-12-25']!) {
      expect(s.items[x['position'] as int]['id'], x['piece']);
    }
    life(t, back);
  });

  testWidgets('a row that had not stood a second when the morning changed starts again', (t) async {
    final s = Stage();
    await s.show(t);
    await t.pump(s1);
    s.morning = {...s.morning, 'date': '2026-12-25'};
    await s.library.refresh();
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    s.morning = {...s.morning, 'date': '2026-12-26'};
    await s.library.refresh();
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    life(t, away);
    await t.pumpAndSettle();
    expect(s.seen.map((x) => x['morning']).toSet(), isNot(anyOf(contains('2026-12-25'), contains('2026-12-26'))));
    life(t, back);
  });

  testWidgets("yesterday's list, today's not there yet: seen and opened for yesterday", (t) async {
    final s = Stage();
    s.morning.addAll({'date': '2026-12-24', 'today': '2026-12-25', 'ready': false, 'note': 'Not yet.'});
    await s.show(t);
    await t.pump(s1);
    await open(t, title);
    await leave(t);
    expect(s.seen, isNotEmpty);
    expect({for (final x in [...s.seen, ...s.visits]) x['morning']}, {'2026-12-24'});
  });

  // How far the percent is from the true one, which needs the whole text laid out.
  Future<double> worst(WidgetTester t, Stage s, String title) async {
    await s.show(t);
    await open(t, title);
    final p = article(t), points = <(double, int)>[];
    var last = -1;
    while (true) {
      await t.pump();
      s.library.history.running!.touched();
      final at = s.library.history.running!.json['stop'] as int;
      expect(at, greaterThanOrEqualTo(last), reason: 'further down is never less');
      last = at;
      points.add((p.pixels + p.viewportDimension, at));
      if (p.pixels >= p.maxScrollExtent) break;
      p.jumpTo(math.min(p.pixels + 200, p.maxScrollExtent));
    }
    expect(last, 100);
    // the head above and the link and votes below are not the article
    final first = points.firstWhere((x) => x.$2 > 0).$1, full = points.firstWhere((x) => x.$2 == 100).$1;
    final zero = first - (full - first) * points.firstWhere((x) => x.$2 > 0).$2 / 100;
    return points.where((x) => x.$2 < 100).map((x) => ((x.$1 - zero) / (full - zero) * 100 - x.$2).abs()).reduce(math.max);
  }

  testWidgets('percent of a long made-up text', (t) async {
    final off = await worst(t, stage(body: long(200)), title);
    debugPrint('made-up text: at most ${off.toStringAsFixed(1)} points off');
    expect(off, lessThan(3));
  });

  for (final name in ['paper', 'essay']) {
    testWidgets('percent of the real $name', skip: !File('../server/fixtures/$name.json').existsSync(), (t) async {
      final s = Stage(folder: '../server/fixtures');
      for (final p in s.pieces.values) {
        if (!s.items.any((i) => i['id'] == p['id'])) s.items.insert(0, {...p}..remove('body'));
      }
      final off = await worst(t, s, fixture(name, '../server/fixtures')['title'] as String);
      debugPrint('real $name: at most ${off.toStringAsFixed(1)} points off');
      expect(off, lessThan(6));
    });
  }
}
