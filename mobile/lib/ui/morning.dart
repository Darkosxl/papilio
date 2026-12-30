import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/theme.dart';
import 'package:papilio/ui/parts.dart';
import 'package:papilio/ui/seen.dart';
import 'package:papilio/wings/wing.dart';
import 'package:papilio/words.dart';

class MorningScreen extends StatefulWidget {
  const MorningScreen({super.key, required this.library, required this.scroll, required this.onOpen, this.stillClosed});

  final Library library;
  final ScrollController scroll;
  final void Function(Piece) onOpen;

  /// The piece he has just come from: its wings wait for him to be back.
  final String? stillClosed;

  @override
  State<MorningScreen> createState() => _MorningState();
}

class _MorningState extends State<MorningScreen> {
  /// How long Undo stands on the row that took a title's place.
  static const _undoFor = Duration(seconds: 6);

  /// The place in the list a title stands in. What comes for a title that was
  /// swept away takes its place, so the row can turn from one into the other.
  final Map<String, Key> _places = {};
  int _made = 0;

  /// The title swept away last and what stands for it, while Undo is there.
  ({String swept, String by})? _undo;
  Timer? _undoEnds;

  Library get library => widget.library;

  @override
  void dispose() {
    _undoEnds?.cancel();
    super.dispose();
  }

  Key _place(String id) => _places[id] ??= ValueKey('row ${_made++}');

  bool _sweep(String id) {
    final place = _place(id);
    if (!library.swap(id)) return false;
    final by = library.swaps.by(id) ?? '';
    _undoEnds?.cancel();
    if (by.isNotEmpty) {
      _places[by] = place;
      _undoEnds = Timer(_undoFor, () {
        if (mounted) setState(() => _undo = null);
      });
    }
    setState(() => _undo = by.isEmpty ? null : (swept: id, by: by));
    return true;
  }

  void _back() {
    final u = _undo;
    if (u == null) return;
    _undoEnds?.cancel();
    setState(() => _undo = null);
    library.undoSwap(u.swept);
  }

  @override
  Widget build(BuildContext context) {
    final m = library.morning;
    return CustomScrollView(
      controller: widget.scroll,
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
          sliver: CupertinoSliverRefreshControl(onRefresh: library.refresh),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, top(context, 58) - MediaQuery.paddingOf(context).top, 22, 34),
          sliver: SliverToBoxAdapter(child: _day(m)),
        ),
      ],
    );
  }

  Widget _day(Morning? m) {
    if (m == null) {
      return _head(PageHead(line: library.offline ? 'No connection yet. Pull down to try again.' : null));
    }
    final late = m.ready ? null : (m.note?.trim().isNotEmpty ?? false) ? m.note : notReadyLine(m.readyAt, library.now());
    final date = m.date;
    if (date == null) return _head(PageHead(line: late ?? countLine(0, 0)));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _head(PageHead(
        kick: weekday(date),
        title: dayAndMonth(date),
        line: countLine(m.came, m.far),
        after: late,
      )),
      const SizedBox(height: 16),
      ..._rows(m.items),
      Padding(
        padding: const EdgeInsets.only(left: 62, top: 26),
        child: Text('That is all for today.', style: sans(15, color: ink2)),
      ),
    ]);
  }

  List<Widget> _rows(List<Piece> items) {
    final can = library.canSwap, closes = !library.spareWaits, taken = <Key>{};
    return [
      for (final p in items)
        _Swipe(
          // never two rows in one place, whatever the server says stands where
          key: taken.add(_place(p.id)) ? _place(p.id) : _places[p.id] = ValueKey('row ${_made++}'),
          piece: p,
          open: p.read && p.id != widget.stillClosed,
          onTap: () => widget.onOpen(p),
          onSweep: can ? () => _sweep(p.id) : null,
          closes: closes,
          onUndo: _undo?.by == p.id && library.canUndoSwap(_undo!.swept) ? _back : null,
        ),
    ];
  }

  // The marks reach 6 further out than the page's margin; the head does not.
  Widget _head(Widget w) => Padding(padding: const EdgeInsets.only(left: 6), child: w);
}

