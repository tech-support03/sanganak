#!/usr/bin/env python3
"""Render mathlens' end-to-end test problems to PNG (worksheet-style crops).

Each problem is an HTML snippet (KaTeX math, inline SVG diagrams) rendered by
headless Chromium from the vendored KaTeX — no network — then trimmed with
ImageMagick. `expected` holds the reference answers the test harness checks.

Usage: make_problems.py [OUTDIR]   (default: tests/problems next to this file)
"""
import json
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
VENDOR = HERE.parent / "web" / "vendor" / "katex"

INCLINE_SVG = """
<svg width="520" height="300" viewBox="0 0 520 300" font-family="Times New Roman, serif" font-size="20">
  <polygon points="40,260 460,260 460,18" fill="#eef1f5" stroke="#222" stroke-width="2"/>
  <!-- block on the slope (slope angle 30 deg) -->
  <g transform="translate(270,151) rotate(-30)">
    <rect x="-46" y="-62" width="92" height="62" fill="#fff" stroke="#222" stroke-width="2"/>
    <text x="0" y="-24" text-anchor="middle" font-size="19">m = 4.0 kg</text>
  </g>
  <path d="M 120 260 A 80 80 0 0 0 109.3 220" fill="none" stroke="#222" stroke-width="1.6"/>
  <text x="128" y="246" font-size="20">30°</text>
  <text x="330" y="208" font-size="20" font-style="italic">μ<tspan font-size="14" dy="5">k</tspan><tspan dy="-5"> = 0.25</tspan></text>
  <!-- motion arrow (down the slope) -->
  <line x1="200" y1="150" x2="150" y2="179" stroke="#222" stroke-width="1.6" marker-end="url(#a)"/>
  <defs><marker id="a" markerWidth="10" markerHeight="8" refX="9" refY="4" orient="auto">
    <path d="M0,0 L10,4 L0,8 z" fill="#222"/></marker></defs>
</svg>"""

def zig(x1, y, x2):  # horizontal resistor
    w = (x2 - x1) / 8
    pts = [f"{x1},{y}"] + [f"{x1 + w * (i + 0.5)},{y + (-9 if i % 2 == 0 else 9)}" for i in range(8)] + [f"{x2},{y}"]
    return f'<polyline points="{" ".join(pts)}" fill="none" stroke="#222" stroke-width="2"/>'

def zigv(x, y1, y2):  # vertical resistor
    h = (y2 - y1) / 8
    pts = [f"{x},{y1}"] + [f"{x + (-9 if i % 2 == 0 else 9)},{y1 + h * (i + 0.5)}" for i in range(8)] + [f"{x},{y2}"]
    return f'<polyline points="{" ".join(pts)}" fill="none" stroke="#222" stroke-width="2"/>'

CIRCUIT_SVG = f"""
<svg width="620" height="300" viewBox="0 0 620 300" font-family="Times New Roman, serif" font-size="20">
  <g stroke="#222" stroke-width="2" fill="none">
    <polyline points="60,128 60,40 170,40"/>
    <polyline points="250,40 480,40 480,110"/>
    <polyline points="480,190 480,260 60,260 60,172"/>
    <polyline points="340,40 340,110"/>
    <polyline points="340,190 340,260"/>
    <line x1="40" y1="128" x2="80" y2="128" stroke-width="3"/>
    <line x1="50" y1="140" x2="70" y2="140" stroke-width="3"/>
    <line x1="40" y1="160" x2="80" y2="160" stroke-width="3"/>
    <line x1="50" y1="172" x2="70" y2="172" stroke-width="3"/>
  </g>
  {zig(170, 40, 250)}
  {zigv(340, 110, 190)}
  {zigv(480, 110, 190)}
  <circle cx="340" cy="40" r="4" fill="#222"/><circle cx="340" cy="260" r="4" fill="#222"/>
  <text x="88" y="140">+</text>
  <text x="92" y="166">12 V</text>
  <text x="168" y="78">R<tspan font-size="14" dy="5">1</tspan><tspan dy="-5"> = 4 Ω</tspan></text>
  <text x="326" y="156" text-anchor="end">R<tspan font-size="14" dy="5">2</tspan><tspan dy="-5"> = 6 Ω</tspan></text>
  <text x="498" y="156">R<tspan font-size="14" dy="5">3</tspan><tspan dy="-5"> = 3 Ω</tspan></text>
</svg>"""

