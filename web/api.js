// Talking to the server with the session cookie. A sign-in that ended leads back to /login.
let csrf = null, session = null;

export class Refused extends Error {
  constructor(status, body) { super(body?.error?.message || 'The server does not answer.'); this.status = status; this.code = body?.error?.code; this.body = body; }
}

export async function signedIn() {
  const r = await fetch('/v1/session', { cache: 'no-store' });
  if (r.status === 401) { location.assign('/login'); return new Promise(() => {}); }
  if (!r.ok) throw new Refused(r.status);
  session = await r.json();
  csrf = session.csrf;
  return session;
}
export const sessionEnds = () => session && new Date(session.expires_at);

const seen = new Map();      // path -> {etag, data}, for 304

export async function send(path, body, extra = {}) {
  for (let again = true; ; again = false) {
    const r = await fetch(path, { method: 'POST', cache: 'no-store', ...extra,
      headers: { 'content-type': 'application/json', 'x-csrf-token': csrf }, body: JSON.stringify(body) });
    if (r.status === 401) { location.assign('/login'); throw new Refused(401); }
    if (r.status === 403 && again) { await signedIn(); continue; }      // signed in again in another tab
    if (!r.ok) throw new Refused(r.status, await r.json().catch(() => null));
    return r;
  }
}

export async function get(path) {
  const had = seen.get(path);
  const r = await fetch(path, { cache: 'no-store', headers: had ? { 'if-none-match': had.etag } : {} });
  if (r.status === 304) return structuredClone(had.data);
  if (r.status === 401) { location.assign('/login'); throw new Refused(401); }
  if (!r.ok) throw new Refused(r.status, await r.json().catch(() => null));
  const data = await r.json();
  if (r.headers.get('etag')) seen.set(path, { etag: r.headers.get('etag'), data });
  return structuredClone(data);
}

export async function logout(everywhere) {
  await fetch(everywhere ? '/logout/all' : '/logout', { method: 'POST', headers: { 'x-csrf-token': csrf }, redirect: 'manual' });
  seen.clear();
  location.assign('/login');
}
