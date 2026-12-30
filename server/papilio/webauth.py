"""Signing in on the web: one owner, a one-time link by mail, a session of a fixed length.

Off unless PAPILIO_WEB_ORIGIN or PAPILIO_WEB_DEV is set. All settings come from the environment, and a
half-written setup stops the server instead of running open. The app's Bearer key is not touched by any of this.
"""
import contextlib, hashlib, hmac, re, secrets, smtplib, ssl, sys, threading, time, urllib.parse
from dataclasses import dataclass, field
from email.message import EmailMessage
from email.utils import formatdate
from . import db as store, paths

SCHEMA = """
create table if not exists web_login_token(hash text primary key, made real not null, expires real not null, used real);
create table if not exists web_session(hash text primary key, csrf text not null, created real not null);
"""
COOKIE = "papilio_sid"
EMAIL = re.compile(r"[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}")
HOST = re.compile(r"[a-z0-9.-]+(:\d{1,5})?|\[::1\](:\d{1,5})?")
TOKEN = re.compile(r"[A-Za-z0-9_-]{40,64}")
LOOPBACK = ("127.0.0.1", "localhost", "[::1]")

MAILBOX = []      # the 'memory' transport, for tests
_threads = []     # mail in flight


class ConfigError(Exception):
    pass


class TooMany(Exception):
    pass


def digest(s):
    return hashlib.sha256(s.encode()).hexdigest()


class Throttle:
    """Fixed windows, one per address and one for all together; at most max_keys addresses are remembered."""

    def __init__(self, per_key, everyone, window, max_keys=1000, clock=time.monotonic):
        self.per_key, self.everyone, self.window, self.max_keys, self.clock = per_key, everyone, window, max_keys, clock
        self.keys, self.all, self.lock = {}, [0, None], threading.Lock()

    def hit(self, key):
        """Count one try. 0 if it may go on, else the seconds until it may."""
        now = self.clock()
        with self.lock:
            if self.all[1] is None or now - self.all[1] >= self.window:
                self.all[:] = [0, now]
            if len(self.keys) >= self.max_keys:
                for k in [k for k, v in self.keys.items() if now - v[1] >= self.window]:
                    del self.keys[k]
                while len(self.keys) >= self.max_keys:
                    del self.keys[min(self.keys, key=lambda k: self.keys[k][1])]
            e = self.keys.get(key)
            if not e or now - e[1] >= self.window:
                e = self.keys[key] = [0, now]
            for count, since, limit in ((e[0], e[1], self.per_key), (self.all[0], self.all[1], self.everyone)):
                if count >= limit:
                    return max(1, int(self.window - (now - since)))
            e[0] += 1
            self.all[0] += 1
            return 0


def _int(env, name, default, lo, hi):
    v = env.get(name)
    if v in (None, ""):
        return default
    try:
        n = int(v)
    except ValueError:
        raise ConfigError(f"{name} must be a whole number") from None
    if not lo <= n <= hi:
        raise ConfigError(f"{name} must be between {lo} and {hi}")
    return n