PROBLEMS = [
    {
        "id": "calculus-integral",
        "kind": "calculus",
        "html": r"<p><b>4.</b> Evaluate the definite integral</p>"
                r"<p class='c'>$$\int_{0}^{\pi} x^{2}\sin x \, dx$$</p>"
                r"<p>Give an exact answer and a decimal approximation to four significant figures.</p>",
        "expected": {"answers": ["\\pi^2 - 4", 5.870], "check": "pi^2-4 ≈ 5.870"},
    },
    {
        "id": "algebra-rational",
        "kind": "algebra",
        "html": r"<p><b>17.</b> Solve for \(x\), and state any values that must be excluded.</p>"
                r"<p class='c'>$$\frac{2}{x-1} + \frac{3}{x+2} = 1$$</p>",
        "expected": {"answers": [4.6458, -0.6458], "check": "x = 2 ± √7 (≈ 4.646, −0.646); x ≠ 1, −2"},
    },
    {
        "id": "physics-incline-fbd",
        "kind": "free-body diagram",
        "html": "<p><b>6.</b> The block shown is released from rest on the rough incline. "
                "Draw a free-body diagram, then find (a) the normal force on the block and "
                "(b) the block's acceleration down the incline. Use \\(g = 9.8\\ \\text{m/s}^2\\).</p>"
                + INCLINE_SVG,
        "expected": {"answers": [33.9, 2.78], "check": "N = mg cos30° ≈ 33.9 N; a = g(sin30° − 0.25 cos30°) ≈ 2.78 m/s²"},
    },
    {
        "id": "physics-circuit",
        "kind": "circuit",
        "html": "<p><b>11.</b> In the circuit below the battery is ideal. Find (a) the current through "
                "\\(R_3\\) and (b) the power dissipated in \\(R_1\\).</p>" + CIRCUIT_SVG,
        "expected": {"answers": [1.333, 16.0], "check": "R2∥R3 = 2 Ω, I = 2 A, I3 = 4/3 A ≈ 1.33 A; P1 = 16 W"},
    },
    {
        "id": "physics-units-braking",
        "kind": "units-heavy",
        "html": "<p><b>9.</b> A car of mass 1.2 t travelling at 90 km/h brakes uniformly and comes to rest in 3.0 s.</p>"
                "<p>Find (a) its deceleration in m s<sup>−2</sup>, (b) the braking distance in m, "
                "(c) the average braking force in kN, and (d) the kinetic energy dissipated in kJ.</p>",
        "expected": {"answers": [8.33, 37.5, 10.0, 375.0], "check": "v0 = 25 m/s; a ≈ 8.33 m/s²; d = 37.5 m; F = 10.0 kN; KE = 375 kJ"},
    },
    {
        "id": "calculus-ode",
        "kind": "calculus (ODE)",
        "html": r"<p><b>3.</b> Solve the initial-value problem</p>"
                r"<p class='c'>$$y'' + 4y = 0,\qquad y(0) = 1,\quad y'(0) = 2$$</p>"
                r"<p>and find \(y(\pi/8)\) to three decimal places.</p>",
        "expected": {"answers": ["\\cos 2x + \\sin 2x", 1.414], "check": "y = cos 2x + sin 2x; y(π/8) = √2 ≈ 1.414"},
    },
]

PAGE = """<!doctype html><html><head><meta charset="utf-8">
<link rel="stylesheet" href="{katex}/katex.min.css">
<script src="{katex}/katex.min.js"></script>
<style>
 body {{ margin: 0; background: #fff; }}
 #p {{ width: 640px; padding: 28px 34px; font: 19px/1.5 "Times New Roman", "Noto Serif", serif; color: #111; }}
 .c {{ margin: 6px 0; }}
 svg {{ display: block; margin: 12px auto 0; }}
</style></head><body><div id="p">{body}</div>
<script>
 const el = document.getElementById('p');
 el.innerHTML = el.innerHTML
   .replace(/\\$\\$([\\s\\S]+?)\\$\\$/g, (_, t) => katex.renderToString(t, {{displayMode: true}}))
   .replace(/\\\\\\(([\\s\\S]+?)\\\\\\)/g, (_, t) => katex.renderToString(t));
</script></body></html>"""


def main():
    out = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / "problems"
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for p in PROBLEMS:
            html = pathlib.Path(tmp) / f"{p['id']}.html"
            html.write_text(PAGE.format(katex=VENDOR.as_uri(), body=p["html"]))
            raw = pathlib.Path(tmp) / f"{p['id']}-raw.png"
            subprocess.run(["chromium", "--headless=new", "--disable-gpu", "--hide-scrollbars",
                            "--allow-file-access-from-files", "--force-device-scale-factor=1",
                            "--window-size=720,900", f"--screenshot={raw}", html.as_uri()],
                           check=True, capture_output=True, timeout=60)
            png = out / f"{p['id']}.png"
            subprocess.run(["magick", str(raw), "-trim", "+repage", "-bordercolor", "white",
                            "-border", "22", str(png)], check=True)
            print(png)
    (out / "expected.json").write_text(json.dumps(
        {p["id"]: {"kind": p["kind"], **p["expected"]} for p in PROBLEMS}, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
