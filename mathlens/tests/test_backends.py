#!/usr/bin/env python3
"""Fallback, model memory and capture, with no model, GPU or network: Claude Code is mocked."""
import json
import os
import pathlib
import sys
import tempfile
from unittest import mock

TMP = tempfile.mkdtemp(prefix="mathlens-test-")
os.environ.update(XDG_CONFIG_HOME=f"{TMP}/config", XDG_STATE_HOME=f"{TMP}/state", XDG_CACHE_HOME=f"{TMP}/cache")
HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from mathlens import backends, capture, config  # noqa: E402
from mathlens.engine import Engine  # noqa: E402

IMAGE = str(HERE / "problems/algebra-rational.png")
bad = []


def check(name, ok, detail=""):
    if not ok:
        bad.append(name)
    print(f"{'PASS' if ok else 'FAIL'}  {name}{'' if ok else f'   -> {detail}'}", flush=True)


cfg, _ = config.load()
cfg["local"]["endpoint"] = "http://127.0.0.1:9"     # nothing listens: the "local server is down"
claude_calls = []


def fake_claude(self, turns, emit, cancel):
    claude_calls.append(turns)
    return {"text": "Answer \\boxed{9}", "reasoning": "", "meta": {
        "backend": self.key, "label": "Claude", "model_name": "Claude Code", "cloud": True,
        "elapsed": 1.0, "tool_calls": 0, "truncated": False}}


backends.Claude.run = fake_claude


def solve(model, cfg_=None):
    events = []
    engine = Engine(cfg_ or cfg, events.append)
    engine.new_problem(IMAGE, model)
    engine.wait()
    return events, engine


def kinds(events, kind):
    return [e for e in events if e["ev"] == kind]


# --- the models on offer ----------------------------------------------------
check("only accurate, alt and Claude are on offer", list(cfg["models"]) == ["accurate", "alt", "claude"], list(cfg["models"]))
check("accurate is the first-run default", cfg["general"]["default_model"] == "accurate")
check("no cloud backend needs an API key", not any("key_file" in m for m in cfg["models"].values()))

# --- fallback -------------------------------------------------------------
events, _ = solve("accurate")
fb = kinds(events, "fallback")
check("local down: falls back to Claude, and says so", len(fb) == 1 and fb[0]["to"] == "claude" and fb[0]["cloud"] and "isn't reachable" in fb[0]["reason"], fb)
check("the fallback carries the cloud notice", fb and "Anthropic" in fb[0]["notice"], fb)
check("the answer credits the backend that gave it", kinds(events, "run_end")[0]["meta"]["backend"] == "claude")

off = json.loads(json.dumps(cfg)); off["fallback"]["enabled"] = False
claude_calls.clear()
events, _ = solve("accurate", off)
check("fallback off: an error, and nothing leaves this PC", kinds(events, "run_error") and not kinds(events, "fallback") and not claude_calls, events)

one = json.loads(json.dumps(cfg)); one["fallback"]["order"] = ["alt", "claude"]
check("fallback order comes from config", Engine(one, print)._chain("accurate") == ["accurate", "alt", "claude"])
check("selecting a cloud model never falls back", Engine(cfg, print)._chain("claude") == ["claude"])

# --- Claude's command line ------------------------------------------------
with mock.patch("shutil.which", return_value="/usr/bin/claude"):
    cmd = backends.Claude("claude", cfg)._command([{"role": "user", "text": "x"}])
check("Claude is told the python tool isn't available", cfg["prompt"]["no_tool_note"] in cmd[cmd.index("--system-prompt") + 1])
check("Claude can only read", cmd[cmd.index("--tools") + 1] == "Read" and cmd[cmd.index("--allowedTools") + 1] == "Read", cmd)

# --- model memory ---------------------------------------------------------
config.write_state(model="accurate")
order = [config.cycle_model(cfg) for _ in range(3)]
check("cycling walks all three and wraps", order == ["alt", "claude", "accurate"], order)
check("the choice is remembered", json.loads(config.STATE_PATH.read_text())["model"] == "accurate")
for removed in ("fast", "gemini"):
    config.write_state(model=removed)
    check(f"a remembered {removed!r} falls back to the default", config.current_model(cfg) == "accurate", config.current_model(cfg))

# --- capture, with a stand-in for the interactive slurp ---------------------
fakebin = pathlib.Path(TMP) / "bin"; fakebin.mkdir()
slurp = fakebin / "slurp"
slurp.write_text('#!/bin/sh\necho "$@" > "$(dirname "$0")/args"\ncat "$(dirname "$0")/answer"; exit "$(cat "$(dirname "$0")/code")"\n')
slurp.chmod(0o755)
(fakebin / "answer").write_text("0,0 4x4\n"); (fakebin / "code").write_text("0")
with mock.patch.dict(os.environ, {"PATH": f"{fakebin}:{os.environ['PATH']}"}):
    shot = capture.capture(cfg)
    check("grim saves the selected region as a PNG", shot and shot.read_bytes()[:4] == b"\x89PNG", shot)
    check("the selection uses the theme's colours", " -c " in " " + (fakebin / "args").read_text() and "ff" in (fakebin / "args").read_text())
    (fakebin / "answer").write_text(""); (fakebin / "code").write_text("1")
    check("cancelling the selection does nothing", capture.capture(cfg) is None)
for i in range(40):
    (capture.captures_dir() / f"old-{i:02}.png").write_bytes(b"x")
capture.prune(30)
check("old captures are pruned to the limit", len(list(capture.captures_dir().glob("*.png"))) == 30)

print(f"failures: {len(bad)}")
sys.exit(bool(bad))
