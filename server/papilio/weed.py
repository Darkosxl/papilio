"""Sources that go: those he keeps rejecting, and those he never opens. Papers are not a source in this sense. Every step is kept in the table weed; `papilio source back <name>` undoes one.

Dropped for good: "not for me" counts 1, a swept title 1/2; 3 points while he never liked, loved or finished anything of it,
or 6 points since the last time he did.
Rotated: on 7 days with the app open its titles stood on his screen, at least 2 different ones, and he opened none of them.
A rotated source is replaced by a proposed one that passes the same bar: at least 5 readable pieces, 3 of them and 40 in 100 through."""
import datetime as dt, json
from . import bar, db as store, fulltext, history, keep, sources

NEVER, AFTER, SWEPT = 3, 6, 0.5
DAYS, TITLES = 7, 2
READABLE, PASSED, SHARE = 5, 3, 0.4
TRIES = 2           # proposed sources tested in one night

SCHEMA = """
create table if not exists weed(id integer primary key, at text not null, source text not null,
  what text not null, why text not null, data text);              -- dropped | rotated | back | replaced | failed
"""


def note(db, source, what, why, **data):
    with db:
        db.execute("insert into weed(at, source, what, why, data) values(?,?,?,?,?)", (dt.datetime.now(dt.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"), source, what, why, json.dumps(data, ensure_ascii=False)))
        if what in ("dropped", "rotated", "back"):
            db.execute("update source set state=? where name=?", ("on" if what == "back" else what, source))


def last(db):
    """source -> its latest step."""
    return {r["source"]: r for r in db.execute("select * from weed where what in ('dropped','rotated','back') order by id")}


def out(db):
    return {s for s, r in last(db).items() if r["what"] != "back"}


def standing(db):
    """source -> {day with the app open: pieces of it that stood in his list that day and were on his screen}."""
    days, on = keep.opens(db), {}
    mornings = [r[0] for r in db.execute("select date from morning order by date")]
    seen = {r[0] for r in db.execute("select distinct piece from seen")}
    came = {r["value"]: keep.day(r["at"]) for r in db.execute("select value, max(at) at from event where type='swap' and value!='' group by value")}
    left = {}       # swept away: gone from that day on
    for r in db.execute("select target, value, at from event where type='swap' order by at, got, rowid"):
        left[r["target"]] = keep.day(r["at"]) if r["value"] is not None else "9999"
    rows = {}
    for r in db.execute("select morning, piece, source, spare from offer where kind!='arxiv'"):
        if r["piece"] in seen and (not r["spare"] or r["piece"] in came):
            rows.setdefault(r["morning"], []).append(r)
    for d in days:
        m = max((x for x in mornings if x <= d), default=None)
        for r in rows.get(m, ()):
            if d <= left.get(r["piece"], "9999") and (not r["spare"] or d >= came[r["piece"]]):
                on.setdefault(r["source"], {}).setdefault(d, set()).add(r["piece"])
    return on


def weed(db, log=print):
    """Looks at every source once. Costs no model. Returns the names of those that went tonight."""
    kind = {r["id"]: r["source"] for r in db.execute("select id, source from piece where kind!='arxiv'")}
    read, touch, votes, steps, gone = history.reading(db), keep.touched(db), {}, last(db), []
    for r in db.execute("select target, value, at from event where type='vote' order by at, got, rowid"):
        votes[r["target"]] = (r["value"], r["at"])
    swept = {}
    for r in db.execute("select target, value, at from event where type='swap' order by at, got, rowid"):
        swept[r["target"]] = r["at"] if r["value"] is not None else None
    ends = {r[0]: r[1] for r in db.execute("select piece, max(opened_utc) from visit group by piece")} | \
           {r[0]: r[1] for r in db.execute("select target, max(at) from event where type='finished' group by target")}
    on = standing(db)
    for s in sorted(set(kind.values())):
        step = steps.get(s)
        if step and step["what"] != "back":
            continue
        start = step["at"] if step else ""      # after an undo the counting begins anew
        mine = [i for i, x in kind.items() if x == s]
        good = [votes[i][1] for i in mine if i in votes and votes[i][0] in ("love", "like")] + [ends[i] for i in mine if i in ends and keep.finished(read.get(i)) and votes.get(i, ("",))[0] != "no"]
        cut = max([start] + good)
        no = [i for i in mine if i in votes and votes[i][0] == "no" and votes[i][1] > cut]
        off = [i for i in mine if i not in no and swept.get(i) and swept[i] > cut and not (i in votes and votes[i][0])]
        points, limit = len(no) + SWEPT * len(off), AFTER if good else NEVER
        if points >= limit:
            why = f"{len(no)} 'not for me' and {len(off)} swept away" + (" since the last one he liked or finished" if good else ", never one liked or finished")
            note(db, s, "dropped", why, no=no, swept=off, points=points, limit=limit)
            gone.append(s)
        else:
            cut = max([keep.day(start) if start else ""] + [touch[i] for i in mine if i in touch] + [keep.day(votes[i][1]) for i in mine if i in votes and votes[i][0] in ("love", "like")])
            days = sorted(d for d in on.get(s, {}) if d > cut)
            titles = sorted(set().union(*(on[s][d] for d in days))) if days else []
            if len(days) < DAYS or len(titles) < TITLES:
                continue
            why = f"{len(titles)} titles stood on his screen on {len(days)} days with the app open, none was opened"
            note(db, s, "rotated", why, days=days, titles=titles)
            gone.append(s)
        log(f"   source {'dropped' if points >= limit else 'rotated'}: {s}: {why}")
    return gone


def wanted(db):
    """How many rotated sources still wait for a replacement."""
    n = sum(r["what"] == "rotated" for r in last(db).values())
    return max(0, n - db.execute("select count(*) from weed where what='replaced'").fetchone()[0])


def proposed(db):
    return db.execute("select * from source where state='proposed' and kind='blog' order by added").fetchall()


def replace(db, night, attempt, add, log=print):
    """Tests proposed sources on their latest pieces against the bar and turns on what passes, one for each rotated."""
    from concurrent.futures import ThreadPoolExecutor
    for r in proposed(db)[:TRIES]:
        if not wanted(db):
            return
        found = attempt(r["name"], lambda: sources.feed(r["url"], r["name"], "blog"))
        if found is None:       # not reachable tonight says nothing about it
            continue
        found = [p for p in found if not db.execute("select 1 from piece where id=? or url=?", (p["id"], p["url"])).fetchone()]
        with ThreadPoolExecutor(6) as pool:
            got = list(pool.map(lambda p: attempt(p["id"], lambda: fulltext.load(p)), found))
        items = [dict(p, text_=g[0]) for p, g in zip(found, got) if g and g[0].kind == "full"][:10]
        if len(items) >= READABLE:
            told = bar.by_text(db, items, night, attempt)
            if len(told) < len(items):      # Claude did not answer for all: another night
                continue
            ok = sum(v[3] for v in told.values())
            yes = ok >= PASSED and ok >= SHARE * len(items)
            why = f"{ok} of {len(items)} pieces passed the bar"
        else:
            yes, why = False, f"only {len(items)} of {len(found)} pieces can be read in full"
        if yes:
            add(db, found)
        with db:
            db.execute("update source set state=? where url=?", ("on" if yes else "failed", r["url"]))
        note(db, r["name"], "replaced" if yes else "failed", why, url=r["url"])
        log(f"   source {'taken in' if yes else 'not good enough'}: {r['name']}: {why}")
