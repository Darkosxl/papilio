"""The API of API.md. One user; every call but health, pair and the sign-in page needs his key."""
import contextlib, datetime as dt, hashlib, json, os, re, secrets, time
from starlette.applications import Starlette
from starlette.middleware import Middleware
from starlette.middleware.gzip import GZipMiddleware
from starlette.responses import FileResponse, HTMLResponse, JSONResponse, Response, StreamingResponse
from starlette.routing import Route
from . import ask, db as store, fulltext, history, keep, learn, net, pages, paths, quote, router, tex, webauth

BASE = os.environ.get("PAPILIO_BASE", "http://127.0.0.1:8795")
PORT = int(os.environ.get("PAPILIO_PORT", 8795))
VOTES, STAMP = ("love", "like", "no", None), re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z")
_tries = []


class No(Exception):
    def __init__(self, status, code, message, **more):
        self.status, self.body = status, {"error": {"code": code, "message": message, **more}}


def h(s):
    return hashlib.sha256(s.encode()).hexdigest()


def stamp(ahead=0):
    return (dt.datetime.now(dt.UTC) + dt.timedelta(days=ahead)).strftime("%Y-%m-%dT%H:%M:%SZ")


def new_code(db):
    """A link that signs one phone in, once, within a week."""
    code = secrets.token_urlsafe(24)
    with db:
        db.execute("insert into code values(?,?,?,null)", (h(code), stamp(), stamp(7)))
    return f"{BASE}/open#{code}"


def sign_in(db, request):
    """The app's Bearer key, or, where the web side is on and no Authorization header was sent, the session cookie.
    A write by cookie must also come from our own page: its Origin and the session's CSRF token."""
    web = request.app.state.web
    if "authorization" not in request.headers:
        session = web.session(db, request) if web else None
        if not session:
            raise No(401, "no_key", "Sign in again.")
        if request.method not in ("GET", "HEAD"):
            if not web.same_origin(request):
                raise No(403, "bad_origin", "That did not come from this site.")
            if not web.csrf_ok(session, request.headers.get("x-csrf-token")):
                raise No(403, "bad_csrf", "That did not come from this page.")
        request.scope["papilio.device"] = "web"
        return
    kind, _, token = request.headers["authorization"].partition(" ")
    row = db.execute("select * from token where hash=?", (h(token),)).fetchone() if kind.lower() == "bearer" else None
    if not row:
        raise No(401, "no_key", "Sign in again.")
    request.scope["papilio.device"] = row["device"]
    if (row["seen"] or "")[:13] != stamp()[:13]:
        with db:
            db.execute("update token set seen=? where hash=?", (stamp(), row["hash"]))


def route(f, key=True):
    """Runs in a worker thread with its own connection; errors become the JSON of API.md."""
    def call(request, body=None):
        with contextlib.closing(store.connect()) as db:
            try:
                if key:
                    sign_in(db, request)
                out = f(db, request) if body is None else f(db, request, body)
            except No as e:
                return JSONResponse(e.body, e.status)
        if isinstance(out, Response):
            return out
        data = json.dumps(out, ensure_ascii=False, separators=(",", ":")).encode()
        tag = f'"{hashlib.sha256(data).hexdigest()[:20]}"'
        head = {"etag": tag, "cache-control": "private, no-cache"}
        if tag in request.headers.get("if-none-match", ""):
            return Response(status_code=304, headers=head)
        return Response(data, media_type="application/json", headers=head)

    async def get(request):
        from starlette.concurrency import run_in_threadpool
        return await run_in_threadpool(call, request)

    async def post(request):
        from starlette.concurrency import run_in_threadpool
        raw = b""
        async for part in request.stream():
            raw += part
            if len(raw) > 300_000:
                return JSONResponse(No(400, "bad_request", "Too much at once.").body, 400)
        try:
            body = json.loads(raw)
            assert isinstance(body, dict)
        except (ValueError, AssertionError):
            return JSONResponse(No(400, "bad_request", "Not a JSON object.").body, 400)
        return await run_in_threadpool(call, request, body)
    return post if f.__code__.co_argcount == 3 else get


# ---- shapes
class Marks:
    """His votes and reads, looked up once per call."""
    def __init__(self, db):
        self.vote = store.votes(db)
        self.reading = history.reading(db)
        self.read = {k for k, v in store.latest(db, "read").items() if v == "true"} | set(self.reading)


