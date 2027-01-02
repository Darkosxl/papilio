"""The teacher's Markdown as the blocks of API.md, so that every device draws it with what it already has."""
import re
from markdown_it import MarkdownIt
from markdown_it.tree import SyntaxTreeNode
from mdit_py_plugins.dollarmath import dollarmath_plugin
from . import tex

_md = MarkdownIt("commonmark", {"html": False}).enable("table").use(dollarmath_plugin, allow_labels=False, allow_space=False, allow_digits=False, double_inline=True)
_LATEX = ((re.compile(r"\\\[(.+?)\\\]", re.S), r"$$\1$$"), (re.compile(r"\\\((.+?)\\\)", re.S), r"$\1$"))


def blocks(text, draw=lambda source: None):
    """`draw` turns the source of a mermaid fence into a picture {src, w, h}, or None: then the source is shown."""
    for pattern, by in _LATEX:
        text = pattern.sub(by, text)
    return _blocks(SyntaxTreeNode(_md.parse(text)), draw)


def inline(text):
    """One line, for an option's label."""
    out = blocks(" ".join(text.split()))
    return out[0]["t"] if len(out) == 1 and out[0]["b"] == "p" else [{"t": text}]


def _blocks(node, draw):
    out = []
    for n in node.children:
        kind = n.type
        if kind == "paragraph":
            out += _paragraph(n.children[0])
        elif kind == "heading":
            out.append({"b": "h", "level": min(4, max(2, int(n.tag[1]))), "t": _runs(n.children[0])})
        elif kind in ("bullet_list", "ordered_list"):
            ordered = kind == "ordered_list"
            out.append({"b": "list", "ordered": ordered, **({"start": int(n.attrs.get("start", 1))} if ordered else {}), "items": [_blocks(i, draw) for i in n.children]})
        elif kind == "blockquote":
            out.append({"b": "quote", "blocks": _blocks(n, draw)})
        elif kind in ("fence", "code_block"):
            lang, source = (n.info.split() or [""])[0].lower(), n.content.rstrip("\n")
            picture = draw(source) if lang == "mermaid" else None
            out.append({"b": "fig", "images": [{**picture, "alt": "Diagram"}]} if picture else {"b": "code", "text": source, **({"lang": lang} if lang else {})})
        elif kind == "math_block":
            out.append(_math(n.content))
        elif kind == "table":
            out.append({"b": "table", "rows": [[{"t": _runs(c.children[0]), "head": c.type == "th", "cols": 1, "rows": 1} for c in row.children]
                                               for part in n.children for row in part.children]})
        elif kind == "hr":
            out.append({"b": "rule"})
    return out


def _math(source):
    return {"b": "math", "tex": source.strip(), "alt": tex.alt(source.strip())}


def _paragraph(node):
    """A formula between $$ inside a paragraph stands on a line of its own."""
    out, run = [], []
    for r in _runs(node) + [None]:
        if r and "display" not in r:
            run.append(r)
            continue
        if any(x.get("t", "x").strip() for x in run):
            out.append({"b": "p", "t": run})
        run = []
        if r:
            out.append(_math(r["display"]))
    return out


def _runs(node, **look):
    out = []
    for n in node.children:
        if n.type in ("strong", "em"):
            out += _runs(n, **look, **{"b" if n.type == "strong" else "i": True})
        elif n.type == "link":
            href = str(n.attrs.get("href", ""))
            out += _runs(n, **look, **({"href": href} if href.startswith(("http://", "https://")) else {}))
        elif n.type == "math_inline":
            out.append({"tex": n.content.strip(), "alt": tex.alt(n.content.strip())})
        elif n.type == "math_inline_double":
            out.append({"display": n.content})
        elif n.type == "code_inline":
            out.append({"t": n.content, **look, "code": True})
        elif n.type in ("softbreak", "hardbreak"):
            out.append({"t": " "})
        elif n.content:
            out.append({"t": n.content, **look})
    whole = []
    for r in out:       # neighbours that look alike are one run
        if whole and "t" in r and "t" in whole[-1] and {**r, "t": 0} == {**whole[-1], "t": 0}:
            whole[-1] = {**r, "t": whole[-1]["t"] + r["t"]}
        else:
            whole.append(r)
    return whole
