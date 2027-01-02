import 'dart:async';
import 'dart:io' show File, FileSystemException;

import 'package:flutter/foundation.dart';
import 'package:papilio/data/api.dart';
import 'package:papilio/data/blocks.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/events.dart' show uuid;
import 'package:papilio/data/models.dart';

/// Whose turn it is in a lesson (API.md, Learn).
enum Turn {
  /// The teacher is writing now.
  teacher,

  /// The last item is a card that waits for an answer.
  card,

  /// The reader may write.
  reader,

  /// It broke off; it can go on.
  stopped,

  /// Begun on this phone and not taken by the server yet.
  unsent;

  static Turn of(Object? state) => switch (state) {
        'teacher' => teacher,
        'card' => card,
        'stopped' => stopped,
        'unsent' => unsent,
        _ => reader,
      };
}

/// A lesson as the list shows it.
class Lesson {
  const Lesson(this.json);
  final Json json;

  static bool fits(Object? j) => j is Json && j['id'] is String;

  String get id => json['id'] as String;
  String get title => '${json['title'] ?? ''}'.trim();

  /// The article it is about, if it is about one.
  String? get piece => json['piece'] as String?;
  String? get pieceTitle => json['piece_title'] as String?;

  /// Its last movement.
  DateTime? get at => DateTime.tryParse('${json['at']}');
  Turn get turn => Turn.of(json['state']);
}

/// One thing in a lesson. A kind this app does not know is left out.
sealed class Item {
  const Item(this.n);

  /// Its place in the lesson, counted from 0.
  final int n;

  static Item? read(Object? j) {
    if (j is! Json || j['n'] is! int) return null;
    final n = j['n'] as int;
    return switch (j['kind']) {
      'reader' => Said(n, '${j['text'] ?? ''}'),
      'teacher' => Taught(n, parseBlocks(j['blocks'])),
      'quiz' => Card._(n, j, quiz: true),
      'question' => Card._(n, j, quiz: false),
      'picture' => switch (parsePicture(j['image'])) { final Picture p => Shown(n, p), null => null },
      'checked' => Checked(n, '${j['question'] ?? ''}', [
          for (final s in j['sources'] is List ? j['sources'] as List : const [])
            if (s is Json && s['url'] is String) (title: '${s['title'] ?? s['url']}', url: s['url'] as String),
        ]),
      _ => null,
    };
  }
}

/// What the reader wrote.
class Said extends Item {
  const Said(super.n, this.text);
  final String text;
}

/// What the teacher wrote.
class Taught extends Item {
  const Taught(super.n, this.blocks);
  final List<Block> blocks;
}

/// A picture the teacher drew.
class Shown extends Item {
  const Shown(super.n, this.picture);
  final Picture picture;
}

/// What the teacher looked up, and where.
class Checked extends Item {
  const Checked(super.n, this.question, this.sources);
  final String question;
  final List<({String title, String url})> sources;
}

class Choice {
  const Choice(this.value, this.label, this.description);
  final String value;
  final Inline label, description;
}

/// His answer to a card, and for a quiz what was right.
class Reply {
  Reply._(Json j)
      : picked = [for (final p in j['picked'] is List ? j['picked'] as List : const []) '$p'],
        note = switch (j['note']) { final String s when s.trim().isNotEmpty => s, _ => null },
        right = j['right'] is bool ? j['right'] as bool : null,
        correct = [for (final p in j['correct'] is List ? j['correct'] as List : const []) '$p'],
        explanation = parseBlocks(j['explanation']);

  final List<String> picked;
  final String? note;

  /// Null for a question that has no right answer.
  final bool? right;
  final List<String> correct;
  final List<Block> explanation;
}

/// A question with choices. A quiz has a right answer; the other kind has not.
class Card extends Item {
  Card._(super.n, Json j, {required this.quiz})
      : question = switch (j['question']) {
          final List blocks => parseBlocks(blocks),
          final String words => [
              Paragraph([Run(words)]),
            ],
          _ => const [],
        },
        details = parseBlocks(j['details']),
        options = [
          for (final o in j['options'] is List ? j['options'] as List : const [])
            if (o is Json && o['value'] != null) Choice('${o['value']}', _inline(o['label']), _inline(o['description'])),
        ],
        multi = j['multi'] == true,
        answer = j['answer'] is Json ? Reply._(j['answer'] as Json) : null;

