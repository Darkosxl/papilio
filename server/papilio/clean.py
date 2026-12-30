"""A web page as the blocks of API.md: headings, paragraphs, lists, quotes, code, formulas, pictures, tables.

Nothing of the page's own markup or scripts goes on to the phone, only text and a few flags."""
import json, re
from urllib.parse import urljoin, urlsplit
from bs4 import BeautifulSoup, Comment, NavigableString, Tag

DROP = {"script", "style", "nav", "noscript", "form", "button", "input", "select", "template", "iframe",
        "video", "audio", "canvas", "link", "meta", "head", "dialog"}
STYLE = {"b": "b", "strong": "b", "i": "i", "em": "i", "cite": "i", "var": "i", "code": "code", "tt": "code",
         "kbd": "code", "samp": "code", "sup": "sup", "sub": "sub"}
BLOCK = {"p", "div", "section", "article", "main", "header", "footer", "aside", "center", "table", "tr", "td", "th",
         "tbody", "dl", "dt", "dd", "details", "summary", "address", "figcaption"}
HEAD = {"h1", "h2", "h3", "h4", "h5", "h6"}
TEX = re.compile(r"\$\$(.+?)\$\$|\\\[(.+?)\\\]|\\\((.+?)\\\)|(?<![\\$\w])\$(?=[^\s$])([^$\n]{1,200}?)(?<=[^\s\\])\$(?![\w$])", re.S)


def ws(s):
    return re.sub(r"\s+", " ", s or "")


def join(base, href):
    """An address inside a page, or None when it is broken."""
    try:
        u = urljoin(base, (href or "").strip())
        urlsplit(u).port
        return u
    except ValueError:
        return None


def cls(el):
    return set(el.get("class") or [])


def plain(t):
    return "".join(r.get("t", r.get("alt", "")) for r in t)


def text_of(blocks):
    """All words of some blocks, for the word count, the embedding and Claude."""
    out = []
    for x in blocks:
        k = x["b"]
        if k in ("h", "p"):
            out.append(plain(x["t"]))
        elif k == "list":
            out += [text_of(i) for i in x["items"]]
        elif k in ("quote", "fold"):
            out.append(text_of(x["blocks"]))
        elif k == "code":
            out.append(x["text"])
        elif k == "math":
            out.append(x["alt"])
        elif k in ("fig", "table"):
            if k == "table":
                out += [" | ".join(plain(c["t"]) for c in r) for r in x["rows"]]
            out.append(plain(x.get("caption") or []))
        elif k == "notes":
            out += [plain(i["t"]) for i in x["items"]]
    return "\n\n".join(o for o in out if o.strip())