def piece(r, marks, far=None):
    return {"id": r["id"], "kind": r["kind"], "source": r["source"], "title": tex.plain(r["title"]) if r["kind"] == "arxiv" else r["title"], "authors": json.loads(r["authors"]),
            "date": r["date"], "date_by": "month" if r["kind"] == "essay" else "day", "url": r["url"],
            "line": r["line"], "cuts": quote.cuts(r["line"]) if r["line"] else [], "far": bool(far if far is not None else r["far"]), "subject": r["subject"],
            "words": r["words"], "pages": r["pages"], "minutes": max(1, round(r["words"] / 230)) if r["words"] else None,
            "wing": json.loads(r["wing"]), "read": r["id"] in marks.read, "vote": marks.vote.get(r["id"]),
            **{k: marks.reading.get(r["id"], {}).get(k, d) for k, d in (("progress", 0), ("place", None), ("seconds", 0))},
            "text": "link" if r["text"] in ("gone", "none") else r["text"], "rev": r["rev"]}


SHOWN = "select piece.*, laid.far, laid.pos, laid.date as day from laid join piece on piece.id=laid.piece "


def morning(db, request):
    today = dt.datetime.now(paths.TZ).date().isoformat()
    want = request.query_params.get("date")
    if want and not re.fullmatch(r"\d{4}-\d\d-\d\d", want):
        raise No(400, "bad_request", "date is YYYY-MM-DD.")
    date = db.execute("select max(date) from morning where date" + ("=?" if want else "<=?"), (want or today,)).fetchone()[0]
    if want and not date:
        raise No(404, "not_found", "No morning on that day.")
    if not want:
        keep.note_open(db)
    marks = Marks(db)
    items, spares = store.standing(db, date)
    rows = {r["id"]: r for r in db.execute(SHOWN + f"where piece.id in ({','.join('?' * len(items + spares))})", items + spares)}
    at = dt.datetime.combine(dt.date.fromisoformat(want or today), dt.time(7), paths.TZ)
    # a list that stands on is no late one: the night looked and found no place to fill, or has not come yet
    ready = date == (want or today) or bool(date) and (dt.datetime.now(paths.TZ) < at or bool(db.execute("select 1 from night where date=? and step='kept'", (today,)).fetchone()))
    return {"date": date, "today": today, "ready": ready, "ready_at": at.isoformat(), "note": None if ready else note(date, at),
            **dict(db.execute("select count(*) came, coalesce(sum(far), 0) came_far from shown left join stand using(piece) where date=? and pos<100 and coalesce(since, date)=date", (date,)).fetchone()),
            "items": [piece(rows[i], marks) for i in items if i in rows],
            # a morning that never had spares does not say so with []: that would mean "all used", and a swipe would lose the piece
            **({"spares": [piece(rows[i], marks) for i in spares if i in rows]} if db.execute("select 1 from spare where date=?", (date,)).fetchone() else {})}


def note(date, at):
    if dt.datetime.now(paths.TZ) < at:
        return "This morning's pieces come at seven." if date else "Your first twelve come at seven."
    return "Today's pieces are late. These are from the last morning." if date else "The first twelve are on their way."


def one(db, request):
    r = db.execute(SHOWN + "where piece.id=?", (request.path_params["id"],)).fetchone()
    if not r:
        raise No(404, "not_found", "No such piece.")
    out = {**piece(r, Marks(db)),
           "abstract": tex.plain(r["abstract"]) if r["kind"] == "arxiv" else None,
           "abstract_t": tex.runs(r["abstract"]) if r["kind"] == "arxiv" else None,
           "pdf": f"/v1/pieces/{r['id']}/pdf" if r["kind"] == "arxiv" else None}
    if r["text"] in ("gone", "none"):
        raise No(410, "gone", "The text is no longer kept here.", piece=out)
    body = store.unpack(r["body"])
    from .clean import pictures
    return {**out, "body": body, "images": list(dict.fromkeys(pictures(body)))}


def pdf(db, request):
    r = db.execute(SHOWN + "where piece.id=? and kind='arxiv'", (request.path_params["id"],)).fetchone()
    if not r:
        raise No(404, "not_found", "No such paper.")
    try:
        return FileResponse(fulltext.pdf(r["url"].split("/abs/")[1]), media_type="application/pdf",
                            headers={"cache-control": "private, max-age=2592000"})
    except net.Unreachable:
        raise No(502, "source_down", "arXiv does not answer just now.")


def media(db, request):
    name = request.path_params["name"]
    if not re.fullmatch(r"[0-9a-f]{24}\.(webp|gif)", name) or not (paths.MEDIA / name).exists():
        raise No(404, "not_found", "No such picture.")
    return FileResponse(paths.MEDIA / name, media_type="image/" + name[25:], headers={"cache-control": "private, max-age=31536000, immutable"})


