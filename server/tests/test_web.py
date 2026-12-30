import datetime as dt, re, time
import pytest
from starlette.testclient import TestClient
from papilio import api as mod, db as store, paths, webauth

ORIGIN, OWNER = "https://reader.example.org", "you@example.org"
ENV = dict(PAPILIO_WEB_ORIGIN=ORIGIN, PAPILIO_OWNER_EMAIL=OWNER, PAPILIO_SMTP_HOST="mail.example.org",
           PAPILIO_SMTP_FROM="papilio@example.org")
HERE = {"origin": ORIGIN}
PRIVATE = "A title nobody else may read"


@pytest.fixture
def place(tmp_path, monkeypatch):
    for k, v in dict(HOME=tmp_path, DB=tmp_path / "p.db", MEDIA=tmp_path / "media", PDF=tmp_path / "pdf",
                     MODELS=tmp_path / "m", NIGHTS=tmp_path / "n").items():
        monkeypatch.setattr(paths, k, v)
    db = store.connect()
    day = dt.datetime.now(paths.TZ).date().isoformat()
    db.execute("insert into piece(id,kind,source,title,url,wing,found,text,body,rev,subject,words) values(?,?,?,?,?,?,?,?,?,?,?,?)",
               ("piece-0", "blog", "S", PRIVATE, "https://example.org", '{"u":[0],"kind":"blog","size":1}', day, "full",
                store.pack([{"b": "p", "t": [{"t": "hi"}]}]), "r", "bees", 460))
    db.execute("insert into shown values(?,0,'piece-0',0)", (day,))
    db.execute("insert into morning values(?,?,'claude')", (day, day))
    db.commit()
    webauth.MAILBOX.clear()
    mod._tries.clear()
    return db


def server(monkeypatch, **more):
    web = webauth.load({**ENV, **more}, 8795)
    monkeypatch.setattr(web, "_smtp", webauth.MAILBOX.append)
    return web, TestClient(mod.build(web), base_url=ORIGIN, follow_redirects=False)


@pytest.fixture
def web(place, monkeypatch):
    return server(monkeypatch)[1]


def mail(client, email=OWNER, **headers):
    r = client.post("/login", data={"email": email}, headers=headers or HERE)
    webauth.join_mail()
    return r


def link():
    return re.search(r"/login/confirm\?t=([\w-]+)", webauth.MAILBOX[-1].get_content()).group(1)


def sign_in(client):
    mail(client)
    r = client.post("/login/confirm", data={"t": link()}, headers=HERE)
    assert r.status_code == 303, r.text
    return client.get("/v1/session").json()["csrf"]


def vote(n=1):
    return {"events": [{"id": f"event-{n:04}", "type": "vote", "piece": "piece-0", "value": "love", "at": "2026-12-20T05:00:00Z"}]}


# ---- configuration
def test_off_unless_asked_for(place):
    assert webauth.load({}, 8795) is None
    c = TestClient(mod.app, follow_redirects=False)
    for path in ("/", "/login", "/garden", "/web/app.css", "/fonts/Jost.ttf", "/v1/session"):
        assert c.get(path).status_code == 404, path


@pytest.mark.parametrize("change", [
    {"PAPILIO_OWNER_EMAIL": ""}, {"PAPILIO_OWNER_EMAIL": "no-address"}, {"PAPILIO_OWNER_EMAIL": "a@example.org,b@example.org"},
    {"PAPILIO_SMTP_HOST": ""}, {"PAPILIO_SMTP_FROM": ""}, {"PAPILIO_SMTP_TLS": "none"}, {"PAPILIO_SMTP_PORT": "x"},
    {"PAPILIO_MAIL_TRANSPORT": "file"}, {"PAPILIO_MAIL_TRANSPORT": "memory"}, {"PAPILIO_MAIL_TRANSPORT": "file", "PAPILIO_WEB_DEV": "1"},
    {"PAPILIO_WEB_ORIGIN": "http://reader.example.org"}, {"PAPILIO_WEB_ORIGIN": "http://reader.example.org", "PAPILIO_WEB_DEV": "1"},
    {"PAPILIO_WEB_ORIGIN": "https://reader.example.org/path"}, {"PAPILIO_WEB_ORIGIN": "https://reader.example.org?x=1"},
    {"PAPILIO_WEB_ORIGIN": "https://u@reader.example.org"}, {"PAPILIO_WEB_ORIGIN": "reader.example.org"},
    {"PAPILIO_SESSION_TTL": "0"}, {"PAPILIO_LINK_TTL": "99999"},
])
def test_a_half_setup_stops_the_server(change):
    with pytest.raises(webauth.ConfigError):
        webauth.load({**ENV, **change}, 8795)


