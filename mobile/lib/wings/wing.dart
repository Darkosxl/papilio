// Papilio wings, in Dart. A line-by-line port of wings/wing.js (the prototype's
// generator): same outlines, same rings, same inks, so a piece is the same
// butterfly in the app as in the design.
//
// A butterfly is drawn from ten numbers in 0..1 that the server computes from
// the text's meaning, the kind of source (wing shape) and a size from its
// length. Cut paper and a compass: flat inks, no outlines, no gradients; every
// mark is a ring around the wing base; veins are hairline cuts where the ground
// shows through; one black shared by all. Seen flat from above.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

double _lerp(double a, double b, double t) => a + (b - a) * t;
double _clamp(double x, double a, double b) => math.min(b, math.max(a, x));
const double _rad = math.pi / 180;

/// What the API sends as `wing`.
class Wing {
  const Wing({required this.u, required this.kind, this.size = 1});

  factory Wing.fromJson(Map<String, dynamic> j) {
    final raw = (j['u'] as List?) ?? const [];
    final u = List<double>.generate(10, (i) => i < raw.length ? _clamp((raw[i] as num).toDouble(), 0, 1) : 0.5);
    final kind = j['kind'] as String? ?? 'blog';
    return Wing(u: u, kind: _shapes.containsKey(kind) ? kind : 'blog', size: (j['size'] as num?)?.toDouble() ?? 1);
  }

  final List<double> u;
  final String kind; // arxiv | essay | blog
  final double size;

  String get _key => '$kind:${u.map((v) => v.toStringAsFixed(4)).join(',')}';
}

// ---------- wing outlines, right side, head up, body on x = 0 ----------
class _Shape {
  const _Shape(this.fore, this.hind, this.foreA, this.hindA, this.sectors);
  final String fore, hind;
  final List<double> foreA, hindA;
  final int sectors;
  static const foreBase = [2.0, -5.0], hindBase = [2.0, 0.0];
}

const Map<String, _Shape> _shapes = {
  // research paper: long pointed forewing, hindwing drawn out to one point
  'arxiv': _Shape('M2,-8 C12,-34 40,-58 73,-61 C72,-44 63,-20 50,-3 C34,1 16,0 2,-2 Z',
      'M2,-4 C18,-10 40,-9 53,0 C60,11 58,28 51,42 C48,50 45,58 41,66 C37,59 31,53 24,49 C14,45 7,34 3,20 Z', [-62, 4], [-8, 96], 6),
  // essay: broad, round, generous
  'essay': _Shape('M2,-8 C8,-40 38,-64 62,-56 C80,-49 78,-14 54,3 C36,7 16,1 2,-2 Z',
      'M2,-4 C20,-10 48,-8 58,9 C66,30 50,58 31,60 C16,60 6,40 3,20 Z', [-70, 6], [-8, 98], 6),
  // blog post: small and compact, hindwing margin in three soft lobes
  'blog': _Shape('M2,-8 C10,-30 32,-49 61,-48 C63,-31 57,-12 46,-1 C32,2 14,1 2,-2 Z',
      'M2,-4 C16,-9 34,-7 46,0 C53,6 52,15 47,20 C52,26 48,37 39,39 C41,47 32,53 24,49 C14,46 6,34 3,18 Z', [-62, 4], [-8, 100], 5),
};

List<double> _numbers(String d) =>
    d.replaceAll(RegExp('[MCZ]'), ' ').trim().split(RegExp(r'[\s,]+')).map(double.parse).toList();

Path _outline(String d) {
  final n = _numbers(d);
  final p = Path()..moveTo(n[0], n[1]);
  for (var i = 2; i + 5 < n.length; i += 6) {
    p.cubicTo(n[i], n[i + 1], n[i + 2], n[i + 3], n[i + 4], n[i + 5]);
  }
  return p..close();
}

