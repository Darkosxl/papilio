"""Pictures: fetched once, made small, stored under the hash of their content."""
import hashlib, html, io, json, re, subprocess, tempfile, threading
from pathlib import Path
from PIL import Image
from . import net, paths

WIDE = 1400
Image.MAX_IMAGE_PIXELS = 60_000_000


def keep(data):
    """bytes of a picture -> {src, w, h}, or None when it is not one worth showing."""
    try:
        im = Image.open(io.BytesIO(data))
        if im.width < 60 or im.height < 40:
            return None
        moving = getattr(im, "is_animated", False)
        if moving and im.format == "GIF" and len(data) < 4_000_000:
            ext, out, size = "gif", data, im.size
        else:
            im = im.convert("RGBA")
            page = Image.new("RGB", im.size, "white")   # drawings are made for white paper
            page.paste(im, mask=im.getchannel("A"))
            if page.width > WIDE:
                page = page.resize((WIDE, round(page.height * WIDE / page.width)), Image.LANCZOS)
            buf = io.BytesIO()
            page.save(buf, "WEBP", quality=84, method=4)
            ext, out, size = "webp", buf.getvalue(), page.size
    except (OSError, ValueError, Image.DecompressionBombError, SyntaxError):
        return None
    name = f"{hashlib.sha256(out).hexdigest()[:24]}.{ext}"
    path = paths.MEDIA / name
    if not path.exists():
        path.write_bytes(out)
    return {"src": f"/v1/media/{name}", "w": size[0], "h": size[1]}


def fetch(url):
    try:
        data, kind, _ = net.get(url, limit=25_000_000, proxy=False)
    except net.Unreachable as e:
        print("   picture left out:", str(e)[:140], flush=True)
        return None
    if "svg" in kind or data[:300].lstrip().startswith((b"<svg", b"<?xml")):
        return draw(data.decode("utf-8", "replace"))
    return keep(data)


LOCKED = ("<!doctype html><meta charset=utf-8><meta http-equiv=Content-Security-Policy content=\"default-src 'none'; "
          "style-src 'unsafe-inline'; font-src data:; img-src data:{more}\"><style>body{{margin:12px;background:#fff;font:14px serif}}"
          "svg{{overflow:visible;max-width:1000px;height:auto}}</style>")
MERMAID = Path(__file__).parent / "vendor/mermaid.min.js"
_one = threading.Semaphore(1)       # browser at a time


def _browser(d, *more):
    return subprocess.run(["chromium", "--headless", "--disable-gpu", "--hide-scrollbars", "--no-first-run", f"--user-data-dir={d}/p",
                           "--force-device-scale-factor=2", "--window-size=1024,1400", "--host-resolver-rules=MAP * ~NOTFOUND",
                           *more, f"file://{d}/a.html"], capture_output=True, text=True, timeout=60).stdout


def draw(svg):
    """An SVG drawing, photographed by a browser that may load nothing and run nothing."""
    svg = re.sub(r"(?i)<(?=meta)", "&lt;", svg)     # the page's policy does not stop a refresh, and that could lead to a file of this machine
    return _photo(LOCKED.format(more="") + svg)[0]


def mermaid(source):
    """(picture, None), or (None, why it does not draw). Only the library's own script may run."""
    library, code = MERMAID.read_text().replace("</script", "<\\/script"), json.dumps(source).replace("<", "\\u003c")
    return _photo(LOCKED.format(more="; script-src 'nonce-m'") + f"""<body><script nonce=m>{library}</script><script nonce=m>
        mermaid.initialize({{startOnLoad: false, securityLevel: 'strict', theme: 'neutral', fontFamily: 'serif', flowchart: {{useMaxWidth: false}}}});
        mermaid.render('g', {code}).then(r => document.body.innerHTML = r.svg, e => {{
          document.body.innerHTML = '<pre id=wrong hidden></pre>'; document.getElementById('wrong').textContent = e.message; }});</script>""",
                  "--virtual-time-budget=8000")


def _photo(page, *more):
    with _one, tempfile.TemporaryDirectory(dir=paths.HOME) as d:
        (Path(d) / "a.html").write_text(page)
        try:
            _browser(d, *more, f"--screenshot={d}/a.png")
            im = Image.open(f"{d}/a.png").convert("RGB")
            box = Image.eval(im.convert("L"), lambda v: 255 if v < 250 else 0).getbbox()
            if not box or box[2] - box[0] < 80:
                said = re.search(r'id="wrong"[^>]*>(.*?)</pre>', _browser(d, *more, "--dump-dom"), re.S) if more else None
                return None, html.unescape(said[1])[:400] if said else "nothing can be seen"
        except (OSError, subprocess.TimeoutExpired):
            return None, "the drawing program failed"
        im = im.crop((max(0, box[0] - 16), max(0, box[1] - 16), box[2] + 16, box[3] + 16))
        buf = io.BytesIO()
        im.save(buf, "PNG")
        return keep(buf.getvalue()), None
