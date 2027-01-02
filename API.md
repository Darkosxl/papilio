# Papilio API, version 1 (contract between server/ and mobile/)

One user. JSON over HTTPS, UTF-8, gzip. Fields are only ever added; ignore ones you do not know. Every field marked `?` may be null.
Base address: comes with the pairing link (the app never has it built in). All paths below start with `/v1`.

## Key

Every call except `/health` and `/pair` needs `Authorization: Bearer <token>`. That includes pictures and PDFs. Without it: 401, and the app goes back to the pairing screen (it keeps its unsent votes).

Signing in, once: the reader opens a link `https://<base>/open#<code>`. That page has one button to `papilio://pair?base=<https base, url-encoded>&code=<code>`. The code can also be pasted by hand (the page shows it, with the base address).

`POST /pair` `{"code": "...", "device": "iPhone"}` -> `{"token": "..."}`. A code works once and for 7 days; wrong or used: 403 `bad_code`; too many tries: 429. Keep the token in the Keychain.

`GET /health` -> `{"ok": true, "v": 1}`

## The browser

Only where the web app is set up, and only on its host: instead of the Bearer key a request may carry the session cookie made by signing in (`/login`, a link by mail, seven days). It counts only when there is no `Authorization` header. Every write by cookie must have the web app's own `Origin` and `X-CSRF-Token`, else 403 `bad_origin` or `bad_csrf`. `GET /session` -> `{"csrf": "...", "created_at": "...Z", "expires_at": "...Z"}`. The browser is a reader like the phone: it sends the same events, visits and seen titles, and `place` means the same index in `body`; for a paper read as PDF it sends `place` null, so the phone's page stays.

## Morning

`GET /morning` (the newest one) or `GET /morning?date=2026-12-28`

```json
{ "date": "2026-12-28", "today": "2026-12-28", "ready": true, "ready_at": "2026-12-28T07:00:00+03:00", "note": null, "came": 12, "came_far": 2,
  "items": [ Piece, ... 12 ] }
```

- `came`, `came_far` (whole numbers, may be missing): how many pieces came into the list in the night of `date`, and how many of those are from far away, for the head line. A sweep, a vote or a closed row does not change them. See 'A list that stands'.
- Days are Istanbul days. A `date` before `today` with `ready` true is a list that stands on, not a late one. `ready` is false only when it is past `ready_at` and the night failed (or on the very first day): then `date` and `items` are the last morning there was (or `date` null and `items` [] on the very first day), `ready_at` is when to expect today's, and `note` is a plain line to show as it is (null when ready).
- `items` are in the order to show. Never more than 12, and fewer when fewer were good enough (8 is a full morning).
- `ETag` is sent; use `If-None-Match` (304). The ETag covers votes and reads too.

### Piece

```json
{ "id": "arxiv-2612.34054",
  "kind": "arxiv",
  "source": "arXiv", "title": "...", "authors": ["..."], "date": "2026-12-21", "date_by": "day",
  "url": "https://arxiv.org/abs/2612.34054",
  "line": "Yahoo had two problems Google didn't: easy money, and ambivalence about being a technology company.", "cuts": [36],
  "far": false, "subject": "AI agents",
  "words": 7800, "pages": 13, "minutes": 34,
  "wing": { "u": [0.41, 0.07], "kind": "arxiv", "size": 0.93 },
  "read": false, "vote": null, "progress": 40, "place": 37, "seconds": 312,
  "text": "full", "rev": "9f2c1a" }
```

- `kind`: `arxiv` | `essay` | `blog`. `far`: a visitor from far away.
- Before there is a first love, like or well-read article nothing can be from outside his taste: `far` is false for all twelve.
- `date_by`: `day`, or `month` when the source names only the month (Paul Graham): then show "August 2010" and no day. `date` null: the source has none, show none. `authors` may be empty: then `source` alone.
- `date?`, `line?`, `subject?`, `pages?`, `words?`, `minutes?`.
- Nothing Claude writes is ever sent. `line` is one sentence of the piece, word for word (its subtitle, or a sentence of the abstract or the opening), checked by code against the text. Show it exactly as it is, no capital or full stop added. `cuts`: numbers of characters after which it may be cut, each behind a whole clause. Whole line if it fits two lines on this screen, else the longest cut that fits, with an ellipsis; else, or when null, no line.
- `wing.u`: the ten numbers `genome.js` computes, already computed (the example is cut to two); `wing` is exactly what `wing.svg()` and `wing.flower()` take. The app needs neither the embedding nor the atlas. The same piece has the same wing for ever. Place in the garden: `u[0]`, `u[1]`, as in the prototype.
- `progress`: the furthest point he reached, 0 to 100 percent of the article (100 once he reached the end). `place?`: where he stopped last, to open there again: the index in `body` of the block at the top of the screen, for a PDF the page, counted from 0. `seconds`: active reading time so far, all visits together.
- `vote`: `love` | `like` | `no` | null.
- `text`: `full` (body is there) | `pdf` (paper without an HTML version: open `pdf` inside the app at page 1) | `link` (only the original; such pieces are not picked, it is what an old, pruned one becomes).
- `rev` changes when the text changes: load the piece again only then.

