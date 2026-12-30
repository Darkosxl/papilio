"""One night: gather, rank, read, choose twelve, lay them out for the morning. Nothing Claude writes reaches the reader.

Only the places that became free are filled (keep.py), and when none did, Claude is not asked at all.
Every step by Claude has a plain fallback, so there is a morning even when Claude is away."""
import datetime as dt, hashlib, json, re, sys, time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import numpy as np
from . import bar, claude, clean, clicks, db as store, fulltext, history, keep, model, net, paths, quote, sources, weed
from .claude import BOOL, STR, many, obj

TWELVE, FAR = 12, 2
# Until he has voted enough (model.ENOUGH), a fixed rule: five or six of twelve on AI, one or two startup essays.
AI_MIN, AI_MAX = 5, 6
AI = {"cs.LG", "cs.CL", "cs.AI", "cs.MA", "stat.ML"}
FIELD = {"cs.LG": "machine learning", "cs.CL": "language models", "cs.AI": "AI", "cs.CV": "computer vision", "cs.RO": "robotics",
         "stat.ML": "machine learning", "math.OC": "optimisation", "math.ST": "statistics", "quant-ph": "quantum physics",
         "cond-mat.stat-mech": "statistical physics", "q-bio.NC": "the brain", "econ.GN": "economics", "cs.DS": "algorithms",
         "cs.PL": "programming languages", "cs.DC": "distributed computing", "cs.HC": "people and computers"}


def say(*a):
    print(f"{dt.datetime.now(paths.TZ):%H:%M:%S}", *a, flush=True)


