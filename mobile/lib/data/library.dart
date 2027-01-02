import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:papilio/data/api.dart';
import 'package:papilio/data/asking.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/events.dart';
import 'package:papilio/data/history.dart';
import 'package:papilio/data/learn.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/data/phone.dart';
import 'package:papilio/data/swaps.dart';
import 'package:papilio/data/turns.dart';
import 'package:papilio/data/visit.dart';

/// Where the key is kept: the Keychain on the phone, a map in tests.
abstract class KeyBox {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

enum Door { unknown, closed, open }

/// Everything the app knows: what the server last said, kept on disk, with what
/// he did since laid over it. The screens read it and listen.
class Library extends ChangeNotifier {
  factory Library({required Disk disk, required KeyBox keys, http.Client? client, Phone? phone}) =>
      Library._(disk, keys, client ?? http.Client(), phone ?? ThisPhone());

  Library._(this.disk, this.keys, this._http, this.phone)
      : queue = EventQueue(disk, now: phone.now),
        history = History(disk, phone),
        swaps = Swaps(disk) {
    _morning = _saved('morning.json');
    _garden = _saved('garden.json');
    final marks = disk.json('marks.json');
    if (marks is Json) {
      _marks = marks;
      _opened.addAll((marks['opened'] as List? ?? const []).cast<String>());
    }
    _garden?.flowers.forEach(_know);
    if (disk.json('spares.json') case final Json spares) {
      spares.forEach((id, day) => day is String ? _spareSince[id] = day : null);
    }
    _begin();
  }

  final Disk disk;
  final KeyBox keys;
  final EventQueue queue;
  final History history;
  final Swaps swaps;
  final Phone phone;
  final http.Client _http;

  Door door = Door.unknown;

  /// True after a refresh that did not reach the server.
  bool offline = false;

  /// False while another app is in front, or the phone is locked.
  bool front = true;

  ApiClient? _api;
  _Saved? _morning, _garden;
  final Map<String, Json> _known = {};
  final Set<String> _opened = {};
  Json _marks = {};

  /// The last morning each piece was a spare that never entered the list.
  final Map<String, String> _spareSince = {};
  bool _marksDirty = false;
  Future<void> _line = Future.value();
  Timer? _retry;
  int _failures = 0;
  bool _fetching = false, _fetchMore = false, _disposed = false, _background = false;

  _Saved? _saved(String name) {
    final j = disk.json(name);
    return j is Json && j['data'] is Json ? _Saved(j['etag'] as String?, j['data'] as Json) : null;
  }

  /// What a morning brings, once it is here.
  void _begin() {
    final m = _morning;
    if (m == null) return;
    for (final p in swaps.pieces) {
      _known.putIfAbsent(p['id'] as String, () => p);
    }
    [...m.spares, ...m.items].forEach(_know);
    if (_date case final String date) {
      swaps.morning(date, m.rows);
      final before = {..._spareSince};
      for (final p in m.spares) {
        _spareSince[p['id'] as String] = date;
      }
      for (final p in m.items) {
        _spareSince.remove(p['id']); // it entered the list, and is kept like the others there
      }
      if (!mapEquals(before, _spareSince)) _try(() => disk.writeJson('spares.json', _spareSince));
    }
  }

  void _know(Json piece) => _known[piece['id'] as String] = piece;

  // ---- the key ----

  Future<void> start() async {
    unawaited(phone.lookUpZone());
    String? saved;
    try {
      saved = await keys.read();
    } catch (_) {
      saved = null; // an unreadable Keychain is the same as none: pair again
    }
    if (saved == null) {
      door = Door.closed;
      _tell();
      return;
    }
    final j = jsonDecode(saved) as Json;
    _enter(Pairing(j['base'] as String, j['token'] as String));
    await refresh();
  }

  void _enter(Pairing p) {
    _api = ApiClient(p, _http);
    door = Door.open;
    _tell();
  }

  /// Trades a code for a key. Returns what to say when it did not work. While
  /// already paired, a failed try changes nothing.
  Future<String?> pair(String base, String code) async {
    final clean = cleanBase(base);
    if (clean == null) return 'That address does not look right.';
    try {
      final p = await ApiClient.pair(_http, clean, code.trim(), Platform.isIOS ? 'iPhone' : 'phone');
      await keys.write(jsonEncode({'base': p.base, 'token': p.token}));
      _enter(p);
      unawaited(refresh());
      return null;
    } on ApiError catch (e) {
      return switch (e.status) {
        403 => 'That code is used up or wrong. You need a new link.',
        429 => 'Too many tries. Wait a little, then try again.',
        _ => 'The server did not understand. Try again later.',
      };
    } catch (_) {
      return 'No answer from that address. Check it, and your connection.';
    }
  }

