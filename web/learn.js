// Lessons: the list with a place for a new topic, and one lesson. The server keeps them; a move streams back
// one JSON object per line (API.md, Learn).
import { h, external } from './dom.js';
import { get, send } from './api.js';
import { block, body, inline } from './blocks.js';
import { streamed } from './ask.js';
import { uuid } from './sync.js';

const STATES = { teacher: 'Being written', card: 'A question waits', stopped: 'Broke off' };
const when = at => new Date(at).toLocaleDateString('en-GB', { day: 'numeric', month: 'long' });
const enter = f => e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); f(); } };
const lessonUrl = id => `/v1/learn/${encodeURIComponent(id)}`;

// a lesson that is to begin as soon as its page is open: {id, topic, piece}
const beginning = new Map();
export function newLesson(app, topic, piece) {
  const id = uuid();
  beginning.set(id, { id, topic, piece });
  app.go(`/learn/${id}`);
}

// one lesson to an article: a second tap leads back to it
export async function learnThis(app, piece) {
  const { lessons } = await get('/v1/learn').catch(() => ({ lessons: [] }));
  const had = lessons.find(l => l.piece === piece);
  if (had) app.go(`/learn/${encodeURIComponent(had.id)}`); else newLesson(app, '', piece);
}

export function learnView(app) {
  const el = h('main', { class: 'page learn' });
  const late = h('p', { class: 'late', role: 'status', hidden: true });
  const input = h('textarea', { rows: 2, maxlength: 2000, 'aria-label': 'What you want to learn', placeholder: 'How do tides work?', onkeydown: enter(start) });
  const button = h('button', { class: 'pill' }, 'Start');
  const rows = h('div', { class: 'lessons' });
  let alive = true, timer = null;
  function start() { const topic = input.value.trim(); if (topic && !button.disabled) newLesson(app, topic, null); }

  el.append(
    h('nav', { class: 'top' }, h('a', { href: '/', 'data-nav': true }, '← Morning'), h('a', { href: '/garden', 'data-nav': true }, 'Garden →')),
    h('header', { class: 'head' }, h('h1', {}, 'Learn'), h('p', { class: 'count' }, 'Any topic, from what you know already.'), late),
    h('form', { class: 'write', onsubmit: e => { e.preventDefault(); start(); } }, input, button), rows);

  async function refresh() {
    clearTimeout(timer);
    try {
      const { ready, note, lessons } = await get('/v1/learn');
      if (!alive) return;
      late.textContent = note || ''; late.hidden = ready; button.disabled = !ready;
      rows.replaceChildren(...lessons.map(l => h('a', { class: 'lesson', href: `/learn/${encodeURIComponent(l.id)}`, 'data-nav': true },
        h('strong', {}, l.title),
        h('span', { class: 'about' }, [l.piece ? 'From an article' : null, when(l.at), STATES[l.state]].filter(Boolean).join(' · ')))));
      if (!ready || lessons.some(l => l.state === 'teacher')) timer = setTimeout(() => document.hidden || refresh(), 8000);
    } catch {
      if (alive && !rows.children.length) { late.textContent = 'No connection just now.'; late.hidden = false; }
    }
  }
  return { el, refresh, ready: refresh, leave: () => { alive = false; clearTimeout(timer); } };
}