class Cleaner:
    """picture(url) -> {src, w, h} or None; drawing(svg element) -> the same. tex: the page writes $formulas$."""

    def __init__(self, base, picture=lambda u: None, drawing=lambda s: None, tex=False):
        self.base, self.picture, self.drawing, self.tex = base, picture, drawing, tex
        self.out, self.run, self.notes = [], [], []

    # ---- inline runs
    def say(self, s, st):
        if not s:
            return
        r = {"t": s, **st}
        if self.run and "t" in self.run[-1] and {k: v for k, v in self.run[-1].items() if k != "t"} == st:
            self.run[-1]["t"] += s
        else:
            self.run.append(r)

    def words(self, s, st):
        s = ws(str(s))
        if not (self.tex and not st.get("code")):
            return self.say(s, st)
        at = 0
        for m in TEX.finditer(s):
            self.say(s[at:m.start()], st)
            tex, at = next(g for g in m.groups() if g), m.end()
            if m.group(1) or m.group(2):
                self.end()
                self.out.append({"b": "math", "tex": tex.strip(), "alt": tex.strip()})
            else:
                self.run.append({"tex": tex.strip(), "alt": tex.strip()})
        self.say(s[at:], st)

    def end(self, **block):
        """Close the paragraph that is being written."""
        run, self.run = trim(self.run), []
        if run:
            self.out.append({**(block or {"b": "p"}), "t": run})

    def inside(self, el, st=None):
        """The blocks of one element, by themselves."""
        keep, self.out, self.run, held = self.out, [], [], self.run
        self.kids(el, st or {})
        self.end()
        got, self.out, self.run = self.out, keep, held
        return got

    def line(self, el, st=None):
        """An element as one inline run (captions, table cells, footnotes)."""
        t = []
        for x in self.inside(el, st):
            if x["b"] == "table":       # a small table that only stacks the words of one cell
                x = {"b": "p", "t": trim([r for row in x["rows"] for c in row for r in (*c["t"], {"t": " "})])}
            more = x["t"] if x["b"] in ("p", "h") else [{"tex": x["tex"], "alt": x["alt"]}] if x["b"] == "math" else \
                [{"t": text_of([x])}] if x["b"] in ("list", "quote", "code") else []
            t += ([{"t": " "}] if t and more else []) + more
        return t

    # ---- the walk
    def kids(self, el, st):
        for c in list(el.children):
            if isinstance(c, Comment):
                continue
            if isinstance(c, NavigableString):
                self.words(c, st)
            elif isinstance(c, Tag):
                self.tag(c, st)

    def tag(self, el, st):
        n, c = el.name, cls(el)
        if n in DROP or el.get("aria-hidden") == "true" and n != "svg" or el.has_attr("hidden") or \
                "display:none" in (el.get("style") or "").replace(" ", ""):
            return
        if c and self.latexml(el, n, c, st):
            return
        if n == "math":
            return self.math(el)
        if n == "br":
            if self.run and self.run[-1].get("t", "").endswith("\n"):
                return self.end()
            return self.say("\n", {}) if self.run else None
        if n in HEAD:
            self.end()
            self.kids(el, {k: v for k, v in st.items() if k != "b"})
            return self.end(b="h", level=min(4, max(2, int(n[1]))))
        if n in ("ul", "ol"):
            self.end()
            items = [b for b in (self.inside(li) for li in el.find_all("li", recursive=False)) if b]
            if items:
                x = {"b": "list", "ordered": n == "ol", "items": items}
                if n == "ol" and str(el.get("start", "1")).isdigit() and el.get("start", "1") != "1":
                    x["start"] = int(el["start"])
                self.out.append(x)
            return
        if n == "blockquote":
            self.end()
            got = self.inside(el)
            return self.out.append({"b": "quote", "blocks": got}) if got else None
        if n == "pre":
            return self.code(el)
        if n == "hr":
            self.end()
            return self.out.append({"b": "rule"})
        if n in ("img", "picture"):
            img = el if n == "img" else el.find("img")
            return self.image(img) if img else None
        if n == "svg":
            return self.svg(el)
        if n in ("object", "embed"):      # arXiv shows drawings this way
            if (el.get("type") or "image/").startswith("image/") and (el.get("data") or el.get("src")):
                return self.image(el)
            return self.kids(el, st) if n == "object" else None
        if "latex-rendered" in c and el.get("data-attrs"):      # Substack
            m = re.search(r'"persistentExpression":"((?:[^"\\]|\\.)*)"', el["data-attrs"])
            if m:
                self.end()
                x = json.loads(f'"{m.group(1)}"').strip()
                return self.out.append({"b": "math", "tex": x, "alt": x})
        if n == "figure":
            return self.figure(el)
        if n == "table" and self.is_data(el):
            return self.table(el, [r.find_all(["td", "th"], recursive=False) for r in el.find_all("tr")])
        if n in BLOCK and any(re.search(r"(^|[-_])caption($|[-_])", x) for x in c) and not trim(self.run) and self.out and \
                self.out[-1]["b"] == "fig" and "caption" not in self.out[-1]:
            cap = trim(self.line(el))
            if cap:
                self.out[-1]["caption"] = cap
            return
        if n in BLOCK:
            self.end()
            self.kids(el, st)
            return self.end()
        if n in STYLE:
            st = {**st, STYLE[n]: True}
        if n == "a":
            u = join(self.base, el.get("href"))
            if u and urlsplit(u).scheme in ("http", "https") and urlsplit(u)._replace(fragment="") != \
                    urlsplit(self.base)._replace(fragment=""):
                st = {**st, "href": u}
        self.kids(el, st)

    def latexml(self, el, n, c, st):
        """arXiv's HTML papers. True when the element was dealt with."""
        if not any(x.startswith("ltx_") for x in c):
            return False
        if c & {"ltx_title_document", "ltx_authors", "ltx_dates", "ltx_abstract", "ltx_bibliography", "ltx_page_footer",
                "ltx_page_logo", "ltx_ERROR", "ltx_TOC", "ltx_keywords", "ltx_classification", "ltx_tag_item",
                "ltx_role_institutetext", "ltx_role_thanks", "ltx_pagination", "ltx_rule", "biography", "ltx_biography", "ltx_nodisplay"}:
            return True
        if "ltx_role_footnotetext" in c and re.search(r"@|equal contribution|correspond", el.get_text(), re.I):
            return True     # who the authors are, not a note to the text
        if "ltx_note" in c:
            body = el.select_one(".ltx_note_content") or el
            mark = el.select_one(".ltx_note_mark")
            num = ws(mark.get_text()).strip() if mark else ""
            for m in body.select(".ltx_note_mark, .ltx_tag_note, .ltx_note_type"):
                m.extract()
            t = self.line(body)
            if t and "ltx_role_footnotemark" not in c:
                num = num or str(len(self.notes) + 1)
                self.notes.append({"n": num, "t": t})
            if num:
                self.say(num, {"sup": True})
            return True
        if c & {"ltx_equation", "ltx_equationgroup", "ltx_eqn_table"}:
            self.end()
            for row in el.select("tr.ltx_equation, tr.ltx_eqn_row") or [el]:
                maths = [m for m in row.find_all("math")]
                if maths:
                    x = {"b": "math", "tex": " ".join(tex_of(m) for m in maths), "alt": " ".join(alt_of(m) for m in maths)}
                    label = row.select_one(".ltx_tag_equation, .ltx_tag_equationgroup")
                    if label:
                        x["label"] = ws(label.get_text()).strip()
                    self.out.append(x)
            return True
        if c & {"ltx_listing", "ltx_verbatim"} and n != "figure":
            self.code(el)
            return True
        if "ltx_tabular" in c:
            rows = [r for r in el.select(".ltx_tr") if nearest(r, "ltx_tabular") is el]
            self.table(el, [[d for d in r.find_all(True, recursive=False) if cls(d) & {"ltx_td", "ltx_th"}] for r in rows])
            return True
        if "ltx_cite" in c:
            self.kids(el, st)
            return True
        if c & {"ltx_title_theorem", "ltx_title_proof"}:
            self.end()
            self.kids(el, {"b": True})
            self.say(" ", {})
            return True
        if c & {"ltx_theorem", "ltx_proof"}:
            self.end()
            got = self.inside(el)
            if len(got) > 1 and got[0]["b"] == got[1]["b"] == "p" and len(plain(got[0]["t"])) < 120:
                name = got.pop(0)["t"]      # "Theorem 2." runs into its sentence
                got[0]["t"] = name + [{"t": " "}] + got[0]["t"]
            self.out += got
            return True
        if "ltx_appendix" in c:
            self.end()
            got = self.inside(el)
            title = got.pop(0)["t"] if got and got[0]["b"] == "h" else [{"t": "Appendix"}]
            last = self.out[-1] if self.out else {"b": ""}
            if last["b"] in ("h", "p") and re.fullmatch(r"\W*(appendix|appendices|supplementary material)\W*", plain(last["t"]).strip(), re.I):
                self.out.pop()      # a bare "Appendix" above the closed appendices says nothing
            if got:
                self.out.append({"b": "fold", "t": title, "blocks": got})
            return True
        if c & {"ltx_para", "ltx_p", "ltx_minipage", "ltx_block", "ltx_logical-block"}:
            self.end()
            self.kids(el, st)
            self.end()
            return True
        flags = {"ltx_font_bold": "b", "ltx_font_italic": "i", "ltx_font_typewriter": "code"}
        if n == "span" and c & set(flags):
            self.kids(el, {**st, **{v: True for k, v in flags.items() if k in c}})
            return True
        return False

    # ---- the pieces
    def math(self, el):
        if el.get("display") == "block":
            self.end()
            self.out.append({"b": "math", "tex": tex_of(el), "alt": alt_of(el)})
        else:
            self.run.append({"tex": tex_of(el), "alt": alt_of(el)})

    def code(self, el):
        self.end()
        lines = el.select(".ltx_listingline")
        if lines:
            for m in el.find_all("math"):
                m.replace_with(alt_of(m))
            for m in el.select(".ltx_tag_listingline"):
                m.extract()
            # the page's own line breaks and what follows them are not the listing's indentation
            text = listing([x.get_text() for x in lines])
        else:
            for br in el.find_all("br"):
                br.replace_with("\n")
            text = el.get_text()
        lang = next((m.group(1) for x in [el, *el.find_all("code")] for k in cls(x)
                     if (m := re.match(r"(?:language|lang|highlight-source)-([\w+#-]+)", k))), None)
        if text.strip():
            self.out.append({"b": "code", "text": text.strip("\n").rstrip(), **({"lang": lang} if lang else {})})

    def image(self, img):
        src = img.get("data-src") or img.get("src") or img.get("data") or ""
        if not src or src.startswith("data:") or small(img):
            return
        got = self.picture(join(self.base, src)) if join(self.base, src) else None
        if got:
            alt = ws(img.get("alt")).strip()
            if alt and alt.lower() not in ("refer to caption", "[uncaptioned image]"):
                got = {**got, "alt": alt}
            self.end()
            self.out.append({"b": "fig", "images": [got]})

    def svg(self, el):
        """A drawing becomes a picture; a box that only frames text becomes that text."""
        inner = el.find_all("foreignobject")
        said = sum(len(f.get_text()) for f in inner)
        if not el.find("image") and (said > 350 or said > 60 and len(inner) < 4 and len(el.find_all(["path", "line", "circle"])) < 6):
            self.end()
            got = [b for f in inner if not f.find_parent("foreignobject") for b in self.inside(f)]
            if got:
                self.out.append({"b": "quote", "blocks": got})
            return
        got = self.drawing(el) if small(el) is False else None
        if got:
            self.end()
            self.out.append({"b": "fig", "images": [got]})

    def figure(self, el):
        self.end()
        caps = [c for c in el.find_all("figcaption") if c.find_parent("figure") is el]
        cap, label = [], None
        for c in caps:
            tag = c.select_one(".ltx_tag")
            if tag:
                label = ws(tag.get_text()).strip(" :.") or None
                tag.extract()
            cap += self.line(c)
            c.extract()
        got, pics, rest, parts = self.inside(el), [], [], []
        for b in got:
            if b["b"] == "fig" and re.fullmatch(r"\(?\w{1,2}\)?", b.get("label", "a")):     # (a), (b): halves of this one
                name = ([{"t": b["label"] + " "}] if b.get("label") else []) + b.get("caption", [])
                pics += [{**p, "alt": plain(name)} if name else p for p in b["images"]]
                parts += [{"t": " "}] + name if name else []
            else:
                rest.append(b)
        cap = trim(cap + parts)
        extra = {**({"caption": cap} if cap else {}), **({"label": label} if label else {})}
        if pics:
            self.out.append({"b": "fig", "images": pics, **extra})
            self.out += rest
        elif rest:
            host = next((b for b in rest if b["b"] == "table" and "caption" not in b), None)
            if host:
                host.update(extra)
            elif extra:
                self.out.append({"b": "p", "t": ([{"t": label + ". ", "b": True}] if label else []) + cap})
            self.out += rest

    def is_data(self, el):
        """Old pages lay themselves out in tables; those are walked through like any box."""
        if el.find("table") or el.find(["p", "h1", "h2", "blockquote", "pre"]):
            return False
        rows = [r.find_all(["td", "th"], recursive=False) for r in el.find_all("tr")]
        return len(rows) > 1 and max(map(len, rows)) > 1 and all(len(c.get_text()) < 900 for r in rows for c in r)

    def table(self, el, rows):
        self.end()
        out = []
        for r in rows:
            line = []
            for c in r:
                x = {"t": trim(self.line(c))}
                if c.name == "th" or "ltx_th" in cls(c):
                    x["head"] = True
                for a, b in (("colspan", "cols"), ("rowspan", "rows")):
                    if str(c.get(a, "1")).isdigit() and int(c.get(a, "1")) > 1:
                        x[b] = int(c[a])
                line.append(x)
            if any(c["t"] for c in line):
                out.append(line)
        cap = el.find("caption")
        if out:
            self.out.append({"b": "table", "rows": out, **({"caption": self.line(cap)} if cap else {})})