## One piece, with its text

`GET /pieces/{id}` -> a Piece plus:

```json
{ "abstract": "...", "abstract_t": [{"t": "..."}, {"tex": "...", "alt": "..."}], "pdf": "/v1/pieces/arxiv-2612.34054/pdf",
  "body": [ Block, ... ], "images": ["/v1/media/ab12.webp"] }
```

- Order in the reader: title, authors, source, date; a paper's abstract; then `body`, the author's text from the first word to the last. Nothing else.
- `abstract?` papers only, plain text without LaTeX; `abstract_t?` is the same as Inline, with its formulas. `body` never holds the abstract. `pdf?` papers only; the server fetches it from arXiv and passes it on.
- `images`: every picture in `body`, to load for offline reading. Paths are relative to the base address; content never changes under one path.
- 410 `gone`: the text was pruned (old and not loved). Title, line and `url` are still in the error's `piece`.

### Blocks

| `b` | fields |
| --- | --- |
| `h` | `level` 2-4, `t`: Inline |
| `p` | `t`: Inline |
| `list` | `ordered`, `start?`, `items`: [ [Block, ...], ... ] |
| `quote` | `blocks`: [Block, ...] |
| `code` | `text`, `lang?` |
| `math` | `tex`, `alt`, `label?` ("(3)") |
| `fig` | `images`: [ {`src`, `w`, `h`, `alt?`} ], `caption?`: Inline, `label?` ("Figure 2") |
| `table` | `rows`: [ [ {`t`: Inline, `head`, `cols`, `rows`} ] ], `caption?`, `label?` |
| `rule` | none |
| `fold` | `t`: Inline (its title, "Appendix A ..."), `blocks`: a paper's appendix; show it closed, as one line that opens on a tap, so that the votes stay near |
| `notes` | `items`: [ {`n`: "1", `t`: Inline} ], footnotes, last |

Inline is a list of runs: `{"t": "text", "b": true, "i": true, "code": true, "sup": true, "sub": true, "href": "https://..."}` (flags only when true) or `{"tex": "\\alpha_i", "alt": "αᵢ"}`. `tex` is LaTeX; when your renderer cannot take one, show `alt` (plain text). `src` is PNG, JPEG, GIF or WebP, never SVG, at most 1400 px wide. An unknown `b`: skip it. A paper's list of references is left out (it is in the PDF).

## What he does

`POST /events` `{"events": [ Event, ... ]}` (at most 200) -> `{"accepted": ["<id>", ...], "rejected": [{"id": "...", "code": "unknown_piece"}]}`. Drop both kinds from the queue.

```json
{ "id": "<uuid made by the app>", "at": "2026-12-28T05:12:09Z", "type": "vote", "piece": "arxiv-2612.34054", "value": "love" }
```

| `type` | `value` |
| --- | --- |
| `vote` | `love` \| `like` \| `no` \| null (Undo) |
| `subject` | `less` (crossed out) \| null (back); has `subject` instead of `piece` |

`rejected` codes: `unknown_piece`, `unknown_subject`, `bad_type`, `bad_value`, `bad_at`.

Queue them on the phone, send when there is a connection, repeat until answered: the same `id` twice counts once. `at` is when he tapped; for one piece and type the latest `at` wins, whatever order they arrive in. The app shows its own unsent events over the server's answer.

## History: every visit

`POST /history` `{"visits": [ Visit, ... ], "seen": [ Seen, ... ]}` (either may be left out, at most 200 together) -> `{"accepted": [...], "rejected": [{"id": "...", "code": "..."}]}`. Same queue rules as events: repeat until answered, drop what was accepted or rejected.

