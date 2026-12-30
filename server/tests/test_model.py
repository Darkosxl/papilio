import json, subprocess
from pathlib import Path
import numpy as np
from papilio import model

ROOT = Path(__file__).resolve().parents[2]


def made(groups, each, tight, seed):
    """Vectors like those of real texts: around the common middle, in groups that lie closer to each other than to the rest."""
    r, mean = np.random.default_rng(seed), model.atlas()[0]
    turn = lambda n: (lambda x: x / np.linalg.norm(x, axis=1, keepdims=True))(r.normal(size=(n, 384)))
    e = mean + 0.5 * np.repeat(turn(groups), each, axis=0) + tight * turn(groups * each)
    return (e / np.linalg.norm(e, axis=1, keepdims=True)).astype("float32")


def test_wing_is_the_prototypes():
    e = made(8, 3, 0.4, 7)
    d = [{"embedding": [float(x) for x in v], "kind": ("arxiv", "essay", "blog")[i % 3], "words": (None, 250, 900, 4000, 20000)[i % 5]} for i, v in enumerate(e)]
    js = ("globalThis.Papilio={};for(const f of ['atlas','wing','genome'])(0,eval)(require('fs').readFileSync(process.argv[1]+'/wings/'+f+'.js','utf8'));"
          "const P=globalThis.Papilio,d=JSON.parse(require('fs').readFileSync(0,'utf8'));"
          "console.log(JSON.stringify(d.map(a=>P.genome(a.embedding,P.atlas,a.kind,a.words))))")
    want = json.loads(subprocess.run(["node", "-e", js, str(ROOT)], input=json.dumps(d), capture_output=True, text=True, check=True).stdout)
    assert len(want) == 24 and np.std([w["u"] for w in want]) > 0.1
    for a, w in zip(d, want):
        g = model.wing(a["embedding"], a["kind"], a["words"])
        assert g["kind"] == w["kind"] and abs(g["size"] - w["size"]) < 1e-3
        assert np.allclose(g["u"], w["u"], atol=1e-4)


def arts():
    """24 pieces in 4 groups."""
    return [{"group": i // 6} for i in range(24)], made(4, 6, 0.4, 11)


def corpus():
    """1,160 pieces with one long axis from one kind of text to another, as a year of papers and essays has it."""
    e = made(58, 20, 0.5, 5)
    r = np.random.default_rng(6)
    way = r.normal(size=384)
    e = e + np.linspace(-0.45, 0.45, len(e))[:, None] * way / np.linalg.norm(way)
    e[3] = e[-1]
    return (e / np.linalg.norm(e, axis=1, keepdims=True)).astype("float32")


def test_no_taste_is_invented():
    _, e = arts()
    assert model.score(e, e[:0], []) is None
    assert model.score(e, e[:1], ["no"]) is None


def test_a_love_brings_its_kind_and_a_no_sends_it_off():
    d, e = arts()
    g = [a["group"] for a in d]
    kind = max(set(g), key=g.count)
    mine = [i for i, x in enumerate(g) if x == kind]
    rest = [i for i in range(len(g)) if i not in mine]
    up = model.score(e, e[mine[:1]], ["love"])
    assert np.mean(up[mine[1:]]) > np.mean(up[rest])
    down = model.score(e, e[[mine[0], rest[0]]], ["no", "love"])
    assert np.mean(down[mine[1:]]) < np.mean(up[mine[1:]])


def test_learned_ranking_separates_unseen():
    r = np.random.default_rng(1)
    c = corpus()
    axis = (c - c.mean(0)) @ (c[3] - c.mean(0))
    top, low = np.argsort(axis)[-120:], np.argsort(axis)[:120]
    r.shuffle(top), r.shuffle(low)
    s = model.score(c, c[np.r_[top[:20], low[:20]]], ["love"] * 10 + ["like"] * 10 + ["no"] * 20)
    assert (s[top[20:]][:, None] > s[low[20:]][None]).mean() > 0.9


def test_honesty():
    assert model.honesty([(0, "love")] * 5)["enough"] is False
    good = [(0, "love")] * 25 + [(0, "no")] * 5 + [(1, "no")] * 8 + [(1, "like")] * 2
    assert model.honesty(good)["learning"] is True
    assert model.honesty([(0, "like"), (0, "no")] * 15 + [(1, "like"), (1, "no")] * 5)["learning"] is False


def test_what_reading_says_in_order():
    full, half, opened, glance = (model.sign(*x) for x in ((100, 500, 2300, True), (55, 400, 2300, False), (30, 60, 2300, False), (2, 4, 2300, False)))
    assert full == half == (1, 0.5) and opened == (1, 0.2) and glance == (1, 0.1)
    assert model.sign(100, 5, 23000, True)[1] < 0.5          # flung to the end is not read
    assert 1 > full[1] > opened[1] > glance[1] > model.UNOPENED[1] and model.UNOPENED[0] == 0


def sides():
    c = corpus()
    axis = (c - c.mean(0)) @ (c[3] - c.mean(0))
    return c, np.argsort(axis)[-250:], np.argsort(axis)[:250]


def test_history_helps_where_votes_are_silent_but_never_overturns_them():
    c, top, low = sides()
    votes = c[np.r_[top[:20], low[:20]]], ["like"] * 20 + ["no"] * 20
    contrary = [(c[i], 0, 0.08) for i in top[150:]] * 5 + [(c[i], 1, 0.5) for i in low[150:]]
    s = model.score(c, *votes, (), contrary)
    assert (s[top[60:150]][:, None] > s[low[60:150]][None]).mean() > 0.75
    one = c[top[:1]], ["like"]
    seen = [(c[i], 0, 0.08) for i in low[:50]]
    a, b = model.score(c, *one), model.score(c, *one, (), seen)
    assert b[low[60:150]].mean() - b[top[60:150]].mean() < a[low[60:150]].mean() - a[top[60:150]].mean()


def test_reading_counts_from_the_first_day_without_any_vote():
    d, e = arts()
    g = [a["group"] for a in d]
    kind = max(set(g), key=g.count)
    mine, rest = [i for i, x in enumerate(g) if x == kind], [i for i, x in enumerate(g) if x != kind]
    s = model.score(e, [], [], (), [(e[mine[0]], 1, 0.5), (e[rest[0]], 0, 0.08)])
    assert np.mean(s[mine[1:]]) > np.mean(s[rest[1:]])
    assert model.score(e, [], [], (), [(e[0], 1, 0.1), (e[1], 0, 0.08)]) is None
