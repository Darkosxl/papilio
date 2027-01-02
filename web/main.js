// The places: the morning, one piece, the garden, the lessons, one lesson.
import { signedIn } from './api.js';
import { flush } from './sync.js';
import { morningView } from './morning.js';
import { readerView } from './reader.js';
import { gardenView } from './garden.js';
import { learnView, lessonView } from './learn.js';

const root = document.getElementById('view');
const app = { opening: null, go };
const scrolls = new Map();
let view = null, path = null;

function route() {
  view?.leave();
  path = location.pathname;
  const piece = path.match(/^\/piece\/([^/]+)$/), lesson = path.match(/^\/learn\/([^/]+)$/);
  view = piece ? readerView(app, decodeURIComponent(piece[1])) : lesson ? lessonView(app, decodeURIComponent(lesson[1]))
    : path === '/learn' ? learnView(app) : path === '/garden' ? gardenView(app) : morningView(app);
  root.replaceChildren(view.el);
  const back = piece ? 0 : scrolls.get(path) || 0;
  scrollTo(0, 0);
  view.ready().then(() => { if (!piece && back) scrollTo(0, back); });
}

function go(to) {
  scrolls.set(path, scrollY);
  history.pushState({ inside: true }, '', to);
  route();
}

history.scrollRestoration = 'manual';
addEventListener('popstate', route);
document.addEventListener('click', e => {
  const a = e.target.closest?.('a[data-nav]');
  if (!a || e.button || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
  e.preventDefault();
  go(a.getAttribute('href'));
});

document.addEventListener('keydown', e => {
  if (e.metaKey || e.ctrlKey || e.altKey || e.isComposing) return;
  const typing = e.target.matches?.('input, textarea, [contenteditable]');
  if (e.key === 'Escape') {
    if (view.closeAsk?.()) return;
    if (path !== '/' && !typing) history.state?.inside ? history.back() : go('/');
    return;
  }
  if (typing) return;
  if (e.key === 'a' && view.toggleAsk) { e.preventDefault(); view.toggleAsk(); }
  const rows = [...root.querySelectorAll('.morning .row > a')], at = rows.indexOf(document.activeElement);
  const step = e.key === 'j' || (e.key === 'ArrowDown' && at >= 0) ? 1 : e.key === 'k' || (e.key === 'ArrowUp' && at >= 0) ? -1 : 0;
  if (step && rows.length) { e.preventDefault(); rows[Math.max(0, Math.min(rows.length - 1, at < 0 ? 0 : at + step))].focus(); }
});

// back in front: ask the server again, so that what was done on the phone shows
document.addEventListener('visibilitychange', () => { if (!document.hidden && view) { flush(); view.refresh(); } });
addEventListener('pageshow', e => { if (e.persisted) view?.refresh(); });
addEventListener('online', () => flush());
setInterval(() => { if (!document.hidden) flush(); }, 30000);

await signedIn();
route();
