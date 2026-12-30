"""Where new pieces come from. Adding a source = one address (table source, `papilio source add`)."""
import datetime as dt, re, time
from urllib.parse import urlencode, urlsplit, urlunsplit
import feedparser
from . import clean, net

CATS = ["cs.LG", "cs.CL", "cs.AI", "cs.CV", "cs.RO", "stat.ML", "math.OC", "math.ST", "quant-ph", "cond-mat.stat-mech",
        "q-bio.NC", "econ.GN", "cs.DS", "cs.PL", "cs.DC", "cs.HC"]
FEEDS = [
    ("https://simonwillison.net/atom/entries/", "Simon Willison", "blog"),
    ("https://lilianweng.github.io/index.xml", "Lilian Weng", "blog"),
    ("https://www.construction-physics.com/feed", "Construction Physics", "blog"),
    ("https://danluu.com/atom.xml", "Dan Luu", "blog"),
    ("https://www.quantamagazine.org/feed/", "Quanta Magazine", "blog"),
    ("https://gwern.substack.com/feed", "Gwern", "blog"),
    ("https://karpathy.bearblog.dev/feed/", "Andrej Karpathy", "blog"),
    ("https://hnrss.org/best", "Hacker News best", "links"),
]
NOT_TEXT = re.compile(r"(^|\.)(youtube\.com|youtu\.be|twitter\.com|x\.com|github\.com|reddit\.com|news\.ycombinator\.com|"
                      r"apps\.apple\.com|play\.google\.com|nytimes\.com|wsj\.com|ft\.com|bloomberg\.com|economist\.com)$")
norm = lambda s: clean.ws(s).strip()


def slug(url):
    u = urlsplit(url)       # some blogs tell their posts apart only after the ?
    return re.sub(r"[^a-z0-9]+", "-", (u.netloc.removeprefix("www.") + u.path + "-" + u.query).lower()).strip("-")[:110]


def tidy(url):
    u = urlsplit(url)
    q = "&".join(p for p in u.query.split("&") if p and not p.startswith(("utm_", "ref=", "fbclid")))
    return urlunsplit((u.scheme, u.netloc, u.path, q, ""))


def arxiv(days=4, most=1500):
    """Everything new in our categories of the last days, newest first."""
    now = dt.datetime.now(dt.UTC)
    span = f"[{now - dt.timedelta(days=days):%Y%m%d%H%M} TO {now:%Y%m%d%H%M}]"
    q = "(" + " OR ".join(f"cat:{c}" for c in CATS) + f") AND submittedDate:{span}"
    out = []
    for start in range(0, most, 500):
        for attempt in range(3):     # the API sometimes answers with an empty page
            raw = net.get("https://export.arxiv.org/api/query?" + urlencode(
                {"search_query": q, "start": start, "max_results": 500, "sortBy": "submittedDate", "sortOrder": "descending"}))[0]
            feed = feedparser.parse(raw)
            if feed.entries or start >= int(feed.feed.get("opensearch_totalresults", 0) or 0):
                break
            time.sleep(6)
        out += [paper(e) for e in feed.entries]
        print(f"   arXiv {len(out)}/{feed.feed.get('opensearch_totalresults')}", flush=True)
        if len(feed.entries) < 500:
            break
    return out


def paper(e):
    m = re.search(r"(\d+)\s*(?:pages|pp\b)", e.get("arxiv_comment", ""), re.I)
    num = re.sub(r"v\d+$", "", e.id.split("/abs/")[-1])
    return {"id": f"arxiv-{num.replace('/', '_')}", "kind": "arxiv", "source": "arXiv", "title": norm(e.title),
            "abstract": norm(e.summary), "authors": [norm(a.name) for a in e.authors], "date": e.published[:10],
            "url": f"https://arxiv.org/abs/{num}", "pages": int(m.group(1)) if m else None,
            "categories": [e.arxiv_primary_category["term"]] + [t["term"] for t in e.tags if t["term"] != e.arxiv_primary_category["term"]]}


def graham():
    """All essays on Paul Graham's list, newest first."""
    s, out, seen = clean.soup(net.get("https://paulgraham.com/articles.html")[0]), [], set()
    for a in s.find_all("a", href=True):
        h, t = a["href"], norm(a.get_text())
        if t and re.fullmatch(r"[\w-]+\.html", h) and h not in seen | {"index.html", "rss.html"}:
            seen.add(h)
            out.append({"id": f"pg-{h[:-5]}", "kind": "essay", "source": "Paul Graham", "title": t, "authors": ["Paul Graham"],
                        "date": None, "url": f"https://paulgraham.com/{h}", "abstract": None, "categories": [], "pages": None})
    return out


def feed(url, name, kind, most=12):
    f, out = feedparser.parse(net.get(url)[0]), []
    for e in f.entries[:40 if kind == "links" else most]:
        link = tidy(e.get("link") or "")
        host = (urlsplit(link).hostname or "").removeprefix("www.")
        if not host or NOT_TEXT.search(host) or link.endswith(".pdf") or host == "arxiv.org":
            continue
        t = e.get("published_parsed") or e.get("updated_parsed")
        who = [norm(a.get("name")) for a in e.get("authors", []) if a.get("name")] if kind != "links" else []
        begin = clean.soup(e.get("summary") or "").get_text(" ") if kind != "links" else ""
        out.append({"id": slug(link), "kind": "blog", "source": host if kind == "links" else name, "title": norm(e.get("title")),
                    # a list of links knows neither author nor date, only when it was linked: the page itself is asked
                    "authors": who if kind == "links" else who or [name], "date": time.strftime("%Y-%m-%d", t) if t and kind != "links" else None,
                    "url": link, "abstract": norm(begin)[:900] or None, "categories": [], "pages": None})
    return [p for p in out if p["title"] and p["id"]]
