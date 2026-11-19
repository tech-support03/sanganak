#!/usr/bin/env python3
"""Drive the real popup page with scripted events, and check the results inside WebKit.

No model or GPU is involved. Config and state live in a throwaway folder, wl-copy is
stubbed so the clipboard is untouched, and screenshots are WebKit page snapshots, so
nothing else on the screen is captured. Usage: test_popup.py [OUTDIR for snapshots]
"""
import json
import os
import pathlib
import sys
import tempfile

TMP = tempfile.mkdtemp(prefix="mathlens-test-")
# XDG_RUNTIME_DIR stays as it is: GTK finds the Wayland socket there.
os.environ.update(XDG_CONFIG_HOME=f"{TMP}/config", XDG_STATE_HOME=f"{TMP}/state", XDG_CACHE_HOME=f"{TMP}/cache")
HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import gi  # noqa: E402
gi.require_version("Gtk", "4.0")
gi.require_version("WebKit", "6.0")
from gi.repository import GLib, WebKit  # noqa: E402

from mathlens import app, config, theme  # noqa: E402

OUT = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else pathlib.Path(TMP)
PALETTE = pathlib.Path(TMP) / "colors"
PALETTE.write_text("#c76d30\n#637fa8\n#e2d4af\n#a8a4a2\n#0d0c13\n")
theme.RICE_COLORS = PALETTE
app.socket_path = lambda: pathlib.Path(TMP) / "mathlens.sock"    # never touch the real popup's socket
IMAGE = HERE / "problems/physics-circuit.png"

ANSWER = r"""## Problem
A resistor network. **Given:** $R_1 = 4\text{ \Omega}$ and $\mu = 5\,\text{\mu m}$.

## Solution
$$R_p = \frac{R_2 R_3}{R_2 + R_3} = \frac{18\text{ \Omega}^2}{9\text{ \Omega}} = 2\text{ \Omega}$$

Currency stays text: it costs $5 and then $10 more.

- item with `code`
- item with \(x^2\)

<script>window.__xss = 1</script><img src=x onerror="window.__xss = 2"><img src="https://example.invalid/leak.png">
[click me](javascript:window.__xss=3) ![remote](https://example.invalid/leak2.png)

$$\boxed{I_3 = \frac{4}{3}\text{ A}}$$
"""


class Recorder:
    """Stands in for the engine, and records what the page asks for."""
    verify = False
    calls = []

    def stop(self): self.calls.append("stop")
    def rerun(self, model): self.calls.append(f"rerun:{model}")
    def followup(self, text, model): self.calls.append(f"followup:{text}:{model}")
    def second_opinion(self, model): self.calls.append(f"second:{model}")
    def new_problem(self, image, model): self.calls.append(f"new:{model}")
    def final_answer(self): return r"I_3 = \frac{4}{3}\text{ A}"
    def full_solution(self): return "## Problem\nfull text"


copied = []


class FakeCopy:
    returncode = 0
    def __init__(self, *a, **k): pass
    def communicate(self, data, timeout=None): copied.append(data.decode())


app.subprocess = type("S", (), {"Popen": FakeCopy, "PIPE": -1, "DEVNULL": -3, "TimeoutExpired": TimeoutError})

cfg, _ = config.load()
popup = app.Popup(cfg, None, None)
popup.engine = Recorder()
results = []


def check(name, ok, detail=""):
    results.append(bool(ok))
    print(f"{'PASS' if ok else 'FAIL'}  {name}{'' if ok else f'   -> {detail}'}", flush=True)


def js(code, then):
    """Evaluate an expression in the page and pass its JSON-decoded value on."""
    def done(view, res):
        try:
            value = json.loads(view.evaluate_javascript_finish(res).to_json(0) or "null")
        except GLib.Error as e:
            value = f"JS error: {e.message}"
        then(value)
    popup.view.evaluate_javascript(code, -1, None, None, None, done)


def snapshot(name, then):
    def done(view, res):
        view.get_snapshot_finish(res).save_to_png(str(OUT / name))
        then()
    popup.view.get_snapshot(WebKit.SnapshotRegion.VISIBLE, WebKit.SnapshotOptions.TRANSPARENT_BACKGROUND, None, done)


def steps(*fns):
    """Run async steps in order; each receives next()."""
    queue = list(fns)

    def next_step(*_):
        if not queue:
            return False
        fn = queue.pop(0)
        GLib.timeout_add(60, lambda: (fn(next_step), False)[1])
        return False
    next_step()


ev = popup.push


def feed_run(next_):
    ev({"ev": "run_start", "run": 1, "kind": "answer", "model": "accurate", "label": "accurate", "cloud": False, "notice": "", "user_text": None})
    ev({"ev": "status", "run": 1, "state": "loading", "text": "Loading accurate model…"})
    snapshot("1-loading.png", next_)


