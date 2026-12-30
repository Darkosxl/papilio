import 'dart:convert';
import 'dart:math' as math;

import 'package:papilio/data/disk.dart';
import 'package:papilio/data/events.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/data/phone.dart';
import 'package:papilio/data/turns.dart';
import 'package:papilio/data/visit.dart';

typedef Batch = ({List<Json> visits, List<Json> seen});

/// His visits and the titles he saw, until the server has answered for them.
/// The visit that runs is here too, on disk, but not sent before it is due.
class History {
  History(this._disk, this._phone) {
    final saved = _disk.json(_file);
    if (saved is! Json) return;
    for (final v in _list(saved['visits'])) {
      if (v is Json && v['id'] is String && v['piece'] is String && v['n'] is int) _visits.add(v);
    }
    for (final s in _list(saved['seen'])) {
      if (s is Json && s['morning'] is String && s['piece'] is String) _seen.add(s);
    }
    if (saved['kinds'] case final Json kinds) {
      kinds.forEach((id, k) => k is String ? _kinds[id] = k : null);
    }
    if (saved['told'] case final Json told) {
      for (final MapEntry(:key, :value) in told.entries) {
        _told[key] = {..._list(value).whereType<String>()};
      }
    }
  }

  static const _file = 'history.json';
  final Disk _disk;
  final Phone _phone;
  final List<Json> _visits = [], _seen = [];

  /// The titles already noted, by morning, so that each is noted once.
  final Map<String, Set<String>> _told = {};

  /// Whether the last place in a piece was a block or a page (see [Visit.kind]).
  /// The server does not keep this.
  final Map<String, String> _kinds = {};

  Visit? _running;
  int _n = 0;
  String? _last;

  /// The state of the running visit that is to be sent, by its n. Until the
  /// server has answered for it, later states go in its place.
  int? _dueFrom;

  /// The file on disk is older than what is here: the last write failed.
  bool _dirty = false;

  Visit? get running => _running;

  static List _list(Object? v) => v is List ? v : const [];

  // ---- visits ----

  Visit open({required String piece, required String? rev, required String from, String? morning, int? position}) {
    final v = Visit(_phone, id: uuid(), piece: piece, rev: rev, from: from, morning: morning, position: position);
    _running = v;
    _n = 0;
    _last = null;
    _dueFrom = null;
    save();
    return v;
  }

  /// Writes the running visit down, if anything is new since the last time.
  /// [due]: it may be sent as it is now.
  void save({bool due = false}) {
    if (_running case final Visit v) {
      final now = v.json, text = jsonEncode(now);
      if (text != _last) {
        _last = text;
        final record = {'id': v.id, 'n': ++_n, ...now}, i = _visits.indexWhere((x) => x['id'] == v.id);
        i < 0 ? _visits.add(record) : _visits[i] = record;
        if (now['place'] != null && v.kind != null) _kinds[v.piece] = v.kind!;
        _dirty = true;
      }
      if (due && _visits.any((x) => x['id'] == v.id)) _dueFrom = _n;
    }
    if (_dirty) _write();
  }

  /// He left the article.
  void close(Visit v) {
    if (v != _running) return;
    v.close();
    save(due: true);
    _running = null;
  }

  bool visited(String piece) => _visits.any((v) => v['piece'] == piece);

  /// Where he stopped last, as far as the server does not know it yet.
  int? place(String piece) => _visits.lastWhere((v) => v['piece'] == piece && v['place'] != null, orElse: () => const {})['place'] as int?;

  String? kind(String piece) => _kinds[piece];

  /// The furthest percent of the visits that wait here, 100 after an end.
  int furthest(String piece) => _visits.where((v) => v['piece'] == piece).fold(0, (most, v) => math.max(most, reached(v)));

  static int reached(Json v) => v['end'] == true ? 100 : v['furthest'] as int? ?? 0;

  // ---- titles ----

  static String seenId(Json s) => '${s['morning']}/${s['piece']}';

  bool told(String morning, String piece) => _told[morning]?.contains(piece) ?? false;

  void saw({required String morning, required String piece, required int position}) {
    if (!_told.putIfAbsent(morning, () => {}).add(piece)) return;
    _seen.add({'morning': morning, 'piece': piece, 'position': position, 'at': stamp(_phone.now(), _phone.offset), 'zone': _phone.zone});
    // older mornings do not come back to the screen
    for (final old in (_told.keys.toList()..sort()).reversed.skip(3)) {
      _told.remove(old);
    }
    _write();
  }

  // ---- sending ----

  Iterable<Json> get _due => _visits.where((v) => _dueFrom != null || v['id'] != _running?.id);

  bool get waits => _seen.isNotEmpty || _due.isNotEmpty;

  final Turns _turns = Turns();

  /// What to send next. [grown]: see [Turns.next].
  Batch batch({int grown = 1}) {
    final ids = _turns.next([for (final v in _due) v['id'] as String, for (final s in _seen) seenId(s)], grown: grown);
    return (visits: [for (final v in _due) if (ids.contains(v['id'])) v], seen: [for (final s in _seen) if (ids.contains(seenId(s))) s]);
  }

  static Set<String> idsOf(Batch b) => {for (final v in b.visits) v['id'] as String, for (final s in b.seen) seenId(s)};

  /// The server did not take this call. Nothing is dropped.
  void failed(Batch b, Object why) => _turns.failed(idsOf(b), why);

  /// The server has answered for these. A visit saved again since then stays.
  void drop(Batch sent, Set<String> ids) {
    _turns.answered(ids);
    final n = {for (final v in sent.visits) if (ids.contains(v['id'])) v['id']: v['n'] as int};
    _visits.removeWhere((v) => (v['n'] as int) <= (n[v['id']] ?? -1));
    if ((n[_running?.id] ?? -1) >= (_dueFrom ?? 0)) _dueFrom = null;
    _seen.removeWhere((s) => ids.contains(seenId(s)));
    _write();
  }

  /// A full disk must never keep him from reading: what could not be written
  /// stays here, is sent from here, and is written with the next save.
  void _write() {
    try {
      _disk.writeJson(_file, {
        'visits': _visits,
        'seen': _seen,
        'kinds': _kinds,
        'told': {for (final MapEntry(:key, :value) in _told.entries) key: [...value]},
      });
      _dirty = false;
    } catch (_) {
      _dirty = true;
    }
  }
}
