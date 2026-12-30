import { h, flower } from './dom.js';
import { get } from './api.js';
import { event, pending, flush } from './sync.js';
import { flowerLine, meta } from './words.js';

// a flower's place comes from the first two numbers of its wing, as in the prototype; then they are pushed apart
function places(flowers, width, height) {
  const at = flowers.map(f => {
    const r = 15 + 9 * Math.min(1, f.wing.size || 1);
    return { r, x: r + (f.wing.u[0] ?? .5) * (width - 2 * r), y: r + (f.wing.u[1] ?? .5) * (height - 2 * r) };
  });
  for (let n = 0; n < 60; n++) {
    for (let i = 0; i < at.length; i++) for (let j = i + 1; j < at.length; j++) {
      const a = at[i], b = at[j], dx = b.x - a.x || .5, dy = b.y - a.y || .5, d = Math.hypot(dx, dy), over = a.r + b.r + 4 - d;
      if (over <= 0) continue;
      const mx = dx / d * over / 2, my = dy / d * over / 2;
      a.x -= mx; a.y -= my; b.x += mx; b.y += my;
    }
    for (const a of at) { a.x = Math.min(width - a.r, Math.max(a.r, a.x)); a.y = Math.min(height - a.r, Math.max(a.r, a.y)); }
  }
  return at;
}

export function gardenView(app) {
  const el = h('main', { class: 'page garden' });
  let alive = true, data = null, named = null;

  function draw() {
    const { flowers, learned, check } = data;
    const nav = h('nav', { class: 'top' }, h('a', { href: '/', 'data-nav': true }, '← Morning'));
    if (!flowers.length) {
      el.replaceChildren(nav, h('header', { class: 'head' }, h('p', { class: 'kicker' }, 'GARDEN'), h('h1', {}, 'Nothing planted yet'),
        h('p', { class: 'count' }, 'What you love stays here, and brings more of its kind.')));
      return;
    }
    const card = h('div', { class: 'named', 'aria-live': 'polite' });
    const say = () => {
      const p = flowers.find(f => f.id === named);
      card.replaceChildren(p ? h('a', { href: `/piece/${encodeURIComponent(p.id)}`, 'data-nav': true, onclick: () => app.opening = { from: 'garden' } },
        h('strong', {}, p.title), h('span', { class: 'about' }, `${meta(p)} · loved ${new Date(p.loved_at).toLocaleDateString('en-GB', { day: 'numeric', month: 'long' })} · Read →`))
        : h('p', { class: 'about' }, 'PICK A FLOWER FOR ITS TITLE.'));
    };
    const width = Math.min(560, el.clientWidth - 44 || 560), height = 340, at = places(flowers, width, height);
    const bed = h('div', { class: 'bed' });
    bed.style.width = width + 'px'; bed.style.height = height + 'px';
    flowers.forEach((f, i) => {
      const b = h('button', { class: 'bloom', 'aria-label': f.title, title: f.title, onclick: () => { named = f.id; bed.querySelector('.on')?.classList.remove('on'); b.classList.add('on'); say(); } },
        flower(f.wing, Math.round(at[i].r * 2)));
      b.style.left = at[i].x - at[i].r + 'px'; b.style.top = at[i].y - at[i].r + 'px';
      if (f.id === named) b.classList.add('on');
      bed.append(b);
    });
    say();
    el.replaceChildren(...[nav,
      h('header', { class: 'head' }, h('p', { class: 'kicker' }, 'GARDEN'), h('h1', {}, flowerLine(flowers.length)), h('p', { class: 'count' }, 'Near each other means near in meaning.')),
      bed, card,
      learned.length ? h('section', { class: 'learned' }, h('p', {}, 'More will come about ', learned.map((w, i) => [
        i ? (i === learned.length - 1 ? ' and ' : ', ') : null,
        h('button', { class: 'word subject' + (w.less ? ' less' : ''), 'aria-pressed': String(w.less), onclick: () => { w.less = !w.less; event('subject', { subject: w.subject, value: w.less ? 'less' : null }); draw(); } }, w.subject)]), '.'),
        h('p', { class: 'hint' }, 'Cross a word out to get less of it.')) : null,
      check ? h('p', { class: 'hint' }, `Week of ${check.week}: you loved or liked ${Math.round(check.chosen * 100)}% of what was chosen, ${Math.round(check.far * 100)}% of what came from far away.`) : null].filter(Boolean));
  }

  async function refresh() {
    await flush();
    try {
      const fresh = await get('/v1/garden');
      if (!alive) return;
      for (const e of pending()) if (e.type === 'subject') for (const w of fresh.learned) if (w.subject === e.subject) w.less = e.value === 'less';
      if (data && JSON.stringify(data) === JSON.stringify(fresh)) return;
      data = fresh; draw();
    } catch { if (alive && !data) el.replaceChildren(h('p', { class: 'count' }, 'It comes when there is a connection.')); }
  }

  return { el, refresh, ready: () => document.fonts.ready.then(refresh), leave: () => { alive = false; } };
}