def feed_thinking(next_):
    ev({"ev": "status", "run": 1, "state": "generating", "text": ""})
    ev({"ev": "thinking", "run": 1, "delta": "First find the parallel part. <img src=x onerror=\"window.__xss=4\"> "})
    ev({"ev": "tool_call", "run": 1, "id": "a", "code": "print(6*3/(6+3))  # <b>not bold</b>"})
    ev({"ev": "tool_result", "run": 1, "id": "a", "ok": True, "output": "2.0 <script>window.__xss=5</script>", "seconds": 0.02})
    ev({"ev": "thinking", "run": 1, "delta": "So the total is six ohms."})
    for piece in (ANSWER[:40], ANSWER[40:]):
        ev({"ev": "answer", "run": 1, "delta": piece})
    GLib.timeout_add(300, lambda: (next_(), False)[1])


def end_run(next_):
    ev({"ev": "run_end", "run": 1, "text": ANSWER, "final": "I_3", "meta": {"backend": "accurate", "label": "accurate", "model_name": "Qwen3.8-27B",
        "cloud": False, "elapsed": 73.7, "load_s": 11.7, "gen_tps": 37.0, "tool_calls": 1, "truncated": False}})
    GLib.timeout_add(200, lambda: (next_(), False)[1])


def check_render(next_):
    js("""JSON.stringify({
        errors: document.querySelectorAll('.katex-error').length,
        katex: document.querySelectorAll('.answer .katex').length,
        boxed: document.querySelectorAll('.answer .fbox').length,
        xss: window.__xss === undefined ? null : window.__xss,
        imgs: document.querySelectorAll('.answer img, .think img').length,
        links: document.querySelectorAll('.answer a').length,
        scripts: document.querySelectorAll('.answer script, .think script, .tool script').length,
        escaped: document.querySelector('.answer').textContent.includes('<script>'),
        dollars: document.querySelector('.answer').textContent.includes('$5'),
        toolOut: document.querySelector('.tool .out').textContent,
        bold: document.querySelectorAll('.tool b').length,
        h2: getComputedStyle(document.querySelector('.answer h2')).textTransform,
        bg: getComputedStyle(document.body).backgroundColor,
        sans: getComputedStyle(document.body).fontFamily,
        copyOff: document.getElementById('copyAnswer').disabled,
        followOff: document.getElementById('followup').disabled,
        rerun: document.getElementById('rerun').textContent,
        meta: document.querySelector('.meta').textContent,
    })""", lambda v: (_report_render(json.loads(v)), next_()))


def _report_render(r):
    check("every formula renders, including \\text{ \\Omega}", r["errors"] == 0 and r["katex"] == 5, r)
    check("the boxed answer is drawn", r["boxed"] == 1, r)
    check("no injected script ran", r["xss"] is None, r["xss"])
    check("model output can't create images", r["imgs"] == 0, r["imgs"])
    check("model output can't create links", r["links"] == 0, r["links"])
    check("no script elements from model output", r["scripts"] == 0)
    check("raw HTML shows as literal text", r["escaped"])
    check("plain dollar amounts stay text", r["dollars"])
    check("tool output is literal text", "<script>" in r["toolOut"] and r["bold"] == 0, r["toolOut"])
    check("headings use the rice style", r["h2"] == "uppercase")
    check("background is translucent base colour", r["bg"] == "rgba(13, 12, 19, 0.88)", r["bg"])
    check("rice font stack applied", "SF Pro Text" in r["sans"] and "Noto Sans" in r["sans"], r["sans"])
    check("buttons enabled once answered", not r["copyOff"] and not r["followOff"])
    check("Re-run is back after the run", r["rerun"] == "Re-run", r["rerun"])
    check("shows backend and time", "accurate" in r["meta"] and "73.7 s" in r["meta"] and "on this PC" in r["meta"], r["meta"])


def toggle_thinking(next_):
    js("(()=>{const t=document.querySelector('.think');const a=t.classList.contains('open');document.querySelector('.think-head').click();return JSON.stringify([a,t.classList.contains('open'),document.querySelector('.think-head').textContent]);})()",
       lambda v: (check("thinking starts collapsed and expands on click", json.loads(v)[:2] == [False, True], v),
                  check("thinking label reports time and python runs", "Thought for" in json.loads(v)[2] and "1 python run" in json.loads(v)[2], v),
                  GLib.timeout_add(450, lambda: (snapshot("2-answer.png", next_), False)[1])))


