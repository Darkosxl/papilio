# Papilio's server

`API.md` (one folder up) is the contract with the app. Data: `~/.local/share/papilio` (SQLite, pictures, PDFs), never in git.

- `papilio/night.py`: one night, step by step: gather, embed, rank, judge, read, fill the free places, find each one's line, publish. Without Claude (`--no-claude`, no tokens, cap reached) the model fills the twelve places.
- `papilio/bar.py`: the strict choice. A piece passes only if one understands something new afterwards: papers by abstract, then by introduction, results and end, then by the one line alone, read blind. Essays and posts that argue an idea of their own pass on that, from 6 of 10, without the blind line. Verdicts are kept (table `verdict`), each piece is judged once. Never filled up: fewer than twelve is fine. `PAPILIO_TEXTS` (90): read closely per night. `python -m papilio judge`: the bar alone.
- `papilio/clicks.py`: the order in which he opens titles. A click weighs 0.16 x 3/(order + 2), up to half more for 6 titles passed over, on top of how he read the piece (0.1 to 0.5), together at most 0.7 (a like is 1). Closed again within 10 seconds: nothing. With a vote or a sweep only that counts.
- `papilio/keep.py`: what stays in the list and what goes. Finished, voted on, swept away: goes. Untouched on 7 days with the app open, or half read and 7 such days since he last read in it: goes. Nothing went: the list stands under its old date and Claude is not asked (`kept`, 0 tokens). 7 days in which he read nothing: a whole new list, blamed on nobody. Tables `opened`, `stand`, `parted` (why each piece left).
- `papilio/weed.py`: sources that go. Dropped: 3 points (a no is 1, a swept title 1/2) with never a like, love or finish, or 6 points since the last one. Rotated: at least 2 of its titles stood on his screen on 7 days with the app open and none was opened; replaced by a proposed source of which at least 3 pieces and 40 in 100 clear the bar. Table `weed` keeps every step; `papilio source` shows it, `papilio source back <name>` undoes one.
- Spares (table `spare`): up to 30 more that clear the bar, ready for a swap in the app. At most two pieces of one author, spares included. One not taken may come again.
- `papilio/ask.py`: answers his questions about the open article. The model gets that article and the questions so far as text: no tools, no files, no other article. Quotes are shown only if they stand in the article word for word. `PAPILIO_ASK`: `claude:opus:low` (the plan of the nightly run) or `openai:<model>` with `PAPILIO_ASK_URL` and `PAPILIO_ASK_KEY`. `PAPILIO_ASK_TOKENS` (1,500,000): most per day; tokens and seconds are in table `ask`.
- `papilio/quote.py`: the line under a title, one sentence of the author's own. Code offers sentences, Claude names a number, code checks it against the text. Claude's reasons stay in the database (`why`).
- `papilio/learn.py`, `teach.md`: lessons on any topic or one article, in the manner of [amosblomqvist/learn](https://github.com/amosblomqvist/learn): find the edge, plan, teach node by node with quizzes. `router.py` is its way to OpenRouter, `markdown.py` turns the teacher's text into blocks, `pics.py` draws its pictures in a browser that loads nothing.
- `papilio/claude.py`: Claude Code gets text and gives JSON. No shell, no files, no keys; web search only for the scout. Cap `PAPILIO_TOKENS` a night (default 1,500,000).
- `papilio/model.py`: closeness to votes up to 30 votes, then logistic regression on the embeddings, retrained nightly. Votes first; then finished or long read for its length (0.5 of a like; finished in app 1.0, without a time, 0.3), opened (0.2), a glance (0.1), title seen and left (-0.08); all history together at most a quarter of the votes. Weekly honesty check: chosen against visitors, and past mornings replayed with votes alone and with history. Below 20 and 8 votes, or 100 pairs, it says nothing.
- `papilio/history.py`: every visit, every title seen, what was known when a piece was offered. Never pruned; a daily copy without full texts in `~/.local/share/papilio/backup`, 30 days (on the same disk).
- `papilio/api.py`: Starlette on 127.0.0.1:8795, behind Caddy.
- `papilio/webauth.py`, `papilio/pages.py`: the browser. Magic-link sign-in for one owner, session cookie, CSRF, the files of `../web`.

```
./install.sh                          units: papilio.service, papilio-night.timer (04:00 and 06:15 Istanbul)
uv run pytest                         tests
.venv/bin/python -m papilio pair      a one-time sign-in link (needs PAPILIO_BASE, see ~/.config/papilio/env)
.venv/bin/python -m papilio log       tokens per night
.venv/bin/python -m papilio history   counts; --jsonl > file: all of it as training data
.venv/bin/python -m papilio backup    today's copy now (the night does it by itself)
.venv/bin/python -m papilio source    sources; `source on <feed>` accepts one the scout proposed
journalctl --user -u papilio-night    what the night did
```

## The web app's settings

All in the environment (`~/.config/papilio/env`). With neither `PAPILIO_WEB_ORIGIN` nor `PAPILIO_WEB_DEV` set the web side is off and the server answers as without it. With one of them set, a half-written setup stops the server at start.

| | |
| --- | --- |
| `PAPILIO_WEB_ORIGIN` | `https://host[:port]`, nothing after it. The web app and its cookie exist on this host only; the phone's key works on any |
| `PAPILIO_OWNER_EMAIL` | the one address that may sign in |
| `PAPILIO_SMTP_HOST`, `PAPILIO_SMTP_FROM` | required. `PAPILIO_SMTP_PORT` (587), `PAPILIO_SMTP_TLS` (`starttls` or `tls`, never plain), `PAPILIO_SMTP_USER`, `PAPILIO_SMTP_PASSWORD` |
| `PAPILIO_LINK_TTL` | seconds a sign-in link works (900). One unused link at a time: until it ends, asking again sends nothing |
| `PAPILIO_SESSION_TTL` | seconds from sign-in until the session ends, used or not (604800: seven days) |
| `PAPILIO_WEB_DEV=1` | local development on `http://127.0.0.1:<port>`; `PAPILIO_MAIL_TRANSPORT=file` (the default then) writes mails to `outbox/` in the data folder |

A session cookie is accepted on `/v1` when a request has no `Authorization` header. Every write by cookie needs our own `Origin` and the header `X-CSRF-Token` from `GET /v1/session`. To end every session: "Sign out everywhere".

## Training data: `papilio history --jsonl`

One line per visit (`what` = `visit`) per article opened in app 1.0, which knows no visits (`opened`), or per title he saw and never opened (`unopened`). It is his private reading: write it to a file outside the repository. Without `--jsonl` the command prints only counts.

| field | in | |
| --- | --- | --- |
| `piece` | both | id of the article |
| `vote`, `votes` | both | the vote that stands now (`love`, `like`, `no`, null), and every vote and undo (null) with its time (UTC) |
| `offered.morning`, `.position`, `.far`, `.by` | both | the morning it was in the list, place from 0, visitor from outside his taste, chosen by `claude` or `model` |
| `offered.source`, `.kind`, `.subject`, `.title`, `.published`, `.words` | both | the piece as it was then |
| `offered.score`, `.rank`, `.pool` | both | the model's score that day, its rank among all `pool` candidates; score and rank null while there was no taste to score by |
| `offered.votes`, `.history` | both | how many votes and visited pieces the model knew that day |
| `offered.spare` | both | true if it was only a spare that morning |
| `swapped_utc` | both | when he swapped the piece away, null if he did not or took it back; a weak no |
| `asked` | both | how many questions he asked about it; strong interest |
| `embedding.float32` | both | 384 little-endian float32, base64 (`numpy.frombuffer(base64.b64decode(x), "float32")`); `embedding.model` made it |
| `id`, `rev` | visit | the visit, and the version of the text he read |
| `opened_at`, `closed_at`, `zone`, `got` | visit | his local time with offset, null when the app was killed; zone name; when the server got it (UTC) |
| `from`, `morning`, `position` | visit | `morning`, `garden` or `other`; for `morning` the list's date and place |
| `start`, `stop`, `furthest` | visit | percent of the article when opened, when left, and the furthest |
| `place` | visit | index of the block (PDF: page) at the top when left |
| `active`, `twentieths` | visit | active seconds, and the same for each twentieth of the article |
| `end`, `original` | visit | reached the last line; opened the original |
| `click` | visit | the order of his choices, null when not opened from the list: `sitting` (UTC; a new one after half an hour with nothing open), `order` (1 = the first piece he opened in it), `again` (opened before), `position`, `skipped` (ids of the titles above it that stood on his screen, unopened), `choices` (how many unopened titles he chose from, this one too); the last two null when `again` |
| `opened_utc`, `finished_utc` | opened | when first opened, and when he reached the last line, or null |
| `morning`, `position`, `at`, `zone`, `got` | unopened | the list, place in it, when the title first stood on the screen |
| `passed_over` | unopened | how often he opened a title below it while it stood on his screen |

## Learn

| | |
| --- | --- |
| `OPENROUTER_API_KEY` | the key. Without one the page says so and the rest works as before |
| `PAPILIO_VAULT` | instead: a command that lists key names, and with `run OPENROUTER_API_KEY -- program` runs a program that has the key. The server then never holds it, and a key added later counts within seconds |
| `PAPILIO_LEARN` | the model (`moonshotai/kimi-k3.2-flash`). Hosts that say FP8 are used as soon as there is one; until then those that do not say, fastest first, never one known to run fewer bits |
| `PAPILIO_LEARN_TOKENS` | tokens a day (5,000,000) |