Opening an article once is one visit, one record, never merged with another, also when the same article is opened twice in a minute.

```json
{ "id": "<uuid made when he opens it>", "n": 7, "piece": "pg-yahoo", "rev": "9f2c1a",
  "opened_at": "2026-12-28T08:12:09+03:00", "closed_at": "2026-12-28T08:21:40+03:00", "zone": "Europe/Istanbul",
  "from": "morning", "morning": "2026-12-28", "position": 4,
  "start": 0, "stop": 62, "furthest": 71, "place": 37,
  "active": 412, "twentieths": [31, 28, 0, 40, 22, 25, 30, 31, 28, 60, 41, 38, 38, 0, 0, 0, 0, 0, 0, 0],
  "end": false, "original": false }
```

| field | |
| --- | --- |
| `n` | Number of this saved state, one more at every save. The same `id` with a larger `n` replaces the older state; with the same or a smaller `n` it changes nothing. Never doubles |
| `rev` | The piece's `rev` he was reading, since `place` refers to it |
| `opened_at`, `closed_at`, `zone` | His local time with its offset, and the zone's name. `closed_at` null while the visit runs, and for ever if the app was killed |
| `from` | `morning` (then with `morning`, its date, and `position` in the list, from 0) \| `garden` \| `other` |
| `start`, `stop`, `furthest` | Percent of the article, 0 to 100, whole: at the bottom edge of the screen when opened, when left, and the largest in this visit |
| `place` | Index in `body` of the block at the top of the screen when left (PDF: the page), from 0; null if unknown. Open there again (clamp it if `rev` changed) |
| `active` | Active seconds of this visit, whole. Active = reader in front, and he touched or scrolled within the last 2 minutes; never while the phone is locked or another app is in front. Count with a clock that only runs forward, never as the difference of two times of day: his clock and zone may change |
| `twentieths` | 20 whole numbers: the active seconds while the middle of the screen was in that twentieth of the article. They add up to `active`, give or take rounding |
| `end` | Reached the last line (it stays true) |
| `original` | Opened the link to the original (it stays true) |

Save the running visit on the phone every 15 seconds and when the app goes to the background, so a killed app loses seconds at most. Send it when he leaves the article, when the app goes to the background, and what is left over at the next start. A visit ends when he leaves the article; locking the phone or changing the app for a while does not end it.

Seen: a title of the morning list that really stood on the screen (at least half of its row, for at least one second), opened or not; the server finds out which were never opened. One per piece and morning; a second one changes nothing.

```json
{ "morning": "2026-12-28", "piece": "pg-yahoo", "position": 4, "at": "2026-12-28T08:11:50+03:00", "zone": "Europe/Istanbul" }
```

Its id in the answer is `"2026-12-28/pg-yahoo"`. Codes: `unknown_piece`, `bad_value`, `bad_at`, `bad_id`.

`read` on a piece is true once there is a visit; `progress` is the largest `furthest` (100 after an `end`), `place` that of the last visit, `seconds` all `active` together. 

App 1.0 knows no visits. It sends two events instead, and they stay for good: `{"type": "read", "value": true}` when an article is opened (false: unread again) and `{"type": "finished", "value": true}` once at the last line. They count in the history as opened and finished without a time. From 1.1 on send visits and not these. Nothing 1.0 uses is ever removed or changed: signing in, morning, pieces, PDF, media, garden, and the events `vote`, `read`, `finished`, `subject`.

## A list that stands

Not every night brings a new list. What he finished, voted on or swept away leaves, and only those places are filled; what he has not read or has half read stays in its place. If nothing left, nothing changes.

- **One `date` is one list.** While the list stands, `/morning` goes on giving the older `date`, with `ready: true`, `note: null` and `today` the real day. Items, spares and their order are then the same as before, apart from his own swaps. As soon as anything else changes there is a new `date`.
- A piece keeps its `id`, `rev`, `progress`, `place`, `vote` and `read` from list to list.
- `came`: how many of `items` came with this `date`, for the head line. 12 for a whole new list, 3 when nine stayed. `came_far`: how many of those are from far away. Both stay the same as long as the date does. Apps up to 1.2 ignore them; where they are missing, count `items` as before.
- An untouched piece leaves after 7 days on which the app was open, a half read one 7 such days after he last read in it; after 7 days in which he read nothing at all the list is made anew. The server counts a day as open when `/morning` is asked for without `date`, or when a visit, a seen title or an event was noted on it. So the app must not ask for `/morning` while he does not have it open.
- A `swap` that arrives after the night made a new list is accepted; if its replacement is no longer free, the row is simply closed.

