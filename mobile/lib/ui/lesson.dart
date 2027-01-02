import 'dart:async';

import 'package:flutter/material.dart' hide Card;
import 'package:papilio/data/blocks.dart';
import 'package:papilio/data/learn.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/theme.dart';
import 'package:papilio/ui/blocks_view.dart';
import 'package:papilio/ui/learn.dart';
import 'package:papilio/ui/parts.dart';
import 'package:papilio/ui/prose.dart';
import 'package:papilio/ui/reader.dart' show BackWord;
import 'package:papilio/words.dart';

final _formula = RegExp(r'\$\$(.+?)\$\$|(?<![\\$\w])\$(?=[^\s$])([^$\n]{1,200}?)(?<=[^\s\\])\$(?![\w$])', dotAll: true);

/// The teacher's words as they come: paragraphs at empty lines, formulas
/// between $ signs, no other marks. The finished text takes their place.
List<Inline> streamed(String text) => [
      for (final p in text.trim().split(RegExp(r'\n\s*\n')))
        if (p.trim().isNotEmpty) _runs(p.replaceAll(RegExp(r'\*\*|`'), '').replaceAll(RegExp(r'\s+'), ' ').trim()),
    ];

Inline _runs(String s) {
  final out = <Run>[];
  var at = 0;
  for (final m in _formula.allMatches(s)) {
    if (m.start > at) out.add(Run(s.substring(at, m.start)));
    final tex = (m[1] ?? m[2])!.trim();
    out.add(Run(tex, tex: tex));
    at = m.end;
  }
  if (at < s.length) out.add(Run(s.substring(at)));
  return out;
}

final _mineStyle = sans(16, height: 1.45), _asideStyle = sans(14, height: 1.45, color: ink2);

/// His own words, with a line at their left.
Widget _mine(String text) => Container(
      decoration: const BoxDecoration(border: Border(left: BorderSide(color: ink, width: 2))),
      padding: const EdgeInsets.only(left: 14),
      child: Text(text, style: _mineStyle),
    );

/// One lesson: what was said so far, what is being written, and his next move.
class LessonScreen extends StatefulWidget {
  const LessonScreen({super.key, required this.library, required this.lesson});
  final Library library;
  final Teaching lesson;

  @override
  State<LessonScreen> createState() => _LessonScreenState();
}

class _LessonScreenState extends State<LessonScreen> {
  final _scroll = ScrollController(), _words = TextEditingController();

  /// He is at the end, so what comes is kept in sight.
  bool _atEnd = true;

  /// The lesson's file is being fetched; the last time it could not be.
  bool _saving = false, _unsaved = false;

  Teaching get _t => widget.lesson;

  @override
  void initState() {
    super.initState();
    _t.addListener(_moved);
    unawaited(_t.load());
    _toEnd();
  }

  @override
  void dispose() {
    _t.removeListener(_moved);
    _scroll.dispose();
    _words.dispose();
    super.dispose();
  }

