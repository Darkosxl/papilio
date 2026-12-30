# Papilio

A quiet daily reading app for one person, with a server you run yourself. Read on the iPhone or in a browser.

Overnight the server gathers new arXiv papers, essays and long-form posts, keeps only what gives a new understanding, and lays out at most twelve pieces for the morning. The app shows the articles themselves, not summaries. Each piece has a small paper butterfly, drawn from the meaning of its text: two pieces that are alike have butterflies that are alike.

## What it does

- **Twelve or fewer.** Every piece is judged against a strict bar. The list is never filled up with weaker ones, and it ends.
- **The list stands until you use it.** Unread and half-read pieces stay. Only what you finished, voted on or swept away is replaced.
- **It learns your taste** from votes first (love, like, not for me), then lightly from what you open, in which order, and how far you read. A small model on your own machine does the ranking.
- **Swipe a title away** and the next best piece takes its place, with Undo.
- **Ask** about the open article. Answers come from the article first and quote it word for word, and they say when it does not answer the question.
- **Sources look after themselves.** One you keep rejecting or never open goes, with a log and a way back.
- **Works without a connection** once the morning is on the phone: text, formulas, figures, tables and PDFs.

## The parts

| Folder | What |
| --- | --- |
| `mobile/` | The app: Flutter, made for the iPhone |
| `web/` | The same reader for a browser: plain HTML, CSS and JavaScript modules, served by the server, nothing to build |
| `server/` | The server: Python, SQLite, two systemd user units |
| `API.md` | The contract between the two |
| `wings/` | The reference drawing of the butterflies in JavaScript; the server and the app are tested or ported against it |

In the code and the docs, "he" is the reader: the one person a server belongs to.

## Running your own

You need a Linux machine with systemd, Python 3.12 or newer, [uv](https://docs.astral.sh/uv/), `chromium` (for drawings inside papers), a web server that gives you HTTPS, and [Claude Code](https://claude.com/claude-code) signed in for the nightly choice. Node is needed only for the tests. Without Claude the ranking model fills the list by itself, without the strict bar.

1. Clone this repository to `~/Documents/papilio`, or change the paths in `server/systemd/*.service`.
2. Write the public address of your server to `~/.config/papilio/env`:
   ```
   PAPILIO_BASE=https://reader.example.org/a-long-random-path
   ```
3. Let your web server pass that path on to `127.0.0.1:8795`. With Caddy:
   ```
   handle_path /a-long-random-path/* {
       reverse_proxy 127.0.0.1:8795
   }
   ```
4. `cd server && ./install.sh` starts the API and the nightly timer.
5. `.venv/bin/python -m papilio night` makes the first morning at once. The first run also downloads the embedding model.
6. `set -a; . ~/.config/papilio/env; set +a; .venv/bin/python -m papilio pair` prints a sign-in link that works once. Open it on the phone.

The night runs at 04:00 and days begin at midnight, Istanbul time. For another place, change the time zone in `server/systemd/papilio-night.timer` and `TZ` in `server/papilio/paths.py`.

The nightly choice and the answers use your own Claude plan. Both have a daily cap of tokens. All settings are in [server/README.md](server/README.md).

## Reading in a browser

Off unless you ask for it. Give the web app a host name of its own and add to `~/.config/papilio/env`:

```
PAPILIO_WEB_ORIGIN=https://reader.example.org
PAPILIO_OWNER_EMAIL=you@example.org
PAPILIO_SMTP_HOST=smtp.example.org
PAPILIO_SMTP_FROM=papilio@example.org
PAPILIO_SMTP_USER=papilio@example.org
PAPILIO_SMTP_PASSWORD=...
```

and let your web server pass that whole host on, for example with Caddy:

```
reader.example.org {
    reverse_proxy 127.0.0.1:8795
}
```

There is no password. You give your address, the server mails a link that works once, and you stay signed in for seven days; then you ask for a new one. Only the owner's address gets mail. What you read, vote on, swap and ask is the same in the browser and on the phone, down to the paragraph you stopped at. All settings are in [server/README.md](server/README.md).

## Building the app

```
cd mobile
flutter pub get
flutter test
flutter build ios
```

To put it on your own iPhone, set your own bundle identifier and signing team in Xcode. `.github/workflows/mobile.yml` builds an unsigned app on a GitHub Mac runner, started by hand.

## Privacy

Everything you read, vote on and ask stays in one SQLite file on your server. Every call needs a key, which the phone gets once when you sign in, or the session of a browser you signed in. The nightly choice sends the texts of public articles and the titles you voted on or read well to the model; a question sends that article and your questions about it. Fetched articles belong to their authors: they are kept for your own reading and are never part of this repository.

## Credits

Fonts: [Literata](https://github.com/googlefonts/literata) and [Jost](https://github.com/indestructible-type/Jost), both under the SIL Open Font License; the licence texts are beside them in `mobile/assets/fonts`. Thank you to arXiv for use of its open access interoperability.

## Licence

[MIT](LICENSE). The fonts keep their own licence, the SIL Open Font License. `web/temml.min.js` is [Temml](https://temml.org), MIT, licence beside it.
