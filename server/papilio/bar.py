"""The bar: no minor steps, only what gives a new understanding.

A piece passes if one understands something afterwards that one did not before. Each is judged once, on its text, and the verdict kept.
Papers first by their abstract, then what is left by introduction, results and conclusion. Last, the lines alone are read blind,
without titles: a thin one puts its piece out. Not so for essays: they live from how they are argued. Nothing written here ever leaves the server."""
import datetime as dt, os, re
from concurrent.futures import ThreadPoolExecutor
from . import clean
from .claude import BOOL, STR, many, obj

GOOD = ["mechanism or explanation", "overturns or settles something", "new way of seeing or doing", "own idea, argued"]
BAD = ["some percent better", "variant or ablation of a known method", "known method on new data or field", "survey or overview",
       "position without a new argument", "release notes or news", "how-to or resource", "claims more than it shows", "thin or unclear"]
BAR = ("The bar: does a curious, well-read person understand something about the world, or about how something works, afterwards that they did not before?\n"
       "Passes: a new mechanism or explanation; a result that overturns or settles something; a new way of seeing or doing that carries beyond this one case; "
       "an essay with an idea of its own, argued.\n"
       "Fails: some percent better on a benchmark; a variant or ablation of a known method; a known method on one more data set, language or field; "
       "a new benchmark or data set that only shows that models still fail; surveys; position papers without a new argument; release notes, announcements, "
       "news; how-to texts; a theorem that only tightens a constant or widens a known case.\n"
       "An essay needs no result: judge it by whether it has an idea of its own and argues it well.\n"
       "Judge by what the text shows, never by the title or by words such as novel, first, surprising, fundamental. When in doubt, it fails.")
ABSTRACTS, TEXTS = 110, 8       # pieces in one question
MOST_TEXTS = int(os.environ.get("PAPILIO_TEXTS", 90))       # read closely in one night
LEAVE = 200_000                 # tokens kept for choosing and the lines, so that judging never eats the morning
WAITS = -1                      # verdict.ok: may clear the bar, its text is still to be read


def known(db):
    return {r["piece"]: r for r in db.execute("select * from verdict")}


def keep(db, rows):
    with db:
        db.executemany("insert or replace into verdict values(?,?,?,?,?,?,?)", rows)


def argues(kind, sort):
    """An essay, wherever it stands: judged by its idea and its argument, not by whether one line of it sounds new."""
    return kind == "essay" or kind != "arxiv" and sort == "own idea, argued"


def pieces(items, n):
    return [items[i:i + n] for i in range(0, len(items), n)]


def by_abstract(db, papers, night, attempt):
    """Marks the papers that fail already by their abstract. What Claude did not answer stays undecided."""
    today = dt.date.today().isoformat()

    def ask(part):
        text = "\n\n".join(f"{i}. {p['title']}\n{p['abstract']}" for i, p in enumerate(part))
        a = attempt("abstracts", lambda: night.ask("abstracts", f"Below are {len(part)} abstracts of new papers. Which of them may clear this bar?\n{BAR}\n"
                    "Give the numbers of those worth a closer look at their full text. Usually that is fewer than one in eight; there is no number to reach, "
                    f"none is a fine answer. Also give seen, the number of abstracts you read.\n<text>\n{text}\n</text>",
                    obj(numbers=many({"type": "integer"}), seen={"type": "integer"}), effort="low", leave=LEAVE + 100_000))
        return part, a
    with ThreadPoolExecutor(3) as pool:
        for part, a in pool.map(ask, pieces(papers, ABSTRACTS)):
            if a:
                yes = set(a["numbers"])
                keep(db, [(p["id"], today, "abstract", WAITS if i in yes else 0, None, None, None) for i, p in enumerate(part)])


