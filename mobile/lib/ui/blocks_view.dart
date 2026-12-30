import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:papilio/data/blocks.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/theme.dart';
import 'package:papilio/ui/grid.dart';
import 'package:papilio/ui/prose.dart';

/// A widget with the space it asks for above and below. Neighbours share the
/// larger of the two, as margins do on the page.
class Spaced {
  const Spaced(this.above, this.below, this.child);
  final double above, below;
  final Widget child;
}

List<Widget> stack(List<Spaced> parts, {bool first = true}) {
  final out = <Widget>[];
  for (final (i, p) in parts.indexed) {
    out.add(Padding(padding: EdgeInsets.only(top: i == 0 && !first ? p.above : gapAbove(parts, i)), child: p.child));
  }
  return out;
}

double gapAbove(List<Spaced> parts, int i) => i == 0 ? 0 : math.max(parts[i - 1].below, parts[i].above);

/// The small-caps heading with a hairline over it.
class SectionHead extends StatelessWidget {
  const SectionHead(this.text, {super.key});
  final Inline text;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.only(top: 16),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: rule))),
        child: Semantics(header: true, child: Prose(text, style: label.copyWith(height: 1.445), caps: true)),
      );
}

final _aside = sans(14, height: 1.4, color: ink2);

/// Which appendices of a text are open, for opening one from outside.
class Folds extends ChangeNotifier {
  final Set<Fold> _open = {};
  bool isOpen(Fold f) => _open.contains(f);

  void turn(Fold f, bool open) {
    if (open ? _open.add(f) : _open.remove(f)) notifyListeners();
  }

  /// The block inside a fold that is looked for, and the key it then has.
  (Fold, int)? target;
  final targetKey = GlobalKey();
}

class BlockBuilder {
  const BlockBuilder(this.library, {this.style, this.folds});
  final Folds? folds;
  final Library library;
  final TextStyle? style;

  TextStyle get _text => style ?? reading;

  List<Spaced> all(List<Block> blocks) => [
        for (final (i, b) in blocks.indexed)
          if (b is Fold && i > 0 && blocks[i - 1] is Fold) Spaced(4, 0, FoldView(this, b)) else one(b), // appendices stand together
      ];

  Spaced one(Block b) => switch (b) {
        Heading(level: 2) => Spaced(34, 10, SectionHead(b.text)),
        Heading(level: 3) => Spaced(28, 8, _head(b.text, serif(17.5, height: 1.35, weight: 600))),
        Heading() => Spaced(22, 6, _head(b.text, serif(17.5, height: 1.35, weight: 500).copyWith(fontStyle: FontStyle.italic))),
        Paragraph() => Spaced(0, 16, Prose(b.text, style: _text)),
        ListBlock() => Spaced(0, 16, _list(b)),
        Quote() => Spaced(6, 20, _quote(b)),
        Code() => Spaced(6, 22, _code(b)),
        Formula() => Spaced(6, 22, _formula(b)),
        Figure() => Spaced(14, 28, _figure(b)),
        TableBlock() => Spaced(14, 28, _table(b)),
        Rule() => const Spaced(28, 28, Center(child: SizedBox(width: 56, height: 1, child: ColoredBox(color: ink3)))),
        Fold() => Spaced(28, 0, FoldView(this, b)),
        Notes() => Spaced(34, 16, _notes(b)),
      };

  Widget _head(Inline t, TextStyle s) => Semantics(header: true, child: Prose(t, style: s));

