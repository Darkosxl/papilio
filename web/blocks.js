// The server's blocks (API.md) as elements. Each top block carries data-i, its index in `body` as the
// server counts it, unknown ones included: that is what a place means on every device.
import { h, external, formula } from './dom.js';

const list = v => Array.isArray(v) ? v : [];

export function inline(runs) {
  return list(runs).map(r => {
    if (!r || typeof r !== 'object') return null;
    if (typeof r.tex === 'string') return formula(r.tex, r.alt, false);
    if (typeof r.t !== 'string') return null;
    let out = document.createTextNode(r.t);
    for (const [on, tag] of [[r.code, 'code'], [r.sup, 'sup'], [r.sub, 'sub'], [r.i, 'em'], [r.b, 'strong']]) if (on) out = h(tag, {}, out);
    return r.href ? external(r.href, {}, out) : out;
  });
}

const picture = i => typeof i?.src === 'string' && i.src.startsWith('/v1/media/')
  ? h('img', { src: i.src, alt: i.alt || '', width: i.w, height: i.h, decoding: 'async' }) : null;
const captioned = (label, caption) => label || list(caption).length
  ? h('figcaption', {}, label ? h('span', { class: 'label' }, label + ' ') : null, inline(caption)) : null;

export function block(b) {
  switch (b?.b) {
    case 'h': return h('h' + Math.min(4, Math.max(2, b.level | 0 || 2)), {}, inline(b.t));
    case 'p': return h('p', {}, inline(b.t));
    case 'list': return h(b.ordered ? 'ol' : 'ul', { start: b.ordered ? b.start : null }, list(b.items).map(item => h('li', {}, list(item).map(block))));
    case 'quote': return h('blockquote', {}, list(b.blocks).map(block));
    case 'code': return h('pre', {}, h('code', {}, String(b.text ?? '')));
    case 'math': return h('div', { class: 'math' }, formula(String(b.tex ?? ''), b.alt, true), b.label ? h('span', { class: 'label' }, b.label) : null);
    case 'fig': return h('figure', {}, list(b.images).map(picture), captioned(b.label, b.caption));
    case 'table': return h('figure', {}, captioned(b.label, b.caption), h('div', { class: 'wide' }, h('table', {},
      list(b.rows).map(row => h('tr', {}, list(row).map(c => h(c?.head ? 'th' : 'td',
        { colspan: c?.cols > 1 ? c.cols : null, rowspan: c?.rows > 1 ? c.rows : null }, inline(c?.t))))))));
    case 'rule': return h('hr');
    case 'fold': return h('details', {}, h('summary', {}, inline(b.t)),
      list(b.blocks).map((x, j) => { const el = block(x); el?.setAttribute('data-inner', j); return el; }));
    case 'notes': return h('ol', { class: 'notes' }, list(b.items).map(n => h('li', { 'data-n': n?.n }, h('span', { class: 'label' }, String(n?.n ?? '') + ' '), inline(n?.t))));
    default: return null;
  }
}

export const body = blocks => list(blocks).map((b, i) => { const el = block(b); el?.setAttribute('data-i', i); return el; });

// ---- where an answer's quoted words stand
const letters = s => s.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '');

function textRange(root, words) {
  const walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT), map = [];
  let all = '';
  for (let node; (node = walk.nextNode());) {
    for (let k = 0; k < node.data.length; k++) {
      for (const c of letters(node.data[k])) { all += c; map.push([node, k]); }
    }
  }
  const at = all.indexOf(words);
  if (at < 0) return null;
  const range = new Range();
  range.setStart(...map[at]);
  const [end, k] = map[at + words.length - 1];
  range.setEnd(end, k + 1);
  return range;
}

/* The element holding a passage {block, inner?, text}, and the exact words if they can be found in it. */
export function findPassage(article, p) {
  const words = letters(p.text || '');
  if (!words) return null;
  const at = p.block < 0 ? article.querySelector('.abstract') : article.querySelector(`[data-i="${p.block}"]`);
  const first = at && p.inner != null ? at.querySelector(`[data-inner="${p.inner}"]`) || at : at;
  for (const el of [first, ...article.querySelectorAll('.abstract, [data-i]')]) {
    if (!el) continue;
    const range = textRange(el, words);
    if (range) return { el, range };
  }
  return first ? { el: first, range: null } : null;
}

export function showPassage(found) {
  for (let d = found.el.closest('details'); d; d = d.parentElement.closest('details')) d.open = true;
  const rect = (found.range || found.el).getBoundingClientRect();
  window.scrollBy({ top: rect.top - window.innerHeight / 3 });
  globalThis.CSS?.highlights?.delete('passage');
  if (found.range && globalThis.CSS?.highlights) CSS.highlights.set('passage', new Highlight(found.range));
  else { found.el.classList.add('found'); setTimeout(() => found.el.classList.remove('found'), 2500); }
}
