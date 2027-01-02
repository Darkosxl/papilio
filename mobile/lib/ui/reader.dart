import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' show AdaptiveTextSelectionToolbar, SelectionArea;
import 'package:flutter/rendering.dart';
import 'package:papilio/data/answer.dart';
import 'package:papilio/data/asking.dart';
import 'package:papilio/data/blocks.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/data/visit.dart';
import 'package:papilio/theme.dart';
import 'package:papilio/ui/ask.dart';
import 'package:papilio/ui/blocks_view.dart';
import 'package:papilio/ui/lengths.dart';
import 'package:papilio/ui/parts.dart';
import 'package:papilio/ui/pdf.dart';
import 'package:papilio/ui/placed_scroll.dart';
import 'package:papilio/ui/prose.dart';
import 'package:papilio/wings/wing.dart';
import 'package:papilio/words.dart';

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.library, required this.id, required this.visit, required this.from, this.onLearn});
  final Library library;
  final String id;

  /// What is written down about this opening.
  final Visit visit;

  /// The place he came from, which is where the arrow leads.
  final String from;

  /// Opens a lesson about this article. Without it the words for that are not there.
  final VoidCallback? onLearn;

  @override
  State<ReaderScreen> createState() => ReaderScreenState();
}

class ReaderScreenState extends State<ReaderScreen> {
  final _scroll = PlacedScroll();
  late final Piece _piece;
  FullPiece? _full;
  bool _waiting = true, _justVoted = false;

  /// The file of a paper that has only a PDF, once it is on the phone.
  String? _pdf;

  /// The shapes of its pages, once it is open.
  List<double>? _shapes;

  /// The slivers: what is above the place he stopped at, and from there on. A
  /// text opened at its top, and a PDF, have nothing in [_above].
  GlobalKey _above = GlobalKey(), _from = GlobalKey(), _below = GlobalKey();

  /// Of the article's parts, not counting the head.
  Lengths _lengths = Lengths(const []);
  List<int> _places = const [];
  int _headCount = 0, _split = 0;

  /// The block or page to open at, as the server counts them; 0 for the top.
  int _at = 0;

  /// The part of the article he jumped to last. The list then begins there.
  int? _jumped;
  final _folds = Folds();
  final _shown = ValueNotifier<PassagePlace?>(null);

  /// The place [show] went to last, for marking it.
  ValueListenable<PassagePlace?> get shown => _shown;
  late final String? _kindBefore;
  bool _asked = false;

  /// The panel for questions, and what is marked in the article now.
  final _side = GlobalKey<AskSideState>();
  String? _marked;
  String? get marked => _marked;
  Timer? _saving;

