// Questions about an article, against a server whose lines the test sends one
// by one. Time is the test's own: pump moves it on.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:papilio/data/answer.dart';
import 'package:papilio/data/asking.dart';
import 'package:papilio/data/blocks.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';

import 'data_test.dart' show piece;
import 'stage.dart' show Box, StagePhone, paired;

const s1 = Duration(seconds: 1);

Json p(String text) => {'b': 'p', 't': [{'t': text}]};
List<Json> said(String text, {String part = 'article', List<Json> passages = const []}) => [
      {'part': part, 'blocks': [p(text)], 'passages': passages},
    ];

/// Takes questions; the test writes the answers.
class Asks {
  bool up = true;
  (int, Json)? refuse;
  final List<Json> asked = [];
  final List<StreamController<List<int>>> streams = [];
  final Map<String, List<Json>> kept = {};
  String date = '2026-12-28';
  List<String> items = ['a', 'b'], loved = [];

  void say(Json line, [int? stream]) => streams[stream ?? streams.length - 1].add(utf8.encode('${jsonEncode(line)}\n'));
  void text(String bit) => say({'text': bit});
  void lose() => streams.last
    ..addError(const SocketException('gone'))
    ..close();

  late final client = MockClient.streaming((r, body) async {
    if (!up) throw const SocketException('no connection');
    final path = r.url.path, sent = await body.bytesToString();
    http.StreamedResponse json(Json j, [int status = 200]) =>
        http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(j))), status, headers: {'content-type': 'application/json; charset=utf-8'});
    if (path == '/v1/morning') return json({'date': date, 'today': date, 'ready': true, 'items': [for (final i in items) piece(i)], 'spares': []});
    if (path == '/v1/garden') return json({'flowers': [for (final i in loved) piece(i, vote: 'love')], 'learned': []});
    if (path == '/v1/ask') {
      if (refuse case (final int status, final Json error)) return json({'error': error}, status);
      asked.add(jsonDecode(sent) as Json);
      final c = StreamController<List<int>>();
      streams.add(c);
      return http.StreamedResponse(c.stream, 200);
    }
    if (path == '/v1/events' || path == '/v1/history') {
      final j = jsonDecode(sent) as Json;
      return json({
        'accepted': [for (final x in [...?j['events'] as List?, ...?j['visits'] as List?]) (x as Json)['id'], for (final x in j['seen'] as List? ?? []) '${(x as Json)['morning']}/${x['piece']}'],
        'rejected': [],
      });
    }
    if (path.endsWith('/asks')) return json({'asks': kept[r.url.pathSegments[2]] ?? []});
    return json({...piece(r.url.pathSegments.last), 'body': [p('Text.')], 'images': []});
  });
}

