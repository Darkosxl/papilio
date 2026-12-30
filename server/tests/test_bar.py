import numpy as np
from papilio import bar, night
from papilio.fulltext import Text
from test_api import api  # noqa: F401
from test_night import many

H, P = lambda t: {"b": "h", "level": 2, "t": [{"t": t}]}, lambda t: {"b": "p", "t": [{"t": t}]}
attempt = lambda name, f, other=None: f()


class Judge:
    """Lets the first of ten abstracts through; passes what says 'why'; finds lines with 'thin' thin."""
    def __init__(self, fail=()):
        self.fail, self.steps = fail, []

    def ask(self, step, prompt, *a, **k):
        self.steps.append(step)
        if step in self.fail:
            from papilio import claude
            raise claude.Failed(step)
        if step == "abstracts":
            return {"numbers": [n for n in range(200) if n % 10 == 0], "seen": 1}
        if step == "texts":
            return {"pieces": [{"number": i, "whole": i != 5, "line": "a thin line" if i == 3 else "heat flows because of this", "sort": bar.GOOD[0] if i != 4 else bar.BAD[0],
                                "passes": i != 2, "strength": 9 if i < 6 else 2} for i in range(7)]}
        return {"thin": [n for n, l in enumerate(l for l in prompt.split("<text>\n")[1].split("\n") if l[:1].isdigit()) if "thin" in l]}


def test_only_new_sound_and_whole_pieces_pass(api):
    items = many(7, 0, 0)
    out = bar.by_text(api.db, items, Judge(), attempt)
    # 2 fails, 3 is thin, 4 is only better by some percent, 5 is a teaser, 6 is too weak
    assert [i for i in range(7) if out[f"arxiv-{i:03}"][3]] == [0, 1]
    assert out["arxiv-003"][2] == "line" and len(bar.known(api.db)) == 7


def test_an_essay_needs_no_blind_line(api):
    class Harsh(Judge):
        def ask(self, step, prompt, *a, **k):
            if step == "lines alone":
                return {"thin": list(range(9))}
            a = super().ask(step, prompt)
            for i, v in enumerate(a["pieces"]):
                v.update(sort="own idea, argued" if i in (0, 1) else "mechanism or explanation", whole=True, passes=True, strength=5 if i == 3 else 6)
            return a
    items = many(1, 2, 4)      # 0 a paper, 1 and 2 posts, 3 to 6 essays
    out = bar.by_text(api.db, items, Harsh(), attempt)
    assert {i for i, r in out.items() if r[3]} == {"blog-000", "essay-001", "essay-002", "essay-003"}


def test_two_of_one_author_at_most_spares_included():
    essays, papers = many(0, 0, 6), many(20, 0, 0)
    order = essays + papers
    picked = night.trim(order, order, None)
    assert sum(p["kind"] == "essay" for p in picked) == 2 and not any(p["kind"] == "essay" for p in night.spare(order, order, picked))
    alone = night.trim(essays[:1] + papers, papers, None)
    assert sum(p["kind"] == "essay" for p in night.spare(order, order, alone)) == 1


def test_judged_once(api):
    papers, j = many(150, 0, 0), Judge()
    bar.by_abstract(api.db, papers, j, attempt)
    told = bar.known(api.db)
    assert sum(r["ok"] == bar.WAITS for r in told.values()) == 15 and sum(r["ok"] == 0 for r in told.values()) == 135
    assert j.steps == ["abstracts"] * 2


def test_no_answer_is_no_verdict(api):
    bar.by_abstract(api.db, many(20, 0, 0), Judge(fail=("abstracts",)), night.attempt)
    assert bar.known(api.db) == {}


def test_never_filled_up():
    passed = many(9, 1, 0)
    assert len(night.trim(passed[:3], passed, None)) == 10 and len(night.trim(passed[:8], passed, None)) == 8
    assert len(night.trim(passed[:4], passed[:4], None)) == 4
    far = many(12, 0, 0, far=6)
    assert sum(p["far"] for p in night.trim(far, far, {"love": ["x"]})) == 2


def test_the_excerpt_holds_beginning_results_and_end():
    w = lambda x: P(f"{x} " * 50)
    b = [H("1 Introduction"), w("intro"), H("2 Related work"), w("related"), H("3 Results"), w("result"), H("4 Conclusion"), w("end"), {"b": "fold", "t": [], "blocks": [w("appendix")]}]
    e = bar.excerpt({"kind": "arxiv", "text_": Text("full", b)})
    assert all(x in e for x in ("intro", "result", "end")) and "related" not in e and "appendix" not in e


def test_verdicts_never_reach_the_app(api):
    bar.keep(api.db, [("piece-0", "2026-12-27", "text", 1, "own idea, argued", "SECRET LINE", 9)])
    for path in ("/v1/morning", "/v1/pieces/piece-0", "/v1/garden"):
        assert "SECRET" not in api.get(path).text


def test_judging_leaves_enough_for_the_choice():
    from papilio import claude
    n = claude.Night(lambda *a: None, cap=1000)
    n.used = 950
    try:
        n.ask("texts", "x", {}, leave=100)
        assert False
    except claude.Failed as e:
        assert "kept for later" in str(e)