  /// The server does not take the key any more. What he did stays queued.
  Future<void> _shut(ApiClient refused) async {
    if (_api != refused) return;
    _api = null;
    _retry?.cancel();
    door = Door.closed;
    _tell();
    try {
      await keys.clear();
    } catch (_) {}
  }

  // ---- what the screens read ----

  DateTime now() => phone.now();

  Morning? get morning {
    final m = _morning?.data;
    if (m == null) return null;
    // A server that keeps a list over days says how many came in the night of
    // its date; without that word the app counts what it first saw.
    final came = m['came'], far = m['came_far'];
    return Morning(
      date: _day(m['date']),
      today: _day(m['today']),
      ready: m['ready'] != false,
      readyAt: DateTime.tryParse(m['ready_at'] as String? ?? ''),
      note: m['note'] as String?,
      items: [for (final i in _rows.items) _over(i)],
      came: came is int && came >= 0 ? came : swaps.came,
      far: came is int && came >= 0 ? (far is int && far >= 0 ? far : 0) : swaps.far,
    );
  }

  /// The list as it stands: the server's, with his unsent swaps laid over it.
  Rows get _rows {
    final m = _morning;
    if (m == null) return (items: const [], spares: const []);
    var rows = m.rows;
    for (final e in queue.pending) {
      if (e.type == 'swap' && queue.counts(e)) rows = swaps.after(rows, e);
    }
    return rows;
  }

  static DateTime? _day(Object? v) => v is String ? DateTime.tryParse(v) : null;

  /// Everything loved, newest first: the server's answer with his unsent votes
  /// over it. Null until the garden was loaded once.
  List<Piece>? get flowers {
    final g = _garden;
    if (g == null) return null;
    final ids = [for (final f in g.flowers) f['id'] as String];
    for (final e in queue.pending) {
      if (e.type != 'vote' || !queue.counts(e)) continue;
      if (e.value != 'love') {
        ids.remove(e.about);
      } else if (!ids.contains(e.about) && _known.containsKey(e.about)) {
        ids.insert(0, e.about);
      }
    }
    return [for (final id in ids) piece(id)!];
  }

  List<Learned> get learned => [
        for (final l in _garden?.learned ?? const <Json>[])
          Learned(
            l['subject'] as String,
            less: switch (queue.latest('subject', l['subject'] as String)) {
              final Event e => e.value == 'less',
              null => l['less'] == true,
            },
          ),
      ];

  Piece? piece(String id) {
    final j = _known[id];
    return j == null ? null : _over(j);
  }

  /// What he did and the server does not know counts before its answer.
  Piece _over(Json j) {
    final id = j['id'] as String, vote = queue.latest('vote', id), read = queue.latest('read', id), visited = history.visited(id);
    final p = Piece(j);
    if (vote == null && read == null && !visited) return p;
    return p.having(
      vote: vote == null ? p.vote : vote.value as String?,
      read: visited || (read == null ? p.read : read.value == true),
      place: history.place(id) ?? p.place,
      progress: math.max(p.progress, history.furthest(id)),
    );
  }

  // ---- what he does ----

  /// For writes he must not be kept waiting or stopped by. False: not written.
  static bool _try(void Function() write) {
    try {
      write();
      return true;
    } catch (_) {
      return false;
    }
  }

  void vote(String id, String? value) => _did('vote', id, value);
  void less(String subject, bool on) => _did('subject', subject, on ? 'less' : null);

  /// Whether titles can be swept away at all. Not on a morning stored before
  /// there were spares: the row would close although one waits at the server.
  bool get canSwap => _morning?.data['spares'] is List;

  /// Whether another title would take the place of one swept away now.
  bool get spareWaits => _rows.spares.isNotEmpty;

  /// He sweeps a title away; the first spare takes its place. Without a spare
  /// the row closes. False when it is not in the list.
  bool swap(String id) {
    final rows = _rows, row = rows.items.indexWhere((p) => p['id'] == id);
    if (row < 0 || !canSwap) return false;
    final next = rows.spares.isEmpty ? '' : rows.spares.first['id'] as String;
    swaps.swept(rows.items[row], next);
    if (_spareSince.remove(next) != null) _try(() => disk.writeJson('spares.json', _spareSince));
    _did('swap', id, next);
    unawaited(_fetchDay()); // its pictures, if they waited for wifi
    return true;
  }

