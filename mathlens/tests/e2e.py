#!/usr/bin/env python3
"""End-to-end accuracy and speed test: every problem through every chosen model.

Scores each run against the known answers and checks that the transcription kept
the problem's given values. Results are appended to tests/results/e2e.jsonl as they
finish, so an interrupted run loses nothing, and already-finished runs are skipped.

  e2e.py [--models accurate alt claude ...] [--problems id ...] [--repeat N]
         [--tag NAME] [--variant NAME=MODEL:temperature=0.6,presence_penalty=0]
"""
import argparse
import json
import pathlib
import re
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from mathlens import answers, config  # noqa: E402
from mathlens.engine import Engine  # noqa: E402

RESULTS = HERE / "results/e2e.jsonl"
PROBLEMS = HERE / "problems"
# What a correct transcription must contain. Missing items flag a possible misread.
READS = {
    "calculus-integral": [r"\\int", r"\\pi", r"x\^\{?2", r"sin"],
    "algebra-rational": [r"x\s*-\s*1", r"x\s*\+\s*2", r"\b2\b", r"\b3\b"],
    "physics-incline-fbd": [r"4\.0", r"30", r"0\.25", r"9\.8"],
    "physics-circuit": [r"\b12\b", r"\b4\b", r"\b6\b", r"\b3\b"],
    "physics-units-braking": [r"1\.2", r"90", r"3\.0", r"\bkN\b", r"\bkJ\b"],
    "calculus-ode": [r"y''|y\^\{?\\prime|y\"", r"4\s*y", r"y\(0\)|y\s*\(\s*0", r"\\pi\s*/\s*8|\\frac\{\\pi\}\{8\}|π/8"],
}


def score(problem, text, expected):
    """(correct?, missing expected values). Reads the boxes, or the final-answer section if nothing is boxed."""
    spans = answers.answer_spans(text)
    got = [v for span in spans for v in answers._values(span)]
    segments = [seg for span in spans + answers.math_spans(text) for seg in answers._segments(span)]
    missing = []
    for want in expected["answers"]:
        if isinstance(want, (int, float)):
            ok = any(answers._close(want, g) for g in got)
        elif re.search(r"\b[xyt]\b|\dx", want):     # a function: compare its values anywhere the reply states it
            ok = any(answers._same_function(want, seg) for seg in segments)
        else:                                       # an exact constant: compare its value
            v = answers._safe_eval(answers._to_python(want))
            ok = v is not None and any(answers._close(v, g) for g in got)
        if not ok:
            missing.append(want)
    return not missing, missing


def misreads(problem, text):
    head = re.split(r"(?im)^\W*solution\b", text, maxsplit=1)[0]
    return [p for p in READS.get(problem, []) if not re.search(p, head)]


def run_one(cfg, model, image):
    runs, tools, notices = [], [], []

    def sink(ev):
        kind = ev.get("ev")
        if kind == "run_end":
            runs.append(ev)
        elif kind == "tool_call":
            tools.append(ev["code"])
        elif kind == "fallback":
            notices.append(f"fallback from {ev['from']} to {ev['label']}: {ev['reason']}")
        elif kind == "run_error":
            notices.append(ev["message"])

    engine = Engine(cfg, sink)
    start = time.monotonic()
    engine.new_problem(str(image), model)
    engine.wait()
    return runs[0] if runs else None, tools, notices, time.monotonic() - start


