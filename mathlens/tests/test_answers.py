#!/usr/bin/env python3
"""Unit tests for answer extraction and comparison. Run: python3 tests/test_answers.py"""
import pathlib, sys
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
from mathlens.answers import boxed, compare, final_answer, _safe_eval

B = lambda s: f"Work.\n\n\\boxed{{{s}}}"
CASES = [  # (a, b, expected agreement, why)
 (B("5.870"), B("5.87"), True, "rounding"),
 (B(r"\pi^2 - 4"), B("5.870"), True, "exact vs decimal"),
 (B(r"\pi^2 - 4 \approx 5.870"), B("5.87"), True, "both forms vs decimal"),
 (B(r"2.78\ \text{m/s}^2"), B(r"2.778 \, \mathrm{m/s^2}"), True, "units ignored"),
 (B("2.78 m/s^2"), B("2.50 m/s^2"), False, "really different"),
 (B(r"a = 2.78\ \text{m/s}^2"), B(r"a \approx 3.5\ \text{m/s}^2"), False, "different, with a = prefix"),
 (B("33.9 N") + B("2.78 m/s^2"), B("33.9 N") + B("2.78 m/s^2"), True, "multi-part same"),
 (B("33.9 N") + B("2.78 m/s^2"), B("33.9 N") + B("9.8 m/s^2"), False, "multi-part, one differs"),
 (B(r"\frac{4}{3}\ \text{A}"), B(r"1.33\ \text{A}"), True, "fraction vs decimal (1.33 vs 1.333)"),
 (B(r"x = 2 \pm \sqrt{7}"), B(r"x = 2 + \sqrt{7},\ x = 2 - \sqrt{7}"), True, "plus-minus expands to both values"),
 (B(r"x = 2 \pm \sqrt{7}"), B(r"x = 3 \pm \sqrt{7}"), False, "plus-minus, different centre"),
 (B(r"1.2 \times 10^{3}\ \text{kg}"), B("1200 kg"), True, "scientific notation"),
 (B(r"y = \cos 2x + \sin 2x"), B(r"y = \sin(2x) + \cos(2x)"), True, "same function, different form"),
 (B(r"y = \cos 2x + \sin 2x"), B(r"y = \cos 2x - \sin 2x"), False, "different function"),
 ("no box here", B("5"), None, "can't tell"),
 ("**Final Answer:**\n(a) 8.3 m s$^{-2}$\n(b) 37.5 m\n(c) 10 kN\n(d) 375 kJ", B("8.33") + B("37.5") + B("10") + B("375"), True, "real: no box, exponent is the only math on the line"),
 ("**Final Answer:**\n(a) 8.3 m s$^{-2}$\n(b) 90 m", B("8.33") + B("37.5"), False, "no box, exponent only, one part wrong"),
 ("**Final Answer:**\nThe average power dissipated by the brakes is **125 kW**.", B("125 kW"), True, "real: no box, answer in bold in a sentence"),
 ("**Final Answer:** After 3 s the force is **34 N**.", B("34 N"), True, "a bold number beats an earlier one in the sentence"),
 ("**Final Answer:** After 3 s the force is **34 N**.", B("3 N"), False, "...and is what gets compared"),
 ("**Final Answer:** $y = \\cos 2x + \\sin 2x$", B(r"y = \sin 2x + \cos 2x"), True, "no box, symbolic answer"),
 (B(r"\begin{aligned} &\text{(a) } 8.33 \text{ m s}^{-2} \\ &\text{(b) } 37.5 \text{ m} \\ &\text{(c) } 10 \text{ kN} \end{aligned}"), B("8.33") + B("37.5") + B("10"), True, "real: aligned block, one value per row"),
 (B(r"\begin{aligned} &\text{(a) } 8.33 \\ &\text{(b) } 99 \end{aligned}"), B("8.33") + B("37.5"), False, "aligned block, one row wrong"),
 (B(r"y(t) = \cos(2t) + \sin(2t)"), B(r"y = \cos 2x + \sin 2x"), True, "real: same function, different variable"),
 (B(r"y(t) = \cos(2t) - \sin(2t)"), B(r"y = \cos 2x + \sin 2x"), False, "different function, different variable"),
 # the forms the models really wrote in the end-to-end test
 (B(r"x = 2 + \sqrt{7} \text{ or } x = 2 - \sqrt{7}"), B(r"x = 2 \pm \sqrt{7}"), True, "real: \\text{ or } separates values"),
 (B(r"(a)\ 8.33\ \text{m s}^{-2}"), B(r"8.3 \text{ m s}^{-2}"), True, "real: part label, unit exponent"),
 (B(r"\pi^2 - 4 \text{ and } 5.870"), B(r"\pi^2 - 4"), True, "real: \\text{ and } separates values"),
 (B(r"KE = 375,000\ \text{J}"), B(r"375000 \text{ J}"), True, "real: thousands comma is one number"),
 (B(r"KE = 375{,}000\ \text{J}"), B(r"3.75 \times 10^{5}\ \text{J}"), True, "LaTeX thousands comma"),
 (B(r"I_3 = 1.33\ \text{A},\ P_1 = 16\ \text{W}"), B(r"I_3 = 1.33\ \text{A},\ P_1 = 20\ \text{W}"), False, "two values in one box, one wrong"),
 ("**Final Answer:**\n(a) The force is **$34 \\text{ N}$**.\n(b) It is **$2.8 \\text{ m/s}^2$**.", B("33.9 N") + B("2.78 m/s^2"), True, "real: no box, Final Answer section vs boxes"),
 ("**Final Answer:**\nThe force is **$34 \\text{ N}$**.", B("50 N"), False, "no box, final answer really differs"),
 ("Working: $x = 99$ first.\n\n**Final Answer:** $x = 5$", B("x = 5"), True, "no box: working above the final section is ignored"),
]
bad = 0
for a, b, want, why in CASES:
    got = compare(a, b)["agree"]
    ok = got == want or (want is None and got in (True, None))
    bad += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {why:48} got={got} want={want}")

