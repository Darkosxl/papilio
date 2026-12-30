// The panel for questions at the right of an article: how it opens and
// closes, what stands in it, and what it must leave alone.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/data/asking.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/ui/ask.dart';
import 'package:papilio/ui/pdf.dart';
import 'package:papilio/ui/reader.dart';

import 'golden_test.dart' show paper, paperTitle;
import 'stage.dart';

const essay = 'powerful', essayTitle = 'Making Startups Powerful';
const second = 'And a second one, which is the last.';

Json p(String text) => {'b': 'p', 't': [{'t': text}]};

/// An answer that rests on the essay's second paragraph.
Json rests(String text) => {
      'part': 'article',
      'blocks': [p(text)],
      'passages': [{'block': 1, 'text': second}],
    };

/// The lines the server writes for it.
List<Json> lines(List<Json> answer) => [
      for (final part in answer) ...[
        {'part': part['part']},
        for (final b in part['blocks'] as List) {'text': '${(((b as Json)['t'] as List?)?.first as Json?)?['t'] ?? ''}\n\n'},
        {'passages': part['passages'] ?? const []},
      ],
      {'done': true, 'answer': answer},
    ];

/// A conversation as the server keeps it: a marked passage, an answer with
/// the words it rests on, then one the article does not hold, with a formula.
List<Json> kept = [
  {
    'id': 'q1',
    'at': '2026-12-25T06:10:00+03:00',
    'question': 'Why does it end there?',
    'passage': 'which is the last',
    'answer': [rests('It says so itself: the second paragraph is the last one, and nothing follows it.')],
  },
  {
    'id': 'q2',
    'at': '2026-12-25T06:12:00+03:00',
    'question': 'How fast does a startup grow?',
    'passage': null,
    'answer': [
      {'part': 'silent', 'blocks': [], 'passages': []},
      {
        'part': 'general',
        'blocks': [
          {
            'b': 'p',
            't': [
              {'t': 'A common yardstick is growth by a steady rate '},
              {'tex': 'r', 'alt': 'r'},
              {'t': ' a week, so that after '},
              {'tex': 't', 'alt': 't'},
              {'t': ' weeks'},
            ],
          },
          {'b': 'math', 'tex': r'x_t = x_0 (1 + r)^t', 'alt': 'x_t = x_0 (1 + r)^t'},
        ],
        'passages': [],
      },
    ],
  },
];

Finder get mark => find.text('\u2039');
Finder get field => find.byType(CupertinoTextField);
AskSideState side(WidgetTester t) => t.state<AskSideState>(find.byType(AskSide));

Future<Stage> reading(WidgetTester t, {String title = essayTitle, Size size = const Size(390, 844), double text = 1, Stage? stage}) async {
  final s = stage ?? Stage();
  await s.show(t, size: size, text: text);
  await open(t, title);
  return s;
}

Future<void> openPanel(WidgetTester t) async {
  await t.tap(mark);
  await t.pumpAndSettle();
}

Future<void> ask(WidgetTester t, String words) async {
  await t.enterText(field, words);
  await t.testTextInput.receiveAction(TextInputAction.send);
  await t.pump();
}

/// Lets an answer come that is written outside the test's own clock.
Future<void> answered(WidgetTester t) async {
  for (var i = 0; i < 5; i++) {
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
  }
  await t.pumpAndSettle();
}

/// A test that draws the panel's soft shadow as a phone does, not as the
/// block a test puts in its place.
void panel(String what, Future<void> Function(WidgetTester t) body, {bool ios = false}) => testWidgets(what, (t) async {
      debugDisableShadows = false;
      try {
        await body(t);
      } finally {
        debugDisableShadows = true;
      }
    }, variant: ios ? TargetPlatformVariant.only(TargetPlatform.iOS) : const DefaultTestVariant());