def excerpt(p, most=2300):
    """What the judgement rests on: a paper's introduction, results and end; the beginning and end of anything else."""
    t = p["text_"]
    cut = lambda s, n: " ".join(s.split()[:n])
    if p["kind"] != "arxiv" or not t.blocks:
        w = t.words.split()
        return " ".join(w) if len(w) <= most else " ".join(w[:most - 500]) + " [...] " + " ".join(w[-500:])
    parts, name = [["", []]], ""
    for b in t.blocks:
        if b["b"] == "h" and b["level"] == 2:
            parts.append([clean.plain(b["t"]), []])
        elif b["b"] != "fold":
            parts[-1][1].append(b)
    full = [(n, clean.text_of(b)) for n, b in parts if b]
    pick = lambda what, n: next((f"[{h}] " + cut(x, n) for h, x in full if re.search(what, h, re.I)), "")
    begin = pick("introduction", 900) or (f"[{full[0][0]}] " + cut(full[0][1], 900) if full else "")
    end = next((f"[{h}] " + cut(x, 450) for h, x in reversed(full) if re.search("conclu|discussion|limitation", h, re.I)), "")
    got = [begin, pick(r"result|finding|experiment|evaluation|theorem|analysis", 850), end]
    return "\n".join(dict.fromkeys(g for g in got if g))


def by_text(db, items, night, attempt):
    """The closer look. items have text_. Stores and returns {id: verdict row}."""
    today, out = dt.date.today().isoformat(), {}

    def ask(part):
        text = "\n\n".join(f"--- {i} | {p['source']} | {p['date'] or 'undated'}\n{p['title']}\n" + (f"Abstract: {p['abstract']}\n" if p["kind"] == "arxiv" else "") + excerpt(p)
                           for i, p in enumerate(part))
        return part, attempt("texts", lambda: night.ask("texts", f"Below are {len(part)} pieces: papers (abstract, introduction, results, end) and essays or posts. "
                             f"Judge each strictly by itself.\n{BAR}\nFor each give: number; whole: whether it is a real, complete text (not a teaser, stub or broken page; [...] is our own cut); "
                             "line: in one plain sentence, what one understands afterwards that one did not before, stating the thing itself and not that it was studied "
                             "(write 'nothing new' if there is nothing); sort: what it is; passes; strength 0 to 10: how much one understands afterwards and how far beyond "
                             f"this case it carries. Weigh the results against what is claimed.\n<text>\n{text}\n</text>",
                             obj(pieces=many(obj(number={"type": "integer"}, whole=BOOL, line=STR, sort={"type": "string", "enum": GOOD + BAD}, passes=BOOL,
                                                 strength={"type": "integer"}))), effort="medium", leave=LEAVE))
    with ThreadPoolExecutor(3) as pool:
        for part, a in pool.map(ask, pieces(items, TEXTS)):
            for v in (a or {"pieces": []})["pieces"]:
                if 0 <= v["number"] < len(part):
                    p = part[v["number"]]
                    ok = v["passes"] and v["whole"] and v["sort"] in GOOD and v["strength"] >= 6
                    out[p["id"]] = [p["id"], today, "text", int(ok), v["sort"], clean.ws(v["line"]).strip()[:500], max(0, min(10, v["strength"]))]
    kind = {p["id"]: p["kind"] for p in items}
    blind({i: r for i, r in out.items() if not argues(kind[i], r[4])}, night, attempt)
    keep(db, [tuple(r) for r in out.values()])
    return out


def blind(rows, night, attempt):
    """The lines of those that passed, without titles and sources. A thin line puts the piece out."""
    left = [r for r in rows.values() if r[3]]
    if not left:
        return
    text = "\n".join(f"{i}. {r[5]}" for i, r in enumerate(left))
    a = attempt("lines alone", lambda: night.ask("lines alone", "Each line below says what a reader is meant to understand after reading some text, which you do not see. Give the numbers of the "
                "thin ones: those that only say that something was built, measured, improved or discussed; that hold for one tool or data set alone; that a well-read person knew "
                f"already; or that are too vague to be wrong. Be strict.\n<text>\n{text}\n</text>", obj(thin=many({"type": "integer"})), effort="medium"))
    for i in (a or {"thin": []})["thin"]:
        if 0 <= i < len(left):
            left[i][2], left[i][3] = "line", 0