@dataclass
class Web:
    origin: str                 # what a browser must send as Origin, and what links are built on
    hosts: frozenset
    origins: frozenset
    secure: bool
    owner: str
    transport: str
    smtp: dict = field(default_factory=dict)
    link_ttl: int = 900
    session_ttl: int = 7 * 86400
    login_max_ip: int = 3
    login_max_all: int = 10
    login_window: int = 900

    def __post_init__(self):
        self.cookie = ("__Host-" if self.secure else "") + COOKIE
        self.sending = Throttle(self.login_max_ip, self.login_max_all, self.login_window)       # mails, not requests

    # ---- who is asking
    def our_host(self, request):
        return request.headers.get("host", "").lower() in self.hosts

    def same_origin(self, request):
        """A browser sends Origin with every write; anything else than ours, or none, is refused."""
        site = request.headers.get("sec-fetch-site")
        return request.headers.get("origin", "").lower() in self.origins and site in (None, "same-origin", "none")

    def session(self, db, request):
        """The live session of this request's cookie, or None. It ends a fixed time after sign-in, used or not."""
        token = request.cookies.get(self.cookie, "")
        if not self.our_host(request) or not TOKEN.fullmatch(token):
            return None
        row = db.execute("select * from web_session where hash=?", (digest(token),)).fetchone()
        if not row:
            return None
        if time.time() - row["created"] >= self.session_ttl:
            with db:
                db.execute("delete from web_session where hash=?", (row["hash"],))
            return None
        return row

    def csrf_ok(self, session, sent):
        return bool(sent) and hmac.compare_digest(sent.encode("utf-8", "replace"), session["csrf"].encode())

    # ---- the link
    def ask_for_link(self, email, peer):
        """Does everything in a thread of its own, the owner's address or not, so that the answer to the
        browser is the same and takes the same time."""
        t = threading.Thread(target=self._link, args=(email.strip().lower()[:254], peer), daemon=True)
        _threads[:] = [x for x in _threads if x.is_alive()] + [t]
        t.start()

    def _link(self, email, peer):
        """Only the owner's address does anything, so strangers cannot use up a limit that would keep him out.
        While a link is unused and young, asking again sends nothing and leaves it good: nobody can cancel it."""
        if not hmac.compare_digest(email.encode("utf-8", "replace"), self.owner.encode()):
            return
        token, now = secrets.token_urlsafe(32), time.time()
        try:
            with contextlib.closing(store.connect()) as db:
                with db:
                    db.execute("delete from web_login_token where used is not null or expires<=?", (now,))
                    fresh = db.execute("insert into web_login_token select ?,?,?,null where not exists(select 1 from web_login_token)",
                                       (digest(token), now, now + self.link_ttl)).rowcount
                if not fresh:
                    return
                try:
                    if self.sending.hit(peer):
                        raise TooMany()
                    self.send(token)
                except Exception:
                    with db:
                        db.execute("delete from web_login_token where hash=?", (digest(token),))
                    raise
        except Exception as e:      # the type only: an SMTP error may repeat the address
            print(f"sign-in mail not sent: {type(e).__name__}", file=sys.stderr)

    def send(self, token):
        host = urllib.parse.urlsplit(self.origin).netloc
        msg = EmailMessage()
        msg["To"], msg["From"] = self.owner, self.smtp.get("from", "papilio@localhost")
        msg["Subject"], msg["Date"] = f"Sign in to {host}", formatdate(usegmt=True)
        msg.set_content(f"Open this link and press \"Sign in\":\n{self.origin}/login/confirm?t={token}\n\n"
                        f"It works once, for {self.link_ttl // 60} minutes. If you did not ask for it, do nothing.\n")
        if self.transport == "memory":
            MAILBOX.append(msg)
        elif self.transport == "file":      # local development: a file only this user can read, never the log
            box = paths.HOME / "outbox"
            box.mkdir(mode=0o700, parents=True, exist_ok=True)
            out = box / f"{int(time.time())}-{secrets.token_hex(4)}.eml"
            out.touch(mode=0o600)
            out.write_bytes(bytes(msg))
        else:
            self._smtp(msg)

    def _smtp(self, msg):
        c, ctx = self.smtp, ssl.create_default_context()
        if c["tls"] == "tls":
            server = smtplib.SMTP_SSL(c["host"], c["port"], timeout=15, context=ctx)
        else:
            server = smtplib.SMTP(c["host"], c["port"], timeout=15)
        with server as s:
            if c["tls"] == "starttls":
                s.starttls(context=ctx)
            if c["user"]:
                s.login(c["user"], c["password"])
            s.send_message(msg)

    # ---- the session
    def sign_in(self, db, token, old=""):
        """Use a link once. (session cookie value) or None."""
        now = time.time()
        with db:
            if db.execute("update web_login_token set used=? where hash=? and used is null and expires>?",
                          (now, digest(token), now)).rowcount != 1:
                return None
            sid = secrets.token_urlsafe(32)
            db.execute("delete from web_login_token where expires<?", (now,))
            db.execute("delete from web_session where created<=? or hash=?", (now - self.session_ttl, digest(old)))
            db.execute("insert into web_session values(?,?,?)", (digest(sid), secrets.token_urlsafe(32), now))
        return sid


