// The third place and a lesson on the screen: the list, a new topic, what the
// teacher writes as it comes, the cards, and 'Learn this' at an article.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/data/learn.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/ui/learn.dart';
import 'package:papilio/ui/lesson.dart';

import 'school.dart';
import 'stage.dart';

Json runs(List<Object> parts) => {
      'b': 'p',
      't': [
        for (final x in parts) x is String ? {'t': x} : x,
      ],
    };

final forceLaw = {
  'kind': 'quiz',
  'question': [p('Which force law gives the pull between two masses?')],
  'details': [
    runs([
      'Here ',
      {'tex': 'r', 'alt': 'r'},
      ' is the distance between them.',
    ]),
  ],
  'options': [
    {
      'value': 'a',
      'label': [
        {'tex': r'F \propto 1/r^3', 'alt': 'F ∝ 1/r³'},
      ],
      'description': [
        {'t': 'the cube of the distance'},
      ],
    },
    {
      'value': 'b',
      'label': [
        {'tex': r'F \propto 1/r^2', 'alt': 'F ∝ 1/r²'},
      ],
      'description': <Json>[],
    },
    {
      'value': 'c',
      'label': [
        {'tex': r'F \propto 1/r', 'alt': 'F ∝ 1/r'},
      ],
      'description': <Json>[],
    },
  ],
  'multi': false,
  'answer': null,
};

final wish = {
  'kind': 'question',
  'question': [p('What do you want from this?')],
  'details': <Json>[],
  'options': [
    {'value': 'two', 'label': 'Why there are two tides a day', 'description': ''},
    {'value': 'height', 'label': 'How to compute their height', 'description': ''},
  ],
  'multi': true,
  'answer': null,
};

Json teacher(List<Json> blocks) => {'kind': 'teacher', 'blocks': blocks};

final opening = teacher([
  runs([
    'Before we start I want to see what you have already. Formulas look like ',
    {'tex': r'F = G\frac{m_1 m_2}{r^2}', 'alt': 'F = G m₁m₂/r²'},
    '.',
  ]),
]);

