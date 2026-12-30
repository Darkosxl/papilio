from papilio import tex


def test_dashes_quotes_and_marks():
    assert tex.plain(r"question--answer pairs --- and \emph{more}, 95\% of ``it'', 3--5") == "question–answer pairs — and more, 95% of “it”, 3–5"


def test_formulas_keep_their_tex_and_get_a_readable_line():
    r = tex.runs(r"In $O(\sqrt{n}\log n)$ time and \(\frac{a+b}{2}\leq x_{i}\)")
    assert r == [{"t": "In "}, {"tex": r"O(\sqrt{n}\log n)", "alt": "O(√(n)log n)"}, {"t": " time and "}, {"tex": r"\frac{a+b}{2}\leq x_{i}", "alt": "(a+b)/2≤ x_i"}]
    assert tex.plain(r"$\widetilde{\mathcal{O}}(d/\varepsilon^2)$") == "O(d/ε^2)"


def test_ordinary_text_is_left_alone():
    for s in ("a 50% rise & snake_case", r"costs $5 a day", "well-known ~3x"):
        assert tex.plain(s) == s
    assert tex.plain(r"\$5 or \$6") == "$5 or $6"
