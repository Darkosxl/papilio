import { h, butterfly, flower } from './dom.js';
import { get, sessionEnds, logout } from './api.js';
import { event, pending, sawTitle, localStamp, zone, flush } from './sync.js';
import { weekday, dayAndMonth, countLine, notReadyLine, meta, begun } from './words.js';

// the server's list with what is not yet sent laid over it
function overlaid(m) {
  const last = {};
  for (const e of pending()) if (e.type === 'vote' || e.type === 'swap') last[`${e.type} ${e.piece}`] = e;
  const items = [...m.items], spares = m.spares && [...m.spares];
  for (const e of Object.values(last)) {
    const i = items.findIndex(p => p.id === e.piece);
    if (i < 0) continue;
    if (e.type === 'vote') items[i] = { ...items[i], vote: e.value };
    else if (e.value === '') items.splice(i, 1);
    else if (e.value) {
      const s = spares?.findIndex(p => p.id === e.value) ?? -1;
      if (s >= 0) items[i] = spares.splice(s, 1)[0];
    }
  }
  return { ...m, items, ...(spares ? { spares } : {}) };
}

export function morningView(app) {
  const el = h('main', { class: 'page morning' });
  let data = null, undo = null, timer = null, alive = true;
  const waiting = new Map(), told = new Set();
  const watch = new IntersectionObserver(entries => {
    for (const e of entries) {
      const id = e.target.dataset.id;
      clearTimeout(waiting.get(id)); waiting.delete(id);
      if (e.intersectionRatio >= .5 && !told.has(id)) waiting.set(id, setTimeout(() => {
        if (document.hidden) return;
        told.add(id);
        sawTitle({ morning: data.date, piece: id, position: Number(e.target.dataset.position), at: localStamp(), zone: zone() });
        flush();
      }, 1000));
    }
  }, { threshold: .5 });

  function swap(piece) {
    const i = data.items.indexOf(piece), by = data.spares[0] || null;
    if (by) data.items.splice(i, 1, data.spares.shift()); else data.items.splice(i, 1);
    event('swap', { piece: piece.id, value: by ? by.id : '' });
    clearTimeout(timer);
    undo = by && { swept: piece, by };
    if (undo) timer = setTimeout(() => { undo = null; el.querySelector('.undo')?.remove(); }, 6000);
    draw();
  }

  function back() {
    const { swept, by } = undo, i = data.items.indexOf(by);
    clearTimeout(timer); undo = null;
    if (i < 0) return;
    data.items.splice(i, 1, swept); data.spares.unshift(by);
    event('swap', { piece: swept.id, value: null });
    draw();
  }

  function row(p, i) {
    const gone = p.vote === 'no', about = [meta(p), begun(p)].filter(Boolean).join(' · ');
    return h('article', { class: 'row' + (gone ? ' gone' : ''), 'data-id': p.id, 'data-position': i },
      h('a', { href: `/piece/${encodeURIComponent(p.id)}`, 'data-nav': true, onclick: () => app.opening = { from: 'morning', morning: data.date, position: i } },
        h('div', { class: 'mark' }, gone ? null : butterfly(p.wing, p.read), p.vote === 'love' ? flower(p.wing, 17) : null),
        h('div', { class: 'words' },
          p.far ? h('p', { class: 'far' }, 'FROM FAR AWAY') : null,
          h('h2', {}, p.title),
          p.line && !gone ? h('p', { class: 'line', 'data-cuts': JSON.stringify(p.cuts || []) }, p.line) : null,
          h('p', { class: 'about' }, about, p.read ? h('span', { class: 'sr' }, ' Read') : null, p.vote === 'like' ? ' · Liked' : null))),
      h('div', { class: 'aside' },
        data.spares ? h('button', { class: 'dismiss', title: 'Swap for another', 'aria-label': `Swap for another: ${p.title}`, onclick: () => swap(p) }, '×') : null,
        undo && undo.by === p ? h('button', { class: 'word undo', onclick: back }, 'Undo') : null));
  }

  // as much of the piece's own sentence as fits two lines, cut only where the server says it may be
  function fit() {
    for (const p of el.querySelectorAll('.line')) {
      const full = p.textContent, chars = Array.from(full), fits = () => p.scrollHeight <= parseFloat(getComputedStyle(p).lineHeight) * 2 + 2;
      const cuts = JSON.parse(p.dataset.cuts).filter(c => c >= 1 && c < chars.length).sort((a, b) => b - a);
      let ok = fits();
      for (const c of cuts) { if (ok) break; p.textContent = chars.slice(0, c).join('').replace(/[\s,;:]+$/, '') + '…'; ok = fits(); }
      if (!ok) p.remove();
    }
  }

  function foot() {
    const days = Math.max(0, Math.ceil((sessionEnds() - Date.now()) / 86400000));
    return h('footer', {}, h('p', {}, `Signed in for ${days} more ${days === 1 ? 'day' : 'days'}.`),
      h('button', { class: 'word', onclick: () => logout(false) }, 'Sign out'), h('button', { class: 'word', onclick: () => logout(true) }, 'Sign out everywhere'));
  }

  function draw() {
    watch.disconnect();
    const m = data;
    const late = m.ready ? null : m.note?.trim() || notReadyLine(m.ready_at);
    el.replaceChildren(...[
      h('nav', { class: 'top' }, h('a', { href: '/learn', 'data-nav': true }, 'Learn'), h('a', { href: '/garden', 'data-nav': true }, 'Garden →')),
      h('header', { class: 'head' },
        m.date ? [h('p', { class: 'kicker' }, weekday(m.date).toUpperCase()), h('h1', {}, dayAndMonth(m.date)),
          h('p', { class: 'count' }, countLine(m.came ?? m.items.length, m.came_far ?? m.items.filter(p => p.far).length)),
          late ? h('p', { class: 'late' }, late) : null]
          : h('p', { class: 'count' }, late || countLine(0, 0))),
      h('div', { class: 'rows' }, m.items.map(row)),
      m.date ? h('p', { class: 'done' }, 'That is all for today.') : null,
      foot()].filter(Boolean));
    fit();
    el.querySelectorAll('.row').forEach(r => watch.observe(r));
  }

  async function refresh() {
    if (document.hidden) return;      // the server counts a day he asked for the list
    await flush();
    try {
      const fresh = overlaid(await get('/v1/morning'));
      if (!alive) return;
      if (data && JSON.stringify(data) === JSON.stringify(fresh)) return;
      data = fresh; undo = null; draw();
    } catch { if (alive && !data) el.replaceChildren(h('p', { class: 'count' }, 'No connection yet. Reload to try again.')); }
  }

  return { el, refresh, ready: () => document.fonts.ready.then(refresh), leave: () => { alive = false; watch.disconnect(); clearTimeout(timer); waiting.forEach(clearTimeout); } };
}