  @override
  void initState() {
    super.initState();
    _piece = widget.library.piece(widget.id)!;
    _full = widget.library.stored(widget.id);
    _waiting = _full == null || _isPdf;
    _kindBefore = widget.library.history.kind(widget.id);
    _scroll.addListener(_moved);
    _scroll.below = () => _split == 0 ? null : _sliver(_from)?.geometry?.scrollExtent;
    _saving = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!widget.library.front) return; // saved when he left, and nothing has changed
      _measure();
      widget.library.history.save();
    });
    _place();
    _load();
  }

  @override
  void dispose() {
    _saving?.cancel();
    _scroll.dispose();
    _folds.dispose();
    _shown.dispose();
    super.dispose();
  }

  bool get _isPdf => _full?.text == 'pdf' && !_full!.gone && _full!.pdf != null;

  Future<void> _load() async {
    final had = _full, readable = _readable, f = await widget.library.load(widget.id);
    if (!mounted) return;
    if (f != null && (had == null || f.rev != had.rev)) _full = f;
    final pdf = _isPdf ? await widget.library.pdf(_full!) : null;
    if (!mounted) return;
    setState(() {
      _waiting = false;
      _pdf = pdf;
      if (pdf != null || !readable && _readable) {
        _place();
      } else if (_full != had && (_jumped != null || _at > 0 && (!_readable || _at >= _blocks))) {
        _at = 0; // the newer text does not reach to where he stood
        _scroll.goal = () => 0;
      }
      if (_full != had) _jumped = null;
    });
  }

  // ---- where he stands ----

  bool get _readable => _full?.text == 'full' && !_full!.gone;
  double get _inset => MediaQuery.paddingOf(context).top;

  /// How many blocks the server's text has, unknown ones included.
  int get _blocks => (_full?.json['body'] as List? ?? const []).length;

  /// Opens the text where he stopped last. Above that block the list grows
  /// upwards, so nothing before it has to be built to find it. A place that is
  /// not in this article any more means the top: he has not read its end.
  void _place() {
    final place = _piece.place ?? 0, known = _kindBefore == null || _kindBefore == _full?.text;
    _at = place > 0 && known && (_pdf != null || place < _blocks) ? place : 0;
    _scroll.goal = _scroll.hasClients && _scroll.offset != 0 ? () => 0 : null;
    if (_full == null || _at == 0) return;
    if (_readable) {
      _scroll.goal = () => _split == 0 ? null : -_inset;
    } else if (_pdf != null) {
      _scroll.goal = () {
        final shapes = _shapes, head = _sliver(_from)?.geometry?.scrollExtent;
        if (shapes == null || shapes.isEmpty || head == null) return null;
        return _at < shapes.length ? head + _pages(shapes).before(_at) - _inset : 0;
      };
    }
  }

  /// Goes to the words an answer rests on. False when they are not in this text.
  bool show(Passage p) => _full != null && showPlace(p.placeIn(_full!));

  /// Brings a block to the top third of the screen, and opens the appendix it
  /// is in. The list begins anew at that block, so nothing on the way there is
  /// built; for the visit it is as if he had scrolled there.
  bool showPlace(PassagePlace? place) {
    final f = _full;
    if (place == null || f == null || _lengths.count == 0 || !_scroll.hasClients) return false;
    final part = place.at < 0 ? 0 : _lengths.count - f.body.length + place.at;
    if (place.at >= f.body.length || place.at < 0 && f.abstract.isEmpty) return false;
    final fold = place.at < 0 ? null : f.body[place.at], inner = place.innerAt;
    final third = _scroll.position.viewportDimension / 3;
    widget.visit.touched();
    _scroll.jumpTo(_scroll.offset); // a fling ends here
    setState(() {
      _jumped = part;
      // new lists: the old ones would count on from the rows they hold
      _above = GlobalKey();
      _from = GlobalKey();
      _below = GlobalKey();
      _folds.target = fold is Fold && inner != null ? (fold, inner) : null;
      if (_folds.target != null) _folds.turn(fold as Fold, true);
      _scroll.position.correctPixels(-third); // or all from the new beginning to the old offset would be built
      _scroll.goal = () => (_folds.target == null ? 0 : _inFold()) - third;
    });
    _shown.value = place;
    return true;
  }

  /// How far below the top of its appendix the block stands that is looked for.
  double _inFold() {
    final block = _folds.targetKey.currentContext?.findRenderObject();
    if (block is! RenderBox) return 0;
    RenderObject fold = block;
    while (fold.parent != null && fold.parent is! RenderSliverMultiBoxAdaptor) {
      fold = fold.parent!;
    }
    return MatrixUtils.transformPoint(block.getTransformTo(fold), Offset.zero).dy;
  }

  RenderSliver? _sliver(GlobalKey k) => switch (k.currentContext?.findRenderObject()) { final RenderSliver s => s, _ => null };

  Lengths _pages(List<double> shapes) {
    final width = MediaQuery.sizeOf(context).width;
    return Lengths([for (var i = 0; i < shapes.length; i++) PdfPages.height(shapes, i, width)]);
  }

  void _moved() {
    widget.visit.touched();
    _look();
  }

  /// Measures after the next layout.
  void _look() {
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _asked = false;
      if (mounted) _measure();
    });
  }

  void _measure() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final at = _pdf != null ? _inPages() : _readable ? _inText() : null;
    if (at == null) return;
    widget.visit
      ..rev = _full!.rev
      ..kind = _full!.text
      ..stands(at);
  }

  /// All pages have known heights: this is arithmetic.
  Standing? _inPages() {
    final shapes = _shapes, head = _sliver(_from)?.geometry?.scrollExtent;
    if (shapes == null || shapes.isEmpty || head == null) return null;
    final pages = _pages(shapes), above = _scroll.offset - head, high = _scroll.position.viewportDimension;
    double percent(double y) => ((above + y) / pages.total * 100).clamp(0, 100);
    var place = 0;
    while (place < pages.count - 1 && pages.before(place + 1) <= above + _inset + 1) {
      place++;
    }
    return (bottom: percent(high), middle: percent(high / 2), place: place, end: percent(high + 1) > 99.9999);
  }

  /// Looks only at the parts that are built, those near the screen.
  Standing? _inText() {
    if (_lengths.count == 0) return null;
    final rows = [
      ..._built(_above, (i) => _split - 1 - i),
      ..._built(_below, (i) => _split + i),
    ]..sort((a, b) => a.part - b.part);
    if (rows.isEmpty) return null;
    double percent(double y) {
      final row = rows.lastWhere((r) => r.top <= y, orElse: () => rows.first);
      return _lengths.percent(row.part, row.bottom > row.top ? ((y - row.top) / (row.bottom - row.top)).clamp(0, 1) : 1);
    }

    final high = _scroll.position.viewportDimension;
    final top = rows.firstWhere((r) => r.bottom > _inset + 1, orElse: () => rows.last).part;
    return (
      bottom: percent(high),
      middle: percent(high / 2),
      place: _places[top.clamp(0, _places.length - 1)],
      end: percent(high + 1) > 99.9999,
    );
  }

  Iterable<({int part, double top, double bottom})> _built(GlobalKey list, int Function(int) index) sync* {
    final sliver = _sliver(list);
    if (sliver is! RenderSliverMultiBoxAdaptor) return;
    final port = RenderAbstractViewport.of(sliver);
    for (var c = sliver.firstChild; c != null; c = sliver.childAfter(c)) {
      final top = c.localToGlobal(Offset.zero, ancestor: port).dy;
      yield (part: index(sliver.indexOf(c)) - _headCount, top: top, bottom: top + c.size.height);
    }
  }

  /// The lengths of the article's parts, and which block each one is.
  void _know(List<Spaced> parts) {
    final f = _full;
    if (f == null || !_readable || f.body.isEmpty) {
      _lengths = Lengths(const []);
      return;
    }
    final width = MediaQuery.sizeOf(context).width - 52, scale = MediaQuery.textScalerOf(context).scale(17.5) / 17.5;
    final before = parts.length - f.body.length; // the abstract
    _places = [for (var i = 0; i < before; i++) 0, ...f.places];
    _lengths = Lengths([
      for (var i = 0; i < parts.length; i++)
        gapAbove(parts, i) +
            (i >= before
                ? guess(f.body[i - before], width, scale)
                : i == 0
                    ? guess(const Heading(2, [Run('Abstract')]), width, scale)
                    : prose(f.abstract, width, scale)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = 90 + MediaQuery.paddingOf(context).bottom, start = top(context, 50);
    SliverPadding column(double above, double below, List<Widget> parts, {Key? key, Key? list}) => SliverPadding(
        key: key, padding: EdgeInsets.fromLTRB(26, above, 26, below), sliver: SliverList.list(key: list, children: parts));
    final end = [if (!_waiting) SelectionContainer.disabled(child: _verdict())];
    final head = _head(), article = _article();
    final parts = [...head, ...stack([...article, ..._original()]), ...end];
    _know(article);
    _headCount = head.length;
    _split = _startAt();
    _look();
    return Ground(
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => widget.visit.touched(),
        onPointerMove: (_) => widget.visit.touched(),
        onPointerUp: (_) => widget.visit.touched(),
        child: AskSide(
          key: _side,
          talk: widget.library.conversation(widget.id),
          canShow: (p) => _full != null && _lengths.count > 0 && p.placeIn(_full!) != null,
          show: show,
          onTouch: widget.visit.touched,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              _look(); // an appendix was opened, or the text size changed
              return false;
            },
            child: SelectionArea(
              onSelectionChanged: (marked) => _marked = marked?.plainText,
              contextMenuBuilder: (context, region) => AdaptiveTextSelectionToolbar.buttonItems(anchors: region.contextMenuAnchors, buttonItems: _menu(region)),
              child: CustomScrollView(
                controller: _scroll,
                center: _split > 0 ? _from : null,
                slivers: [
                  if (_pdf case final String path) ...[
                    column(start, 0, head, key: _from),
                    PdfPages(
                      path: path,
                      failed: Padding(padding: const EdgeInsets.symmetric(horizontal: 26), child: _line(_noPdf)),
                      onPages: (shapes) => _shapes = shapes,
                    ),
                    column(11, bottom, [...stack(_original()), ...end]),
                  ] else ...[
                    if (_split > 0) column(start, 0, parts.sublist(0, _split).reversed.toList(), list: _above),
                    column(_split > 0 ? 0 : start, bottom, parts.sublist(_split), key: _from, list: _below),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// What the phone offers for marked text, and "Ask" as the last: the panel
  /// opens with the passage quoted. Not for more than a question can carry.
  List<ContextMenuButtonItem> _menu(SelectableRegionState region) {
    final items = [...region.contextMenuButtonItems], marked = _marked?.trim() ?? '';
    if (marked.isEmpty || marked.runes.length > Conversation.longestPassage) return items;
    void open() {
      region.hideToolbar();
      _side.currentState?.open(passage: marked);
    }

    return items..add(ContextMenuButtonItem(label: ask, onPressed: open));
  }

  /// The part his place is at, counted with the head; 0 for the top.
  int _startAt() {
    if (_pdf != null || _lengths.count == 0) return 0;
    if (_jumped case final int part) return _headCount + part;
    if (_at <= 0) return 0;
    return _headCount + math.max(0, _places.lastIndexWhere((p) => p <= _at));
  }

  List<Widget> _head() {
    final p = _full ?? _piece, date = p.date;
    final from = [p.source, if (date != null) p.monthOnly ? monthAndYear(date) : fullDate(date)].where((s) => s.isNotEmpty).join(' · ');
    return [
      SelectionContainer.disabled(child: BackWord(widget.from)),
      const SizedBox(height: 22),
      Text(from.toUpperCase(), semanticsLabel: from, style: kicker),
      const SizedBox(height: 6),
      Semantics(header: true, child: Shaped(p.title, balance: true, style: serif(27, height: 1.17, weight: 500, optical: 28, spacing: -.012))),
      if (p.authors.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(authorLine(p.authors), style: sans(14, height: 1.4, color: ink2)),
      ],
      const SizedBox(height: 30),
    ];
  }

  static const _noPdf = 'The PDF did not come. Try again later, or open the paper at arXiv.';

  Widget _line(String words) => Prose([Run(words)], style: reading);

  /// The author's own words, from the first to the last, and nothing else.
  List<Spaced> _article() {
    final f = _full;
    if (f == null) return [if (!_waiting) Spaced(0, 16, _line('The text is not on this phone yet. It comes when there is a connection.'))];
    if (_isPdf) return [if (!_waiting) Spaced(0, 16, _line(_noPdf))];
    if (f.text != 'full' || f.gone) return const [];
    return [
      if (f.abstract.isNotEmpty) ...[
        const Spaced(34, 10, SectionHead([Run('Abstract')])),
        Spaced(0, 16, Prose(f.abstract, style: reading)),
      ],
      ...BlockBuilder(widget.library, folds: _folds).all(f.body),
    ];
  }

  List<Spaced> _original() {
    if (_waiting) return const [];
    final host = Uri.tryParse(_piece.url)?.host.replaceFirst(RegExp(r'^www\.'), '') ?? 'its page';
    final f = _full, learn = widget.onLearn;
    return [
      if (_piece.url.isNotEmpty)
        Spaced(11, 0, _control(_piece.isPaper ? 'The paper at arXiv' : 'Read it at $host', () {
              widget.visit.original();
              openOutside(_piece.url);
            })),
      // a lesson needs the text, so only where it is kept
      if (learn != null && f != null && !f.gone && (f.text == 'full' || f.text == 'pdf')) Spaced(_piece.url.isEmpty ? 11 : 0, 0, _control(learnThis, learn)),
    ];
  }

  /// A line of its own to tap. 44 high, of which 11 above and below the words
  /// are taken out of the space around it.
  Widget _control(String words, VoidCallback onTap) => SelectionContainer.disabled(
        child: Align(
          alignment: Alignment.centerLeft,
          child: Tap(
            onTap: onTap,
            label: words,
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 11), child: Lined(words, style: sans(15), arrowed: true)),
          ),
        ),
      );

  /// Once, after the last line. The result takes the place of the three words;
  /// Undo brings them back.
  Widget _verdict() => ListenableBuilder(
        listenable: widget.library,
        builder: (context, _) {
          final v = widget.library.piece(widget.id)?.vote;
          return Padding(
            padding: const EdgeInsets.only(top: 43),
            child: Container(
              padding: const EdgeInsets.only(top: 6),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: rule))),
              child: v == null ? _words() : _said(v),
            ),
          );
        },
      );

  void _vote(String? v) {
    _justVoted = v != null;
    widget.library.vote(widget.id, v);
  }

  Widget _words() => Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Your vote',
        child: Wrap(spacing: 28, children: [
          for (final (v, name) in const [('love', 'Love'), ('like', 'Like'), ('no', 'Not for me')])
            Tap(onTap: () => _vote(v), child: _tall(Lined(name, style: sans(17), offset: 5))),
        ]),
      );

  Widget _said(String v) => Semantics(
        liveRegion: true,
        child: Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (v == 'love') Flower(wing: _piece.wing, size: 30, grow: _justVoted),
          _tall(Text(switch (v) { 'love' => 'Planted.', 'like' => 'Resting here today.', _ => 'Flown.' }, style: sans(15, height: 1.4, color: ink2))),
          Tap(onTap: () => _vote(null), child: _tall(Lined('Undo', style: sans(15, height: 1.4)))),
        ]),
      );

  Widget _tall(Widget w) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Align(alignment: Alignment.centerLeft, widthFactor: 1, heightFactor: 1, child: w),
      );
}

/// "← Morning", in the flow at the top.
class BackWord extends StatelessWidget {
  const BackWord(this.to, {super.key});
  final String to;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Transform.translate(
          offset: const Offset(-2, 0),
          child: Tap(
            onTap: () => Navigator.of(context).maybePop(),
            label: 'Back to $to',
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text.rich(arrow(sans(18, color: ink2), left: true), style: sans(18)),
                const SizedBox(width: 8),
                Text(to.toUpperCase(), style: kicker),
              ]),
            ),
          ),
        ),
      );
}