List<List<double>> _sample(String d, int per) {
  final n = _numbers(d);
  final segs = <List<double>>[];
  var x = n[0], y = n[1];
  for (var i = 2; i + 5 < n.length; i += 6) {
    segs.add([x, y, n[i], n[i + 1], n[i + 2], n[i + 3], n[i + 4], n[i + 5]]);
    x = n[i + 4];
    y = n[i + 5];
  }
  segs.add([x, y, x, y, n[0], n[1], n[0], n[1]]); // closing line
  final pts = <List<double>>[];
  for (final s in segs) {
    for (var k = 0; k < per; k++) {
      final t = k / per, m = 1 - t;
      pts.add([
        m * m * m * s[0] + 3 * m * m * t * s[2] + 3 * m * t * t * s[4] + t * t * t * s[6],
        m * m * m * s[1] + 3 * m * m * t * s[3] + 3 * m * t * t * s[5] + t * t * t * s[7],
      ]);
    }
  }
  return pts;
}

/// For one wing (or a flower): how far the edge is from the base in each direction.
class _Reach {
  _Reach(this.base, this.a, this.n, this.rho, this.soft) : max = rho.reduce(math.max);
  final List<double> base, a, rho, soft;
  final int n;
  final double max;

  double rhoAt(double f, double t) {
    final x = _clamp(f, 0, 1) * n, i = math.min(n - 1, x.floor());
    final exact = _lerp(rho[i], rho[i + 1], x - i), s = _lerp(soft[i], soft[i + 1], x - i);
    var k = _clamp((t - 0.55) / 0.4, 0, 1);
    k = k * k * (3 - 2 * k);
    return _lerp(s, exact, k);
  }

  /// angle share f, way out t (0 base .. 1 edge, may exceed)
  Offset pt(double f, double t) {
    final ang = _lerp(a[0], a[1], f) * _rad, r = rhoAt(f, t) * t;
    return Offset(base[0] + math.cos(ang) * r, base[1] + math.sin(ang) * r);
  }
}

final Map<String, _Reach> _reachCache = {};
_Reach _reach(String kind, bool fore) {
  return _reachCache.putIfAbsent('$kind$fore', () {
    final s = _shapes[kind]!;
    final base = fore ? _Shape.foreBase : _Shape.hindBase, a = fore ? s.foreA : s.hindA;
    const n = 96;
    final rho = List<double>.filled(n + 1, 0);
    for (final p in _sample(fore ? s.fore : s.hind, 60)) {
      final dx = p[0] - base[0], dy = p[1] - base[1];
      final ang = math.atan2(dy, dx) / _rad, r = math.sqrt(dx * dx + dy * dy);
      final i = ((ang - a[0]) / (a[1] - a[0]) * n).round();
      if (i >= 0 && i <= n && r > rho[i]) rho[i] = r;
    }
    // fill holes, then smooth a little so bands do not jitter
    for (var i = 0; i <= n; i++) {
      if (rho[i] != 0) continue;
      var l = i - 1, r = i + 1;
      while (l >= 0 && rho[l] == 0) {
        l--;
      }
      while (r <= n && rho[r] == 0) {
        r++;
      }
      rho[i] = l < 0 ? rho[r] : r > n ? rho[l] : _lerp(rho[l], rho[r], (i - l) / (r - l));
    }
    void smooth(List<double> v, int passes) {
      for (var q = 0; q < passes; q++) {
        final c = List<double>.of(v);
        for (var j = 1; j < n; j++) {
          v[j] = (c[j - 1] + 2 * c[j] + c[j + 1]) / 4;
        }
      }
    }

    smooth(rho, 2);
    final soft = List<double>.of(rho);
    smooth(soft, 60);
    return _Reach(base, a, n, rho, soft);
  });
}

// ---------- inks ----------
const _vivid = [
  // hue, lightness, chroma of a full flat ink at that hue
  [18.0, 0.60, 0.19], [45.0, 0.69, 0.18], [72.0, 0.80, 0.165], [98.0, 0.88, 0.17],
  [135.0, 0.74, 0.17], [165.0, 0.66, 0.13], [200.0, 0.66, 0.11], [235.0, 0.60, 0.13], [263.0, 0.50, 0.17],
];
List<double> _vividAt(double h) {
  for (var i = 0; i < _vivid.length - 1; i++) {
    final a = _vivid[i], b = _vivid[i + 1];
    if (h <= b[0]) {
      final t = _clamp((h - a[0]) / (b[0] - a[0]), 0, 1);
      return [_lerp(a[1], b[1], t), _lerp(a[2], b[2], t)];
    }
  }
  return [_vivid.last[1], _vivid.last[2]];
}