def listing(lines):
    """Lines of a program or algorithm. The page's own line breaks are not its indentation, em and en spaces are."""
    out = []
    for s in lines:
        s = re.sub(r"[ \t]*\n[ \t\n]*", " ", re.sub(r"^\s*\n[ \t\n]*", "", s))
        lead = re.match(r"[\s\u200b]*", s).group()
        # where there are em or en spaces, the plain ones between them are only the page's
        width = sum({"\u2003": 2, "\u2002": 1}.get(c, 0) for c in lead) if re.search("[\u2002\u2003]", lead) else len(lead.replace("\u200b", ""))
        rest = re.sub("[\u2000-\u200a\xa0]+", " ", re.sub("[\u200b\u2061-\u2064]", "", s[len(lead):])).rstrip()
        out.append((width, rest))
    base = min((w for w, r in out if r), default=0)
    return "\n".join(" " * min(w - base, 24) + r if r else "" for w, r in out)


def trim(run):
    """No space at the ends, none doubled, line breaks clean, no empty runs."""
    out, last = [], " "
    for r in run:
        if "t" in r:
            t = re.sub(r" *\n *", "\n", re.sub(r" {2,}", " ", r["t"]))
            if last[-1:] in " \n":
                t = t.lstrip(" \n")
            if not r.get("code"):
                t = re.sub(r",,(?=\s)", ",", t)      # "et al.,, 2021"
            if last[-1:] == "," and t[:1] == "," and not r.get("code"):
                t = t[1:]
            if not t:
                continue
            r, last = {**r, "t": t}, t
        else:
            last = "x"
        out.append(r)
    while out and "t" in out[-1]:
        t = out[-1]["t"].rstrip()
        if t:
            out[-1] = {**out[-1], "t": t}
            break
        out.pop()
    return out