/// Whether these words need no more than so many lines at this width and text size.
bool _fits(BuildContext context, String words, TextStyle style, double width, int lines) {
  final t = TextPainter(
    text: TextSpan(text: words, style: style),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: TextDirection.ltr,
    maxLines: lines,
  )..layout(maxWidth: width);
  final fits = !t.didExceedMaxLines;
  t.dispose();
  return fits;
}

enum _Moving { no, back, turning, closing }

/// One place in the list. A finger moving left takes the title along; let go
/// far enough, or with a flick, it leaves and the next best stands there.
class _Swipe extends StatefulWidget {
  const _Swipe({
    super.key,
    required this.piece,
    required this.open,
    required this.onTap,
    required this.onSweep,
    required this.closes,
    required this.onUndo,
  });
  final Piece piece;
  final bool open;
  final VoidCallback onTap;

  /// Null where titles cannot be swept away. False: it did not happen.
  final bool Function()? onSweep;

  /// No other title waits: the row closes.
  final bool closes;

  /// Not null while this row has taken another's place and it can come back.
  final VoidCallback? onUndo;

  @override
  State<_Swipe> createState() => _SwipeState();
}

class _SwipeState extends State<_Swipe> with SingleTickerProviderStateMixin {
  /// As drawn: at this distance the row has faded as far as it does.
  static const _far = 168.0, _faint = .42;
  static const _turn = Duration(milliseconds: 200), _close = Duration(milliseconds: 320);

  late final _run = AnimationController(vsync: this, duration: _turn)..addListener(() => setState(() {}));
  _Moving _moving = _Moving.no;

  /// How far the finger has taken it, and where it stood when it was let go.
  double _dx = 0, _from = 0;

  /// The title that goes while the new one comes.
  Piece? _leaving;
  bool _slides = false, _swept = false;

  bool get _still => MediaQuery.disableAnimationsOf(context);
  static double _ink(double dx) => 1 - (1 - _faint) * (dx.abs() / _far).clamp(0, 1);

