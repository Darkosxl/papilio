// What the reader does is kept here until the server has named it: it survives a closed tab, a lost
// connection and an ended sign-in. Votes, swaps and subjects are events; openings and seen titles are history.
import { send } from './api.js';

const KEY = 'papilio.unsent';
const empty = () => ({ events: {}, visits: {}, seen: {} });
const load = () => { try { return { ...empty(), ...JSON.parse(localStorage.getItem(KEY) || '{}') }; } catch { return empty(); } };
let memory = load();      // also the store when localStorage is full or shut
function change(f) {
  try { memory = localStorage.getItem(KEY) ? load() : memory; } catch {}
  f(memory);
  try { localStorage.setItem(KEY, JSON.stringify(memory)); } catch {}
}

export const uuid = () => crypto.randomUUID ? crypto.randomUUID() : [...crypto.getRandomValues(new Uint8Array(16))].map(b => b.toString(16).padStart(2, '0')).join('');
export const utcStamp = () => new Date().toISOString().replace(/\.\d+Z$/, 'Z');
export function localStamp(d = new Date()) {
  const off = -d.getTimezoneOffset(), pad = n => String(Math.floor(Math.abs(n))).padStart(2, '0');
  return new Date(d.getTime() + off * 60000).toISOString().slice(0, 19) + (off < 0 ? '-' : '+') + pad(off / 60) + ':' + pad(off % 60);
}
export const zone = () => Intl.DateTimeFormat().resolvedOptions().timeZone;

export const pending = () => Object.values(load().events).sort((a, b) => a.at < b.at ? -1 : 1);

export function event(type, fields) {
  change(m => { const id = uuid(); m.events[id] = { id, type, at: utcStamp(), ...fields }; });
  flush();
}
export function visitState(json) { change(m => { m.visits[json.id] = json; }); }
export function sawTitle(row) { change(m => { m.seen[`${row.morning}/${row.piece}`] ||= row; }); }

export const unsent = visit => !!load().visits[visit];

let running = null;
// awaiting it covers everything that was queued when it was called
export function flush(keepalive = false) {
  if (running && !keepalive) return running.then(() => flush());
  const run = (async () => {
    const m = load();
    const events = Object.values(m.events).slice(0, 100), visits = Object.values(m.visits).slice(0, 25), seen = Object.values(m.seen).slice(0, 50);
    const jobs = [];
    if (events.length) jobs.push(post('/v1/events', { events }, keepalive, r => change(now => {
      for (const id of [...r.accepted, ...r.rejected.map(x => x.id)]) delete now.events[id];
    })));
    if (visits.length || seen.length) jobs.push(post('/v1/history', { visits, seen }, keepalive, r => change(now => {
      const done = new Set([...r.accepted, ...r.rejected.map(x => x.id)]);
      for (const v of visits) if (done.has(v.id) && now.visits[v.id]?.n === v.n) delete now.visits[v.id];      // a newer state stays
      for (const s of seen) if (done.has(`${s.morning}/${s.piece}`)) delete now.seen[`${s.morning}/${s.piece}`];
    })));
    await Promise.all(jobs);
  })();
  if (!keepalive) {
    running = run.finally(() => { running = null; });
    return running;
  }
  return run;
}

async function post(path, body, keepalive, took) {
  try { took(await (await send(path, body, { keepalive })).json()); } catch {}      // stays queued
}

/* One opening of an article (API.md, History), counted as the app counts it. */
export class Visit {
  constructor(piece, from, morning, position) {
    Object.assign(this, { piece, from, morning, position });
    this.id = uuid(); this.n = 0; this.opened = localStamp(); this.closed = null;
    this.parts = new Array(20).fill(0); this.part = 0; this.counted = this.touched_ = performance.now(); this.front_ = !document.hidden;
    this.start = null; this.stop = this.furthest = 0; this.place = null; this.end = this.original_ = false; this.rev = null;
  }
  count() {
    const now = performance.now();
    if (this.touched_ !== null && this.front_ && this.start !== null) {
      const until = Math.min(now, this.touched_ + 120000);
      if (until > this.counted) this.parts[this.part] += until - this.counted;
    }
    this.counted = now;
  }
  touched() { if (!this.closed && this.front_) { this.count(); this.touched_ = this.counted; } }
  front(yes) { if (this.closed) return; this.count(); this.front_ = yes; if (!yes) this.touched_ = null; }
  stands({ bottom, middle, place, end }) {
    if (this.closed) return;
    this.count();
    const whole = x => Math.min(100, Math.max(0, Math.floor(x + 1e-6)));
    this.stop = whole(bottom); this.start ??= this.stop; this.furthest = Math.max(this.furthest, this.stop);
    this.part = Math.min(19, Math.floor(whole(middle) / 5));
    this.place = place; this.end ||= end;
  }
  original() { this.original_ = true; this.save(); }
  close() { if (this.closed) return; this.count(); this.closed = localStamp(); this.save(); }
  save() {
    if (this.start === null && !this.original_) return;      // nothing is known before the text stands
    this.count();
    const secs = this.parts.map(p => Math.floor(p / 1000)), all = Math.floor(this.parts.reduce((a, b) => a + b, 0) / 1000);
    const order = [...secs.keys()].sort((a, b) => (this.parts[b] % 1000) - (this.parts[a] % 1000) || a - b);
    for (const i of order.slice(0, all - secs.reduce((a, b) => a + b, 0))) secs[i]++;
    visitState({ id: this.id, n: ++this.n, piece: this.piece, rev: this.rev, opened_at: this.opened, closed_at: this.closed, zone: zone(),
      from: this.from, ...(this.morning ? { morning: this.morning } : {}), ...(this.position != null ? { position: this.position } : {}),
      start: this.start ?? 0, stop: this.stop, furthest: this.furthest, place: this.place,
      active: secs.reduce((a, b) => a + b, 0), twentieths: secs, end: this.end, original: this.original_ });
  }
}
