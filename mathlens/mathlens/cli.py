"""Command line. Stays free of GTK imports so the keybind's client path starts fast."""
import argparse
import json
import os
import pathlib
import shutil
import socket
import subprocess
import sys

from . import config

HELP = """\
mathlens: a local Google Lens for homework

  mathlens                      drag a box around a problem and solve it (Super+Shift+S)
  mathlens --model NAME         the same, with NAME for this one problem
  mathlens --image FILE         solve an existing image instead of capturing one
  mathlens --cycle-model        switch the default model (Super+Ctrl+S)
  mathlens --list-models        show the models and which is the default
  mathlens solve --image FILE [--model NAME] [--verify] [--json]
                                solve without the popup and print the result
  mathlens backend render|install|status|models-dir
                                write llama-swap's config, install its service, check it,
                                or print where the models live
"""


def socket_path():
    return pathlib.Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")) / "mathlens.sock"


def send(message):
    """Pass a request to the running popup process. False if there isn't one."""
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(2)
            s.connect(str(socket_path()))
            s.sendall(json.dumps(message).encode() + b"\n")
        return True
    except OSError:
        return False


def spawn_popup(message):
    """Start the popup process detached, so a terminal running mathlens gets its prompt back."""
    log = config.CACHE_DIR / "popup.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    with open(log, "ab") as out:
        subprocess.Popen([sys.executable, str(config.ROOT / "bin/mathlens"), "--serve", json.dumps(message)],
                         stdin=subprocess.DEVNULL, stdout=out, stderr=out, start_new_session=True)


def notify(title, body=""):
    if shutil.which("notify-send"):
        subprocess.run(["notify-send", "-a", "mathlens", title, body], check=False)


def fail(message):
    print(f"mathlens: {message}", file=sys.stderr)
    notify("mathlens", message)
    return 1


def cmd_open(args, cfg):
    from . import capture

    if args.model and args.model not in cfg["models"]:
        return fail(f"unknown model {args.model!r}. Choose from: {', '.join(cfg['models'])}")
    if args.image:
        image = pathlib.Path(args.image).expanduser().resolve()
        if not image.is_file():
            return fail(f"no such image: {image}")
    else:
        try:
            image = capture.capture(cfg)
        except capture.CaptureError as e:
            return fail(str(e))
        if image is None:
            return 0
    message = {"cmd": "open", "image": str(image), "model": args.model}
    if not send(message):
        spawn_popup(message)
    return 0


def cmd_cycle(cfg):
    new = config.cycle_model(cfg)
    entry = cfg["models"][new]
    send({"cmd": "sync"})
    where = "sent to the cloud" if entry["kind"] != "local" else "runs on this PC"
    notify(f"mathlens: {entry.get('label', new)}", f"Default model is now {entry.get('name') or entry.get('label', new)} ({where}).")
    print(new)
    return 0


def cmd_list(cfg):
    cur = config.current_model(cfg)
    for key, m in cfg["models"].items():
        print(f"{'*' if key == cur else ' '} {key:10} {m['kind']:7} {m.get('name') or '(Claude Code default)'}")
    return 0


def cmd_solve(argv, cfg):
    from .engine import Engine

    ap = argparse.ArgumentParser(prog="mathlens solve")
    ap.add_argument("--image", required=True)
    ap.add_argument("--model", default=None)
    ap.add_argument("--verify", action="store_true")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args(argv)
    model = a.model or config.current_model(cfg)
    if model not in cfg["models"]:
        return fail(f"unknown model {model!r}")
    runs, tools, comparison, notices = [], [], None, []

    def sink(ev):
        nonlocal comparison
        kind = ev.get("ev")
        if kind == "run_end":
            runs.append({"meta": ev["meta"], "final": ev["final"], "text": ev["text"]})
        elif kind == "tool_call":
            tools.append({"code": ev["code"]})
        elif kind == "tool_result" and tools:
            tools[-1].update(output=ev["output"], ok=ev["ok"], seconds=ev["seconds"])
        elif kind == "comparison":
            comparison = {k: ev[k] for k in ("agree", "a", "b")}
        elif kind == "fallback":
            notices.append(f"fell back from {ev['from']} to {ev['label']}: {ev['reason']}")
        elif kind == "run_error":
            notices.append(f"error: {ev['message']}")
        elif kind == "thinking" and not a.json:
            pass
        elif kind == "answer" and not a.json:
            sys.stdout.write(ev["delta"])
            sys.stdout.flush()

    engine = Engine(cfg, sink)
    engine.verify = a.verify
    engine.new_problem(str(pathlib.Path(a.image).expanduser().resolve()), model)
    engine.wait()
    if a.json:
        print(json.dumps({"model": model, "runs": runs, "tools": tools, "comparison": comparison, "notices": notices}, ensure_ascii=False))
    else:
        print()
        for n in notices:
            print(n, file=sys.stderr)
        if runs:
            print(f"[{json.dumps(runs[0]['meta'])}]", file=sys.stderr)
    return 0 if runs else 1


def cmd_backend(argv, cfg):
    from . import swap

    action = argv[0] if argv else "status"
    if action == "render":
        print(swap.render(cfg))
        check = swap.validate()
        print((check.stdout + check.stderr).strip() or "valid")
        return check.returncode
    if action == "install":
        missing = swap.missing_files(cfg)
        if missing:
            return fail("missing model files:\n  " + "\n  ".join(missing))
        swap.install(cfg)
        print("llama-swap is installed and running as a user service.")
        return 0
    if action == "models-dir":
        print(config.expand(cfg["local"]["models_dir"]))
        return 0
    if action == "status":
        subprocess.run(["systemctl", "--user", "--no-pager", "--lines=0", "status", "llama-swap.service"], check=False)
        from .backends import get_json
        try:
            print("running:", json.dumps(get_json(cfg["local"]["endpoint"].rstrip("/") + "/running")))
        except Exception as e:
            print(f"not reachable: {e}")
        return 0
    return fail(f"unknown backend action {action!r}")


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    cfg, error = config.load()
    if error:
        print(f"mathlens: {error}", file=sys.stderr)
    if argv and argv[0] == "--serve":
        from . import app
        return app.main(cfg, json.loads(argv[1]) if len(argv) > 1 else None, error)
    if argv and argv[0] == "solve":
        return cmd_solve(argv[1:], cfg)
    if argv and argv[0] == "backend":
        return cmd_backend(argv[1:], cfg)
    if argv and argv[0] in ("-h", "--help", "help"):
        print(HELP)
        return 0
    ap = argparse.ArgumentParser(prog="mathlens", add_help=False)
    ap.add_argument("--model")
    ap.add_argument("--image")
    ap.add_argument("--cycle-model", action="store_true")
    ap.add_argument("--list-models", action="store_true")
    args, unknown = ap.parse_known_args(argv)
    if unknown:
        print(HELP, file=sys.stderr)
        return fail(f"unknown arguments: {' '.join(unknown)}")
    if args.cycle_model:
        return cmd_cycle(cfg)
    if args.list_models:
        return cmd_list(cfg)
    return cmd_open(args, cfg)
