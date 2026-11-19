"""Pull final answers out of model text and compare two of them.

Answers are model-written, so nothing here may execute them: expressions go
through a small AST walker that only knows arithmetic and a few math functions.
There is no eval, exec or sympify on this path.
"""
import ast
import math
import re

_FUNCS = {"sin": math.sin, "cos": math.cos, "tan": math.tan, "sqrt": math.sqrt, "ln": math.log,
          "log": math.log10, "exp": math.exp, "abs": abs, "arcsin": math.asin, "arccos": math.acos,
          "arctan": math.atan, "sinh": math.sinh, "cosh": math.cosh, "tanh": math.tanh}
_CONSTS = {"pi": math.pi, "e": math.e}
_MAX_LEN = 300
TOLERANCE = 0.015   # 1.5 %: rounding (2.78 vs 2.778) agrees, 2.78 vs 2.50 doesn't


def boxed(text):
    """Every \\boxed{...} in text, with nested braces handled."""
    out, i = [], 0
    while True:
        i = text.find("\\boxed", i)
        if i < 0:
            return out
        j = i + len("\\boxed")
        while j < len(text) and text[j].isspace():
            j += 1
        if j >= len(text) or text[j] != "{":
            i = j
            continue
        depth, k = 0, j
        while k < len(text):
            c = text[k]
            if c == "\\":
                k += 2
                continue
            depth += (c == "{") - (c == "}")
            if depth == 0:
                break
            k += 1
        out.append(text[j + 1:k].strip())
        i = k + 1


def _final_section(text):
    """The reply's "Final Answer" section, or else its last paragraph."""
    headings = list(re.finditer(r"(?im)^[#*\s]*final answers?\b.*$", text))
    if headings:
        return text[headings[-1].start():]
    paragraphs = [p for p in text.strip().split("\n\n") if p.strip()]
    return paragraphs[-1] if paragraphs else ""


_FINAL_HEADING = r"(?i)^[#*\s]*final answers?[\s:*]*"


def final_answer(text):
    """What "copy answer" copies: the boxes, or else the final-answer section's text."""
    boxes = boxed(text)
    if boxes:
        return "\n".join(boxes)
    tail = _final_section(text)
    return re.sub(_FINAL_HEADING, "", tail.strip(), count=1).strip() or tail.strip()


def _safe_eval(expr, variables=None):
    """Evaluate arithmetic text to a float, or None if it is anything else."""
    variables = variables or {}
    if len(expr) > _MAX_LEN:
        return None
    try:
        tree = ast.parse(expr, mode="eval")
    except (SyntaxError, ValueError, MemoryError, RecursionError):
        return None

    def walk(n):
        if isinstance(n, ast.Expression):
            return walk(n.body)
        if isinstance(n, ast.Constant) and isinstance(n.value, (int, float)) and not isinstance(n.value, bool):
            return float(n.value)
        if isinstance(n, ast.Name):
            if n.id in variables:
                return variables[n.id]
            if n.id in _CONSTS:
                return _CONSTS[n.id]
            raise ValueError(n.id)
        if isinstance(n, ast.UnaryOp) and isinstance(n.op, (ast.UAdd, ast.USub)):
            v = walk(n.operand)
            return v if isinstance(n.op, ast.UAdd) else -v
        if isinstance(n, ast.BinOp):
            a, b = walk(n.left), walk(n.right)
            if isinstance(n.op, ast.Add):
                return a + b
            if isinstance(n.op, ast.Sub):
                return a - b
            if isinstance(n.op, ast.Mult):
                return a * b
            if isinstance(n.op, ast.Div):
                return a / b
            if isinstance(n.op, ast.Pow):
                if abs(b) > 64 or abs(a) > 1e6:
                    raise ValueError("power too large")
                return a ** b
            raise ValueError("operator")
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id in _FUNCS and len(n.args) == 1 and not n.keywords:
            return float(_FUNCS[n.func.id](walk(n.args[0])))
        raise ValueError("node")

    try:
        v = walk(tree)
    except (ValueError, ZeroDivisionError, OverflowError, TypeError, RecursionError):
        return None
    return v if isinstance(v, float) and math.isfinite(v) else None