  Widget _list(ListBlock l) => Builder(builder: (context) {
        final last = '${l.start + l.items.length - 1}'.length;
        final indent = MediaQuery.textScalerOf(context).scale(l.ordered ? 14.0 + 10 * last : 20);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, item) in l.items.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 7),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: indent, child: Text(l.ordered ? '${l.start + i}.' : '•', style: _text.copyWith(color: ink2))),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: stack(_tight(all(item))))),
              ]),
            ),
        ]);
      });

  // inside a list the paragraphs stand closer
  List<Spaced> _tight(List<Spaced> parts) => [for (final p in parts) Spaced(math.min(p.above, 7), math.min(p.below, 7), p.child)];

  Widget _quote(Quote q) => Container(
        padding: const EdgeInsets.only(left: 18),
        decoration: const BoxDecoration(border: Border(left: BorderSide(color: ink3))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: stack(all(q.blocks))),
      );

  Widget _code(Code c) => Container(
        decoration: const BoxDecoration(border: Border.symmetric(horizontal: BorderSide(color: rule))),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(c.text.trimRight(), softWrap: false, style: mono(_text, 13 / 17.5).copyWith(height: 1.5)),
        ),
      );

  Widget _formula(Formula f) => LayoutBuilder(
        builder: (context, box) => Row(children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: box.maxWidth),
                  child: Center(child: formula(f.tex, f.alt, _text, MathStyle.display)),
                ),
              ),
            ),
          ),
          if (f.label != null) Padding(padding: const EdgeInsets.only(left: 12), child: Text(f.label!, style: _aside)),
        ]),
      );

  Widget? _caption(String? name, Inline text) {
    if (name == null && text.isEmpty) return null;
    return Prose(text, style: _aside, lead: name == null ? null : '$name.');
  }

  Widget _figure(Figure f) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, p) in f.images.indexed)
          Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 8), child: PictureView(library, p, key: ValueKey(p.src))),
        if (_caption(f.label, f.caption) case final Widget c) Padding(padding: const EdgeInsets.only(top: 10), child: c),
      ]);

  Widget _table(TableBlock t) {
    // where each cell stands, once the spans before and above it are counted
    final taken = <(int, int)>{}, cells = <Widget>[];
    final body = sans(14, height: 1.35);
    for (final (r, row) in t.rows.indexed) {
      var col = 0;
      for (final c in row) {
        while (taken.contains((r, col))) {
          col++;
        }
        final rows = math.min(c.rows, t.rows.length - r);
        for (var y = r; y < r + rows; y++) {
          for (var x = col; x < col + c.cols; x++) {
            taken.add((y, x));
          }
        }
        cells.add(GridCell(
          row: r,
          column: col,
          rows: rows,
          columns: c.cols,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 7, 18, 7),
            child: Prose(c.text, style: c.head ? heavier(body, 500) : body),
          ),
        ));
        col += c.cols;
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_caption(t.label, t.caption) case final Widget c) Padding(padding: const EdgeInsets.only(bottom: 10), child: c),
      Builder(
        builder: (context) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Grid(maxColumn: MediaQuery.textScalerOf(context).scale(210), line: rule, children: cells),
        ),
      ),
    ]);
  }

  Widget _notes(Notes n) => Container(
        padding: const EdgeInsets.only(top: 16),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: rule))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, note) in n.items.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: Prose([Run('${note.number}  '), ...note.text], style: serif(14.5, height: 1.5, color: ink2, oldNumbers: true)),
            ),
        ]),
      );
}

/// An appendix: its title as one line, which opens in place and closes again.
class FoldView extends StatefulWidget {
  const FoldView(this.builder, this.fold, {super.key});
  final BlockBuilder builder;
  final Fold fold;

  @override
  State<FoldView> createState() => _FoldViewState();
}

class _FoldViewState extends State<FoldView> with AutomaticKeepAliveClientMixin {
  late final Folds _folds = widget.builder.folds ?? Folds();
  bool get _open => _folds.isOpen(widget.fold);

  @override
  bool get wantKeepAlive => _open; // stays open when he scrolls on

  @override
  void initState() {
    super.initState();
    _folds.addListener(_turned);
  }

  @override
  void dispose() {
    _folds.removeListener(_turned);
    super.dispose();
  }

  void _turn() => _folds.turn(widget.fold, !_open);

  void _turned() {
    setState(() {});
    updateKeepAlive();
  }

  List<Widget> _inside() {
    final parts = stack(widget.builder.all(widget.fold.blocks));
    if (_folds.target case (final f, final i) when f == widget.fold && i < parts.length) {
      parts[i] = KeyedSubtree(key: _folds.targetKey, child: parts[i]);
    }
    return parts;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SelectionContainer.disabled(
        child: Semantics(
          button: true,
          expanded: _open,
          label: plain(widget.fold.title),
          excludeSemantics: true,
          onTap: _turn,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _turn,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: rule))),
              child: Row(children: [
                Expanded(child: Prose(widget.fold.title, style: label.copyWith(height: 1.445), caps: true)),
                const SizedBox(width: 16),
                Text(_open ? '−' : '+', style: sans(18, color: ink2)),
              ]),
            ),
          ),
        ),
      ),
      if (_open) Padding(padding: const EdgeInsets.only(top: 8, bottom: 16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _inside())),
    ]);
  }
}

/// A picture of the text, from the phone or through the API. Its place is kept
/// free while it comes, so nothing jumps.
class PictureView extends StatefulWidget {
  const PictureView(this.library, this.picture, {super.key});
  final Library library;
  final Picture picture;

  @override
  State<PictureView> createState() => _PictureViewState();
}

class _PictureViewState extends State<PictureView> {
  Uint8List? _bytes;
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    _bytes = widget.library.pictureNow(widget.picture.src);
    if (_bytes == null) _fetch();
  }

  Future<void> _fetch() async {
    final b = await widget.library.picture(widget.picture.src);
    if (mounted) setState(() => b == null ? _missing = true : _bytes = b);
  }

  Widget _instead() => Text(widget.picture.alt ?? 'This picture is not on this phone yet.', style: _aside);

  @override
  Widget build(BuildContext context) {
    final p = widget.picture;
    if (_missing) return _instead();
    final Widget image = _bytes == null
        ? const SizedBox()
        : Image.memory(_bytes!, fit: BoxFit.contain, gaplessPlayback: true, semanticLabel: p.alt ?? 'Picture', errorBuilder: (_, _, _) => _instead());
    if (p.width == null || p.height == null) return image;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: p.width!),
        child: AspectRatio(aspectRatio: p.width! / p.height!, child: image),
      ),
    );
  }
}