const double _hue0 = 18, _hue1 = 263; // red through yellow, green, blue. No purple.
double _foldHue(double h) {
  if (h < _hue0) h = _hue0 + (_hue0 - h);
  if (h > _hue1) h = _hue1 - (h - _hue1);
  return _clamp(h, _hue0, _hue1);
}

/// OKLCH to sRGB, rounded and clipped the way the prototype's CSS colours were.
Color oklch(double l, double c, double h) {
  l = (l * 100).round() / 100;
  c = (c * 1000).round() / 1000;
  h = h.roundToDouble();
  final a = c * math.cos(h * _rad), b = c * math.sin(h * _rad);
  final l_ = math.pow(l + 0.3963377774 * a + 0.2158037573 * b, 3).toDouble();
  final m_ = math.pow(l - 0.1055613458 * a - 0.0638541728 * b, 3).toDouble();
  final s_ = math.pow(l - 0.0894841775 * a - 1.2914855480 * b, 3).toDouble();
  int ch(double x) {
    final v = x <= 0.0031308 ? 12.92 * x : 1.055 * math.pow(x, 1 / 2.4) - 0.055;
    return (_clamp(v, 0, 1) * 255).round();
  }

  return Color.fromARGB(
    255,
    ch(4.0767416621 * l_ - 3.3077115913 * m_ + 0.2309699292 * s_),
    ch(-1.2684380046 * l_ + 2.6097574011 * m_ - 0.3413193965 * s_),
    ch(-0.0041960863 * l_ - 0.7034186147 * m_ + 1.7076147010 * s_),
  );
}

/// The one black all butterflies share; also the app's ink.
final Color wingBlack = oklch(0.22, 0.015, 250);

/// Three inks for every butterfly: its colour, paper white, and the shared
/// black. A second colour only for the thin ring and the dot.
class _Inks {
  _Inks(List<double> u) {
    final hue = _lerp(_hue0, _hue1, u[0]);
    var off = _lerp(-58, 58, u[2]);
    if (off.abs() < 26) off = off < 0 ? -26 : 26;
    final hue2 = _foldHue(hue + off);
    final v = _vividAt(hue), v2 = _vividAt(hue2);
    colour = oklch(v[0], v[1], hue);
    white = oklch(0.957, 0.028, hue2);
    accent = oklch(v2[0], v2[1], hue2);
    under = oklch(0.66, 0.03, hue);
    underMark = oklch(0.74, 0.03, hue);
  }
  late final Color colour, white, accent, under, underMark;
}

// ---------- pattern, as regions in (angle share, way out) ----------
/// A band between two "way out" values. Its edges may swell between the veins
/// (petalIn, petalOut): the band then reads as a row of petals.
Path _ring(_Reach r, int nSec, double tIn, double tOut, {double petalIn = 0, double petalOut = 0}) {
  const per = 8;
  final steps = per * nSec, inner = <Offset>[], outer = <Offset>[];
  for (var i = 0; i <= steps; i++) {
    final f = i / steps, bow = math.sin(math.pi * ((i % per) / per));
    inner.add(r.pt(f, math.max(0, tIn - petalIn * bow)));
    outer.add(r.pt(f, tOut + petalOut * bow));
  }
  return Path()..addPolygon([...inner, ...outer.reversed], true);
}

