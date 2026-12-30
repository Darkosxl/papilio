"""The whole text of one piece, as blocks. Knows arXiv, Paul Graham's old pages and the usual blogs."""
import json, re, subprocess
from urllib.parse import urlsplit
from readability import Document
from . import clean, net, paths, pics

PLACE = {   # where the text sits, for sites we know
    "simonwillison.net": ".entry", "gwern.net": "#markdownBody", "lilianweng.github.io": ".post-content",
    "danluu.com": "main", "www.construction-physics.com": ".available-content",
}
TAIL = re.compile(r"(next article|related( articles| posts| reading)?|bibliography|comments|subscribe.*|share.*|more from.*)", re.I)
TEASER = re.compile(r"(keep|continue) reading|read the (full|rest of the) (story|article|post|piece)|this post is for (paid|paying)|"
                    r"(subscribe|sign in|log in|register|upgrade) (now )?to (read|continue|unlock|keep)", re.I)
TEXED = {"lilianweng.github.io", "danluu.com"}
MONTHS = "January February March April May June July August September October November December".split()


class Text:
    """kind: full | pdf | link. words: plain text for ranking and for Claude."""
    def __init__(self, kind, blocks=(), words="", pages=None, date=None, authors=()):
        self.kind, self.blocks, self.words, self.pages, self.date, self.authors = kind, list(blocks), words, pages, date, list(authors)


def load(piece, raw=None, pictures=False):
    """raw: bytes from an earlier load. Returns (Text, raw)."""
    kw = {"picture": pics.fetch, "drawing": lambda s: pics.draw(str(s))} if pictures else \
        {"picture": lambda u: {"src": "x", "w": 1, "h": 1}}
    if piece["kind"] == "arxiv":
        return arxiv(piece["id"].removeprefix("arxiv-"), raw, kw)
    raw = raw or net.get(piece["url"], limit=12_000_000)[0]
    host = urlsplit(piece["url"]).hostname
    t = essay(raw, piece, kw) if host in ("paulgraham.com", "www.paulgraham.com") else blog(raw, piece, host, kw)
    return t, raw


def arxiv(num, raw, kw):
    base = f"https://arxiv.org/html/{num}"
    if raw is None:
        try:
            raw = net.get(base, proxy=False)[0]
        except net.Unreachable as e:
            print("   no HTML version:", num, str(e)[-60:], flush=True)
            raw = b""
    art = clean.soup(raw).select_one("article.ltx_document, article") if raw else None
    if art:
        blocks = tailless(headless(clean.clean(art, base, **kw)))
        words = clean.text_of(blocks)
        if len(words.split()) > 900:
            return Text("full", blocks, words), raw
    words, pages = pdf_text(num)
    return Text("pdf", (), words, pages), b""


def headless(blocks):
    """Without the names and addresses some papers print before their first heading."""
    first = next((i for i, b in enumerate(blocks) if b["b"] == "h"), 0)
    front = [b for b in blocks[:first] if b["b"] == "fig" or len(clean.text_of([b]).split()) > 60]
    return front + blocks[first:]


LIFE = re.compile(r"(received (the|his|her|their|a|an)\b.{0,60}(degree|B\.|M\.|Ph)|is (currently |now )?(pursuing|working toward|an? .{0,60}"
                  r"(student|professor|researcher|engineer|scientist|lecturer)))", re.I)


def tailless(blocks):
    """Without the authors' portraits and lives some papers end with."""
    end, cut = len(blocks), len(blocks)
    while end:
        b = blocks[end - 1]
        if b["b"] == "p" and b["t"][0].get("b") and LIFE.search(clean.plain(b["t"])[:400]):
            cut = end = end - 1
        elif b["b"] == "fig" and not b.get("caption") and cut < len(blocks):
            cut = end = end - 1
        elif b["b"] in ("notes", "rule") and cut == len(blocks):
            end -= 1
        else:
            break
    return blocks[:cut] + [b for b in blocks[cut:] if b["b"] == "notes"]


def pdf(num):
    """The paper's PDF on disk, fetched at the first wish."""
    if not re.fullmatch(r"[\w.\-]+(/\d+)?", num):
        raise net.Unreachable("bad number")
    path = paths.PDF / f"{num.replace('/', '_')}.pdf"
    if not path.exists():
        data = net.get(f"https://arxiv.org/pdf/{num}", limit=60_000_000)[0]
        if not data.startswith(b"%PDF"):
            raise net.Unreachable("not a PDF")
        path.with_suffix(".part").write_bytes(data)
        path.with_suffix(".part").rename(path)
    return path


