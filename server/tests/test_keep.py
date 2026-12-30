"""The list from day to day, by whole nights with a stand-in for Claude. day(n): n days after the first list."""
import datetime as dt, re
import numpy as np
import pytest
from papilio import bar, claude, db as store, fulltext, keep, model, night, paths
from papilio.fulltext import Text
from test_api import api, ev, send  # noqa: F401

START = dt.datetime.now(paths.TZ).date() - dt.timedelta(days=20)
day = lambda n: (START + dt.timedelta(days=n)).isoformat()
P = [{"b": "p", "t": [{"t": "A plain sentence that is long enough to stand under a title."}]}]


class World:
    """An empty server with 60 pieces that clear the bar, and a Claude who counts how often it is asked."""
    def __init__(self, db, monkeypatch):
        self.db, self.calls, self.away, self.n = db, [], False, 0
        for t in ("shown", "morning", "piece"):
            db.execute(f"delete from {t}")
        rng = np.random.default_rng(1)
        for i in range(60):
            self.piece(f"p{i:02}", rng.normal(size=384), source=f"s{i % 20}", kind="blog" if i % 2 else "arxiv")
        db.commit()
        world = self

        class Night:
            def __init__(self, log):
                self.used = 0

            def ask(self, step, prompt, *a, **k):
                world.calls.append(step)
                if world.away:
                    raise claude.Failed("away")
                if step == "choose":
                    world.asked = prompt
                    return {"pieces": [{"number": int(n), "whole": True, "ai": False, "why": "w", "subject": f"s{n}"} for n in re.findall(r"^--- (\d+) \|", prompt, re.M)]}
                if step == "texts":
                    return {"pieces": [{"number": int(n), "whole": True, "line": "x", "sort": bar.GOOD[3], "passes": True, "strength": 7} for n in re.findall(r"^--- (\d+) \|", prompt, re.M)]}
                return {"lines": [], "thin": [], "numbers": [], "seen": 0, "pieces": [], "blogs": []}
        monkeypatch.setattr(claude, "Night", Night)
        monkeypatch.setattr(night, "gather", lambda db: None)
        monkeypatch.setattr(night, "embed_new", lambda db: {})
        monkeypatch.setattr(fulltext, "load", lambda p, raw=None, pictures=False: (Text("full", P, "word " * 500), b""))

    def piece(self, id, vec, source="s", kind="blog", ok=1):
        self.db.execute("insert into piece(id,kind,source,title,url,found,date,abstract,categories,emb,words) values(?,?,?,?,?,?,?,'An abstract.','[\"math.CO\"]',?,500)", (id, kind, source, f"Title {id}", f"https://x.org/abs/{id}", day(0), day(20), (vec / np.linalg.norm(vec)).astype("float32").tobytes()))
        if ok is not None:
            self.db.execute("insert into verdict values(?,?,'text',?,?,'l',7)", (id, day(0), ok, bar.GOOD[3]))

    def night(self, n):
        self.calls.clear()
        night.run(day(n))
        return self.list()

    def list(self):
        return store.standing(self.db, self.date())[0]

    def spares(self):
        return store.standing(self.db, self.date())[1]

    def date(self):
        return self.db.execute("select max(date) from morning").fetchone()[0]

    def open(self, *days):
        self.db.executemany("insert or ignore into opened values(?,?)", [(day(n), day(n)) for n in days])
        self.db.commit()

    def event(self, n, type_, piece, value):
        self.n += 1
        self.db.execute("insert into event values(?,?,?,?,?,?)", (f"e{self.n:08}", f"{day(n)}T09:{self.n % 60:02}:00Z", day(n), type_, piece, value))
        self.open(n)

    def read(self, n, piece, furthest=40, end=0):
        self.n += 1
        self.db.execute("insert into visit values(?,1,?,'r',?,null,null,'morning',?,0,0,?,?,1,60,'[]',?,0,?,?,null)",
                        (f"v{self.n:08}", piece, f"{day(n)}T12:00:00+03:00", day(n), furthest, furthest, end, f"{day(n)}T09:00:00Z", day(n)))
        self.open(n)

    def see(self, n, *pieces):
        self.db.executemany("insert or ignore into seen values(?,?,0,?,null,?,?,null)", [(self.date(), p, day(n), f"{day(n)}T09:00:00Z", day(n)) for p in pieces])
        self.open(n)

    def why(self):
        return dict(self.db.execute("select piece, why from parted").fetchall())


@pytest.fixture
def world(api, monkeypatch):      # noqa: F811
    return World(api.db, monkeypatch)


def test_nothing_touched_nothing_asked(world):
    first, spares = world.night(0), world.spares()
    assert len(first) == 12 and len(spares) == 30 and "choose" in world.calls
    world.open(0, 1, 2)
    for n in (1, 2, 3):
        assert world.night(n) == first and world.calls == []        # not one question to Claude
        assert world.date() == day(0) and world.spares() == spares
    kept = world.db.execute("select date, tokens from night where step='kept' order by date").fetchall()
    assert [tuple(r) for r in kept] == [(day(n), 0) for n in (1, 2, 3)]
    bodies = [r[0] for r in world.db.execute("select body from piece where id in (select piece from spare)")]
    assert all(bodies)              # spares of a list that stands keep their texts