def _strip_units(s):
    # The unit's own exponent goes with it: \text{m/s}^2 must not square the number before it.
    s = re.sub(r"\\(?:text|mathrm|textbf|mathbf|operatorname)\s*\{[^{}]*\}(?:\s*\^\s*(?:\{[^{}]*\}|[-−]?\d+))?", " ", s)
    return s.replace("\\,", " ").replace("\\;", " ").replace("\\!", "").replace("\\ ", " ").replace("~", " ").replace("$", "")


def _to_python(s):
    """Best-effort LaTeX → arithmetic text, for _safe_eval only."""
    s = s.replace("\\left", "").replace("\\right", "").replace("\\cdot", "*").replace("\\times", "*")
    s = s.replace("−", "-").replace("×", "*").replace("π", "pi").replace("√", "sqrt")
    for _ in range(12):   # innermost first, so nesting unwinds
        new = re.sub(r"\\d?frac\s*\{([^{}]*)\}\s*\{([^{}]*)\}", r"((\1)/(\2))", s)
        new = re.sub(r"\\sqrt\s*\{([^{}]*)\}", r"sqrt(\1)", new)
        new = re.sub(r"\^\s*\{([^{}]*)\}", r"**(\1)", new)
        if new == s:
            break
        s = new
    s = s.replace("^", "**").replace("\\pi", "pi").replace("\\", "")
    s = s.replace("{", "(").replace("}", ")")
    # function without brackets: cos 2x → cos(2x)
    s = re.sub(r"\b(sin|cos|tan|ln|log|exp|sinh|cosh|tanh)\s+([0-9a-z.]+)", r"\1(\2)", s)
    s = re.sub(r"\b(sin|cos|tan|ln|log|exp|sinh|cosh|tanh)(\d[0-9a-z.]*)", r"\1(\2)", s)
    # implicit multiplication: 2x, 2pi, 3(x), )(, )x
    s = re.sub(r"(\d)\s*(?=[a-z(])", r"\1*", s)
    s = re.sub(r"\)\s*(?=[\w(])", ")*", s)
    s = re.sub(r"\b(pi|x|y|t)\s*(?=\()", r"\1*", s)
    return s.strip()


def _segments(box):
    """Split one answer into its stated values. Runs on raw LaTeX, so "\text{ or }" still counts."""
    s = re.sub(r"(\d)\{?,\}?(\d{3})(?!\d)", r"\1\2", box)     # 375,000 and 375{,}000 are one number
    s = re.sub(r"\\(?:text|mathrm|textbf)\s*\{\s*(?:or|and)\s*\}", ";", s)
    # Aligned blocks: each row is its own value, and the layout markers mean nothing.
    s = re.sub(r"\\(?:begin|end)\s*\{[a-zA-Z*]+\}", ";", s).replace("\\\\", ";").replace("&", " ")
    return [p.strip() for p in re.split(r"=|\\approx|≈|\\quad|\\qquad|,|;|\n|\bor\b|\band\b", s) if p.strip()]


def _clean_segment(seg):
    return re.sub(r"^\s*\(?[a-z]\)\s*", "", _strip_units(seg))     # drop part labels: "(a) 8.33"


def _values(box):
    """Numeric values stated in one answer, with units ignored."""
    values = []
    for raw in _segments(box):
        seg = _clean_segment(raw)
        # a ± b states two values
        variants = [re.sub(r"\\pm|±", sign, seg) for sign in "+-"] if re.search(r"\\pm|±", seg) else [seg]
        for variant in variants:
            v = _safe_eval(_to_python(variant))
            if v is None:   # a number followed by unit letters: "33.9 N", "2.78 m/s^2"
                m = re.match(r"^\s*([-+−]?\s*\d+(?:\.\d+)?(?:\s*(?:\\times|×)\s*10\s*\^\s*\{?\s*[-−]?\d+\s*\}?)?)", variant)
                if m:
                    v = _safe_eval(_to_python(m.group(1)))
            if v is not None:
                values.append(v)
    return values