def pdf_text(num):
    p = pdf(num)
    out = subprocess.run(["pdftotext", "-enc", "UTF-8", str(p), "-"], capture_output=True, timeout=90).stdout.decode("utf-8", "replace")
    return re.sub(r"[ \t]+", " ", out), out.count("\f") or None


def essay(raw, piece, kw):
    s = clean.soup(raw)
    fonts = s.find_all("font", attrs={"face": "verdana"})
    if not fonts:
        return Text("link")
    main = max(fonts, key=lambda f: len(f.get_text()))
    main = main.find_parent("td") or main
    for img in main.find_all("img"):   # the title is a picture there, the rest are spacers
        if clean.ws(img.get("alt")).strip() or "trans_1x1" in (img.get("src") or ""):
            img.extract()
    for t in main.find_all("table"):
        if len(t.get_text()) < 200 and re.search(r"funded by|Y Combinator|Want to start", t.get_text()):
            t.extract()
    blocks, date = clean.clean(main, piece["url"], **kw), None
    if blocks and blocks[0]["b"] == "p":
        m = re.match(rf"({'|'.join(MONTHS)}) (\d{{4}})", clean.plain(blocks[0]["t"]))
        if m:
            date = f"{m.group(2)}-{MONTHS.index(m.group(1)) + 1:02}-01"
            if len(clean.plain(blocks[0]["t"])) < 40:
                blocks.pop(0)
    return finish(blocks, date)


def blog(raw, piece, host, kw):
    s = clean.soup(raw)
    if s.select_one(".paywall, [data-testid=paywall], .subscribe-wall"):
        return Text("link")
    date, authors = signed(s)
    el = s.select_one(PLACE[host]) if host in PLACE else None
    if el is None and s.select_one("meta[name=generator][content^=Discourse]"):
        el = forum(s)
    if el is None:
        el = around(s, clean.soup(Document(raw.decode("utf-8", "replace")).summary()))
    for x in el.select(".footnote-backref, .anchor, .headerlink, .share, .subscription-widget, .image-link-expand, .sr-only, "
                       ".toc, #TOC, .page-metadata, .entryFooter, .recent-articles, .mobile-date, .post-meta, .post__aside, .post__sidebar, .related-posts, .media-license, nav, footer"):
        x.extract()
    t = finish(clean.clean(el, piece["url"], tex=host in TEXED, **kw), date, piece["title"])
    t.authors = authors
    under = standfirst(s, piece["title"])
    if t.kind == "full" and under and under not in clean.ws(clean.text_of(t.blocks[:4])):
        t.blocks.insert(0, {"b": "p", "t": [{"t": under, "i": True}]})
        t.words = under + "\n\n" + t.words
    return t


def signed(page):
    """(date, authors) as the page itself states them, else None and []."""
    date, who = None, []

    def walk(x):
        nonlocal date
        if isinstance(x, list):
            for y in x:
                walk(y)
        elif isinstance(x, dict):
            d = x.get("datePublished")
            if "headline" in x or re.search("Article|Posting|Report", str(x.get("@type"))):
                date = date or (d if isinstance(d, str) and re.match(r"\d{4}-\d\d-\d\d", d) else None)
                a = x.get("author")
                for y in a if isinstance(a, list) else [a]:
                    if isinstance(y, dict) and y.get("@type", "Person") == "Person" and isinstance(y.get("name"), str):
                        who.append(y["name"])
            walk([v for v in x.values() if isinstance(v, (dict, list))])
    for el in page.select("script[type='application/ld+json']"):
        try:
            walk(json.loads(el.string or "null"))
        except ValueError:
            pass
    for sel, at in (("meta[property='article:published_time']", "content"), ("meta[name='citation_publication_date']", "content"), ("article time[datetime], main time[datetime]", "datetime"), ("time[datetime]", "datetime")):
        el = page.select_one(sel)
        if not date and el and re.match(r"\d{4}-\d\d-\d\d", el.get(at) or ""):
            date = el[at]
    if not who:
        who = [el.get("content") or "" for el in page.select("meta[name=author]")]
    who = [n for n in dict.fromkeys(clean.ws(w).strip() for w in who) if 2 < len(n) < 60 and "http" not in n]
    return date[:10] if date else None, who


def standfirst(page, title):
    """The piece's own subtitle, if the page shows one to its readers."""
    told = page.select_one("meta[property='og:description'], meta[name=description]")
    told = clean.ws(told.get("content")).strip() if told else ""
    for el in page.select("h2, h3, h4, p, div, span"):
        text = clean.ws(el.get_text()).strip()
        named = any(re.search(r"(^|[-_])(subtitle|standfirst|dek|deck)($|[-_])", c, re.I) for c in el.get("class") or [])
        if 25 <= len(text) <= 300 and text != title and (named or text == told):
            return text
    return None