  void _moved() {
    if (!mounted) return;
    setState(() {});
    if (_atEnd) _toEnd();
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });

  Future<void> _write() async {
    final words = _words.text;
    if (words.trim().isEmpty) return;
    _words.clear();
    _atEnd = true;
    // what the server did not take comes back into the field
    if (!await _t.write(words) && mounted && _words.text.isEmpty) _words.text = words;
  }

  /// The lesson as a file, into the phone's sheet: he says where it goes.
  Future<void> _save(BuildContext at) async {
    if (_saving) return;
    final box = at.findRenderObject();
    final from = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
    setState(() => _saving = true);
    final file = await _t.log();
    if (file != null) await widget.library.phone.hand(file, from: from);
    if (mounted) {
      setState(() {
        _saving = false;
        _unsaved = file == null;
      });
    }
  }

  Widget _saveWord() {
    final word = _unsaved ? notSaved : saveAsMarkdown;
    return Builder(
      builder: (at) => Tap(
        onTap: _saving ? null : () => unawaited(_save(at)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Align(
            alignment: Alignment.centerRight,
            widthFactor: 1,
            heightFactor: 1,
            child: Text(word.toUpperCase(), semanticsLabel: word, textAlign: TextAlign.right, style: _saving ? kicker.copyWith(color: ink3) : kicker),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = _t, lesson = t.lesson, keys = MediaQuery.viewInsetsOf(context).bottom;
    final title = lesson.title.isEmpty ? lessonFromArticle : lesson.title;
    final kick = lesson.piece == null ? lessonWord : fromArticle;
    return Ground(
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.depth == 0) _atEnd = n.metrics.pixels > n.metrics.maxScrollExtent - 160;
          return false;
        },
        child: SingleChildScrollView(
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(26, top(context, 14), 26, 44 + keys + MediaQuery.paddingOf(context).bottom),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const BackWord(learnTitle),
              const SizedBox(width: 20),
              if (t.items.isNotEmpty && t.turn != Turn.unsent) Expanded(child: Align(alignment: Alignment.centerRight, child: _saveWord())) else const Spacer(),
            ]),
            const SizedBox(height: 22),
            Text(kick.toUpperCase(), semanticsLabel: kick, style: kicker),
            const SizedBox(height: 6),
            Semantics(header: true, child: Shaped(title, balance: true, style: serif(27, height: 1.17, weight: 500, optical: 28, spacing: -.012))),
            const SizedBox(height: 26),
            SelectionArea(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: stack(_items()))),
            if (t.turn == Turn.teacher) Semantics(liveRegion: true, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _now())),
            ..._foot(),
          ]),
        ),
      ),
    );
  }

  List<Spaced> _items() {
    final b = BlockBuilder(widget.library), t = _t;
    final last = t.items.isEmpty ? null : t.items.last;
    return [
      for (final i in t.items)
        ...switch (i) {
          Said() => [Spaced(24, 24, _mine(i.text))],
          Taught() => b.all(i.blocks),
          Shown() => [b.one(Figure([i.picture], const [], null))],
          Checked() => [Spaced(0, 18, LookedUp(i))],
          Card() => [
              Spaced(
                24,
                24,
                CardView(
                  key: ValueKey(i.n),
                  library: widget.library,
                  card: i,
                  // only the last card can be answered, and not while a move is on its way
                  open: i.answer == null && identical(i, last) && t.turn == Turn.card,
                  sent: identical(i, last) ? t.picking : null,
                  onAnswer: (picked, note) {
                    _atEnd = true;
                    unawaited(t.answer(picked, note: note));
                  },
                ),
              ),
            ],
        },
      if (t.wrote case final String words) Spaced(24, 24, _mine(words)),
    ];
  }

  /// What the teacher writes and does at this moment.
  List<Widget> _now() {
    final text = _t.coming, map = text.indexOf('```mermaid'), shown = map < 0 ? text : text.substring(0, map);
    final doing = _t.doing ?? (map >= 0 ? drawingTheMap : shown.trim().isEmpty ? thinking : null);
    return [
      // the first stands where the finished text will stand, so nothing jumps
      for (final (i, p) in streamed(shown).indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 24 : 16), child: Prose(p, style: reading)),
      if (doing != null) Padding(padding: const EdgeInsets.only(top: 24), child: Text(doing, style: sans(13, color: ink3, spacing: .04))),
    ];
  }

  /// What he can do now.
  List<Widget> _foot() {
    final t = _t;
    final message = switch (t.code) { 'lost' => noConnectionTry, 'moved' => wentOnElsewhere, _ => t.said };
    Widget say(String words) => Padding(
          padding: const EdgeInsets.only(top: 20),
          child: Semantics(liveRegion: true, child: Text(words, style: sans(14, height: 1.4, color: ink2))),
        );
    Widget pill(String words, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(top: 9),
          child: Align(alignment: Alignment.centerLeft, child: Pill(words, onTap: onTap)),
        );
    return switch (t.turn) {
      Turn.teacher || Turn.card => [if (message != null) say(message)],
      Turn.stopped => [say(message ?? brokeOffHere), pill(goOn, () => unawaited(t.goOn()))],
      Turn.unsent => [say(t.said ?? noConnection), pill(tryAgain, () => unawaited(t.goOn()))],
      Turn.reader => t.empty
          ? [say('It comes when there is a connection.')]
          : [
              if (message != null) say(message),
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: WriteBox(words: _words, hint: writeToTeacher, onSend: _write),
              ),
              pill(sendIt, _write),
            ],
    };
  }
}