/// The rings, from the body outward: colour, white band, colour, black edge.
/// Nothing switches: every number only moves an edge, so two texts that are
/// close in meaning differ by a little, never by a different kind of wing.
class _Layout {
  _Layout(List<double> u) {
    final dark = _clamp(0.7 * u[1] + 0.3 * u[3], 0, 1); // how much black
    margin = dark < 0.22 ? 0.045 : _lerp(0.045, 0.5, math.pow((dark - 0.22) / 0.78, 1.25).toDouble());
    final room = 1 - margin;
    final light = _clamp(0.7 * (1 - u[1]) + 0.3 * u[5], 0, 1); // how much white
    final w = _lerp(0.10, 0.46, math.pow(light, 1.3).toDouble()) * room;
    final at = _lerp(0.34, 0.58, u[4]) * room;
    bandIn = at - w / 2;
    bandOut = math.min(at + w / 2, room - 0.07);
    // u8 pulls the white in to the body; it also closes a core too small to read
    bandIn = math.max(0, bandIn - 0.5 * math.max(0, u[8] - 0.5));
    if (bandIn < 0.2 || room < 0.72) bandIn = 0; // no small shapes beside the body
    lunules = margin > 0.1 ? _lerp(0, 0.05, _clamp((u[3] - 0.5) / 0.5, 0, 1)) : 0; // edge in arcs
    petal = _lerp(0, 0.05, _clamp((u[6] - 0.5) / 0.5, 0, 1)); // band in petals
    final free = room - lunules - bandOut - petal; // colour left outside the band
    echo = _clamp((u[7] - 0.45) / 0.2, 0, 1) * _clamp((free - 0.13) / 0.05, 0, 1); // thin second ring
    echoAt = bandOut + petal + _lerp(0.035, 0.06, u[7]);
    dot = _clamp((u[9] - 0.68) / 0.12, 0, 1); // one dot far out
    final e = echo != 0 ? 0.09 : 0.0;
    dotIn = free - e > 0.2 ? 1 : (margin > 0.26 ? 2 : 0); // 1 in the colour, 2 in the black
    dotAt = dotIn == 1 ? (bandOut + petal + e + room - lunules) / 2 : 1 - margin * 0.45;
  }
  late double margin, bandIn, bandOut, lunules, petal, echo, echoAt, dot, dotAt;
  late int dotIn;
}

/// Everything of one piece that can be drawn, built once and kept.
class _Art {
  _Art(Wing g) {
    final ink = _Inks(g.u), lay = _Layout(g.u), shape = _shapes[g.kind]!;
    for (final fore in [false, true]) {
      // the forewing lies over the hindwing
      final r = _reach(g.kind, fore), n = shape.sectors;
      final edge = _outline(fore ? shape.fore : shape.hind);
      final veins = Path();
      for (var k = 1; k < n; k++) {
        final a = r.pt(k / n, 0.3), b = r.pt(k / n, 1.25);
        veins
          ..moveTo(a.dx, a.dy)
          ..lineTo(b.dx, b.dy);
      }
      final band = _ring(r, n, lay.bandIn, lay.bandOut, petalOut: lay.petal);
      upper.add(_Piece(edge, [
        _Fill(edge, ink.colour),
        _Fill(band, ink.white),
        if (lay.echo > 0.05)
          _Fill(_ring(r, n, lay.echoAt, lay.echoAt + 0.03 * lay.echo, petalOut: lay.petal, petalIn: -lay.petal), ink.accent),
        _Fill(_ring(r, n, 1 - lay.margin, 1.3, petalIn: -lay.lunules), wingBlack),
        if (lay.dot > 0.05 && lay.dotIn != 0 && fore)
          _Fill(Path()..addOval(Rect.fromCircle(center: r.pt(0.3, lay.dotAt), radius: r.max * 0.06 * lay.dot)),
              lay.dotIn == 2 ? ink.white : ink.accent),
      ], veins, 0.55));
      // the underside is plain: one tone, and the band only as a slightly lighter ring
      under.add(_Piece(edge, [
        _Fill(edge, ink.under),
        _Fill(_ring(r, n, lay.bandIn, lay.bandOut), ink.underMark),
      ], null, 0));
    }
    // the flower: the same rings turned full circle around one point
    final r = _bloom(g.kind), n = _petals[g.kind]!;
    final edge = _ring(r, n, 0, 1);
    final cuts = Path();
    for (var k = 0; k < n; k++) {
      final a = r.pt(k / n, 0.06), b = r.pt(k / n, 1.3);
      cuts
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy);
    }
    flower = _Piece(edge, [
      _Fill(edge, ink.colour),
      // white from the centre out: no ring around a dot, which would read as an eye
      _Fill(_ring(r, n, 0, lay.bandOut, petalOut: math.max(lay.petal, 0.05)), ink.white),
      if (lay.echo > 0.05) _Fill(_ring(r, n, lay.echoAt, lay.echoAt + 0.03 * lay.echo), ink.accent),
      _Fill(_ring(r, n, 1 - math.min(lay.margin, 0.34), 1.3, petalIn: -lay.lunules), wingBlack),
    ], cuts, 0);
  }
  final List<_Piece> upper = [], under = [];
  late final _Piece flower;

  static final Map<String, _Art> _cache = {};
  static _Art of(Wing g) {
    if (_cache.length > 400) _cache.clear();
    return _cache.putIfAbsent(g._key, () => _Art(g));
  }
}

