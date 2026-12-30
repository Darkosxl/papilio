import datetime as dt, json
import pytest
from papilio import db as store, paths


@pytest.fixture
def api(tmp_path, monkeypatch):
    for k, v in dict(HOME=tmp_path, DB=tmp_path / "p.db", MEDIA=tmp_path / "media", PDF=tmp_path / "pdf", MODELS=tmp_path / "m", NIGHTS=tmp_path / "n").items():
        monkeypatch.setattr(paths, k, v)
    from starlette.testclient import TestClient
    from papilio import api as mod
    mod._tries.clear()
    db = store.connect()
    day = dt.datetime.now(paths.TZ).date().isoformat()
    for i in range(3):
        db.execute("insert into piece(id,kind,source,title,url,wing,found,text,body,rev,subject,words) values(?,?,?,?,?,?,?,?,?,?,?,?)",
                   (f"piece-{i}", "blog", "S", f"T{i}", "https://example.org", '{"u":[0],"kind":"blog","size":1}', day, "full",
                    store.pack([{"b": "p", "t": [{"t": "hi"}]}]), "r", "cities" if i < 2 else "bees", 460))
        db.execute("insert into shown values(?,?,?,0)", (day, i, f"piece-{i}"))
    db.execute("insert into morning values(?,?,'claude')", (day, day))
    db.commit()
    c = TestClient(mod.app)
    link = mod.new_code(db)
    c.code = link.split("#")[1]
    c.headers["authorization"] = "Bearer " + c.post("/v1/pair", json={"code": c.code}).json()["token"]
    c.db = db
    return c


def ev(n, type_, value, at="2026-12-20T05:00:00Z", **k):
    return {"id": f"event-{n:04}", "type": type_, "value": value, "at": at, **k}


def send(api, *e):
    r = api.post("/v1/events", json={"events": list(e)})
    assert r.status_code == 200, r.text
    return r.json()


def test_every_door_needs_the_key(api):
    for path in ("/v1/morning", "/v1/garden", "/v1/pieces/piece-0", "/v1/pieces/piece-0/pdf", "/v1/media/" + "a" * 24 + ".webp"):
        for head in ({"authorization": ""}, {"authorization": "Bearer nonsense"}, {"authorization": "Bearer "}):
            assert api.get(path, headers=head).status_code == 401
    assert api.post("/v1/events", json={"events": []}, headers={"authorization": ""}).status_code == 401
    assert api.get("/v1/health", headers={"authorization": ""}).json() == {"ok": True, "v": 1}


def test_a_code_works_once_and_not_for_ever(api):
    assert api.post("/v1/pair", json={"code": api.code}).status_code == 403
    from papilio import api as mod
    code = mod.new_code(api.db).split("#")[1]
    api.db.execute("update code set ends='2020-01-01T00:00:00Z' where used is null")
    api.db.commit()
    assert api.post("/v1/pair", json={"code": code}).status_code == 403
    assert [api.post("/v1/pair", json={"code": "x"}).status_code for _ in range(20)][-1] == 429


def test_secrets_are_stored_only_as_hashes(api):
    token = api.headers["authorization"].split()[1]
    dump = "\n".join(api.db.iterdump())
    assert token not in dump and api.code not in dump


def test_vote_undo_and_order(api):
    get = lambda: api.get("/v1/morning").json()["items"][0]["vote"]
    send(api, ev(1, "vote", "love", piece="piece-0"))
    assert get() == "love"
    send(api, ev(2, "vote", "no", "2026-12-19T05:00:00Z", piece="piece-0"))      # tapped earlier, arrived later
    assert get() == "love"
    send(api, ev(3, "vote", None, "2026-12-21T05:00:00Z", piece="piece-0"))
    assert get() is None
    send(api, ev(1, "vote", "love", "2026-12-22T05:00:00Z", piece="piece-0"))    # the same event again
    assert get() is None


def test_a_fast_clock_does_not_win_for_ever(api):
    send(api, ev(1, "vote", "love", "2036-01-01T00:00:00Z", piece="piece-0"))
    assert api.db.execute("select at from event").fetchone()[0] < "2030"