  /// Whether it can come back: not while what took its place was swept itself.
  bool canUndoSwap(String id) {
    final by = swaps.by(id), items = _rows.items;
    if (by == null || items.any((p) => p['id'] == id)) return false;
    return by.isEmpty || items.any((p) => p['id'] == by);
  }

  /// Brings a swept title back to its row, and the spare back to the spares.
  bool undoSwap(String id) {
    if (!canUndoSwap(id)) return false;
    swaps.undone(queue.add('swap', id, null));
    _tell();
    unawaited(_inLine(_flush));
    return true;
  }

  /// He opens a piece, from the morning's list or from the garden.
  Visit open(String id, {required bool garden}) {
    if (_opened.add(id) || _marksDirty) {
      _marksDirty = !_try(() => disk.writeJson('marks.json', _marks = {..._marks, 'opened': [..._opened]}));
    }
    final row = garden ? -1 : _row(id);
    final v = history.open(
      piece: id,
      rev: piece(id)?.rev,
      from: garden ? 'garden' : row < 0 ? 'other' : 'morning',
      morning: row < 0 ? null : _date,
      position: row < 0 ? null : row,
    );
    _tell();
    return v;
  }

  /// He leaves it.
  void leave(Visit v) {
    history.close(v);
    _tell();
    unawaited(_inLine(_flush));
  }

  /// The day of the list on the screen, as the server writes it.
  String? get shownDay => _date;
  String? get _date => _morning?.data['date'] as String?;
  int _row(String id) => _date == null ? -1 : _rows.items.indexWhere((i) => i['id'] == id);

  /// Its title stood on the screen. Goes out with the next visit.
  void saw(String id) {
    final row = _row(id);
    if (row >= 0) history.saw(morning: _date!, piece: id, position: row);
  }

  bool sawAlready(String id) => _date != null && history.told(_date!, id);

  // ---- what he asks ----

  final Map<String, Conversation> _talks = {};

  /// His conversation about one article, for the panel in the reader.
  Conversation conversation(String piece) => _talks[piece] ??= Conversation(piece, disk, phone, () => _api, (api) => unawaited(_shut(api)));

  /// His lessons, and the way into each.
  late final Learning learning = Learning(disk, () => _api, (api) => unawaited(_shut(api)), now);

  // ---- the app comes and goes ----

  void toFront() {
    if (_background) {
      for (final t in _talks.values) {
        t.backInFront();
      }
      learning.backInFront();
    }
    _background = false;
    if (front) return;
    front = true;
    history.running?.front(true);
    unawaited(phone.lookUpZone());
    _tell();
    unawaited(refresh());
  }

  /// Something else is in front, perhaps only for a moment.
  void fromFront() {
    if (!front) return;
    front = false;
    history.running?.front(false);
    history.save();
    _tell();
  }

  /// The app is gone from the screen, and may be ended there without a word.
  void toBackground() {
    if (_background) return; // iOS tells it in two steps
    _background = true;
    fromFront();
    history.save(due: true);
    if (!_nothingWaits) unawaited(_inLine(_flush));
  }

  bool get _nothingWaits => queue.pending.isEmpty && !history.waits;

  void _did(String type, String about, Object? value) {
    queue.add(type, about, value);
    _tell();
    unawaited(_inLine(_flush));
  }

  // ---- talking to the server, one call after the other ----

  /// One at a time, so that no list asked for before a vote was sent can come
  /// back after it and hide it.
  Future<void> _inLine(Future<void> Function(ApiClient api) job) => _line = _line.then((_) async {
        final api = _api;
        if (api == null || _disposed) return;
        try {
          await job(api);
          if (_nothingWaits) _failures = 0;
          offline = false;
        } on ApiError catch (e) {
          if (e.status == 401) return _shut(api);
          _later();
        } catch (_) {
          offline = true;
          _later();
        }
        _tell();
      });

  /// What was not sent is tried again: after half a minute, then less often.
  void _later() {
    _retry?.cancel();
    if (_nothingWaits || _disposed) return;
    _retry = Timer(Duration(seconds: 30 << _failures.clamp(0, 5)), () => _inLine(_flush));
    _failures++;
  }