void main() {
  late Directory dir;
  late Asks s;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('papilio');
    s = Asks();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  // closed inside the test, or its timers would still wait at the end
  final open = <Library>[];
  void asking(String what, Future<void> Function(WidgetTester t) test) => testWidgets(what, (t) async {
        await test(t);
        for (final l in open) {
          l.dispose();
        }
        open.clear();
      });

  /// Time goes by, and what it set off is done.
  Future<void> pass(WidgetTester t, Duration d) async {
    // the end of a stream is told outside the test's own clock
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump(d);
    await t.pump();
  }

  Future<Library> library(WidgetTester t) async {
    final l = Library(disk: Disk(dir), keys: Box(paired), client: s.client, phone: StagePhone(t));
    open.add(l);
    unawaited(l.start());
    await pass(t, s1);
    return l;
  }

  String words(Question q) => q.parts.map((p) => '${p.basis.name}: ${p.blocks.map(wordsOf).join(' / ')}').join(' | ');

  asking('the answer comes bit by bit', (t) async {
    final l = await library(t), c = l.conversation('a');
    expect(c.questions, isEmpty);
    var told = 0;
    c.addListener(() => told++);
    final q = c.ask(' Why heavier?  ', passage: 'marked words')!;
    expect([c.questions.single.question, q.state], ['Why heavier?', Asked.waiting], reason: 'his question stands at once');
    await t.pump();
    expect(s.asked.single, {'id': q.id, 'question': 'Why heavier?', 'passage': 'marked words', 'at': '2026-12-25T06:00:01+03:00', 'piece': 'a'});
    told = 0;
    await pass(t, s1 * 5);
    expect([q.state, told], [Asked.waiting, 0], reason: 'nothing moves while he waits');
    s.say({'part': 'article'});
    await t.pump();
    expect(q.state, Asked.waiting, reason: 'still not a word');
    final seen = <String>[];
    for (final bit in ['Because ', 'they', ' eat more.', '\n\nAnd', ' sleep.']) {
      s.text(bit);
      await t.pump();
      expect(q.state, Asked.answering);
      seen.add(words(q));
    }
    expect(seen, [
      'article: Because',
      'article: Because they',
      'article: Because they eat more.',
      'article: Because they eat more. / And',
      'article: Because they eat more. / And sleep.',
    ]);
    s.say({'passages': [{'block': 0, 'text': 'Text.'}]});
    s.say({'part': 'general'});
    s.text('Elephants too.');
    await t.pump();
    expect(words(q), 'article: Because they eat more. / And sleep. | general: Elephants too.');
    expect(q.parts.first.passages.single.text, 'Text.');
    s.say({'done': true, 'answer': said('Because they eat more. Finally.')});
    await t.pump();
    expect([q.state, words(q)], [Asked.answered, 'article: Because they eat more. Finally.']);

    final again = (await library(t)).conversation('a').questions.single;
    expect([again.state, words(again), again.passage], [Asked.answered, words(q), 'marked words'], reason: 'from the disk, at once');
  });

  asking('a break in the middle: the same id again, and nothing on the screen doubles or goes back', (t) async {
    final c = (await library(t)).conversation('a'), q = c.ask('Why?')!;
    await t.pump();
    s.say({'part': 'article'});
    s.text('One two three');
    await t.pump();
    final seen = <String>{};
    c.addListener(() => seen.add(words(q)));
    s.lose();
    await t.pump();
    expect([q.state, words(q)], [Asked.answering, 'article: One two three']);
    await pass(t, s1);
    expect(s.asked.map((a) => a['id']), [q.id, q.id]);
    s.say({'part': 'article'});
    for (final bit in ['One', ' two', ' three', ' four']) {
      s.text(bit);
      await t.pump();
    }
    s.say({'done': true, 'answer': said('One two three four')});
    await t.pump();
    expect(seen, {'article: One two three', 'article: One two three four'});
    expect(c.questions, hasLength(1));
  });

  asking('it ends without a word of its end, or falls silent: that is a break too', (t) async {
    final c = (await library(t)).conversation('a'), q = c.ask('Why?')!;
    await t.pump();
    unawaited(s.streams.last.close());
    await t.pump();
    await pass(t, s1);
    expect(s.asked, hasLength(2));
    await pass(t, s1 * 91);
    await pass(t, s1 * 2);
    expect(s.asked, hasLength(3));
    for (var i = 0; i < 3; i++) {
      s.lose();
      await t.pump();
      await pass(t, s1 * 8);
    }
    expect(q.state, Asked.broken, reason: 'in the end it is left to him');
    final n = s.asked.length;
    await pass(t, s1 * 100);
    expect(s.asked, hasLength(n));
    c.send(q.id);
    await t.pump();
    expect(q.state, Asked.waiting);
    s.say({'done': true, 'answer': said('Kept.')});
    await t.pump();
    expect([q.state, words(q)], [Asked.answered, 'article: Kept.']);
    expect(s.asked.map((a) => a['id']).toSet(), {q.id});
  });

  asking('it breaks off with an error: what came is not kept, and he can ask again', (t) async {
    var l = await library(t);
    var q = l.conversation('a').ask('Why?')!;
    await t.pump();
    s.text('Half an');
    s.say({'error': {'code': 'no_model', 'message': 'No answer just now. Try again.'}});
    await t.pump();
    expect([q.state, q.code, q.message, q.parts], [Asked.broken, 'no_model', 'No answer just now. Try again.', isEmpty]);
    await pass(t, s1 * 60);
    l = await library(t);
    await l.conversation('a').refresh();
    await pass(t, s1);
    q = l.conversation('a').questions.single;
    expect([q.state, s.asked.length], [Asked.broken, 1], reason: 'not by itself');
    l.conversation('a').send(q.id);
    await t.pump();
    expect(s.asked.last['id'], q.id);
  });

  asking('plain errors: the question stays, unsent, with the server\'s own words', (t) async {
    final c = (await library(t)).conversation('a');
    for (final (status, code) in [(400, 'bad_request'), (404, 'not_found'), (410, 'gone'), (429, 'enough'), (503, 'no_model')]) {
      s.refuse = (status, {'code': code, 'message': 'Words of the server, $code.  As they are'});
      final q = c.ask('About $code')!;
      await t.pump();
      expect([q.state, q.code, q.message], [Asked.unsent, code, 'Words of the server, $code.  As they are']);
    }
    s.refuse = null;
    await pass(t, s1 * 120);
    await c.refresh();
    await pass(t, s1);
    expect(s.asked, isEmpty, reason: 'none goes by itself');
    final q = c.questions[3];
    c.send(q.id);
    expect([q.state, q.message], [Asked.waiting, null]);
    await t.pump();
    expect(s.asked.single['id'], q.id);
  });

  asking('offline: kept, not sent by itself, sent when he says so', (t) async {
    var l = await library(t);
    s.up = false;
    var q = l.conversation('a').ask('Later?')!;
    await t.pump();
    expect([q.state, q.message], [Asked.unsent, null]);
    s.up = true;
    await pass(t, s1 * 120);
    l = await library(t);
    final c = l.conversation('a');
    q = c.questions.single;
    expect([q.state, q.question], [Asked.unsent, 'Later?']);
    expect(await c.refresh(), isTrue);
    unawaited(l.refresh());
    await pass(t, s1);
    expect(s.asked, isEmpty);
    c
      ..send(q.id)
      ..send(q.id); // the second tap of two
    await t.pump();
    s.say({'done': true, 'answer': said('Now.')});
    await t.pump();
    expect([q.state, s.asked.length], [Asked.answered, 1]);
    c.send(q.id);
    await t.pump();
    expect(s.asked, hasLength(1));
  });

  asking('the app ends while the answer comes: the next opening has it, or goes on', (t) async {
    var l = await library(t);
    final done = l.conversation('a').ask('First?')!, running = l.conversation('a').ask('Second?')!;
    await pass(t, s1);
    l = await library(t);
    final c = l.conversation('a');
    expect(c.questions.map((q) => q.state), [Asked.broken, Asked.broken]);
    s.kept['a'] = [{'id': done.id, 'at': '2026-12-25T03:00:01Z', 'question': 'First?', 'passage': null, 'answer': said('One.')}];
    s.asked.clear();
    await c.refresh();
    await t.pump();
    expect(c.questions.map((q) => [q.id, q.state]), [[done.id, Asked.answered], [running.id, Asked.waiting]]);
    expect(s.asked.single['id'], running.id);
  });

  asking('back from the background: followed again at once, the dead connection forgotten', (t) async {
    final l = await library(t), q = l.conversation('a').ask('Why?')!;
    await t.pump();
    s.text('One');
    await t.pump();
    l.toBackground();
    await pass(t, s1 * 30);
    l.toFront();
    await t.pump();
    expect(s.asked, hasLength(2));
    s.say({'text': 'wrong'}, 0);
    s.text('One two');
    await t.pump();
    expect(words(q), 'article: One two');
  });

  asking("the server's conversation is laid over the phone's, by time, each question once", (t) async {
    final c = (await library(t)).conversation('a'), mine = c.ask('Mine?')!;
    await t.pump();
    s.say({'done': true, 'answer': said('M.')});
    await t.pump();
    Json kept(String id, String at) => {'id': id, 'at': at, 'question': 'Q $id', 'passage': null, 'answer': said('A $id')};
    s.kept['a'] = [kept('earlier-1', '2026-12-24T10:00:00Z'), {...kept(mine.id, '2026-12-25T03:00:01Z'), 'question': 'Mine?'}, kept('later-01', '2026-12-25T04:00:00Z')];
    await c.refresh();
    await c.refresh();
    expect(c.questions.map((q) => q.id), ['earlier-1', mine.id, 'later-01']);
    expect(c.questions.every((q) => q.state == Asked.answered), isTrue);
  });

  asking('two articles are two conversations; they go with their article, loved ones stay', (t) async {
    final l = await library(t);
    l.conversation('a').ask('About a?');
    l.conversation('b').ask('About b?');
    await t.pump();
    s
      ..say({'done': true, 'answer': said('A.')}, 0)
      ..say({'done': true, 'answer': said('B.')}, 1);
    await t.pump();
    expect(l.conversation('a').questions.single.question, 'About a?');
    expect(l.conversation('b').questions.single.question, 'About b?');
    expect(words(l.conversation('b').questions.single), 'article: B.');
    s
      ..date = '2026-12-29'
      ..items = ['c']
      ..loved = ['b'];
    unawaited(l.refresh());
    await pass(t, s1);
    expect([l.has('a'), l.has('b')], [false, true]);
    expect([l.disk.has(Conversation.fileOf('a')), l.disk.has(Conversation.fileOf('b'))], [false, true]);
  });

  asking('nothing to ask, too much to ask, a very long passage', (t) async {
    final c = (await library(t)).conversation('a');
    expect(c.ask('  \n '), isNull);
    expect(c.ask('x' * 2001), isNull);
    final q = c.ask('x' * 2000, passage: '𝛼' * 7000)!;
    expect(q.passage!.runes.length, 6000);
    await t.pump();
    expect(s.asked, hasLength(1));
  });

  asking('a refused key: back to pairing, the question is kept', (t) async {
    final l = await library(t);
    s.refuse = (401, {'code': 'no_key'});
    final q = l.conversation('a').ask('Why?')!;
    await t.pump();
    expect([l.door, q.state], [Door.closed, Asked.unsent]);
  });

  group('the text while it comes', () {
    String show(List<Block> b) => b
        .map((b) => switch (b) {
              Paragraph(:final text) => text.map((r) => r.tex == null ? r.text : '<${r.tex}>').join(),
              Formula(:final tex) => '[$tex]',
              _ => '?',
            })
        .join(' / ');

    /// Every state on the way, letter by letter.
    List<String> steps(String all) => [for (var i = 1; i <= all.length; i++) show(partText(all.substring(0, i), comes: true))];

    test('a formula is not seen before it is whole, and nothing on the screen changes after', () {
      for (final all in [
        r'The mass $m_1^{0.75}$ grows, and $\frac{a}{b}$ too.',
        r'So it is: $$E = mc^2$$ as he says.',
        'First \$x\$.\n\nSecond \\(y\\) and \\[z\\] end.',
        r'With **bold** and `code` and $2 \times 3$.',
      ]) {
        final whole = show(partText(all, comes: false));
        var last = '';
        for (final now in steps(all)) {
          expect(now, isNot(matches(RegExp(r'[$\\*`](?![^<\[]*[>\]])'))), reason: 'no source: $now');
          expect(now, startsWith(last), reason: 'only grows');
          expect(whole, startsWith(now.trimRight()));
          last = now.trimRight();
        }
      }
      expect(show(partText(r'So $$E = mc^2$$ as.', comes: false)), 'So  / [E = mc^2] / as.');
    });

    test('money is not a formula', () {
      const all = r'It cost $5 million, then $6 to $7 more.';
      expect(show(partText(all, comes: false)), all);
      expect(steps(all).last, all);
      expect(show(partText(r'It cost $5 million, th', comes: true)), r'It cost $5 million, th');
      expect(show(partText(r'from $5-$', comes: true)), 'from');
      expect(show(partText(r'from $5-$6', comes: false)), r'from $5-$6');
    });

    test('a sign that is never closed is words in the end', () {
      expect(show(partText(r'Open $x and', comes: true)), 'Open');
      expect(show(partText(r'Open $x and', comes: false)), r'Open $x and');
    });
  });

  test('an answer with formulas, and passages in the body, in an appendix and in the abstract', () {
    final answer = AnswerPart.read([
      {
        'part': 'article',
        'blocks': [
          {'b': 'p', 't': [{'t': 'As '}, {'tex': r'm^{0.75}', 'alt': 'm^0.75'}]},
          {'b': 'math', 'tex': 'E=mc^2', 'alt': 'E=mc²'},
        ],
        'passages': [
          {'block': -1, 'text': 'heavier animals'},
          {'block': 2, 'text': 'they eat “more”'},
          {'block': 3, 'inner': 2, 'text': 'inside the appendix'},
          {'block': 1, 'text': 'they eat more'},
          {'block': 2, 'text': 'nowhere to be found'},
        ],
      },
      {'part': 'silent', 'blocks': [p('Not said.')], 'passages': []},
    ]);
    expect(answer.map((a) => a.basis), [Basis.article, Basis.silent]);
    expect((answer.first.blocks.first as Paragraph).text.last.tex, 'm^{0.75}');
    expect((answer.first.blocks.last as Formula).alt, 'E=mc²');
    final text = FullPiece({
      ...piece('a'),
      'abstract': 'About heavier animals.',
      'body': [
        p('Nothing.'),
        {'b': 'hologram'},
        p('And they eat "more" of it.'),
        {'b': 'fold', 't': [{'t': 'Appendix'}], 'blocks': [{'b': 'hologram'}, p('No.'), p('Words inside the appendix.')]},
      ],
    });
    expect(answer.first.passages.map((x) => x.placeIn(text)), [
      (block: -1, inner: null, at: -1, innerAt: null),
      (block: 2, inner: null, at: 1, innerAt: null),
      (block: 3, inner: 2, at: 2, innerAt: 1),
      (block: 2, inner: null, at: 1, innerAt: null), // the text has moved since
      null,
    ]);
    final pdf = FullPiece({...text.json, 'text': 'pdf'});
    expect(answer.first.passages.first.placeIn(pdf), isNull);
  });
}
