import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:papilio/data/library.dart';

/// Notes which titles of the morning really stood on the screen: at least half
/// of the row, for at least one second.
class SeenWatch extends StatefulWidget {
  const SeenWatch({super.key, required this.library, required this.on, required this.child});
  final Library library;

  /// Whether the list is what he looks at: no article over it, not the garden.
  final bool on;
  final Widget child;

  @override
  State<SeenWatch> createState() => _SeenWatchState();
}

class _SeenWatchState extends State<SeenWatch> {
  static const _long = Duration(seconds: 1);
  final Map<String, BuildContext> _rows = {};
  final Map<String, Duration> _since = {};
  String? _day;
  Timer? _timer;
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(SeenWatch old) {
    super.didUpdateWidget(old);
    _ask();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// After the next layout, when the rows are where they will be drawn.
  void _ask() {
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _asked = false;
      if (mounted) _look();
    });
  }

  void _look() {
    _timer?.cancel();
    final now = widget.library.phone.ticks(), there = {if (widget.on && widget.library.front) ..._standing()};
    if (_day != widget.library.shownDay) _since.clear(); // a new list begins anew
    _day = widget.library.shownDay;
    _since.removeWhere((id, _) => !there.contains(id));
    Duration? next;
    for (final id in there) {
      final left = _long - (now - _since.putIfAbsent(id, () => now));
      if (left <= Duration.zero) {
        widget.library.saw(id);
      } else if (next == null || left < next) {
        next = left;
      }
    }
    if (next != null) _timer = Timer(next, _look);
  }

  Iterable<String> _standing() sync* {
    final frame = context.findRenderObject();
    if (frame is! RenderBox || !frame.hasSize) return;
    final top = MediaQuery.paddingOf(context).top; // behind the clock nothing is seen
    for (final MapEntry(key: id, value: row) in _rows.entries) {
      if (widget.library.sawAlready(id)) continue;
      final box = row.findRenderObject();
      if (box is! RenderBox || !box.hasSize || box.size.height <= 0) continue;
      final y = box.localToGlobal(Offset.zero, ancestor: frame).dy;
      final shown = (y + box.size.height).clamp(top, frame.size.height) - y.clamp(top, frame.size.height);
      if (shown * 2 >= box.size.height) yield id;
    }
  }

  @override
  Widget build(BuildContext context) => NotificationListener<Notification>(
        onNotification: (n) {
          if (n is ScrollUpdateNotification || n is ScrollMetricsNotification) _ask();
          return false;
        },
        child: widget.child,
      );
}

/// One row that a [SeenWatch] above it looks at.
class SeenRow extends StatefulWidget {
  SeenRow(this.id, {required this.child}) : super(key: ValueKey(id));
  final String id;
  final Widget child;

  @override
  State<SeenRow> createState() => _SeenRowState();
}

class _SeenRowState extends State<SeenRow> {
  _SeenWatchState? _watch;

  @override
  void initState() {
    super.initState();
    _watch = context.findAncestorStateOfType<_SeenWatchState>();
    _watch?._rows[widget.id] = context;
  }

  @override
  void dispose() {
    if (_watch?._rows[widget.id] == context) _watch!._rows.remove(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