  @override
  void didUpdateWidget(_Swipe old) {
    super.didUpdateWidget(old);
    if (old.piece.id == widget.piece.id) return;
    // another title stands here now: swept by him, brought back, or the server's word
    if (!_swept) {
      _from = 0;
      _slides = false;
    }
    _swept = false;
    _dx = 0;
    if (_still) {
      _settle();
      return;
    }
    _leaving = old.piece;
    _moving = _Moving.turning;
    _run
      ..duration = _turn
      ..forward(from: 0).whenCompleteOrCancel(_settle);
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  void _settle() {
    if (!mounted) return;
    setState(() {
      _moving = _Moving.no;
      _leaving = null;
      _dx = _from = 0;
    });
  }

  void _start(DragStartDetails d) {
    if (_moving != _Moving.back) return;
    // caught on its way back
    _dx = _from * (1 - Curves.easeOut.transform(_run.value));
    _moving = _Moving.no;
    _run.stop();
  }

  void _update(DragUpdateDetails d) {
    if (_moving != _Moving.no) return;
    setState(() => _dx = math.min(0, _dx + d.delta.dx));
  }

  void _end(DragEndDetails d) {
    if (_moving != _Moving.no) return;
    final flicked = (d.primaryVelocity ?? 0) < -700 && _dx < -12;
    if (flicked || _dx < -context.size!.width / 4) return _sweep();
    _from = _dx;
    _dx = 0;
    if (_still || _from == 0) return _settle();
    _moving = _Moving.back;
    _run
      ..duration = _turn
      ..forward(from: 0).whenCompleteOrCancel(() {
        if (_moving == _Moving.back) _settle();
      });
  }

  /// It goes. With no other title waiting, the row closes first and then is
  /// taken from the list, so nothing below it jumps.
  void _sweep() {
    final sweep = widget.onSweep;
    if (sweep == null || _moving == _Moving.turning || _moving == _Moving.closing) return;
    _from = _dx;
    if (widget.closes && !_still) {
      setState(() => _moving = _Moving.closing);
      _run
        ..duration = _close
        ..forward(from: 0).whenCompleteOrCancel(() {
          if (mounted && !sweep()) _settle();
        });
      return;
    }
    _slides = _swept = true;
    if (!sweep()) {
      _swept = false;
      _settle();
    }
  }

  Widget _row(Piece p, {required bool live}) => _Row(
        p,
        open: live ? widget.open : p.read,
        onTap: live ? widget.onTap : null,
        onUndo: live ? widget.onUndo : null,
        onSweep: live && widget.onSweep != null ? _sweep : null,
      );

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width, t = Curves.easeOut.transform(_run.value);
    var dx = _dx, ink = _ink(_dx), high = 1.0;
    switch (_moving) {
      case _Moving.no:
        break;
      case _Moving.back:
        dx = _from * (1 - t);
        ink = _ink(dx);
      case _Moving.turning:
        dx = 0;
        ink = t;
      case _Moving.closing:
        final out = (t * 2).clamp(0.0, 1.0);
        dx = _from + (-width - _from) * out;
        ink = _ink(_from) * (1 - out);
        high = 1 - (t * 2 - 1).clamp(0.0, 1.0);
    }
    final can = widget.onSweep != null;
    return GestureDetector(
      excludeFromSemantics: true, // for someone who cannot see it the row has this by name
      onHorizontalDragStart: can ? _start : null,
      onHorizontalDragUpdate: can ? _update : null,
      onHorizontalDragEnd: can ? _end : null,
      child: _Glide(
        // a row that turns into another glides to its new height
        turns: _moving == _Moving.turning,
        t: t,
        child: ClipRect(
          clipBehavior: high < 1 ? Clip.hardEdge : Clip.none,
          child: Align(
            alignment: Alignment.topLeft,
            heightFactor: high,
            child: Stack(clipBehavior: Clip.none, children: [
              Transform.translate(
                offset: Offset(dx, 0),
                child: Opacity(opacity: ink, child: SeenRow(widget.piece.id, child: _row(widget.piece, live: true))),
              ),
              if (_leaving case final Piece gone)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: Transform.translate(
                        offset: Offset(_slides ? _from + (-width - _from) * t : 0, 0),
                        child: Opacity(opacity: _ink(_from) * (1 - t), child: _row(gone, live: false)),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// As high as its child. While the child [turns] into another, it glides
/// from the height it had to the new one.
class _Glide extends SingleChildRenderObjectWidget {
  const _Glide({required this.turns, required this.t, super.child});
  final bool turns;
  final double t;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlide(turns, t);

  @override
  void updateRenderObject(BuildContext context, _RenderGlide r) => r.set(turns, t);
}

class _RenderGlide extends RenderProxyBox {
  _RenderGlide(this._turns, this._t);
  bool _turns;
  double _t;
  double? _from, _high;

  void set(bool turns, double t) {
    if (turns == _turns && t == _t) return;
    if (turns != _turns) _from = turns ? _high : null;
    _turns = turns;
    _t = t;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    child!.layout(constraints, parentUsesSize: true);
    final high = child!.size.height, from = _from;
    if (!_turns) _high = high;
    size = constraints.constrain(Size(child!.size.width, from == null ? high : from + (high - from) * _t));
  }

  // On the way, what is higher than the row yet is cut off below; to the sides
  // a title may leave freely.
  @override
  void paint(PaintingContext context, Offset offset) {
    if (_from == null) return super.paint(context, offset);
    context.pushClipRect(needsCompositing, offset, Rect.fromLTRB(-10000, -10000, 10000, size.height), super.paint);
  }
}

class _Row extends StatelessWidget {
  const _Row(this.piece, {required this.open, required this.onTap, this.onUndo, this.onSweep});
  final Piece piece;
  final bool open;
  final VoidCallback? onTap, onUndo, onSweep;

  static final _undoStyle = sans(14, height: 1.34);

  @override
  Widget build(BuildContext context) {
    final p = piece, gone = p.vote == 'no', loved = p.vote == 'love', line = gone ? null : p.line;
    return Tap(
      onTap: onTap,
      label: [
        if (p.far) 'From far away',
        p.title,
        ?line,
        p.meta,
        if (p.begun case final String b) '$b read',
        p.read ? 'Read' : 'Not read yet',
        if (loved) 'Loved',
        if (gone) 'Not for me',
      ].join('. '),
      actions: {'Swap for another': ?onSweep, 'Undo': ?onUndo},
      child: Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 11),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 62,
            child: Column(children: [
              const SizedBox(height: 1),
              if (!gone) Butterfly(key: ValueKey(p.id), wing: p.wing, open: open),
              if (loved) Padding(padding: const EdgeInsets.only(top: 7), child: Flower(wing: p.wing, size: 17, cut: 2.4)),
            ]),
          ),
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              final style = sans(14, height: 1.34, color: gone ? ink3 : ink2);
              final own = fitted(line, p.cuts, (s) => _fits(context, s, style, box.maxWidth, 2));
              final caps = small.copyWith(height: 1.34);
              final about = [p.meta, ?p.begun].where((s) => s.isNotEmpty).join(' · ').toUpperCase().replaceAll(' ', '\u00A0');
              // only where they are too long for one line may the percent go below
              final words = p.begun == null || _fits(context, about, caps, box.maxWidth, 1) ? about : about.replaceFirst(RegExp('\u00A0(?=\\d+\u00A0%\$)'), ' ');
              final lines = TextSpan(style: style, children: [
                if (own != null) ...[
                  TextSpan(text: own),
                  const TextSpan(text: ' ', style: TextStyle(letterSpacing: 3)),
                ],
                // source and length stay on one line
                TextSpan(text: words, style: caps),
              ]);
              final column = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (p.far)
                  Padding(
                    padding: const EdgeInsets.only(top: 1, bottom: 3),
                    child: Text('FROM FAR AWAY', style: heavier(small, 500).copyWith(color: ink)),
                  ),
                Shaped(p.title, style: gone ? heavier(rowTitle, 400).copyWith(color: ink3) : rowTitle),
                const SizedBox(height: 3),
                Text.rich(lines),
              ]);
              if (onUndo == null) return column;
              return Stack(clipBehavior: Clip.none, children: [column, _undo(context, lines, box.maxWidth)]);
            }),
          ),
        ]),
      ),
    );
  }

  /// "Undo" after source and length, on their line. It is laid over the row,
  /// so the row is the same with and without it and nothing moves when it
  /// comes or goes. Where that line is full it stands at its end.
  Widget _undo(BuildContext context, TextSpan lines, double width) {
    const gap = 14.0, least = 44.0;
    final scaler = MediaQuery.textScalerOf(context);
    final t = TextPainter(text: lines, textScaler: scaler, textDirection: TextDirection.ltr)..layout(maxWidth: width);
    final u = TextPainter(text: TextSpan(text: 'Undo', style: _undoStyle), textScaler: scaler, textDirection: TextDirection.ltr)..layout();
    final last = t.computeLineMetrics().last;
    final after = last.left + last.width + gap, full = after + u.width > width;
    final left = full ? width - u.width : after;
    // the two words stand on one line: their baselines meet
    final below = t.height - last.baseline - (u.height - u.computeDistanceToActualBaseline(TextBaseline.alphabetic));
    final high = u.height;
    t.dispose();
    u.dispose();
    return Positioned(
      left: left - gap,
      bottom: below,
      child: Tap(
        onTap: onUndo,
        child: Padding(
          padding: EdgeInsets.only(top: math.max(0, least - high)),
          child: ColoredBox(
            color: full ? ground : const Color(0x00000000),
            child: Padding(padding: const EdgeInsets.only(left: gap), child: Lined('Undo', style: _undoStyle)),
          ),
        ),
      ),
    );
  }
}