export function lessonView(app, id) {
  const title = h('h1', {}), from = h('p', { class: 'kicker' }), log = h('div', { class: 'items' });
  const now = h('div', { class: 'now', 'aria-live': 'polite' }), foot = h('div', { class: 'foot' });
  const save = h('a', { href: lessonUrl(id) + '/log', download: '', hidden: true }, 'Save as Markdown');
  const el = h('div', { class: 'lesson-page' },
    h('header', { class: 'bar' }, h('a', { href: '/learn', 'data-nav': true, class: 'back' }, '← LEARN'), h('span', { class: 'gap' }), save),
    h('main', { class: 'page column' }, from, title, log, now, foot));
  const items = new Map();      // n -> {item, el}
  let alive = true, busy = false, state = null;

  // ---- what stands
  function put(item) {
    const had = items.get(item.n);
    if (had && JSON.stringify(had.item) === JSON.stringify(item)) return;
    const made = draw(item);
    if (!made) return;
    if (had) had.el.replaceWith(made); else log.append(made);
    items.set(item.n, { item, el: made });
  }

  function lay(lesson) {
    title.textContent = lesson.title; document.title = `${lesson.title} · Papilio`;
    from.replaceChildren(...(lesson.piece ? [h('a', { href: `/piece/${encodeURIComponent(lesson.piece)}`, 'data-nav': true }, 'FROM AN ARTICLE')] : ['LESSON']));
    lesson.items.forEach(put);
    state = lesson.state; count = lesson.items.length; save.hidden = false;
    now.replaceChildren();
    drawFoot();
  }
  let count = 0;

  function draw(i) {
    switch (i.kind) {
      case 'reader': return h('p', { class: 'mine' }, i.text);
      case 'teacher': return h('div', { class: 'article' }, body(i.blocks));
      case 'picture': return h('div', { class: 'article' }, block({ b: 'fig', images: [i.image] }));
      case 'checked': return h('details', { class: 'checked' }, h('summary', {}, 'Looked up'), h('p', {}, i.question),
        h('ul', {}, i.sources.map(s => h('li', {}, external(s.url, {}, s.title)))));
      case 'quiz': case 'question': return i.answer ? answered(i) : card(i);
      default: return null;
    }
  }

  const asked = i => [h('p', { class: 'kicker' }, i.kind === 'quiz' ? 'QUIZ' : 'QUESTION'), h('div', { class: 'asked' }, i.question.map(block)), i.details.length ? h('div', { class: 'small' }, i.details.map(block)) : null];
  const named = o => h('span', {}, inline(o.label), o.description.length ? h('small', {}, inline(o.description)) : null);

  function card(i) {
    const type = i.multi ? 'checkbox' : 'radio';
    const note = h('textarea', { rows: i.options.length ? 1 : 3, maxlength: 4000, 'aria-label': i.options.length ? 'A note, if you like' : 'Your answer', placeholder: i.options.length ? 'A note, if you like' : 'Your answer' });
    const answer = picked => {
      const words = note.value.trim() || null;
      if (i.kind === 'question' && !picked.length && !words) return;
      move({ picked, note: words });
    };
    const form = h('form', { class: 'card', onsubmit: e => { e.preventDefault(); const p = [...form.querySelectorAll('input:checked')].map(x => x.value); if (p.length || i.kind === 'question') answer(p); } },
      asked(i),
      i.multi ? h('p', { class: 'small' }, 'Pick all that fit.') : null,
      h('div', { class: 'options' }, i.options.map(o => h('label', {}, h('input', { type, name: `o${i.n}`, value: o.value }), named(o)))),
      note,
      h('div', { class: 'doing' }, h('button', { class: 'pill' }, 'Answer'), i.kind === 'quiz' ? h('button', { type: 'button', class: 'word', onclick: () => answer([]) }, 'I don’t know') : null));
    return form;
  }

  function answered(i) {
    const a = i.answer, quiz = i.kind === 'quiz', right = quiz ? a.correct : [];
    return h('section', { class: 'card answered' }, asked(i),
      h('ul', { class: 'options' }, i.options.map(o => {
        const picked = a.picked.includes(o.value), good = right.includes(o.value);
        return h('li', { class: [picked ? 'picked' : '', good ? 'good' : ''].join(' ').trim() || null },
          h('span', { class: 'sign', 'aria-hidden': true }, good ? '✓' : picked ? (quiz ? '✗' : '•') : ''), named(o),
          h('span', { class: 'sr' }, [picked ? ' Your pick.' : '', good ? ' Right answer.' : ''].join('')));
      })),
      a.note ? h('p', { class: 'mine' }, a.note) : null,
      quiz ? h('div', { class: 'why' }, h('p', { class: 'verdict' }, a.right ? '✓ Right' : a.picked.length ? '✗ Not right' : 'Now you know'), a.explanation.map(block)) : null);
  }

  // ---- what he can do now
  function drawFoot(message) {
    const say = message ? h('p', { class: 'stopped', role: 'status' }, message) : null;
    for (const f of log.querySelectorAll('form.card')) f.inert = busy;
    if (busy || state === 'card' || !state) return foot.replaceChildren(...[say].filter(Boolean));
    if (state === 'stopped') return foot.replaceChildren(say || h('p', { class: 'stopped' }, 'It broke off here.'), h('button', { class: 'pill', onclick: () => move({ again: true }) }, 'Go on'));
    const kept = foot.querySelector('textarea');
    if (kept) { foot.querySelector('.stopped')?.remove(); if (say) foot.prepend(say); return; }
    const input = h('textarea', { rows: 2, maxlength: 4000, placeholder: 'Write to the teacher', 'aria-label': 'Write to the teacher', onkeydown: enter(() => write()) });
    const write = () => { const text = input.value.trim(); if (text) move({ text }); };
    foot.replaceChildren(...[say, h('form', { class: 'write', onsubmit: e => { e.preventDefault(); write(); } }, input, h('button', { class: 'pill' }, 'Send'))].filter(Boolean));
  }

  const atEnd = () => innerHeight + scrollY > document.documentElement.scrollHeight - 160;

  // ---- a move, or following one that runs
  async function follow(ask) {
    if (busy) return;
    busy = true;
    const draft = foot.querySelector('textarea')?.value || '', was = state;
    drawFoot();
    now.replaceChildren(h('p', { class: 'basis' }, 'Thinking'));
    now.scrollIntoView({ block: 'nearest' });
    let text = '', lesson = null, trouble = null, refused = null, asked = false;
    const show = () => {
      asked = false;
      if (!text || !alive) return;
      const stay = atEnd(), map = text.search(/```mermaid/);
      now.replaceChildren(h('div', { class: 'article' }, streamed(map < 0 ? text : text.slice(0, map))), map < 0 ? '' : h('p', { class: 'basis' }, 'Drawing the map'));
      if (stay) scrollTo(0, document.documentElement.scrollHeight);
    };
    try {
      const r = await ask();
      const reader = r.body.pipeThrough(new TextDecoderStream()).getReader();
      for (let rest = ''; ;) {
        const { value, done } = await reader.read();
        if (done) break;
        const lines = (rest + value).split('\n');
        rest = lines.pop();
        if (!alive) { reader.cancel(); return; }
        for (const line of lines.filter(Boolean)) {
          const m = JSON.parse(line);
          if (m.text) { text += m.text; if (!asked) { asked = true; requestAnimationFrame(show); } }
          else if (m.item) { text = ''; put(m.item); now.replaceChildren(h('p', { class: 'basis' }, 'Thinking')); }
          else if (m.doing) { if (text) show(); now.append(h('p', { class: 'basis' }, m.doing)); }
          else if (m.done) lesson = m.lesson;
          else if (m.error) trouble = m.error.message;
        }
      }
    } catch (e) { refused = e; }
    busy = false;
    if (!alive) return;
    text = '';
    if (lesson) return lay(lesson);
    try { lay(await get(lessonUrl(id))); }        // what is finished is kept there; also after 'moved'
    catch (e) {
      state = was; now.replaceChildren();
      if (!items.size) {
        title.textContent = e.status === 404 && !refused ? 'No such lesson.' : 'It did not begin.';
        beginAgain(refused?.body ? refused.message : e.status === 404 && !refused ? null : 'No connection just now.');
        return;
      }
    }
    if (state === 'teacher') { setTimeout(() => alive && follow(live), 1500); return; }       // the line broke, the teacher writes on
    drawFoot(trouble || (refused?.code === 'moved' ? 'This lesson went on elsewhere; here it is.' : refused?.body ? refused.message : refused ? 'No connection just now. Try again.' : null));
    const input = foot.querySelector('textarea');
    if (input && !input.value) input.value = draft;
  }

  const live = () => fetch(lessonUrl(id) + '/live', { cache: 'no-store' });
  const move = what => { const after = count; follow(() => send(lessonUrl(id), { after, ...what })); };

  function beginAgain(message) {
    const first = beginning.get(id);
    foot.replaceChildren(...[message ? h('p', { class: 'stopped', role: 'status' }, message) : null, first ? h('button', { class: 'pill', onclick: () => ready() }, 'Try again') : null].filter(Boolean));
  }

  async function ready() {
    const first = beginning.get(id);
    if (first) {
      title.textContent = first.topic || 'A lesson from this article';
      await follow(() => send('/v1/learn', first));
      if (items.size) beginning.delete(id);
      return;
    }
    await refresh();
  }

  async function refresh() {
    if (busy) return;
    try {
      const lesson = await get(lessonUrl(id));
      if (!alive || busy) return;
      if (lesson.items.length !== count || lesson.state !== state || !items.size) lay(lesson);
      if (lesson.state === 'teacher') follow(live);
    } catch (e) {
      if (alive && !items.size) { title.textContent = e.status === 404 ? 'No such lesson.' : 'It comes when there is a connection.'; }
    }
  }

  return { el, ready: () => { ready(); return Promise.resolve(); }, refresh, leave: () => { alive = false; document.title = 'Papilio'; } };
}
