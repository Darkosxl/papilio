// Lessons on the phone: the list, a lesson's items, every move, and what is
// kept when the connection goes.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/learn.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';

import 'school.dart';
import 'stage.dart' show Box, Stage, TestPhone, paired;

Json quiz(String question, {bool multi = false}) => {
      'kind': 'quiz',
      'question': question,
      'details': [p('Pick one.')],
      'options': [
        {'value': 'a', 'label': 'The sun', 'description': 'It is far larger.'},
        {
          'value': 'b',
          'label': [
            {'t': 'The moon'},
          ],
          'description': [
            {'t': 'It is far nearer.'},
          ],
        },
      ],
      'multi': multi,
      'answer': null,
    };

Json teacher(String text) => {
      'kind': 'teacher',
      'blocks': [p(text)],
    };

void main() {
  late Directory dir;
  late Stage s;
  late School school;
  late Library l;
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 40));
  Library library() => Library(disk: Disk(dir), keys: Box(paired), client: s.client, phone: TestPhone());
  List<String> kinds(Teaching t) => [for (final i in t.items) i.runtimeType.toString()];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('papilio');
    s = Stage();
    school = s.school;
    l = library();
    await l.start();
    await settle();
  });
  tearDown(() {
    l.dispose();
    dir.deleteSync(recursive: true);
  });

  test('the list: what the server has, kept for a day without a connection', () async {
    expect(l.learning.known, isFalse);
    expect(l.learning.lessons, isEmpty);
    final t = l.learning.start('How do tides work?')!;
    await settle();
    expect(await l.learning.refresh(), isTrue);
    expect(l.learning.known, isTrue);
    expect([for (final x in l.learning.lessons) x.title], ['How do tides work?']);
    expect(l.learning.lessons.single.turn, Turn.reader);
    expect(t.items.length, 2);
    // the next start, offline: the list and the lesson are on the phone
    l.dispose();
    school.up = false;
    l = library();
    await l.start();
    await settle();
    expect([for (final x in l.learning.lessons) x.title], ['How do tides work?']);
    final again = l.learning.lesson(t.id);
    expect(kinds(again), ['Said', 'Taught']);
    expect(await l.learning.refresh(), isFalse);
  });

  test('when no lesson can go on, the server says so in its own words', () async {
    school
      ..ready = false
      ..note = 'Lessons are not switched on yet.';
    await l.learning.refresh();
    expect(l.learning.ready, isFalse);
    expect(l.learning.note, 'Lessons are not switched on yet.');
    school
      ..ready = true
      ..note = null;
    await l.learning.refresh();
    expect(l.learning.ready, isTrue);
    expect(l.learning.note, isNull);
  });

  test('a lesson begins: it is in the list at once, the topic goes out, and what is written comes bit by bit', () async {
    final first = Completer<void>(), second = Completer<void>();
    school.script = [
      {'doing': 'Looking the field up'},
      first,
      {'text': 'Tides are '},
      {'text': 'two bulges.'},
      second,
      {'item': teacher('Tides are two bulges.')},
      {'item': quiz('What pulls harder on the sea?')},
    ];
    final t = l.learning.start('  How do tides work? ')!;
    expect(l.learning.lessons.single.title, 'How do tides work?');
    expect(t.turn, Turn.teacher);
    await settle();
    expect(school.moves.single, {'path': '/v1/learn', 'id': t.id, 'topic': 'How do tides work?', 'piece': null});
    expect(t.doing, 'Looking the field up');
    expect(t.coming, '');
    expect(kinds(t), isEmpty);
    expect(t.wrote, 'How do tides work?', reason: 'his own words stand there before the server gives them back');
    first.complete();
    await settle();
    expect(t.coming, 'Tides are two bulges.');
    expect(t.doing, isNull);
    expect(t.turn, Turn.teacher);
    second.complete();
    await settle();
    expect(t.coming, '', reason: 'the finished item took the place of the running words');
    expect(t.wrote, isNull);
    expect(kinds(t), ['Said', 'Taught', 'Card']);
    expect(t.turn, Turn.card);
    expect(l.learning.lessons.single.turn, Turn.card);
    final card = t.items.last as Card;
    expect(card.quiz, isTrue);
    expect(card.answer, isNull);
    expect([for (final o in card.options) o.value], ['a', 'b']);
    expect(card.options.last.label.single.text, 'The moon');
    expect(card.options.first.description.single.text, 'It is far larger.');
  });

  test('a quiz is answered: the card shows what was right, and the teacher goes on', () async {
    school.script = [
      {'item': quiz('What pulls harder on the sea?')},
    ];
    final t = l.learning.start('Tides')!;
    await settle();
    school
      ..key['What pulls harder on the sea?'] = (correct: ['b'], explanation: 'Nearness counts more than size here.')
      ..script = [
        {'item': teacher('Right. Now the second bulge.')},
      ];
    final held = Completer<void>();
    school.script.insert(0, held);
    expect(await t.answer(['a'], note: ' I guessed '), isTrue);
    await settle();
    expect(t.picking, isNull, reason: 'the card came back answered before the teacher wrote on');
    held.complete();
    await settle();
    expect(school.moves.last, {'path': '/v1/learn/${t.id}', 'after': 2, 'picked': ['a'], 'note': 'I guessed'});
    expect(kinds(t), ['Said', 'Card', 'Taught']);
    final a = (t.items[1] as Card).answer!;
    expect(a.picked, ['a']);
    expect(a.note, 'I guessed');
    expect(a.right, isFalse);
    expect(a.correct, ['b']);
    expect(a.explanation, hasLength(1));
    expect(t.turn, Turn.reader);
  });

  test('nothing picked in a quiz is sent as it is: he does not know', () async {
    school.script = [
      {'item': quiz('What pulls harder on the sea?')},
    ];
    final t = l.learning.start('Tides')!;
    await settle();
    expect(await t.answer(const []), isTrue);
    await settle();
    expect(school.moves.last, {'path': '/v1/learn/${t.id}', 'after': 2, 'picked': <String>[], 'note': null});
    expect((t.items[1] as Card).answer!.picked, isEmpty);
  });

  test('he writes when it is his turn; nothing empty or too long goes out', () async {
    final t = l.learning.start('Tides')!;
    await settle();
    expect(await t.write('   '), isFalse);
    expect(await t.write('x' * 4001), isFalse);
    expect(school.moves, hasLength(1));
    expect(await t.write(' Why two a day? '), isTrue);
    await settle();
    expect(school.moves.last, {'path': '/v1/learn/${t.id}', 'after': 2, 'text': 'Why two a day?'});
    expect(kinds(t), ['Said', 'Taught', 'Said', 'Taught']);
    expect((t.items[2] as Said).text, 'Why two a day?');
  });

  test('begun without a connection: it waits here, also over a restart, and is sent once', () async {
    school.up = false;
    final t = l.learning.start('Tides', piece: null)!;
    await settle();
    expect(t.turn, Turn.unsent);
    expect(t.code, 'lost');
    expect(l.learning.lessons.single.turn, Turn.unsent);
    l.dispose();
    l = library();
    await l.start();
    await settle();
    final kept = l.learning.lesson(t.id);
    expect(l.learning.lessons.single.id, t.id);
    expect(kept.turn, Turn.unsent);
    expect(kept.topic, 'Tides');
    school.up = true;
    expect(await kept.goOn(), isTrue);
    await settle();
    expect(school.moves.single['id'], t.id);
    expect(kept.turn, Turn.reader);
    expect(kinds(kept), ['Said', 'Taught']);
    await l.learning.refresh();
    expect(l.learning.lessons, hasLength(1));
  });

  test('the server refuses a move: its words are kept to be shown, and nothing is lost', () async {
    final t = l.learning.start('Tides')!;
    await settle();
    school.refuse = (429, {'code': 'enough', 'message': 'That is enough for today.'});
    expect(await t.write('Why two a day?'), isFalse);
    expect(t.said, 'That is enough for today.');
    expect(t.code, 'enough');
    expect(t.turn, Turn.reader);
    expect(kinds(t), ['Said', 'Taught']);
    school.refuse = null;
    expect(await t.write('Why two a day?'), isTrue);
    expect(t.said, isNull);
  });

  test('the lesson moved on elsewhere: the move is not taken and the lesson is read again', () async {
    final t = l.learning.start('Tides')!;
    await settle();
    school.items(t.id).add({'n': 2, 'kind': 'reader', 'text': 'Written in the browser.'});
    expect(await t.write('Why two a day?'), isFalse);
    expect(t.code, 'moved');
    expect(kinds(t), ['Said', 'Taught', 'Said']);
    expect((t.items.last as Said).text, 'Written in the browser.');
    expect(await t.write('Why two a day?'), isTrue);
  });

  test('the connection dies in a move: the phone follows it from its beginning, and nothing stands twice', () async {
    final gate = Completer<void>();
    school
      ..cut = 1
      ..script = [
        {'text': 'Tides '},
        gate,
        {'text': 'are two bulges.'},
        {'item': teacher('Tides are two bulges.')},
        {'item': quiz('What pulls harder on the sea?')},
      ];
    final t = l.learning.start('Tides')!;
    await settle();
    expect(t.turn, Turn.teacher);
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 1300));
    expect(kinds(t), ['Said', 'Taught', 'Card']);
    expect(t.turn, Turn.card);
    expect(t.coming, '');
    expect(t.code, isNull);
  });

  test('it broke off: the words say why, what was finished stays, and it can go on', () async {
    school.script = [
      {'item': teacher('The first step.')},
      {
        'error': {'code': 'no_model', 'message': 'The teacher is not reachable now.'},
      },
    ];
    final t = l.learning.start('Tides')!;
    await settle();
    expect(t.turn, Turn.stopped);
    expect(t.said, 'The teacher is not reachable now.');
    expect(kinds(t), ['Said', 'Taught']);
    school.script = [
      {'item': teacher('The second step.')},
    ];
    expect(await t.goOn(), isTrue);
    await settle();
    expect(school.moves.last, {'path': '/v1/learn/${t.id}', 'after': 2, 'again': true});
    expect(t.turn, Turn.reader);
    expect(t.said, isNull);
    expect(kinds(t), ['Said', 'Taught', 'Taught']);
  });

  test('written on another device right now: opening the lesson here follows it to its end', () async {
    final t = l.learning.start('Tides')!;
    await settle();
    final gate = Completer<void>();
    school.script = [
      {'text': 'The second '},
      gate,
      {'item': teacher('The second step.')},
    ];
    // the other device
    final dir2 = Directory.systemTemp.createTempSync('papilio');
    final other = Library(disk: Disk(dir2), keys: Box(paired), client: s.client, phone: TestPhone());
    addTearDown(() {
      other.dispose();
      dir2.deleteSync(recursive: true);
    });
    await other.start();
    final there = other.learning.lesson(t.id);
    await there.load();
    expect(await there.write('Go on.'), isTrue);
    // and this one
    expect(await t.load(), isTrue);
    await settle();
    expect(t.turn, Turn.teacher);
    expect(t.coming, 'The second ');
    expect(kinds(t), ['Said', 'Taught', 'Said']);
    gate.complete();
    await settle();
    expect(t.turn, Turn.reader);
    expect(kinds(t), ['Said', 'Taught', 'Said', 'Taught']);
    expect(kinds(there), ['Said', 'Taught', 'Said', 'Taught']);
  });

  test('a lesson about an article names it; pictures, sources and unknown kinds', () async {
    school.script = [
      {
        'item': {
          'kind': 'checked',
          'question': 'How far is the moon?',
          'sources': [
            {'title': 'A made-up almanac', 'url': 'https://almanac.example/moon'},
          ],
        },
      },
      {
        'item': {
          'kind': 'picture',
          'image': {'src': '/v1/learn/media/one.png', 'w': 800, 'h': 500, 'alt': 'Two bulges'},
        },
      },
      {
        'item': {'kind': 'of a later app', 'text': 'x'},
      },
      {
        'item': {
          'kind': 'teacher',
          'blocks': [
            {
              'b': 'fig',
              'images': [
                {'src': '/v1/learn/media/map.png', 'w': 600, 'h': 400},
              ],
            },
          ],
        },
      },
    ];
    final t = l.learning.start('', piece: 'essay-1', pieceTitle: 'A made-up article')!;
    await settle();
    expect(school.moves.single, {'path': '/v1/learn', 'id': t.id, 'topic': '', 'piece': 'essay-1'});
    expect(kinds(t), ['Checked', 'Shown', 'Taught']);
    expect((t.items[0] as Checked).sources.single, (title: 'A made-up almanac', url: 'https://almanac.example/moon'));
    expect((t.items[1] as Shown).picture.alt, 'Two bulges');
    expect(l.learning.about('essay-1')!.id, t.id);
    expect(l.learning.about('essay-2'), isNull);
    expect(l.learning.pictures, {'/v1/learn/media/one.png', '/v1/learn/media/map.png'});
    expect(l.learning.start('', piece: null), isNull, reason: 'nothing to begin with');
  });

  test('a lesson that is gone from the server leaves the phone', () async {
    final t = l.learning.start('Tides')!;
    await settle();
    expect(File('${dir.path}/${Teaching.fileOf(t.id)}').existsSync(), isTrue);
    school.lessons.clear();
    l.dispose();
    l = library();
    await l.start();
    await l.learning.refresh();
    expect(l.learning.lessons, isEmpty);
    expect(File('${dir.path}/${Teaching.fileOf(t.id)}').existsSync(), isFalse);
  });

  test('a title as the name of a file', () {
    expect(fileName('How do tides work?'), 'How do tides work');
    expect(fileName('  TCP/IP: what "slow start" is  '), 'TCP IP what slow start is');
    expect(fileName('Gelgit nasıl oluşur?'), 'Gelgit nasıl oluşur');
    expect(fileName('...'), 'lesson');
    expect(fileName(''), 'lesson');
    expect(fileName('a' * 200).length, 60);
  });
}
