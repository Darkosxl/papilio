import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:papilio/data/answer.dart';
import 'package:papilio/data/api.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/events.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/data/phone.dart';

enum Asked {
  /// Kept on the phone. It goes only when he sends it.
  unsent,

  /// Sent, and no word of the answer yet.
  waiting,

  /// The words so far are in [Question.parts].
  answering,
  answered,

  /// It broke off. He can send it again; it is not asked twice.
  broken,
}

/// One question and what came of it.
class Question {
  Question._(this._json) : _state = _json['answer'] != null ? Asked.answered : _json['sent'] == true ? Asked.broken : Asked.unsent;

  final Json _json;
  Asked _state;
  List<_Coming> _coming = const [];

  String get id => _json['id'] as String;
  String get question => _json['question'] as String;

  /// What he had marked, if he had.
  String? get passage => _json['passage'] as String?;
  DateTime get at => DateTime.parse(_json['at'] as String);
  Asked get state => _state;

  /// API.md's code when the server said why there is no answer.
  String? get code => _code;
  String? _code;

  /// The server's own words for it, to be shown as they are.
  String? get message => _message;
  String? _message;

  /// The answer, or as much of it as there is.
  late List<AnswerPart> parts = AnswerPart.read(_json['answer']);

  // the call that is followed now; a newer one makes the older ones stop
  int _call = 0;
  StreamIterator<Json>? _lines;
}

/// A part of an answer while it comes.
class _Coming {
  _Coming(this.basis);
  final Basis basis;
  String text = '';
  List<Passage> passages = const [];
}

/// What he asked about one article. The panel reads it and listens; an answer
/// goes on coming when the panel is closed.
class Conversation extends ChangeNotifier {
  Conversation(this.piece, this._disk, this._phone, this._api, this._refused) {
    final j = _disk.json(fileOf(piece));
    for (final q in j is Json && j['asks'] is List ? j['asks'] as List : const []) {
      if (q is Json && q['id'] is String && q['question'] is String && DateTime.tryParse('${q['at']}') != null) _all.add(Question._(q));
    }
  }

  static const longest = 2000, longestPassage = 6000;
  static String fileOf(String piece) => 'asks/${Disk.safe(piece)}.json';