/// What the teacher looked up: one quiet line that opens on a tap.
class LookedUp extends StatefulWidget {
  const LookedUp(this.checked, {super.key});
  final Checked checked;

  @override
  State<LookedUp> createState() => _LookedUpState();
}

class _LookedUpState extends State<LookedUp> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.checked;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SelectionContainer.disabled(
        child: Align(
          alignment: Alignment.centerLeft,
          child: Tap(
            onTap: () => setState(() => _open = !_open),
            label: lookedUp,
            toggled: _open,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                RotatedBox(quarterTurns: _open ? 1 : 0, child: const CustomPaint(size: Size(7, 8), painter: _Sign(_Mark.wedge, ink2))),
                const SizedBox(width: 8),
                Text(lookedUp, style: _asideStyle),
              ]),
            ),
          ),
        ),
      ),
      if (_open) ...[
        if (c.question.isNotEmpty) Text(c.question, style: _asideStyle),
        for (final s in c.sources)
          Padding(padding: const EdgeInsets.only(top: 6), child: Prose([Run(s.title, href: s.url)], style: _asideStyle)),
        const SizedBox(height: 8),
      ],
    ]);
  }
}

enum _Mark { check, cross, dot, wedge }

/// The small marks of a card, drawn so that they look the same everywhere.
class _Sign extends CustomPainter {
  const _Sign(this.mark, this.color);
  final _Mark mark;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (mark) {
      case _Mark.check:
        canvas.drawPath(Path()..moveTo(w * .08, h * .55)..lineTo(w * .38, h * .86)..lineTo(w * .94, h * .14), line);
      case _Mark.cross:
        canvas
          ..drawLine(Offset(w * .14, h * .14), Offset(w * .86, h * .86), line)
          ..drawLine(Offset(w * .86, h * .14), Offset(w * .14, h * .86), line);
      case _Mark.dot:
        canvas.drawCircle(Offset(w / 2, h / 2), w * .16, Paint()..color = color);
      case _Mark.wedge:
        canvas.drawPath(Path()..moveTo(0, 0)..lineTo(w, h / 2)..lineTo(0, h)..close(), Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_Sign old) => old.mark != mark || old.color != color;
}

/// A quiz or a question: open with its choices, or answered.
class CardView extends StatefulWidget {
  const CardView({super.key, required this.library, required this.card, required this.open, required this.sent, required this.onAnswer});
  final Library library;
  final Card card;

  /// It can be answered now.
  final bool open;

  /// His answer on its way, before the card comes back with it.
  final ({List<String> picked, String? note})? sent;
  final void Function(List<String> picked, String? note) onAnswer;

  @override
  State<CardView> createState() => _CardViewState();
}

class _CardViewState extends State<CardView> {
  final _picked = <String>{};
  final _note = TextEditingController();