def events(db, request, body):
    list_ = body.get("events")
    if not isinstance(list_, list) or len(list_) > 200:
        raise No(400, "bad_request", "events is a list of at most 200.")
    accepted, rejected = [], []
    with db:
        for e in list_:
            id_ = e.get("id") if isinstance(e, dict) else None
            if not isinstance(id_, str) or not 8 <= len(id_) <= 64:
                raise No(400, "bad_request", "Every event needs an id.")
            bad = wrong(db, e)
            if bad:
                rejected.append({"id": id_, "code": bad})
                continue
            v = e.get("value")
            if e["type"] == "swap" and v and stale(db, e["piece"], v):      # swept on the old list, told after the night made a new one
                v = ""
            at = min(e["at"], stamp()) if e["at"][:19] > stamp()[:19] else e["at"]     # a phone clock that runs ahead does not win for ever
            db.execute("insert or ignore into event(id, at, got, type, target, value) values(?,?,?,?,?,?)", (id_, at, stamp(), e["type"], e["subject"] if e["type"] == "subject" else e["piece"],
                       {True: "true", False: "false"}[v] if isinstance(v, bool) else v))
            if e["type"] == "swap" and v:       # from now on it has stood in the list
                db.execute("insert or ignore into shown select date, 100 + (select count(*) from shown s where s.date=spare.date), piece, far from spare "
                           "where piece=? order by date desc limit 1", (v,))
            accepted.append(id_)
    return {"accepted": accepted, "rejected": rejected}


def stale(db, piece, into):
    """He swept a title while the phone still had the list of an earlier morning, and its replacement is no longer free."""
    day, new = (db.execute(q, a).fetchone() for q, a in (("select date from shown where piece=?", (piece,)), ("select max(date) d from morning", ())))
    return day["date"] != new["d"] or not db.execute("select 1 from spare where piece=? and date=?", (into, day["date"])).fetchone()


def wrong(db, e):
    t, v = e.get("type"), e.get("value")
    if not isinstance(e.get("at"), str) or not STAMP.fullmatch(e["at"]):
        return "bad_at"
    if t == "subject":
        ok = v in ("less", None) and isinstance(e.get("subject"), str)
        return None if ok and db.execute("select 1 from piece where subject=?", (e["subject"],)).fetchone() else "unknown_subject" if ok else "bad_value"
    if t == "swap":
        day = db.execute("select date from shown where piece=?", (e.get("piece") if isinstance(e.get("piece"), str) else None,)).fetchone()
        if not day:
            return "unknown_piece"
        if v is None or v == "":
            return None
        spare = isinstance(v, str) and v != e["piece"] and db.execute("select 1 from spare where piece=? and date=?", (v, day["date"])).fetchone()
        if isinstance(v, str) and v != e["piece"] and stale(db, e["piece"], v) and db.execute("select 1 from spare where piece=?", (v,)).fetchone():
            return None
        taken = [k for k, x in store.latest(db, "swap").items() if x == v and k != e["piece"]]
        return None if spare and not taken else "bad_value"
    if t not in ("vote", "read", "finished"):
        return "bad_type"
    if (t == "vote" and not (v is None or isinstance(v, str) and v in VOTES)) or (t == "read" and not isinstance(v, bool)) or (t == "finished" and v is not True):
        return "bad_value"
    known = isinstance(e.get("piece"), str) and db.execute("select 1 from laid where piece=? union select 1 from offer where piece=?", (e["piece"],) * 2).fetchone()
    return None if known else "unknown_piece"


def viewed(db, request, body):
    visits, seen = body.get("visits") or [], body.get("seen") or []
    if not isinstance(visits, list) or not isinstance(seen, list) or len(visits) + len(seen) > 200:
        raise No(400, "bad_request", "visits and seen are lists, at most 200 together.")
    yes, no = history.take(db, visits, seen, request.scope["papilio.device"])
    return {"accepted": yes, "rejected": no}


STREAM = {"cache-control": "no-store", "content-encoding": "identity", "x-accel-buffering": "no"}