checks = [
 (boxed(r"\boxed{\frac{a}{b}} and \boxed{x^{2}}") == [r"\frac{a}{b}", "x^{2}"], "nested braces"),
 (final_answer("One.\n\nLast paragraph.") == "Last paragraph.", "no box: last paragraph"),
 (final_answer(B("7")) == "7", "boxed answer"),
 (final_answer("Work.\n\n**Final Answer:**\nThe power is **125 kW**.") == "The power is **125 kW**.", "no box: copies the section, without its heading"),
 (final_answer("Work.\n\n**Final Answer:** $x = 5$") == "$x = 5$", "no box: heading on the same line"),
]
# Copy answer after an unboxed follow-up must give the follow-up's answer, not the first one's.
from mathlens.engine import Engine
_e = Engine({}, print)
_e.turns = [{"role": "user", "text": "q"}, {"role": "assistant", "text": B("8.33")}, {"role": "user", "text": "power?"},
            {"role": "assistant", "text": "**Final Answer:**\nIt is **125 kW**."}]
checks.append((_e.final_answer() == "It is **125 kW**.", "copy answer takes the newest turn, even with no box"))
_e.turns.append({"role": "user", "text": "unanswered"})
checks.append((_e.final_answer() == "It is **125 kW**.", "...and skips a question that has no answer yet"))
# None of these may execute: every one must come back None, and no marker file may appear.
marker = pathlib.Path("/tmp/mathlens-pwned")
for evil in ['__import__("os").system("touch /tmp/mathlens-pwned")', "open('/tmp/mathlens-pwned','w')",
             "().__class__.__bases__[0].__subclasses__()", "(lambda: 1)()", "[x for x in (1,)]", "9**9**9**9"]:
    checks.append((_safe_eval(evil) is None, f"refuses: {evil[:44]}"))
evil_box = B('__import__("os").system("touch /tmp/mathlens-pwned")')
compare(evil_box, evil_box)
checks.append((not marker.exists(), "compare() never executes answer text"))
for ok, why in checks:
    bad += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {why}")
print("failures:", bad)
sys.exit(bool(bad))
