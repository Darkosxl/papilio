"""What stays in his list and what goes. No whole new list every night: only what he is done with is replaced.

A piece leaves when he finished it, voted on it or swept it away, or after seven days on which he had the app open and did not
touch it (half read: seven such days since he last read in it). Days without the app count against nothing. If nothing leaves, the
list stands as it is, under its old date: the phone ties its swaps and Undo to the date, so one date is always one list."""
import datetime as dt
from . import db as store, history, paths

DAYS = 7            # days with the app open before an untouched or half read piece goes
WEEK = 7            # days, open or not, after which a list nobody reads is made anew
FEW = 10            # fewer spares than this are topped up, if he swept any

SCHEMA = """
create table if not exists opened(day text primary key, first text not null);    -- days (Istanbul) on which the app asked for the morning
create table if not exists stand(piece primary key, since text not null);        -- since which day a carried piece stands in the list
create table if not exists parted(                                                -- why a piece left the list. weekly: nobody's fault, may come again
  piece text not null, morning text not null, why text not null, at text not null, primary key(piece, morning));
"""


def day(utc):
    return dt.datetime.fromisoformat(utc.replace("Z", "+00:00")).astimezone(paths.TZ).date().isoformat()


def note_open(db):
    """The app calls for the morning only when he opens it: it has no background work."""
    at = dt.datetime.now(dt.UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
    if not db.execute("select 1 from opened where day=?", (day(at),)).fetchone():
        with db:
            db.execute("insert or ignore into opened values(?,?)", (day(at), at))


def opens(db):
    """The days he had the app open: from its calls, and from what it noted without a connection."""
    out = {r[0] for r in db.execute("select day from opened")}
    for q in ("select distinct substr(opened_utc,1,13) from visit", "select distinct substr(at_utc,1,13) from seen", "select distinct substr(at,1,13) from event"):
        out |= {day(r[0] + ":00:00Z") for r in db.execute(q)}
    return out


def touched(db):
    """piece -> the last day he read in it."""
    out = {}
    for r in db.execute("select piece, max(opened_utc) t from visit group by piece union all "
                        "select target, max(at) from event where type='finished' or type='read' and value='true' group by target"):
        out[r["piece"]] = max(out.get(r["piece"], ""), day(r["t"]))
    return out


def finished(x):
    return bool(x) and (x["end"] or x["progress"] >= 95)


class Plan:
    """mode: first | kept | refill | weekly. slots: the list in its order, None where a place is free. gone: piece -> why. back: half read
    pieces of lists from before this rule, which go first into free places."""
    def __init__(self, mode, last=None, slots=(), gone=None, spares=(), back=()):
        self.mode, self.last, self.slots, self.gone, self.spares, self.back = mode, last, list(slots), gone or {}, list(spares), list(back)

    @property
    def kept(self):
        return [i for i in self.slots if i]


def since(db, last):
    """piece -> the day it came into the list."""
    out = {r["piece"]: r["date"] for r in db.execute("select piece, date from shown where date=?", (last,))}
    out |= {r["value"]: day(r["at"]) for r in db.execute("select value, max(at) at from event where type='swap' and value!='' group by value") if r["value"] in out}
    return out | {r["piece"]: r["since"] for r in db.execute("select * from stand") if r["piece"] in out}


def plan(db, date, out=()):
    """out: names of sources that were dropped; their untouched pieces leave too."""
    m = db.execute("select * from morning where date<? order by date desc limit 1", (date,)).fetchone()
    if not m:
        return Plan("first")
    last, gone = m["date"], {}
    slots, spares = store.slots(db, last), store.standing(db, last)[1]
    votes, read, touch, days, came = store.votes(db), history.reading(db), touched(db), opens(db), since(db, last)
    source = dict(db.execute("select id, source from piece").fetchall())
    swept = {k for k, v in store.latest(db, "swap").items() if v is not None}

    def old(i, start):
        return sum(d > start if i in touch else d >= start for d in days if d <= date) >= DAYS

    def why(i):
        if i in votes:
            return "voted"
        if finished(read.get(i)):
            return "finished"
        if i not in touch and source.get(i) in out:
            return "source"
        return ("half" if i in touch else "unread") if old(i, max(touch.get(i, ""), came.get(i, last))) else None
    left = [None if not i else i if not why(i) else gone.setdefault(i, why(i)) and None for i in slots]
    for (i,) in db.execute("select piece from shown where date=?", (last,)):
        if i in swept:
            gone[i] = "swept"
    spares = [i for i in spares if source.get(i) not in out]
    short = m["by"] == "model" and len([i for i in left if i]) < 12        # Claude was away last time
    if None in left or short or "swept" in gone.values() and len(spares) < FEW:
        stay = {i for i in left if i}
        known = {r[0] for r in db.execute("select piece from parted")}
        back = [r["piece"] for r in db.execute("select s.piece from shown s join piece p on p.id=s.piece where s.date<? and p.text in ('full','pdf') order by s.date desc, s.pos", (last,))
                if r["piece"] in touch and r["piece"] not in stay | known | swept | set(votes) and not finished(read.get(r["piece"]))
                and read[r["piece"]]["progress"] >= 10 and source.get(r["piece"]) not in out and not old(r["piece"], touch[r["piece"]])]
        return Plan("refill", last, left, gone, spares, back)
    week = (dt.date.fromisoformat(date) - dt.timedelta(days=WEEK)).isoformat()
    if last <= week and not any(d > week for d in touch.values()):
        gone |= {i: "weekly" for i in left if i not in touch}
        return Plan("weekly", last, [i if i in touch else None for i in left], gone)
    return Plan("kept", last, left, gone, spares)


def fill(slots, new, most):
    """The new ones into the free places, so that what he knows stays where it was; the rest behind."""
    new, out = list(new), []
    for i in slots:
        if i is not None:
            out.append(i)
        elif new:
            out.append(new.pop(0))
    return (out + new)[:most]