class _Fill {
  _Fill(this.path, this.color);
  final Path path;
  final Color color;
}

class _Piece {
  _Piece(this.clip, this.fills, this.cuts, this.cutWidth);
  final Path clip;
  final List<_Fill> fills;
  final Path? cuts;
  final double cutWidth;

  void paint(Canvas c, Color ground, {double? cut}) {
    c.save();
    c.clipPath(clip);
    final p = Paint()..isAntiAlias = true;
    for (final f in fills) {
      c.drawPath(f.path, p..color = f.color);
    }
    if (cuts != null) {
      // veins: hairline cuts, the ground under the butterfly showing through
      c.drawPath(
          cuts!,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = cut ?? cutWidth
            ..color = ground);
    }
    c.restore();
  }
}

// ---------- the flower's edge ----------
// Petals by source: six pointed (paper), eight round (essay), five round (blog).
const Map<String, int> _petals = {'arxiv': 6, 'essay': 8, 'blog': 5};
final Map<String, _Reach> _bloomCache = {};
_Reach _bloom(String kind) {
  return _bloomCache.putIfAbsent(kind, () {
    const n = 240, big = 46.0;
    final petals = _petals[kind]!, rho = <double>[], soft = <double>[];
    for (var i = 0; i <= n; i++) {
      final w = math.sin(petals * (i / n) * math.pi).abs();
      rho.add(big * (kind == 'arxiv' ? 0.62 + 0.38 * w * w : 0.72 + 0.28 * math.pow(w, 0.55)));
      soft.add(big * 0.86);
    }
    return _Reach(const [0, 0], const [-90, 270], n, rho, soft);
  });
}

// ---------- painters ----------
class _ButterflyPainter extends CustomPainter {
  _ButterflyPainter(this.wing, this.p, this.ground) : art = _Art.of(wing);
  final Wing wing;
  final double p; // 0 folded .. 1 open
  final Color ground;
  final _Art art;

  static const _widen = Cubic(.4, 0, .3, 1);
  static const _box = Rect.fromLTRB(-4, -72, 88, 80); // one side, in its own coordinates

  @override
  void paint(Canvas c, Size size) {
    final k = size.width / 168;
    c.save();
    c.scale(k);
    c.translate(84, 68); // viewBox -84 -68 168 144
    // Folded: the wings are half raised, so they look narrow, and plain. Opening
    // is one movement: both wings come down flat and their colour arrives.
    final sx = _lerp(.46, 1, _widen.transform(p));
    final up = _clamp((p - .15) / .45, 0, 1), un = 1 - _clamp((p - .55) / .45, 0, 1);
    for (final mirror in [1.0, -1.0]) {
      c.save();
      c.scale(mirror * sx, 1);
      if (up > 0) _layer(c, art.upper, up);
      if (un > 0) _layer(c, art.under, un);
      c.restore();
    }
    // the body is one plain stroke, with two hairlines
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = wingBlack;
    c.drawLine(const Offset(0, -12), const Offset(0, 21), ink..strokeWidth = 2.6);
    ink.strokeWidth = 0.55;
    c.drawPath(
        Path()
          ..moveTo(-0.6, -12)
          ..quadraticBezierTo(-3, -23, -9, -29)
          ..moveTo(0.6, -12)
          ..quadraticBezierTo(3, -23, 9, -29),
        ink);
    c.restore();
  }

