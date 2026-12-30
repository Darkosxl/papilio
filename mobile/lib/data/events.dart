import 'dart:math';

import 'package:papilio/data/disk.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/data/turns.dart';

/// Something he did, in API.md's shape.
class Event {
  const Event(this.json);

  final Json json;

  String get id => json['id'] as String;
  String get type => json['type'] as String;
  String get at => json['at'] as String;
  Object? get value => json['value'];

  /// What it is about: a piece, or a subject.
  String get about => (json['piece'] ?? json['subject']) as String;
  String get _key => '$type $about';
}

/// What he did and the server has not answered for yet, oldest first. On disk
/// from the moment of the tap.
class EventQueue {
  EventQueue(this._disk, {DateTime Function()? now}) : _now = now ?? DateTime.now {
    final saved = _disk.json(_file);
    final seen = <String>{};
    for (final e in saved is List ? saved : const []) {
      if (e is Json && e['id'] is String && seen.add(e['id'] as String)) _events.add(Event(e));
    }
    final passed = _disk.json(_passedFile);
    if (passed is Json) passed.forEach((key, at) => at is String ? _passed[key] = at : null);
  }

  static const _file = 'queue.json', _passedFile = 'passed.json';
  final Disk _disk;
  final DateTime Function() _now;
  final List<Event> _events = [];
  final Turns _turns = Turns();
  DateTime? _last;

  /// Where a later event was taken while an earlier one for the same thing still
  /// waits: the time of the later one. The earlier is sent, but counts no more.
  final Map<String, String> _passed = {};

  List<Event> get pending => List.unmodifiable(_events);

  bool counts(Event e) => e.at.compareTo(_passed[e._key] ?? '') > 0;

  /// What to send next, in the order he did it. [grown]: see [Turns.next].
  List<Event> batch({int grown = 1}) {
    final ids = _turns.next(
      [for (final e in _events) e.id],
      grown: grown,
      chained: {for (final e in _events) if (e.type == 'swap') e.id}, // a replacement can be swapped only after it came
    );
    return [for (final e in _events) if (ids.contains(e.id)) e];
  }

  void failed(List<Event> sent, Object why) => _turns.failed([for (final e in sent) e.id], why);

  Event add(String type, String about, Object? value) {
    // For one piece and type the latest time wins, so no two may be equal, even
    // if the phone's clock was set back between them, sent already or not.
    var at = _now().toUtc();
    final last = _events.isEmpty ? _last : DateTime.parse(_events.last.at);
    if (last != null && at.difference(last).inMilliseconds < 1) at = last.add(const Duration(milliseconds: 1));
    _last = at;
    final e = Event({
      'id': uuid(),
      'at': DateTime.fromMillisecondsSinceEpoch(at.millisecondsSinceEpoch, isUtc: true).toIso8601String(),
      'type': type,
      type == 'subject' ? 'subject' : 'piece': about,
      'value': value,
    });
    _events.add(e);
    _save();
    return e;
  }

  /// The one that counts for this piece (or subject) and type, if any waits.
  Event? latest(String type, String about) {
    Event? found;
    for (final e in _events) {
      if (e.type == type && e.about == about && counts(e) && (found == null || e.at.compareTo(found.at) >= 0)) found = e;
    }
    return found;
  }

  /// The server has answered for these.
  void drop({required Set<String> accepted, Set<String> rejected = const {}}) {
    for (final e in _events) {
      if (accepted.contains(e.id) && counts(e)) _passed[e._key] = e.at;
    }
    _events.removeWhere((e) => accepted.contains(e.id) || rejected.contains(e.id));
    _turns.answered({...accepted, ...rejected});
    final waiting = {for (final e in _events) e._key};
    _passed.removeWhere((key, _) => !waiting.contains(key));
    if (_passed.isNotEmpty || _disk.has(_passedFile)) _disk.writeJson(_passedFile, _passed);
    _save();
  }

  void _save() => _disk.writeJson(_file, [for (final e in _events) e.json]);
}

final _random = Random.secure();

String uuid() {
  final b = List.generate(16, (_) => _random.nextInt(256));
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}
