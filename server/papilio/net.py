"""Polite, careful fetching: one request at a time per site, never into this machine's own network."""
import ipaddress, re, socket, subprocess, time
from urllib.parse import urljoin, urlsplit
import httpx

AGENT = "papilio-reader/1.0"
DELAY = {"export.arxiv.org": 3.2, "arxiv.org": 3.2}
_last = {}
_client = httpx.Client(headers={"User-Agent": AGENT}, timeout=45, follow_redirects=False)


class Unreachable(Exception):
    pass


def public(url):
    """Pages are strangers' text: an address inside them may not lead to our own services."""
    u = urlsplit(url)
    if u.scheme not in ("http", "https") or not u.hostname or u.port not in (None, 80, 443):
        return False
    try:
        found = {i[4][0] for i in socket.getaddrinfo(u.hostname, None)}
    except OSError:
        return False
    return bool(found) and all(ipaddress.ip_address(a).is_global for a in found)


def get(url, limit=40_000_000, proxy=True):
    """(bytes, content type, final url). Raises Unreachable."""
    err = None
    for attempt in range(3):
        try:
            return _once(url, limit)
        except (httpx.HTTPError, Unreachable) as e:
            err = e
            if re.search(r"HTTP 4(0[0134]|10)|not public|too big", str(e)):
                break
            time.sleep(4 * (attempt + 1))
    if proxy and "404" not in str(err) and "not public" not in str(err) and public(url):
        p = subprocess.run(["proxyfetch", url], capture_output=True, timeout=120)
        if p.returncode == 0 and p.stdout and b"200" in p.stderr and len(p.stdout) <= limit:
            return p.stdout, "", url
    raise Unreachable(f"{url}: {err}")


def _once(url, limit):
    for _ in range(6):
        if not public(url):
            raise Unreachable("not public")
        host = urlsplit(url).hostname
        time.sleep(max(0, DELAY.get(host, 1.0) - (time.time() - _last.get(host, 0))))
        try:
            with _client.stream("GET", url) as r:
                if r.is_redirect:
                    url = urljoin(url, r.headers["location"])
                    continue
                if r.status_code != 200:
                    raise Unreachable(f"HTTP {r.status_code}")
                data = bytearray()
                for part in r.iter_bytes():
                    data += part
                    if len(data) > limit:
                        raise Unreachable("too big")
                return bytes(data), r.headers.get("content-type", ""), url
        finally:
            _last[host] = time.time()
    raise Unreachable("too many redirects")