  static Inline _inline(Object? v) => v is String ? [if (v.trim().isNotEmpty) Run(v)] : parseInline(v);

  final bool quiz;
  /// What is asked, as the blocks of a text.
  final List<Block> question;
  final List<Block> details;
  final List<Choice> options;

  /// More than one choice may be picked.
  final bool multi;

  /// Null while the card is open.
  final Reply? answer;
}

/// A title as the name of a file: nothing a file system minds, and not long.
String fileName(String title) {
  final plain = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final short = String.fromCharCodes(plain.runes.take(60)).replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  return short.isEmpty ? 'lesson' : short;
}

/// One lesson and what is being written in it now. The screen reads it and
/// listens; a move goes on when the screen is left.
class Teaching extends ChangeNotifier {
  Teaching._(this.id, this._disk, this._api, this._refused, this._moved, [Json? begun]) {
    final j = begun ?? _disk.json(fileOf(id));
    if (Lesson.fits(j)) _take(j as Json, keep: begun != null);
  }

  static const longest = 4000;
  static String fileOf(String id) => 'learn/${Disk.safe(id)}.json';

  /// The waits before a lost lesson is followed again.
  static const _again = [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 4), Duration(seconds: 8)];

  final String id;
  final Disk _disk;
  final ApiClient? Function() _api;
  final void Function(ApiClient) _refused;
  final void Function(Json lesson, {bool gone}) _moved;
  bool _disposed = false;

  Json _json = const {};
  List<Item> _items = const [];

  Lesson get lesson => Lesson({..._json, 'id': id});
  List<Item> get items => _items;

  /// Whose turn it is. While this phone follows a move it is the teacher's.
  Turn get turn => _busy ? Turn.teacher : Lesson(_json).turn;

  /// What the teacher writes now, as far as it has come: Markdown, unfinished.
  String get coming => _coming;
  String _coming = '';

  /// What it does in between, in the server's words.
  String? get doing => _doing;
  String? _doing;

  /// The server's own words for why it does not go on, shown as they are.
  String? get said => _said;
  String? _said;

  /// API.md's code for it; `lost` when the connection went, `moved` when the
  /// lesson went on elsewhere and was read again.
  String? get code => _code;
  String? _code;

  /// True until the lesson was read once from the phone or the server.
  bool get empty => _json.isEmpty;

  /// What he just wrote, until the lesson's own item for it is here.
  String? get wrote => _wrote;
  String? _wrote;

  /// What he just picked on the open card, until the card comes back answered.
  ({List<String> picked, String? note})? get picking => _picking;
  ({List<String> picked, String? note})? _picking;

  bool _busy = false;
  int _call = 0;
  StreamIterator<Json>? _lines;

  /// The topic of a lesson that was begun here and not taken yet.
  String? get topic => _json['topic'] as String?;

  /// Sends the beginning of a lesson made on this phone. The same id starts
  /// nothing twice. True once the server has taken it.
  Future<bool> begin() => _move('/v1/learn', {'id': id, 'topic': topic ?? '', 'piece': _json['piece']});

  /// What he writes when it is his turn.
  Future<bool> write(String text) {
    final words = text.trim();
    if (words.isEmpty || words.runes.length > longest) return Future.value(false);
    return _go({'text': words});
  }

  /// His answer to the open card. A quiz with nothing picked means that he
  /// does not know.
  Future<bool> answer(List<String> picked, {String? note}) {
    final words = note?.trim() ?? '';
    return _go({'picked': picked, 'note': words.isEmpty ? null : words});
  }

  /// Goes on where it broke off.
  Future<bool> goOn() => turn == Turn.unsent ? begin() : _go({'again': true});

  Future<bool> _go(Json what) => _move('/v1/learn/${Uri.encodeComponent(id)}', {'after': _count, ...what});

  /// How many items this phone has, as the server counts them.
  int get _count => _json['items'] is List ? (_json['items'] as List).length : 0;

  /// Reads the lesson from the server, and follows it when it is being written,
  /// here or on another device. False without a connection.
  Future<bool> load() async {
    if (_busy || turn == Turn.unsent) return false;
    final api = _api();
    if (api == null) return false;
    final call = ++_call;
    if (!await _fetch(api) || _disposed || call != _call) return false;
    if (Lesson(_json).turn == Turn.teacher) unawaited(_follow(call, first: false));
    return true;
  }

  /// The whole lesson as one Markdown file, written by the server just now.
  /// Null when it could not be had. Only the newest one is kept.
  Future<File?> log() async {
    final api = _api();
    if (api == null || turn == Turn.unsent) return null;
    try {
      final bytes = await api.bytes('/v1/learn/${Uri.encodeComponent(id)}/log');
      for (final old in _disk.names('out')) {
        _disk.delete('out/$old');
      }
      final name = 'out/${fileName(lesson.title)}.md';
      _disk.writeBytes(name, bytes);
      return _disk.file(name);
    } on ApiError catch (e) {
      if (e.status == 401) _refused(api);
      return null;
    } catch (_) {
      return null; // no connection, or no room on the phone
    }
  }

  /// The app was away and its connections may be dead without a word.
  void backInFront() {
    if (turn == Turn.unsent) return;
    if (_busy) {
      unawaited(_follow(++_call, first: false));
    } else {
      unawaited(load());
    }
  }

  Future<bool> _fetch(ApiClient api) async {
    try {
      final j = (await api.get('/v1/learn/${Uri.encodeComponent(id)}')).json;
      if (_disposed) return false;
      if (Lesson.fits(j)) _take(j!);
      return true;
    } on ApiError catch (e) {
      if (e.status == 401) _refused(api);
      if (e.status == 404 && !_disposed) _moved(_json, gone: true);
      return false;
    } catch (_) {
      return false;
    }
  }

  /// True once the server has taken the move. What it answers goes on coming
  /// after that; when it refuses, [said] has its words.
  Future<bool> _move(String path, Json body) async {
    final api = _api();
    if (_busy || _disposed) return false;
    final call = ++_call, before = _count, was = Lesson(_json).turn;
    unawaited(_lines?.cancel());
    _said = _code = null;
    if (api == null) {
      _code = 'lost';
      _tell();
      return false;
    }
    _busy = true;
    _coming = '';
    _doing = null;
    _wrote = switch (body) {
      {'text': final String text} => text,
      {'topic': final String topic} when topic.isNotEmpty => topic,
      _ => null,
    };
    _picking = switch (body['picked']) {
      final List picked => (picked: [for (final p in picked) '$p'], note: body['note'] as String?),
      _ => null,
    };
    _tell();
    bool old() => _disposed || call != _call;
    final Stream<Json> lines;
    try {
      lines = await api.lines(path, body: body);
    } on ApiError catch (e) {
      if (old()) return false;
      _busy = false;
      _wrote = _picking = null;
      if (e.status == 401) {
        _refused(api);
      } else if (e.status == 409) {
        await _fetch(api); // it moved on elsewhere: show where it is now
        if (old()) return false;
        _code = 'moved';
        if (Lesson(_json).turn == Turn.teacher) unawaited(_follow(call, first: false));
      } else {
        _said = e.message;
        _code = e.code;
      }
      _tell();
      return false;
    } catch (_) {
      if (old()) return false;
      // No answer: it may have been taken all the same. The server knows.
      _busy = false;
      _wrote = _picking = null;
      final read = was != Turn.unsent && await _fetch(api);
      if (old()) return false;
      final taken = read && (_count > before || Lesson(_json).turn != was);
      if (taken && Lesson(_json).turn == Turn.teacher) unawaited(_follow(call, first: false));
      if (!taken) _code = 'lost';
      _tell();
      return taken;
    }
    if (old()) {
      unawaited(lines.listen((_) {}).cancel());
      return true;
    }
    if (was == Turn.unsent) {
      _json = {..._json, 'state': 'teacher'}..remove('topic');
      _save();
      _moved(_json, gone: false);
    }
    unawaited(_read(lines, call).then((ended) => ended ? null : _follow(call, first: true)));
    return true;
  }

  /// Takes the lines of one move. False when they ended without an end.
  Future<bool> _read(Stream<Json> stream, int call) async {
    bool old() => _disposed || call != _call;
    final lines = StreamIterator(stream);
    _lines = lines;
    try {
      while (await lines.moveNext()) {
        if (old()) {
          unawaited(lines.cancel());
          return true;
        }
        final line = lines.current;
        if (line['done'] == true) {
          _busy = false;
          _coming = '';
          _doing = null;
          if (Lesson.fits(line['lesson'])) {
            _take(line['lesson'] as Json);
          } else {
            _tell();
            final api = _api();
            if (api != null) await _fetch(api);
          }
          return true;
        }
        if (line['error'] case final Json e) {
          _busy = false;
          _coming = '';
          _doing = null;
          _said = e['message'] as String?;
          _code = '${e['code']}';
          _json = {..._json, 'state': 'stopped'};
          _tell();
          final api = _api();
          if (api != null) await _fetch(api); // what was finished is kept there
          return true;
        }
        if (line['text'] case final String bit) {
          _coming += bit;
          _doing = null;
        }
        if (line['doing'] case final String what) _doing = what;
        if (line['item'] case final Json item when item['n'] is int) {
          _put(item);
          if (item['kind'] == 'teacher') _coming = '';
          _doing = null;
        }
        _tell();
      }
    } catch (_) {
      // the connection went; the server finishes the move without this phone
    }
    return old();
  }

  /// Follows what is being written, from the beginning of the move, over lost
  /// connections.
  Future<void> _follow(int call, {required bool first}) async {
    bool old() => _disposed || call != _call;
    unawaited(_lines?.cancel());
    _busy = true;
    _tell();
    for (var n = first ? 0 : -1;; n++) {
      if (n >= 0) {
        if (n == _again.length) break;
        await Future<void>.delayed(_again[n]);
        if (old()) return;
      }
      final api = _api();
      if (api == null) break;
      try {
        final lines = await api.lines('/v1/learn/${Uri.encodeComponent(id)}/live');
        if (old()) return unawaited(lines.listen((_) {}).cancel());
        _coming = '';
        _doing = null;
        if (await _read(lines, call)) return;
      } on ApiError catch (e) {
        if (old()) return;
        if (e.status == 401) {
          _refused(api);
          break;
        }
        if (e.status == 404) break;
      } catch (_) {
        // try again
      }
      if (old()) return;
    }
    _busy = false;
    _coming = '';
    _doing = null;
    _code = 'lost';
    _tell();
  }

  void _put(Json item) {
    final all = [...(_json['items'] is List ? _json['items'] as List : const []).whereType<Json>()];
    final at = all.indexWhere((i) => i['n'] == item['n']);
    at < 0 ? all.add(item) : all[at] = item;
    _json = {..._json, 'items': all};
    _items = _parse(all);
    if (item['kind'] == 'reader') _wrote = null;
    if (item['answer'] != null) _picking = null;
  }

  static List<Item> _parse(List all) => [for (final i in all) ?Item.read(i)]..sort((a, b) => a.n - b.n);

  /// The lesson as the server has it now.
  void _take(Json lesson, {bool keep = true}) {
    _json = lesson;
    _items = _parse(lesson['items'] is List ? lesson['items'] as List : const []);
    _wrote = _picking = null;
    if (keep) _save();
    if (keep && lesson['state'] != 'unsent') _moved(lesson, gone: false);
    _tell();
  }

  void _save() {
    try {
      _disk.writeJson(fileOf(id), _json);
    } on FileSystemException {
      // a full phone: the server keeps the lesson
    }
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_lines?.cancel());
    super.dispose();
  }
}