_MATH = re.compile(r"\$\$(.+?)\$\$|\$(.+?)\$|\\\((.+?)\\\)|\\\[(.+?)\\\]", re.S)


def math_spans(text):
    return [next(g for g in m.groups() if g) for m in _MATH.finditer(text)]


_NUMBER_ONWARD = re.compile(r"[-+−]?\d[\d.,]*(?:\s*(?:\\times|×)\s*10\s*\^\s*\{?\s*[-−]?\d+\s*\}?)?.*")


def _line_answer(line):
    """What one line of a final-answer section states, for a reply with no box."""
    found = [m for m in math_spans(line) if _values(m)]
    if found:
        return found
    plain = re.sub(_FINAL_HEADING, "", line.strip())
    plain = re.sub(r"^\(?[a-z]\)\s*", "", plain)
    outside = _MATH.sub(" ", plain)     # the 2 in $\cos 2x$ isn't a stated value
    # A number in bold outranks one in the sentence: "after 3 s the force is **34 N**".
    for chunk in re.findall(r"\*\*(.+?)\*\*", outside) + [outside]:
        m = _NUMBER_ONWARD.search(chunk)
        if m:
            return [m.group(0).replace("*", "").strip(" .")]
    return math_spans(line)     # a symbolic answer, like $y = \cos 2x$


def answer_spans(text):
    """The parts of a reply that state its answer: the boxes, or else its final-answer section."""
    boxes = boxed(text)
    if boxes:
        return boxes
    tail = _final_section(text)
    spans = [span for line in tail.splitlines() for span in _line_answer(line)]
    return spans or ([tail] if tail.strip() else [])


def _close(a, b):
    return abs(a - b) <= TOLERANCE * max(abs(a), abs(b), 1e-9)


def _subset(small, big):
    return all(any(_close(s, b) for b in big) for s in small)


def _variables(expr):
    return sorted(set(re.findall(r"\b[a-z]\b", expr)) - set(_CONSTS))


def _same_function(a, b):
    """Two expressions in one variable agree at several points."""
    a, b = _to_python(_strip_units(a)), _to_python(_strip_units(b))
    names_a, names_b = _variables(a), _variables(b)
    if len(names_a) != 1 or len(names_b) != 1:    # the letter itself doesn't matter: y(t) can equal y(x)
        return None
    for point in (0.37, 0.91, 1.73):
        va, vb = _safe_eval(a, {names_a[0]: point}), _safe_eval(b, {names_b[0]: point})
        if va is None or vb is None:
            return None
        if abs(va - vb) > 1e-6 * max(abs(va), abs(vb), 1.0):
            return False
    return True


def _normalise(box):
    s = _strip_units(box)
    s = re.sub(r"\\(left|right|cdot)", "", s)
    s = re.sub(r"[\s(){}*]", "", s)
    return re.sub(r"^[a-zA-Z](\([a-z]\))?=", "", s)


def compare(text_a, text_b):
    """Compare two answers: {agree: True | False | None (can't tell), a, b}."""
    box_a, box_b = answer_spans(text_a), answer_spans(text_b)
    result = {"a": "\n".join(box_a), "b": "\n".join(box_b)}
    if not box_a or not box_b:
        return {**result, "agree": None}
    val_a = [v for b in box_a for v in _values(b)]
    val_b = [v for b in box_b for v in _values(b)]
    if val_a and val_b:
        small, big = (val_a, val_b) if len(val_a) <= len(val_b) else (val_b, val_a)
        return {**result, "agree": _subset(small, big)}
    if not val_a and not val_b:
        rhs = lambda b: (_segments(b) or [b])[-1]
        verdicts = [_same_function(rhs(x), rhs(y)) for x, y in zip(box_a, box_b)]
        if len(box_a) == len(box_b) and verdicts and all(v is not None for v in verdicts):
            return {**result, "agree": all(verdicts)}
        return {**result, "agree": sorted(map(_normalise, box_a)) == sorted(map(_normalise, box_b))}
    return {**result, "agree": None}