def join_mail(timeout=10):
    for t in list(_threads):
        t.join(timeout)


def load(env, port):
    """The web settings, or None when the web side is off."""
    origin = (env.get("PAPILIO_WEB_ORIGIN") or "").strip().lower().rstrip("/")
    dev = env.get("PAPILIO_WEB_DEV") == "1"
    if not origin and not dev:
        if env.get("PAPILIO_OWNER_EMAIL") or env.get("PAPILIO_SMTP_HOST"):
            print("web sign-in is off: PAPILIO_WEB_ORIGIN is not set", file=sys.stderr)
        return None
    if origin:
        p = urllib.parse.urlsplit(origin)
        if p.scheme not in ("https", "http") or not HOST.fullmatch(p.netloc) or p.path or p.query or p.fragment \
                or (p.scheme == "http" and not (dev and p.netloc.rsplit(":", 1)[0] in LOOPBACK)):
            raise ConfigError("PAPILIO_WEB_ORIGIN must be https://host[:port] with nothing after it")
        secure = p.scheme == "https"
        hosts = {p.netloc}
    else:
        origin, secure = f"http://127.0.0.1:{port}", False
        hosts = {f"{h}:{port}" for h in LOOPBACK}
    origins = {("https://" if secure else "http://") + h for h in hosts}

    owner = (env.get("PAPILIO_OWNER_EMAIL") or "").strip().lower()
    if not EMAIL.fullmatch(owner):
        raise ConfigError("PAPILIO_OWNER_EMAIL must be the one address that may sign in")
    transport = (env.get("PAPILIO_MAIL_TRANSPORT") or ("smtp" if secure else "file")).lower()
    if transport not in ("smtp", "file", "memory"):
        raise ConfigError("PAPILIO_MAIL_TRANSPORT must be smtp, file or memory")
    if secure and transport != "smtp":
        raise ConfigError("an https web origin needs PAPILIO_MAIL_TRANSPORT=smtp")
    smtp = {}
    if transport == "smtp":
        smtp = {"host": env.get("PAPILIO_SMTP_HOST"), "from": env.get("PAPILIO_SMTP_FROM"),
                "port": _int(env, "PAPILIO_SMTP_PORT", 587, 1, 65535),
                "tls": (env.get("PAPILIO_SMTP_TLS") or "starttls").lower(),
                "user": env.get("PAPILIO_SMTP_USER") or "", "password": env.get("PAPILIO_SMTP_PASSWORD") or ""}
        if not smtp["host"] or not smtp["from"]:
            raise ConfigError("PAPILIO_SMTP_HOST and PAPILIO_SMTP_FROM are needed to send the sign-in link")
        if smtp["tls"] not in ("starttls", "tls"):
            raise ConfigError("PAPILIO_SMTP_TLS must be starttls or tls (no plain SMTP)")
    return Web(origin=origin, hosts=frozenset(hosts), origins=frozenset(origins), secure=secure, owner=owner,
               transport=transport, smtp=smtp,
               link_ttl=_int(env, "PAPILIO_LINK_TTL", 900, 60, 3600),
               session_ttl=_int(env, "PAPILIO_SESSION_TTL", 7 * 86400, 60, 90 * 86400),
               login_max_ip=_int(env, "PAPILIO_LOGIN_MAX_PER_IP", 3, 1, 1000),
               login_max_all=_int(env, "PAPILIO_LOGIN_MAX_GLOBAL", 10, 1, 100_000),
               login_window=_int(env, "PAPILIO_LOGIN_WINDOW", 900, 1, 86400))