/// All his lessons, newest first, and the way into each.
class Learning extends ChangeNotifier {
  Learning(this._disk, this._api, this._refused, this._now) {
    final j = _disk.json(_file);
    if (j is! Json) return;
    _ready = j['ready'] != false;
    _note = j['note'] as String?;
    _known = j['lessons'] is List;
    _lessons = [for (final l in j['lessons'] is List ? j['lessons'] as List : const []) if (Lesson.fits(l)) Lesson(l as Json)];
    _unsent = [for (final l in j['unsent'] is List ? j['unsent'] as List : const []) if (Lesson.fits(l)) Lesson(l as Json)];
  }

  static const _file = 'learn.json';

  final Disk _disk;
  final ApiClient? Function() _api;
  final void Function(ApiClient) _refused;
  final DateTime Function() _now;
  final Map<String, Teaching> _open = {};
  bool _disposed = false;

  /// False: no lesson can go on now, and [note] says why in the server's words.
  bool get ready => _ready;
  bool _ready = true;
  String? get note => _note;
  String? _note;

  /// False until the list came once, from the phone or the server.
  bool get known => _known;
  bool _known = false;

  List<Lesson> _lessons = const [], _unsent = const [];

  /// Newest first; what was begun here and not sent stands before the others.
  List<Lesson> get lessons => [..._unsent, ..._lessons];