def test_defaults_and_local_development():
    web = webauth.load(ENV, 8795)
    assert (web.session_ttl, web.link_ttl, web.login_max_ip, web.login_max_all, web.login_window) == (604800, 900, 3, 10, 900)
    assert web.secure and web.cookie == "__Host-papilio_sid" and web.smtp["port"] == 587 and web.smtp["tls"] == "starttls"
    dev = webauth.load({"PAPILIO_WEB_DEV": "1", "PAPILIO_OWNER_EMAIL": OWNER}, 8797)
    assert not dev.secure and dev.cookie == "papilio_sid" and dev.transport == "file" and "127.0.0.1:8797" in dev.hosts


# ---- the link
def test_sign_in_and_out(web):
    r = web.get("/")
    assert r.status_code == 302 and r.headers["location"] == "/login"
    assert "Send me a link" in web.get("/login").text
    mail(web)
    assert link() and webauth.MAILBOX[-1]["To"] == OWNER and ORIGIN + "/login/confirm?t=" in webauth.MAILBOX[-1].get_content()
    token = link()
    for _ in range(3):      # a mail scanner opens the link
        assert "Sign in" in web.get(f"/login/confirm?t={token}").text
    r = web.post("/login/confirm", data={"t": token}, headers=HERE)
    assert r.status_code == 303 and r.headers["location"] == "/"
    cookie = r.headers["set-cookie"]
    assert cookie.startswith("__Host-papilio_sid=")
    for part in ("HttpOnly", "Secure", "Path=/", "Max-Age=604800", "SameSite=lax"):
        assert part.lower() in cookie.lower()
    assert "domain" not in cookie.lower()
    assert web.get("/").status_code == 200 and web.get("/piece/piece-0").status_code == 200 and web.get("/garden").status_code == 200
    assert web.get("/login").headers["location"] == "/"
    assert web.get("/v1/morning").json()["items"][0]["title"] == PRIVATE
    assert web.post("/login/confirm", data={"t": token}, headers=HERE).status_code == 403      # once only
    csrf = web.get("/v1/session").json()["csrf"]
    r = web.post("/logout", data={"csrf": csrf}, headers=HERE)
    assert r.status_code == 303 and "max-age=0" in r.headers["set-cookie"].lower()
    assert web.get("/v1/morning").status_code == 401


def test_tokens_and_sessions_are_stored_as_hashes(web, place):
    mail(web)
    token = link()
    web.post("/login/confirm", data={"t": token}, headers=HERE)
    dump = "\n".join(place.iterdump())
    assert token not in dump and web.cookies["__Host-papilio_sid"] not in dump


def test_asking_again_neither_sends_nor_cancels(web, place):
    a = mail(web)
    first = link()
    b = mail(web)
    assert (a.status_code, a.text) == (b.status_code, b.text) and len(webauth.MAILBOX) == 1
    assert web.post("/login/confirm", data={"t": first}, headers=HERE).status_code == 303


def test_a_link_ends(web, place):
    mail(web)
    place.execute("update web_login_token set expires=?", (time.time() - 1,))
    place.commit()
    assert web.post("/login/confirm", data={"t": link()}, headers=HERE).status_code == 403
    assert web.get("/v1/morning").status_code == 401


def test_the_answer_never_says_whose_address(web):
    a, b = mail(web, "stranger@example.org"), mail(web)
    assert (a.status_code, a.text) == (b.status_code, b.text)
    assert len(webauth.MAILBOX) == 1


def test_the_mail_is_sent_outside_the_request(place, monkeypatch):
    web, c = server(monkeypatch)
    slow = lambda msg: time.sleep(1)
    monkeypatch.setattr(web, "_smtp", slow)
    at = time.monotonic()
    c.post("/login", data={"email": OWNER}, headers=HERE)
    assert time.monotonic() - at < 0.8
    webauth.join_mail()


def test_a_failed_mail_leaves_no_link(place, monkeypatch, capsys):
    web, c = server(monkeypatch)
    def broken(msg):
        raise OSError(f"cannot reach {OWNER}")
    monkeypatch.setattr(web, "_smtp", broken)
    assert mail(c).status_code == 200
    assert not place.execute("select 1 from web_login_token").fetchone()
    said = capsys.readouterr().err
    assert "OSError" in said and OWNER not in said


