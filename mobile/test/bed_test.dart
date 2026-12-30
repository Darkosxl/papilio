import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/ui/bed.dart';

({List<double> u, double size}) wing(double x, double y, [double size = 1]) => (u: [x, y], size: size);

void main() {
  test('a lone flower stands at its own place', () {
    final p = placeFlowers([wing(.5, .25)], 346).single;
    expect([p.x, p.y, p.r], [22 + .5 * 302, 24 + .25 * 202, 15]);
  });

  test('nobody overlaps, even from one and the same place', () {
    final p = placeFlowers([wing(.5, .5), wing(.5, .5, 1.2), wing(.52, .5), wing(.5, .52, .8)], 346);
    for (var i = 0; i < p.length; i++) {
      for (var j = i + 1; j < p.length; j++) {
        final d = math.sqrt(math.pow(p[i].x - p[j].x, 2) + math.pow(p[i].y - p[j].y, 2));
        expect(d, greaterThan(p[i].r + p[j].r), reason: '$i and $j');
      }
    }
  });

  test('all stay inside the bed, at any width', () {
    for (final width in [276.0, 346.0, 386.0]) {
      for (final p in placeFlowers([wing(0, 0), wing(0, 0), wing(1, 1), wing(1, 1), wing(0, 1)], width)) {
        expect(p.x, inInclusiveRange(p.r, width - p.r));
        expect(p.y, inInclusiveRange(p.r, bedHeight - p.r));
      }
    }
  });
}