void main() {
  setUpAll(loadFonts);

  /// Lets lines that wait in the stand-in server arrive and be drawn.
  Future<void> flow(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> toLearn(WidgetTester t) async {
    await t.tap(find.text('LEARN'));
    await t.pumpAndSettle();
  }

  Future<void> begin(WidgetTester t, String topic) async {
    await toLearn(t);
    await t.enterText(find.byType(CupertinoTextField), topic);
    await t.tap(find.text('Start'));
    await t.pumpAndSettle();
    await flow(t);
  }

  testWidgets('learn, before any lesson', (t) async {
    final s = Stage();
    await s.show(t);
    expect(find.text('Any topic, from what you know already.'), findsNothing, reason: 'it is made when he goes there');
    await toLearn(t);
    expect(find.text('Any topic, from what you know already.'), findsOneWidget);
    expect(s.school.moves, isEmpty);
    await picture(t, 'learn-empty');
    // nothing to begin with: Start does nothing
    await t.tap(find.text('Start'));
    await t.pumpAndSettle();
    expect(find.byType(LessonScreen), findsNothing);
  });

  testWidgets('learn, not switched on: the server\'s words stand there and nothing can be begun', (t) async {
    final s = Stage();
    s.school
      ..ready = false
      ..note = 'Lessons need a key that is not set yet.';
    await s.show(t);
    await toLearn(t);
    expect(find.text('Lessons need a key that is not set yet.'), findsOneWidget);
    await t.enterText(find.byType(CupertinoTextField), 'How do tides work?');
    await t.tap(find.text('Start'));
    await t.pumpAndSettle();
    expect(find.byType(LessonScreen), findsNothing);
    expect(s.school.moves, isEmpty);
    await picture(t, 'learn-not-ready');
    // it is switched on: the page sees it by itself
    s.school
      ..ready = true
      ..note = null;
    await t.pump(const Duration(seconds: 9));
    await t.pumpAndSettle();
    expect(find.text('Lessons need a key that is not set yet.'), findsNothing);
  });

  testWidgets('a topic begins a lesson: his words at once, the teacher\'s as they come, then the quiz', (t) async {
    final s = Stage(), first = Completer<void>(), second = Completer<void>();
    s.school.script = [
      first,
      {'text': r'Before we start I want to see **what you have** already. Formulas look like $F = G m_1 m_2 / r^2$.'},
      second,
      {'item': opening},
      {'item': forceLaw},
    ];
    await s.show(t);
    await begin(t, 'How do tides work?');
    expect(find.byType(LessonScreen), findsOneWidget);
    expect(find.text('LESSON'), findsOneWidget);
    expect(find.text('How do tides work?'), findsNWidgets(2), reason: 'the title, and his own words');
    expect(find.text('Thinking'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsNothing, reason: 'it is the teacher\'s turn');
    first.complete();
    await flow(t);
    expect(find.text('Thinking'), findsNothing);
    expect(find.textContaining('what you have already', findRichText: true), findsOneWidget, reason: 'the marks of the running text are not shown');
    expect(find.textContaining('**', findRichText: true), findsNothing);
    await picture(t, 'lesson-coming');
    second.complete();
    await flow(t);
    await t.pumpAndSettle();
    expect(find.text('QUIZ'), findsOneWidget);
    expect(find.text('Answer'), findsOneWidget);
    expect(find.text('I don’t know'), findsOneWidget);
    await picture(t, 'lesson-quiz');
  });

  testWidgets('a quiz: nothing is sent before he picks; his pick, what was right, and the teacher goes on', (t) async {
    final s = Stage();
    s.school
      ..script = [
        {'item': opening},
        {'item': forceLaw},
      ]
      ..key['[{b: p, t: [{t: Which force law gives the pull between two masses?}]}]'] =
          (correct: ['b'], explanation: 'Pull spreads over a sphere, whose area grows with the square.');
    await s.show(t);
    await begin(t, 'How do tides work?');
    await t.pumpAndSettle();
    await t.tap(find.text('Answer'));
    await t.pumpAndSettle();
    expect(s.school.moves, hasLength(1), reason: 'nothing picked: Answer does nothing');
    await t.tap(find.text('the cube of the distance'));
    await t.pumpAndSettle();
    final held = Completer<void>();
    s.school.script = [
      held,
      {
        'item': teacher([p('Not quite. Think of light from a lamp: it thins out over a sphere.')]),
      },
    ];
    await t.tap(find.text('Answer'));
    await flow(t);
    expect(s.school.moves.last['picked'], ['a']);
    expect(s.school.moves.last['note'], isNull);
    expect(find.text('Not right'), findsOneWidget);
    expect(find.text('Answer'), findsNothing, reason: 'an answered card has nothing to tap');
    expect(find.text('Thinking'), findsOneWidget);
    held.complete();
    await flow(t);
    await t.pumpAndSettle();
    expect(find.text('Write to the teacher'), findsOneWidget);
    await picture(t, 'lesson-answered');
  });

  testWidgets('"I don\'t know" is an answer of its own', (t) async {
    final s = Stage();
    s.school.script = [
      {'item': forceLaw},
    ];
    await s.show(t);
    await begin(t, 'Tides');
    await t.pumpAndSettle();
    s.school.script = [];
    await t.tap(find.text('I don’t know'));
    await flow(t);
    await t.pumpAndSettle();
    expect(s.school.moves.last['picked'], isEmpty);
    expect(find.text('Now you know'), findsOneWidget);
  });

  testWidgets('a question with several choices and a note; the plan with its map and what was looked up', (t) async {
    final s = Stage();
    s.school.script = [
      {'item': wish},
    ];
    await s.show(t);
    await begin(t, 'How do tides work?');
    await t.pumpAndSettle();
    expect(find.text('QUESTION'), findsOneWidget);
    expect(find.text('Pick all that fit.'), findsOneWidget);
    expect(find.text('I don’t know'), findsNothing);
    await t.tap(find.text('Why there are two tides a day'));
    await t.tap(find.text('How to compute their height'));
    await t.enterText(find.byType(CupertinoTextField), 'for sailing');
    await t.pumpAndSettle();
    s.school.script = [
      {
        'item': {
          'kind': 'checked',
          'question': 'How is the tidal force usually derived?',
          'sources': [
            {'title': 'A made-up handbook of the sea', 'url': 'https://sea.example/tides'},
          ],
        },
      },
      {
        'item': teacher([
          p('I start from one thing you already hold, and add one idea at a time.'),
          {
            'b': 'fig',
            'images': [
              {'src': '/v1/media/fig1.png', 'w': 600, 'h': 300, 'alt': 'The plan as a map'},
            ],
          },
          p('Does this plan suit you?'),
        ]),
      },
    ];
    await t.tap(find.text('Answer'));
    await flow(t);
    await t.pumpAndSettle();
    expect(s.school.moves.last['picked'], ['two', 'height']);
    expect(s.school.moves.last['note'], 'for sailing');
    expect(find.text('for sailing'), findsOneWidget);
    expect(find.text('How is the tidal force usually derived?'), findsNothing, reason: 'closed until he taps it');
    await t.tap(find.text('Looked up'));
    await t.pumpAndSettle();
    expect(find.text('How is the tidal force usually derived?'), findsOneWidget);
    expect(find.text('A made-up handbook of the sea', findRichText: true), findsOneWidget);
    await picture(t, 'lesson-plan');
    // he says yes in his own words
    s.school.script = [
      {
        'item': teacher([p('Then we begin with the ground.')]),
      },
    ];
    await t.enterText(find.byType(CupertinoTextField), 'Yes, go on.');
    await t.tap(find.text('Send'));
    await flow(t);
    await t.pumpAndSettle();
    expect(s.school.moves.last['text'], 'Yes, go on.');
    expect(find.text('Yes, go on.'), findsOneWidget, reason: 'once, as his words, and no longer in the field');
    expect(find.text('Then we begin with the ground.', findRichText: true), findsOneWidget);
  });

  testWidgets('it broke off: the words for it, and it goes on from there', (t) async {
    final s = Stage();
    s.school.script = [
      {'item': opening},
      {
        'error': {'code': 'no_model', 'message': 'The teacher could not be reached.'},
      },
    ];
    await s.show(t);
    await begin(t, 'Tides');
    await t.pumpAndSettle();
    expect(find.text('The teacher could not be reached.'), findsOneWidget);
    expect(find.text('Go on'), findsOneWidget);
    await picture(t, 'lesson-stopped');
    s.school.script = [
      {
        'item': teacher([p('Here it goes on.')]),
      },
    ];
    await t.tap(find.text('Go on'));
    await flow(t);
    await t.pumpAndSettle();
    expect(s.school.moves.last['again'], isTrue);
    expect(find.text('Go on'), findsNothing);
    expect(find.text('Here it goes on.', findRichText: true), findsOneWidget);
  });

  testWidgets('what the server does not take comes back into the field, with its words above', (t) async {
    final s = Stage();
    await s.show(t);
    await begin(t, 'Tides');
    await t.pumpAndSettle();
    s.school.refuse = (429, {'code': 'enough', 'message': 'That is enough for today.'});
    await t.enterText(find.byType(CupertinoTextField), 'Why two a day?');
    await t.tap(find.text('Send'));
    await flow(t);
    await t.pumpAndSettle();
    expect(find.text('That is enough for today.'), findsOneWidget);
    expect(t.widget<CupertinoTextField>(find.byType(CupertinoTextField)).controller!.text, 'Why two a day?');
  });

  testWidgets('begun without a connection: it says so, waits in the list, and is sent on a tap', (t) async {
    final s = Stage();
    await s.show(t);
    await toLearn(t);
    s.school.up = false;
    await t.enterText(find.byType(CupertinoTextField), 'How do tides work?');
    await t.tap(find.text('Start'));
    await t.pumpAndSettle();
    await flow(t);
    expect(find.text('No connection just now.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await leave(t);
    expect(find.textContaining('NOT\u00A0SENT'), findsOneWidget);
    await t.tap(find.text('How do tides work?').last); // the first is the field's own example
    await t.pumpAndSettle();
    s.school.up = true;
    await t.tap(find.text('Try again'));
    await flow(t);
    await t.pumpAndSettle();
    expect(s.school.moves.single['topic'], 'How do tides work?');
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Write to the teacher'), findsOneWidget);
  });

  testWidgets('the list: each lesson with its day and where it stands; a tap opens it at its end', (t) async {
    final s = Stage();
    s.school.lessons.addAll([
      {
        'id': 'l2',
        'title': 'A made-up article on cooling',
        'piece': 'powerful',
        'piece_title': 'A made-up article on cooling',
        'made': '2027-01-02T08:00:00Z',
        'at': '2027-01-02T09:30:00Z',
        'state': 'card',
        'items': [
          {'n': 0, 'kind': 'teacher', 'blocks': [p('Before we start.')]},
          {...forceLaw, 'n': 1},
        ],
      },
      {
        'id': 'l1',
        'title': 'How do tides work?',
        'piece': null,
        'piece_title': null,
        'made': '2027-01-01T08:00:00Z',
        'at': '2027-01-01T09:30:00Z',
        'state': 'reader',
        'items': [
          {'n': 0, 'kind': 'reader', 'text': 'How do tides work?'},
          {'n': 1, 'kind': 'teacher', 'blocks': [p('A made-up first step.')]},
        ],
      },
    ]);
    await s.show(t);
    await toLearn(t);
    expect(find.textContaining('A\u00A0QUESTION\u00A0WAITS'), findsOneWidget);
    expect(find.textContaining('FROM\u00A0AN\u00A0ARTICLE'), findsOneWidget);
    await picture(t, 'learn-list');
    await t.tap(find.text('A made-up article on cooling'));
    await t.pumpAndSettle();
    expect(find.text('FROM AN ARTICLE'), findsOneWidget);
    expect(find.text('QUIZ'), findsOneWidget);
    await leave(t);
    expect(find.byType(LearnScreen), findsOneWidget);
  });

  testWidgets('"Learn this" at the end of an article begins a lesson about it, once', (t) async {
    final s = Stage();
    await s.show(t);
    await open(t, 'Making Startups Powerful');
    await toEnd(t);
    expect(find.textContaining('Learn this'), findsOneWidget);
    await t.tap(find.textContaining('Learn this'));
    await t.pumpAndSettle();
    await flow(t);
    await t.pumpAndSettle();
    expect(find.byType(LessonScreen), findsOneWidget);
    expect(s.school.moves.single, containsPair('piece', 'powerful'));
    expect(s.school.moves.single['topic'], '');
    expect(find.text('FROM AN ARTICLE'), findsOneWidget);
    await leave(t);
    // the same words lead to the lesson that is there
    await t.tap(find.textContaining('Learn this'));
    await t.pumpAndSettle();
    await flow(t);
    expect(find.byType(LessonScreen), findsOneWidget);
    expect(s.school.moves, hasLength(1));
    expect(s.library.learning.lessons.single.turn, Turn.reader);
  });

  testWidgets('a lesson, large text on a narrow phone', (t) async {
    final s = Stage();
    s.school.script = [
      {'item': opening},
      {'item': forceLaw},
    ];
    await s.show(t, size: const Size(320, 700), text: 1.35);
    await begin(t, 'How do tides work?');
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await picture(t, 'lesson-quiz-320-large');
  });

  testWidgets('a lesson is saved as Markdown: the server\'s file, under the lesson\'s name, into the phone\'s sheet', (t) async {
    final s = Stage();
    s.school.script = [
      {'item': opening},
      {'item': forceLaw},
    ];
    await s.show(t);
    await begin(t, 'How do tides work?');
    final phone = s.library.phone as TestPhone;
    await t.tap(find.text('SAVE AS MARKDOWN'));
    await flow(t);
    expect(phone.handed, hasLength(1));
    expect(phone.handed.single.name, 'How do tides work.md');
    expect(phone.handed.single.text, startsWith('# How do tides work?\n\n'));
    expect(phone.handed.single.text, contains('> **You:** How do tides work?'));
    // no connection: nothing is given, and the word says so until it works
    s.school.up = false;
    await t.tap(find.text('SAVE AS MARKDOWN'));
    await flow(t);
    expect(phone.handed, hasLength(1));
    expect(find.text('NOT SAVED. TRY AGAIN'), findsOneWidget);
    s.school.up = true;
    await t.tap(find.text('NOT SAVED. TRY AGAIN'));
    await flow(t);
    expect(phone.handed, hasLength(2));
    expect(find.text('SAVE AS MARKDOWN'), findsOneWidget);
    expect(s.disk.names('out'), ['How do tides work.md'], reason: 'one file, not one for every time');
    expect(t.takeException(), isNull);
  });

  testWidgets('a lesson the server does not have yet cannot be saved', (t) async {
    final s = Stage();
    await s.show(t);
    s.school.up = false;
    await begin(t, 'How do tides work?');
    expect(find.byType(LessonScreen), findsOneWidget);
    expect(find.text('SAVE AS MARKDOWN'), findsNothing);
  });
}