def keyboard(next_):
    popup.engine.calls.clear()
    press = lambda key, ctrl=False, shift=False: f"document.dispatchEvent(new KeyboardEvent('keydown',{{key:'{key}',ctrlKey:{str(ctrl).lower()},shiftKey:{str(shift).lower()},bubbles:true}}));"
    js(press("2", ctrl=True) + press("R", ctrl=True) + press("A", ctrl=True, shift=True) + press("C", ctrl=True, shift=True) + "1", lambda _:
       GLib.timeout_add(200, lambda: (_report_keys(), next_(), False)[2]))


def _report_keys():
    check("Ctrl+2 picks alt and remembers it", config.read_state().get("model") == "alt", config.read_state())
    check("Ctrl+R re-runs with the picked model", "rerun:alt" in popup.engine.calls, popup.engine.calls)
    check("copy answer sends the boxed answer", copied and copied[0].startswith("I_3"), copied)
    check("copy solution sends the Markdown", len(copied) > 1 and copied[1].startswith("## Problem"), copied)


def buttons(next_):
    ev({"ev": "clear"})
    ev({"ev": "run_start", "run": 2, "kind": "answer", "model": "accurate", "label": "accurate", "cloud": False, "notice": "", "user_text": None})
    ev({"ev": "run_end", "run": 2, "text": "Answer \\boxed{\\frac{5}{2}}", "final": "5", "meta": {"backend": "accurate", "label": "accurate", "model_name": "x", "cloud": False, "elapsed": 1, "tool_calls": 0, "truncated": False}})
    js("""(()=>{const f=document.getElementById('followup');f.value='why?';f.dispatchEvent(new Event('input'));
        f.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));
        document.getElementById('second').click();
        const items=[...document.querySelectorAll('#secondMenu button')].map(b=>b.textContent);
        const open=document.getElementById('secondMenu').classList.contains('open');
        document.querySelector('#secondMenu button').click();
        return JSON.stringify({items,open,value:f.value,height:f.offsetHeight,box:document.querySelectorAll('.answer .fbox').length,raw:document.querySelector('.answer').textContent.includes('boxed')});})()""",
       lambda v: GLib.timeout_add(150, lambda: (_report_buttons(json.loads(v)), next_(), False)[2]))


def _report_buttons(r):
    check("a bare \\boxed{} without $ still renders as math", r["box"] == 1 and not r["raw"], r)
    check("the empty follow-up box is one line tall", r["height"] < 60, r["height"])
    check("Enter sends the follow-up and clears the box", any(c.startswith("followup:why?") for c in popup.engine.calls) and r["value"] == "", popup.engine.calls)
    check("second-opinion menu leaves out the model that answered", r["open"] and not any(i.startswith("accurate") for i in r["items"]) and len(r["items"]) == 2, r)
    check("second-opinion menu starts that model", any(c.startswith("second:") for c in popup.engine.calls), popup.engine.calls)


def cloud_and_disagree(next_):
    ev({"ev": "run_start", "run": 3, "kind": "second", "model": "alt", "label": "alt", "cloud": False, "notice": "", "user_text": None})
    ev({"ev": "fallback", "run": 3, "from": "alt", "to": "claude", "label": "Claude", "reason": "The local model server isn't reachable.", "cloud": True,
        "notice": "Sent to Anthropic through Claude Code, on your subscription."})
    ev({"ev": "answer", "run": 3, "delta": "Other answer \\boxed{9}"})
    ev({"ev": "run_end", "run": 3, "text": "Other answer \\boxed{9}", "final": "9", "meta": {"backend": "claude", "label": "Claude", "model_name": "Claude Code", "cloud": True, "elapsed": 12.4, "tool_calls": 0, "truncated": False}})
    ev({"ev": "comparison", "kind": "second", "agree": False, "a": "5", "b": "9", "label_a": "accurate", "label_b": "Claude"})
    ev({"ev": "run_start", "run": 4, "kind": "followup", "model": "claude", "label": "Claude", "cloud": True, "notice": "Sent to Anthropic through Claude Code, on your subscription.", "user_text": "<b>why</b> though?"})
    ev({"ev": "run_error", "run": 4, "message": "Claude Code exited with 1: no error output. Is it logged in? Run: claude auth status"})
    GLib.timeout_add(300, lambda: (js("""JSON.stringify({
        text: document.getElementById('runs').textContent,
        cloudTags: document.querySelectorAll('.tag.cloud').length,
        warn: document.querySelectorAll('.banner.warn').length,
        cloudBanners: document.querySelectorAll('.banner.cloud').length,
        you: document.querySelector('.you').textContent, youBold: document.querySelectorAll('.you b').length,
    })""", lambda v: (_report_cloud(json.loads(v)), snapshot("3-cloud.png", next_))), False)[1])


