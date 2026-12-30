from papilio import night, quote
from papilio.fulltext import Text, finish

P = lambda t, **k: {"b": "p", "t": [{"t": t, **k}]}


def test_sentences_and_abbreviations():
    s = quote.sentences("We follow J. Smith et al. in this. It cost 3.5 dollars, e.g. in May. Is it “so?” Yes.")
    assert s == ["We follow J. Smith et al. in this.", "It cost 3.5 dollars, e.g. in May.", "Is it “so?”", "Yes."]


def test_cuts_only_behind_a_clause():
    s = "Songbirds may see the magnetic field at night, but the light, as we show (here, too), is weak."
    assert [s[:n] for n in quote.cuts(s)] == ["Songbirds may see the magnetic field at night", "Songbirds may see the magnetic field at night, but the light"]


def test_only_whole_clean_sentences_are_offered():
    b = [P("Short one."), {"b": "p", "t": [{"t": "The rate is "}, {"tex": "x", "alt": "x"}, {"t": " in every case we have seen."}]},
         P("As others found [12] this is a common thing."), P("What should an essay really be about?"), P("a fragment that starts in the middle of it.")]
    assert quote.choices(None, b) == ["What should an essay really be about?"]


def test_word_for_word_or_not_at_all():
    b = [P("Many people would say persuasive. That is wrong.")]
    assert quote.stands_in("Many people would say persuasive.", None, b)
    assert not quote.stands_in("Many people would say it is persuasive.", None, b)
    assert quote.stands_in("Pairs — and more of them.", "Pairs --- and more of them.", []) is True
    assert quote.stands_in("Pairs, and more of them.", "Pairs --- and more of them.", []) is False


def piece():
    return {"id": "x", "kind": "blog", "title": "T", "abstract": None, "text_": Text("full", [P("Every essay should tell people something true. Good ones are useful to them as well.")])}


class Claude:
    def __init__(self, n):
        self.n = n

    def ask(self, step, prompt, *a, **k):
        assert "1: Good ones are useful to them as well." in prompt or "Why nobody" in prompt, "Claude must see the sentences"
        return {"lines": [{"piece": 0, "sentence": self.n}]}


def test_claude_points_and_never_writes():
    for n, want in ((1, "Good ones are useful to them as well."), (-1, None), (99, "Every essay should tell people something true.")):
        p = piece()
        night.lines([p], Claude(n))
        assert p["line"] == want
    p = piece()
    night.lines([p], None)
    assert p["line"] == "Every essay should tell people something true."


def test_teasers_are_not_pieces():
    long = P("word " * 300)
    assert finish([long, P("Subscribe to continue reading this post.")], None).kind == "link"
    assert finish([long, P("The end.")], None).kind == "full"


def test_the_subtitle_leads_when_the_page_shows_it():
    from papilio import fulltext
    body = "".join(f"<p>{'word ' * 40}{i}.</p>" for i in range(8))
    page = lambda seen: (f'<html><head><meta property="og:description" content="Why nobody builds cheap houses any more"></head><body><h1>T</h1>{seen}<article>{body}</article></body></html>').encode()
    go = lambda seen: fulltext.blog(page(seen), {"url": "https://b.org/x", "title": "T"}, "b.org", {}).blocks[0]
    assert go("<h3>Why nobody builds cheap houses any more</h3>") == {"b": "p", "t": [{"t": "Why nobody builds cheap houses any more", "i": True}]}
    assert "word" in go("")["t"][0]["t"]      # only in the head of the page: may be someone's summary


def test_no_cut_inside_a_list_or_an_opening():
    texts = lambda s: [s[:n] for n in quote.cuts(s)]
    assert texts("Yahoo had two problems Google didn't: easy money, and ambivalence about technology.") == ["Yahoo had two problems Google didn't"]
    assert texts("Presenting a novel way of filling shapes with interlocking, procedurally generated flowers.") == []
    assert texts("If the vines cross the cells directly, then they will overlap.") == []


def test_its_own_subtitle_comes_before_what_claude_likes():
    p = piece()
    p["text_"].blocks.insert(0, P("Why nobody builds cheap houses any more", i=True))
    night.lines([p], Claude(2))
    assert p["line"] == "Why nobody builds cheap houses any more"


def test_whole_sentences_come_before_those_that_need_a_cut():
    long = "Yahoo had two problems Google didn't: easy money, and ambivalence about being a technology company."
    short = "The worst thing about a media company is how it treats programmers."
    assert quote.choices(None, [P(long + " " + short)]) == [short, long] and quote.first([short, long]) == short
    assert quote.cut(long) == "Yahoo had two problems Google didn't…" and quote.cut(short) == short
    assert quote.choices(None, [P(long)]) == [long]
    assert quote.subtitle([P("A subtitle that goes on for so long that it can never stand whole on two lines, which is sad", i=True)]) is None


def test_nothing_that_hangs_on_a_sentence_before():
    b = [P("In this work we look at that sensitivity. It was supposed to be the next big thing. Songbirds see the field at night. This year the ground shifted beneath my feet.")]
    assert quote.choices(None, b) == ["Songbirds see the field at night.", "This year the ground shifted beneath my feet."]


def test_no_cut_that_leaves_half_a_thought():
    for s in ("In static tests, the order depends not on average error rates, but on how each model varies.", "We find that even if all signals in the eye are combined, the light is weak."):
        assert all(s[:n] == "In static tests" for n in quote.cuts(s)), s