def around(page, found):
    """readability finds the text but loses pictures. So: the smallest box of the real page that holds that text,
    unless it holds much else besides."""
    parts = [t for p in found.find_all(["p", "li", "blockquote"]) if len(t := clean.ws(p.get_text()).strip()) > 60]
    first = next((p for p in page.find_all(["p", "li", "blockquote"]) if parts and clean.ws(p.get_text()).strip() == parts[0]), None)
    much = len(clean.ws(found.get_text()))
    for box in first.parents if first else ():
        text = clean.ws(box.get_text())
        if len(text) > 1.3 * much + 400:
            break
        if sum(t in text for t in parts) >= 0.95 * len(parts):
            return box
    return found


def forum(page):
    """A Discourse thread: every post under the name of who wrote it."""
    out = clean.soup("<article></article>").article
    for post in page.select(".crawler-post"):
        name, body = post.select_one("[itemprop=name]"), post.select_one(".post, [itemprop=text]")
        for card in body.select(".onebox") if body else ():     # a preview of a linked page: the link is enough
            url = card.get("data-onebox-src") or (card.find("a", href=True) or {}).get("href") or ""
            p, a = page.new_tag("p"), page.new_tag("a", href=url)
            a.string = re.sub(r"^https?://(www\.)?", "", url)[:70]
            p.append(a)
            card.replace_with(p)
        if body:
            head = page.new_tag("h4")
            head.string = clean.ws(name.get_text()).strip() if name else "Someone"
            out.append(head)
            out.append(body.extract())
    return out if out.contents else None


CREDIT = re.compile(r"(photo|image|picture)?\s*(credits?|copyright|source)\s*:?", re.I)


def tidy(blocks):
    """Each picture once, and no credit lines standing about as paragraphs."""
    out, seen, skip = [], set(), 0
    for i, b in enumerate(blocks):
        short = b["b"] == "p" and len(clean.plain(b["t"])) < 60
        if skip and short:
            skip = 0
            continue
        skip = 0
        if short and CREDIT.fullmatch(clean.plain(b["t"]).strip()):
            skip = 1
            continue
        if b.get("caption") and "label" not in b:      # who took it is not what it shows
            text = re.sub(r"\s*\b(photo |image )?credits?:.{0,60}$", "", clean.plain(b["caption"]), flags=re.I)
            if not text:
                b.pop("caption")
            elif text != clean.plain(b["caption"]) and len(b["caption"]) == 1:
                b["caption"][0]["t"] = text
        if b["b"] == "fig" and "caption" not in b:
            key = tuple(p["src"] for p in b["images"])
            if key in seen:
                continue
            seen.add(key)
        out.append(b)
    return out


def finish(blocks, date, title=""):
    """Short bold paragraphs are headings on old pages; the title is already above the text."""
    blocks = tidy(blocks)
    if not any(b["b"] == "fig" for b in blocks):       # a heading for a graph that only a browser can draw
        blocks = [b for b in blocks if not (b["b"] == "h" and re.search(r"about this (graph|chart|figure)", clean.plain(b["t"]), re.I))]
    for b in blocks:
        if b["b"] == "p" and re.fullmatch(r"[_*\-\s]{4,}", clean.plain(b["t"])):
            b.clear()
            b["b"] = "rule"
        if b["b"] == "p" and all(r.get("b") for r in b["t"]) and len(clean.plain(b["t"])) < 80:
            b.update(b="h", level=3, t=[{k: v for k, v in r.items() if k != "b"} | ({"t": r["t"]} if "t" in r else {}) for r in b["t"]])
    same = lambda a, b: re.sub(r"\W", "", a).lower() == re.sub(r"\W", "", b).lower()
    for i, b in enumerate(blocks[:6]):     # title, section and byline stand above the text already
        if title and b["b"] == "h" and same(clean.plain(b["t"]), title):
            blocks = blocks[i + 1:]
            break
    if blocks and blocks[0]["b"] == "p" and re.fullmatch(r"By .{3,60}", clean.plain(blocks[0]["t"])):
        blocks = blocks[1:]
    for i in range(len(blocks) * 3 // 4, len(blocks)):
        if blocks[i]["b"] == "h" and TAIL.fullmatch(clean.plain(blocks[i]["t"]).strip()):
            blocks = blocks[:i]
            break
    while blocks and blocks[-1]["b"] in ("rule", "h"):
        blocks.pop()
    words = clean.text_of(blocks)
    if TEASER.search(clean.text_of(blocks[-3:])[-600:]):
        return Text("link")
    return Text("full" if len(words.split()) >= 200 else "link", blocks, words, date=date)