  Future<void> refresh() async {
    await _inLine((api) async {
      var sent = true;
      try {
        await _flush(api);
      } catch (e) {
        if (e is ApiError && e.status == 401) rethrow;
        sent = false; // what he did waits; the morning need not
      }
      _morning = await _load(api, '/v1/morning', 'morning.json', _morning);
      _begin();
      _tell();
      await _loadGarden(api);
      if (!sent) _later();
    });
    unawaited(_fetchDay());
  }

  Future<_Saved?> _load(ApiClient api, String path, String file, _Saved? old) async {
    final a = await api.get(path, etag: old?.etag);
    if (a.json == null) return old;
    final s = _Saved(a.etag, a.json!);
    disk.writeJson(file, s.json);
    return s;
  }

  Future<void> _loadGarden(ApiClient api) async {
    _garden = await _load(api, '/v1/garden', 'garden.json', _garden);
    _garden?.flowers.forEach((f) => _known.putIfAbsent(f['id'] as String, () => f));
  }

  Future<void> _flush(ApiClient api) async {
    Object? failure;
    for (final send in [_sendEvents, _sendHistory]) {
      try {
        await send(api);
      } catch (e) {
        if (e is ApiError && e.status == 401) rethrow; // the key is refused, for both
        failure ??= e;
      }
    }
    if (failure != null) throw failure;
  }

  /// Until all is sent or a call fails; the next round then begins with others.
  /// Only an answer that names a record takes it out of the queue.
  Future<void> _sendHistory(ApiClient api) async {
    for (var grown = 1; history.waits; grown = math.min(grown * 2, Turns.most)) {
      final batch = history.batch(grown: grown), ids = History.idsOf(batch);
      final Taken a;
      final Set<String> done;
      try {
        a = await api.history(visits: batch.visits, seen: batch.seen);
        done = {...a.accepted, ...a.rejected}.intersection(ids);
        if (done.isEmpty) throw const ApiError(0, 'no_answer');
      } catch (e) {
        history.failed(batch, e);
        rethrow;
      }
      for (final v in batch.visits) {
        if (!a.accepted.contains(v['id'])) continue;
        for (final p in _copies(v['piece'] as String)) {
          p['read'] = true;
          if (v['place'] != null) p['place'] = v['place'];
          p['progress'] = math.max((p['progress'] as num?)?.round() ?? 0, History.reached(v));
        }
      }
      if (batch.visits.isNotEmpty) _try(_saveLists);
      history.drop(batch, done);
      _tell();
    }
  }

  /// Every place where this piece is kept in memory.
  Iterable<Json> _copies(String id) =>
      [...?_morning?.items, ...?_morning?.spares, ...swaps.pieces, ...?_garden?.flowers, ?_known[id]].where((p) => p['id'] == id);

  void _saveLists() {
    disk.writeJson('morning.json', _morning?.json);
    disk.writeJson('garden.json', _garden?.json);
  }

  /// By the same rule as the history: only an answer that names an event takes
  /// it out of the queue.
  Future<void> _sendEvents(ApiClient api) async {
    var taste = false;
    final refused = <String>{};
    Object? failure;
    for (var grown = 1; queue.pending.isNotEmpty && failure == null; grown = math.min(grown * 2, Turns.most)) {
      final batch = queue.batch(grown: grown), ids = {for (final e in batch) e.id};
      final Set<String> accepted, rejected;
      try {
        final a = await api.events([for (final e in batch) e.json]);
        accepted = a.accepted.intersection(ids);
        rejected = a.rejected.intersection(ids);
        if (accepted.isEmpty && rejected.isEmpty) throw const ApiError(0, 'no_answer');
      } catch (e) {
        if (e is ApiError && e.status == 401) rethrow;
        queue.failed(batch, e);
        failure = e;
        continue;
      }
      for (final e in batch) {
        if (!accepted.contains(e.id)) continue;
        if (queue.counts(e)) _settle(e);
        taste = taste || e.type == 'vote' || e.type == 'subject';
      }
      _saveLists();
      for (final e in batch) {
        if (e.type == 'swap' && e.value != null && rejected.contains(e.id)) refused.add(e.about);
      }
      queue.drop(accepted: accepted, rejected: rejected);
      _tell();
    }
    if (refused.isNotEmpty) await _sweepAgain(api, refused);
    if (taste) await _loadGarden(api);
    if (failure != null) throw failure;
  }