def _report_cloud(r):
    t = r["text"]
    check("fallback explains why and names the next backend", "alt couldn't answer" in t and "Trying Claude instead" in t, t[:200])
    check("cloud use is labelled", r["cloudTags"] >= 2 and r["cloudBanners"] >= 2, r)
    check("the cloud notice names Anthropic", "Sent to Anthropic" in t)
    check("disagreement is a visible warning with both answers", "final answers disagree" in t and "accurate: 5" in t and "Claude: 9" in t, t[-300:])
    check("a backend error is shown clearly", "claude auth status" in t)
    check("your follow-up text is literal", r["you"] == "<b>why</b> though?" and r["youBold"] == 0, r)


def live_theme(next_):
    PALETTE.write_text("#3fa7d6\n#59cd90\n#fac05e\n#f79d84\n#10141c\n")
    probe = """JSON.stringify({a:getComputedStyle(document.documentElement).getPropertyValue('--accent'),b:getComputedStyle(document.body).backgroundColor})"""
    tries = [20]

    def poll():      # the colours fade over 380 ms, and a busy GPU can delay the fade's first frame
        def got(v):
            r = json.loads(v)
            done = r["a"].strip() == "#3fa7d6" and "16, 20, 28" in r["b"]
            tries[0] -= 1
            if done or tries[0] == 0:
                check("recolours live when the palette file changes", done, v)
                next_()
            else:
                GLib.timeout_add(200, poll)
        js(probe, got)
        return False
    GLib.timeout_add(300, poll)


def esc_closes(next_):
    js("document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}));1", lambda _:
       GLib.timeout_add(250, lambda: (check("Esc hides the window and stops the run", not popup.win.get_visible() and "stop" in popup.engine.calls, popup.engine.calls), next_(), False)[2]))


def reopen(next_):
    popup.engine.calls.clear()
    popup._handle({"cmd": "open", "image": str(IMAGE), "model": "accurate"})
    GLib.timeout_add(350, lambda: (js("""JSON.stringify({sel:document.querySelector('.seg[aria-checked="true"]').textContent,runs:document.querySelectorAll('.run').length,shot:document.getElementById('shotImg').naturalWidth})""",
        lambda v: (_report_reopen(json.loads(v)), next_())), False)[1])


def _report_reopen(r):
    check("capture reopens the window with the new image", popup.win.get_visible() and r["shot"] > 0 and r["runs"] == 0, r)
    check("--model shows in the switcher and starts that model", r["sel"] == "accurate" and "new:accurate" in popup.engine.calls, (r, popup.engine.calls))
    check("--model is one-off, not remembered", config.read_state().get("model") == "alt", config.read_state())


def aligned_box(next_):
    ev({"ev": "clear"})
    ev({"ev": "run_start", "run": 9, "kind": "answer", "model": "accurate", "label": "accurate", "cloud": False, "notice": "", "user_text": None})
    ev({"ev": "run_end", "run": 9, "final": "x", "meta": {"backend": "accurate", "label": "accurate", "model_name": "x", "cloud": False, "elapsed": 1, "tool_calls": 0, "truncated": False},
        "text": "Done.\n\n\\boxed{\\begin{aligned} &\\text{(a) } 8.33 \\text{ m s}^{-2} \\\\ &\\text{(b) } 37.5 \\text{ m} \\end{aligned}}"})
    js("""JSON.stringify({err:document.querySelectorAll('.katex-error').length,box:document.querySelectorAll('.answer .fbox').length,raw:document.querySelector('.answer').textContent.includes('begin')})""",
       lambda v: (check("a real multi-part aligned box renders", json.loads(v) == {"err": 0, "box": 1, "raw": False}, v), next_()))


def idle_exit(next_):
    """Hidden for longer than idle_exit_minutes, the process quits to give its memory back."""
    popup.exit_code = 1 if results.count(False) else 0
    popup.cfg["general"]["idle_exit_minutes"] = 0.02     # 1.2 s
    popup.engine.calls.clear()
    popup._close()
    print(f"{len(results)} checks, {results.count(False)} failed before the idle-exit check. Snapshots in {OUT}", flush=True)
    popup.idle_checked = True    # gtk.quit() must now come from the idle timer


def begin():
    if not popup.page_ready:
        return True
    popup.win.present()
    ev({"ev": "problem", "image": app.thumbnail(IMAGE)})
    steps(feed_run, feed_thinking, end_run, check_render, toggle_thinking, keyboard, buttons, cloud_and_disagree, live_theme, esc_closes, reopen, aligned_box, idle_exit)
    return False


GLib.timeout_add(100, begin)
GLib.timeout_add_seconds(60, lambda: (print("TIMEOUT: the test hung"), os._exit(2))[1])
popup.exit_code = 2
popup.idle_checked = False
popup.run()
check("hidden past the limit, the popup quits by itself", popup.idle_checked)
print(f"{len(results)} checks, {results.count(False)} failed.", flush=True)
sys.exit(1 if results.count(False) else 0)