void main() {
  setUpAll(loadFonts);

  panel('closed at every opening: one small mark at the edge that stands still', (t) async {
    final s = await reading(t);
    expect(mark, findsOneWidget);
    expect(field, findsNothing);
    expect(s.asked, isEmpty);
    final at = t.getRect(mark), screen = t.getSize(find.byType(MaterialApp));
    expect(screen.width - at.right, 7);
    expect(at.center.dy, closeTo(screen.height / 2, 1));
    await t.drag(find.byType(CustomScrollView), const Offset(0, -40));
    await t.pumpAndSettle();
    expect(t.getRect(mark), at, reason: 'the article moves under it');
    // open, ask nothing, leave, come again: closed
    await openPanel(t);
    expect(field, findsOneWidget);
    side(t).close();
    await t.pumpAndSettle();
    await leave(t);
    await open(t, essayTitle);
    expect(field, findsNothing);
    expect(mark, findsOneWidget);
  });

  panel('empty: nothing but the field with its small grey word, and the keyboard at once', (t) async {
    t.view.viewInsets = const FakeViewPadding(bottom: 292 * 2); // where the keyboard will stand
    await reading(t);
    await openPanel(t);
    expect(t.testTextInput.isVisible, isTrue);
    expect(find.text('Ask'), findsOneWidget);
    final panel = t.getRect(find.byType(SelectionArea).last);
    expect(panel.left, closeTo(390 * .16, 1.5), reason: 'the article stays in sight at the left');
    expect(t.getRect(field).bottom, lessThan(844 - 292));
    expect(find.descendant(of: find.byType(AskSide), matching: find.byType(Quoted)), findsNothing);
    await picture(t, 'ask-empty');
  });

  panel('it opens by a pull from the right edge only, and closes by a swipe to the right or a tap on the article', (t) async {
    await reading(t);
    // a finger that starts in the text does not open it
    await t.dragFrom(const Offset(330, 500), const Offset(-200, 0));
    await t.pumpAndSettle();
    expect(field, findsNothing);
    await t.dragFrom(const Offset(383, 500), const Offset(-200, 0));
    await t.pumpAndSettle();
    expect(field, findsOneWidget);
    expect(side(t).isOpen, isTrue);
    // a little to the right and let go: it stays
    await t.dragFrom(const Offset(250, 300), const Offset(60, 0));
    await t.pumpAndSettle();
    expect(side(t).isOpen, isTrue);
    // a slow move over a third of it is enough, no flick needed
    await t.timedDragFrom(const Offset(250, 300), const Offset(140, 0), const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(side(t).isOpen, isFalse);
    expect(field, findsNothing);
    // and so it is for opening: slowly a third of the way in, and it comes
    await t.timedDragFrom(const Offset(383, 500), const Offset(-140, 0), const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(side(t).isOpen, isTrue);
    await t.dragFrom(const Offset(250, 300), const Offset(220, 0));
    await t.pumpAndSettle();
    expect(side(t).isOpen, isFalse);
    expect(field, findsNothing);
    // a phone under load may tell of a whole swipe in one move: that is enough too
    await openPanel(t);
    var g = await t.startGesture(const Offset(180, 300));
    await g.moveBy(const Offset(190, 0));
    await g.up();
    await t.pumpAndSettle();
    expect(side(t).isOpen, isFalse, reason: 'closed by a swipe that came as one move');
    g = await t.startGesture(const Offset(385, 500));
    await g.moveBy(const Offset(-190, 0));
    await g.up();
    await t.pumpAndSettle();
    expect(side(t).isOpen, isTrue, reason: 'and opened by one from the edge');
    await t.tapAt(const Offset(30, 300));
    await t.pumpAndSettle();
    expect(field, findsNothing);
    expect(find.byType(ReaderScreen), findsOneWidget, reason: 'the tap closed the panel, nothing else');
  });

  panel('he asks: the question stands at once with one still mark, then the words, and what they rest on', (t) async {
    final s = await reading(t);
    s
      ..hold = Completer<void>()
      ..answer = (_) => lines([rests('Because the second paragraph says it is the last.')]);
    await openPanel(t);
    await ask(t, 'Why does it end?');
    expect(find.text('Why does it end?'), findsOneWidget);
    expect(t.widget<CupertinoTextField>(field).controller!.text, isEmpty);
    expect(s.asked.single, containsPair('question', 'Why does it end?'));
    expect(s.asked.single, containsPair('piece', essay));
    await t.pump(const Duration(seconds: 3));
    expect(t.hasRunningAnimations, isFalse, reason: 'nothing moves, blinks or counts while he waits');
    expect(find.bySemanticsLabel('The answer is on its way'), findsOneWidget);
    await picture(t, 'ask-waiting');
    s.hold!.complete();
    await answered(t);
    expect(find.textContaining('Because the second paragraph'), findsOneWidget);
    expect(find.bySemanticsLabel('The answer is on its way'), findsNothing);
    expect(find.byType(Quoted), findsOneWidget);
    expect(s.library.history.running, isNotNull, reason: 'the visit goes on while he asks');
  });

  panel('a conversation: shown at once, keyboard down; marked words, answers, formulas, what is not from the article', (t) async {
    final s = Stage()..asks[essay] = kept;
    await reading(t, stage: s);
    // asked here on another day: the phone has kept it
    await t.runAsync(() => s.library.conversation(essay).refresh());
    await openPanel(t);
    await answered(t);
    expect(t.testTextInput.isVisible, isFalse, reason: 'first for reading');
    expect(find.text('NOT FROM THE ARTICLE'), findsOneWidget);
    expect(find.text('The article does not say.'), findsOneWidget);
    expect(find.byType(Quoted), findsNWidgets(2));
    await picture(t, 'ask-answer');
    // his next question goes under them
    s.answer = (_) => lines([rests('Yes.')]);
    await t.tap(field);
    await t.pump();
    expect(t.testTextInput.isVisible, isTrue);
    await ask(t, 'Is that all?');
    await answered(t);
    expect(find.text('Is that all?'), findsOneWidget);
    expect(t.getTopLeft(find.text('Is that all?')).dy, greaterThanOrEqualTo(62), reason: 'the new question is in sight');
    expect(t.getTopLeft(find.text('Is that all?')).dy, lessThan(t.getTopLeft(field).dy));
  });

  panel('marked words for a new question stay in sight when the keyboard comes up under a long conversation', (t) async {
    final s = Stage()..asks[essay] = [...kept, ...kept.map((q) => {...q, 'id': '${q['id']}b', 'at': '2026-12-25T07:${q['id'] == 'q1' ? 10 : 12}:00+03:00'})];
    await reading(t, stage: s);
    await t.runAsync(() => s.library.conversation(essay).refresh());
    side(t).open(passage: 'which is the last');
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, isTrue);
    // the keyboard rises a moment after the panel is there
    for (final high in const [100.0, 200.0, 300.0, 336.0]) {
      t.view.viewInsets = FakeViewPadding(bottom: high * 2);
      await t.pump(const Duration(milliseconds: 60));
    }
    await t.pumpAndSettle();
    final marked = t.getRect(find.byType(Quoted).last);
    expect(marked.bottom, lessThanOrEqualTo(t.getRect(field).top), reason: 'above the field, not under the keyboard');
    expect(marked.top, greaterThanOrEqualTo(0));
    expect(t.getRect(field).bottom, lessThan(844 - 336));
  });

  panel('the words an answer rests on lead into the article: the panel closes and they stand there', (t) async {
    final s = Stage()..asks[essay] = kept;
    await reading(t, stage: s);
    await openPanel(t);
    await answered(t);
    final reader = t.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(reader.shown.value, isNull);
    await t.tap(find.textContaining(second).last);
    await t.pumpAndSettle();
    expect(side(t).isOpen, isFalse);
    expect(field, findsNothing);
    expect(reader.shown.value?.at, 1);
    expect(find.byType(ReaderScreen), findsOneWidget);
    expect(s.library.history.running, isNotNull);
  });

  panel('without a connection the question waits as not sent, and goes when he sends it', (t) async {
    final s = await reading(t);
    s
      ..up = false
      ..answer = (_) => lines([rests('Now it came.')]);
    await openPanel(t);
    await ask(t, 'Does this go out?');
    await answered(t);
    expect(find.text('Not sent.'), findsOneWidget);
    expect(find.text('Send'), findsOneWidget);
    expect(s.asked, isEmpty);
    await picture(t, 'ask-not-sent');
    await t.pump(const Duration(minutes: 5));
    expect(s.asked, isEmpty, reason: 'it never goes by itself');
    s.up = true;
    await t.tap(find.text('Send'));
    await answered(t);
    expect(find.text('Not sent.'), findsNothing);
    expect(find.textContaining('Now it came.'), findsOneWidget);
    expect(s.asked, hasLength(1));
  });

  panel('a refusal is shown in the server\'s own words', (t) async {
    final s = await reading(t);
    s.refuse = (429, {'code': 'enough', 'message': 'The night is at work. Questions open again at 04:20.'});
    await openPanel(t);
    await ask(t, 'What is a startup?');
    await answered(t);
    expect(find.text('The night is at work. Questions open again at 04:20.'), findsOneWidget);
    expect(find.text('Not sent.'), findsNothing);
    expect(find.text('Send'), findsOneWidget);
    await picture(t, 'ask-refused');
  });

  panel('an answer that stops early keeps what came, and can be asked again', (t) async {
    final s = await reading(t);
    s.answer = (_) => [
          {'part': 'article'},
          {'text': 'It begins to say that the second paragraph'},
        ];
    await openPanel(t);
    await ask(t, 'Why does it end?');
    for (var i = 0; i < 8; i++) {
      await answered(t);
      await t.pump(const Duration(seconds: 8));
    }
    await answered(t);
    expect(find.text('The answer stopped early.'), findsOneWidget);
    expect(find.text('Ask again'), findsOneWidget);
    expect(find.textContaining('It begins to say'), findsOneWidget);
    await picture(t, 'ask-stopped');
    s.answer = (_) => lines([rests('It begins to say that the second paragraph is the last.')]);
    await t.tap(find.text('Ask again'));
    await answered(t);
    expect(find.text('The answer stopped early.'), findsNothing);
    expect(find.textContaining('is the last.'), findsWidgets);
    expect({for (final q in s.asked) q['id']}, hasLength(1), reason: 'the same question, not a second one');
  });

  panel('marked text has "Ask" beside Copy: the panel opens with the passage quoted, and it goes with his question', (t) async {
    final s = await reading(t);
    s.answer = (_) => lines([rests('It is the last one.')]);
    await t.longPressAt(t.getCenter(find.textContaining(second)));
    await t.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Ask'), findsOneWidget);
    expect(t.getCenter(find.text('Ask')).dx, greaterThan(t.getCenter(find.textContaining('Select')).dx), reason: 'the last, as drawn');
    await picture(t, 'ask-menu'); // its words are set in the phone's own typeface, which a test does not have
    await t.tap(find.text('Ask'));
    await t.pumpAndSettle();
    expect(find.text('Copy'), findsNothing);
    expect(side(t).isOpen, isTrue);
    expect(t.testTextInput.isVisible, isTrue);
    final quoted = t.widget<Quoted>(find.byType(Quoted)).words;
    expect(second, contains(quoted));
    expect(quoted, isNotEmpty);
    await picture(t, 'ask-marked');
    await ask(t, 'What does this mean?');
    await answered(t);
    expect(s.asked.single, containsPair('passage', quoted));
    // closed without asking, the marked words are not kept for another time
    side(t).close();
    await t.pumpAndSettle();
    side(t).open(passage: 'other words');
    await t.pumpAndSettle();
    side(t).close();
    await t.pumpAndSettle();
    await openPanel(t);
    expect(find.text('other words'), findsNothing);
  }, ios: true);

  panel('text is marked by a long press everywhere, also at the right margin and beside the mark', (t) async {
    await reading(t, title: paperTitle);
    final abstract = t.getRect(find.textContaining('Sparse autoencoders (SAEs)'));
    final at = t.getRect(mark);
    // on the last letters of a line, level with the mark and under its tap area
    final press = Offset(abstract.right - 16, at.center.dy - 12);
    expect(Rect.fromLTRB(390 - 44, at.center.dy - 22, 390, at.center.dy + 22).contains(press), isTrue);
    await t.longPressAt(press);
    await t.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    expect(side(t).isOpen, isFalse);
    expect(find.text('Ask'), findsOneWidget);
  }, ios: true);

  panel('more than a question can carry: no "Ask" in the menu', (t) async {
    final s = Stage();
    s.pieces[essay]!['body'] = [p('A long paragraph. ' * 400), p(second)];
    await reading(t, stage: s);
    final region = t.state<SelectableRegionState>(find.byType(SelectableRegion).first);
    await t.longPressAt(t.getTopLeft(find.textContaining('A long paragraph.')) + const Offset(60, 60));
    await t.pumpAndSettle();
    expect(find.text('Ask'), findsOneWidget);
    region.selectAll(SelectionChangedCause.toolbar);
    await t.pumpAndSettle();
    final all = t.state<ReaderScreenState>(find.byType(ReaderScreen)).marked ?? '';
    expect(all.runes.length, greaterThan(Conversation.longestPassage));
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Ask'), findsNothing);
  }, ios: true);

  panel('the swipe from the left edge leaves the article; with the panel open it closes the panel first', (t) async {
    await reading(t);
    await openPanel(t);
    await t.dragFrom(const Offset(4, 400), const Offset(300, 0));
    await t.pumpAndSettle();
    expect(find.byType(ReaderScreen), findsOneWidget, reason: 'never out of the article with the panel open');
    expect(side(t).isOpen, isFalse);
    // the way back by its word does the same
    await openPanel(t);
    t.state<NavigatorState>(find.byType(Navigator)).maybePop();
    await t.pumpAndSettle();
    expect(find.byType(ReaderScreen), findsOneWidget);
    expect(side(t).isOpen, isFalse);
    await t.dragFrom(const Offset(4, 400), const Offset(300, 0));
    await t.pumpAndSettle();
    expect(find.byType(ReaderScreen), findsNothing);
  }, ios: true);

  panel('a PDF has the mark too; an enlarged page keeps its one finger, also at the right edge', (t) async {
    final s = Stage();
    s.pieces[paper]!.addAll({'text': 'pdf', 'body': [], 'images': []});
    await reading(t, title: paperTitle, stage: s);
    await pages(t);
    article(t).jumpTo(260);
    await pages(t, once: true);
    expect(mark, findsOneWidget);
    final page = find.byType(PdfPageZoom).first, mid = t.getRect(page).center;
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
    final zoom = t.state<PdfPageZoomState>(page), shift = zoom.shift.dx;
    expect(zoom.scale, greaterThan(1));
    await t.dragFrom(Offset(385, mid.dy), const Offset(-80, 0));
    await t.pumpAndSettle();
    expect(zoom.shift.dx, closeTo(shift - 80, 1), reason: 'the page moved');
    expect(side(t).isOpen, isFalse, reason: 'and the panel stayed away');
    // the mark still opens it
    await openPanel(t);
    expect(side(t).isOpen, isTrue);
    side(t).close();
    await t.pumpAndSettle();
  });

  panel('typing counts as being there; opening the panel does not end the visit', (t) async {
    final s = await reading(t);
    final visit = s.library.history.running!;
    await openPanel(t);
    await t.pump(const Duration(minutes: 3));
    await t.enterText(field, 'W');
    await t.pump(const Duration(seconds: 30));
    await t.enterText(field, 'Wh');
    await t.pump(const Duration(seconds: 30));
    expect(s.library.history.running, same(visit));
    side(t).close();
    await t.pumpAndSettle();
    await leave(t);
    await t.pumpAndSettle();
    final sent = s.visits.single;
    expect(sent['active'], inInclusiveRange(55, 200), reason: 'the minute of typing is counted, the three idle ones before are not all');
  });

  panel('with reduced motion the panel is simply there', (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await reading(t);
    await t.tap(mark);
    await t.pump();
    await t.pump();
    expect(field, findsOneWidget);
    expect(t.getRect(find.byType(SelectionArea).last).left, closeTo(390 * .16, 1.5));
  });

  panel('a conversation on a narrow phone with large text', (t) async {
    final s = Stage()..asks[essay] = kept;
    await reading(t, stage: s, size: const Size(320, 568), text: 1.6);
    await openPanel(t);
    await answered(t);
    expect(t.takeException(), isNull);
    await picture(t, 'ask-answer-320-large');
  });
}
