// A stand-in for the server's Learn (API.md): it keeps lessons, takes moves
// and writes what a test tells it to, line by line.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:papilio/data/models.dart';

/// One move while it is written: the lines so far, and whether it is over.
class _Move {
  final List<Json> sent = [];
  bool over = false;
  Completer<void> more = Completer();

  void add(Json line) {
    sent.add(line);
    final had = more;
    more = Completer();
    had.complete();
  }

  /// From the beginning of the move to its end.
  Stream<Json> lines({int? cut}) async* {
    for (var i = 0;;) {
      while (i < sent.length) {
        if (i == cut) throw const SocketException('the connection went');
        yield sent[i++];
      }
      if (over) return;
      await more.future;
    }
  }
}

Json p(String text) => {
      'b': 'p',
      't': [
        {'t': text},
      ],
    };

class School {
  bool up = true, ready = true;
  String? note;

  /// Newest first, each with its items.
  final List<Json> lessons = [];

  /// Every move that reached the server, with its path.
  final List<Json> moves = [];

  /// What the teacher does on the next moves: lines (`text`, `doing`, `item`)
  /// and gates. At a gate it waits until the test opens it. An item gets its
  /// `n` here. The end of the move is written by the server itself.
  List<Object> script = [
    {
      'item': {
        'kind': 'teacher',
        'blocks': [p('A made-up answer of the teacher.')],
      },
    },
  ];

  /// With this the server takes no move: its status and its own words.
  (int, Json)? refuse;

  /// The connection of the next move dies after so many lines; the server
  /// writes on.
  int? cut;

  /// The right choices of a quiz and what it says after the answer, by the
  /// card's question.
  final Map<String, ({List<String> correct, String explanation})> key = {};

  /// A move in `/live` ends with the lesson in its last line, or without.
  bool liveWithLesson = false;

  final Map<String, _Move> _running = {};

  Json? lesson(String id) => lessons.where((l) => l['id'] == id).firstOrNull;
  List<Json> items(String id) => (lesson(id)!['items'] as List).cast<Json>();

  static Json _summary(Json l) => {...l}..remove('items');

  void _touch(Json l) {
    l['at'] = DateTime.utc(2027, 1, 2, 9).add(Duration(minutes: moves.length)).toIso8601String();
    lessons
      ..remove(l)
      ..insert(0, l);
  }

  /// Writes the script into the lesson. Not awaited by the call that began it.
  Future<void> _teach(Json l, _Move m) async {
    final list = l['items'] as List;
    for (final step in script) {
      if (step is Completer<void>) {
        await step.future;
        continue;
      }
      final line = {...step as Json};
      if (line['error'] != null) {
        l['state'] = 'stopped';
        m
          ..add(line)
          ..over = true;
        _running.remove(l['id']);
        return;
      }
      if (line['item'] case final Json item) {
        final done = {'n': list.length, ...item};
        list.add(done);
        line['item'] = done;
      }
      m.add(line);
    }
    final last = list.isEmpty ? null : list.last as Json;
    l['state'] = last != null && (last['kind'] == 'quiz' || last['kind'] == 'question') && last['answer'] == null ? 'card' : 'reader';
    _touch(l);
    m
      ..add({'done': true, 'lesson': jsonDecode(jsonEncode(l))})
      ..over = true;
    _running.remove(l['id']);
  }

  http.StreamedResponse _json(Object j, [int status = 200]) => http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(j))),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  http.StreamedResponse _lines(Stream<Json> lines) => http.StreamedResponse(lines.map((l) => utf8.encode('${jsonEncode(l)}\n')), 200);

  http.StreamedResponse _begin(Json l, [Json? first]) {
    final m = _running[l['id'] as String] = _Move();
    if (first != null) m.add({'item': jsonDecode(jsonEncode(first))});
    l['state'] = 'teacher';
    final dies = cut;
    cut = null;
    unawaited(_teach(l, m));
    return _lines(m.lines(cut: dies));
  }

  late final client = MockClient.streaming((r, body) async {
    if (!up) throw const SocketException('no connection');
    final path = r.url.path, parts = r.url.pathSegments;
    if (r.method == 'GET') {
      if (path == '/v1/learn') return _json({'ready': ready, 'note': note, 'lessons': lessons.map(_summary).toList()});
      final l = lesson(parts[2]);
      if (l == null) return _json({'error': {'code': 'not_found'}}, 404);
      if (parts.length == 3) return _json(l);
      if (parts.last == 'log') {
        final said = [for (final i in l['items'] as List) if ((i as Json)['kind'] == 'reader') '> **You:** ${i['text']}'];
        return http.StreamedResponse(Stream.value(utf8.encode(['# ${l['title']}', '2027-01-02', ...said].join('\n\n'))), 200, headers: {'content-type': 'text/markdown; charset=utf-8'});
      }
      final m = _running[l['id']];
      return _lines(m?.lines() ?? Stream.value({'done': true, if (liveWithLesson) 'lesson': l}));
    }
    final move = jsonDecode(await body.bytesToString()) as Json;
    if (refuse case (final int status, final Json error)) return _json({'error': error}, status);
    moves.add({'path': path, ...move});
    if (path == '/v1/learn') {
      final id = move['id'] as String, had = lesson(id);
      if (had != null) return _lines(_running[id]?.lines() ?? Stream.value({'done': true, 'lesson': had}));
      final topic = '${move['topic'] ?? ''}';
      final l = {
        'id': id,
        'title': topic.isEmpty ? 'About an article' : topic,
        'piece': move['piece'],
        'piece_title': move['piece'] == null ? null : 'A made-up article',
        'made': '2027-01-02T09:00:00Z',
        'at': '2027-01-02T09:00:00Z',
        'state': 'teacher',
        'items': <Json>[
          if (topic.isNotEmpty) {'n': 0, 'kind': 'reader', 'text': topic},
        ],
      };
      lessons.insert(0, l);
      return _begin(l);
    }
    final l = lesson(parts[2]);
    if (l == null) return _json({'error': {'code': 'not_found'}}, 404);
    final list = l['items'] as List;
    if (move['after'] != list.length || _running.containsKey(l['id'])) return _json({'error': {'code': 'moved'}}, 409);
    Json? answered;
    if (move['text'] case final String text) list.add({'n': list.length, 'kind': 'reader', 'text': text});
    if (move['picked'] case final List picked) {
      final card = list.last as Json, k = key['${card['question']}'];
      card['answer'] = {
        'picked': picked,
        'note': move['note'],
        if (card['kind'] == 'quiz') ...{
          'right': k != null && picked.toSet().containsAll(k.correct) && picked.length == k.correct.length,
          'correct': k?.correct ?? const <String>[],
          'explanation': [if (k != null) p(k.explanation)],
        },
      };
      answered = card;
    }
    return _begin(l, answered);
  });
}

/// A client that sends what is about lessons to the school and the rest on.
class Both extends http.BaseClient {
  Both(this.rest, this.school);
  final http.Client rest;
  final School school;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      (request.url.path.startsWith('/v1/learn') ? school.client : rest).send(request);
}
