"""What a browser gets: the sign-in pages, the web app's own files, and the headers that go with them.
All of it exists only when the web side is configured (webauth) and only on its host."""
import contextlib, html, time, urllib.parse
from pathlib import Path
from starlette.concurrency import run_in_threadpool
from starlette.exceptions import HTTPException
from starlette.responses import FileResponse, HTMLResponse, JSONResponse, RedirectResponse
from starlette.routing import Route
from . import db as store, webauth

REPO = Path(__file__).resolve().parents[2]
TYPES = {".css": "text/css", ".js": "text/javascript", ".ttf": "font/ttf", ".png": "image/png", ".svg": "image/svg+xml"}
FILES = {        # folder on disk, and the names it may give out
    "web": (REPO / "web", None),
    "wings": (REPO / "wings", ("atlas.js", "genome.js", "wing.js")),
    "fonts": (REPO / "mobile/assets/fonts", ("Jost.ttf", "Literata.ttf", "Literata-Italic.ttf")),
}
CSP = ("default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; "
       "connect-src 'self'; frame-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'")


def _web(request):
    web = request.app.state.web
    if not web or not web.our_host(request):
        raise HTTPException(404)
    return web


def _page(title, body, status=200, headers=None):
    return HTMLResponse(
        f'<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
        f'<meta name="robots" content="noindex"><title>{html.escape(title)}</title>'
        f'<link rel="icon" href="/favicon.png"><link rel="stylesheet" href="/web/app.css">'
        f'<main class="door"><h1>Papilio</h1>{body}</main>', status, headers)


def _say(text, status=200, headers=None, again=True):
    return _page("Papilio", f"<p>{html.escape(text)}</p>" + ('<p><a href="/login">Back to sign in</a></p>' if again else ""), status, headers)


async def _form(request):
    raw = b""
    async for part in request.stream():
        raw += part
        if len(raw) > 10_000:
            raise HTTPException(413)
    return {k: v[0] for k, v in urllib.parse.parse_qs(raw.decode("utf-8", "replace")).items()}


def _with_db(f, *a):
    with contextlib.closing(store.connect()) as db:
        return f(db, *a)


async def _session(request, web):
    return await run_in_threadpool(_with_db, web.session, request)


def _guard(web, request, throttle):
    """A form post of ours, and not one too many: a page to show instead, or None."""
    if not web.same_origin(request):
        return _say("That did not come from this site.", 403)
    wait = throttle.hit(request.client.host if request.client else "")
    if wait:
        return _say(f"Too many tries. Try again in {max(1, round(wait / 60))} minutes.", 429, {"retry-after": str(wait)}, again=False)


# ---- sign-in
async def login(request):
    web = _web(request)
    if await _session(request, web):
        return RedirectResponse("/", 302)
    return _page("Sign in", '<form method="post" action="/login"><label for="email">Your address</label>'
                            '<input id="email" name="email" type="email" autocomplete="email" required autofocus>'
                            '<button>Send me a link</button></form>')


async def login_post(request):
    web = _web(request)
    if stop := _guard(web, request, web.asking):
        return stop
    web.ask_for_link((await _form(request)).get("email", ""))
    return _say(f"If that is the owner's address, a sign-in link is on its way. It works once, for {web.link_ttl // 60} minutes.")


async def confirm(request):
    """A button, and nothing used up: mail scanners open links."""
    _web(request)
    token = request.query_params.get("t", "")
    if not webauth.TOKEN.fullmatch(token):
        return _say("This sign-in link is not valid.", 400)
    return _page("Sign in", f'<form method="post" action="/login/confirm"><input type="hidden" name="t" value="{token}">'
                            '<button autofocus>Sign in</button></form>')


async def confirm_post(request):
    web = _web(request)
    if stop := _guard(web, request, web.confirming):
        return stop
    token = (await _form(request)).get("t", "")
    sid = None
    if webauth.TOKEN.fullmatch(token):
        sid = await run_in_threadpool(_with_db, web.sign_in, token, request.cookies.get(web.cookie, ""))
    if not sid:
        return _say("This sign-in link was used already or is too old. Ask for a new one.", 403)
    out = RedirectResponse("/", 303)
    out.set_cookie(web.cookie, sid, max_age=web.session_ttl, path="/", secure=web.secure, httponly=True, samesite="lax")
    return out


