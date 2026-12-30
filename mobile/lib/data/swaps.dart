import 'package:papilio/data/disk.dart';
import 'package:papilio/data/events.dart';
import 'package:papilio/data/models.dart';

/// The rows of a morning and the spares that wait behind them.
typedef Rows = ({List<Json> items, List<Json> spares});

/// The titles he swept away today. The server knows them too, but it only says
/// what stands now; to bring one back without a connection, the phone keeps
/// what stood there before and in which row. Begins anew with every morning.
class Swaps {
  Swaps(this._disk) {
    final j = _disk.json(_file);
    if (j is! Json || j['date'] is! String) return;
    try {
      _slots.addAll((j['slots'] as Json).cast<String, int>());
      _order.addAll((j['order'] as List).cast<String>());
      _by.addAll((j['by'] as Json).cast<String, String>());
      _undone.addAll((j['undone'] as Json).cast<String, String>());
      _pieces.addAll((j['pieces'] as Json).cast<String, Json>());
      _came = j['came'] as int;
      _far = j['far'] as int;
      _date = j['date'] as String;
    } on TypeError {
      _clear();
    }
  }

  static const _file = 'swaps.json';
  final Disk _disk;
  String? _date;
  int _came = 0, _far = 0;

  /// What the morning brought before he swept anything: all, and from far away.
  int get came => _came;
  int get far => _far;

  /// The row of the full list each piece stood in, closed rows counted.
  final Map<String, int> _slots = {};

  /// All spares of this morning, in the order they come.
  final List<String> _order = [];

  /// What took the place of a swept piece; empty when the row closed.
  final Map<String, String> _by = {};

  /// For each Undo, by the id of its event, what it took away again.
  final Map<String, String> _undone = {};

  /// The swept pieces themselves.
  final Map<String, Json> _pieces = {};

  Iterable<Json> get pieces => _pieces.values;
  String? by(String piece) => _by[piece];

  void _clear() {
    _date = null;
    _slots.clear();
    _order.clear();
    _by.clear();
    _undone.clear();
    _pieces.clear();
  }

  /// A morning as the server sent it.
  void morning(String date, Rows rows) {
    if (_date != date) {
      _clear();
      _date = date;
      _came = rows.items.length;
      _far = rows.items.where((p) => p['far'] == true).length;
      for (final (i, p) in rows.items.indexed) {
        _slots[p['id'] as String] = i;
      }
    }
    for (final s in rows.spares) {
      if (!_order.contains(s['id'])) _order.add(s['id'] as String);
    }
  }

  void swept(Json piece, String by) {
    final id = piece['id'] as String, slot = _slots[id];
    _by[id] = by;
    _pieces[id] = piece;
    if (by.isNotEmpty && slot != null) _slots[by] = slot;
    _save();
  }

  void undone(Event e) {
    _undone[e.id] = _by.remove(e.about) ?? '';
    _save();
  }

  /// [rows] after one more swap or Undo. One that does not fit them (it is done
  /// already, or of another morning) changes nothing.
  Rows after(Rows rows, Event e) {
    final items = [...rows.items], spares = [...rows.spares];
    final row = items.indexWhere((p) => p['id'] == e.about);
    if (e.value case final String next) {
      if (row < 0) return rows;
      if (next.isEmpty) {
        items.removeAt(row);
      } else {
        final i = spares.indexWhere((p) => p['id'] == next);
        if (i < 0) return rows;
        items[row] = spares.removeAt(i);
      }
      return (items: items, spares: spares);
    }
    final back = _pieces[e.about], by = _undone[e.id];
    if (row >= 0 || back == null || by == null) return rows;
    if (by.isEmpty) {
      final slot = _slots[e.about] ?? items.length;
      final below = items.indexWhere((p) => (_slots[p['id']] ?? -1) > slot);
      items.insert(below < 0 ? items.length : below, back);
    } else {
      final i = items.indexWhere((p) => p['id'] == by);
      if (i < 0) return rows;
      final spare = items[i], place = _order.indexOf(by);
      items[i] = back;
      final behind = spares.indexWhere((p) => _order.indexOf(p['id'] as String) > place);
      spares.insert(behind < 0 ? spares.length : behind, spare);
    }
    return (items: items, spares: spares);
  }

  void _save() {
    try {
      _disk.writeJson(_file, {'date': _date, 'came': _came, 'far': _far, 'slots': _slots, 'order': _order, 'by': _by, 'undone': _undone, 'pieces': _pieces});
    } catch (_) {} // a full disk: until the app ends it is known from memory
  }
}
