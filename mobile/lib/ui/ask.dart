import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart' show SelectionArea;
import 'package:flutter/rendering.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:papilio/data/answer.dart';
import 'package:papilio/data/asking.dart';
import 'package:papilio/data/blocks.dart';
import 'package:papilio/theme.dart';
import 'package:papilio/ui/parts.dart';
import 'package:papilio/ui/prose.dart';
import 'package:papilio/words.dart';

/// An article with the panel for questions at its right. Closed, all there is
/// of it is a small mark at the edge. It opens by a tap on the mark or a pull
/// from the edge, over most of the width; the article stays where it is.
class AskSide extends StatefulWidget {
  const AskSide({super.key, required this.talk, required this.canShow, required this.show, required this.child, this.onTouch});
  final Conversation talk;

  /// Whether the words an answer rests on can be gone to in the article.
  final bool Function(Passage) canShow;
  final void Function(Passage) show;

  /// He does something here; typing is not seen as a touch otherwise.
  final VoidCallback? onTouch;
  final Widget child;

  @override
  State<AskSide> createState() => AskSideState();
}

class AskSideState extends State<AskSide> with SingleTickerProviderStateMixin {
  /// How much of the width the panel takes, and how near the right edge a pull
  /// must begin. The text of an article keeps further from the edge than that.
  static const share = .84, edge = 20.0;

  late final _slide = AnimationController(vsync: this, duration: const Duration(milliseconds: 250))..addListener(_slid);
  final _words = TextEditingController(), _focus = FocusNode(), _scroll = ScrollController();
  final _last = GlobalKey();
  bool _open = false, _there = false, _asked = false;

  /// Whether the newest question is kept in sight while its answer comes.
  bool _follows = true;

  /// What he marked in the article for his next question.
  String? _marked;