  /// The server has other spares than the phone thought. Its list counts, but
  /// what he swept away stays away: once more, with the spare that is first now.
  Future<void> _sweepAgain(ApiClient api, Set<String> refused) async {
    _morning = await _load(api, '/v1/morning', 'morning.json', null);
    _begin();
    for (final id in refused) {
      if (queue.latest('swap', id) == null && _again.add(id)) swap(id);
    }
    _tell();
  }

  /// Swept a second time already; a third would only go round in circles.
  final Set<String> _again = {};

  /// The server has it: write it into what is kept, since the event is dropped.
  void _settle(Event e) {
    if (e.type == 'swap') {
      final m = _morning;
      if (m == null) return;
      final rows = swaps.after(m.rows, e);
      m.data['items'] = rows.items;
      if (canSwap) m.data['spares'] = rows.spares;
      return;
    }
    if (e.type == 'subject') {
      for (final l in _garden?.learned ?? const <Json>[]) {
        if (l['subject'] == e.about) l['less'] = e.value == 'less';
      }
      return;
    }
    if (e.type != 'vote' && e.type != 'read') return;
    for (final p in _copies(e.about)) {
      p[e.type] = e.value;
    }
    final g = _garden, known = _known[e.about];
    if (e.type != 'vote' || g == null) return;
    final there = g.flowers.any((f) => f['id'] == e.about);
    if (e.value != 'love') {
      g.data['flowers'] = [for (final f in g.flowers) if (f['id'] != e.about) f];
    } else if (!there && known != null) {
      g.data['flowers'] = [{...known, 'loved_at': e.at}, ...g.flowers];
    }
  }

  // ---- the texts ----

  static String _pieceFile(String id) => 'pieces/${Disk.safe(id)}.json';
  static String _mediaFile(String path) => 'media/${Disk.safe(path)}';
  static String _pdfFile(String id) => 'pdf/${Disk.safe(id)}.pdf';

  /// The text as it lies on the phone, if it does.
  FullPiece? stored(String id) {
    final j = disk.json(_pieceFile(id));
    return j is Json ? FullPiece(j) : null;
  }

  /// The text, from the phone when it is the newest, else from the server.
  /// Null when there is neither text nor connection.
  Future<FullPiece?> load(String id) async {
    final had = stored(id), api = _api;
    if (had != null && (had.rev == piece(id)?.rev || api == null)) return had;
    if (api == null) return null;
    try {
      return await _fetchPiece(api, id) ?? had;
    } on ApiError catch (e) {
      if (e.status == 401) unawaited(_shut(api));
      return had;
    } catch (_) {
      return had;
    }
  }

  Future<FullPiece?> _fetchPiece(ApiClient api, String id) async {
    Json? j;
    try {
      j = (await api.get('/v1/pieces/${Uri.encodeComponent(id)}')).json;
    } on ApiError catch (e) {
      if (e.status != 410) rethrow;
      if (has(id) || e.piece == null) return null; // the phone kept more than the server
      j = {...?_known[id], ...e.piece!, 'gone': true};
    }
    if (j == null) return null;
    final had = stored(id);
    if (had != null && had.rev != j['rev']) disk.delete(_pdfFile(id)); // it belongs to the older text
    disk.writeJson(_pieceFile(id), j);
    return FullPiece(j);
  }

  bool has(String id) => disk.has(_pieceFile(id));

  Uint8List? pictureNow(String path) => disk.bytes(_mediaFile(path));

  Future<Uint8List?> picture(String path) async {
    final had = pictureNow(path), api = _api;
    if (had != null || api == null) return had;
    try {
      final b = await api.bytes(path);
      disk.writeBytes(_mediaFile(path), b);
      return b;
    } on ApiError catch (e) {
      if (e.status == 401) unawaited(_shut(api));
      return null;
    } catch (_) {
      return null;
    }
  }

