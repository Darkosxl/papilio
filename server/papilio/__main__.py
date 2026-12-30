"""papilio night [--no-claude] [--again] | refresh [date [piece]] | lines [date] | judge | serve | pair | source [add|on|off <feed> [name] | back <name>] | log | history --jsonl | backup"""
import sys
from . import db as store, paths


def main():
    what, rest = (sys.argv[1] if len(sys.argv) > 1 else ""), sys.argv[2:]
    if what == "night":
        from . import night
        date = next((a for a in rest if a[:2] == "20"), None)
        with paths.working():
            night.run(date, use_claude="--no-claude" not in rest, again="--again" in rest)
    elif what == "refresh":
        from . import night
        night.refresh(*rest[:2])
    elif what == "judge":
        from . import night
        night.judge()
    elif what == "lines":
        from . import night
        night.relines(*rest[:1])
    elif what == "serve":
        from . import api
        api.serve()
    elif what == "pair":
        from . import api
        print(api.new_code(store.connect()))
    elif what == "source":
        db = store.connect()
        if len(rest) > 1:
            if rest[0] == "back":       # undoes a drop or a rotation; the counting begins anew
                from . import weed
                weed.note(db, " ".join(rest[1:]), "back", "by hand")
            elif rest[0] == "add":
                from .night import now
                db.execute("insert or replace into source values(?,?,'blog','on',null,?)", (rest[1], " ".join(rest[2:]) or rest[1], now()))
            else:
                db.execute("update source set state=? where url=?", ("on" if rest[0] == "on" else "off", rest[1]))
            db.commit()
        for r in db.execute("select * from source order by state, name"):
            print(f"{r['state']:9} {r['name']:24} {r['url']}  {r['why'] or ''}")
        for r in db.execute("select * from weed order by id"):
            print(f"{r['at'][:10]}  {r['what']:9} {r['source']}: {r['why']}")
    elif what == "history":
        import json
        from . import history
        found = history.rows(store.connect())
        if "--jsonl" in rest:
            for r in found:
                print(json.dumps(r, ensure_ascii=False))
        else:       # his reading is not shown by accident: only counts
            n = [r["what"] for r in found]
            print(f"{n.count('visit')} visits, {n.count('opened')} articles opened in app 1.0, {n.count('unopened')} titles seen and not opened; --jsonl writes them out")
    elif what == "backup":
        from . import history
        print(history.backup(store.connect()))
    elif what == "log":
        for r in store.connect().execute("select date, count(*) n, sum(tokens) t, sum(note!='ok') bad from night group by date order by date desc limit 30"):
            print(f"{r['date']}  {r['n']} calls  {r['t']} tokens  {r['bad']} failed")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