def _leave(everywhere):
    async def post(request):
        web = _web(request)
        if not web.same_origin(request):
            return _say("That did not come from this site.", 403)
        session = await _session(request, web)
        if session:
            sent = request.headers.get("x-csrf-token") or (await _form(request)).get("csrf")
            if not web.csrf_ok(session, sent):
                return _say("That did not come from this page.", 403)

            def end(db):
                with db:
                    if everywhere:
                        db.execute("delete from web_session")
                        db.execute("delete from web_login_token")
                    else:
                        db.execute("delete from web_session where hash=?", (session["hash"],))
            await run_in_threadpool(_with_db, end)
        out = RedirectResponse("/login", 303)
        out.delete_cookie(web.cookie, path="/", secure=web.secure, httponly=True, samesite="lax")
        return out
    return post


async def whoami(request):
    web = _web(request)
    session = await _session(request, web)
    if not session:
        return JSONResponse({"error": {"code": "no_key", "message": "Sign in again."}}, 401)
    at = lambda t: time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t))
    return JSONResponse({"csrf": session["csrf"], "created_at": at(session["created"]),
                         "expires_at": at(session["created"] + web.session_ttl)})


# ---- the app
async def shell(request):
    web = _web(request)
    if not await _session(request, web):
        return RedirectResponse("/login", 302)
    return FileResponse(REPO / "web/index.html", media_type="text/html; charset=utf-8", headers={"cache-control": "no-store"})


def _file(folder, names, name):
    path = folder / name
    if (names is not None and name not in names) or path.suffix not in TYPES or name != path.name or name.startswith(".") or not path.is_file():
        raise HTTPException(404)
    return FileResponse(path, media_type=TYPES[path.suffix], headers={"cache-control": "no-cache"})


def _static(kind):
    async def get(request):
        _web(request)
        return _file(*FILES[kind], request.path_params["name"])
    return get


async def favicon(request):
    _web(request)
    return _file(REPO / "mobile/assets/icon", ("icon.png",), "icon.png")


def routes():
    return [
        Route("/login", login), Route("/login", login_post, methods=["POST"]),
        Route("/login/confirm", confirm), Route("/login/confirm", confirm_post, methods=["POST"]),
        Route("/logout", _leave(False), methods=["POST"]), Route("/logout/all", _leave(True), methods=["POST"]),
        Route("/v1/session", whoami),
        Route("/", shell), Route("/piece/{id}", shell), Route("/garden", shell),
        *(Route(f"/{kind}/{{name}}", _static(kind)) for kind in FILES), Route("/favicon.png", favicon),
    ]


class Headers:
    """The browser's safety headers on everything our web host gives out."""
    def __init__(self, app, web):
        self.app, self.web = app, web

    async def __call__(self, scope, receive, send):
        host = dict(scope.get("headers") or ()).get(b"host", b"").decode("latin-1").lower()
        if scope["type"] != "http" or host not in self.web.hosts or scope["path"] == "/open":     # /open sets its own
            return await self.app(scope, receive, send)
        pdf = scope["path"].startswith("/v1/pieces/") and scope["path"].endswith("/pdf")     # shown in a frame of our own page

        async def out(message):
            if message["type"] == "http.response.start":
                head = [(k, v) for k, v in message.get("headers", [])]
                have = {k.lower(): v for k, v in head}
                add = {b"x-content-type-options": "nosniff", b"referrer-policy": "same-origin",
                       b"x-frame-options": "SAMEORIGIN" if pdf else "DENY",
                       b"content-security-policy": "frame-ancestors 'self'" if pdf else CSP}
                head = [(k, v) for k, v in head if k.lower() not in add]
                head += [(k, v.encode()) for k, v in add.items()]
                if scope["path"].startswith(("/v1/", "/login", "/logout")) and b"max-age" not in have.get(b"cache-control", b""):
                    head = [(k, v) for k, v in head if k.lower() != b"cache-control"] + [(b"cache-control", b"no-store")]
                message = {**message, "headers": head}
            await send(message)
        await self.app(scope, receive, out)