  bool get isOpen => _open;
  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    widget.talk.addListener(_said);
  }

  @override
  void didUpdateWidget(AskSide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.talk == widget.talk) return;
    oldWidget.talk.removeListener(_said);
    widget.talk.addListener(_said);
  }

  @override
  void dispose() {
    widget.talk.removeListener(_said);
    _slide.dispose();
    _words.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _slid() {
    final there = _slide.value > 0;
    if (there != _there) setState(() => _there = there);
  }

  void _said() {
    if (!mounted) return;
    setState(() {});
    if (_follows) _toLast();
  }

  /// Opens the panel; with a [passage], that is quoted for his next question.
  void open({String? passage}) {
    final marked = passage?.trim() ?? '';
    setState(() {
      _open = _follows = true;
      if (marked.isNotEmpty) _marked = marked;
    });
    if (!_asked) {
      _asked = true;
      unawaited(widget.talk.refresh()); // what he asked from elsewhere, and an answer that was coming
    }
    // an empty panel is for typing; one with a conversation is first for reading
    if (widget.talk.questions.isEmpty || _marked != null) _focus.requestFocus();
    if (_still) {
      _slide.value = 1;
    } else {
      _slide.animateTo(1, curve: Curves.easeOutCubic);
    }
    _toLast();
  }

  void close() {
    _focus.unfocus();
    setState(() {
      _open = false;
      _marked = null;
    });
    if (_still) {
      _slide.value = 0;
    } else {
      _slide.animateBack(0, curve: Curves.easeOutCubic);
    }
  }

  /// How far in the panel stood when a finger began to move it. The moves
  /// count from where the finger went down, so a swipe that the phone tells
  /// of in one piece is not lost on the way to being known as one.
  double _from = 0;

  void _held(DragStartDetails d) => _from = _slide.value;

  void _pulled(DragUpdateDetails d) {
    widget.onTouch?.call();
    _slide.value -= d.delta.dx / (context.size!.width * share);
  }

  /// Let go: a flick decides by its direction. Without one, a quarter of the
  /// way is enough to open or to close; less, and it goes back where it was.
  void _let(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0, moved = _slide.value - _from;
    if (v.abs() > 300 ? v < 0 : moved.abs() > .25 ? moved > 0 : _from > .5) {
      open();
    } else {
      close();
    }
  }

  void _ask(String words) {
    if (widget.talk.ask(words, passage: _marked) == null) return;
    widget.onTouch?.call();
    _words.clear();
    setState(() {
      _marked = null;
      _follows = true;
    });
    _toLast();
  }

  /// Brings the newest question into sight: the end of the conversation, but
  /// never so far that the question itself has left at the top, so a long
  /// answer is read from its beginning while it comes.
  void _toLast() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        final p = _scroll.position;
        var to = p.maxScrollExtent;
        final box = _last.currentContext?.findRenderObject();
        if (box != null) to = math.min(to, RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset - _above);
        if ((to - p.pixels).abs() > .5) _scroll.jumpTo(to.clamp(p.minScrollExtent, p.maxScrollExtent));
      });

  double get _above => top(context, 62);

  @override
  Widget build(BuildContext context) {
    final drag = (onStart: _held, onUpdate: _pulled, onEnd: _let);
    return PopScope(
      // with the panel open, the way back leads to the article first
      canPop: !_open,
      onPopInvokedWithResult: (popped, _) => popped ? null : close(),
      child: LayoutBuilder(
        builder: (context, box) => Stack(fit: StackFit.expand, children: [
          widget.child,
          Positioned(top: 0, bottom: 0, right: 0, child: Center(child: _mark())),
          // the outer strip, where no text stands: a pull to the left opens
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: edge,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              excludeFromSemantics: true,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: drag.onStart,
              onHorizontalDragUpdate: drag.onUpdate,
              onHorizontalDragEnd: drag.onEnd,
            ),
          ),
          if (_open || _there) ...[
            // what is left of the article beside the panel: a tap or a swipe closes
            Positioned.fill(
              child: Semantics(
                button: true,
                label: 'Back to the article',
                onTap: close,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  dragStartBehavior: DragStartBehavior.down,
                  onTap: close,
                  onHorizontalDragStart: drag.onStart,
                  onHorizontalDragUpdate: drag.onUpdate,
                  onHorizontalDragEnd: drag.onEnd,
                ),
              ),
            ),
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: box.maxWidth * share,
              child: AnimatedBuilder(
                animation: _slide,
                builder: (context, panel) => FractionalTranslation(translation: Offset(1 - _slide.value, 0), child: panel),
                child: _panel(context),
              ),
            ),
          ],
        ]),
      ),
    );
  }

  /// The one trace of the panel on a closed article. It lets everything
  /// through to the text under it, which can still be marked there.
  Widget _mark() => Semantics(
        button: true,
        label: ask,
        onTap: open,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          excludeFromSemantics: true,
          onTap: open,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 7),
                child: ExcludeSemantics(child: Text('\u2039', textScaler: TextScaler.noScaling, style: sans(22, height: 1, color: ink3))),
              ),
            ),
          ),
        ),
      );

  /// How much of the screen the keyboard takes.
  double _keys = 0;

  Widget _panel(BuildContext context) {
    final keys = MediaQuery.viewInsetsOf(context).bottom, asks = widget.talk.questions;
    if (keys != _keys) {
      _keys = keys;
      // the keyboard comes or goes: what he was looking at stays in sight above the field
      if (_follows) _toLast();
    }
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: ground,
        border: Border(left: BorderSide(color: rule)),
        boxShadow: [BoxShadow(color: Color(0x12141C24), offset: Offset(-18, 0), blurRadius: 30)],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Stack(fit: StackFit.expand, children: [
          NotificationListener<ScrollStartNotification>(
            onNotification: (n) {
              if (n.dragDetails != null) _follows = false; // he reads elsewhere now
              return false;
            },
            child: SelectionArea(
              child: SingleChildScrollView(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(22, _above, 22, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final (i, q) in asks.indexed) ...[
                    if (i > 0) _gap,
                    KeyedSubtree(key: i == asks.length - 1 && _marked == null ? _last : null, child: _Asked(q, this)),
                  ],
                  if (_marked case final String marked) ...[
                    if (asks.isNotEmpty) _gap,
                    KeyedSubtree(key: _last, child: Quoted(marked, lines: 4)),
                  ],
                ]),
              ),
            ),
          ),
          // A swipe to the right closes. It lies over the conversation and
          // lets all else through: marked text asks for sideways moves too,
          // and would be asked first.
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            excludeFromSemantics: true,
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragStart: _held,
            onHorizontalDragUpdate: _pulled,
            onHorizontalDragEnd: _let,
          ),
          ]),
        ),
        DecoratedBox(
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: rule))),
          child: Padding(
            padding: EdgeInsets.fromLTRB(22, 14, 22, keys > 0 ? keys + 14 : math.max(34, MediaQuery.paddingOf(context).bottom + 4)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 24),
              child: Stack(alignment: Alignment.centerLeft, children: [
                // the one word of an empty field, small and grey, after the cursor
                ValueListenableBuilder(
                  valueListenable: _words,
                  builder: (context, typed, _) => typed.text.isEmpty
                      ? Padding(padding: const EdgeInsets.only(left: 7), child: ExcludeSemantics(child: Text(ask, style: sans(14, color: ink3))))
                      : const SizedBox(),
                ),
                CupertinoTextField(
                  controller: _words,
                  focusNode: _focus,
                  style: sans(16, height: 1.3),
                  decoration: null,
                  padding: EdgeInsets.zero,
                  cursorColor: ink,
                  cursorWidth: 1.5,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: Conversation.longest,
                  // one line that wraps: the return key sends
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.send,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => widget.onTouch?.call(),
                  onSubmitted: _ask,
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  // 20 above the line, of which what stands before it leaves 10 itself
  static const _gap = Padding(
    padding: EdgeInsets.only(top: 10, bottom: 18),
    child: SizedBox(height: 1, width: double.infinity, child: ColoredBox(color: rule)),
  );
}

final _answer = serif(16, height: 1.56, oldNumbers: true);
final _note = sans(14, height: 1.4, color: ink2);

/// Words of the article, set apart: what he marked, or what an answer rests
/// on. With [onTap] an arrow stands at their end and a tap goes there.
class Quoted extends StatelessWidget {
  const Quoted(this.words, {super.key, this.onTap, this.lines});
  final String words;
  final VoidCallback? onTap;

  /// At most so many lines of a long passage.
  final int? lines;

  @override
  Widget build(BuildContext context) {
    final style = serif(14.5, height: 1.5, color: ink2).copyWith(fontStyle: FontStyle.italic);
    final quote = Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: DecoratedBox(
        decoration: const BoxDecoration(border: Border(left: BorderSide(color: ink3))),
        child: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Text.rich(
            TextSpan(style: style, children: [
              TextSpan(text: words.replaceAll(RegExp(r'\s+'), ' ')),
              if (onTap != null) ...[const TextSpan(text: '\u00A0'), arrow(style.copyWith(fontStyle: FontStyle.normal))],
            ]),
            maxLines: lines,
            overflow: lines == null ? null : TextOverflow.ellipsis,
          ),
        ),
      ),
    );
    return onTap == null ? quote : Tap(onTap: onTap, label: '$words. Show in the article', child: quote);
  }
}

/// One question and what came of it, without bubbles.
class _Asked extends StatelessWidget {
  const _Asked(this.q, this.side);
  final Question q;
  final AskSideState side;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (q.passage case final String marked) Quoted(marked, lines: 4),
        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(q.question, style: sans(15, height: 1.4, weight: 500))),
        for (final part in q.parts) ..._part(part),
        ...switch (q.state) {
          // one still mark where the answer will begin; nothing moves or counts
          Asked.waiting => [
              Semantics(
                label: 'The answer is on its way',
                child: const Padding(
                  padding: EdgeInsets.only(top: 2, bottom: 12),
                  child: SizedBox(width: 1.5, height: 20, child: ColoredBox(color: ink3)),
                ),
              ),
            ],
          Asked.unsent => [_line(q.message ?? notSent, sendIt)],
          Asked.broken => [_line(q.message ?? stoppedEarly, askAgain)],
          Asked.answering || Asked.answered => const <Widget>[],
        },
      ]);

  List<Widget> _part(AnswerPart part) => [
        if (part.basis == Basis.general)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(notFromArticle.toUpperCase(), semanticsLabel: notFromArticle, style: small),
          ),
        if (part.basis == Basis.silent && part.blocks.isEmpty) _words(const [Run(articleSilent)]),
        for (final b in part.blocks)
          switch (b) {
            Formula() => Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 12),
                child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: formula(b.tex, b.alt, _answer, MathStyle.display)),
              ),
            Paragraph() => _words(b.text),
            _ => _words([Run(wordsOf(b))]),
          },
        for (final p in part.passages)
          Quoted(
            p.text,
            onTap: side.widget.canShow(p)
                ? () {
                    side.close();
                    side.widget.show(p);
                  }
                : null,
          ),
      ];

  Widget _words(Inline text) => Padding(padding: const EdgeInsets.only(bottom: 10), child: Prose(text, style: _answer));

  /// Why there is no answer, in our words or the server's own, and the one
  /// thing he can do about it.
  Widget _line(String words, String control) => Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(words, style: _note),
        SelectionContainer.disabled(
          child: Tap(
            onTap: () => side.widget.talk.send(q.id),
            label: control,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Align(alignment: Alignment.centerLeft, widthFactor: 1, heightFactor: 1, child: Lined(control, style: _note.copyWith(color: ink))),
            ),
          ),
        ),
      ]);
}
