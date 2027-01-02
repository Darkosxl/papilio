import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:papilio/data/learn.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/theme.dart';
import 'package:papilio/ui/garden.dart';
import 'package:papilio/ui/learn.dart';
import 'package:papilio/ui/lesson.dart';
import 'package:papilio/ui/morning.dart';
import 'package:papilio/ui/parts.dart';
import 'package:papilio/ui/reader.dart';
import 'package:papilio/ui/seen.dart';
import 'package:papilio/words.dart';

/// The three places, and the one row at the bottom that leads to them.
class Home extends StatefulWidget {
  const Home({super.key, required this.library});
  final Library library;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final _scroll = ScrollController();
  /// Morning, Garden, Learn.
  int _place = 0;
  bool get _garden => _place == 1;

  /// Learn is made when he first goes there, and then stays as he left it.
  bool _learned = false;
  String? _stillClosed;

  /// The article over this screen, until it has quite gone.
  Route<void>? _article;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _open(Piece p) async {
    if (widget.library.history.running != null) return; // the second tap of two
    final visit = widget.library.open(p.id, garden: _garden);
    final route = CupertinoPageRoute<void>(
      builder: (_) => ReaderScreen(
        library: widget.library,
        id: p.id,
        visit: visit,
        from: _garden ? 'Garden' : 'Morning',
        onLearn: () => _learn(widget.library.learning.about(p.id)?.id, p),
      ),
    );
    setState(() {
      _article = route;
      if (!p.read) _stillClosed = p.id;
    });
    Navigator.of(context).push(route);
    unawaited(route.popped.then((_) => widget.library.leave(visit)));
    await route.completed; // when the page has quite gone, not when it starts to go
    // the one movement of this screen: the wings of what he just read open
    if (!mounted || _article != route) return;
    setState(() {
      _article = null;
      _stillClosed = null;
    });
  }

  /// A lesson, over whatever is open. While it is, the list behind it rests.
  Future<void> _lesson(Teaching t) async {
    final route = CupertinoPageRoute<void>(builder: (_) => LessonScreen(library: widget.library, lesson: t));
    setState(() => _article = route);
    Navigator.of(context).push(route);
    await route.completed;
    if (mounted && _article == route) setState(() => _article = null);
  }

  /// From an article: the lesson about it that there is, or a new one.
  void _learn(String? had, Piece p) {
    final l = widget.library.learning, t = had != null ? l.lesson(had) : l.start('', piece: p.id, pieceTitle: p.title);
    if (t == null) return;
    final route = CupertinoPageRoute<void>(builder: (_) => LessonScreen(library: widget.library, lesson: t));
    // the time in the lesson is not time spent reading the article
    final reading = widget.library.history.running?..front(false);
    Navigator.of(context).push(route);
    unawaited(route.popped.then((_) {
      if (identical(widget.library.history.running, reading)) reading?.front(widget.library.front);
    }));
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: IndexedStack(index: _place, sizing: StackFit.expand, children: [
              SeenWatch(
                library: widget.library,
                on: _place == 0 && _article == null,
                child: MorningScreen(library: widget.library, scroll: _scroll, onOpen: _open, stillClosed: _stillClosed),
              ),
              if (_garden) GardenScreen(library: widget.library, onOpen: _open) else const SizedBox(),
              if (_learned) LearnScreen(library: widget.library, on: _place == 2 && _article == null, onOpen: _lesson) else const SizedBox(),
            ]),
          ),
        ),
        _bar(context),
      ]);

  Widget _bar(BuildContext context) => Container(
        width: double.infinity,
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: rule))),
        padding: EdgeInsets.fromLTRB(68, 3, 12, 3 + MediaQuery.paddingOf(context).bottom),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(children: [
            _tab('Morning', _place == 0, () => setState(() => _place = 0)),
            const SizedBox(width: 6),
            _tab('Garden', _garden, () => setState(() => _place = 1)),
            const SizedBox(width: 6),
            _tab(learnTitle, _place == 2, () => setState(() {
                  _place = 2;
                  _learned = true;
                })),
          ]),
        ),
      );

  /// The tap area is larger than the word, by the prototype's 12 and 10.
  Widget _tab(String name, bool here, VoidCallback go) => Tap(
        onTap: go,
        label: name,
        selected: here,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 12, 10, 10.5),
          child: Container(
            padding: const EdgeInsets.only(top: 6, bottom: 6),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(width: 1.5, color: here ? ink : ground))),
            child: Text(name.toUpperCase(), style: sans(13, color: here ? ink : ink3, spacing: .1)),
          ),
        ),
      );
}
