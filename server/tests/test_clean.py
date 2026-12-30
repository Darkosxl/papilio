from papilio import clean, fulltext, net


def do(html, **k):
    return clean.clean(clean.soup(f"<div>{html}</div>"), "https://a.org/x", **k)


def test_old_page_with_line_breaks():
    assert do("June 2025<br><br>One  <i>two</i>\nthree<br /><br />Four") == [
        {"b": "p", "t": [{"t": "June 2025"}]}, {"b": "p", "t": [{"t": "One "}, {"t": "two", "i": True}, {"t": " three"}]}, {"b": "p", "t": [{"t": "Four"}]}]


def test_nothing_active_gets_through():
    b = do('<script>x()</script><p onclick="x()">a <a href="javascript:x()">b</a> <a href="/c">c</a></p><iframe src="/"></iframe><style>p{}</style>')
    assert b == [{"b": "p", "t": [{"t": "a b "}, {"t": "c", "href": "https://a.org/c"}]}]


def test_formula_inline_and_fraction():
    b = do('<p>so <math alttext="\\frac{a+b}{2}"><mfrac><mrow><mi>a</mi><mo>+</mo><mi>b</mi></mrow><mn>2</mn></mfrac></math> it is</p>')
    assert b[0]["t"][1] == {"tex": "\\frac{a+b}{2}", "alt": "(a+b)/2"}


def test_dollars_are_money_unless_the_page_writes_formulas():
    assert do("<p>from $5 to $6 a day</p>", tex=True)[0]["t"] == [{"t": "from $5 to $6 a day"}]
    assert do("<p>let $x_i$ be</p>", tex=True)[0]["t"][1] == {"tex": "x_i", "alt": "x_i"}
    assert do("<p>let $x_i$ be</p>")[0]["t"] == [{"t": "let $x_i$ be"}]


def test_nested_list_and_layout_table():
    b = do("<table><tr><td><p>in a box</p></td></tr></table><ul><li>a<ul><li>b</li></ul></li></ul>")
    assert b[0] == {"b": "p", "t": [{"t": "in a box"}]}
    assert b[1]["items"][0][1]["items"] == [[{"b": "p", "t": [{"t": "b"}]}]]


def test_own_network_is_out_of_reach():
    for u in ("http://127.0.0.1/", "http://localhost/", "http://169.254.169.254/latest", "http://[::1]/", "http://10.0.0.1/", "file:///etc/passwd", "https://example.org:8787/"):
        assert not net.public(u), u


def test_theorem_runs_into_its_sentence():
    p = '<div class="ltx_para"><p class="ltx_p">%s</p></div>'
    b = do('<div class="ltx_theorem"><h6 class="ltx_title ltx_title_theorem">Theorem 2.</h6>' + p % "It holds." + p % "Always." + "</div>")
    assert [clean.plain(x["t"]) for x in b] == ["Theorem 2. It holds.", "Always."]
    assert do('<div class="ltx_theorem"><h6 class="ltx_title_theorem">Theorem 3.</h6><blockquote>q</blockquote></div>')[1]["b"] == "quote"


def test_a_paper_ends_with_its_last_thought_not_with_portraits():
    P = lambda t, **k: {"b": "p", "t": [{"t": t, **k}]}
    face, notes = {"b": "fig", "images": [{"src": "x", "w": 1, "h": 1}]}, {"b": "notes", "items": []}
    life = P("Ann Lee received the B.S. degree in physics from MIT.", b=True)
    assert fulltext.tailless([P("End."), face, life, face, life, notes]) == [P("End."), notes]
    assert fulltext.tailless([P("End."), face]) == [P("End."), face]


def test_broken_addresses_cost_only_the_link():
    assert do('<p>a <a href="http://[1/x">b</a> <a href="http://a:b/">c</a><img src="http://[2"></p>', picture=lambda u: 1 / 0) == [
        {"b": "p", "t": [{"t": "a b c"}]}]


def test_drawings_and_stacked_cells_of_arxiv():
    pic = lambda u: {"src": u, "w": 1, "h": 1}
    b = do('<figure class="ltx_figure"><object class="ltx_graphics" data="x/fig1.svg" type="image/svg+xml" width="476" height="200"></object></figure>', picture=pic)
    assert b[0]["images"][0]["src"] == "https://a.org/x/fig1.svg"
    cell = '<td class="ltx_td"><table class="ltx_tabular"><tr class="ltx_tr"><td class="ltx_td">Mean</td></tr><tr class="ltx_tr"><td class="ltx_td">risk</td></tr></table></td>'
    b = do(f'<table class="ltx_tabular"><tr class="ltx_tr"><td class="ltx_td">Policy</td>{cell}</tr></table>')
    assert [clean.plain(c["t"]) for c in b[0]["rows"][0]] == ["Policy", "Mean risk"]


