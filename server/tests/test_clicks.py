"""The order of his clicks: recorded whole, weighed lightly, and never above a vote."""
import json
import numpy as np
import pytest
from papilio import clicks, history, model, night
from test_api import api, ev, send  # noqa: F401
from test_history import DAY, seen, tell, visit


@pytest.fixture
def ten(api):      # noqa: F811
    """Ten titles p0 to p9, all on his screen at 8:00."""
    e = np.random.default_rng(3).normal(size=(10, 384)).astype("float32")
    for i in range(10):
        api.db.execute("insert into piece(id,kind,source,title,url,wing,found,text,words,emb) values(?,'blog','S',?,'u','{}','x','full',460,?)", (f"p{i}", f"P{i}", e[i].tobytes()))
        api.db.execute("insert into shown values(?,?,?,0)", (DAY, 50 + i, f"p{i}"))
    api.db.commit()
    tell(api, seen=[seen(f"p{i}", position=i, at=f"{DAY}T08:00:00+03:00") for i in range(10)])
    return api


def go(api, n, i, at, active=60, **k):
    """He opens title i at this time, and stays so many seconds."""
    tell(api, visit(1, id=f"visit-{n:04}", piece=f"p{i}", position=i, opened_at=f"{DAY}T{at}+03:00", active=active, **k))


def order(api):
    return {k[-1]: (c["order"], c["again"], c["skipped"] and [int(x[1]) for x in c["skipped"]], c["choices"]) for k, c in clicks.clicks(api.db).items()}


def test_order_place_and_what_was_passed_over(ten):
    go(ten, 1, 4, "08:01:00")
    go(ten, 2, 1, "08:05:00")
    go(ten, 3, 6, "08:09:00")
    assert order(ten) == {"1": (1, False, [0, 1, 2, 3], 10), "2": (2, False, [0], 9), "3": (3, False, [0, 2, 3, 5], 8)}


def test_opened_again_is_no_new_choice(ten):
    go(ten, 1, 4, "08:01:00")
    go(ten, 2, 2, "08:03:00")
    go(ten, 3, 4, "08:05:00")
    go(ten, 4, 0, "08:07:00")
    assert order(ten)["3"] == (1, True, None, None) and order(ten)["4"][0] == 3      # keeps its number, and the next one is the third


def test_a_new_sitting_after_half_an_hour_with_nothing_open(ten):
    go(ten, 1, 0, "08:01:00", active=2400)                  # read for forty minutes
    go(ten, 2, 1, "08:50:00")                               # nine minutes later: the same sitting
    go(ten, 3, 5, "09:30:00")                               # 39 minutes after the last: a new one
    c = clicks.clicks(ten.db)
    assert [c[f"visit-000{n}"]["order"] for n in (1, 2, 3)] == [1, 2, 1]
    assert c["visit-0001"]["sitting"] == c["visit-0002"]["sitting"] != c["visit-0003"]["sitting"]


def test_only_what_he_could_see_and_had_not_dealt_with_is_passed_over(ten):
    ten.db.execute("update seen set at_utc=? where piece in ('p2', 'p3')", (f"{DAY}T05:30:00Z",))       # further down, seen half an hour later
    ten.db.commit()
    send(ten, ev(1, "vote", "no", f"{DAY}T05:00:30Z", piece="p0"))
    go(ten, 1, 6, "08:01:00")
    assert order(ten)["1"] == (1, False, [1, 4, 5], 7)


def test_the_garden_is_no_choice_from_the_list(ten):
    tell(ten, visit(1, id="visit-0001", piece="p3", position=None, morning=None, opened_at=f"{DAY}T08:01:00+03:00", **{"from": "garden"}))
    go(ten, 2, 5, "08:02:00")
    assert order(ten) == {"2": (1, False, [0, 1, 2, 4], 9)}


def test_nothing_from_later_is_known_before(ten):
    go(ten, 1, 4, "08:01:00")
    go(ten, 2, 1, "08:05:00")
    assert len(clicks.clicks(ten.db, f"{DAY}T05:03:00Z")) == 1 and clicks.pulls(ten.db, f"{DAY}T05:00:00Z") == {}


def test_earlier_weighs_more_and_so_does_passing_over():
    first = [clicks.pull(n, 0) for n in range(1, 13)]
    assert first == sorted(first, reverse=True) and len(set(first)) == 12 and first[-1] > 0
    over = [clicks.pull(1, n) for n in range(7)]
    assert over == sorted(over) and len(set(over)) == 7 and over[6] == clicks.pull(1, 11) == pytest.approx(1.5 * over[0])


def weights(api):
    return {i: w * (1 if y else -1) for i, (y, w) in night.training(api.db)["past"].items()}


def test_graded_from_first_to_last_to_left_alone(ten):
    for n, i in enumerate((0, 1, 2, 3)):
        go(ten, n, i, f"08:0{n + 1}:00")
    ten.db.execute("insert into parted values('p9', '2026-12-28', 'unread', '2026-12-28T01:00:00Z')")
    ten.db.commit()
    w = weights(ten)
    assert w["p0"] > w["p1"] > w["p2"] > w["p3"] > 0.2 > 0 > w["p9"] and set(w) == {"p0", "p1", "p2", "p3", "p9"}


