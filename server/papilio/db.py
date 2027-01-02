"""The one SQLite file. Texts are kept compressed in it, pictures beside it."""
import json, sqlite3, zlib
from . import history, paths

VERDICTS = """create table if not exists verdict(
  piece text primary key, date text not null, stage text not null,    -- abstract | text | line: where it was decided
  ok integer not null, sort text, line text, strength integer);"""

SCHEMA = """
create table if not exists piece(
  id text primary key, kind text not null, source text not null, title text not null,
  authors text not null default '[]', date text, url text not null, abstract text,
  categories text not null default '[]', words integer, pages integer,
  emb blob, wing text, found text not null,
  text text not null default 'none',      -- none | full | pdf | link | gone
  body blob, rev text, line text, subject text,
  why text);                              -- why: Claude's reason, for the log and the ranking, never sent
create index if not exists piece_found on piece(found);
create table if not exists morning(date text primary key, made text not null, by text not null);
create table if not exists shown(date text not null, pos integer not null, piece text not null unique,
  far integer not null default 0, primary key(date, pos));
create table if not exists spare(date text not null, pos integer not null, piece text not null, far integer not null default 0,
  primary key(date, pos));                 -- ready to take a swept title's place; once it does it is also in shown, from pos 100 on
create view if not exists laid as          -- every piece the app may open
  select date, pos, piece, far from shown union all
  select max(date), pos, piece, far from spare where piece not in (select piece from shown) group by piece;
create table if not exists event(id text primary key, at text not null, got text not null, type text not null,
  target text not null, value text);
create index if not exists event_target on event(type, target, at);
create table if not exists ask(id text primary key, piece text not null, at text not null, day text not null, question text not null,
  passage text, answer text, tokens integer not null, first real, whole real);
create table if not exists media(name text not null, piece text not null, primary key(name, piece));
create table if not exists token(hash text primary key, device text, made text not null, seen text);
create table if not exists code(hash text primary key, made text not null, ends text not null, used text);
create table if not exists night(id integer primary key, date text not null, started text not null,
  step text not null, tokens integer not null default 0, note text);
create table if not exists source(url text primary key, name text not null, kind text not null,
  state text not null default 'on', why text, added text not null);
create table if not exists honesty(week text primary key, data text not null);
"""


_ready = set()      # databases this process has already prepared


def connect():
    first = paths.DB not in _ready or not paths.DB.exists()
    if first:
        paths.ready()
    db = sqlite3.connect(paths.DB, timeout=20, check_same_thread=False)
    db.row_factory = sqlite3.Row
    db.execute("pragma synchronous=normal")
    if first:
        prepare(db)
        _ready.add(paths.DB)
    return db


def prepare(db):
    db.execute("pragma journal_mode=wal")
    from . import keep, learn, webauth, weed
    db.executescript(SCHEMA + history.SCHEMA + VERDICTS + keep.SCHEMA + weed.SCHEMA + learn.SCHEMA + webauth.SCHEMA)
    have = {r["name"] for r in db.execute("pragma table_info(piece)")}
    if "spare" not in {r["name"] for r in db.execute("pragma table_info(offer)")}:
        db.execute("alter table offer add column spare integer not null default 0")
    if "line" not in have:
        db.execute("alter table piece add column line text")
    if "summary" in have:       # the app shows the articles themselves, no summaries
        db.execute("alter table piece drop column summary")
        db.execute("vacuum")


def pack(blocks):
    return zlib.compress(json.dumps(blocks, ensure_ascii=False, separators=(",", ":")).encode(), 9)


def unpack(blob):
    return json.loads(zlib.decompress(blob)) if blob else []


def latest(db, type_, before="9999"):
    """target -> value of the newest event of a type (by when he tapped, not when it arrived)."""
    rows = db.execute("select target, value from event where type=? and at < ? order by at, got, rowid", (type_, before))
    return {r["target"]: r["value"] for r in rows}


def slots(db, date):
    """The places of a morning's list after his swaps: a piece, or None for a closed row."""
    first = [r["piece"] for r in db.execute("select piece from shown where date=? and pos<100 order by pos", (date,))]
    swaps, out = {k: v for k, v in latest(db, "swap").items() if v is not None}, []
    for i in first:
        been = set()
        while i in swaps and i not in been:
            been.add(i)
            i = swaps[i]
        out.append(None if not i or i in out or i in swaps else i)
    return out


def standing(db, date):
    """(the list as it stands, the spares left): ids. A closed row is left out."""
    out, swaps = [i for i in slots(db, date) if i], {k for k, v in latest(db, "swap").items() if v is not None}
    return out, [r["piece"] for r in db.execute("select piece from spare where date=? order by pos", (date,)) if r["piece"] not in out and r["piece"] not in swaps]


def votes(db, before="9999"):
    return {k: v for k, v in latest(db, "vote", before).items() if v}
