import json
import pytest
from papilio import learn, markdown, pics, router
from test_api import api  # noqa: F401
from test_web import HERE, place, sign_in, web  # noqa: F401

PICTURE = {"src": "/v1/media/" + "a" * 24 + ".webp", "w": 300, "h": 200}


def tool(name, id="c1", **args):
    return {"id": id, "type": "function", "function": {"name": name, "arguments": json.dumps(args)}}


QUIZ = dict(question="What pulls the tides, $F$?", options=[{"value": "moon", "label": "The moon"}, {"value": "wind", "label": "The wind"}],
            correct=["moon"], explanation="Its pull *differs* across the earth. SECRET")


@pytest.fixture
def teacher(monkeypatch):
    """Says the next of `says`: (text, tool calls), or an exception."""
    t = type("T", (), {"says": [], "heard": []})()

    def call(messages, tools=None, **_):
        t.heard.append(json.loads(json.dumps(messages)))
        now = t.says.pop(0)
        if isinstance(now, Exception):
            yield "half a "
            raise now
        text, calls = now
        yield from (text[i:i + 5] for i in range(0, len(text), 5))
        yield {"message": {"role": "assistant", "content": text, "reasoning": "hm", **({"tool_calls": calls} if calls else {})}, "sources": [{"title": "T", "url": "https://example.org"}], "tokens": 10}
    monkeypatch.setattr(router, "call", call)
    monkeypatch.setattr(router, "ready", lambda: True)
    monkeypatch.setattr(pics, "mermaid", lambda s: (PICTURE, None))
    return t


def lines(r):
    assert r.status_code == 200, r.text
    return [json.loads(x) for x in r.text.splitlines()]


def begin(api, id="lesson-01", topic="Tides", **k):
    return api.post("/v1/learn", json={"id": id, "topic": topic, **k})


def go(api, after, id="lesson-01", **k):
    return api.post(f"/v1/learn/{id}", json={"after": after, **k})


def test_a_quiz_is_marked_and_hides_its_answer_until_then(api, teacher):
    teacher.says = [("First a question.", [tool("quiz", **QUIZ)]), ("Well done.", None)]
    got = lines(begin(api))
    assert "".join(x.get("text", "") for x in got) == "First a question." and got[-1]["done"]
    lesson = got[-1]["lesson"]
    assert lesson["state"] == "card" and [i["kind"] for i in lesson["items"]] == ["reader", "teacher", "quiz"]
    for path in ("/v1/learn/lesson-01", "/v1/learn", "/v1/learn/lesson-01/log"):
        body = api.get(path).text
        assert "SECRET" not in body and '"correct"' not in body
    assert go(api, 3, text="hello").status_code == 400 and go(api, 3, picked=["sun"]).status_code == 400 and go(api, 3, picked=["moon", "wind"]).status_code == 400
    assert go(api, 2, picked=["moon"]).json()["error"]["code"] == "moved"
    got = lines(go(api, 3, picked=["moon"], note="a guess"))
    card = got[0]["item"]
    assert card["n"] == 2 and card["answer"]["right"] and card["answer"]["correct"] == ["moon"] and card["answer"]["note"] == "a guess"
    told = teacher.heard[1][-1]
    assert told["role"] == "tool" and told["tool_call_id"] == "c1" and "Right." in told["content"] and "a guess" in told["content"]
    assert teacher.heard[1][-2]["reasoning"] == "hm"
    assert got[-1]["lesson"]["state"] == "reader" and go(api, 3, picked=["wind"]).status_code == 409
    log = api.get("/v1/learn/lesson-01/log").text
    assert "✓ Right" in log and "- [x] The moon" in log and "SECRET" in log and log.startswith("# Tides")
    assert learn.used(api.db) == 20


def test_not_knowing_is_an_answer_and_a_wish_needs_words(api, teacher):
    teacher.says = [("", [tool("quiz", **QUIZ)]), ("", [tool("ask_user_question", "c2", question="What for?")]), ("Fine.", None)]
    begin(api)
    assert lines(go(api, 2, picked=[]))[0]["item"]["answer"]["right"] is False and "don't know" in teacher.heard[1][-1]["content"]
    assert go(api, 3, picked=[]).status_code == 400
    assert lines(go(api, 3, picked=[], note="sailing"))[-1]["lesson"]["state"] == "reader"


def test_a_broken_call_goes_back_to_the_teacher(api, teacher):
    bad = tool("quiz", **{**QUIZ, "correct": ["sun"]})
    torn = {"id": "c3", "type": "function", "function": {"name": "quiz", "arguments": '{"question'}}
    teacher.says = [("", [bad]), ("", [torn]), ("Plain words.", None)]
    assert [i["kind"] for i in lines(begin(api))[-1]["lesson"]["items"]] == ["reader", "teacher"]
    assert "Not done" in teacher.heard[1][-1]["content"] and teacher.heard[2][-2]["tool_calls"][0]["function"]["arguments"] == "{}"


def test_a_lesson_that_broke_off_goes_on(api, teacher):
    teacher.says = [router.Trouble("No credit."), ("Here we go.", None)]
    got = lines(begin(api))
    assert got[-1] == {"error": {"code": "no_model", "message": "No credit."}}
    assert api.get("/v1/learn/lesson-01").json()["state"] == "stopped"
    assert lines(begin(api))[-1]["lesson"]["state"] == "stopped" and len(teacher.heard) == 1       # the same id starts nothing
    assert lines(go(api, 1, again=True))[-1]["lesson"]["state"] == "reader"


