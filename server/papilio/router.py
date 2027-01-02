"""OpenRouter, for the lessons. The key is OPENROUTER_API_KEY in the environment, or stays in a vault:
PAPILIO_VAULT names a command that lists key names and runs a program with one (`<vault> run NAME -- program`).
With a vault the key never enters the server: each call runs this file as a small helper that has it, and the
answer comes back over a private socket. Nothing here logs or returns the key."""
import json, os, shlex, socket, subprocess, sys, tempfile, threading, time
from pathlib import Path
import httpx

URL, NAME = os.environ.get("PAPILIO_LEARN_URL", "https://openrouter.ai/api/v1"), "OPENROUTER_API_KEY"
MODEL = os.environ.get("PAPILIO_LEARN", "moonshotai/kimi-k3.2-flash")
LONGEST = 240       # seconds for one call
_there, _bits = (0, False), (0, None)


class Trouble(Exception):
    """str(): plain words for the reader."""


def _vault():
    return shlex.split(os.environ.get("PAPILIO_VAULT", ""))


def ready():
    """Is there a key? Looked up again every few seconds, so a new one counts at once."""
    global _there
    if os.environ.get(NAME):
        return True
    if _vault() and time.monotonic() > _there[0]:
        try:
            names = subprocess.run(_vault(), capture_output=True, text=True, timeout=10).stdout
        except (OSError, subprocess.TimeoutExpired):
            names = ""
        _there = time.monotonic() + 5, any(line.split()[:1] == [NAME] for line in names.splitlines())
    return _there[1]


def precision():
    """FP8 as soon as a host says it has it. Until one does: hosts that do not say, and never one known to run fewer bits."""
    global _bits
    if time.monotonic() > _bits[0] or not _bits[1]:
        try:
            hosts = httpx.get(f"{URL}/models/{MODEL}/endpoints", timeout=10).json()["data"]["endpoints"]
            said = {h.get("quantization") for h in hosts}
            _bits = time.monotonic() + 3600, ["fp8"] if said & {"fp8", "mxfp8"} else ["fp8", "unknown"]
        except (httpx.HTTPError, KeyError, ValueError):
            return ["fp8", "unknown"]
    return _bits[1]


def call(messages, tools=None, effort="medium", longest=12_000):
    """Yields bits of text, last {"message", "sources", "tokens"}: the message as it must be given back later."""
    body = {"model": MODEL, "messages": messages, "stream": True, "stream_options": {"include_usage": True}, "max_tokens": longest,
            "reasoning": {"effort": effort}, "provider": {"quantizations": precision(), "sort": "throughput"}, **({"tools": tools} if tools else {})}
    text, thought, calls, sources, tokens = "", "", {}, {}, 0
    for e in _events(body):
        if e.get("error"):
            raise Trouble(_plain(e["error"].get("code")))
        tokens = (e.get("usage") or {}).get("total_tokens") or tokens
        for c in e.get("choices") or []:
            d = c.get("delta") or {}
            thought += d.get("reasoning") or ""
            for a in d.get("annotations") or []:
                u = a.get("url_citation") or {}
                if str(u.get("url", "")).startswith(("http://", "https://")):
                    sources[u["url"]] = str(u.get("title") or u["url"])[:200]
            for t in d.get("tool_calls") or []:
                one = calls.setdefault(t.get("index", 0), {"id": "", "type": "function", "function": {"name": "", "arguments": ""}})
                one["id"] = t.get("id") or one["id"]
                for k in ("name", "arguments"):
                    one["function"][k] += (t.get("function") or {}).get(k) or ""
            if d.get("content"):
                text += d["content"]
                yield d["content"]
    if not text.strip() and not calls:
        raise Trouble(_plain(None))
    message = {"role": "assistant", "content": text, **({"reasoning": thought} if thought else {}), **({"tool_calls": [calls[i] for i in sorted(calls)]} if calls else {})}
    yield {"message": message, "sources": [{"title": t, "url": u} for u, t in sources.items()], "tokens": tokens}


def _plain(code):
    return {401: "OpenRouter does not accept the key. Look at it in the vault.", 402: "The OpenRouter account has no credit left.",
            403: "OpenRouter does not accept the key. Look at it in the vault.", 429: "The teacher is asked too much just now. Try again in a minute."
            }.get(code, "The teacher does not answer just now. Try again.")


def _events(body):
    for line in _talk(os.environ[NAME], body) if os.environ.get(NAME) else _by_helper(body):
        yield json.loads(line)


def _talk(key, body):
    """The stream's JSON objects, one string each; a failure is one too."""
    try:
        with httpx.stream("POST", f"{URL}/chat/completions", json=body, timeout=httpx.Timeout(90, connect=15), headers={"Authorization": f"Bearer {key}"}) as r:
            if r.status_code != 200:
                yield json.dumps({"error": {"code": r.status_code}})
                return
            for line in r.iter_lines():
                if line.startswith("data: ") and line != "data: [DONE]":
                    yield line[6:]
    except httpx.HTTPError:
        yield json.dumps({"error": {"code": 0}})


def _by_helper(body):
    with tempfile.TemporaryDirectory(prefix="papilio-") as d, socket.socket(socket.AF_UNIX) as s:       # the folder is ours alone (0700)
        s.bind(f"{d}/s")
        s.listen(1)
        s.settimeout(20)
        p = subprocess.Popen([*_vault(), "run", NAME, "--", sys.executable, "-m", "papilio.router", f"{d}/s"], cwd=Path(__file__).resolve().parents[1],
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        end = threading.Timer(LONGEST, p.kill)
        end.start()
        try:
            c, _ = s.accept()
            with c, c.makefile("rwb") as f:
                c.settimeout(LONGEST)
                f.write(json.dumps(body).encode() + b"\n")
                f.flush()
                whole = False
                for line in f:
                    if line == b"\n":
                        whole = True
                        break
                    yield line
                if not whole:
                    yield '{"error": {"code": 0}}'
        except OSError:
            yield '{"error": {"code": 0}}'
        finally:
            end.cancel()
            p.kill()
            p.wait()


def helper(path):
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(path)
        with s.makefile("rwb") as f:
            for line in _talk(os.environ[NAME], json.loads(f.readline())):
                f.write(line.encode() + b"\n")
                f.flush()
            f.write(b"\n")
            f.flush()


if __name__ == "__main__":
    helper(sys.argv[1])
