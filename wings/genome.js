/* From a text's embedding to the ten numbers its wings are drawn from.
 * The atlas (atlas.js) is fitted once and then frozen, so the same article is
 * the same butterfly on every day, and texts that mean similar things get
 * numbers close to each other. */
(function (root) {
  'use strict';
  function genome(embedding, atlas, kind, words) {
    var u = [];
    for (var k = 0; k < atlas.comps.length; k++) {
      var c = atlas.comps[k], z = 0;
      for (var i = 0; i < c.length; i++) z += (embedding[i] - atlas.mean[i]) * c[i];
      var q = atlas.quantiles[k], n = q.length - 1, j = 0;
      if (z <= q[0]) { u.push(0); continue; }
      if (z >= q[n]) { u.push(1); continue; }
      while (z > q[j + 1]) j++;
      u.push((j + (z - q[j]) / (q[j + 1] - q[j] || 1)) / n);
    }
    return { u: u, kind: kind, size: root.Papilio.wing.sizeFromWords(words) };
  }
  root.Papilio = root.Papilio || {};
  root.Papilio.genome = genome;
  if (typeof module !== 'undefined' && module.exports) module.exports = genome;
})(typeof window !== 'undefined' ? window : globalThis);