def test_the_file_transport_is_for_this_user_only(place):
    web = webauth.load({"PAPILIO_WEB_DEV": "1", "PAPILIO_OWNER_EMAIL": OWNER}, 8795)
    c = TestClient(mod.build(web), base_url="http://127.0.0.1:8795")
    c.post("/login", data={"email": OWNER}, headers={"origin": "http://127.0.0.1:8795"})
    webauth.join_mail()
    out = next((paths.HOME / "outbox").iterdir())
    assert out.stat().st_mode & 0o077 == 0 and b"/login/confirm?t=" in out.read_bytes()


# ---- time
def test_a_week_and_not_a_minute_of_idleness_matters(web, place):
    sign_in(web)
    place.execute("update web_session set created=?", (time.time() - 6.9 * 86400,))      # untouched for days: still in
    place.commit()
    assert web.get("/v1/morning").status_code == 200
    place.execute("update web_session set created=?", (time.time() - 7 * 86400 - 1,))
    place.commit()
    assert web.get("/v1/morning").status_code == 401 and web.get("/").status_code == 302
    assert not place.execute("select 1 from web_session").fetchone()


def test_session_says_when_it_ends(web):
    sign_in(web)
    s = web.get("/v1/session").json()
    at = lambda k: dt.datetime.fromisoformat(s[k])
    assert at("expires_at") - at("created_at") == dt.timedelta(days=7)


# ---- limits and foreign sites
def used_up(place):
    place.execute("update web_login_token set used=1")
    place.commit()


def test_mails_are_limited_and_the_answer_stays_the_same(web, place):
    seen = []
    for _ in range(5):
        r = mail(web)
        seen.append((r.status_code, r.text))
        used_up(place)
    assert len(webauth.MAILBOX) == 3 and len(set(seen)) == 1 and seen[0][0] == 200


def test_mails_are_limited_for_everyone_together(place, monkeypatch):
    web, c = server(monkeypatch, PAPILIO_LOGIN_MAX_PER_IP="100", PAPILIO_LOGIN_MAX_GLOBAL="2")
    for _ in range(3):
        mail(c)
        used_up(place)
    assert len(webauth.MAILBOX) == 2


def test_strangers_cannot_keep_the_owner_out(web):
    for i in range(40):
        assert web.post("/login", data={"email": f"n{i}@example.org"}, headers=HERE).status_code == 200
        assert web.post("/login/confirm", data={"t": "x" * 43}, headers=HERE).status_code == 403
    mail(web)
    assert web.post("/login/confirm", data={"t": link()}, headers=HERE).status_code == 303


def test_throttle_forgets_after_its_window_and_stays_small():
    now = [0.0]
    t = webauth.Throttle(2, 100, 60, max_keys=3, clock=lambda: now[0])
    assert [t.hit("a") for _ in range(3)] == [0, 0, 60]
    for k in "bcde":
        t.hit(k)
    assert len(t.keys) <= 3
    now[0] = 61
    assert t.hit("a") == 0


@pytest.mark.parametrize("headers", [{}, {"origin": "https://evil.example"}, {"origin": "null"},
                                     {"origin": ORIGIN, "sec-fetch-site": "cross-site"}, {"origin": ORIGIN, "sec-fetch-site": "same-site"}])
def test_forms_and_writes_only_from_our_own_page(web, headers):
    assert web.post("/login", data={"email": OWNER}, headers=headers).status_code == 403
    webauth.join_mail()
    assert not webauth.MAILBOX
    csrf = sign_in(web)
    for path, kw in (("/v1/events", {"json": vote()}), ("/v1/history", {"json": {}}), ("/v1/ask", {"json": {}}),
                     ("/logout", {"data": {"csrf": csrf}}), ("/logout/all", {"data": {"csrf": csrf}})):
        assert web.post(path, headers={**headers, "x-csrf-token": csrf}, **kw).status_code == 403, path
    assert web.get("/v1/morning").json()["items"][0]["vote"] is None


def test_writes_need_the_csrf_token(web):
    csrf = sign_in(web)
    for bad in ({}, {"x-csrf-token": "x" * 43}, {"x-csrf-token": ""}):
        assert web.post("/v1/events", json=vote(), headers={**HERE, **bad}).json()["error"]["code"] == "bad_csrf"
        assert web.post("/logout", data={}, headers={**HERE, **bad}).status_code == 403
    assert web.post("/v1/events", json=vote(), headers={**HERE, "x-csrf-token": csrf}).json()["accepted"] == ["event-0001"]
    assert web.get("/v1/morning").json()["items"][0]["vote"] == "love"