def test_the_same_choice_from_further_down_weighs_more(ten):
    go(ten, 1, 5, "08:01:00")
    deep = weights(ten)["p5"]
    ten.db.execute("update visit set position=0")
    assert deep > weights(ten)["p5"]


def test_a_bounce_is_no_win_even_as_the_first(ten):
    go(ten, 1, 6, "08:01:00", active=3)
    go(ten, 2, 7, "08:02:00", active=300)
    assert set(weights(ten)) == {"p7"} and clicks.clicks(ten.db)["visit-0002"]["order"] == 2       # the order is told as it was
    go(ten, 3, 6, "08:12:00", active=200)                   # he came back and did read it
    assert weights(ten)["p6"] > 0.2


def test_a_vote_or_a_sweep_says_it_instead(ten):
    for n, i in enumerate((5, 6, 7)):
        go(ten, n, i, f"08:0{n + 1}:00", active=300)
    send(ten, ev(1, "vote", "no", f"{DAY}T06:00:00Z", piece="p5"), ev(2, "vote", "love", f"{DAY}T06:00:00Z", piece="p6"), ev(3, "swap", "", f"{DAY}T06:00:00Z", piece="p7"))
    k = night.training(ten.db)
    assert k["votes"] == {"p5": "no", "p6": "love"} and k["past"] == {"p7": model.SWAPPED}


def test_a_click_alone_is_no_taste(ten):
    go(ten, 1, 9, "08:01:00", active=30)
    k = night.training(ten.db)
    assert k["ready"] is False and k["past"]["p9"][1] > 0.3
    assert model.score(np.ones((3, 384), "float32"), [], [], (), k["history"], k["ready"]) is None


def test_together_never_more_than_a_question():
    assert model.drawn(0.5, clicks.pull(1, 6)) == model.ASKED < 1
    assert model.drawn(0.2, clicks.pull(1, 6)) < 0.5         # glanced at and clicked first stays below read well


@pytest.mark.parametrize("votes", [2, 40])      # by closeness, and by the learned model
def test_clicks_never_overturn_votes(votes):
    rng = np.random.default_rng(5)
    base = model.atlas()[0]
    a, b = rng.normal(size=(2, 384))
    near = lambda x, n: (base + x / np.linalg.norm(x) + rng.normal(size=(n, 384)) * 0.012).astype("float32")
    n = votes // 2
    voted, values = np.vstack([near(a, n), near(b, n)]), ["like"] * n + ["no"] * n
    # he always clicks first, past six others, on what he then votes down; as strong as it can be, sixty times
    history_ = [(e, 1, model.ASKED) for e in near(b, 60)]
    s = model.score(np.vstack([near(a, 10), near(b, 10)]), voted, values, (), history_)
    assert s[:10].min() > s[10:].max()


def test_the_export_tells_it_all(ten):
    go(ten, 1, 4, "08:01:00")
    go(ten, 2, 1, "08:05:00")
    rows = {(r["what"], r["piece"]): r for r in json.loads(json.dumps(list(history.rows(ten.db))))}
    c = rows["visit", "p4"]["click"]
    assert c == {"sitting": f"{DAY}T05:01:00Z", "order": 1, "again": False, "position": 4, "skipped": ["p0", "p1", "p2", "p3"], "choices": 10}
    assert rows["unopened", "p0"]["passed_over"] == 2 and rows["unopened", "p2"]["passed_over"] == 1 and rows["unopened", "p9"]["passed_over"] == 0


def test_the_weekly_check_measures_it(ten):
    """Three ways beside each other; a piece's own reading does not foretell its own vote."""
    ten.db.execute("insert into morning values(?,?,'claude')", ("2026-12-22", "2026-12-22T01:00:00Z"))
    ten.db.commit()
    go(ten, 1, 4, "08:01:00", active=300)
    go(ten, 2, 5, "08:09:00", active=300)
    send(ten, ev(1, "vote", "love", f"{DAY}T06:00:00Z", piece="p0"), ev(2, "vote", "no", f"{DAY}T06:00:00Z", piece="p1"))
    ten.db.execute("update shown set date='2026-12-22' where piece in ('p4', 'p7')")
    ten.db.commit()
    send(ten, ev(3, "vote", "love", "2026-12-22T06:00:00Z", piece="p4"), ev(4, "vote", "no", "2026-12-22T06:00:00Z", piece="p7"))
    known = []
    score = model.score
    model.score, keep = (lambda c, v, values, less, past: (known.append(len(past)), score(c, v, values, less, past))[1]), score
    try:
        r = night.replay(ten.db, "2026-12-21")
    finally:
        model.score = keep
    assert r["pairs"] == 1 and r["enough"] is False and {"votes_only", "with_history", "without_click_order"} <= set(r)
    assert known == [0, 1, 1]           # p5 is known from before, p4 is the one to foretell