def report(tag=None):
    """Re-score everything stored in e2e.jsonl with the current code, and summarise it per model."""
    expected = json.loads((PROBLEMS / "expected.json").read_text())
    rows = [json.loads(line) for line in RESULTS.read_text().splitlines()]
    models = {}
    for d in rows:
        if tag is not None and d["tag"] != tag:
            continue
        if d["text"]:
            d["correct"], d["missing"] = score(d["problem"], d["text"], expected[d["problem"]])
            d["misread"] = misreads(d["problem"], d["text"])
        models.setdefault((d["tag"], d["model"]), []).append(d)
    print(f"{'model':24}{'correct':>8}{'boxed':>7}{'misread':>8}{'avg s':>7}{'t/s':>7}{'python':>7}")
    for (t, model), runs in models.items():
        n = len(runs)
        name = f"{model} [{t}]" if t else model
        tps = [r["meta"]["gen_tps"] for r in runs if r["meta"].get("gen_tps")]
        print(f"{name:24}{sum(r['correct'] for r in runs):>5}/{n:<2}{sum(bool(answers.boxed(r['text'])) for r in runs):>4}/{n:<2}"
              f"{sum(bool(r['misread']) for r in runs):>5}/{n:<2}{sum(r['wall_s'] for r in runs) / n:>7.0f}"
              f"{(sum(tps) / len(tps)) if tps else 0:>7.1f}{sum(r['python_runs'] for r in runs) / n:>7.1f}")
    for (t, model), runs in models.items():
        for r in runs:
            if not r["correct"] or r["misread"] or r["notices"]:
                print(f"  {model} [{t}] {r['problem']}: correct={r['correct']} missing={r['missing']} misread={r['misread']} {r['notices'] or ''}")


def main():
    if "--report" in sys.argv:
        return report()
    ap = argparse.ArgumentParser()
    ap.add_argument("--models", nargs="+", default=["accurate", "alt"])
    ap.add_argument("--problems", nargs="+")
    ap.add_argument("--repeat", type=int, default=1)
    ap.add_argument("--tag", default="")
    ap.add_argument("--variant", action="append", default=[])
    a = ap.parse_args()
    cfg, err = config.load()
    if err:
        print(err, file=sys.stderr)
    cfg["fallback"] = {"enabled": False, "order": []}   # a fallback would credit the wrong model

    for spec in a.variant:      # same server, different sampling: NAME=MODEL:key=value,...
        name, rest = spec.split("=", 1)
        base, _, sampling = rest.partition(":")
        entry = dict(cfg["models"][base])
        entry.update(server_model=base, label=name, sampling={**entry["sampling"], **{k: float(v) for k, v in (kv.split("=") for kv in sampling.split(","))}})
        cfg["models"][name] = entry

    expected = json.loads((PROBLEMS / "expected.json").read_text())
    ids = a.problems or list(expected)
    RESULTS.parent.mkdir(exist_ok=True)
    done = set()
    if RESULTS.exists():
        for line in RESULTS.read_text().splitlines():
            d = json.loads(line)
            done.add((d["tag"], d["model"], d["problem"], d["repeat"]))

    for model in a.models:
        for rep in range(a.repeat):
            for pid in ids:
                if (a.tag, model, pid, rep) in done:
                    continue
                run, tools, notices, wall = run_one(cfg, model, PROBLEMS / f"{pid}.png")
                row = {"tag": a.tag, "model": model, "problem": pid, "repeat": rep, "kind": expected[pid]["kind"], "wall_s": round(wall, 1),
                       "python_runs": len(tools), "notices": notices, "at": time.strftime("%Y-%m-%d %H:%M:%S")}
                if run:
                    correct, missing = score(pid, run["text"], expected[pid])
                    row.update(correct=correct, missing=missing, misread=misreads(pid, run["text"]), final=run["final"], meta=run["meta"], text=run["text"])
                else:
                    row.update(correct=False, missing=["no answer"], misread=[], final="", meta={}, text="")
                with RESULTS.open("a") as f:
                    f.write(json.dumps(row, ensure_ascii=False) + "\n")
                mark = "OK " if row["correct"] else "BAD"
                print(f"{mark} {model:13} {pid:24} {wall:6.1f}s  py={len(tools)}  tps={row['meta'].get('gen_tps')}  misread={row['misread']}  {row['missing'] or ''} {notices or ''}", flush=True)


if __name__ == "__main__":
    main()