def test_only_the_free_places_are_filled(world):
    first, spares = world.night(0), world.spares()
    world.read(0, first[1], furthest=40)                    # half read: stays
    world.read(0, first[2], furthest=100, end=1)            # finished
    world.event(0, "vote", first[5], "love")
    world.event(0, "vote", first[6], "no")
    world.event(0, "swap", first[8], "")                    # swept, no spare took the place
    after = world.night(1)
    for i, p in enumerate(first):       # what stays stays where it was
        assert (after[i] == p) == (i not in (2, 5, 6, 8))
    assert len(after) == 12 and world.date() == day(1) and not {first[i] for i in (2, 5, 6, 8)} & set(after)
    assert world.why() == {first[2]: "finished", first[5]: "voted", first[6]: "voted", first[8]: "swept"}
    assert world.calls.count("choose") == 1 and "texts" not in world.calls and "only 4 places are free" in world.asked and f"Title {first[1]}" in world.asked
    assert len(world.spares()) == 30 and not set(world.spares()) & set(after)
    assert {r["piece"] for r in world.db.execute("select piece from offer where morning=? and spare=0", (day(1),))} == set(after)


def test_what_is_ready_is_not_made_again(world, monkeypatch):
    first, spares, made = world.night(0), world.spares(), []
    finish = night.finish
    monkeypatch.setattr(night, "finish", lambda db, p: (made.append(p["id"]), finish(db, p)))
    world.event(0, "vote", first[0], "like")
    world.night(1)
    assert len(made) <= 1 and not set(made) & set(first + spares)


def test_a_replacement_from_the_spares_costs_nothing(world):
    first, spares = world.night(0), world.spares()
    world.event(0, "swap", first[3], spares[0])
    world.db.execute("insert into shown select date, 100, piece, far from spare where piece=?", (spares[0],))
    world.db.commit()
    after = world.night(1)
    assert world.calls == [] and after[3] == spares[0] and world.date() == day(0)
    for k in range(1, 22):       # but when few are left they are topped up, and what he brought in stays
        world.event(1, "swap", spares[k - 1], spares[k])
        world.db.execute("insert into shown select date, ?, piece, far from spare where piece=?", (100 + k, spares[k]))
    world.db.commit()
    after = world.night(2)
    assert after[3] == spares[21] and world.date() == day(2) and len(world.spares()) > 8 and "choose" not in world.calls


def test_unread_goes_after_seven_days_with_the_app_open(world):
    first = world.night(0)
    world.event(0, "vote", first[0], "like")
    second = world.night(1)                 # eleven are from day 0, one from day 1
    new = second[0]
    world.open(1, 2, 3, 5)
    world.read(9, second[3])                # with day 0 six days with the app open; he does read, so the week's new list is not due
    assert world.night(10) == second and world.calls == []
    world.open(10)                          # the seventh
    third = world.night(11)
    assert set(third) & set(second) == {new, second[3]} and set(second) - {new, second[3]} <= {k for k, v in world.why().items() if v == "unread"}
    assert len(third) == 12


def test_days_without_the_app_never_count(world):
    first = world.night(0)
    world.read(0, first[0])
    for n in (1, 3, 6):
        assert world.night(n) == first and world.calls == []
    assert world.why() == {}


def test_half_read_goes_seven_open_days_after_he_last_read_it(world):
    first = world.night(0)
    world.read(2, first[4])
    world.read(4, first[4], furthest=45)
    for n in range(0, 4):
        world.event(n, "vote", first[n], "like")
        world.night(n + 1)
    world.open(4, 5, 6, 7, 8, 9, 10)
    assert first[4] in world.night(11) and world.why().get(first[5]) == "unread"       # six days since, its neighbours are long gone
    world.open(11)
    assert first[4] not in world.night(12) and world.why()[first[4]] == "half"


def test_a_week_with_nothing_opened_makes_a_new_list_and_blames_nobody(world):
    first = world.night(0)
    for n in range(1, 7):
        world.night(n)
        assert world.calls == []
    after = world.night(7)
    assert "choose" in world.calls and len(after) == 12 and world.date() == day(7) and not set(after) & set(first) - set(first)
    assert set(world.why().values()) == {"weekly"}
    assert night.training(world.db)["history"] == []                                    # not one of them counts against his taste
    from papilio import weed
    assert world.db.execute("select count(*) from weed").fetchone()[0] == 0 and not weed.out(world.db)
    pool = {p["id"] for p in night.candidates(world.db)[0]}
    assert set(first) - set(after) <= pool                                              # and they may come again
    assert world.night(8) == after and world.calls == []
    world.night(14)
    assert "choose" in world.calls


def test_a_weekly_refresh_leaves_half_read_pieces(world):
    first = world.night(0)
    world.read(0, first[2])
    assert first[2] == world.night(7)[2] and "choose" in world.calls and first[2] not in world.why()


