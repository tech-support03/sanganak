#!/usr/bin/env python3
"""bench.py — load a llama-server config and time it on a real image problem.

Starts llama-server with the given args, measures load time (spawn → /health),
VRAM (card sysfs) and RAM, sends one image problem (non-streaming, thinking on)
and reports llama-server's own timings: image+prompt tokens/s and generation
tokens/s. Prints one JSON line; the model's answer goes to --save if given.

  bench.py --name accurate --image tests/problems/calculus-integral.png \
      [--sampling '{"temperature":0.6,...}'] -- -m model.gguf --mmproj mm.gguf ...
"""
import argparse
import base64
import glob
import json
import os
import pathlib
import signal
import subprocess
import sys
import time
import urllib.request

PORT = 18080
PROMPT = ("Transcribe the problem in the image exactly, then solve it step by step. "
          "End with the final answer in \\boxed{}.")


def vram_card():
    best = None
    for c in glob.glob("/sys/class/drm/card*/device/mem_info_vram_total"):
        tot = int(open(c).read())
        if best is None or tot > best[1]:
            best = (os.path.dirname(c), tot)
    return best[0]


def vram_used(card):
    return int(open(f"{card}/mem_info_vram_used").read()) // 1048576


def ram_avail():
    for line in open("/proc/meminfo"):
        if line.startswith("MemAvailable"):
            return int(line.split()[1]) // 1024


def post(path, body, timeout=900):
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}{path}", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", required=True)
    ap.add_argument("--image", required=True)
    ap.add_argument("--sampling", default="{}")
    ap.add_argument("--max-tokens", type=int, default=12000)
    ap.add_argument("--save")
    ap.add_argument("--log")
    ap.add_argument("server_args", nargs=argparse.REMAINDER)
    a = ap.parse_args()
    args = [x for x in a.server_args if x != "--"]

    card = vram_card()
    v0, r0 = vram_used(card), ram_avail()
    log = open(a.log or os.devnull, "w")
    t0 = time.monotonic()
    proc = subprocess.Popen(["llama-server", "--host", "127.0.0.1", "--port", str(PORT), *args],
                            stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
    try:
        while True:
            if proc.poll() is not None:
                print(json.dumps({"name": a.name, "error": f"llama-server exited {proc.returncode}"}))
                return 1
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{PORT}/health", timeout=1) as r:
                    if r.status == 200:
                        break
            except Exception:
                pass
            time.sleep(0.25)
        load_s = time.monotonic() - t0
        v1, r1 = vram_used(card), ram_avail()

        img = base64.b64encode(pathlib.Path(a.image).read_bytes()).decode()
        body = {"messages": [{"role": "user", "content": [
                    {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{img}"}},
                    {"type": "text", "text": PROMPT}]}],
                "max_tokens": a.max_tokens, "stream": False, **json.loads(a.sampling)}
        t1 = time.monotonic()
        res = post("/v1/chat/completions", body)
        wall = time.monotonic() - t1
        t = res.get("timings", {})
        v2 = vram_used(card)
        msg = res["choices"][0]["message"]
        out = {
            "name": a.name, "load_s": round(load_s, 1),
            "vram_model_mib": v1 - v0, "vram_peak_used_mib": v2, "vram_free_mib": 16368 - v2,
            "ram_used_mib": r0 - r1,
            "prompt_tokens": t.get("prompt_n"), "prompt_tps": round(t.get("prompt_per_second", 0), 1),
            "gen_tokens": t.get("predicted_n"), "gen_tps": round(t.get("predicted_per_second", 0), 1),
            "wall_s": round(wall, 1), "finish": res["choices"][0].get("finish_reason"),
        }
        if a.save:
            pathlib.Path(a.save).write_text(
                "## reasoning\n" + (msg.get("reasoning_content") or "") + "\n\n## answer\n" + (msg.get("content") or ""))
        print(json.dumps(out))
        return 0
    finally:
        os.killpg(proc.pid, signal.SIGTERM)
        try:
            proc.wait(timeout=20)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid, signal.SIGKILL)


if __name__ == "__main__":
    sys.exit(main())