  void _layer(Canvas c, List<_Piece> pieces, double opacity) {
    final layered = opacity < 1;
    if (layered) c.saveLayer(_box, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    for (final piece in pieces) {
      piece.paint(c, ground);
    }
    if (layered) c.restore();
  }

  @override
  bool shouldRepaint(_ButterflyPainter old) => old.p != p || old.wing._key != wing._key || old.ground != ground;
}

class _FlowerPainter extends CustomPainter {
  _FlowerPainter(this.wing, this.ground, this.cut);
  final Wing wing;
  final Color ground;
  final double cut;

  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 96);
    c.translate(48, 48); // viewBox -48 -48 96 96
    _Art.of(wing).flower.paint(c, ground, cut: cut);
    c.restore();
  }

  @override
  bool shouldRepaint(_FlowerPainter old) => old.wing._key != wing._key || old.ground != ground || old.cut != cut;
}

// ---------- widgets ----------
/// The mark of a piece. Folded while unread; when [open] turns true it opens
/// once, in one movement (not at all when the system asks for reduced motion).
class Butterfly extends StatefulWidget {
  const Butterfly({super.key, required this.wing, this.width = 40, required this.open, this.label});

  final Wing wing;
  final double width;
  final bool open;
  final String? label;

  @override
  State<Butterfly> createState() => _ButterflyState();
}

class _ButterflyState extends State<Butterfly> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1300), value: widget.open ? 1 : 0);

  @override
  void didUpdateWidget(Butterfly old) {
    super.didUpdateWidget(old);
    if (widget.open == old.open) return;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (widget.open && !still) {
      _c.forward(from: 0);
    } else {
      _c.value = widget.open ? 1 : 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.width * widget.wing.size, ground = Theme.of(context).scaffoldBackgroundColor;
    return Semantics(
      label: widget.label,
      image: widget.label != null,
      excludeSemantics: widget.label == null,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, _) => CustomPaint(size: Size(w, w * 144 / 168), painter: _ButterflyPainter(widget.wing, _c.value, ground)),
        ),
      ),
    );
  }
}

/// The flower of a piece he loved: its wing's rings turned full circle.
class Flower extends StatefulWidget {
  const Flower({super.key, required this.wing, this.size = 28, this.grow = false, this.cut = 1.6, this.label});

  final Wing wing;
  final double size;
  final bool grow; // plays the growing once, when first shown
  final double cut; // width of the cuts between petals, in the flower's own 96 units
  final String? label;

  @override
  State<Flower> createState() => _FlowerState();
}

class _FlowerState extends State<Flower> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: 1);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.grow && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ground = Theme.of(context).scaffoldBackgroundColor;
    final paint = CustomPaint(size: Size.square(widget.size), painter: _FlowerPainter(widget.wing, ground, widget.cut));
    return Semantics(
      label: widget.label,
      image: widget.label != null,
      excludeSemantics: widget.label == null,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _c,
          child: paint,
          builder: (_, child) =>
              Transform.scale(scale: _lerp(.05, 1, const Cubic(.3, 0, .2, 1).transform(_c.value)), child: child),
        ),
      ),
    );
  }
}

/// Renders one butterfly or flower to an image (for the app icon and tests).
Future<ui.Image> paintWing(Wing wing, {double width = 512, bool open = true, bool flower = false, Color ground = const Color(0xFFDFE4D8)}) {
  final rec = ui.PictureRecorder();
  final size = flower ? Size.square(width) : Size(width, width * 144 / 168);
  final canvas = Canvas(rec)..drawRect(Offset.zero & size, Paint()..color = ground);
  (flower ? _FlowerPainter(wing, ground, 1.6) : _ButterflyPainter(wing, open ? 1 : 0, ground)).paint(canvas, size);
  return rec.endRecording().toImage(size.width.round(), size.height.round());
}
