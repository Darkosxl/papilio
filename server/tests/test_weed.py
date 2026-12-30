"""Sources that are dropped or rotated, and what never counts against one."""
import json
import pytest
from papilio import bar, night, sources, weed
from papilio.fulltext import Text
from test_api import api  # noqa: F401
from test_keep import World, day, P


@pytest.fixture
def world(api, monkeypatch):      # noqa: F811
    w = World(api.db, monkeypatch)
    api.db.execute("update piece set source='Rare', kind='blog'")
    api.db.execute("update piece set source='Mag' where id < 'p20'")
    api.db.execute("insert into source values('https://mag.org/feed','Mag','blog','on',null,'x')")
    api.db.commit()
    return w


def steps(w, *what):
    return [(r["source"], r["what"]) for r in w.db.execute("select * from weed order by id") if not what or r["what"] in what]


def lay(w, n, *pieces):
    """A list by hand, with its record of what was offered."""
    w.db.execute("insert into morning values(?,?,'claude')", (day(n), day(n)))
    for i, p in enumerate(pieces):
        w.db.execute("insert or replace into shown values(?,?,?,0)", (day(n), i, p))
        w.db.execute("insert into offer(morning,piece,position,far,by,source,kind) select ?,id,?,0,'claude',source,kind from piece where id=?", (day(n), i, p))
    w.db.commit()


def test_three_rejections_and_never_a_good_one(world):
    world.event(0, "vote", "p01", "no")
    world.event(1, "vote", "p02", "no")
    world.event(1, "swap", "p03", "")
    assert weed.weed(world.db) == []                                # two and a half points
    world.event(2, "swap", "p04", "")
    assert weed.weed(world.db) == ["Mag"] and weed.out(world.db) == {"Mag"}
    assert world.db.execute("select state from source where name='Mag'").fetchone()[0] == "dropped"
    r = world.db.execute("select * from weed").fetchone()
    assert "2 'not for me' and 2 swept away" in r["why"] and json.loads(r["data"])["no"] == ["p01", "p02"]
    assert {p["source"] for p in night.candidates(world.db)[0]} == {"Rare"}
    assert weed.weed(world.db) == []                                # said once


def test_an_undone_sweep_and_a_taken_back_vote_do_not_count(world):
    for i in (1, 2, 3):
        world.event(0, "vote", f"p0{i}", "no")
    world.event(1, "vote", "p01", None)
    world.event(1, "swap", "p04", "")
    world.event(2, "swap", "p04", None)
    assert weed.weed(world.db) == []


@pytest.mark.parametrize("good", ["like", "finish"])
def test_one_he_liked_makes_it_six(world, good):
    world.event(0, "vote", "p10", "like") if good == "like" else world.read(0, "p10", 100, 1)
    for i in range(1, 6):
        world.event(i, "vote", f"p0{i}", "no")
    assert weed.weed(world.db) == []
    world.event(6, "vote", "p06", "no")
    assert weed.weed(world.db) == ["Mag"]


def test_a_later_good_one_starts_the_count_anew(world):
    for i in range(1, 6):
        world.event(i, "vote", f"p0{i}", "no") if i != 3 else world.event(3, "vote", "p10", "love")
    assert weed.weed(world.db) == []


def test_ignored_on_seven_days_with_the_app_open(world):
    lay(world, 0, "p01", "p02", "p30")
    world.see(0, "p01", "p02")
    world.open(1, 2, 3, 4, 5)
    assert weed.weed(world.db) == []                                # six days
    world.open(9)
    assert weed.weed(world.db) == ["Mag"] and steps(world) == [("Mag", "rotated")]      # p30 of Rare never was on his screen
    d = json.loads(world.db.execute("select data from weed").fetchone()[0])
    assert d["titles"] == ["p01", "p02"] and len(d["days"]) == 7


def test_what_never_counts_against_a_source(world):
    lay(world, 0, "p01", "p30", "p31")
    world.see(0, "p01")
    world.open(*range(1, 12))
    assert weed.weed(world.db) == []                                # one title only: a rare source is not judged by it
    lay(world, 12, "p02", "p30")                                    # not opened from here on: weeks pass
    assert weed.weed(world.db) == []
    assert "Rare" not in weed.out(world.db)                         # stood there for days, but was never on his screen


