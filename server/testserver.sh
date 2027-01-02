#!/bin/sh
# A throwaway copy of the server for app tests, on this machine only: the newest morning with texts, pictures and PDFs,
# without any of the reader's keys, votes, reads or visits. The live server is only read.
#   ./testserver.sh start   fresh copy (an older one is thrown away), http://127.0.0.1:8796
#                           (questions in its ask panel are answered for real, on the Claude plan)
#                           PAPILIO_FROM=<folder>: from a rehearsal of the night instead of the live data
#                           PAPILIO_VAULT, PAPILIO_LEARN_URL: a key and another address for lessons (README, Learn)
#   ./testserver.sh pair    a one-time sign-in link for it
#   ./testserver.sh show    what the test left behind (counts); add --jsonl for all of it
#   ./testserver.sh stop    ends it and deletes the copy
set -eu
cd "$(dirname "$0")"
export PAPILIO_HOME="$HOME/.local/share/papilio-test" PAPILIO_BASE=http://127.0.0.1:8796 PAPILIO_PORT=8796
case "${1:-}" in
start)
  systemctl --user stop papilio-test 2>/dev/null || true
  rm -rf "$HOME/.local/share/papilio-test"
  .venv/bin/python - <<'P'
import datetime as dt, os, shutil, sqlite3
from pathlib import Path
live, test = Path(os.environ.get("PAPILIO_FROM") or Path.home() / ".local/share/papilio"), Path(os.environ["PAPILIO_HOME"])
test.mkdir(mode=0o700)
a, b = sqlite3.connect(f"file:{live}/papilio.db?mode=ro", uri=True), sqlite3.connect(test / "papilio.db")
a.backup(b)
for t in ("token", "code", "event", "visit", "seen", "honesty", "night", "ask", "verdict"):
    b.execute(f"delete from {t}")
for (t,) in b.execute("select name from sqlite_master where name in ('web_session', 'web_login_token', 'lesson', 'learn_message', 'learn_item', 'learn_use')").fetchall():
    b.execute(f"delete from {t}")       # nobody signed in on the web stays signed in on the copy, and no lesson comes along
last = b.execute("select max(date) from morning").fetchone()[0]
today = dt.datetime.now(dt.timezone(dt.timedelta(hours=3))).date().isoformat()
for t, c in (("morning", "date"), ("shown", "date"), ("offer", "morning"), ("spare", "date")):
    b.execute(f"delete from {t} where {c}!=?", (last,))
    b.execute(f"update {t} set {c}=?", (today,))       # so that the app finds this morning ready
b.execute("update stand set since=? where since=?", (today, last))       # what came that night came "last night"
b.execute("delete from piece where id not in (select piece from laid)")
b.commit()
b.execute("vacuum")
for d in ("media", "pdf"):
    shutil.copytree(live / d, test / d)
os.environ["PAPILIO_HOME"] = str(test)
from papilio import fulltext
num = b.execute("select id from piece where kind='arxiv' order by id limit 1").fetchone()[0].removeprefix("arxiv-")
print(b.execute("select count(*) from shown").fetchone()[0], "pieces of", last, "shown as", today, "| PDF ready:", fulltext.pdf(num).name)
P
  systemd-run --user --quiet --unit papilio-test --collect -p WorkingDirectory="$PWD" -p MemoryMax=1200M -p RuntimeMaxSec=2d \
    -E PATH="$PATH" -E PAPILIO_HOME="$PAPILIO_HOME" -E PAPILIO_BASE="$PAPILIO_BASE" -E PAPILIO_PORT=8796 ${PAPILIO_VAULT:+-E PAPILIO_VAULT="$PAPILIO_VAULT"} ${PAPILIO_LEARN_URL:+-E PAPILIO_LEARN_URL="$PAPILIO_LEARN_URL"} "$PWD/.venv/bin/python" -m papilio serve
  echo "http://127.0.0.1:8796 (ends by itself after two days)" ;;
pair) .venv/bin/python -m papilio pair ;;
show) .venv/bin/python -m papilio history ${2:-} ;;
stop) systemctl --user stop papilio-test 2>/dev/null || true; rm -rf "$HOME/.local/share/papilio-test"; echo gone ;;
*) grep '^# ' "$0"; exit 1 ;;
esac