def now():
    return dt.datetime.now(dt.UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def run(date=None, use_claude=True, again=False):
    """again: lay out a morning anew that nobody has touched yet; its pieces may be chosen again."""
    db = store.connect()
    attempt("backup", lambda: say("backup:", history.backup(db)))
    date = date or dt.datetime.now(paths.TZ).date().isoformat()
    if db.execute("select 1 from morning where date=?", (date,)).fetchone():
        if not again:
            return say("this morning is there already:", date)
        if db.execute("select 1 from event join shown on shown.piece=event.target where shown.date=? union select 1 from seen where morning=? "
                      "union select 1 from visit join shown using(piece) where shown.date=?", (date,) * 3).fetchone():
            return say("he has read or voted in this morning, it stays:", date)
    started = now()

    def log(step, tokens, note):
        with store.connect() as d:
            d.execute("insert into night(date, started, step, tokens, note) values(?,?,?,?,?)", (date, started, step, tokens, note))
        say(f"claude {step}: {tokens} tokens, {note}")
    night = claude.Night(log) if use_claude else None
    if night:       # the cap is for the date, also when it is run twice
        night.used = db.execute("select coalesce(sum(tokens), 0) from night where date=?", (date,)).fetchone()[0]

    attempt("sources", lambda: weed.weed(db, say))
    plan = keep.Plan("first") if again else keep.plan(db, date, weed.out(db))
    say(f"the list: {plan.mode}, {len(plan.kept)} stay, {len(plan.gone)} go:", ", ".join(f"{n} {w}" for w, n in sorted(Counter(plan.gone.values()).items())) or "none")
    say("1/7 gathering")
    gather(db)
    if plan.mode == "kept":     # nothing to fill: Claude is not asked, but nothing new gets lost either
        attempt("embedding", lambda: embed_new(db))
        log("kept", 0, "ok")
        honesty(db, date)
        prune(db)
        return say("done: the list of", plan.last, "stands as it is, 0 tokens")
    whole = plan.mode != "refill" or len(plan.kept) <= 4       # a few free places need only a look at the most promising new pieces
    if night:
        if whole or weed.wanted(db) and not weed.proposed(db) or not scouted(db, date):
            attempt("scout", lambda: scout(db, night))
        if weed.wanted(db):
            attempt("replacement", lambda: weed.replace(db, night, attempt, add, say))
    say("2/7 embedding")
    taken = embed_new(db)
    say("3/7 ranking")
    pool, taste, early = candidates(db, date if again else None)
    kept, back = load(db, plan.kept), load(db, plan.back[:TWELVE - len(plan.kept)])
    kept += back
    passed = attempt("the bar", lambda: sift(db, pool, taste, night, taken, *((1100, None, 60) if whole else (220, 24, 40))), [])
    waiting = {i: n for n, i in enumerate(plan.spares)}
    old = sorted((p for p in passed if p["id"] in waiting), key=lambda p: waiting[p["id"]])
    lost = [i for i in plan.spares if i not in {p["id"] for p in old}]      # good before, only not among the first tonight
    old = sorted(old + [p for p in load(db, lost) if ready(p)], key=lambda p: waiting[p["id"]])
    short, by, picked, order = passed + [p for p in old if p["id"] in lost], "model", [], []
    say(f"5/7 choosing from {len(short)} that clear the bar, {TWELVE - len(kept)} places free")
    if night and short and len(kept) < TWELVE:
        order = attempt("choose", lambda: choose(db, short, taste, night, early, kept))
        by = "claude" if order else by
    if order or old or passed:
        order = order or old + passed       # Claude away: the spares are chosen and laid out already
        picked = trim(order, [*old, *passed], taste, kept)
    elif not kept:
        say("   WITHOUT the bar: Claude is away or nothing cleared it; the model fills the twelve by its own way")
        few = shortlist(pool, taste, [], early)
        read(few, taken)
        picked = complete([], [p for p in few if p.get("text_")], taste, early)
    if len(kept) == TWELVE:
        by = "claude"       # nothing was missing
    # those that wait already are read and laid out: only what is missing is added, unless nearly all is new anyway
    spares = spare(order if whole else [*old, *order], [*old, *passed], kept + picked) if short else []
    say("6/7 lines and pictures")
    fresh = [p for p in picked + spares if not ready(p)]
    lines(fresh, night)
    for i, p in enumerate(fresh, 1):
        finish(db, p)
        say(f"   {i}/{len(fresh)} {p['text_'].kind} {p['title'][:70]}")
    say("7/7 publishing")
    by_id = {p["id"]: p for p in kept + picked}
    list_ = [by_id[i] for i in keep.fill(plan.slots, [p["id"] for p in back + picked], TWELVE)]
    publish(db, date, by, list_, spares, pool, plan)
    honesty(db, date)
    prune(db)
    check(db, date)
    say("done:", len(plan.kept), "stayed,", len(back), "half read came back,", len(picked), "new,", len(spares), "spares,", night.used if night else 0, "tokens, chosen by", by)


def publish(db, date, by, list_, spares, pool, plan):
    """All at once, so that the phone never sees half a list."""
    came = {r["piece"]: r["date"] for r in db.execute("select piece, date from shown")} | (keep.since(db, plan.last) if plan.last else {})
    with db:
        db.execute("delete from shown where date=?", (date,))
        db.execute("delete from morning where date=?", (date,))
        db.execute("insert into morning values(?,?,?)", (date, now(), by))
        history.offer(db, date, by, list_, pool, len(store.votes(db)), len(history.reading(db)), spares)
        db.execute("delete from spare where date=?", (date,))
        db.executemany("insert into spare values(?,?,?,?)", [(date, i, p["id"], int(p["far"])) for i, p in enumerate(spares)])
        db.executemany("insert or replace into parted values(?,?,?,?)", [(i, date, why, now()) for i, why in plan.gone.items()])
        for i, p in enumerate(list_):       # one that stays moves along to the new morning
            db.execute("insert or replace into shown values(?,?,?,?)", (date, i, p["id"], int(p["far"])))
            db.execute("insert or replace into stand values(?,?)", (p["id"], came.get(p["id"], date) if p["id"] in plan.kept + plan.back else date))
    # what a sweep brought in and what then left keeps its old row in shown: he may still open it


def load(db, ids):
    """Pieces by id, in this order, as candidates() gives them."""
    rows = {i: db.execute("select piece.*, coalesce((select far from laid where laid.piece=piece.id), 0) far_ from piece where id=? and emb is not null", (i,)).fetchone() for i in ids}
    out = [dict(rows[i], vec=np.frombuffer(rows[i]["emb"], "float32"), far=bool(rows[i]["far_"]), score=0.0, ai=bool(AI & set(json.loads(rows[i]["categories"])[:1]))) for i in ids if rows[i]]
    for p in out:
        if ready(p):
            p["text_"] = stored(p)
    return out


def scouted(db, date):
    """Whether the scout went out in the last week."""
    since = (dt.date.fromisoformat(date) - dt.timedelta(days=7)).isoformat()
    return db.execute("select 1 from night where step='scout' and note='ok' and date>? and date<=?", (since, date)).fetchone()


def attempt(name, f, other=None):
    try:
        return f()
    except Exception as e:      # one strange page or answer must not cost the morning
        say(f"   {name} failed, going on without: {type(e).__name__} {str(e)[:200]}")
        return other


# ---- 1 gather
def gather(db):
    for url, name, kind in sources.FEEDS:
        db.execute("insert or ignore into source values(?,?,?,'on',null,?)", (url, name, kind, now()))
    db.commit()
    jobs = [("arXiv", sources.arxiv)] + [("Paul Graham", sources.graham)] * ("Paul Graham" not in weed.out(db))
    jobs += [(r["name"], lambda r=r: sources.feed(r["url"], r["name"], r["kind"]))
             for r in db.execute("select * from source where state='on'").fetchall()]
    with ThreadPoolExecutor(6) as pool:
        got = list(pool.map(lambda j: attempt(j[0], j[1], []), jobs))
    for (name, _), found in zip(jobs, got):
        say(f"   {name}: {len(found)} seen, {add(db, found)} new")


def add(db, found):
    n = 0
    with db:
        for p in found:
            if db.execute("select 1 from piece where url=?", (p["url"],)).fetchone():       # known, perhaps under an older way of making ids
                continue
            n += db.execute("insert or ignore into piece(id,kind,source,title,authors,date,url,abstract,categories,pages,found) "
                            "values(?,?,?,?,?,?,?,?,?,?,?)",
                            (p["id"], p["kind"], p["source"], p["title"], json.dumps(p["authors"], ensure_ascii=False), p["date"],
                             p["url"], p["abstract"], json.dumps(p["categories"]), p["pages"], now())).rowcount
    return n


def scout(db, night):
    """Claude looks around for good new essays, and may propose a source. Proposals wait for a yes."""
    known = [r["url"] for r in db.execute("select url from source")]
    a = night.ask("scout", "Look around the web for essays and blog posts published in the last few weeks that a curious reader of "
                  "research and of Paul Graham's essays would be glad to have read: original, well argued, by someone who knows the "
                  "subject, free to read in full, in English, at least 800 words. Any subject, not only computers. No news, no "
                  "product posts, no lists of links, no videos, no papers. Give up to 8, each with the address of the text itself, "
                  "exactly as found; never make up an address. Also name up to 2 blogs worth following with their feed address, "
                  "if you came across any. Sources already followed: " + ", ".join(known),
                  obj(pieces=many(obj(url=STR, title=STR, author=STR)), blogs=many(obj(name=STR, feed=STR, why=STR))), search=True, leave=500_000)      # its cost swings most, 50,000 to 170,000
    found = []
    for p in a["pieces"][:8]:
        url = sources.tidy(p["url"])
        if net.public(url) and not sources.NOT_TEXT.search(net.urlsplit(url).hostname):
            host = net.urlsplit(url).hostname.removeprefix("www.")
            found.append({"id": sources.slug(url), "kind": "blog", "source": host, "title": clean.ws(p["title"]).strip()[:200],
                          "authors": [], "date": None, "url": url, "abstract": None,
                          "categories": [], "pages": None})
    with db:
        for b in a["blogs"][:2]:
            if net.public(b["feed"]):
                db.execute("insert or ignore into source values(?,?,?,'proposed',?,?)", (b["feed"], b["name"][:80], "blog", b["why"][:300], now()))
    say(f"   scout: {add(db, found)} new pieces, {len(a['blogs'])} blogs proposed")


# ---- 2 embed
def embed_new(db):
    """Papers by title and abstract. Essays and posts by their beginning, so a few are read every night."""
    papers = db.execute("select * from piece where emb is null and kind='arxiv'").fetchall()
    prose = db.execute("select * from (select *, row_number() over (partition by source order by coalesce(date, found) desc, rowid) as nr "
                       "from piece where emb is null and kind!='arxiv' and text='none') order by nr, id limit 70").fetchall()
    texts, rows, taken = [recipe(p["title"], p["abstract"]) for p in papers], list(papers), {}
    with ThreadPoolExecutor(6) as pool:
        for p, got in zip(prose, pool.map(lambda p: attempt(p["id"], lambda: fulltext.load(p)), prose)):
            if not got or got[0].kind == "link":
                db.execute("update piece set text='link' where id=?", (p["id"],))
                continue
            t, raw = got
            taken[p["id"]] = got
            db.execute("update piece set words=?, date=coalesce(date, ?) where id=?", (len(t.words.split()), t.date, p["id"]))
            texts.append(recipe(p["title"], t.words[:2000]))
            rows.append(p)
    say(f"   {len(papers)} papers, {len(rows) - len(papers)} of {len(prose)} posts readable")
    if texts:
        db.executemany("update piece set emb=? where id=?", [(e.tobytes(), r["id"]) for e, r in zip(model.embed(texts), rows)])
    db.commit()
    return taken


def recipe(title, text):
    return f"{title}. {text or ''}"


# ---- 3 rank
def candidates(db, again=None):
    """(everything not shown yet, with a score when there is a taste; None or what Claude may know of the taste;
    early: too few votes to go by them alone). again: a morning whose own pieces may be taken once more."""
    since = (dt.date.today() - dt.timedelta(days=10)).isoformat()
    rows = db.execute("select * from piece where emb is not null and text not in ('link','gone') and id not in (select piece from shown where date!=? "
                      # what a weekly refresh took away unread may come again
                      "and not exists (select 1 from parted where parted.piece=shown.piece and why='weekly' and parted.morning>shown.date)) "
                      "and (kind!='arxiv' or date>=?)", (again or "", since)).fetchall()
    gone = weed.out(db)
    rows = [r for r in rows if r["kind"] == "arxiv" or r["source"] not in gone]
    pool = [dict(r, vec=np.frombuffer(r["emb"], "float32"), far=False, score=0.0, ai=bool(AI & set(json.loads(r["categories"])[:1]))) for r in rows]
    if not pool:
        raise SystemExit("nothing gathered at all")
    known = training(db)
    votes, ids, less = known["votes"], known["ids"], known["less"]
    s = model.score(np.stack([p["vec"] for p in pool]), known["vecs"], [votes[i] for i in ids], known["less_vecs"], known["history"], known["ready"])
    early = len(ids) < model.ENOUGH
    if s is None:
        return pool, None, early
    for p, x in zip(pool, s):
        p["score"], p["scored"] = float(x), True
    pool.sort(key=lambda p: -p["score"])
    taste = {"less": sorted(less), "read": known["read"][-40:], **{v: [known["titles"][i] for i in ids if votes[i] == v][-40:] for v in ("love", "like", "no")}}
    return pool, taste, early


def training(db, before="9999"):
    """All that was known of his taste before a moment (UTC): votes, and the history of what he did not vote on."""
    votes = store.votes(db, before)
    read = history.reading(db, before)
    # only what stood there for seven days with the app open and was left alone: a day without the app is not the article's fault
    left = {r["piece"] for r in db.execute("select piece from parted where why='unread' and at < ?", (before,))} - set(read) - set(votes)
    rows = {r["id"]: r for r in db.execute("select id, title, subject, words, emb from piece where emb is not null and id in (select piece from shown "
                                           "union select piece from offer)")}
    vec = {i: np.frombuffer(r["emb"], "float32") for i, r in rows.items()}
    ids = [i for i in votes if i in rows]
    crossed = {k for k, v in store.latest(db, "subject", before).items() if v == "less"}
    swept = {k for k, v in store.latest(db, "swap", before).items() if v is not None and k in rows and k not in votes}
    asked = {r[0] for r in db.execute("select distinct piece from ask where at < ?", (before,)) if r[0] in rows and r[0] not in votes}
    pull, past, plain = clicks.pulls(db, before), {}, {}       # plain: the same without the order of his clicks, for the weekly check
    for i, x in read.items():
        if i not in rows or i in votes or i in swept or i in asked:      # what he said himself goes before what he did
            continue
        y, w = model.sign(x["progress"], x["seconds"], rows[i]["words"], x["end"], x["visits"] > 0)
        if x["visits"] and x["seconds"] < clicks.BOUNCE:        # the title drew him, the piece did not hold him: no win, whichever click it was
            continue
        plain[i], past[i] = (y, w), (y, model.drawn(w, pull.get(i, 0)))
    well = [i for i in plain if plain[i][1] >= 0.3]
    for d in (past, plain):
        d |= {i: (1, model.ASKED) for i in asked} | {i: model.SWAPPED for i in swept if i not in asked} | {i: model.UNOPENED for i in left if i in rows and i not in swept and i not in asked}
    return {"votes": votes, "ids": ids, "read": [rows[i]["title"] for i in well], "vecs": np.stack([vec[i] for i in ids]) if ids else [], "titles": {i: rows[i]["title"] for i in ids},
            "less": crossed, "less_vecs": [vec[i] for i in ids if rows[i]["subject"] in crossed], "visits": len(read), "vec": vec, "ready": bool(well or asked),
            "past": past, "plain": plain, "history": [(vec[i], *x) for i, x in past.items()]}


def tell(taste):
    if not taste:
        return "Nothing is known of the reader's taste yet: aim for a sensible mix of subjects and do not guess at one."
    part = lambda k, n: f"{n}: " + "; ".join(taste[k]) + "\n" if taste[k] else ""
    return "What the reader said about earlier pieces (titles only):\n<text>\n" + part("love", "Loved") + part("like", "Liked") + \
        part("no", "Not for them") + part("read", "Read well, no vote") + part("less", "Wants less about") + "</text>"


MATTERS = ("AI and machine learning that matters to someone who runs a company serving AI models: agents, training and serving models, "
           "interpretability, what models can and cannot do")


def sift(db, pool, taste, night, taken, abstracts=1100, texts=None, most=60):
    """What clears the bar, read in full, the strongest first. Only pieces never judged before cost anything, the most promising first."""
    if night:
        look(db, pool, night, taken, abstracts, texts or bar.MOST_TEXTS)
    told = bar.known(db)
    good = [p for p in pool if p["id"] in told and told[p["id"]]["ok"] == 1]
    good.sort(key=lambda p: -(told[p["id"]]["strength"] + 2 * p["score"]))
    papers = most * 35 // 60        # enough for the free places and the spares
    good = [p for p in good if p["kind"] == "arxiv"][:papers] + [p for p in good if p["kind"] != "arxiv"][:most - papers]
    read([p for p in good if not p.get("text_")], taken)
    good = [p for p in good if p.get("text_")]
    if taste:       # visitors: from the lower half of his ranking
        half = {p["id"] for p in pool[len(pool) // 2:]}
        for p in good:
            p["far"] = p["id"] in half
    for p in good:
        p["strength"], p["understood"] = told[p["id"]]["strength"], told[p["id"]]["line"]
    good.sort(key=lambda p: -(p["strength"] + 2 * p["score"]))
    return good


def look(db, pool, night, taken, abstracts, texts):
    """New pieces against the bar."""
    told = bar.known(db)
    bar.by_abstract(db, [p for p in pool if p["kind"] == "arxiv" and p["id"] not in told][:abstracts], night, attempt)
    told = bar.known(db)
    open_ = [i for i, p in enumerate(pool) if p["id"] not in told or told[p["id"]]["ok"] == bar.WAITS]
    papers = [i for i in open_ if pool[i]["kind"] == "arxiv"]
    prose = turn(pool, [i for i in open_ if pool[i]["kind"] != "arxiv"])
    share = texts // 2       # half and half, and what one side does not need the other gets
    papers, prose = papers[:max(share, texts - len(prose))], prose[:max(share, texts - len(papers))]
    closer = [pool[i] for i in papers + prose]
    say(f"4/7 reading {len(papers)} papers and {len(prose)} others closely")
    read(closer, taken)
    bar.by_text(db, [p for p in closer if p.get("text_")], night, attempt)


def author(p):
    """Whose essay or post it is; papers have too many authors to count."""
    return None if p["kind"] == "arxiv" else (json.loads(p["authors"] or "[]") or [p["source"]])[0]


def room(p, there, most=2):
    """At most two essays or posts of one author in a morning, spares included: so it holds whatever he swaps."""
    return not author(p) or sum(author(q) == author(p) for q in there) < most


def trim(picked, passed, taste, kept=()):
    """At most twelve with those he keeps, only of what cleared the bar: never filled up. Two visitors where there is a taste and there are any."""
    out = list(kept)
    count = {"arxiv": sum(p["kind"] == "arxiv" for p in kept), "far": sum(bool(p["far"]) for p in kept)}
    limit = {"arxiv": 9, "far": FAR if taste else TWELVE}
    for p in [*picked, *passed][:len(picked) if len(picked) >= 8 - len(kept) else None]:
        of = [p["kind"]] * (p["kind"] in limit) + ["far"] * p["far"]
        if len(out) < TWELVE and not any(p is q for q in out) and room(p, out) and all(count[k] < limit[k] for k in of):
            out.append(p)
            for k in of:
                count[k] += 1
    return out[len(kept):]


def shortlist(pool, taste, noticed, early=False):
    """About 44 to read properly. With a taste: the best by the model, plus some from outside it (far)."""
    vec = np.stack([p["vec"] for p in pool])
    at = {p["id"]: i for i, p in enumerate(pool)}
    kinds = lambda *k: [i for i, p in enumerate(pool) if p["kind"] in k]
    papers_of = lambda order, n: model.spread(vec, order, n) if not early else \
        model.spread(vec, [i for i in order if pool[i]["ai"]], n * 3 // 5) + model.spread(vec, [i for i in order if not pool[i]["ai"]], n - n * 3 // 5)
    if not taste:
        rng = np.random.default_rng(int(dt.date.today().strftime("%Y%m%d")))
        papers = [at[p["id"]] for p in noticed] or list(rng.permutation(kinds("arxiv")))
        blogs = turn(pool, kinds("blog"))
        essays = list(rng.permutation(kinds("essay")))
        before = [i for i, p in enumerate(pool) if p.get("rev")]
        out = dict.fromkeys(before + papers_of(papers, 22) + model.spread(vec, blogs, 16) + model.spread(vec, essays, 8 if early else 5))
        return [pool[i] for i in out]
    seen = {p["id"] for p in noticed}
    near = kinds("arxiv")
    near.sort(key=lambda i: -(pool[i]["score"] + (0.25 if pool[i]["id"] in seen else 0)))
    out = papers_of(near, 18) + model.spread(vec, kinds("blog"), 11) + model.spread(vec, kinds("essay"), 4)
    lower = [i for i in range(len(pool) // 2, len(pool)) if i not in out]
    lower.sort(key=lambda i: pool[i]["id"] not in seen and pool[i]["kind"] == "arxiv")
    away = model.spread(vec, turn(pool, lower), 10, close=0.8)
    for i in away:
        pool[i]["far"] = True
    return [pool[i] for i in out + away]


def turn(pool, idx):
    """One from each source in turn, so that a busy one does not crowd out the rest."""
    lines = {}
    for i in sorted(idx, key=lambda i: pool[i]["date"] or "", reverse=not any(pool[i]["score"] for i in idx[:50])):
        lines.setdefault(pool[i]["source"], []).append(i)
    return [q[n] for n in range(max(map(len, lines.values()), default=0)) for q in lines.values() if n < len(q)]


# ---- 4 read
def ready(p):
    """Read, cleaned and with its pictures on an earlier night, as a spare: nothing to fetch or to ask again."""
    return bool(p.get("text") in ("full", "pdf") and p.get("rev") and (p.get("body") or p["text"] == "pdf"))


def stored(p):
    blocks = store.unpack(p["body"])
    return fulltext.Text(p["text"], blocks, " ".join(clean.text_of([b]) for b in blocks) or p["abstract"] or "", p["pages"])


def read(short, taken):
    def one(p):
        if ready(p):
            p["text_"] = stored(p)
            return
        got = taken.get(p["id"]) or attempt(p["id"], lambda: fulltext.load(p))
        if got and got[0].kind != "link":
            p["text_"], p["raw"] = got
            p["words"] = len(got[0].words.split())
            p["pages"] = p["pages"] or got[0].pages
            sign(p)
    with ThreadPoolExecutor(6) as pool:
        list(pool.map(one, short))


def sign(p):
    """Date and authors from the page where the list it came from did not know them."""
    p["date"] = p["date"] or p["text_"].date
    if p["text_"].authors and json.loads(p["authors"]) in ([], [p["source"]]):
        p["authors"] = json.dumps(p["text_"].authors, ensure_ascii=False)


# ---- 5 choose
def spare(order, passed, picked, most=30):
    """The next best, in the order Claude gave, then by strength; never more than two on one subject in a row."""
    rest, out = [], []
    for p in [*order, *passed]:
        if not any(p is q for q in rest + picked):
            rest.append(p)
    while rest and len(out) < most:
        last = [q.get("subject") for q in out[-2:]]
        crowd = len(last) == 2 and last[0] == last[1] and last[0]
        p = next((p for p in rest if not crowd or p.get("subject") != crowd), rest[0])
        rest = [q for q in rest if q is not p]
        if room(p, picked + out):
            out.append(p)
    return out


def choose(db, short, taste, night, early=False, kept=()):
    def show(i, p):
        w = p["text_"].words.split()
        return (f"--- {i} | {p['source']} | {p['date'] or 'date unknown'} | {len(w)} words | {'OUTSIDE' if p['far'] else 'inside'}\n{p['title']}\n"
                + f"What one understands afterwards ({p.get('strength', '?')}/10): {p.get('understood', '')}\n" + " ".join(w[:220]))
    split = (f"At most {TWELVE}, {FAR} of them from those marked OUTSIDE (visitors from fields he does not usually read) if they are good") if taste else f"At most {TWELVE}"
    split = split if not kept else "They stand beside what he keeps"
    mix = ("All of them cleared a strict bar already; take the ones that give most, and fewer rather than a weak or repeated one: eight is a full list. At most three on one subject, "
           "at most two essays or posts by one author, about a third that are not papers if there are enough. He reads the text itself: a bright outsider must be able to follow "
           "at least the introduction and grasp the point, so of narrow theorems and specialist results only those whose meaning is plain. " + (f"Where it costs no quality, about half on {MATTERS}. " if early else ""))
    if kept:
        n = TWELVE - len(kept)
        mix += (f"This time only {n} place{'s are' if n > 1 else ' is'} free: the reader keeps the {len(kept)} pieces listed here. Name the best {n} for the free places first, "
                "not on the subjects that stand there already if something as good is at hand, then the spares. Kept: " + "; ".join(p["title"] for p in kept) + ". ")
    subjects = sorted({r[0] for r in db.execute("select distinct subject from piece where subject is not null order by rowid desc limit 80")})
    a = night.ask("choose", f"Below are {len(short)} papers, essays and posts. Choose the best {TWELVE - len(kept)}. {split}. {mix}Leave out thin, "
                  "promotional, dated or broken texts, and anything that is only a stub or an advert. Order them for reading: the "
                  "strongest first, then varied. After them, in the same list, name up to 30 more as spares, the next best first, not several on one subject in a row; "
                  "spares may also be good specialist pieces.\nFor each give: number; ai: whether it is about AI or machine learning; whole: whether the text is all "
                  "there, not a teaser, an excerpt or a page behind a paywall (only the beginning and the end are shown to you, [...] is our cut); "
                  "why: your reason in at most 14 words, for the log; subject: one to three plain words, lower case unless a name, such as 'AI agents' or "
                  f"'cities'. Use one of these subjects where it fits: {', '.join(subjects) or '(none yet)'}.\n{tell(taste)}\n<text>\n"
                  + "\n\n".join(show(i, p) for i, p in enumerate(short)) + "\n</text>",
                  obj(pieces=many(obj(number={"type": "integer"}, ai=BOOL, whole=BOOL, why=STR, subject=STR))), effort="high", leave=-100_000)      # the morning itself may go over the cap a little
    out = []
    for c in a["pieces"]:
        if 0 <= c["number"] < len(short) and c["whole"] and not any(short[c["number"]] is q for q in out):
            p = short[c["number"]]
            p["why"], p["subject"] = short_(c["why"], 200), short_(c["subject"], 32)
            p["ai"] = c["ai"]
            out.append(p)
    if len(out) < min(5, len(short)):
        raise claude.Failed(f"only {len(out)} usable choices")
    return out


def short_(s, most):
    s = clean.ws(s).strip().rstrip(".")
    return s if 0 < len(s) <= most else None


def complete(picked, short, taste, early=False):
    """Twelve, whatever Claude answered: the right number of visitors, essays by Graham and AI, gaps filled by the model."""
    out, count = [], dict.fromkeys(("far", "in", "essay", "arxiv", "ai", "other"), 0)
    limit = {"far": FAR if taste else 0, "in": TWELVE - FAR if taste else TWELVE, "essay": 2 if early else 1, "arxiv": 8,
             "ai": AI_MAX if early else TWELVE, "other": TWELVE - AI_MIN if early else TWELVE}

    def take(p, heed=tuple(limit)):
        of = [k for k in ("far" if p["far"] else "in", p["kind"], "ai" if p["ai"] else "other") if k in heed]
        if len(out) == TWELVE or any(p is q for q in out) or heed and not room(p, out) or any(count[k] >= limit[k] for k in of):
            return
        out.append(p)
        for k in of:
            count[k] += 1
    for p in picked:
        take(p)
    # papers on other subjects take turns with those on AI: his best may be among them
    rest = [[p for p in short if p["kind"] == "arxiv" and not p["ai"]], [p for p in short if p["kind"] == "blog"],
            [p for p in short if p["kind"] == "arxiv" and p["ai"]], [p for p in short if p["kind"] == "essay"]]
    for n in range(max(map(len, rest))):
        for q in rest:
            if n < len(q):
                take(q[n])
    for heed in (("ai", "other"), ()):      # too few of the wanted kinds: anything readable is better than a gap
        for p in short:
            take(p, heed)
    return out


# ---- 6 the line under the title
def lines(picked, night):
    """One sentence of the author's own for each piece. Claude only points; what it points at is checked against the text."""
    options = [quote.choices(p["abstract"] if p["kind"] == "arxiv" else None, p["text_"].blocks) for p in picked]
    chosen = {}
    if night:
        text = "\n\n".join(f"--- piece {i}: {p['title']}\n" + "\n".join(f"{n}{' CUT' if len(s) > quote.TWO_LINES else ''}: {quote.cut(s)}" for n, s in enumerate(o)) for i, (p, o) in enumerate(zip(picked, options)) if o)
        a = attempt("lines", lambda: night.ask("lines", "Below are sentences from several pieces, numbered. For each piece give the number of the one sentence that "
                    "best tells someone who has only the title what the piece is about or why it is worth reading. It must be clear by itself: no 'this', "
                    "'they', 'and' or 'yet' that hangs on something before it. Those marked CUT are too long and shown as they will be cut. Take one of the others whenever one "
                    f"of them will do; a CUT one only if none does, and only if what is left still makes the point. Give -1 when none will do.\n<text>\n{text}\n</text>",
                    obj(lines=many(obj(piece={"type": "integer"}, sentence={"type": "integer"}))), effort="medium", leave=-100_000), {"lines": []})
        chosen = {c["piece"]: c["sentence"] for c in a["lines"]}
    for i, (p, o) in enumerate(zip(picked, options)):
        n = chosen.get(i)
        p["line"] = quote.subtitle(p["text_"].blocks) if p["kind"] != "arxiv" and quote.subtitle(p["text_"].blocks) else None if n == -1 else o[n] if n is not None and 0 <= n < len(o) else quote.first(o)


def finish(db, p):
    """The text once more, now with its pictures, and everything the phone needs."""
    t = p["text_"]
    if t.kind == "full":
        full = attempt(p["id"], lambda: fulltext.load(p, p["raw"], pictures=True))
        t = full[0] if full else t
    if not p.get("subject") and p["kind"] == "arxiv":
        p["subject"] = FIELD.get(json.loads(p["categories"])[0])
    body = store.pack(t.blocks) if t.blocks else None
    if p.get("line") and not quote.stands_in(p["line"], p["abstract"] if p["kind"] == "arxiv" else None, t.blocks):
        say("   not word for word, left out:", p["line"][:100])
        p["line"] = None
    rev = hashlib.sha256(body or b"").hexdigest()[:10]
    with db:
        db.execute("update piece set text=?, body=?, rev=?, why=?, subject=?, line=?, words=?, pages=?, date=?, authors=?, wing=coalesce(wing, ?) where id=?",
                   (t.kind, body, rev, p.get("why"), p.get("subject"), p.get("line"), p["words"], p["pages"], p["date"], p["authors"],
                    json.dumps(model.wing(p["vec"], p["kind"], p["words"])), p["id"]))
        db.executemany("insert or ignore into media values(?,?)", [(m.rsplit("/", 1)[1], p["id"]) for m in clean.pictures(t.blocks)])


def refresh(date=None, only=None):
    """The texts of one morning read again, after a change in the cleaning. Choice, order, wings and lines stay."""
    db = store.connect()
    date = date or db.execute("select max(date) from morning").fetchone()[0]
    for r in db.execute("select piece.* from shown join piece on piece.id=shown.piece where shown.date=? order by pos", (date,)).fetchall():
        if only and r["id"] != only:
            continue
        p = dict(r, vec=np.frombuffer(r["emb"], "float32"))
        got = attempt(p["id"], lambda: fulltext.load(p))
        if got and got[0].kind != "link":
            p["text_"], p["raw"] = got
            sign(p)
            finish(db, p)
            say("   again:", p["title"][:70])
    prune(db)
    check(db, date)


def judge():
    """The bar alone, over all that is there: verdicts are stored, so the next night need not ask again. Nothing is published."""
    db = store.connect()
    night_of = (dt.datetime.now(paths.TZ) + dt.timedelta(hours=20)).date().isoformat()      # its tokens count for the night it serves

    def log(step, tokens, note):
        with store.connect() as d:
            d.execute("insert into night(date, started, step, tokens, note) values(?,?,?,?,?)", (night_of, now(), step, tokens, note))
        say(f"claude {step}: {tokens} tokens, {note}")
    night = claude.Night(log)
    night.used = db.execute("select coalesce(sum(tokens), 0) from night where date=?", (night_of,)).fetchone()[0]
    last = db.execute("select max(date) from morning").fetchone()[0]
    pool, taste, _ = candidates(db, last)       # with the twelve of the last morning, to see how they fare
    good = sift(db, pool, taste, night, {})
    if "--try" in sys.argv:
        for p in trim(choose(db, good, taste, night, True), good, taste):
            say(f"   TRY {p['strength']} {p['title'][:80]} | {p['source']} | {p['subject']}")
    say(f"done: {len(good)} clear the bar, {night.used} tokens")


def relines(date=None):
    """The lines of one morning chosen anew from the texts as they are stored."""
    db = store.connect()
    date = date or db.execute("select max(date) from morning").fetchone()[0]
    rows = db.execute("select piece.* from shown join piece on piece.id=shown.piece where shown.date=? order by pos", (date,)).fetchall()
    picked = [dict(r, text_=fulltext.Text(r["text"], store.unpack(r["body"]))) for r in rows]
    lines(picked, claude.Night(lambda step, n, note: say(step, n, note)))
    with db:
        for p in picked:
            ok = p["line"] and quote.stands_in(p["line"], p["abstract"] if p["kind"] == "arxiv" else None, p["text_"].blocks)
            db.execute("update piece set line=? where id=?", (p["line"] if ok else None, p["id"]))
            say("  ", p["title"][:44], "|", p["line"] if ok else None)


# ---- 7 keep house
def honesty(db, date):
    """On the first morning of a week: did what was chosen beat the visitors, over the last eight weeks?"""
    day = dt.date.fromisoformat(date)
    week = (day - dt.timedelta(days=day.weekday())).isoformat()
    if db.execute("select 1 from honesty where week=?", (week,)).fetchone():
        return
    since = (day - dt.timedelta(weeks=8)).isoformat()
    votes = store.votes(db)
    mixed = {r[0] for r in db.execute("select date from shown where far=1")}     # mornings before there was a taste prove nothing
    rows = [(r["far"], votes[r["piece"]]) for r in db.execute("select * from shown where date>=?", (since,)) if r["piece"] in votes and r["date"] in mixed]
    with db:
        db.execute("insert into honesty values(?,?)", (week, json.dumps(model.honesty(rows) | {"replay": replay(db, since)})))


def replay(db, since):
    """Each past morning once more, with only what was known then: how often does the model put what he liked above what he did not,
    with votes alone, with the history too, and with the history but blind to the order of his clicks? 0.5 is guessing. Says 'enough' only from 100 pairs on."""
    final, won, pairs, days = store.votes(db), {"none": 0, "plain": 0, "past": 0}, 0, 0
    for m in db.execute("select * from morning where date>=? order by date", (since,)).fetchall():
        judged = [r[0] for r in db.execute("select piece from shown where date=?", (m["date"],)) if r[0] in final]
        k = training(db, m["made"])
        ids = [i for i in k["ids"] if i not in judged]
        judged = [i for i in judged if i in k["vec"]]
        if not judged or not ids:
            continue
        got = {}
        for name in won:        # a piece that stood there for days must not foretell its own vote by how he read it
            past = [(k["vec"][i], *x) for i, x in k.get(name, {}).items() if i not in judged]
            got[name] = model.score(np.stack([k["vec"][i] for i in judged]), np.stack([k["vec"][i] for i in ids]), [k["votes"][i] for i in ids], k["less_vecs"], past)
        if any(x is None for x in got.values()):
            continue
        for name, x in got.items():
            a, n = model.right(x, [final[i] for i in judged])
            won[name] += a
        pairs, days = pairs + n, days + bool(n)
    share = {name: x / pairs if pairs else None for name, x in won.items()}
    return {"pairs": pairs, "mornings": days, "votes_only": share["none"], "with_history": share["past"], "without_click_order": share["plain"], "enough": pairs >= 100}


def prune(db, days=45):
    """Old texts and pictures go, loved ones stay for ever; papers nobody was shown are forgotten."""
    old = (dt.date.today() - dt.timedelta(days=days)).isoformat()
    loved = {k for k, v in store.votes(db).items() if v == "love"}
    gone = [r["piece"] for r in db.execute("select piece from shown join piece on piece.id=shown.piece where shown.date<? and text in ('full','pdf')", (old,))
            if r["piece"] not in loved]
    with db:
        db.executemany("update piece set body=null, text='gone' where id=?", [(i,) for i in gone])
        db.executemany("delete from media where piece=?", [(i,) for i in gone])
        # spares that never came into the list may come again: they are read anew then
        idle = [(r[0],) for r in db.execute("select distinct piece from spare where piece not in (select piece from shown) and piece not in "
                                            "(select piece from spare where date>=? or date=(select max(date) from morning))", ((dt.date.today() - dt.timedelta(days=2)).isoformat(),))]
        db.executemany("update piece set body=null, text='none' where id=?", idle)
        db.executemany("delete from media where piece=?", idle)
        db.execute("delete from piece where kind='arxiv' and found<? and id not in (select piece from shown) and id not in (select piece from offer)",
                   ((dt.date.today() - dt.timedelta(days=14)).isoformat(),))
    keep = {r[0] for r in db.execute("select name from media")}
    for f in paths.MEDIA.iterdir():
        # fresh ones may belong to a run that has not written its pieces down yet
        if f.name not in keep and f.suffix in (".webp", ".gif") and time.time() - f.stat().st_mtime > 6 * 3600:
            f.unlink()
    shown = {f"{i.removeprefix('arxiv-')}.pdf" for (i,) in db.execute("select id from piece where kind='arxiv' and text in ('full','pdf')")}
    for f in paths.PDF.glob("*.pdf"):
        if f.name not in shown:
            f.unlink()


def check(db, date):
    n = db.execute("select count(*) from shown where date=? and pos<100", (date,)).fetchone()[0]
    rows = db.execute("select * from piece where id in (select piece from shown where date=? union select piece from spare where date=?)", (date, date)).fetchall()
    wrong = [] if 8 <= n <= TWELVE else [f"{n} pieces"]
    names = {f.name for f in paths.MEDIA.iterdir()}
    for r in rows:
        lost = [m for m in clean.pictures(store.unpack(r["body"])) if m.rsplit("/", 1)[1] not in names]
        wrong += [f"{r['id']}: {x}" for x, bad in (("no line", not r["line"]), ("no text", r["text"] == "full" and not r["body"]),
                                                   ("no wing", not r["wing"]), (f"{len(lost)} pictures lost", lost)) if bad]
    say("check:", "; ".join(wrong) or "all well")
    return wrong