  Teaching lesson(String id) => _open[id] ??= Teaching._(id, _disk, _api, _refused, _moved);

  /// Begins a lesson on a topic, or on an article (then the topic may be
  /// empty). It is sent at once; without a connection it waits here. Null when
  /// there is nothing to begin with.
  Teaching? start(String topic, {String? piece, String? pieceTitle}) {
    final words = topic.trim();
    if ((words.isEmpty && piece == null) || words.runes.length > Teaching.longest) return null;
    final id = uuid(), at = _now().toUtc().toIso8601String();
    final begun = {
      'id': id,
      'title': words.isEmpty ? (pieceTitle ?? '') : words,
      'topic': words,
      'piece': piece,
      'piece_title': pieceTitle,
      'made': at,
      'at': at,
      'state': 'unsent',
    };
    final t = _open[id] = Teaching._(id, _disk, _api, _refused, _moved, begun);
    _unsent = [Lesson(begun), ..._unsent];
    _save();
    _tell();
    unawaited(t.begin());
    return t;
  }

  /// The lesson about this article, the newest if there are several.
  Lesson? about(String piece) => lessons.where((l) => l.piece == piece).firstOrNull;

  /// Reads the list. False without a connection.
  Future<bool> refresh() async {
    final api = _api();
    if (api == null) return false;
    final Json j;
    try {
      j = (await api.get('/v1/learn')).json!;
    } on ApiError catch (e) {
      if (e.status == 401) _refused(api);
      return false;
    } catch (_) {
      return false;
    }
    if (_disposed) return false;
    _ready = j['ready'] != false;
    _note = j['note'] as String?;
    _known = true;
    _lessons = [for (final l in j['lessons'] is List ? j['lessons'] as List : const []) if (Lesson.fits(l)) Lesson(l as Json)];
    final there = {for (final l in _lessons) l.id};
    _unsent = [for (final l in _unsent) if (!there.contains(l.id)) l];
    _save();
    _tidy();
    _tell();
    return true;
  }

