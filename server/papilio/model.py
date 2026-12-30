"""The small model: embeddings, the wing drawn from them, and the ranking learned from votes."""
import json, math, re
from functools import lru_cache
from pathlib import Path
import numpy as np
from . import paths

NAME = "BAAI/bge-small-en-v1.5"
WORTH = {"love": 1.0, "like": 0.5, "no": -0.6}
ENOUGH = 30      # votes from which the learned model takes over from closeness


def embed(texts):
    from fastembed import TextEmbedding
    m = TextEmbedding(NAME, cache_dir=str(paths.MODELS), threads=2)   # the machine is shared
    out = []
    for i, v in enumerate(m.embed(texts, batch_size=16), 1):
        out.append(v)
        if i % 200 == 0:
            print(f"   embedded {i}/{len(texts)}", flush=True)
    return np.asarray(out, dtype="float32").reshape(-1, 384)


@lru_cache
def atlas():
    a = json.loads((Path(__file__).parent / "atlas.json").read_text())
    return np.array(a["mean"]), np.array(a["comps"]), [np.array(q) for q in a["quantiles"]]


def wing(emb, kind, words):
    """As wings/genome.js and sizeFromWords in wings/wing.js; tests compare the two."""
    mean, comps, quant = atlas()
    u = []
    for z, q in zip(comps @ (np.asarray(emb, "float64") - mean), quant):
        n = len(q) - 1
        if z <= q[0] or z >= q[n]:
            u.append(0.0 if z <= q[0] else 1.0)
            continue
        j = int(np.searchsorted(q, z, side="left")) - 1
        u.append((j + (z - q[j]) / ((q[j + 1] - q[j]) or 1)) / n)
    t = (math.log(words) - math.log(400)) / (math.log(14000) - math.log(400)) if words else None
    size = 1.0 if t is None else 0.74 + 0.48 * min(1, max(0, t))
    return {"u": [round(x, 5) for x in u], "kind": kind, "size": round(size, 4)}


def unit(x):
    return x / (np.linalg.norm(x, axis=-1, keepdims=True) + 1e-9)


def sign(progress, seconds, words, end, timed=True):
    """What an article opened but not voted on says: (label, weight). A love weighs 2, a like or a no 1."""
    if not timed:       # app 1.0 knows whether, not how long
        return 1, 0.3 if end else 0.1
    share = seconds / (max(words or 0, 200) / 230 * 60)      # of the time the whole piece takes
    if end and share >= 0.3 or share >= 0.6 and progress >= 50:
        return 1, 0.5
    return 1, 0.2 if seconds >= 20 else 0.1


UNOPENED = (0, 0.08)     # the title stood on his screen and he left it


ASKED = 0.7              # he asked about it: strong interest, still below a like
SWAPPED = (0, 0.35)      # he swept the title away: more than leaving it, less than "not for me"


def drawn(weight, pull):
    """A piece without a vote: how it was read, and how soon he chose it. Together never more than a question he asked."""
    return min(ASKED, weight + pull)


def score(cand, voted, values, less=(), history=(), ready=None):
    """Higher = more his taste. cand: n x 384; voted: the voted pieces' embeddings, values: love | like | no;
    less: embeddings of loved pieces whose subject he crossed out; history: (embedding, label, weight) of pieces without a vote.
    None before there is a love, a like or an article read well: a glance, a click or a no alone is no taste (ready: whether one was read well)."""
    good = [v for v in values if v != "no"]
    if not good and not (any(y == 1 and w >= 0.3 for _, y, w in history) if ready is None else ready):
        return None
    mean = atlas()[0].astype("float32")      # without what all texts share, closeness says something
    c, v = unit(cand - mean), unit(np.asarray(voted, "float32").reshape(-1, cand.shape[1]) - mean)
    hv = unit(np.stack([e for e, _, _ in history]) - mean) if len(history) else np.zeros((0, c.shape[1]), "float32")
    hy, hw = np.array([y for _, y, _ in history], "int64"), np.array([w for _, _, w in history], "float64")
    if len(values) >= ENOUGH and len(good) < len(values):
        s = learned(v, values, c, hv, hy, hw)
    else:
        w = np.r_[[WORTH[x] for x in values], 0.5 * hw * np.where(hy == 1, 1, -1)]
        sim = np.clip(c @ np.vstack([v, hv]).T, 0, None) ** 2
        s = np.zeros(len(c))
        if (w > 0).any():        # the three closest count, not the average of everything he loves
            s += np.sort(sim[:, w > 0] * w[w > 0], axis=1)[:, -3:].mean(axis=1)
        if (w < 0).any():
            s += np.sort(sim[:, w < 0] * w[w < 0], axis=1)[:, :3].mean(axis=1)
        s = s / (np.abs(s).max() + 1e-9)
    if len(less):
        s = s - 0.8 * np.clip((c @ unit(np.asarray(less) - mean).T).max(axis=1), 0, None)
    return s


def learned(v, values, c, hv, hy, hw, rounds=300, keep=0.2):
    """Logistic regression, love counting twice; a second and it is retrained from nothing every night.
    keep holds the model simple: with less of it every point is learned by heart, however light, and history overturned votes in the tests."""
    y = np.array([x != "no" for x in values], "float64")
    w = np.array([2.0 if x == "love" else 1.0 for x in values])
    w[y == 0] *= w[y == 1].sum() / w[y == 0].sum()       # many loves do not drown the noes
    if len(hw):         # on either side the history together weighs a quarter of the votes at most
        for side in (0, 1):
            if (hy == side).any():
                hw = np.where(hy == side, hw * min(1.0, 0.25 * w[y == side].sum() / hw[hy == side].sum()), hw)
        v, y, w = np.vstack([v, hv]), np.r_[y, hy], np.r_[w, hw]
    w /= w.mean()
    a, b, n = np.zeros(v.shape[1]), 0.0, len(y)
    for _ in range(rounds):
        e = w * (1 / (1 + np.exp(-(v @ a * 4 + b))) - y)
        a -= 1.0 * (4 * v.T @ e / n + keep * a)
        b -= 1.0 * e.mean()
    return np.tanh((c @ a * 4 + b) / 2)


def right(scores, votes):
    """(pairs in the right order, pairs) among one morning's voted pieces; a tie is half right."""
    up, down = [s for s, v in zip(scores, votes) if v != "no"], [s for s, v in zip(scores, votes) if v == "no"]
    return sum((a > b) + 0.5 * (a == b) for a in up for b in down), len(up) * len(down)


def spread(emb, order, n, close=0.86):
    """The first n of an order, leaving out near doubles of what is already taken."""
    taken = []
    for i in order:
        if all(float(emb[i] @ emb[j]) < close for j in taken):
            taken.append(int(i))
            if len(taken) == n:
                break
    return taken


def honesty(rows):
    """rows: (far, vote). Do the chosen beat the visitors, clearly?"""
    share = lambda r: sum(v != "no" for _, v in r) / len(r) if r else None
    a, b = [r for r in rows if not r[0]], [r for r in rows if r[0]]
    enough = len(a) >= 20 and len(b) >= 8
    learning = None
    if enough:
        p = (share(a) * len(a) + share(b) * len(b)) / (len(a) + len(b))
        sd = math.sqrt(p * (1 - p) * (1 / len(a) + 1 / len(b)))
        learning = sd > 0 and (share(a) - share(b)) / sd > 1.28
    return {"chosen": share(a), "far": share(b), "enough": enough, "learning": learning}