## Swap (app 1.2)

`/morning` also has `"spares": [ Piece, ... ]`: up to 30, the next best first, as complete as the twelve (load their texts and pictures after the twelve, on wifi first). `items` may be fewer than twelve on any day; nothing is ever filled up. The field is absent on a morning that never had spares (then nothing can be swapped); `[]` means that all are used. A piece may be a spare again on a later morning as long as it never stood in the list.

Swiping a title away is one event, in the usual queue:

```json
{ "id": "<uuid>", "at": "...Z", "type": "swap", "piece": "pg-yahoo", "value": "arxiv-2612.38927" }
```

`piece` left, `value` took its place: always the first spare not used yet. `value` `""`: no spare was left, the row closed. `value` null: Undo. The latest `at` for a `piece` wins. A replacement can be swapped away in its turn, with its own event. Undo of a swap whose replacement was itself swapped: undo that one first. Rejected: `unknown_piece`, `bad_value` (the replacement is no spare of that morning, or stands in the list already).

`/morning` answers with the swaps done: `items` is the list as it stands now, each replacement in the place of what it replaced, `spares` what is left; the app lays its own unsent swaps over it. Apps before 1.2 ignore `spares` and see the list as it stands. Votes, visits and the garden work for a replacement as for any piece; send `seen` for it when its title has stood on the screen, with its row as `position`.

## Ask (app 1.2)

`POST /ask`

```json
{ "id": "<uuid of the question>", "piece": "arxiv-2612.40074", "question": "Why do heavier animals give larger numbers?", "passage": "marked text, or null", "at": "2026-12-28T08:20:00+03:00" }
```

The answer streams, one JSON object per line (`application/x-ndjson`), each as soon as it is known:

| line | |
| --- | --- |
| `{"part": "article"}` | What follows rests on this article. `"general"`: it is not in the article but general knowledge. `"silent"`: the article does not say. The app writes its own words for these. An answer may have several parts |
| `{"text": "..."}` | The next bit of the current part. Join them. Paragraphs are divided by an empty line, formulas stand between `$` signs, there is no other markup |
| `{"passages": [{"block": 12, "text": "..."}]}` | Where the current part rests: words that stand exactly like that in `body[block]` (checked), to jump to. In an appendix `"inner": 3` is the block inside that fold. `block` -1: the abstract. For `text` = `pdf` there are none |
| `{"done": true, "answer": Answer}` | The whole once more, to keep and to draw finally |
| `{"error": {"code": "...", "message": "..."}}` | It broke off; what came so far is not kept. Ask again with the same `id` |

`Answer` = `[ { "part": "article", "blocks": [ Block, ... ], "passages": [ ... ] }, ... ]`, blocks as in a piece (only `p` and `math`), so formulas have `tex` and `alt`.

The same `id` again never asks twice: a finished answer comes back at once, a running one is followed from its beginning. So after a lost connection just repeat it. If the app goes away, the server finishes the answer and keeps it. Questions typed offline stay on the phone, marked as not sent, until he sends them; they are not sent by themselves.

`GET /pieces/{id}/asks` -> `{"asks": [ {"id": "...", "at": "...", "question": "...", "passage": null, "answer": Answer}, ... ]}`, oldest first: the conversation of this article. The model sees its earlier questions and answers, the article, and nothing else.