  /// The app was away: the list and what is open may have moved elsewhere.
  void backInFront() {
    if (_known) unawaited(refresh());
    for (final t in _open.values) {
      t.backInFront();
    }
  }

  /// The paths of all pictures in the lessons kept here.
  Set<String> get pictures {
    final out = <String>{};
    void take(Object? blocks) {
      for (final b in blocks is List ? blocks : const []) {
        if (b is! Json) continue;
        for (final i in b['images'] is List ? b['images'] as List : const []) {
          if (i is Json && i['src'] is String) out.add(i['src'] as String);
        }
        take(b['blocks']);
        for (final i in b['items'] is List ? b['items'] as List : const []) {
          take(i);
        }
      }
    }

    for (final l in lessons) {
      final j = _disk.json(Teaching.fileOf(l.id));
      for (final i in j is Json && j['items'] is List ? j['items'] as List : const []) {
        if (i is! Json) continue;
        if (i['image'] case final Json image when image['src'] is String) out.add(image['src'] as String);
        take(i['blocks']);
        take(i['details']);
        if (i['answer'] case final Json a) take(a['explanation']);
      }
    }
    return out;
  }

  /// A lesson moved, or is gone from the server.
  void _moved(Json lesson, {bool gone = false}) {
    if (_disposed || !Lesson.fits(lesson)) return;
    final id = lesson['id'] as String, summary = Lesson({...lesson}..remove('items'));
    _unsent = [for (final l in _unsent) if (l.id != id) l];
    _lessons = [if (!gone) summary, for (final l in _lessons) if (l.id != id) l];
    if (gone) {
      _disk.delete(Teaching.fileOf(id));
    } else {
      _lessons.sort((a, b) => (b.at ?? DateTime(0)).compareTo(a.at ?? DateTime(0)));
    }
    _save();
    _tell();
  }

  /// Lessons that are no longer in the server's list leave the phone.
  void _tidy() {
    final keep = {for (final l in lessons) 'learn/${Disk.safe(l.id)}.json', for (final id in _open.keys) 'learn/${Disk.safe(id)}.json'};
    for (final n in _disk.names('learn')) {
      if (!keep.contains('learn/$n')) _disk.delete('learn/$n');
    }
  }

  void _save() {
    try {
      _disk.writeJson(_file, {
        'ready': _ready,
        'note': _note,
        if (_known) 'lessons': [for (final l in _lessons) l.json],
        'unsent': [for (final l in _unsent) l.json],
      });
    } on FileSystemException {
      // a full phone: the server keeps the list
    }
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _open.values) {
      t.dispose();
    }
    super.dispose();
  }
}
