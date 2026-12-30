import 'dart:math' as math;

import 'package:papilio/data/models.dart';
import 'package:papilio/data/phone.dart';

/// Where the screen stands in the article: percent at its bottom edge and its
/// middle, the block (or page) at its top, and whether the last line shows.
typedef Standing = ({double bottom, double middle, int place, bool end});

/// One opening of an article, in API.md's shape. It counts the seconds he
/// really reads: the reader in front, and touched not long ago.
class Visit {
  Visit(this._phone, {required this.id, required this.piece, required this.rev, required this.from, this.morning, this.position})
      : _opened = stamp(_phone.now(), _phone.offset),
        _zone = _phone.zone,
        _counted = _phone.ticks() {
    _touched = _counted; // he has just tapped its title
  }

  static const patience = Duration(minutes: 2);

  final Phone _phone;
  final String id, piece, from;
  final String? morning;
  final int? position;

  /// Of the text he reads. A newer one may take its place while he is here.
  String? rev;

  /// What he reads: `full` or `pdf`. A place counts blocks in one, pages in the other.
  String? kind;

  final String _opened;
  final String? _zone;
  String? _closed;
  Duration _counted;

  /// Forgotten when the app leaves the front: whether this clock runs while the
  /// phone sleeps is not known, so the time before cannot be told after.
  Duration? _touched;
  bool _front = true, _end = false, _original = false;
  int? _start, _place;
  int _stop = 0, _furthest = 0, _part = 0;
  final List<Duration> _parts = List.filled(20, Duration.zero);

  bool get closed => _closed != null;

  /// Brings the count up to this moment. Waiting for the text is not reading:
  /// nothing counts before it is known where he stands.
  void _count() {
    final now = _phone.ticks();
    if (_touched case final Duration t when _front && _start != null) {
      final until = now < t + patience ? now : t + patience;
      if (until > _counted) _parts[_part] += until - _counted;
    }
    _counted = now;
  }

  /// He touched the screen, or the text moved under his finger.
  void touched() {
    if (closed || !_front) return;
    _count();
    _touched = _counted;
  }

  /// Whether the app is in front, and the phone not locked.
  void front(bool yes) {
    if (closed) return;
    _count();
    _front = yes;
    if (!yes) _touched = null;
  }

  void stands(Standing s) {
    if (closed) return;
    _count();
    _stop = _whole(s.bottom);
    _start ??= _stop;
    _furthest = math.max(_furthest, _stop);
    _part = math.min(19, _whole(s.middle) ~/ 5);
    _place = s.place;
    _end = _end || s.end;
  }

  void original() {
    if (!closed) _original = true;
  }

  void close() {
    if (closed) return;
    _count();
    _closed = stamp(_phone.now(), _phone.offset);
  }

  // rounded down: 100 is only for the very end
  static int _whole(double percent) => (percent + 1e-6).floor().clamp(0, 100);

  Json get json {
    _count();
    final parts = _seconds();
    return {
      'id': id,
      'piece': piece,
      'rev': rev,
      'opened_at': _opened,
      'closed_at': _closed,
      'zone': _zone ?? _phone.zone,
      'from': from,
      'morning': ?morning,
      'position': ?position,
      'start': _start ?? 0,
      'stop': _stop,
      'furthest': _furthest,
      'place': _place,
      'active': parts.fold(0, (a, b) => a + b),
      'twentieths': parts,
      'end': _end,
      'original': _original,
    };
  }

  /// Whole seconds that add up to the whole seconds of all: what rounding down
  /// takes away goes back to the parts that lost most.
  List<int> _seconds() {
    final out = [for (final p in _parts) p.inSeconds];
    final all = _parts.fold(Duration.zero, (a, b) => a + b).inSeconds;
    int rest(int i) => _parts[i].inMicroseconds % Duration.microsecondsPerSecond;
    final order = List.generate(20, (i) => i)..sort((a, b) => rest(b) != rest(a) ? rest(b) - rest(a) : a - b);
    for (final i in order.take(all - out.fold(0, (a, b) => a + b))) {
      out[i]++;
    }
    return out;
  }
}