Before the stream starts errors are plain, as everywhere: 400 `bad_request` (question empty or over 2,000 characters, passage over 6,000), 404, 410 `gone`, 429 `enough` (the day's limit is reached, or the nightly run is at work, which goes first; `message` says plainly which and when questions open again: show it as it is), 503 `no_model`.

Nothing about this appears anywhere else in the API: no hint, no count, no suggestion.

## Learn

A teacher for any topic, or for one article. It first asks to find out what the reader knows, then shows a plan and waits for a yes, then teaches one step at a time with a quiz after each. The server keeps every lesson; each device shows the same one.

`GET /learn` -> `{"ready": true, "note": null, "lessons": [ Lesson, ... ]}`, newest first. `ready` false: no lesson can go on now (the key is not set yet); `note` says so in plain words, show it as it is. Ask again every ten seconds or so while the page is open.

`Lesson` = `{"id": "...", "title": "...", "piece": "arxiv-... or null", "piece_title": null, "made": "...Z", "at": "...Z", "state": "reader"}`. `at`: last movement. `state`: `teacher` (it is writing now), `card` (the last item is a card that waits for an answer), `reader` (the reader may write), `stopped` (it broke off; offer to go on).

`GET /learn/{id}` -> a Lesson plus `"items": [ Item, ... ]`. Every item has `n`, counted from 0, and `kind`:

| `kind` | fields |
| --- | --- |
| `reader` | `text`: what the reader wrote, plain |
| `teacher` | `blocks`: [Block, ...] as in a piece; drawn maps are `fig` blocks |
| `quiz` | `question`, `details`: [Block, ...]; `options`: [ {`value`, `label`: Inline, `description`: Inline} ]; `multi`; `answer?` |
| `question` | the same, but nothing is right or wrong; `options` may be empty: then only words |
| `picture` | `image`: {`src`, `w`, `h`, `alt`} |
| `checked` | `question`: what the teacher looked up, plain; `sources`: [ {`title`, `url`} ] |

`answer` is null while the card is open, then `{"picked": ["b"], "note": "..." or null}`, and for a quiz also `"right": true, "correct": ["a"], "explanation": [Block, ...]`. Before the answer nothing tells which option is right. Skip a `kind` you do not know.

Every move is a `POST` whose answer streams as in Ask, one JSON object per line:

- `POST /learn` `{"id": "<uuid>", "topic": "How do tides work?", "piece": null}` starts a lesson. With `piece` the teacher has that article before it and `topic` may be empty. The same `id` again starts nothing new: it follows the lesson.
- `POST /learn/{id}` `{"after": 7, ...}` goes on. `after` is how many items this device has; when the lesson moved on elsewhere: 409 `moved`, load it again. Besides `after`, one of: `"text": "..."` (state `reader`; at most 4,000 characters); `"picked": ["b"], "note": "..."` (state `card`; `note` may be null; a quiz with nothing picked means "I don't know"; a `question` needs one of the two); `"again": true` (state `stopped`).
- `GET /learn/{id}/live` follows what is being written now, from the beginning of this move; at once `done` when nothing is.

| line | |
| --- | --- |
| `{"text": "..."}` | the next bit of what the teacher writes now, Markdown with formulas between `$` signs; for showing while it comes |
| `{"item": Item}` | an item is finished. Replaces the one with the same `n` (a card just answered), else it is new. A `teacher` item takes the place of the text that streamed |
| `{"doing": "..."}` | what it does in between, plain words to show until the next line |
| `{"done": true, "lesson": Lesson with items}` | the end of this move, all of it once more |
| `{"error": {"code": "no_model", "message": "..."}}` | it broke off. Load the lesson again: finished items are kept, its state is `stopped` |

If the app goes away the server finishes the move and keeps it. Plain errors before the stream: 400 `bad_request`, 404, 409 `moved`, 410 `gone` (the article's text is not kept), 429 `enough` (the day's limit), 503 `no_key` (show `message`).

`GET /learn/{id}/log` -> the whole lesson as one Markdown file.

## Garden

`GET /garden` (ETag as above)

```json
{ "flowers": [ Piece + "loved_at", ... ],
  "learned": [ { "subject": "AI agents", "count": 4, "less": false } ],
  "check": null }
```

- `flowers`: everything loved, newest first; their full texts stay readable for ever.
- `learned`: subjects of loved pieces, most first, crossed-out ones included with `less` true. Empty at first.
- `check?`: the weekly honesty check, null until there are enough votes: `{"week": "2027-01-18", "chosen": 0.62, "far": 0.31, "enough": true, "learning": true}` (shares of love or like), and `"replay"`: how well the ranking would have foretold his votes with and without the history, and with it but blind to the order of his clicks (`votes_only`, `with_history`, `without_click_order`). Nothing in 1.0 needs to draw it.

## Errors

`{"error": {"code": "...", "message": "..."}}` with 400 `bad_request`, 401 `no_key`, 403 `bad_code`, 404 `not_found`, 410 `gone`, 429 `slow_down`, 502 `source_down` (PDF only).