def test_logout_all_ends_every_session(web, place, monkeypatch):
    sign_in(web)
    other = TestClient(web.app, base_url=ORIGIN, follow_redirects=False)
    csrf = sign_in(other)
    assert web.get("/v1/morning").status_code == 200
    assert other.post("/logout/all", data={"csrf": csrf}, headers=HERE).status_code == 303
    assert web.get("/v1/morning").status_code == 401 and other.get("/v1/morning").status_code == 401


# ---- hosts, the app's key, and nothing for strangers
def test_the_web_lives_on_its_own_host_only(web):
    sign_in(web)
    sid = web.cookies["__Host-papilio_sid"]
    other = {"host": "other.example.org", "cookie": f"__Host-papilio_sid={sid}"}
    for path in ("/", "/login", "/login/confirm?t=x", "/web/app.css", "/v1/session", "/garden"):
        assert web.get(path, headers=other).status_code == 404, path
    assert web.get("/v1/morning", headers=other).status_code == 401
    assert web.post("/login", data={"email": OWNER}, headers={**HERE, "host": "other.example.org"}).status_code == 404
    assert web.get("/open", headers=other).status_code == 200


def test_the_app_keeps_working_on_any_host(web, place):
    code = mod.new_code(place).split("#")[1]
    for host in ("other.example.org", "reader.example.org"):
        r = web.post("/v1/pair", json={"code": code}, headers={"host": host})
        if r.status_code == 200:
            head = {"host": host, "authorization": "Bearer " + r.json()["token"]}
    assert web.get("/v1/morning", headers=head).status_code == 200
    assert web.post("/v1/events", json=vote(), headers=head).json()["accepted"] == ["event-0001"]       # no Origin, no CSRF
    sign_in(web)
    for bad in ("Bearer nonsense", "Basic eDp5", ""):       # any Authorization header: the cookie does not excuse it
        assert web.get("/v1/morning", headers={"authorization": bad}).status_code == 401, bad
    assert web.get("/v1/morning").json()["items"][0]["vote"] == "love"                                  # the same list, the same vote


def test_strangers_get_nothing(web):
    for path in ("/", "/piece/piece-0", "/garden", "/v1/morning", "/v1/garden", "/v1/pieces/piece-0", "/v1/pieces/piece-0/asks",
                 "/v1/pieces/piece-0/pdf", "/v1/media/" + "a" * 24 + ".webp", "/v1/session", "/login"):
        r = web.get(path)
        assert PRIVATE not in r.text and "piece-0" not in r.text, path
        assert r.status_code == (200 if path == "/login" else 302 if not path.startswith("/v1") else 401), path
    web.cookies.set("__Host-papilio_sid", "A" * 43)
    assert web.get("/v1/morning").status_code == 401


def test_files(web):
    for path in ("/web/app.css", "/wings/wing.js", "/fonts/Literata.ttf", "/favicon.png"):
        assert web.get(path).status_code == 200, path
    for path in ("/web/index.html", "/web/..%2Fserver%2Fpyproject.toml", "/web/%2e%2e", "/wings/../README.md", "/fonts/Jost-OFL.txt", "/web/.env"):
        assert web.get(path).status_code == 404, path


def test_safety_headers(web):
    csrf = sign_in(web)
    for path in ("/", "/login", "/v1/morning", "/v1/session"):
        r = web.get(path, follow_redirects=False)
        assert "default-src 'none'" in r.headers["content-security-policy"], path
        assert "unsafe" not in r.headers["content-security-policy"]
        assert r.headers["x-frame-options"] == "DENY" and r.headers["x-content-type-options"] == "nosniff"
        assert r.headers["referrer-policy"] == "same-origin"
        if path != "/login" or r.status_code == 200:
            assert "no-store" in r.headers["cache-control"], path
    etag = web.get("/v1/morning").headers["etag"]
    assert web.get("/v1/morning", headers={"if-none-match": etag}).status_code == 304
    assert "unsafe-inline" in web.get("/open").headers["content-security-policy"]      # the phone's sign-in page keeps its own


def test_history_from_the_browser(web, place):
    csrf = sign_in(web)
    r = web.post("/v1/history", json={"seen": [{"morning": dt.datetime.now(paths.TZ).date().isoformat(), "piece": "piece-0",
                                                "position": 0, "at": "2026-12-28T08:11:50+03:00", "zone": "Europe/Istanbul"}]},
                 headers={**HERE, "x-csrf-token": csrf})
    assert r.status_code == 200 and not r.json()["rejected"], r.text
    assert [r["device"] for r in place.execute("select device from seen")] == ["web"]
