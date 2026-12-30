import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/theme.dart';
import 'package:papilio/ui/bed.dart';
import 'package:papilio/ui/parts.dart';
import 'package:papilio/wings/wing.dart';
import 'package:papilio/words.dart';

class GardenScreen extends StatefulWidget {
  const GardenScreen({super.key, required this.library, required this.onOpen});
  final Library library;
  final void Function(Piece) onOpen;

  @override
  State<GardenScreen> createState() => _GardenScreenState();
}

class _GardenScreenState extends State<GardenScreen> {
  String? _named;

  @override
  Widget build(BuildContext context) {
    final flowers = widget.library.flowers;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(22, top(context, 58), 22, 34),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (flowers == null)
          PageHead(kick: 'Garden', line: widget.library.offline ? 'It comes when there is a connection.' : null)
        else if (flowers.isEmpty)
          const PageHead(kick: 'Garden', title: 'Nothing planted yet', line: 'What you love stays here, and brings more of its kind.')
        else
          ..._planted(flowers),
      ]),
    );
  }

  List<Widget> _planted(List<Piece> flowers) {
    final named = flowers.where((p) => p.id == _named).firstOrNull;
    final learned = widget.library.learned;
    return [
      PageHead(kick: 'Garden', title: flowerLine(flowers.length), line: 'Near each other means near in meaning.'),
      const SizedBox(height: 26),
      LayoutBuilder(builder: (context, box) => _bed(flowers, math.min(386, box.maxWidth))),
      const SizedBox(height: 30),
      Container(
        constraints: const BoxConstraints(minHeight: 84),
        padding: const EdgeInsets.only(left: 56),
        child: Semantics(
          liveRegion: true,
          child: named == null
              ? Text('TAP A FLOWER FOR ITS TITLE.', semanticsLabel: 'Tap a flower for its title.', style: small)
              : Tap(
                  onTap: () => widget.onOpen(named),
                  label: '${named.title}. ${named.source}. Read',
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(named.title, style: serif(16.5, height: 1.27, weight: 500, optical: 16.5)),
                    const SizedBox(height: 4),
                    Text.rich(TextSpan(text: '${named.source} · Read '.toUpperCase(), style: small, children: [arrow(small)])),
                  ]),
                ),
        ),
      ),
      if (learned.isNotEmpty) ...[
        const SizedBox(height: 26),
        Padding(padding: const EdgeInsets.only(left: 56), child: _Learned(learned, onTap: widget.library.less)),
        const SizedBox(height: 22),
      ],
    ];
  }

  Widget _bed(List<Piece> flowers, double width) {
    final places = placeFlowers([for (final f in flowers) (u: f.wing.u, size: f.wing.size)], width);
    return SizedBox(
      width: width,
      height: bedHeight,
      child: Stack(clipBehavior: Clip.none, children: [
        for (final (i, f) in flowers.indexed)
          Positioned(
            key: ValueKey(f.id),
            left: places[i].x - places[i].r - 7,
            top: places[i].y - places[i].r - 7,
            child: Tap(
              onTap: () => setState(() => _named = f.id),
              label: f.title,
              selected: f.id == _named,
              child: Container(
                padding: EdgeInsets.all(f.id == _named ? 6 : 7),
                decoration: BoxDecoration(shape: BoxShape.circle, border: f.id == _named ? Border.all(color: ink) : null),
                child: Flower(wing: f.wing, size: (places[i].r * 2).roundToDouble()),
              ),
            ),
          ),
      ]),
    );
  }
}

/// What it has learned, in words, each one correctable.
class _Learned extends StatelessWidget {
  const _Learned(this.words, {required this.onTap});
  final List<Learned> words;
  final void Function(String subject, bool less) onTap;

  @override
  Widget build(BuildContext context) {
    final style = sans(15, height: 1.5, color: ink2), last = words.length - 1;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text.rich(TextSpan(style: style, children: [
        const TextSpan(text: 'More will come about '),
        for (final (i, w) in words.indexed) ...[
          if (i > 0) TextSpan(text: i == last ? ' and ' : ' '),
          // each word keeps its comma or full stop on the same line
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            // the paragraph has already scaled what stands in it
            child: MediaQuery.withNoTextScaling(
              child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Flexible(
                  child: Tap(
                    onTap: () => onTap(w.subject, !w.less),
                    toggled: w.less,
                    label: w.less ? '${w.subject}, crossed out' : w.subject,
                    child: Lined(w.subject, style: style.copyWith(color: w.less ? ink3 : ink), through: w.less),
                  ),
                ),
                if (i == last || words.length > 2) ExcludeSemantics(child: Text(i == last ? '.' : ',', style: style)),
              ]),
            ),
          ),
        ],
        // letters after the last word keep its line as high as the others
        const TextSpan(text: '\u200B'),
      ])),
      const SizedBox(height: 4),
      Text('Cross a word out to get less of it.', style: sans(13, height: 1.5, color: ink3)),
    ]);
  }
}
