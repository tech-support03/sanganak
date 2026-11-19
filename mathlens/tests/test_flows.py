#!/usr/bin/env python3
"""Real models, real conversation features: verify, follow-up, second opinions, model swap, Stop."""
import json
import pathlib
import sys
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from mathlens import config  # noqa: E402
from mathlens.engine import Engine  # noqa: E402

cfg, _ = config.load()
IMAGE = str(HERE / "problems/physics-units-braking.png")
bad = []


def check(name, ok, detail=""):
    if not ok:
        bad.append(name)
    print(f"{'PASS' if ok else 'FAIL'}  {name}{'' if ok else f'   -> {detail}'}", flush=True)


events = []
engine = Engine(cfg, events.append)
take = lambda kind: [e for e in events if e["ev"] == kind]

engine.verify = True
engine.new_problem(IMAGE, "accurate")
engine.wait()
ends = take("run_end")
check("Verify solves twice", len(ends) == 2 and [e["ev"] for e in events if e["ev"] == "run_start"] and take("run_start")[1]["kind"] == "verify", len(ends))
cmp1 = take("comparison")
check("Verify compares the two answers", cmp1 and cmp1[0]["agree"] is True, cmp1)
print("   verify:", cmp1[0]["agree"] if cmp1 else None, "| a:", repr(cmp1[0]["a"][:70]) if cmp1 else "", "| b:", repr(cmp1[0]["b"][:70]) if cmp1 else "")
engine.verify = False

events.clear()
engine.followup("What average power does the brake dissipate over the stop, in kW? Answer in one short step.", "accurate")
engine.wait()
end = take("run_end")
check("a follow-up gets an answer", bool(end), events[-1:])
text = end[0]["text"] if end else ""
check("the follow-up keeps the conversation's numbers (375 kJ / 3 s = 125 kW)", "125" in text, text[-200:])
print("   follow-up answer:", repr(text[-120:]))
check("copy answer returns the follow-up's answer", "125" in engine.final_answer(), engine.final_answer())
sol = engine.full_solution()
check("copy solution holds the problem, the question and both answers", "Follow-up" in sol and "37.5" in sol and "125" in sol, sol[:200])

events.clear()
t = time.monotonic()
engine.second_opinion("alt")
engine.wait()
statuses = [e for e in events if e["ev"] == "status" and e.get("state") == "loading"]
check("switching to another local model shows the loading state", bool(statuses), [e for e in events if e["ev"] == "status"][:2])
meta = take("run_end")[0]["meta"] if take("run_end") else {}
print(f"   swap to alt: {time.monotonic() - t:.0f} s total, model load {meta.get('load_s')} s")
check("the second opinion is compared with the first answer", take("comparison") and take("comparison")[0]["agree"] is True, take("comparison"))

events.clear()
engine.second_opinion("claude")
engine.wait()
start, end = take("run_start")[0], take("run_end")
check("a Claude second opinion is labelled as cloud", start["cloud"] is True and "Anthropic" in start["notice"])
check("Claude agrees with the first answer", take("comparison") and take("comparison")[0]["agree"] is True, take("comparison"))
print("   claude:", end[0]["meta"]["model_name"] if end else None, end[0]["meta"]["elapsed"] if end else None, "s")
turns_before = len(engine.turns)
check("second opinions don't join the conversation", turns_before == 4, turns_before)

events.clear()
engine.rerun("accurate")
time.sleep(6)
engine.stop()
engine.wait()
check("Stop ends a run cleanly", take("run_cancelled") and not take("run_end"), [e["ev"] for e in events][-3:])
check("a stopped run records no answer", len(engine.turns) == 1, len(engine.turns))
print(f"failures: {len(bad)}")
sys.exit(bool(bad))