def test_a_thread_keeps_its_names_and_a_page_its_pictures():
    post = lambda n, t: f'<div class="crawler-post"><span itemprop="name">{n}</span><div class="post"><p>{t}</p></div></div>'
    page = '<html><head><meta name="generator" content="Discourse 3"></head><body>' + post("ann", "hello " * 150) + post("bo", "yes " * 100) + "</body></html>"
    t = fulltext.blog(page.encode(), {"url": "https://f.org/t/1", "title": "T"}, "f.org", {})
    assert [clean.plain(x["t"]) for x in t.blocks if x["b"] == "h"] == ["ann", "bo"]
    p = "".join(f"<p>{'word ' * 40}{i}.</p><fieldset><img src='/{i}.png'></fieldset>" for i in range(8))
    t = fulltext.blog(f"<html><body><nav>menu</nav><main>{p}</main></body></html>".encode(), {"url": "https://b.org/x", "title": "T"}, "b.org",
                      {"picture": lambda u: {"src": u, "w": 1, "h": 1}})
    assert sum(x["b"] == "fig" for x in t.blocks) == 8


def test_credits_and_doubles_go():
    F, P = {"b": "fig", "images": [{"src": "a"}]}, lambda t: {"b": "p", "t": [{"t": t}]}
    long = P("Copyright: this sentence is about copyright and stays because it is one.")
    C = lambda t: {**F, "caption": [{"t": t}]}
    assert fulltext.tidy([C("Credit: Ann Lee"), C("Vines. Credit: Ann Lee")]) == [F, C("Vines.")]
    assert fulltext.tidy([F, P("Copyright"), P("Ann Lee"), P("Credit:"), P("Ann Lee"), F, long]) == [F, long]


def test_halves_of_a_figure_stay_together():
    half = lambda n, who: (f'<figure class="ltx_figure"><img src="{n}.png"><figcaption class="ltx_caption"><span class="ltx_tag">({n})</span> {who}</figcaption></figure>')
    b = do(f'<figure class="ltx_figure">{half("a", "Men")}{half("b", "Women")}<figcaption class="ltx_caption"><span class="ltx_tag">Figure 3. </span>Estimates.</figcaption></figure>',
           picture=lambda u: {"src": u, "w": 1, "h": 1})
    assert len(b) == 1 and b[0]["label"] == "Figure 3" and [i["alt"] for i in b[0]["images"]] == ["(a) Men", "(b) Women"]
    assert clean.plain(b[0]["caption"]) == "Estimates. (a) Men (b) Women"


def test_algorithms_keep_their_steps():
    assert clean.listing(["\n   \n\u2002if ready:\n", "\n \n\u2002\u2003 go\n", "\n\u2002\u2003\u2003 now", "\n\u2002end"]) == "if ready:\n  go\n    now\nend"
    assert clean.listing(["def f():", "    return 1"]) == "def f():\n    return 1"


def test_caption_beside_a_picture_and_doubled_commas():
    b = do('<img src="a.png"><div class="media-caption"><p>Left to right</p></div><p>Lee et al.,, 2021 say</p>', picture=lambda u: {"src": u, "w": 1, "h": 1})
    assert clean.plain(b[0]["caption"]) == "Left to right" and clean.plain(b[1]["t"]) == "Lee et al., 2021 say"


def test_date_and_author_come_from_the_page():
    ld = '{"@graph":[{"@type":"WebPage","datePublished":"2020-01-01"},{"@type":"BlogPosting","headline":"T","datePublished":"2026-07-21T10:00:00Z","author":[{"@type":"Person","name":"Ann Lee"},{"@type":"Organization","name":"Corp"}]}]}'
    assert fulltext.signed(clean.soup(f"<script type='application/ld+json'>{ld}</script><time datetime='2026-12-26'></time>")) == ("2026-07-21", ["Ann Lee"])
    assert fulltext.signed(clean.soup("<meta name=author content='Bo Li'><p>x</p>")) == (None, ["Bo Li"])
    assert fulltext.signed(clean.soup("<script type='application/ld+json'>{broken</script>")) == (None, [])
