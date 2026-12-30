"""The viewing history: every visit, every title he saw, and what was known of a piece on the day it was offered.

These tables only grow. Nothing here is pruned, also when a piece's full text goes."""
import base64, datetime as dt, json, re, sqlite3
from . import paths

SCHEMA = """
create table if not exists visit(
  id text primary key, n integer not null, piece text not null, rev text, opened_at text not null, closed_at text, zone text,
  origin text not null, morning text, position integer, start integer not null, stop integer not null, furthest integer not null,
  place integer, active integer not null, twentieths text not null, end integer not null, original integer not null,
  opened_utc text not null, got text not null, device text);
create index if not exists visit_piece on visit(piece, opened_utc);
create table if not exists seen(
  morning text not null, piece text not null, position integer, at text not null, zone text, at_utc text not null, got text not null,
  device text, primary key(morning, piece));
create table if not exists offer(            -- what was known when it was shown
  morning text not null, piece text not null, position integer not null, far integer not null, by text not null,
  source text, kind text, subject text, title text, published text, words integer, emb blob, score real, rank integer, pool integer, votes integer,
  history integer, spare integer not null default 0, primary key(morning, piece));
"""
LOCAL = re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?([+-]\d\d:\d\d|Z)")
DAY = re.compile(r"\d{4}-\d\d-\d\d")


def utc(s):
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00")).astimezone(dt.UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def moment(s):
    try:
        return isinstance(s, str) and len(s) < 40 and LOCAL.fullmatch(s) and bool(utc(s))
    except (ValueError, OverflowError):
        return False


def whole(x, low, high):
    return isinstance(x, int) and not isinstance(x, bool) and low <= x <= high


def day(s):
    try:
        return isinstance(s, str) and bool(DAY.fullmatch(s)) and bool(dt.date.fromisoformat(s))
    except ValueError:
        return False


def word(x, most=64):
    return x is None or isinstance(x, str) and len(x) <= most


def wrong(db, v, kind):
    known = isinstance(v.get("piece"), str) and db.execute("select 1 from laid where piece=? union select 1 from offer where piece=?", (v["piece"],) * 2).fetchone()
    if not known:
        return "unknown_piece"
    if not word(v.get("zone")):
        return "bad_value"
    where = v.get("position") is None or whole(v["position"], 0, 100)
    if kind == "seen":
        return "bad_at" if not moment(v.get("at")) else None if where and day(v.get("morning")) else "bad_value"
    if not isinstance(v.get("id"), str) or not 8 <= len(v["id"]) <= 64:
        return "bad_id"
    if not moment(v.get("opened_at")) or not (v.get("closed_at") is None or moment(v["closed_at"])):
        return "bad_at"
    t = v.get("twentieths")
    ok = where and whole(v.get("n"), 0, 10**9) and all(whole(v.get(k), 0, 100) for k in ("start", "stop", "furthest")) and \
        whole(v.get("active"), 0, 10**6) and isinstance(t, list) and len(t) == 20 and all(whole(x, 0, 10**6) for x in t) and \
        (v.get("place") is None or whole(v["place"], 0, 10**6)) and all(isinstance(v.get(k, False), bool) for k in ("end", "original")) and \
        v.get("from") in ("morning", "garden", "other") and (v.get("morning") is None or day(v["morning"])) and word(v.get("rev"))
    return None if ok else "bad_value"