  /// The PDF as a file on the phone, or null when it cannot be had now.
  Future<String?> pdf(FullPiece p) async {
    final name = _pdfFile(p.id), api = _api;
    if (disk.has(name)) return disk.file(name).path;
    if (api == null || p.pdf == null) return null;
    try {
      final b = await api.bytes(p.pdf!);
      // an error page sent as a success must not be kept as the paper
      if (!latin1.decode(b.take(1024).toList()).contains('%PDF')) return null;
      disk.writeBytes(name, b);
      return disk.file(name).path;
    } on ApiError catch (e) {
      if (e.status == 401) unawaited(_shut(api));
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Brings the texts and pictures of the morning onto the phone, quietly.
  Future<void> _fetchDay() async {
    final api = _api;
    if (api == null || _morning == null) return;
    _fetchMore = true;
    if (_fetching) return; // it looks at the list again before it goes on
    _fetching = true;
    try {
      while (_fetchMore) {
        _fetchMore = false;
        await _fetchRows(api, _rows);
      }
      if (_disposed || _api != api) return;
      _tidy();
    } on ApiError catch (e) {
      if (e.status == 401) await _shut(api);
    } catch (_) {
      // no connection: the next refresh goes on from here
    } finally {
      _fetching = _fetchMore = false;
    }
  }

  /// First all of the list, then the spares' texts, then on wifi the spares'
  /// pictures. Stops when the list has changed.
  Future<void> _fetchRows(ApiClient api, Rows rows) async {
    Future<void> bring(Json item, {required bool text, required bool pictures}) async {
      final id = item['id'] as String;
      try {
        var full = stored(id);
        if (text && (full == null || full.rev != item['rev'])) full = await _fetchPiece(api, id) ?? full;
        if (!pictures) return;
        for (final path in full?.images ?? const <String>[]) {
          if (_disposed || _api != api) return;
          if (!disk.has(_mediaFile(path))) disk.writeBytes(_mediaFile(path), await api.bytes(path));
        }
      } on ApiError catch (e) {
        if (e.status == 401) rethrow;
        // this one piece or picture is missing; the others may not be
      }
    }

    bool stop() => _fetchMore || _disposed || _api != api;
    for (final item in rows.items) {
      if (stop()) return;
      await bring(item, text: true, pictures: true);
    }
    for (final item in rows.spares) {
      if (stop()) return;
      await bring(item, text: true, pictures: false);
    }
    for (final item in rows.spares) {
      if (stop() || !await phone.onWifi()) return;
      await bring(item, text: false, pictures: true);
    }
  }

  /// Texts fetched ahead that he never opened go when their morning is over.
  /// What he opened, what he loved and today's stay.
  ///
  /// A spare that never entered the list stays two days, since it may be a
  /// spare again the next morning.
  void _tidy() {
    final today = _day(_date);
    bool over(String day) => today != null && today.difference(DateTime.tryParse(day) ?? today).inHours > 36;
    final gone = [for (final MapEntry(:key, :value) in _spareSince.entries) if (over(value)) key];
    if (gone.isNotEmpty) {
      gone.forEach(_spareSince.remove);
      _try(() => disk.writeJson('spares.json', _spareSince));
    }
    final keep = {
      ..._spareSince.keys,
      ..._opened,
      for (final i in [...?_morning?.items, ...?_morning?.spares, ...swaps.pieces]) i['id'] as String,
      for (final f in _garden?.flowers ?? const <Json>[]) f['id'] as String,
      for (final e in queue.pending) e.about,
    };
    final talks = {for (final id in keep) Conversation.fileOf(id)};
    for (final n in disk.names('asks')) {
      if (!talks.contains('asks/$n')) disk.delete('asks/$n'); // with its article
    }
    final files = {for (final id in keep) _pieceFile(id)}, pictures = <String>{};
    var dropped = false;
    for (final n in disk.names('pieces')) {
      if (files.contains('pieces/$n')) continue;
      disk.delete('pieces/$n');
      dropped = true;
    }
    if (!dropped) return;
    for (final id in keep) {
      pictures.addAll(stored(id)?.images.map(_mediaFile) ?? const []);
    }
    pictures.addAll(learning.pictures.map(_mediaFile)); // a lesson's drawings are no article's
    for (final n in disk.names('media')) {
      if (!pictures.contains('media/$n')) disk.delete('media/$n');
    }
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    for (final t in _talks.values) {
      t.dispose();
    }
    learning.dispose();
    super.dispose();
  }
}

/// A list as the server sent it, with its ETag.
class _Saved {
  _Saved(this.etag, this.data);
  final String? etag;
  final Json data;

  List<Json> get items => (data['items'] as List? ?? const []).cast<Json>();
  List<Json> get spares => (data['spares'] as List? ?? const []).cast<Json>();
  Rows get rows => (items: items, spares: spares);
  List<Json> get flowers => (data['flowers'] as List? ?? const []).cast<Json>();
  List<Json> get learned => (data['learned'] as List? ?? const []).cast<Json>();
  Json get json => {'etag': etag, 'data': data};
}