  /// The waits before a lost answer is followed again.
  static const _again = [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 4), Duration(seconds: 8)];

  final String piece;
  final Disk _disk;
  final Phone _phone;
  final ApiClient? Function() _api;
  final void Function(ApiClient) _refused;
  final List<Question> _all = [];
  bool _disposed = false;

  /// Oldest first.
  List<Question> get questions => List.unmodifiable(_all);

  /// Asks at once. Without a connection the question stays here as unsent.
  /// Null when there is nothing to ask, or it is longer than [longest].
  Question? ask(String question, {String? passage}) {
    final words = question.trim(), marked = passage?.trim() ?? '';
    if (words.isEmpty || words.runes.length > longest) return null;
    final q = Question._({
      'id': uuid(),
      'at': stamp(_phone.now(), _phone.offset),
      'question': words,
      'passage': marked.isEmpty ? null : String.fromCharCodes(marked.runes.take(longestPassage)),
      'answer': null,
    });
    _all.add(q);
    unawaited(_follow(q));
    return q;
  }

  /// Sends a question that is unsent or broken, with the id it has.
  void send(String id) {
    final q = _all.where((q) => q.id == id).firstOrNull;
    if (q != null && (q.state == Asked.unsent || q.state == Asked.broken)) unawaited(_follow(q));
  }

  /// Lays the server's conversation over the one here, and goes on with an
  /// answer that was coming when the app ended. False without a connection.
  Future<bool> refresh() async {
    final api = _api();
    if (api == null) return false;
    final List asks;
    try {
      asks = (await api.get('/v1/pieces/${Uri.encodeComponent(piece)}/asks')).json!['asks'] as List;
    } on ApiError catch (e) {
      if (e.status == 401) _refused(api);
      return false;
    } catch (_) {
      return false;
    }
    if (_disposed) return false;
    for (final a in asks.whereType<Json>()) {
      final q = _all.where((q) => q.id == a['id']).firstOrNull;
      if (q == null) {
        if (a['id'] is String && a['question'] is String && DateTime.tryParse('${a['at']}') != null) _all.add(Question._(a));
      } else if (q.state != Asked.answered && a['answer'] is List) {
        _finish(q, a['answer'] as List);
      }
    }
    final order = {for (final (i, q) in _all.indexed) q: i};
    _all.sort((a, b) => a.at.compareTo(b.at) != 0 ? a.at.compareTo(b.at) : order[a]! - order[b]!);
    _save();
    _tell();
    for (final q in _all) {
      if (q.state == Asked.broken && q.code == null && q._json['broke'] != true) unawaited(_follow(q));
    }
    return true;
  }

  /// The app was away and its connections may be dead without a word.
  void backInFront() {
    for (final q in _all) {
      if (q.state == Asked.waiting || q.state == Asked.answering) unawaited(_follow(q));
    }
  }

  /// Follows an answer from its beginning to its end, over lost connections.
  Future<void> _follow(Question q) async {
    final call = ++q._call;
    unawaited(q._lines?.cancel());
    var taken = q._json['sent'] == true;
    bool old() => _disposed || q._call != call;
    q
      .._code = null
      .._message = null
      .._state = q._coming.isEmpty ? Asked.waiting : Asked.answering
      .._json.remove('broke');
    _save();
    _tell();
    for (var n = 0;; n++) {
      final api = _api();
      if (api == null) return _stop(q, taken ? Asked.broken : Asked.unsent);
      try {
        final lines = StreamIterator(await api.ask({
          for (final k in const ['id', 'question', 'passage', 'at']) k: q._json[k],
          'piece': piece,
        }));
        if (old()) return unawaited(lines.cancel());
        q._lines = lines;
        if (!taken) {
          taken = q._json['sent'] = true;
          _save();
        }
        final fresh = <_Coming>[];
        while (await lines.moveNext()) {
          if (old()) return;
          final line = lines.current;
          if (line['answer'] case final List answer when line['done'] == true) {
            _finish(q, answer);
            _save();
            _tell();
            return;
          }
          if (line['error'] case final Json e) {
            q
              .._coming = const []
              ..parts = const []
              .._json['broke'] = true;
            return _stop(q, Asked.broken, code: '${e['code']}', message: e['message'] as String?);
          }
          _add(fresh, line);
          _show(q, fresh);
        }
      } on ApiError catch (e) {
        if (old()) return;
        if (e.status == 401) {
          _refused(api);
          return _stop(q, taken ? Asked.broken : Asked.unsent);
        }
        // the question was not taken: it waits here like one typed offline
        q
          .._coming = const []
          ..parts = const []
          .._json.remove('sent');
        return _stop(q, Asked.unsent, code: e.code, message: e.message);
      } catch (e) {
        if (old()) return;
        if (!taken && e is! TimeoutException) return _stop(q, Asked.unsent);
      }
      if (old()) return;
      if (n == _again.length) return _stop(q, Asked.broken);
      await Future<void>.delayed(_again[n]);
      if (old()) return;
    }
  }

  static void _add(List<_Coming> to, Json line) {
    if (line['part'] case final String name) to.add(_Coming(Basis.of(name)));
    if (to.isEmpty) to.add(_Coming(Basis.article));
    if (line['text'] case final String bit) to.last.text += bit;
    if (line['passages'] case final List p) to.last.passages = Passage.read(p);
  }

  /// After a lost connection the answer comes from its beginning again; what
  /// stands on the screen stays until there is more.
  void _show(Question q, List<_Coming> fresh) {
    String all(List<_Coming> c) => c.map((p) => '\u0001${p.basis.name}\u0002${p.text}').join();
    int passages(List<_Coming> c) => c.fold(0, (n, p) => n + p.passages.length);
    if (!identical(q._coming, fresh)) {
      final now = all(fresh), had = all(q._coming);
      if (now == had ? passages(fresh) < passages(q._coming) : had.startsWith(now)) return;
      q._coming = fresh;
    }
    final parts = [
      for (final (i, p) in fresh.indexed)
        if (partText(p.text, comes: i == fresh.length - 1 && p.passages.isEmpty) case final blocks when blocks.isNotEmpty)
          AnswerPart(p.basis, blocks, p.passages),
    ];
    if (parts.isEmpty) return; // still not a word
    q
      ..parts = parts
      .._state = Asked.answering;
    _tell();
  }

  void _finish(Question q, List answer) {
    q
      .._call += 1
      .._coming = const []
      .._json['answer'] = answer
      .._json.remove('broke')
      .._code = null
      .._message = null
      ..parts = AnswerPart.read(answer)
      .._state = Asked.answered;
    unawaited(q._lines?.cancel());
  }

  void _stop(Question q, Asked state, {String? code, String? message}) {
    q
      .._state = state
      .._code = code
      .._message = message;
    _save();
    _tell();
  }

  void _save() {
    try {
      _disk.writeJson(fileOf(piece), {'asks': [for (final q in _all) q._json]});
    } catch (_) {} // a full disk: the server has what was answered
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final q in _all) {
      unawaited(q._lines?.cancel());
    }
    super.dispose();
  }
}
