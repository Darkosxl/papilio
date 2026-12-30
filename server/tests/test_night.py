import numpy as np
from test_api import api  # noqa: F401
from papilio import claude, night
from papilio.fulltext import Text


def many(n_paper=40, n_blog=20, n_essay=6, far=0):
    r = np.random.default_rng(0)
    out = []
    for kind, n in (("arxiv", n_paper), ("blog", n_blog), ("essay", n_essay)):
        for i in range(n):
            v = r.normal(size=384).astype("float32")
            out.append({"id": f"{kind}-{i:03}", "kind": kind, "source": f"s{i % 5}" if kind == "blog" else kind, "title": f"{kind} {i}", "date": f"2026-12-{i % 28 + 1:02}",
                        "abstract": "a", "authors": "[]" if kind != "essay" else '["Paul Graham"]', "categories": '["cs.LG"]', "vec": v / np.linalg.norm(v), "ai": kind == "arxiv" and i % 4 == 0, "rev": None, "far": False, "score": 0.0, "pages": None, "words": 900,
                        "text_": Text("full", [], "word " * 900)})
    for p in out[:far]:
        p["far"] = True
    return out


def test_twelve_without_claude_are_mixed():
    p = night.complete([], many(), None)
    kinds = [x["kind"] for x in p]
    assert len(p) == 12 == len({x["id"] for x in p}) and kinds.count("essay") == 1 and 4 <= kinds.count("arxiv") <= 8


def test_two_visitors_once_there_is_a_taste():
    pool = many(far=9)
    for picked in ([], pool[:9], pool[9:30]):
        out = night.complete(list(picked), pool, {"love": ["x"]})
        assert len(out) == 12 and sum(x["far"] for x in out) == 2


def test_few_readable_pieces_still_fill_the_morning():
    assert len(night.complete([], many(12, 0, 0), None)) == 12
    assert len(night.complete([], many(0, 3, 9), {"love": ["x"]})) == 12


def test_claudes_choice_leads_and_nonsense_is_dropped():
    short = many()

    class Fake:
        def ask(self, *a, **k):
            return {"pieces": [{"number": n, "ai": True, "whole": n != 5, "why": "why it is here.", "subject": "x" * (50 if n == 3 else 5)} for n in [999, 3, 3, -1, 45, 46, 47, 48, 1, 2, 4, 5]]}
    import sqlite3
    db = sqlite3.connect(":memory:")
    db.execute("create table piece(subject)")
    got = night.choose(db, short, None, Fake())
    assert [g["id"] for g in got][:2] == ["arxiv-003", "blog-005"] and len(got) == 8
    assert got[0]["why"] == "why it is here" and got[0]["subject"] is None


def test_shortlist_with_and_without_taste():
    pool = many(200, 60, 40)
    a = night.shortlist(pool, None, pool[:30])
    assert 35 <= len(a) <= 44 and {p["kind"] for p in a} == {"arxiv", "blog", "essay"} and not any(p["far"] for p in a)
    for i, p in enumerate(pool):
        p["score"] = 1 - i / len(pool)
    b = night.shortlist(pool, {"love": ["x"]}, pool[:30])
    assert sum(p["far"] for p in b) == 10 and len({p["id"] for p in b}) == len(b)


def test_the_cap_stops_the_night():
    n = claude.Night(lambda *a: None, cap=10)
    n.used = 10
    try:
        n.ask("x", "y", {})
        assert False
    except claude.Failed as e:
        assert "cap" in str(e)


def test_before_thirty_votes_five_or_six_are_on_ai():
    pool = many(200, 60, 40)
    short = night.shortlist(pool, None, [p for p in pool[:80]], early=True)
    ai = [p for p in short if p["ai"]]
    assert len(ai) >= 12 and len({p["id"] for p in short}) == len(short)
    other = [p for p in short if not p["ai"]]
    for picked in ([], ai[:12], other[:12], ai[:3] + other[:9]):
        for taste in (None, {"love": ["x"]}):
            out = night.complete(list(picked), short, taste, early=True)
            assert len(out) == 12 and sum(p["ai"] for p in out) in (5, 6) and sum(p["kind"] == "essay" for p in out) <= 2


def test_a_morning_laid_out_again_considers_its_own_pieces():
    pool = many(200, 60, 40)
    pool[150]["rev"] = "x"
    assert pool[150]["id"] in {p["id"] for p in night.shortlist(pool, None, pool[:30], early=True)}


def test_without_claude_the_models_best_are_in():
    pool = many(200, 60, 40)
    pool.sort(key=lambda p: p["ai"])            # the AI papers are the least to his taste here
    for i, p in enumerate(pool):
        p["score"] = 1 - i / len(pool)
    short = night.shortlist(pool, {"love": ["x"]}, [], early=True)
    out = night.complete([], short, {"love": ["x"]}, early=True)
    assert pool[0]["id"] in {p["id"] for p in out} and sum(p["ai"] for p in out) in (5, 6) and len(out) == 12


def test_the_nightly_command_itself(monkeypatch, api):      # noqa: F811
    import sys
    from papilio import __main__, paths
    seen = []
    monkeypatch.setattr(night, "run", lambda *a, **k: seen.append((a, k, paths.at_work())))
    monkeypatch.setattr(sys, "argv", ["papilio", "night"])
    __main__.main()
    assert seen == [((None,), {"use_claude": True, "again": False}, True)] and not paths.at_work()


def test_posts_told_apart_only_by_their_query(api):      # noqa: F811
    from papilio import sources
    p = lambda n, id=None: {"id": id or sources.slug(f"https://b.blog/?p={n}"), "kind": "blog", "source": "b", "title": f"t{n}", "authors": [], "date": None,
                            "url": f"https://b.blog/?p={n}", "abstract": None, "categories": [], "pages": None}
    assert sources.slug("https://www.b.blog/a/b.html") == "b-blog-a-b-html"      # the usual ids stay as they were
    assert night.add(api.db, [p(1, "b-blog")]) == 1                              # one from before, still known by its address
    assert night.add(api.db, [p(1), p(2), p(3)]) == 2 and night.add(api.db, [p(2)]) == 0
