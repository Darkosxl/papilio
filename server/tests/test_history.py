import json, sqlite3
import numpy as np
from papilio import history, night, paths
from test_api import api, ev, send  # noqa: F401

DAY = "2026-12-20"


def visit(n=1, id="visit-0001", piece="piece-0", **k):
    return {"id": id, "n": n, "piece": piece, "opened_at": f"{DAY}T08:00:00+03:00", "closed_at": None, "zone": "Europe/Istanbul", "from": "morning", "morning": DAY,
            "position": 0, "start": 0, "stop": 10, "furthest": 10, "place": 3, "active": 20, "twentieths": [10, 10] + [0] * 18, "end": False, "original": False, **k}


def seen(piece, **k):
    return {"morning": DAY, "piece": piece, "position": 1, "at": f"{DAY}T07:59:00+03:00", "zone": "Europe/Istanbul", **k}


def tell(api, *visits, seen=()):
    r = api.post("/v1/history", json={"visits": list(visits), "seen": list(seen)})
    assert r.status_code == 200, r.text
    return r.json()


def state(api):
    return {k: api.get("/v1/morning").json()["items"][0][k] for k in ("read", "progress", "place", "seconds")}


def test_needs_the_key(api):
    assert api.post("/v1/history", json={}, headers={"authorization": ""}).status_code == 401


def test_a_visit_grows_and_never_doubles(api):
    assert state(api) == {"read": False, "progress": 0, "place": None, "seconds": 0}
    late = visit(5, stop=40, furthest=60, place=20, active=300, closed_at=f"{DAY}T08:06:00+03:00")
    assert tell(api, visit(1), late, late, visit(2, active=40))["accepted"] == ["visit-0001"] * 4        # sent twice, and an old state arrives last
    assert state(api) == {"read": True, "progress": 60, "place": 20, "seconds": 300}
    assert api.db.execute("select count(*), max(n) from visit").fetchone()[:] == (1, 5)


def test_two_visits_to_one_article_stay_two(api):
    tell(api, visit(3, furthest=80, stop=80, place=30, active=100), visit(1, id="visit-0002", opened_at=f"{DAY}T21:00:00+03:00", start=80, stop=50, furthest=80, place=18, active=50, **{"from": "garden"}))
    assert state(api) == {"read": True, "progress": 80, "place": 18, "seconds": 150}
    assert api.db.execute("select count(*) from visit").fetchone()[0] == 2


def test_a_day_offline_and_another_zone(api):
    """Order is by the true moment, not by arrival or by the numbers on his clock."""
    berlin = visit(1, id="visit-0002", opened_at=f"{DAY}T07:30:00+01:00", closed_at=f"{DAY}T07:29:00+01:00", zone="Europe/Berlin", place=9)     # 09:30 in Istanbul; clock set back meanwhile
    assert len(tell(api, berlin, visit(1, place=3))["accepted"]) == 2
    assert state(api)["place"] == 9


def test_bad_records_are_named(api):
    r = tell(api, visit(piece="nope"), visit(twentieths=[1] * 19), visit(stop=101), visit(active=-1), visit(opened_at="2026-12-20T08:00:00"), visit(id="x"), visit(**{"from": "x"}),
             visit(n=True), visit(end="yes"), 7, seen=[seen("nope"), seen("piece-1", morning="2026-13-01"), seen("piece-1", at="soon")])
    assert r["accepted"] == [] and [x["code"] for x in r["rejected"]] == ["unknown_piece", "bad_value", "bad_value", "bad_value", "bad_at", "bad_id", "bad_value",
                                                                          "bad_value", "bad_value", "unknown_piece", "unknown_piece", "bad_value", "bad_at"]
    assert api.post("/v1/history", json={"visits": [visit()] * 201}).status_code == 400


