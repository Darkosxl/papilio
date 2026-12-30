import 'dart:math' as math;

import 'package:papilio/data/blocks.dart';

/// How long the parts of an article are, one after the other, without laying
/// them out: a long paper is built only where he reads. The heights are guessed
/// from the number of letters and the sizes of the pictures, always the same
/// way, so a percent never changes because more of the text was built.
class Lengths {
  Lengths(List<double> parts) : _ends = List.filled(parts.length, 0) {
    var sum = 0.0;
    for (final (i, p) in parts.indexed) {
      _ends[i] = sum += p;
    }
  }

  final List<double> _ends;
  int get count => _ends.length;
  double get total => _ends.isEmpty ? 0 : _ends.last;

  double before(int i) => i <= 0 ? 0 : _ends[math.min(i, count) - 1];

  /// Percent of the article at [within] (0 to 1) of part [i].
  double percent(int i, double within) {
    if (i < 0 || total <= 0) return 0;
    if (i >= count) return 100;
    return (before(i) + (_ends[i] - before(i)) * within) / total * 100;
  }
}

/// The likely height of one block in a column of [width], without the space
/// around it. [scale] is his text size.
double guess(Block b, double width, double scale) => switch (b) {
      Heading(level: 2) => 17 + lines(plain(b.text).length, 12, 17.3, width, scale, wide: .75),
      Heading() => lines(plain(b.text).length, 17.5, 23.6, width, scale),
      Paragraph() => prose(b.text, width, scale),
      ListBlock() => _sum([
          for (final item in b.items) _sum([for (final x in item) guess(x, width - 22 * scale, scale)], 7),
        ], 7),
      Quote() => _sum([for (final x in b.blocks) guess(x, width - 19, scale)], 16),
      Code() => 26 + '\n'.allMatches(b.text.trimRight()).length * 19.5 * scale + 19.5 * scale,
      // a fraction or a sum is about two lines high, and every row counts
      Formula() => 8 + (28 + 24 * (r'\\'.allMatches(b.tex).length + (_tall.hasMatch(b.tex) ? 1 : 0))) * scale,
      Figure() => _sum([for (final p in b.images) _picture(p, width)], 8) + _caption(b.label, b.caption, width, scale),
      TableBlock() => _sum([for (final r in b.rows) _row(r, scale)], 1) + _caption(b.label, b.caption, width, scale),
      Rule() => 1,
      Fold() => 44, // closed, as it is at first
      Notes() => 17 + _sum([for (final n in b.items) lines(plain(n.text).length + 3, 14.5, 21.75, width, scale)], 8),
    };

double prose(Inline text, double width, double scale) => lines(plain(text).length, 17.5, 28.7, width, scale);

final _tall = RegExp(r'\\(d?frac|sum|prod|int|begin)');

/// [wide]: how wide a letter is on average, in parts of the type size.
double lines(int letters, double size, double line, double width, double scale, {double wide = .5}) =>
    math.max(1, (letters * size * scale * wide / math.max(width, 40)).ceil()) * line * scale;

double _sum(List<double> parts, double gap) => parts.fold(0.0, (a, b) => a + b) + gap * math.max(0, parts.length - 1);

double _picture(Picture p, double width) =>
    p.width == null || p.height == null ? width * .6 : p.height! / p.width! * math.min(width, p.width!);

double _caption(String? name, Inline text, double width, double scale) {
  final letters = (name?.length ?? 0) + plain(text).length;
  return letters == 0 ? 0 : 10 + lines(letters, 14, 19.6, width, scale, wide: .47);
}

double _row(List<Cell> cells, double scale) =>
    14 + cells.fold(18.9 * scale, (most, c) => math.max(most, lines(plain(c.text).length, 14, 18.9, 210 * scale, scale, wide: .47)));