  @override
  void initState() {
    super.initState();
    _note.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _pick(String value) => setState(() {
        if (widget.card.multi) {
          _picked.contains(value) ? _picked.remove(value) : _picked.add(value);
        } else {
          _picked
            ..clear()
            ..add(value);
        }
      });

  void _answer(List<String> picked) {
    FocusManager.instance.primaryFocus?.unfocus();
    final note = _note.text.trim();
    widget.onAnswer(picked, note.isEmpty ? null : note);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.card, a = c.answer, sent = widget.sent;
    final asked = BlockBuilder(widget.library, style: serif(17.5, height: 1.45, weight: 500));
    final aside = BlockBuilder(widget.library, style: _asideStyle);
    final order = [for (final o in c.options) if (_picked.contains(o.value)) o.value];
    final can = widget.open && (order.isNotEmpty || (!c.quiz && _note.text.trim().isNotEmpty));
    return Container(
      decoration: BoxDecoration(border: Border.all(color: a == null ? ink3 : rule), borderRadius: BorderRadius.circular(12)),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text((c.quiz ? quizWord : questionWord).toUpperCase(), semanticsLabel: c.quiz ? quizWord : questionWord, style: sans(12, color: ink2, spacing: .1)),
        const SizedBox(height: 8),
        ...stack(_close(asked.all(c.question))),
        if (c.details.isNotEmpty) ...[const SizedBox(height: 6), ...stack(_close(aside.all(c.details)))],
        if (a == null && c.multi) Padding(padding: const EdgeInsets.only(top: 6), child: Text(pickAll, style: _asideStyle)),
        const SizedBox(height: 12),
        if (a != null) ...[
          for (final o in c.options) _done(o, a, c.quiz),
          if (a.note case final String note) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: _mine(note)),
          if (c.quiz) _why(a),
        ] else ...[
          for (final o in c.options) _choice(o, sent == null ? _picked.contains(o.value) : sent.picked.contains(o.value)),
          if (sent?.note case final String note)
            Padding(padding: const EdgeInsets.only(top: 12), child: _mine(note))
          else if (widget.open) ...[
            Padding(
              padding: EdgeInsets.only(top: c.options.isEmpty ? 0 : 12),
              child: WriteBox(words: _note, hint: c.options.isEmpty ? yourAnswer : aNote, lines: c.options.isEmpty ? 3 : 1),
            ),
            const SizedBox(height: 9),
            SelectionContainer.disabled(
              child: Wrap(spacing: 22, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Pill(answerIt, onTap: can ? () => _answer(order) : null),
                if (c.quiz)
                  Tap(
                    onTap: () => _answer(const []),
                    label: dontKnow,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Center(widthFactor: 1, child: Lined(dontKnow, style: sans(15))),
                    ),
                  ),
              ]),
            ),
          ],
        ],
      ]),
    );
  }

  /// Inside a card the last block leaves no space under itself.
  List<Spaced> _close(List<Spaced> parts) => [for (final p in parts) Spaced(p.above.clamp(0, 12), p.below.clamp(0, 8), p.child)];

  Widget _named(Choice o, TextStyle label) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Prose(o.label, style: label),
        if (plain(o.description).trim().isNotEmpty) Prose(o.description, style: _asideStyle),
      ]);

  Widget _line(Widget sign, Widget words) => Container(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: rule))),
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 28, height: 23, child: Align(alignment: Alignment.centerLeft, child: sign)),
          Expanded(child: words),
        ]),
      );

  /// A choice that can be picked: a ring, or a square where several may be.
  Widget _choice(Choice o, bool picked) {
    final multi = widget.card.multi;
    final ring = Container(
      width: 15,
      height: 15,
      decoration: BoxDecoration(border: Border.all(color: ink2, width: 1.2), borderRadius: BorderRadius.circular(multi ? 3 : 15)),
      alignment: Alignment.center,
      child: picked
          ? Container(width: 7, height: 7, decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(multi ? 1 : 7)))
          : null,
    );
    final row = _line(ring, _named(o, serif(16.5, height: 1.4)));
    if (!widget.open) return row;
    return SelectionContainer.disabled(
      child: Tap(
        onTap: () => _pick(o.value),
        label: [plain(o.label), plain(o.description)].where((s) => s.isNotEmpty).join('. '),
        selected: picked,
        child: row,
      ),
    );
  }

  /// A choice after the answer: what he picked, and for a quiz what was right.
  Widget _done(Choice o, Reply a, bool quiz) {
    final picked = a.picked.contains(o.value), good = a.correct.contains(o.value);
    final mark = good ? _Mark.check : picked ? (quiz ? _Mark.cross : _Mark.dot) : null;
    final style = serif(16.5, height: 1.4, weight: good ? 600 : 400, color: picked || good ? ink : ink2);
    return Semantics(
      label: [if (picked) 'Your pick.', if (good) 'Right answer.'].join(' '),
      child: _line(mark == null ? const SizedBox() : CustomPaint(size: const Size(13, 13), painter: _Sign(mark, ink)), _named(o, style)),
    );
  }

  Widget _why(Reply a) {
    final right = a.right == true, mark = right ? _Mark.check : a.picked.isNotEmpty ? _Mark.cross : null;
    final words = right ? rightWord : a.picked.isNotEmpty ? notRight : nowYouKnow;
    return Container(
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: rule))),
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (mark != null) ...[CustomPaint(size: const Size(12, 12), painter: _Sign(mark, ink)), const SizedBox(width: 8)],
          Text(words, style: sans(16, weight: 500)),
        ]),
        if (a.explanation.isNotEmpty) ...[
          const SizedBox(height: 8),
          ...stack(_close(BlockBuilder(widget.library, style: serif(16.5, height: 1.5)).all(a.explanation))),
        ],
      ]),
    );
  }
}
