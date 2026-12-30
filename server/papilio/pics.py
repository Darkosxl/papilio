"""Pictures: fetched once, made small, stored under the hash of their content."""
import hashlib, io, subprocess, tempfile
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


def draw(svg):
    """An SVG drawing, photographed by a browser that may load nothing and run nothing."""
    page = ("<!doctype html><meta charset=utf-8><meta http-equiv=Content-Security-Policy content=\"default-src 'none'; "
            "style-src 'unsafe-inline'; font-src data:; img-src data:\"><style>body{margin:12px;background:#fff;font:14px serif}"
            "svg{overflow:visible;max-width:1000px;height:auto}</style>" + svg)
    with tempfile.TemporaryDirectory(dir=paths.HOME) as d:
        (Path(d) / "a.html").write_text(page)
        try:
            subprocess.run(["chromium", "--headless", "--disable-gpu", "--hide-scrollbars", "--no-first-run",
                            f"--user-data-dir={d}/p", "--force-device-scale-factor=2", "--window-size=1024,1400",
                            "--host-resolver-rules=MAP * ~NOTFOUND", f"--screenshot={d}/a.png", f"file://{d}/a.html"],
                           capture_output=True, timeout=60)
            im = Image.open(f"{d}/a.png").convert("RGB")
        except (OSError, subprocess.TimeoutExpired):
            return None
        box = Image.eval(im.convert("L"), lambda v: 255 if v < 250 else 0).getbbox()
        if not box or box[2] - box[0] < 80:
            return None
        im = im.crop((max(0, box[0] - 16), max(0, box[1] - 16), box[2] + 16, box[3] + 16))
        buf = io.BytesIO()
        im.save(buf, "PNG")
        return keep(buf.getvalue())
