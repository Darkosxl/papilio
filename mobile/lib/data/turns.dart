import 'dart:io';
import 'dart:math' as math;

import 'package:papilio/data/api.dart';

/// Which of the waiting records go together in the next call. Those whose calls
/// failed least go first, so one that always fails stands behind all others and
/// never holds them up. Each failure halves the number that goes together, down
/// to one alone. Forgotten with the app.
class Turns {
  static const most = 200;
  final Map<String, int> _failed = {};

  /// [ids] in the order they wait. [grown] makes the number larger again while
  /// calls succeed. [chained]: records that build on one another, so that none
  /// of them may go before an earlier one; a later one counts as failed as often.
  Set<String> next(Iterable<String> ids, {int grown = 1, Set<String> chained = const {}}) {
    if (ids.isEmpty) return const {};
    final counts = <String, int>{};
    var chain = 0;
    for (final id in ids) {
      final n = _failed[id] ?? 0;
      counts[id] = chained.contains(id) ? chain = math.max(chain, n) : n;
    }
    int failed(String id) => counts[id]!;
    final least = ids.map(failed).reduce(math.min);
    return ids.where((id) => failed(id) == least).take(math.min(most, math.max(1, most >> math.min(least, 30)) * grown)).toSet();
  }

  void answered(Iterable<String> ids) => ids.forEach(_failed.remove);

  /// A call with these did not succeed. Without a connection, or with a refused
  /// key, it is nobody's fault.
  void failed(Iterable<String> ids, Object why) {
    if (why is SocketException || why is ApiError && why.status == 401) return;
    for (final id in ids) {
      _failed.update(id, (n) => n + 1, ifAbsent: () => 1);
    }
  }
}
