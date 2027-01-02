import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:papilio/data/learn.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/theme.dart';
import 'package:papilio/ui/parts.dart';
import 'package:papilio/words.dart';

/// A field with a thin frame, for a topic, a note or words to the teacher.
class WriteBox extends StatelessWidget {
  const WriteBox({super.key, required this.words, required this.hint, this.lines = 2, this.most = Teaching.longest, this.onSend, this.focus});
  final TextEditingController words;
  final String hint;
  final int lines, most;

  /// With it the return key sends; without it the key only puts the keyboard away.
  final VoidCallback? onSend;
  final FocusNode? focus;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(border: Border.all(color: rule), borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        child: CupertinoTextField(
          controller: words,
          focusNode: focus,
          style: serif(16, height: 1.4),
          placeholder: hint,
          placeholderStyle: serif(16, height: 1.4, color: ink3),
          decoration: null,
          padding: EdgeInsets.zero,
          cursorColor: ink,
          cursorWidth: 1.5,
          minLines: lines,
          maxLines: 8,
          maxLength: most,
          // lines that wrap: the return key sends, or is done
          keyboardType: TextInputType.text,
          textInputAction: onSend == null ? TextInputAction.done : TextInputAction.send,
          textCapitalization: TextCapitalization.sentences,
          onSubmitted: (_) => onSend?.call(),
        ),
      );
}

/// The one filled shape of the app: what sends.
class Pill extends StatelessWidget {
  const Pill(this.words, {super.key, required this.onTap});
  final String words;

  /// Null: it cannot be done now, and looks so.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        label: words,
        child: Opacity(
          opacity: onTap == null ? .4 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Container(
              decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(999)),
              padding: const EdgeInsets.fromLTRB(20, 9, 20, 10),
              child: Text(words, style: sans(15, weight: 500, color: ground)),
            ),
          ),
        ),
      );
}

String lessonState(Turn t) => switch (t) {
      Turn.teacher => beingWritten,
      Turn.card => questionWaits,
      Turn.stopped => brokeOff,
      Turn.unsent => notSentYet,
      Turn.reader => '',
    };

/// The third place: a field for a new topic, and his lessons below it.
class LearnScreen extends StatefulWidget {
  const LearnScreen({super.key, required this.library, required this.on, required this.onOpen});
  final Library library;

  /// It is the place in sight.
  final bool on;
  final void Function(Teaching) onOpen;

  @override
  State<LearnScreen> createState() => _LearnScreenState();
}

class _LearnScreenState extends State<LearnScreen> {
  final _topic = TextEditingController();
  Timer? _again;

  Learning get _l => widget.library.learning;

  @override
  void initState() {
    super.initState();
    if (widget.on) unawaited(_look());
  }

  @override
  void didUpdateWidget(LearnScreen old) {
    super.didUpdateWidget(old);
    if (widget.on && !old.on) unawaited(_look());
    if (!widget.on) _again?.cancel();
  }

  @override
  void dispose() {
    _again?.cancel();
    _topic.dispose();
    super.dispose();
  }

  /// Reads the list, and again in a while as long as something is being
  /// written or nothing can go on yet.
  Future<void> _look() async {
    _again?.cancel();
    if (widget.library.front) await _l.refresh();
    if (!mounted || !widget.on) return;
    if (!_l.ready || _l.lessons.any((x) => x.turn == Turn.teacher)) _again = Timer(const Duration(seconds: 8), _look);
  }

  void _start() {
    if (!_l.ready) return;
    final t = _l.start(_topic.text);
    if (t == null) return;
    _topic.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onOpen(t);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_l, widget.library]),
        builder: (context, _) {
          final late = !_l.ready ? _l.note : (!_l.known && widget.library.offline ? noConnection : null);
          return SingleChildScrollView(
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(22, top(context, 58), 22, 34),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PageHead(title: learnTitle, line: learnLine, after: late),
              Padding(
                padding: const EdgeInsets.only(left: 56, top: 22),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  WriteBox(words: _topic, hint: learnHint, most: 2000, onSend: _start),
                  const SizedBox(height: 9),
                  Pill(learnStart, onTap: _l.ready ? _start : null),
                  const SizedBox(height: 28),
                  for (final x in _l.lessons) _row(x),
                ]),
              ),
            ]),
          );
        },
      );

  Widget _row(Lesson x) {
    final at = x.at?.toLocal(), title = x.title.isEmpty ? lessonFromArticle : x.title;
    final about = [if (x.piece != null) fromArticle, if (at != null) dayAndMonth(at), lessonState(x.turn)].where((s) => s.isNotEmpty).join(' · ');
    return Tap(
      onTap: () => widget.onOpen(_l.lesson(x.id)),
      label: '$title. $about',
      child: Container(
        width: double.infinity,
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: rule))),
        padding: const EdgeInsets.only(top: 12, bottom: 13),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Shaped(title, style: rowTitle),
          const SizedBox(height: 5),
          Text(about.toUpperCase().replaceAll(' ', '\u00A0').replaceAll('\u00A0·\u00A0', '\u00A0· '), style: small),
        ]),
      ),
    );
  }
}