def take(db, visits, seen, device):
    """Stores what the phone sends. Returns (accepted, rejected)."""
    yes, no, got = [], [], dt.datetime.now(dt.UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
    with db:
        for kind, list_ in (("visit", visits), ("seen", seen)):
            for v in list_:
                v = v if isinstance(v, dict) else {}
                id_ = v.get("id") if kind == "visit" else f"{v.get('morning')}/{v.get('piece')}"
                bad = wrong(db, v, kind)
                if bad:
                    no.append({"id": id_ if isinstance(id_, str) else None, "code": bad})
                    continue
                if kind == "seen":
                    db.execute("insert or ignore into seen values(?,?,?,?,?,?,?,?)",
                               (v["morning"], v["piece"], v.get("position"), v["at"], v.get("zone"), utc(v["at"]), got, device))
                else:
                    db.execute("insert into visit values(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) on conflict(id) do update set "
                               "n=excluded.n, rev=excluded.rev, closed_at=excluded.closed_at, stop=excluded.stop, furthest=max(furthest, excluded.furthest), "
                               "place=excluded.place, active=max(active, excluded.active), twentieths=excluded.twentieths, end=max(end, excluded.end), "
                               "original=max(original, excluded.original), got=excluded.got where excluded.n > visit.n and excluded.piece = visit.piece",
                               (v["id"], v["n"], v["piece"], v.get("rev"), v["opened_at"], v.get("closed_at"), v.get("zone"), v["from"], v.get("morning"),
                                v.get("position"), v["start"], v["stop"], v["furthest"], v.get("place"), v["active"], json.dumps(v["twentieths"]),
                                int(v.get("end", False)), int(v.get("original", False)), utc(v["opened_at"]), got, device))
                yes.append(id_)
    return yes, no


def simple(db, before="9999"):
    """piece -> {opened, finished}: what app 1.0 tells, which knows no visits. Times in UTC; unread again takes it back."""
    out = {}
    for r in db.execute("select * from event where type in ('read', 'finished') and at < ? order by at, got, rowid", (before,)):
        x = out.setdefault(r["target"], {"opened": None, "finished": None})
        if r["type"] == "finished":
            x["finished"] = x["finished"] or r["at"]
        else:
            x["opened"] = (x["opened"] or r["at"]) if r["value"] == "true" else None
    return {k: x for k, x in out.items() if x["opened"] or x["finished"]}


def reading(db, before="9999"):
    """piece -> {progress, place, seconds, end, visits}, from the visits opened before a moment (UTC) and from app 1.0's events."""
    out = {k: {"progress": 100 if x["finished"] else 0, "place": None, "seconds": 0, "end": bool(x["finished"]), "visits": 0} for k, x in simple(db, before).items()}
    for r in db.execute("select * from visit where opened_utc < ? order by opened_utc, got", (before,)):
        x = out.setdefault(r["piece"], {"progress": 0, "place": None, "seconds": 0, "end": False, "visits": 0})
        x["progress"] = 100 if r["end"] or x["end"] else max(x["progress"], r["furthest"])
        x["place"] = r["place"] if r["place"] is not None else x["place"]
        x["seconds"] += r["active"]
        x["end"] = x["end"] or bool(r["end"])
        x["visits"] += 1
    return out


def offer(db, date, by, picked, pool, votes, visits, spares=()):
    """Written with the morning, in the same transaction."""
    rank = {p["id"]: i + 1 for i, p in enumerate(sorted(pool, key=lambda p: -p["score"]))}
    db.execute("delete from offer where morning=?", (date,))
    db.executemany("insert into offer values(" + ",".join("?" * 18) + ")", [
        (date, p["id"], i, int(p["far"]), by, p["source"], p["kind"], p.get("subject"), p["title"], p["date"], p["words"], p["vec"].tobytes(),
         p["score"] if p.get("scored") else None, rank[p["id"]] if p.get("scored") else None, len(pool), votes, visits, spare) for spare, list_ in enumerate((picked, spares)) for i, p in enumerate(list_)])


def rows(db):
    """Training data: one dict per visit, and one per title that was seen and never opened."""
    votes = {}
    for r in db.execute("select * from event where type='vote' order by at, got, rowid"):
        votes.setdefault(r["target"], []).append({"at": r["at"], "vote": r["value"]})
    asked = {r[0]: r[1] for r in db.execute("select piece, count(*) from ask group by piece")}
    swaps = {}
    for r in db.execute("select * from event where type='swap' order by at, got, rowid"):
        swaps[r["target"]] = r["at"] if r["value"] is not None else None
    offers = {}
    for r in db.execute("select * from offer order by morning"):
        offers[r["piece"]] = r

    def about(id_):
        o, v = offers.get(id_), votes.get(id_, [])
        d = {"piece": id_, "asked": asked.get(id_, 0), "swapped_utc": swaps.get(id_), "vote": v[-1]["vote"] if v else None, "votes": v}
        if o:
            d["offered"] = {k: o[k] for k in ("morning", "position", "by", "source", "kind", "subject", "title", "published", "words", "score", "rank", "pool",
                                              "votes", "history")} | {"far": bool(o["far"]), "spare": bool(o["spare"])}
            d["embedding"] = {"model": "BAAI/bge-small-en-v1.5", "float32": base64.b64encode(o["emb"]).decode()}
        return d
    from . import clicks
    order, over = clicks.clicks(db), {}
    for c in order.values():
        for i in c["skipped"] or ():
            over[i] = over.get(i, 0) + 1
    for r in db.execute("select * from visit order by opened_utc, id"):
        d = {k: r[k] for k in r.keys() if k not in ("origin", "piece", "opened_utc", "device", "n")}
        yield {"what": "visit", **about(r["piece"]), **d, "from": r["origin"], "twentieths": json.loads(r["twentieths"]),
               "end": bool(r["end"]), "original": bool(r["original"]), "click": order.get(r["id"])}
    told = simple(db)
    visited = {r[0] for r in db.execute("select distinct piece from visit")}
    for id_, x in sorted(told.items(), key=lambda t: t[1]["opened"] or t[1]["finished"]):
        if id_ not in visited:
            yield {"what": "opened", **about(id_), "opened_utc": x["opened"], "finished_utc": x["finished"]}
    for r in db.execute("select * from seen where piece not in (select piece from visit) order by at_utc, position"):
        if r["piece"] in told:
            continue
        told[r["piece"]] = None
        yield {"what": "unopened", **about(r["piece"]), "morning": r["morning"], "position": r["position"], "at": r["at"], "zone": r["zone"], "got": r["got"], "passed_over": over.get(r["piece"], 0)}

    for id_, at in swaps.items():       # swept away by an app that did not say it had been seen
        if at and id_ not in visited and id_ not in told:
            yield {"what": "unopened", **about(id_), "morning": None, "position": None, "at": None, "zone": None, "got": None, "passed_over": 0}


KEPT = ("visit", "seen", "offer", "event", "shown", "spare", "morning", "honesty", "verdict", "ask")


def backup(db, days=30):
    """A copy of all that cannot be fetched again (no full texts), one a day."""
    folder = paths.HOME / "backup"
    folder.mkdir(mode=0o700, exist_ok=True)
    today = dt.datetime.now(paths.TZ).date()
    part, done = folder / "part.db", folder / f"{today}.db"
    part.unlink(missing_ok=True)
    db.commit()
    db.execute("attach ? as copy", (str(part),))
    try:
        for t in KEPT:
            db.execute(f"create table copy.{t} as select * from main.{t}")
        db.execute("create table copy.piece as select id, kind, source, title, authors, date, url, abstract, categories, words, pages, emb, wing, found, why, subject, line "
                   "from main.piece where id in (select piece from main.shown union select piece from main.offer)")
        db.commit()
    finally:
        db.execute("detach copy")
    check = sqlite3.connect(part)
    good = check.execute("pragma integrity_check").fetchone()[0] == "ok"
    check.close()
    if not good:
        raise ValueError("the copy is damaged")
    part.chmod(0o600)
    part.rename(done)
    old = (today - dt.timedelta(days=days)).isoformat()
    for f in folder.glob("????-??-??.db"):
        if f.stem < old:
            f.unlink()
    return done
