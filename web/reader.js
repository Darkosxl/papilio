import { h, external, flower } from './dom.js';
import { get } from './api.js';
import { inline, body } from './blocks.js';
import { AskPanel } from './ask.js';
import { newLesson } from './learn.js';
import { Visit, event, pending, flush, unsent } from './sync.js';
import { authorLine, pieceDate } from './words.js';

const VOTES = [['love', 'Love'], ['like', 'Like'], ['no', 'Not for me']];
const SAID = { love: 'Planted.', like: 'Resting here today.', no: 'Flown.' };

export function readerView(app, id) {
  const el = h('div', { class: 'reader' });
  const how = app.opening || history.state?.how || { from: 'other' };
  app.opening = null;
  history.replaceState({ ...history.state, how }, '');
  const newVisit = () => new Visit(id, how.from, how.morning, how.position);
  let piece = null, visit = newVisit(), ask = null, alive = true, article = null, header = null, ready = false, selected = '';
  let askButton = null;
  // the place the server gave last, how often the text has moved, and when he last touched it
  let known = null, moves = 0, lastTouch = performance.now(), refreshing = false;

  const vote = v => { piece.vote = v; event('vote', { piece: id, value: v }); drawVotes(v !== null); };

  function drawVotes(grown) {
    for (const box of el.querySelectorAll('.votes')) {
      const v = piece.vote;
      box.replaceChildren(...(v
        ? [v === 'love' && box.classList.contains('end') ? flower(piece.wing, 30) : null, h('span', { class: 'said', role: 'status' }, SAID[v]), h('button', { class: 'word', onclick: () => vote(null) }, 'Undo')]
        : VOTES.map(([value, name]) => h('button', { class: 'word', onclick: () => vote(value) }, name))).filter(Boolean));
      if (grown) box.querySelector('.fl')?.classList.add('grow');
    }
  }

  const pdfHref = () => `/v1/pieces/${encodeURIComponent(id)}/pdf${piece.text === 'pdf' && piece.place != null ? '#page=' + (piece.place + 1) : ''}`;
  const pdfLink = (words, attrs = {}) => h('a', { ...attrs, 'data-pdf': true, href: pdfHref(), target: '_blank', rel: 'noopener' }, words);

  function toggleAsk(passage) {
    if (ask && passage === undefined) return closeAsk();
    if (!ask) {
      ask = new AskPanel(id, article, closeAsk);
      el.append(ask.el); document.body.classList.add('asking'); ask.load();
    }
    if (passage) ask.quoteThis(passage);
    ask.input.focus({ preventScroll: true });
  }
  function closeAsk() {
    if (!ask) return false;
    ask.alive = false; ask.el.remove(); ask = null; document.body.classList.remove('asking');
    return true;
  }

  function render() {
    const p = piece, readable = p.text === 'full' && p.body;
    const from = [p.source, pieceDate(p)].filter(Boolean).join(' · ');
    const original = () => external(p.url, { class: 'original', onclick: () => { visit.original(); flush(); } },
      p.kind === 'arxiv' ? 'The paper at arXiv ↗' : `Read it at ${new URL(p.url).hostname.replace(/^www\./, '')} ↗`);
    document.title = `${p.title} · Papilio`;
    header = h('header', { class: 'bar' },
      h('a', { href: how.from === 'garden' ? '/garden' : '/', 'data-nav': true, class: 'back' }, how.from === 'garden' ? '← GARDEN' : '← MORNING'),
      h('span', { class: 'gap' }),
      external(p.url, { onclick: () => { visit.original(); flush(); } }, 'Source ↗'),
      p.pdf ? pdfLink('PDF ↗') : null,
      h('span', { class: 'votes top-votes' }),
      readable ? h('button', { class: 'word', onclick: () => toggleAsk(), title: 'Ask (a)' }, 'Ask') : null,
      p.text === 'full' || p.text === 'pdf' ? h('button', { class: 'word', onclick: () => newLesson(app, '', id), title: 'A lesson from this article' }, 'Learn this') : null);
    article = h('div', { class: 'article' },
      readable && p.abstract_t?.length ? h('section', { class: 'abstract' }, h('h2', {}, 'Abstract'), h('p', {}, inline(p.abstract_t))) : null,
      readable ? body(p.body) : null);
    const notes = p.gone ? h('p', {}, 'The text is no longer kept here.')
      : p.text === 'pdf' && p.pdf ? h('p', {}, pdfLink('Open the PDF ↗', { class: 'original' }))
      : !readable ? h('p', {}, 'The text is not kept here; it is at its source.') : null;
    askButton = h('button', { class: 'pill float', hidden: true, onmousedown: e => e.preventDefault(), onclick: () => { toggleAsk(selected); getSelection().removeAllRanges(); } }, 'Ask about this');
    el.replaceChildren(header,
      h('main', { class: 'page column' },
        h('p', { class: 'kicker' }, from.toUpperCase()), h('h1', {}, p.title),
        p.authors?.length ? h('p', { class: 'authors' }, authorLine(p.authors)) : null,
        notes, article,
        p.url ? h('p', {}, original()) : null,
        h('div', { class: 'votes end', role: 'group', 'aria-label': 'Your vote' })),
      askButton);
    if (ask) { el.append(ask.el); ask.article = article; }
    drawVotes(false);
  }

  // ---- where he stands
  const inset = () => header?.getBoundingClientRect().height || 0;

  function measure() {
    if (!ready || !alive || piece.text !== 'full' || !article?.firstElementChild) return;
    const rect = article.getBoundingClientRect(), top = inset() + 1;
    if (!rect.height) return;
    const rows = article.querySelectorAll(':scope > .abstract, :scope > [data-i]');
    let at = rows[rows.length - 1];
    for (const r of rows) if (r.getBoundingClientRect().bottom > top) { at = r; break; }
    const percent = y => Math.min(100, Math.max(0, (y - rect.top) / rect.height * 100));
    visit.rev = piece.rev;
    visit.stands({ bottom: percent(innerHeight), middle: percent(innerHeight / 2), place: Number(at.dataset.i ?? 0), end: percent(innerHeight + 1) > 99.9999 });
  }

  function goTo(place) {
    const rows = [...article.querySelectorAll(':scope > [data-i]')];
    const target = place > 0 && place < piece.body.length ? rows.filter(r => Number(r.dataset.i) <= place).at(-1) : null;
    scrollTo(0, target ? target.getBoundingClientRect().top + scrollY - inset() : 0);
  }

  const frame = () => new Promise(r => requestAnimationFrame(() => r()));

  // lay the text out, go back to the place, and only then start to say where he is
  async function settle(place) {
    ready = false;
    await document.fonts.ready;
    await frame();
    if (!alive) return;
    if (piece.text === 'full' && place !== null) goTo(place);
    await frame();
    ready = true;
    if (piece.text === 'full') measure();
    else { visit.stands({ bottom: 0, middle: 0, place: null, end: false }); visit.rev = piece.rev; }
    visit.save(); flush();
  }

  async function fetchPiece() {
    let p;
    try { p = await get(`/v1/pieces/${encodeURIComponent(id)}`); }
    catch (e) {
      if (e.status !== 410) throw e;
      p = { ...e.body.error.piece, gone: true };
    }
    for (const x of pending()) if (x.type === 'vote' && x.piece === id) p.vote = x.value;
    return p;
  }

  async function open() {
    await flush();
    try { piece = await fetchPiece(); }
    catch (e) {
      el.replaceChildren(h('main', { class: 'page' }, h('p', {}, e.status === 404 ? 'No such piece.' : 'It comes when there is a connection.'), h('a', { href: '/', 'data-nav': true }, '← Morning')));
      return;
    }
    if (!alive) return;
    known = piece.place;
    render();
    await settle(piece.place ?? 0);
  }

  // back after a while: what the phone did meanwhile shows. The text moves only if he read on over there,
  // and never under his hands.
  async function refresh() {
    if (!piece || !ready || refreshing) return;
    refreshing = true;
    try {
      measure(); visit.save();
      const mine = visit.place, before = moves;
      await flush();
      const waiting = unsent(visit.id);
      const fresh = await fetchPiece();
      if (!alive) return;
      const newText = fresh.rev !== piece.rev || fresh.text !== piece.text;
      // the server has another place than ours: a visit opened later, on another device
      const elsewhere = !waiting && fresh.text === 'full' && fresh.place != null && fresh.place !== mine;
      const was = known, voted = fresh.vote !== piece.vote;
      piece = fresh; known = fresh.place;
      for (const a of el.querySelectorAll('a[data-pdf]')) a.href = pdfHref();
      ask?.load();
      if (newText || elsewhere) {
        visit.close(); visit = newVisit();
        if (newText) { render(); await settle(piece.place ?? 0); }
        else await settle(fresh.place !== was && moves === before ? fresh.place : null);
      } else if (voted) drawVotes(false);
    } catch {} finally { refreshing = false; }
  }

  const awake = () => {
    const now = performance.now(), idle = now - lastTouch > 60000;
    lastTouch = now;
    visit.touched();
    if (idle && !document.hidden) refresh();
  };

  let asked = false;
  const onScroll = () => {
    moves++;
    awake();
    if (asked) return;
    asked = true;
    requestAnimationFrame(() => { asked = false; measure(); });
  };
  const onTouch = () => awake();
  const onSelect = () => {
    const s = getSelection(), text = s.toString().trim();
    selected = text && article?.contains(s.anchorNode) && article.contains(s.focusNode) && text.length <= 6000 ? text : '';
    if (askButton) askButton.hidden = !selected;
  };
  // leaving the tab: see what the server has now, so that a phone's visit from before this moment is not taken
  // for reading done since, and does not move the text on the way back
  async function onHide() {
    visit.front(!document.hidden);
    if (!document.hidden) return;
    measure(); visit.save();
    await flush(true);
    if (!ready) return;
    try {
      const seen = await fetchPiece();
      if (alive && document.hidden && performance.now() - lastTouch < 60000) known = seen.place;      // only if he was reading here
    } catch {}
  }
  const onPageHide = () => { visit.front(false); visit.save(); flush(true); };
  const listen = [[window, 'scroll', onScroll], [window, 'resize', onScroll], [window, 'pointerdown', onTouch], [window, 'pointermove', onTouch], [window, 'keydown', onTouch],
    [window, 'wheel', onTouch], [document, 'selectionchange', onSelect], [document, 'visibilitychange', onHide], [window, 'pagehide', onPageHide]];
  for (const [t, n, f] of listen) t.addEventListener(n, f, { passive: true });
  const saving = setInterval(() => { if (!document.hidden && ready) { measure(); visit.save(); flush(); } }, 15000);

  return {
    el, ready: open, refresh: () => { lastTouch = performance.now(); return refresh(); },
    toggleAsk: () => piece?.text === 'full' && toggleAsk(), closeAsk,
    leave() {
      alive = false;
      clearInterval(saving);
      for (const [t, n, f] of listen) t.removeEventListener(n, f);
      closeAsk();
      visit.close(); flush();
      document.title = 'Papilio';
    },
  };
}