def nearest(el, name):
    return next((p for p in el.parents if name in cls(p)), None)


def tex_of(m):
    a = m.find("annotation", encoding="application/x-tex")
    s = m.get("alttext") or (a.get_text() if a else "") or alt_of(m)
    return ws(re.sub(r"(?<!\\)%\s*\n", "", s)).strip()


def alt_of(m):
    return ws(flat(m)).strip() or ws(m.get("alttext")).strip()


def flat(m):
    """MathML as one line of plain text: x_i^2, (a+b)/2."""
    if isinstance(m, NavigableString):
        return re.sub("[\u200b\u2060-\u2064]", "", str(m))
    if m.name in ("annotation", "annotation-xml"):
        return ""
    k = [flat(c) for c in m.children if not (isinstance(c, NavigableString) and not c.strip() and m.name != "mtext")]
    arm = lambda s: s if len(s) < 2 or re.fullmatch(r"\w+|\(.*\)", s) else f"({s})"
    if m.name == "mfrac" and len(k) == 2:
        return f"({k[0]} over {k[1]})" if m.get("linethickness") in ("0", "0pt", "0.0pt") else f"{arm(k[0])}/{arm(k[1])}"
    if m.name in ("msub", "munder") and len(k) == 2:
        return f"{k[0]}_{arm(k[1])}"
    if m.name == "msup" and len(k) == 2:
        return k[0] + k[1] if k[1] in ("′", "″", "*", "∗") else f"{k[0]}^{arm(k[1])}"
    if m.name in ("msubsup", "munderover") and len(k) == 3:
        return f"{k[0]}_{arm(k[1])}^{arm(k[2])}"
    if m.name == "mover" and len(k) == 2:
        over = {"^": "\u0302", "~": "\u0303", "¯": "\u0304", "‾": "\u0304", "˙": "\u0307", "→": "\u20d7", "˜": "\u0303", "ˆ": "\u0302"}.get(k[1])
        return k[0] + (over if over and len(k[0]) == 1 else "" if over else f"^{arm(k[1])}")
    if m.name == "msqrt":
        return f"√({''.join(k)})"
    if m.name == "mtr":
        return " ".join(k)
    if m.name == "mtable":
        return "; ".join(k)
    if m.name == "mo" and "".join(k) in "=<>≤≥≈∈→←∼≠≜≔∝⊂⊆+−±":
        return f" {''.join(k)} " if "".join(k) not in "+−±" else "".join(k)
    if m.name == "mo" and m.get("fence") and "".join(k) in ("OPEN", "CLOSE"):
        return ""
    return "".join(k)


def small(el):
    """Icons, trackers and spacers are not pictures."""
    def n(v):
        m = re.match(r"\d+", str(v or ""))
        return int(m.group()) if m else None
    w, h = n(el.get("width")), n(el.get("height"))
    return (w is not None and w < 48) or (h is not None and h < 32)


def soup(html):
    return BeautifulSoup(html, "lxml")


def clean(el, base, **kw):
    c = Cleaner(base, **kw)
    out = c.inside(el)
    if c.notes:
        out.append({"b": "notes", "items": c.notes})
    return out


def pictures(blocks):
    for b in blocks:
        if b["b"] == "fig":
            yield from (i["src"] for i in b["images"])
        elif b["b"] in ("quote", "fold"):
            yield from pictures(b["blocks"])
        elif b["b"] == "list":
            for i in b["items"]:
                yield from pictures(i)
