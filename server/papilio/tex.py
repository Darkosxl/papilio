"""LaTeX inside arXiv's titles and abstracts: as plain text, and as Inline runs with real formulas."""
import re
from .clean import trim, ws

SIGN = dict(zip(
    "alpha beta gamma delta epsilon varepsilon zeta eta theta vartheta iota kappa lambda mu nu xi pi rho sigma tau upsilon phi varphi chi psi omega "
    "Gamma Delta Theta Lambda Xi Pi Sigma Phi Psi Omega times cdot pm mp le leq ge geq ne neq approx sim simeq equiv propto in notin subset subseteq "
    "cup cap to rightarrow leftarrow Rightarrow mapsto infty partial nabla sum prod int sqrt ell circ star ast forall exists langle rangle lceil rceil "
    "lfloor rfloor ldots dots cdots ll gg oplus otimes dagger prime degree hbar emptyset mid parallel perp lesssim gtrsim wedge vee neg setminus "
    "leqslant geqslant leftrightarrow S".split(),
    "α β γ δ ε ε ζ η θ ϑ ι κ λ μ ν ξ π ρ σ τ υ φ φ χ ψ ω Γ Δ Θ Λ Ξ Π Σ Φ Ψ Ω × · ± ∓ ≤ ≤ ≥ ≥ ≠ ≠ ≈ ~ ≃ ≡ ∝ ∈ ∉ ⊂ ⊆ ∪ ∩ → → ← ⇒ ↦ ∞ ∂ ∇ ∑ ∏ ∫ √ ℓ ∘ ⋆ * ∀ ∃ ⟨ ⟩ ⌈ ⌉ ⌊ ⌋ … … ⋯ ≪ ≫ ⊕ ⊗ † ′ ° ħ ∅ | ∥ ⊥ ≲ ≳ ∧ ∨ ¬ ∖ ≤ ≥ ↔ §".split(), strict=True))
MATH = re.compile(r"\$\$(.+?)\$\$|(?<!\\)\$(.+?)(?<!\\)\$|\\\((.+?)\\\)|\\\[(.+?)\\\]", re.S)
LOOK = {"emph": "i", "textit": "i", "textbf": "b", "texttt": "code", "textsc": None, "text": None, "mbox": None, "textrm": None, "textsf": None, "underline": None}


def alt(s):
    """A formula as one readable line."""
    s = re.sub(r"\\(left|right|[bB]igg?[lr]?|displaystyle|limits|rm|bf|it|cal)(?![a-zA-Z])", "", s)
    s = re.sub(r"\\color\s*\{[^{}]*\}", "", s)
    s = re.sub(r"\\[,;:! ]|~|\\q?quad(?![a-zA-Z])", " ", s)
    for _ in range(4):      # from the inside out
        s = re.sub(r"\\[dt]?frac\s*\{([^{}]*)\}\s*\{([^{}]*)\}", lambda m: "/".join(x if re.fullmatch(r"\w+", x) else f"({x})" for x in m.groups()), s)
        s = re.sub(r"\\sqrt\s*\{([^{}]*)\}", r"√(\1)", s)
        s = re.sub(r"\\(math\w+|text\w*|operatorname\*?|mbox|widetilde|tilde|widehat|hat|bar|overline|vec|boldsymbol|bm|underline)\s*\{([^{}]*)\}", r"\2", s)
        s = re.sub(r"([_^])\{([^{}]*)\}", lambda m: m[1] + (m[2] if re.fullmatch(r"\w+|\W", m[2]) else f"({m[2]})"), s)
    s = re.sub(r"\\([a-zA-Z]+)", lambda m: SIGN.get(m[1], m[1]), s)
    return ws(re.sub(r"(?<!\\)[{}]", "", s).replace("\\|", "‖").replace("\\", "")).strip()


def words(s):
    """Text between formulas, without its LaTeX; the author's dashes as they print."""
    s = s.replace("``", "“").replace("''", "”")
    s = s.replace("---", "—").replace("--", "–")
    s = re.sub(r"\\(url|href)\s*\{([^{}]*)\}", r"\2", s)
    s = re.sub(r"\\[,;: ]", " ", s)
    s = re.sub(r"\\([a-zA-Z]+)", lambda m: SIGN.get(m[1], m[1]), s)      # a command left outside a formula
    s = re.sub(r"\\([%&$#_{}])", r"\1", re.sub(r"(?<!\\)[{}]", "", s))
    return re.sub(r"(?<![\w/:.])~(?=\S)", "~", re.sub(r"(?<=[A-Za-z.])~(?=[\\\w])", " ", s))


def runs(s):
    """Inline, as in API.md."""
    s, out, at = ws(s), [], 0
    for m in MATH.finditer(s):
        out += styled(s[at:m.start()])
        f = next(g for g in m.groups() if g).strip()
        out.append({"tex": f, "alt": alt(f)})
        at = m.end()
    return trim(out + styled(s[at:]))


def styled(s):
    out, at = [], 0
    for m in re.finditer(r"\\(" + "|".join(LOOK) + r")\s*\{([^{}]*)\}|\{\\(em|it|bf)\s+([^{}]*)\}", s):
        out.append({"t": words(s[at:m.start()])})
        flag = LOOK[m[1]] if m[1] else {"em": "i", "it": "i", "bf": "b"}[m[3]]
        out.append({"t": words(m[2] or m[4] or ""), **({flag: True} if flag else {})})
        at = m.end()
    return [r for r in out + [{"t": words(s[at:])}] if r["t"]]


def plain(s):
    return ws("".join(r.get("t", r.get("alt", "")) for r in runs(s))).strip()