def asking(db, request, body):
    id_, q, passage, at = (body.get(k) for k in ("id", "question", "passage", "at"))
    q, passage = q.strip() if isinstance(q, str) else "", passage.strip() if isinstance(passage, str) else None
    if not isinstance(id_, str) or not 8 <= len(id_) <= 64 or not 0 < len(q) <= 2000 or len(passage or "") > 6000 or not history.moment(at):
        raise No(400, "bad_request", "A question needs id, piece, question and at.")
    r = db.execute(SHOWN + "where piece.id=?", (body["piece"] if isinstance(body.get("piece"), str) else "",)).fetchone()
    if not r:
        raise No(404, "not_found", "No such piece.")
    kept = db.execute("select * from ask where id=?", (id_,)).fetchone()
    if kept and kept["answer"]:
        return Response(ask.out({"done": True, "answer": json.loads(kept["answer"])}), media_type="application/x-ndjson", headers=STREAM)
    if r["text"] in ("gone", "none", "link"):
        raise No(410, "gone", "The text is no longer kept here.")
    if id_ not in ask._running:
        if ask.used(db) >= ask.CAP:
            raise No(429, "enough", "That is all for today. Questions open again at midnight.")
        if paths.at_work():
            raise No(429, "enough", "The next morning is being made. Questions open again in about a quarter of an hour.")
    earlier = [dict(e) for e in db.execute("select question, answer from ask where piece=? and answer is not null order by at, rowid", (r["id"],))]
    run = ask.start(dict(r), id_, q, passage or None, history.utc(at), earlier)
    return StreamingResponse(run.follow(), media_type="application/x-ndjson", headers=STREAM)


def asks(db, request):
    rows = db.execute("select * from ask where piece=? and answer is not null order by at, rowid", (request.path_params["id"],))
    return {"asks": [{"id": a["id"], "at": a["at"], "question": a["question"], "passage": a["passage"], "answer": json.loads(a["answer"])} for a in rows]}


# ---- lessons
def lessons(db, request):
    ready = router.ready()
    return {"ready": ready, "note": None if ready else learn.NO_KEY, "lessons": learn.every(db)}


def words(body, name, most):
    v = body.get(name)
    if v is not None and not isinstance(v, str) or len(v or "") > most:
        raise No(400, "bad_request", f"{name} is a text of at most {most} characters.")
    return (v or "").strip() or None


def may_learn(db):
    if not router.ready():
        raise No(503, "no_key", learn.NO_KEY)
    if learn.used(db) >= learn.CAP:
        raise No(429, "enough", "That is all for today. Lessons go on at midnight.")


def lesson(db, id_):
    found = learn.one(db, id_)
    if not found:
        raise No(404, "not_found", "No such lesson.")
    return found


def told(db, run, id_):
    if run:
        return StreamingResponse(run.follow(), media_type="application/x-ndjson", headers=STREAM)
    return Response(ask.out({"done": True, "lesson": lesson(db, id_)}), media_type="application/x-ndjson", headers=STREAM)


def learn_begin(db, request, body):
    id_, topic = body.get("id"), words(body, "topic", 2000)
    if not isinstance(id_, str) or not re.fullmatch(r"[\w-]{8,64}", id_) or not topic and not body.get("piece"):
        raise No(400, "bad_request", "A lesson needs an id and a topic or a piece.")
    r = None
    if body.get("piece") and not learn.one(db, id_):
        r = db.execute(SHOWN + "where piece.id=?", (str(body["piece"]),)).fetchone()
        if not r:
            raise No(404, "not_found", "No such piece.")
        if r["text"] in ("gone", "none", "link"):
            raise No(410, "gone", "The text is no longer kept here.")
    may_learn(db)
    return told(db, learn.begin(db, id_, topic, dict(r) if r else None), id_)


def learn_one(db, request):
    return lesson(db, request.path_params["id"])


def learn_live(db, request):
    return told(db, learn._running.get(request.path_params["id"]), request.path_params["id"])


def learn_log(db, request):
    id_ = lesson(db, request.path_params["id"])["id"]
    return Response(learn.log(db, id_), media_type="text/markdown", headers={"cache-control": "no-store", "content-disposition": f'attachment; filename="lesson-{id_}.md"'})


def learn_move(db, request, body):
    id_, picked = lesson(db, request.path_params["id"])["id"], body.get("picked")
    if not isinstance(body.get("after"), int) or not (picked is None or isinstance(picked, list) and all(isinstance(v, str) for v in picked)):
        raise No(400, "bad_request", "A move needs after, and picked is a list of texts.")
    may_learn(db)
    run = learn.move(db, id_, body["after"], words(body, "text", 4000), picked, words(body, "note", 4000), body.get("again") is True)
    if run == "moved":
        raise No(409, "moved", "The lesson went on elsewhere.")
    if run == "bad":
        raise No(400, "bad_request", "That does not fit this place in the lesson.")
    return told(db, run, id_)


