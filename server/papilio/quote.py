"""The line under a title: one sentence of the author's own, never anyone else's words.

Code cuts the piece into its sentences; Claude may only point at one by its number."""
import re
from . import clean, tex

TWO_LINES = 75      # characters that fit two lines on his phone (38 a line); the app measures for itself
SHORT = 25
# sentences that lean on the one before them
HANGS = re.compile(r"(And|But|Yet|So|Then|Thus|However|Here|It|He|She|They|Such|Also|Instead|Did|Tucked)\b|.*\b([Tt]his (?!year\b|paper\b|essay\b|article\b)|[Tt]hese|[Tt]hose)\b")
ABBREV = re.compile(r"(\b(e\.g|i\.e|cf|vs|etc|al|Dr|Mr|Mrs|Ms|Prof|St|Fig|Eq|Sec|No|approx|Inc|Ltd|Jr|Sr|U\.S|U\.K)|\b[A-Z])\.$")
END = re.compile(r"[.!?…][”\"’')\]]*(?=\s+[“\"‘'(\[]?[A-Z0-9])|[.!?…][”\"’')\]]*$")
WHO = "(?:we|it|they|he|she|I|you|the|this|that|these|those|there|its|their|our)"
CLAUSE = re.compile(r"[;:](?=\s)|(?=\s[—–]\s)|(?=—\w)|,(?=\s(?:(?:and|or|so|yet)\s" + WHO + r"|but|which|who|where|while|whereas|because|although|"
                    r"though|even|if|when|with|without|as|since|unless|including|one of)\b)")
OPENER = re.compile(r"(If|When|While|Although|Though|Because|Since|As|After|Before|Unless|Whereas|Once|In|For|On|At|By|With|Despite|To|From|Under|Given)\b")
NOT_ONE = re.compile(r"[\[\]\x00|]|\bet al\b|https?:|www\.|\bFigure \d|\bTable \d|\bSection \d|\d,$")


def sentences(text):
    out, start = [], 0
    for m in END.finditer(text):
        piece = text[start:m.end()].strip()
        if ABBREV.search(piece):
            continue
        out.append(piece)
        start = m.end()
    return out


def cuts(line):
    """Where the line may stop early: only behind a whole clause."""
    out = []
    for m in CLAUSE.finditer(line):
        n = m.start()
        head = line[:n]
        if m.group() == "," and OPENER.match(head) and "," not in head:
            continue        # "If the vines cross" has only begun
        if m.group() == "," and re.search(r"\b(if|when|while|although|though|because|unless)\b", head.rsplit(",", 1)[-1]):
            continue        # so has "We find that even if the light is strong"
        if re.search(r"\bnot\b|n't\b|\bless\b|\brather\b", head) and re.match(r",? (but|rather)\b", line[n:]):
            continue        # "depends not on size" without "but on speed" is half the thought
        if n >= SHORT and len(head.split()) >= 5 and head.count("(") == head.count(")") and head.count("“") == head.count("”") and head.count('"') % 2 == 0:
            out.append(n)
    return out


def fits(line):
    return len(line) <= TWO_LINES or any(n <= TWO_LINES for n in cuts(line))


def usable(s):
    return SHORT <= len(s) <= 280 and len(s.split()) >= 5 and not NOT_ONE.search(s) and fits(s) and \
        re.match(r"[“\"‘'(]?[A-Z0-9]", s) and s.count("“") == s.count("”") and s.count("(") == s.count(")")


def visible(runs):
    """One paragraph; formulas, note marks and code become a sign that no quoted sentence may hold."""
    return clean.ws("".join("\0" if "tex" in r or r.get("sup") or r.get("code") else r["t"] for r in runs)).strip()


def cut(line):
    """How a long line will look on his phone."""
    return line if len(line) <= TWO_LINES else line[:max(n for n in cuts(line) if n <= TWO_LINES)] + "…"


def choices(abstract, blocks, most=36):
    """The sentences that may stand under the title: those that fit whole, in the order of the piece, then a few that need a cut.
    Papers: from the abstract first."""
    texts = [visible(tex.runs(abstract))] if abstract else []
    texts += [visible(b["t"]) for b in blocks if b["b"] == "p"][:30]
    out = [s for i, t in enumerate(texts) for s in (sentences(t) or ([t] if i == 0 else [])) if usable(s)]
    out = [s for s in dict.fromkeys(out) if not HANGS.match(s)]
    return [s for s in out if len(s) <= TWO_LINES][:most] + [s for s in out if len(s) > TWO_LINES][:most // 3]


def stands_in(line, abstract, blocks):
    """The check: exactly like that, sign for sign, in the text the reader gets."""
    whole = [tex.plain(abstract)] if abstract else []
    whole += [clean.ws(clean.plain(b["t"])).strip() for b in blocks if b["b"] == "p"]
    return any(line in w for w in whole)


def subtitle(blocks):
    """The piece's own line under its title, where it has one that fits."""
    b = blocks[0] if blocks else {"b": ""}
    s = clean.plain(b["t"]) if b["b"] == "p" and len(b["t"]) == 1 and b["t"][0].get("i") else ""
    return s if usable(s) and len(s) <= TWO_LINES else None


def first(options):
    """Without Claude: the first that fits whole, else the first that needs a cut."""
    return next((s for s in options if len(s) <= TWO_LINES), options[0] if options else None)