def test_opening_one_clears_it(world):
    lay(world, 0, "p01", "p02")
    world.see(0, "p01", "p02")
    world.open(*range(1, 5))
    world.read(5, "p01", 5)
    world.open(6, 7, 8, 9, 10, 11)
    assert weed.weed(world.db) == []
    world.open(12)
    assert weed.weed(world.db) == ["Mag"]


def test_a_replacement_from_the_spares_counts_from_its_day(world):
    lay(world, 0, "p01", "p30")
    world.db.execute("insert into offer(morning,piece,position,far,by,source,kind,spare) values(?,'p02',0,0,'claude','Mag','blog',1)", (day(0),))
    world.see(0, "p01")
    world.event(5, "swap", "p30", "p02")
    world.see(5, "p02")
    assert sorted(len(v) for v in weed.standing(world.db)["Mag"].values()) == [1, 2]


def test_a_dropped_source_leaves_the_list_and_can_come_back(world, monkeypatch, capsys):
    first = world.night(0)
    mag = [i for i in first if i < "p20"]
    assert mag
    for i in range(20, 40):
        world.db.execute("update piece set source='Mag' where id=?", (f"p{i}",))
    for i in [x for x in (f"p{n}" for n in range(20, 40)) if x not in first][:3]:
        world.event(0, "vote", i, "no")
    world.read(0, mag[0])
    after = world.night(1)
    assert mag[0] in after and not set(mag[1:]) & set(after)        # the one he is reading may stay
    assert not {r[0] for r in world.db.execute("select source from piece where id in (select piece from spare where date=?)", (day(1),))} & {"Mag"}
    from papilio import __main__
    monkeypatch.setattr("sys.argv", ["papilio", "source", "back", "Mag"])
    __main__.main()
    assert weed.out(world.db) == set() and world.db.execute("select state from source where name='Mag'").fetchone()[0] == "on"
    assert weed.weed(world.db) == [] and "Mag" in capsys.readouterr().out        # what was before the undo is forgiven


def rotated(w, name="Mag"):
    weed.note(w.db, name, "rotated", "test")


def new(w, monkeypatch, good, all_=8):
    """A proposed source with so many pieces, of which some pass."""
    w.db.execute("insert into source values('https://new.org/feed','New','blog','proposed','why','2026-01-01')")
    w.db.commit()
    monkeypatch.setattr(sources, "feed", lambda url, name, kind: [{"id": f"new-{i}", "kind": "blog", "source": name, "title": f"N{i}", "authors": [name], "date": day(1), "url": f"https://new.org/{i}",
                                                                   "abstract": None, "categories": [], "pages": None} for i in range(all_)])
    monkeypatch.setattr(bar, "by_text", lambda db, items, night_, attempt: {p["id"]: [p["id"], "d", "text", int(i < good), "s", "l", 7] for i, p in enumerate(items)})
    weed.replace(w.db, None, night.attempt, night.add)
    return w.db.execute("select state from source where name='New'").fetchone()[0]


def test_a_rotated_source_is_replaced_by_one_that_passes(world, monkeypatch):
    rotated(world)
    assert weed.wanted(world.db) == 1
    assert new(world, monkeypatch, good=4) == "on" and weed.wanted(world.db) == 0
    assert steps(world) == [("Mag", "rotated"), ("New", "replaced")]
    assert world.db.execute("select count(*) from piece where source='New'").fetchone()[0] == 8


@pytest.mark.parametrize("good,all_", [(3, 8), (2, 5), (4, 4)])
def test_a_weak_one_is_not_taken(world, monkeypatch, good, all_):
    rotated(world)
    assert new(world, monkeypatch, good, all_) == "failed" and weed.wanted(world.db) == 1
    assert world.db.execute("select count(*) from piece where source='New'").fetchone()[0] == 0


def test_none_is_tried_without_need(world, monkeypatch):
    weed.note(world.db, "Mag", "dropped", "test")
    assert new(world, monkeypatch, good=8) == "proposed"


def test_papers_are_no_source(world):
    world.db.execute("update piece set kind='arxiv', source='arXiv'")
    for i in range(10, 20):
        world.event(0, "vote", f"p{i}", "no")
    assert weed.weed(world.db) == []
