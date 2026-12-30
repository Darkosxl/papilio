from papilio import db as store, history, model, night
from test_api import api, ev, send  # noqa: F401
from test_history import seen, tell
from test_night import many
import json


def spares(api, n=2):
    day = api.db.execute("select max(date) from morning").fetchone()[0]
    for i in range(n):
        api.db.execute("insert into piece(id,kind,source,title,url,wing,found,text,body,rev,subject,words) select ?,kind,source,?,url,wing,found,text,body,rev,subject,words from piece where id='piece-0'",
                       (f"spare-{i}", f"Spare {i}"))
        api.db.execute("insert into spare values(?,?,?,0)", (day, i, f"spare-{i}"))
    api.db.commit()


def look(api):
    m = api.get("/v1/morning").json()
    return [i["id"] for i in m["items"]], [i["id"] for i in m["spares"]]


def swap(n, out, into, minute=0):
    return ev(n, "swap", into, f"2026-12-20T05:{minute:02}:00Z", piece=out)


def test_swap_chain_undo_and_closed_row(api):
    spares(api)
    assert look(api) == (["piece-0", "piece-1", "piece-2"], ["spare-0", "spare-1"])
    assert api.get("/v1/pieces/spare-0").status_code == 200
    send(api, swap(1, "piece-1", "spare-0", 1))
    assert look(api) == (["piece-0", "spare-0", "piece-2"], ["spare-1"])
    send(api, swap(2, "spare-0", "spare-1", 2), swap(3, "piece-2", "", 3))
    assert look(api) == (["piece-0", "spare-1"], [])
    send(api, swap(4, "piece-2", None, 4), swap(5, "spare-0", None, 5), swap(1, "piece-1", "spare-0", 1))
    assert look(api) == (["piece-0", "spare-0", "piece-2"], ["spare-1"])


def test_what_may_not_be_swapped(api):
    spares(api)
    r = send(api, swap(1, "nope", "spare-0"), swap(2, "piece-0", "piece-1"), swap(3, "piece-0", 7), swap(4, "piece-0", "spare-0"), swap(5, "piece-1", "spare-0"), swap(6, "spare-1", ""))
    assert [x["code"] for x in r["rejected"]] == ["unknown_piece", "bad_value", "bad_value", "bad_value", "unknown_piece"]


def test_a_replacement_is_a_piece_like_any_other(api):
    spares(api)
    r = send(api, swap(1, "piece-1", "spare-0", 1), ev(2, "vote", "love", piece="spare-0"))
    assert not r["rejected"] and tell(api, seen=[seen("spare-0")])["accepted"]
    assert api.get("/v1/garden").json()["flowers"][0]["id"] == "spare-0"


def test_history_and_ranking_know_the_swap(api):
    import numpy as np
    spares(api)
    e = np.ones(384, "float32").tobytes()
    api.db.execute("update piece set emb=?", (e,))
    api.db.commit()
    tell(api, seen=[seen("piece-0"), seen("piece-1")])
    send(api, swap(1, "piece-1", "spare-0", 1), swap(2, "piece-2", "", 2), ev(3, "vote", "no", piece="piece-2"))
    weights = sorted(w for _, _, w in night.training(api.db)["history"])
    assert weights == [model.SWAPPED[1]]          # piece-0 only seen and still in its seven days, piece-1 swept; piece-2 has a vote, that counts
    assert model.UNOPENED[1] < model.SWAPPED[1] < 1
    rows = {r["piece"]: r for r in json.loads(json.dumps(list(history.rows(api.db))))}
    assert rows["piece-1"]["swapped_utc"] and rows["piece-0"]["swapped_utc"] is None and rows["piece-2"]["what"] == "unopened"


def test_unused_spares_come_again_used_ones_do_not(api):
    spares(api)
    send(api, swap(1, "piece-1", "spare-0", 1))
    api.db.execute("update spare set date='2026-12-01'")
    api.db.execute("update shown set date='2026-12-01'")
    api.db.commit()
    night.prune(api.db)
    text = {r["id"]: r["text"] for r in api.db.execute("select id, text from piece")}
    assert text["spare-1"] == "none" and text["spare-0"] != "none"
    assert api.get("/v1/pieces/spare-1").status_code == 410
    assert api.db.execute("select count(*) from shown where piece='spare-1'").fetchone()[0] == 0


def test_spares_do_not_stand_in_rows_of_one_subject():
    passed = many(20, 0, 0)
    for i, p in enumerate(passed):
        p["subject"] = "ai" if i < 14 else "bees"
    out = night.spare(passed[:12], passed, passed[:2])
    s = [p["subject"] for p in out]
    assert len(out) == 18 and all(len(set(s[i:i + 3])) > 1 for i in range(14))


def test_a_morning_without_spares_does_not_say_all_used(api):
    assert "spares" not in api.get("/v1/morning").json()
    spares(api, 1)
    items, left = look(api)
    send(api, swap(1, items[0], left[0]))
    assert api.get("/v1/morning").json()["spares"] == []