def test_research_and_the_map(api, teacher):
    teacher.says = [("", [tool("research", question="Tides?")]), ("Summary: yes", None), ('The plan:\n\n```mermaid\ngraph TD\nA["x"]\n```', None)]
    items = lines(begin(api))[-1]["lesson"]["items"]
    assert [i["kind"] for i in items] == ["reader", "checked", "teacher"] and items[1]["sources"] == [{"title": "T", "url": "https://example.org"}]
    assert items[2]["blocks"][1] == {"b": "fig", "images": [{**PICTURE, "alt": "Diagram"}]}
    assert api.db.execute("select piece from media").fetchone()[0] == "lesson-01"       # so the night leaves it
    assert "Summary: yes" in teacher.heard[2][-1]["content"]


def test_grounded_in_an_article(api, teacher):
    teacher.says = [("Hello.", None)]
    got = lines(begin(api, topic="", piece="piece-0"))[-1]["lesson"]
    assert got["piece"] == "piece-0" and got["title"] == got["piece_title"] == "T0"
    assert "<text>\nT0\n\nhi\n</text>" in teacher.heard[0][0]["content"]
    assert begin(api, id="lesson-02", piece="nothing").status_code == 404


def test_without_a_key_it_says_so(api, monkeypatch):
    monkeypatch.delenv(router.NAME, raising=False)
    monkeypatch.delenv("PAPILIO_VAULT", raising=False)
    got = api.get("/v1/learn").json()
    assert got == {"ready": False, "note": learn.NO_KEY, "lessons": []}
    assert begin(api).status_code == 503


def test_a_key_in_the_vault_counts_at_once(monkeypatch, tmp_path):
    vault = tmp_path / "vault"
    vault.write_text("#!/bin/sh\necho 'OTHER_KEY  x'\n")
    vault.chmod(0o700)
    monkeypatch.delenv(router.NAME, raising=False)
    monkeypatch.setenv("PAPILIO_VAULT", str(vault))
    monkeypatch.setattr(router, "_there", (0, False))
    assert not router.ready()
    vault.write_text("#!/bin/sh\necho 'OPENROUTER_API_KEY  for lessons'\n")
    monkeypatch.setattr(router, "_there", (0, False))
    assert router.ready()


def test_the_helper_streams_over_its_socket(monkeypatch, tmp_path):
    """A stand-in vault gives a key and a helper that says back what it was sent."""
    vault = tmp_path / "vault"
    vault.write_text("""#!/usr/bin/env python3
import json, socket, sys
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[-1]); f = s.makefile("rwb")
body = json.loads(f.readline())
assert not any("4" in q for q in body["provider"]["quantizations"]) and body["provider"]["order"]
f.write(json.dumps({"choices": [{"delta": {"content": body["messages"][0]["content"]}}]}).encode() + b"\\n\\n"); f.flush()
""")
    vault.chmod(0o700)
    monkeypatch.delenv(router.NAME, raising=False)
    monkeypatch.setenv("PAPILIO_VAULT", str(vault))
    out = list(router.call([{"role": "user", "content": "echo"}]))
    assert out[0] == "echo" and out[1]["message"]["content"] == "echo"


def test_a_browser_needs_sign_in_and_csrf(web, teacher):
    for path in ("/v1/learn", "/v1/learn/x", "/v1/learn/x/live", "/v1/learn/x/log"):
        assert web.get(path).status_code == 401
    assert web.get("/learn").status_code == 302 and begin(web).status_code == 401
    csrf = sign_in(web)
    assert web.get("/learn").status_code == 200
    teacher.says = [("Hi.", None)]
    assert web.post("/v1/learn", json={"id": "lesson-01", "topic": "x"}, headers=HERE).status_code == 403
    assert web.post("/v1/learn", json={"id": "lesson-01", "topic": "x"}, headers={"x-csrf-token": csrf}).status_code == 403
    assert web.post("/v1/learn", json={"id": "lesson-01", "topic": "x"}, headers={**HERE, "x-csrf-token": csrf}).status_code == 200


def test_markdown_becomes_blocks():
    got = markdown.blocks("# A\n\nIt is **so** $x_1$, <b>no</b> [l](javascript:alert) [m](https://e.org).\n\n$$\ny^2\n$$\n\n1. one\n2. two\n\n| a | b |\n|---|---|\n| 1 | $z$ |\n\nCosts $5 and $6. \\(q\\)")
    assert [b["b"] for b in got] == ["h", "p", "math", "list", "table", "p"]
    assert {"t": "so", "b": True} in got[1]["t"] and {"tex": "x_1", "alt": "x_1"} in got[1]["t"] and {"t": "m", "href": "https://e.org"} in got[1]["t"]
    assert not any("javascript" in str(r.get("href")) for r in got[1]["t"]) and "<b>no</b>" in "".join(r.get("t", "") for r in got[1]["t"])
    assert got[2]["tex"] == "y^2" and got[4]["rows"][0][0]["head"] and got[4]["rows"][1][1]["t"][0]["tex"] == "z"
    assert got[5]["t"][0]["t"] == "Costs $5 and $6. " and got[5]["t"][1]["tex"] == "q"


def test_a_drawing_cannot_steer_the_browser(monkeypatch):
    pages = []
    monkeypatch.setattr(pics, "_photo", lambda page, *more: pages.append(page) or (PICTURE, None))
    for tag in ("meta", "META", "mEtA"):
        pics.draw(f'<svg><foreignObject><{tag} http-equiv="refresh" content="0;url=file:///etc/hostname"></{tag}></foreignObject><text>kept</text></svg>')
        page = pages[-1].removeprefix(pics.LOCKED.format(more=""))
        assert "<meta" not in page.lower() and "<text>kept</text>" in page
