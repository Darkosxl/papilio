"""In which order he opened what stood before him. Every click counts by its place, not only the first.

A sitting is one time with the app: it ends when nothing was open for half an hour. In it the pieces he opens from the list are his
1st, 2nd, 3rd ... choice. It says how much a title drew him, not whether the piece was good: that is for votes and reading to say."""
import datetime as dt

GAP = 30 * 60       # seconds with nothing open: the next click begins a new sitting
BOUNCE = 10         # seconds; closed again sooner, in all visits together, the click is worth nothing
BASE = 0.16         # a first choice with nothing passed over; well read is 0.5 and a like 1
PASSED = 6          # so many titles passed over give the full half on top


def moment(s):
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00"))


def clicks(db, before="9999"):
    """visit id -> {sitting, order, again, position, skipped, choices}, for what he opened from the morning's list before a moment (UTC).
    order: 1 for the first piece of a sitting; opened again in the same sitting it keeps its number. again: he had opened it before.
    skipped: titles above it that had stood on his screen by then and that he had not opened, voted on or swept; choices: all such titles, this one too.
    skipped and choices are None when he had opened it before: then it is no choice by the title any more."""
    seen, done, out = {}, {}, {}
    for r in db.execute("select * from seen where at_utc < ?", (before,)):
        seen.setdefault(r["morning"], []).append((r["at_utc"], r["position"], r["piece"]))
    for r in db.execute("select target, min(at) at from event where at < ? and value is not null and type in ('vote', 'swap', 'read', 'finished') group by target", (before,)):
        done[r["target"]] = r["at"]
    opened, order, last, sitting = set(), {}, None, None
    for r in db.execute("select * from visit where opened_utc < ? order by opened_utc, id", (before,)):
        at = moment(r["opened_utc"])
        if last is None or (at - last).total_seconds() > GAP:
            order, sitting = {}, r["opened_utc"]
        ends = [at + dt.timedelta(seconds=min(r["active"], 6 * 3600))] + ([moment(r["closed_at"])] if r["closed_at"] else [])
        last = max([*ends, *([last] if last else [])])
        i = r["piece"]
        if r["origin"] == "morning":
            again = i in opened
            free = None if again else {(p, x) for t, p, x in seen.get(r["morning"], ()) if t <= r["opened_utc"] and x != i and x not in opened and done.get(x, "9999") > r["opened_utc"]}
            out[r["id"]] = {"sitting": sitting, "order": order.setdefault(i, len(order) + 1), "again": again, "position": r["position"],
                            "skipped": None if again else sorted(x for p, x in free if None not in (p, r["position"]) and p < r["position"]), "choices": None if again else len(free) + 1}
        opened.add(i)
    return out


def pull(order, skipped):
    """What a click weighs: 3/3, 3/4, 3/5 ... for the 1st, 2nd, 3rd choice, up to half more for titles passed over to get there."""
    return BASE * 3 / (order + 2) * (1 + 0.5 * min(skipped, PASSED) / PASSED)


def pulls(db, before="9999"):
    """piece -> weight of the click by which he first opened it."""
    of = {r["id"]: r["piece"] for r in db.execute("select id, piece from visit")}
    return {of[v]: pull(c["order"], len(c["skipped"])) for v, c in clicks(db, before).items() if not c["again"]}