def garden(db, request):
    marks = Marks(db)
    at = {r["target"]: r["at"] for r in db.execute("select target, max(at) at from event where type='vote' and value='love' group by target")}
    flowers = [{**piece(r, marks), "loved_at": at[r["id"]]} for r in db.execute(SHOWN) if marks.vote.get(r["id"]) == "love"]
    flowers.sort(key=lambda f: f["loved_at"], reverse=True)
    less = {k for k, v in store.latest(db, "subject").items() if v == "less"}
    count = {}
    for f in flowers:
        if f["subject"]:
            count[f["subject"]] = count.get(f["subject"], 0) + 1
    row = db.execute("select * from honesty order by week desc limit 1").fetchone()
    check = {"week": row["week"], **json.loads(row["data"])} if row else None
    return {"flowers": flowers, "learned": [{"subject": s, "count": n, "less": s in less} for s, n in sorted(count.items(), key=lambda x: (-x[1], x[0]))],
            "check": check if check and check["enough"] else None}


def pair(db, request, body):
    now = time.time()
    _tries[:] = [t for t in _tries if now - t < 600]
    if len(_tries) >= 20:
        raise No(429, "slow_down", "Too many tries. Wait ten minutes.")
    _tries.append(now)
    code = body.get("code")
    code = code.strip() if isinstance(code, str) else ""
    token = secrets.token_urlsafe(32)
    with db:
        if db.execute("update code set used=? where hash=? and used is null and ends>?", (stamp(), h(code), stamp())).rowcount != 1:
            raise No(403, "bad_code", "This code was used already or is too old.")
        db.execute("insert into token values(?,?,?,null)", (h(token), str(body.get("device") or "")[:60], stamp()))
    return {"token": token}


def health(db, request):
    return {"ok": True, "v": 1}


OPEN = """<!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<meta name=robots content=noindex><title>Papilio</title>
<style>:root{color-scheme:light dark}body{font:19px/1.5 -apple-system,system-ui,sans-serif;max-width:22em;margin:18vh auto;padding:0 24px}
a{display:block;text-align:center;padding:.8em;border-radius:12px;background:#24523b;color:#fff;text-decoration:none;font-weight:600}
code{user-select:all;-webkit-user-select:all;overflow-wrap:anywhere;font-size:15px}small{opacity:.75}</style>
<h1>Papilio</h1><p>Open this on your iPhone, with Papilio installed.</p><p><a id=go>Open in Papilio</a>
<p><small>If nothing opens, paste this into the app:<br><code id=all></code></small>
<script>var c=location.hash.slice(1),b=location.href.split('/open')[0];
document.getElementById('go').href='papilio://pair?base='+encodeURIComponent(b)+'&code='+encodeURIComponent(c);
document.getElementById('all').textContent=location.href;</script></html>"""


async def open_page(request):
    return HTMLResponse(OPEN, headers={"cache-control": "no-store", "referrer-policy": "no-referrer",
                                       "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'"})

def build(web=None):
    """The whole server; with `web` (webauth.load) it also serves the web app and takes its cookie."""
    routes = [
        Route("/open", open_page),
        Route("/v1/health", route(health, key=False)), Route("/v1/pair", route(pair, key=False), methods=["POST"]),
        Route("/v1/morning", route(morning)), Route("/v1/garden", route(garden)), Route("/v1/events", route(events), methods=["POST"]),
        Route("/v1/history", route(viewed), methods=["POST"]),
        Route("/v1/ask", route(asking), methods=["POST"]), Route("/v1/pieces/{id}/asks", route(asks)),
        Route("/v1/learn", route(lessons)), Route("/v1/learn", route(learn_begin), methods=["POST"]),
        Route("/v1/learn/{id}", route(learn_one)), Route("/v1/learn/{id}", route(learn_move), methods=["POST"]),
        Route("/v1/learn/{id}/live", route(learn_live)), Route("/v1/learn/{id}/log", route(learn_log)),
        Route("/v1/pieces/{id}", route(one)), Route("/v1/pieces/{id}/pdf", route(pdf)), Route("/v1/media/{name}", route(media)),
    ]
    guard = [Middleware(pages.Headers, web=web)] if web else []
    made = Starlette(routes=routes + (pages.routes() if web else []),
                     middleware=guard + [Middleware(GZipMiddleware, minimum_size=800)])
    made.state.web = web
    return made


app = build()


def serve():
    import uvicorn
    keep = store.connect()      # one stays open, so the write-ahead files are not made and removed at every call
    keep.execute("select 1 from piece").fetchone()
    try:
        web = webauth.load(os.environ, PORT)
    except webauth.ConfigError as e:
        raise SystemExit(f"web sign-in: {e}")
    uvicorn.run(build(web), host="127.0.0.1", port=PORT, access_log=False, server_header=False, proxy_headers=False)