def test_export_has_visits_and_only_the_unopened_titles(api):
    e = np.ones(384, "float32")
    p = [{"id": f"piece-{i}", "far": False, "source": "S", "kind": "blog", "subject": "bees", "title": "T", "date": None, "words": 460, "vec": e, "score": 0.5 - i / 10, "scored": True} for i in range(3)]
    with api.db:
        history.offer(api.db, DAY, "claude", p, p + [{"id": "other", "score": 0.9}], 4, 2)
    tell(api, visit(2, end=True), seen=[seen("piece-0"), seen("piece-1"), seen("piece-1", at=f"{DAY}T12:00:00+03:00")])
    send(api, ev(1, "vote", "like", piece="piece-0"), ev(2, "vote", "love", "2026-12-21T05:00:00Z", piece="piece-0"))
    rows = [json.loads(json.dumps(r)) for r in history.rows(api.db)]
    assert [(r["what"], r["piece"]) for r in rows] == [("visit", "piece-0"), ("unopened", "piece-1")]
    a, b = rows
    assert a["vote"] == "love" and [v["vote"] for v in a["votes"]] == ["like", "love"] and a["end"] is True and len(a["twentieths"]) == 20
    assert a["offered"]["rank"] == 2 and a["offered"]["score"] == 0.5 and a["offered"]["pool"] == 4 and a["offered"]["votes"] == 4
    assert b["at"] == f"{DAY}T07:59:00+03:00" and b["embedding"]["float32"]


def test_history_outlives_the_full_text(api):
    tell(api, visit(2), seen=[seen("piece-1")])
    api.db.execute("update shown set date='2026-01-01'")
    api.db.commit()
    night.prune(api.db)
    assert api.db.execute("select text from piece where id='piece-0'").fetchone()[0] == "gone"
    assert len(list(history.rows(api.db))) == 2


def test_backup_is_whole_private_and_thirty_days(api):
    tell(api, visit(2), seen=[seen("piece-1")])
    folder = paths.HOME / "backup"
    folder.mkdir()
    (folder / "2020-01-01.db").write_text("old")
    f = history.backup(api.db)
    assert history.backup(api.db) == f and [x.name for x in folder.iterdir()] == [f.name] and f.stat().st_mode & 0o77 == 0
    c = sqlite3.connect(f)
    assert c.execute("select count(*) from visit").fetchone()[0] == 1 and c.execute("select count(*) from piece").fetchone()[0] == 3


def test_training_knows_only_what_was_known_then(api):
    e = np.random.default_rng(0).normal(size=(3, 384)).astype("float32")
    for i in range(3):
        api.db.execute("update piece set emb=? where id=?", (e[i].tobytes(), f"piece-{i}"))
    api.db.commit()
    tell(api, visit(2, active=200, furthest=90), seen=[seen("piece-0"), seen("piece-1")])
    send(api, ev(1, "vote", "love", "2026-12-21T05:00:00Z", piece="piece-2"))
    before, now = night.training(api.db, "2026-12-20T04:58:00Z"), night.training(api.db)
    assert before["ids"] == [] and before["history"] == []
    assert now["ids"] == ["piece-2"] and sorted((y, w) for _, y, w in now["history"]) == [(1, 0.66)]      # piece-0 was read well and was his first choice; piece-1 was seen once and still has its seven days
    r = night.replay(api.db, "2026-01-01")
    assert r["enough"] is False and r["pairs"] == 0


def test_app_1_0_goes_on_working_beside_1_1(api):
    """What 1.0 sends and reads. A change here breaks the app on his phone."""
    r = send(api, ev(1, "read", True, piece="piece-0"), ev(2, "finished", True, piece="piece-0"), ev(3, "read", True, piece="piece-1"), ev(4, "vote", "love", piece="piece-0"),
             ev(5, "subject", "less", subject="cities"))
    assert len(r["accepted"]) == 5
    m = api.get("/v1/morning").json()
    assert {"date", "today", "ready", "ready_at", "note", "items"} <= set(m)
    needs = {"id", "kind", "source", "title", "authors", "date", "date_by", "url", "line", "cuts", "far", "subject", "words", "pages", "minutes", "wing", "read", "vote", "text", "rev"}
    assert all(needs <= set(i) for i in m["items"]) and [i["read"] for i in m["items"]] == [True, True, False]
    assert needs | {"abstract", "abstract_t", "pdf", "body", "images"} <= set(api.get("/v1/pieces/piece-0").json())
    g = api.get("/v1/garden").json()
    assert {"flowers", "learned", "check"} <= set(g) and needs | {"loved_at"} <= set(g["flowers"][0])
    tell(api, visit(1, id="visit-0009", piece="piece-1"), seen=[seen("piece-0"), seen("piece-2")])       # then he updates to 1.1
    assert [(x["what"], x["piece"]) for x in history.rows(api.db)] == [("visit", "piece-1"), ("opened", "piece-0"), ("unopened", "piece-2")]
    send(api, ev(6, "read", False, "2026-12-21T05:00:00Z", piece="piece-1"))
    assert api.get("/v1/morning").json()["items"][1]["read"] is True      # a visit happened, that stays true