def test_bad_events_are_named_not_swallowed(api):
    r = send(api, ev(1, "vote", "adore", piece="piece-0"), ev(2, "vote", "love", piece="nope"), ev(3, "read", "yes", piece="piece-0"),
             ev(4, "vote", ["love"], piece="piece-0"), ev(5, "vote", "love", "yesterday", piece="piece-0"), ev(6, "read", True, piece="piece-0"),
             ev(7, "subject", "less", subject="nope"), ev(8, "dance", True, piece="piece-0"))
    assert r["accepted"] == ["event-0006"]
    assert [x["code"] for x in r["rejected"]] == ["bad_value", "unknown_piece", "bad_value", "bad_value", "bad_at", "unknown_subject", "bad_type"]
    for body in (b"[]", b"{", b'{"events": 3}', b'{"events": [3]}'):
        assert api.post("/v1/events", content=body).status_code == 400


def test_garden_grows_and_can_be_corrected(api):
    assert api.get("/v1/garden").json() == {"flowers": [], "learned": [], "check": None}
    send(api, *[ev(i, "vote", "love", f"2026-12-2{i}T05:00:00Z", piece=f"piece-{i}") for i in range(3)], ev(9, "subject", "less", subject="bees"))
    g = api.get("/v1/garden").json()
    assert [f["id"] for f in g["flowers"]] == ["piece-2", "piece-1", "piece-0"]
    assert g["learned"] == [{"subject": "cities", "count": 2, "less": False}, {"subject": "bees", "count": 1, "less": True}]
    send(api, ev(10, "subject", None, "2026-12-21T06:00:00Z", subject="bees"))
    assert not api.get("/v1/garden").json()["learned"][1]["less"]


def test_etag_changes_with_a_vote(api):
    tag = api.get("/v1/morning").headers["etag"]
    assert api.get("/v1/morning", headers={"if-none-match": tag}).status_code == 304
    send(api, ev(1, "read", True, piece="piece-1"))
    assert api.get("/v1/morning", headers={"if-none-match": tag}).status_code == 200


def test_piece_gone_and_unknown(api):
    p = api.get("/v1/pieces/piece-0").json()
    assert p["body"] == [{"b": "p", "t": [{"t": "hi"}]}] and p["minutes"] == 2
    api.db.execute("update piece set text='gone', body=null where id='piece-0'")
    api.db.commit()
    r = api.get("/v1/pieces/piece-0")
    assert r.status_code == 410 and r.json()["error"]["piece"]["title"] == "T0"
    assert api.get("/v1/pieces/none").status_code == 404
    for name in ("..%2Fp.db", "p.db", "a" * 24 + ".html"):
        assert api.get("/v1/media/" + name).status_code == 404


def test_a_day_without_a_morning(api):
    api.db.execute("update morning set date='2026-12-01'")
    api.db.execute("update shown set date='2026-12-01'")
    api.db.commit()
    m = api.get("/v1/morning").json()
    assert m["date"] == "2026-12-01" and m["ready"] is False and len(m["items"]) == 3 and m["ready_at"].endswith("07:00:00+03:00")
    assert api.get("/v1/morning?date=2026-12-02").status_code == 404


def test_many_at_once_while_others_open_and_close(api):
    """27 Dec 2026: a 500, because -shm vanished between being listed and being chmodded."""
    from concurrent.futures import ThreadPoolExecutor
    from papilio import db as fresh

    def one(i):
        if i % 3 == 0:
            fresh._ready.clear()        # as a new process, the night or a command, does
            fresh.connect().close()
        return api.get(("/v1/garden", "/v1/morning")[i % 2]).status_code
    with ThreadPoolExecutor(8) as pool:
        assert set(pool.map(one, range(240))) == {200}


def test_a_file_that_vanishes_is_no_error(tmp_path, monkeypatch):
    from pathlib import Path
    for k in ("HOME", "MEDIA", "PDF", "MODELS", "NIGHTS"):
        monkeypatch.setattr(paths, k, tmp_path / k)
    monkeypatch.setattr(Path, "glob", lambda self, pattern: [self / "papilio.db-shm"])
    paths.ready()