def test_reading_a_week_ago_and_today_differ(world):
    first = world.night(0)
    world.read(3, first[2])
    assert world.night(7) == first and world.calls == []        # he read in it four days ago: that is no idle week


def test_the_untouched_count_a_little_only_when_their_time_is_up(world):
    first = world.night(0)
    world.see(0, *first)
    assert night.training(world.db)["history"] == []
    world.open(1, 2, 3, 4, 5, 6)
    world.night(7)
    assert [x[1:] for x in night.training(world.db)["history"]] == [model.UNOPENED] * 12


def test_claude_away_takes_the_spares_and_tries_again_when_short(world):
    first, spares = world.night(0), world.spares()
    world.event(0, "vote", first[0], "like")
    world.away = True
    after = world.night(1)
    assert after[1:] == first[1:] and after[0] == spares[0]
    world.db.execute("delete from shown where date=? and pos=5", (day(1),))
    world.db.commit()
    world.away = False
    assert len(world.night(2)) == 12


def test_half_read_ones_from_before_the_rule_come_back_first(world):
    first = world.night(0)
    world.read(0, first[7], furthest=40)
    world.read(0, first[8], furthest=3)         # only looked in
    world.db.execute("update shown set date='2026-01-01' where piece in (?,?)", (first[7], first[8]))      # lost to a new list, as it was until 28 Dec
    world.event(0, "vote", first[0], "like")
    after = world.night(1)
    assert after[0] == first[7] and first[8] not in after and len(after) == 12


def test_the_morning_call(world, api):      # noqa: F811
    """What app 1.2 gets on a day on which the list stands."""
    now = dt.datetime.now(paths.TZ).date()
    n = (now - START).days
    first = world.night(n - 2)
    world.night(n)
    m = api.get("/v1/morning").json()
    assert (m["date"], m["today"], m["ready"], m["note"]) == (day(n - 2), day(n), True, None)
    assert [i["id"] for i in m["items"]] == first and len(m["spares"]) == 30
    assert day(n) in keep.opens(world.db)                       # that call says he has the app open
    world.event(n, "vote", first[0], "like")
    world.night(n + 1)
    assert [i for i in store.standing(world.db, day(n + 1))[0]][1:] == first[1:]


def test_a_swap_told_after_the_night(world, api):      # noqa: F811
    first, spares = world.night(0), world.spares()
    world.event(0, "vote", first[0], "like")
    after = world.night(1)
    into = after[0] if after[0] in spares else next(s for s in spares if s not in world.spares())
    r = send(api, ev(9001, "swap", into, at=f"{day(0)}T10:00:00Z", piece=first[4]),              # the phone was away: its spare stands in the list by now
             ev(9002, "swap", spares[-1], at=f"{day(0)}T10:01:00Z", piece=first[0]))             # this one has left the list already
    assert r["rejected"] == []
    now_ = world.list()
    assert first[4] not in now_ and len(now_) == len(set(now_)) == 11
    assert not send(api, ev(9003, "swap", world.spares()[0], at=f"{day(1)}T10:00:00Z", piece=now_[0]))["rejected"]


def test_a_vote_on_a_piece_that_left_still_counts(world, api):      # noqa: F811
    first = world.night(0)
    world.night(7)
    assert send(api, ev(9001, "vote", "love", piece=first[0]))["rejected"] == []


def test_how_many_are_new(world, api):      # noqa: F811
    n = (dt.datetime.now(paths.TZ).date() - START).days
    first = world.night(n - 1)
    assert api.get("/v1/morning").json()["came"] == 12
    for i in (0, 4, 7):
        world.event(n - 1, "vote", first[i], "like")
    world.night(n)
    m = api.get("/v1/morning").json()
    far = {r[0] for r in world.db.execute("select piece from shown where date=? and far=1", (day(n),))}
    assert m["came_far"] == len(far - set(first)) <= 3
    world.db.execute("update shown set far=1 where date=?", (day(n),))
    world.db.commit()
    assert api.get("/v1/morning").json()["came_far"] == 3        # not the nine that stayed
    assert m["came"] == 3 and m["date"] == day(n) and len(m["items"]) == 12
    send(api, ev(9001, "swap", m["spares"][0]["id"], piece=first[1]))
    assert api.get("/v1/morning").json()["came"] == 3


def test_the_head_line_does_not_move_while_he_reads(world, api):      # noqa: F811
    n = (dt.datetime.now(paths.TZ).date() - START).days
    world.night(n)
    m = api.get("/v1/morning").json()
    items, spares = [i["id"] for i in m["items"]], [i["id"] for i in m["spares"]]
    for i, e in enumerate((("swap", items[0], spares[0]), ("swap", items[1], ""), ("vote", items[2], "no"), ("swap", items[0], None))):
        send(api, ev(9100 + i, e[0], e[2], at=f"{day(n)}T00:0{i}:00Z", piece=e[1]))
        now_ = api.get("/v1/morning").json()
        assert (now_["came"], now_["came_far"], now_["date"]) == (m["came"], m["came_far"], m["date"]) and "new" not in now_
