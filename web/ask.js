// The panel for questions about the open article. Answers stream as one JSON object per line.
import { h, formula } from './dom.js';
import { block, findPassage, showPassage } from './blocks.js';
import { get, send } from './api.js';
import { uuid, localStamp } from './sync.js';
import { notFromArticle, articleSilent, stoppedEarly, askAgain } from './words.js';

const TEX = /\$\$(.+?)\$\$|(?<![\\$\w])\$(?=[^\s$])([^$\n]{1,200}?)(?<=[^\s\\])\$(?![\w$])/gs;

// text as it comes: paragraphs at empty lines, formulas between $ signs, no other markup
export function streamed(text) {
  return text.trim().split(/\n\s*\n/).map(p => {
    const s = p.replace(/\*\*|`/g, '').replace(/\s+/g, ' '), el = h('p');
    let at = 0;
    for (const m of s.matchAll(TEX)) {
      el.append(s.slice(at, m.index), formula((m[1] ?? m[2]).trim(), m[1] ?? m[2], !!m[1]));
      at = m.index + m[0].length;
    }
    el.append(s.slice(at));
    return el;
  });
}

export class AskPanel {
  constructor(piece, article, onClose) {
    this.piece = piece; this.article = article; this.passage = null; this.talk = new Map(); this.alive = true;
    this.log = h('div', { class: 'talk', 'aria-live': 'polite' });
    this.quote = h('div', { class: 'quoted' });
    this.input = h('textarea', { rows: 2, maxlength: 2000, placeholder: 'Ask about this article', 'aria-label': 'Your question',
      onkeydown: e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); this.submit(); } } });
    this.el = h('aside', { class: 'ask', 'aria-label': 'Ask' },
      h('header', {}, h('span', { class: 'kicker' }, 'ASK'), h('button', { class: 'word', onclick: onClose }, 'Close')),
      this.log,
      h('form', { onsubmit: e => { e.preventDefault(); this.submit(); } }, this.quote, this.input, h('button', { class: 'pill' }, 'Ask')));
  }

  quoteThis(passage) {
    this.passage = passage.slice(0, 6000);
    this.quote.replaceChildren(h('blockquote', {}, this.passage), h('button', { type: 'button', class: 'word', onclick: () => { this.passage = null; this.quote.replaceChildren(); } }, 'Drop quote'));
  }

  async load() {
    try {
      const { asks } = await get(`/v1/pieces/${encodeURIComponent(this.piece)}/asks`);
      if (!this.alive) return;
      for (const a of asks) if (!this.talk.get(a.id)?.running) this.entry(a).answered(a.answer);
    } catch {}
  }

  entry(a) {
    let t = this.talk.get(a.id);
    if (!t) {
      const answer = h('div', { class: 'answer' });
      const el = h('section', { class: 'turn' }, a.passage ? h('blockquote', {}, a.passage) : null, h('p', { class: 'question' }, a.question), answer);
      this.talk.set(a.id, t = { ...a, el, running: false });
      t.answered = parts => answer.replaceChildren(...parts.flatMap(p => this.part(p.part, p.blocks.map(block), p.passages)));
      t.show = nodes => answer.replaceChildren(...nodes);
      this.log.append(el);
    }
    return t;
  }

  part(basis, nodes, passages = []) {
    return [h('div', { class: 'part ' + basis },
      basis === 'general' ? h('p', { class: 'basis' }, notFromArticle) : basis === 'silent' ? h('p', { class: 'basis' }, articleSilent) : null,
      nodes,
      passages.map(p => {
        const found = findPassage(this.article, p);
        return found ? h('button', { type: 'button', class: 'passage', onclick: () => showPassage(findPassage(this.article, p)) }, p.text)
          : h('p', { class: 'passage' }, p.text);
      }))];
  }

  submit() {
    const question = this.input.value.trim();
    if (!question) return;
    const a = { id: uuid(), piece: this.piece, question, passage: this.passage, at: localStamp() };
    this.input.value = ''; this.passage = null; this.quote.replaceChildren();
    this.run(this.entry(a), a);
  }

  async run(t, a) {
    const parts = [], draw = () => t.show(parts.flatMap(p => this.part(p.part, streamed(p.text), p.passages)));
    t.running = true;
    t.show([h('p', { class: 'basis' }, 'Thinking')]);
    t.el.scrollIntoView({ block: 'nearest' });
    let done = false, again = true, message = stoppedEarly;
    try {
      const r = await send('/v1/ask', a);
      const reader = r.body.pipeThrough(new TextDecoderStream()).getReader();
      for (let rest = ''; ;) {
        const { value, done: ended } = await reader.read();
        if (ended) break;
        const lines = (rest + value).split('\n');
        rest = lines.pop();
        for (const line of lines.filter(Boolean)) {
          const m = JSON.parse(line);
          if (m.part) parts.push({ part: m.part, text: '', passages: [] });
          else if (m.text && parts.length) parts.at(-1).text += m.text;
          else if (m.passages && parts.length) parts.at(-1).passages.push(...m.passages);
          else if (m.done) { t.answered(m.answer); done = true; continue; }
          else if (m.error) { message = m.error.code === 'enough' ? m.error.message : stoppedEarly; continue; }
          draw();
        }
      }
    } catch (e) {
      // before the stream starts the server says why, in words to show as they are
      if (e.body) { message = e.message; again = e.status !== 410 && e.code !== 'enough'; }
    }
    t.running = false;
    if (done) return;
    draw();
    t.el.querySelector('.answer').append(h('p', { class: 'stopped' }, message, ' ',
      again ? h('button', { type: 'button', class: 'word', onclick: () => this.run(t, a) }, askAgain) : null));
  }
}
