import 'dart:math' as math;

/// Where a flower stands in the bed, and how large it is.
class Place {
  Place(this.x, this.y, this.r);
  double x, y;
  final double r;
}

const bedHeight = 250.0;

/// A bed forms by itself: a flower's place is its text's place among all texts,
/// then those that touch push each other apart. The same loop as garden() in
/// the design's first sketch.
List<Place> placeFlowers(List<({List<double> u, double size})> wings, double width) {
  const h = bedHeight;
  final pts = [for (final w in wings) Place(22 + w.u[0] * (width - 44), 24 + w.u[1] * (h - 48), 15 * w.size)];
  for (var pass = 0; pass < 60; pass++) {
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final a = pts[i], b = pts[j], dx = b.x - a.x, dy = b.y - a.y;
        var d = math.sqrt(dx * dx + dy * dy);
        if (d == 0) d = .01;
        final need = a.r + b.r + 3;
        if (d >= need) continue;
        final m = (need - d) / 2;
        a.x -= dx / d * m;
        a.y -= dy / d * m;
        b.x += dx / d * m;
        b.y += dy / d * m;
      }
    }
  }
  for (final p in pts) {
    p.x = math.max(p.r, math.min(width - p.r, p.x));
    p.y = math.max(p.r, math.min(h - p.r, p.y));
  }
  return pts;
}
