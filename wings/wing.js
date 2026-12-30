/* Papilio wings.
 *
 * A butterfly is drawn from a genome: ten numbers in 0..1 that come from the
 * text's embedding (see genome.js), the kind of source (wing shape) and the
 * length (size). Nothing is placed by hand per article.
 *
 * Drawing language: cut paper and a compass. Flat inks, no outlines, no
 * gradients. Every mark is a ring around the wing base: a band follows the
 * margin at a constant share of the way out; veins are hairline cuts where the
 * ground shows through. One ink black is shared by all. Seen flat from above.
 * The body is one plain stroke.
 *
 * Works in the browser (window.Papilio) and in Node (require).
 */
(function (root) {
  'use strict';

  var lerp = function (a, b, t) { return a + (b - a) * t; };
  var clamp = function (x, a, b) { return Math.min(b, Math.max(a, x)); };
  var n2 = function (x) { return (Math.round(x * 100) / 100).toString(); };
  var RAD = Math.PI / 180;

  /* ---------- wing outlines, right side, head up, body on x = 0 ---------- */
  /* Only M, C and Z, absolute, so the outline can be sampled without a DOM. */
  var SHAPES = {
    // research paper: long pointed forewing, hindwing drawn out to one point
    arxiv: {
      fore: 'M2,-8 C12,-34 40,-58 73,-61 C72,-44 63,-20 50,-3 C34,1 16,0 2,-2 Z',
      hind: 'M2,-4 C18,-10 40,-9 53,0 C60,11 58,28 51,42 C48,50 45,58 41,66 C37,59 31,53 24,49 C14,45 7,34 3,20 Z',
      foreBase: [2, -5], hindBase: [2, 0],
      foreA: [-62, 4], hindA: [-8, 96],
      sectors: [6, 6]
    },
    // essay: broad, round, generous
    essay: {
      fore: 'M2,-8 C8,-40 38,-64 62,-56 C80,-49 78,-14 54,3 C36,7 16,1 2,-2 Z',
      hind: 'M2,-4 C20,-10 48,-8 58,9 C66,30 50,58 31,60 C16,60 6,40 3,20 Z',
      foreBase: [2, -5], hindBase: [2, 0],
      foreA: [-70, 6], hindA: [-8, 98],
      sectors: [6, 6]
    },
    // blog post: small and compact, hindwing margin in three soft lobes
    blog: {
      fore: 'M2,-8 C10,-30 32,-49 61,-48 C63,-31 57,-12 46,-1 C32,2 14,1 2,-2 Z',
      hind: 'M2,-4 C16,-9 34,-7 46,0 C53,6 52,15 47,20 C52,26 48,37 39,39 C41,47 32,53 24,49 C14,46 6,34 3,18 Z',
      foreBase: [2, -5], hindBase: [2, 0],
      foreA: [-62, 4], hindA: [-8, 100],
      sectors: [5, 5]
    }
  };

  function parsePath(d) {
    var nums = d.replace(/[MCZ]/g, ' ').trim().split(/[\s,]+/).map(Number);
    var segs = [], x = nums[0], y = nums[1];
    for (var i = 2; i + 5 < nums.length; i += 6) {
      segs.push([x, y, nums[i], nums[i + 1], nums[i + 2], nums[i + 3], nums[i + 4], nums[i + 5]]);
      x = nums[i + 4]; y = nums[i + 5];
    }
    segs.push([x, y, x, y, nums[0], nums[1], nums[0], nums[1]]); // closing line
    return segs;
  }
  function sample(segs, per) {
    var pts = [];
    segs.forEach(function (s) {
      for (var k = 0; k < per; k++) {
        var t = k / per, m = 1 - t;
        pts.push([
          m * m * m * s[0] + 3 * m * m * t * s[2] + 3 * m * t * t * s[4] + t * t * t * s[6],
          m * m * m * s[1] + 3 * m * m * t * s[3] + 3 * m * t * t * s[5] + t * t * t * s[7]
        ]);
      }
    });
    return pts;
  }

  /* For one wing: how far the margin is from the base in each direction. */
  var reachCache = {};
  function reach(kind, which) {
    var key = kind + which;
    if (reachCache[key]) return reachCache[key];
    var S = SHAPES[kind];
    var base = which === 'fore' ? S.foreBase : S.hindBase;
    var A = which === 'fore' ? S.foreA : S.hindA;
    var pts = sample(parsePath(S[which]), 60);
    var N = 96, rho = new Array(N + 1).fill(0);
    pts.forEach(function (p) {
      var dx = p[0] - base[0], dy = p[1] - base[1];
      var a = Math.atan2(dy, dx) / RAD, r = Math.hypot(dx, dy);
      var f = (a - A[0]) / (A[1] - A[0]) * N;
      var i = Math.round(f);
      if (i >= 0 && i <= N && r > rho[i]) rho[i] = r;
    });
    // fill holes, then smooth a little so bands do not jitter
    for (var i = 0; i <= N; i++) if (!rho[i]) {
      var l = i - 1, r = i + 1;
      while (l >= 0 && !rho[l]) l--;
      while (r <= N && !rho[r]) r++;
      rho[i] = l < 0 ? rho[r] : r > N ? rho[l] : lerp(rho[l], rho[r], (i - l) / (r - l));
    }
    for (var pass = 0; pass < 2; pass++) {
      var c = rho.slice();
      for (var j = 1; j < N; j++) rho[j] = (c[j - 1] + 2 * c[j] + c[j + 1]) / 4;
    }
    var soft = rho.slice();
    for (var q = 0; q < 60; q++) {
      var c2 = soft.slice();
      for (var m = 1; m < N; m++) soft[m] = (c2[m - 1] + 2 * c2[m] + c2[m + 1]) / 4;
    }
    var out = { base: base, A: A, N: N, rho: rho, soft: soft, max: Math.max.apply(null, rho) };
    reachCache[key] = out;
    return out;
  }
  function rhoAt(R, f, t) { // f in 0..1 across the wing's angle range
    var x = clamp(f, 0, 1) * R.N, i = Math.min(R.N - 1, Math.floor(x));
    var exact = lerp(R.rho[i], R.rho[i + 1], x - i), soft = lerp(R.soft[i], R.soft[i + 1], x - i);
    var k = clamp((t - 0.55) / 0.4, 0, 1); k = k * k * (3 - 2 * k);
    return lerp(soft, exact, k);
  }
  function pt(R, f, t) { // angle share f, way out t (0 base .. 1 margin, may exceed)
    var a = lerp(R.A[0], R.A[1], f) * RAD, r = rhoAt(R, f, t) * t;
    return [R.base[0] + Math.cos(a) * r, R.base[1] + Math.sin(a) * r];
  }

  /* ---------- inks ---------- */
  var VIVID = [ // hue, lightness, chroma of a full flat ink at that hue
    [18, 0.60, 0.19], [45, 0.69, 0.18], [72, 0.80, 0.165], [98, 0.88, 0.17],
    [135, 0.74, 0.17], [165, 0.66, 0.13], [200, 0.66, 0.11], [235, 0.60, 0.13], [263, 0.50, 0.17]
  ];
  function vivid(h) {
    for (var i = 0; i < VIVID.length - 1; i++) {
      var a = VIVID[i], b = VIVID[i + 1];
      if (h <= b[0]) { var t = clamp((h - a[0]) / (b[0] - a[0]), 0, 1); return [lerp(a[1], b[1], t), lerp(a[2], b[2], t)]; }
    }
    return [VIVID[VIVID.length - 1][1], VIVID[VIVID.length - 1][2]];
  }
  var HUE0 = 18, HUE1 = 263; // red through yellow, green, blue. No purple.
  function foldHue(h) { // keep a hue inside the arc by reflecting at its ends
    if (h < HUE0) h = HUE0 + (HUE0 - h);
    if (h > HUE1) h = HUE1 - (h - HUE1);
    return clamp(h, HUE0, HUE1);
  }
  function ok(l, c, h) { return 'oklch(' + n2(l) + ' ' + (Math.round(c * 1000) / 1000) + ' ' + Math.round(h) + ')'; }

  var BLACK = 'oklch(0.22 0.015 250)';

  /* Three inks for every butterfly: its colour, paper white, and the one black
     all of them share. A second colour only for the thin ring and the dot. */
  function inks(u) {
    var hue = lerp(HUE0, HUE1, u[0]);
    var off = lerp(-58, 58, u[2]);
    if (Math.abs(off) < 26) off = off < 0 ? -26 : 26;
    var hue2 = foldHue(hue + off);
    var v = vivid(hue), v2 = vivid(hue2);
    return {
      hue: hue, hue2: hue2,
      colour: ok(v[0], v[1], hue),
      white: ok(0.957, 0.028, hue2),
      accent: ok(v2[0], v2[1], hue2),
      black: BLACK,
      under: ok(0.66, 0.03, hue), underMark: ok(0.74, 0.03, hue),
      body: BLACK
    };
  }

  /* ---------- pattern, as regions in (angle share, way out) ---------- */
  function pathFromPoints(pts) {
    return 'M' + pts.map(function (p) { return n2(p[0]) + ',' + n2(p[1]); }).join('L') + 'Z';
  }
  function ringPath(R, nSec, tIn, tOut, opt) {
    // a band between two "way out" values. Its edges may swell between the
    // veins (petalIn, petalOut): the band then reads as a row of petals.
    opt = opt || {};
    var per = 8, steps = per * nSec, inner = [], outer = [];
    for (var i = 0; i <= steps; i++) {
      var f = i / steps, frac = (i % per) / per, bow = Math.sin(Math.PI * frac);
      inner.push(pt(R, f, Math.max(0, tIn - (opt.petalIn || 0) * bow)));
      outer.push(pt(R, f, tOut + (opt.petalOut || 0) * bow));
    }
    return pathFromPoints(inner.concat(outer.reverse()));
  }

  /* The rings, from the body outward: colour, white band, colour, black edge.
     Nothing switches: every number only moves an edge, so two texts that are
     close in meaning differ by a little, never by a different kind of wing. */
  function layout(u) {
    var L = {};
    var dark = clamp(0.7 * u[1] + 0.3 * u[3], 0, 1);          // how much black
    L.margin = dark < 0.22 ? 0.045 : lerp(0.045, 0.5, Math.pow((dark - 0.22) / 0.78, 1.25));
    var room = 1 - L.margin;
    var light = clamp(0.7 * (1 - u[1]) + 0.3 * u[5], 0, 1);   // how much white
    var w = lerp(0.10, 0.46, Math.pow(light, 1.3)) * room;
    var at = lerp(0.34, 0.58, u[4]) * room;
    L.bandIn = at - w / 2; L.bandOut = Math.min(at + w / 2, room - 0.07);
    // u8 pulls the white in to the body; it also closes a core too small to read
    L.bandIn = Math.max(0, L.bandIn - 0.5 * Math.max(0, u[8] - 0.5));
    if (L.bandIn < 0.2 || room < 0.72) L.bandIn = 0;   // no small shapes beside the body
    L.lunules = L.margin > 0.1 ? lerp(0, 0.05, clamp((u[3] - 0.5) / 0.5, 0, 1)) : 0;  // edge in arcs
    L.petal = lerp(0, 0.05, clamp((u[6] - 0.5) / 0.5, 0, 1));                            // band in petals
    var free = room - L.lunules - L.bandOut - L.petal;                                    // colour left outside the band
    L.echo = clamp((u[7] - 0.45) / 0.2, 0, 1) * clamp((free - 0.13) / 0.05, 0, 1);        // thin second ring, grows in
    L.echoAt = L.bandOut + L.petal + lerp(0.035, 0.06, u[7]);
    L.dot = clamp((u[9] - 0.68) / 0.12, 0, 1);                                            // one dot far out, grows in
    L.dotIn = free - (L.echo ? 0.09 : 0) > 0.2 ? 'colour' : (L.margin > 0.26 ? 'black' : null);
    L.dotAt = L.dotIn === 'colour' ? (L.bandOut + L.petal + (L.echo ? 0.09 : 0) + room - L.lunules) / 2 : 1 - L.margin * 0.45;
    return L;
  }

  function wingMarks(kind, which, u, ink) {
    var S = SHAPES[kind], R = reach(kind, which);
    var nSec = S.sectors[which === 'fore' ? 0 : 1], L = layout(u);
    var out = '';
    var paint = function (d, fill) { out += '<path d="' + d + '" fill="' + fill + '"/>'; };

    paint(ringPath(R, nSec, L.bandIn, L.bandOut, { petalOut: L.petal }), ink.white);
    if (L.echo > 0.05) paint(ringPath(R, nSec, L.echoAt, L.echoAt + 0.03 * L.echo, { petalOut: L.petal, petalIn: -L.petal }), ink.accent);
    paint(ringPath(R, nSec, 1 - L.margin, 1.3, { petalIn: -L.lunules }), ink.black);
    if (L.dot > 0.05 && L.dotIn && which === 'fore') {
      var cd = pt(R, 0.3, L.dotAt), rd = R.max * 0.06 * L.dot;
      out += '<circle cx="' + n2(cd[0]) + '" cy="' + n2(cd[1]) + '" r="' + n2(rd) + '" fill="' + (L.dotIn === 'black' ? ink.white : ink.accent) + '"/>';
    }
    // veins: hairline cuts, the ground under the butterfly showing through
    var vd = '';
    for (var k = 1; k < nSec; k++) {
      var p0 = pt(R, k / nSec, 0.3), p1 = pt(R, k / nSec, 1.25);
      vd += 'M' + n2(p0[0]) + ',' + n2(p0[1]) + 'L' + n2(p1[0]) + ',' + n2(p1[1]);
    }
    out += '<path d="' + vd + '" fill="none" stroke="var(--wing-cut, #dfe4d8)" stroke-width="0.55"/>';
    return out;
  }

  function underMarks(kind, which, u, ink) {
    // the underside is plain: one tone, and the band only as a slightly darker ring
    var S = SHAPES[kind], R = reach(kind, which), nSec = S.sectors[which === 'fore' ? 0 : 1], L = layout(u);
    return '<path d="' + ringPath(R, nSec, L.bandIn, L.bandOut, {}) + '" fill="' + ink.underMark + '"/>';
  }

  var uid = 0;
  /* One half (the right one) as SVG markup. side: 'upper' colours, 'under' plain. */
  function half(kind, u, ink, side, id) {
    var S = SHAPES[kind], s = '';
    ['hind', 'fore'].forEach(function (w) { // forewing lies over the hindwing
      var clip = id + w + side;
      s += '<clipPath id="' + clip + '"><path d="' + S[w] + '"/></clipPath>';
      s += '<g clip-path="url(#' + clip + ')">';
      s += '<path d="' + S[w] + '" fill="' + (side === 'upper' ? ink.colour : ink.under) + '"/>';
      s += side === 'upper' ? wingMarks(kind, w, u, ink) : underMarks(kind, w, u, ink);
      s += '</g>';
    });
    return s;
  }

  /* size from length in words: a note is small, a long essay large */
  function sizeFromWords(words) {
    if (!words) return 1;
    var t = (Math.log(words) - Math.log(400)) / (Math.log(14000) - Math.log(400));
    return lerp(0.74, 1.22, clamp(t, 0, 1));
  }

  /* The whole butterfly as one <svg>. opts: {open: true|false, px: width in px at size 1, title} */
  function svg(g, opts) {
    opts = opts || {};
    var kind = SHAPES[g.kind] ? g.kind : 'blog';
    var ink = inks(g.u), id = 'w' + (++uid) + '-';
    var open = opts.open !== false;
    var px = (opts.px || 120) * (opts.scale === false ? 1 : (g.size || 1));
    var body = '<path d="M0,-12V21" stroke="' + ink.body + '" stroke-width="2.6" stroke-linecap="round"/>' +
      '<path d="M-0.6,-12Q-3,-23 -9,-29M0.6,-12Q3,-23 9,-29" fill="none" stroke="' + ink.body + '" stroke-width="0.55" stroke-linecap="round"/>';
    var s = '<svg class="bf ' + (open ? 'is-open' : 'is-closed') + '" data-kind="' + kind + '" viewBox="-84 -68 168 144" width="' + n2(px) + '" height="' + n2(px * 144 / 168) + '"' +
      (opts.title ? ' role="img" aria-label="' + String(opts.title).replace(/"/g, '&quot;') + '"' : ' aria-hidden="true"') + '>';
    // each side: the coloured upper face and the plain folded face, one over the other
    var side = function (tag) {
      return '<g class="bf-side"><g class="bf-up">' + half(kind, g.u, ink, 'upper', id + tag) + '</g><g class="bf-un">' + half(kind, g.u, ink, 'under', id + tag) + '</g></g>';
    };
    s += side('r') + '<g transform="scale(-1,1)">' + side('l') + '</g>';
    s += body + '</svg>';
    return s;
  }

  /* ---------- the flower of a piece he loved ---------- */
  /* The same rings as the wing, turned full circle around one point. Petals by
     source: six pointed (paper), eight round (essay), five round (blog). */
  var PETALS = { arxiv: 6, essay: 8, blog: 5 }, bloomCache = {};
  function bloom(kind) {
    if (bloomCache[kind]) return bloomCache[kind];
    var n = PETALS[kind], N = 240, rho = [], soft = [], R = 46;
    for (var i = 0; i <= N; i++) {
      var w = Math.abs(Math.sin(n * (i / N) * Math.PI));
      rho.push(R * (kind === 'arxiv' ? 0.62 + 0.38 * w * w : 0.72 + 0.28 * Math.pow(w, 0.55)));
      soft.push(R * 0.86);
    }
    return (bloomCache[kind] = { base: [0, 0], A: [-90, 270], N: N, rho: rho, soft: soft, max: R });
  }
  function flower(g, opts) {
    opts = opts || {};
    var kind = SHAPES[g.kind] ? g.kind : 'blog', ink = inks(g.u), L = layout(g.u), R = bloom(kind), n = PETALS[kind];
    var px = opts.px || 28, out = '';
    var edge = ringPath(R, n, 0, 1, {});
    var id = 'f' + (++uid);
    out += '<clipPath id="' + id + '"><path d="' + edge + '"/></clipPath><g clip-path="url(#' + id + ')">';
    out += '<path d="' + edge + '" fill="' + ink.colour + '"/>';
    // white from the centre out: no ring around a dot, which would read as an eye
    out += '<path d="' + ringPath(R, n, 0, L.bandOut, { petalOut: Math.max(L.petal, 0.05) }) + '" fill="' + ink.white + '"/>';
    if (L.echo > 0.05) out += '<path d="' + ringPath(R, n, L.echoAt, L.echoAt + 0.03 * L.echo, {}) + '" fill="' + ink.accent + '"/>';
    out += '<path d="' + ringPath(R, n, 1 - Math.min(L.margin, 0.34), 1.3, { petalIn: -L.lunules }) + '" fill="' + ink.black + '"/>';
    var vd = '';
    for (var k = 0; k < n; k++) { var p0 = pt(R, k / n, 0.06), p1 = pt(R, k / n, 1.3); vd += 'M' + n2(p0[0]) + ',' + n2(p0[1]) + 'L' + n2(p1[0]) + ',' + n2(p1[1]); }
    out += '<path d="' + vd + '" fill="none" stroke="var(--wing-cut, #dfe4d8)" stroke-width="' + (opts.cut || 1.6) + '"/></g>';
    return '<svg class="fl" viewBox="-48 -48 96 96" width="' + px + '" height="' + px + '"' + (opts.title ? ' role="img" aria-label="' + String(opts.title).replace(/"/g, '&quot;') + '"' : ' aria-hidden="true"') + '>' + out + '</svg>';
  }

  root.Papilio = root.Papilio || {};
  root.Papilio.wing = { svg: svg, flower: flower, inks: inks, sizeFromWords: sizeFromWords, SHAPES: SHAPES };
  if (typeof module !== 'undefined' && module.exports) module.exports = root.Papilio.wing;
})(typeof window !== 'undefined' ? window : globalThis);
