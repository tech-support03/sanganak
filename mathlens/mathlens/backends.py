"""The two kinds of backend: local (llama-swap) and Claude Code.

Each backend's run(turns, emit, cancel) streams events through emit and returns
{text, reasoning, meta}. BackendError means "this backend couldn't serve the
request", which is what lets the engine try the next one in the fallback order.
"""
import base64
import http.client
import io
import json
import os
import shutil
import signal
import socket
import subprocess
import tempfile
import threading
import time
import urllib.parse

from . import sandbox


class BackendError(Exception):
    """The backend couldn't serve this request; the message is shown to the user."""


class Cancelled(Exception):
    pass


class Cancel:
    """Cancels a run from another thread by closing whatever it is blocked on."""

    def __init__(self):
        self._event = threading.Event()
        self._closers = []
        self._lock = threading.Lock()

    def set(self):
        with self._lock:
            self._event.set()
            closers, self._closers = self._closers, []
        for fn in closers:
            try:
                fn()
            except OSError:
                pass

    def is_set(self):
        return self._event.is_set()

    def attach(self, fn):
        with self._lock:
            if not self._event.is_set():
                self._closers.append(fn)
                return
        fn()

    def check(self):
        if self.is_set():
            raise Cancelled()


class HttpError(Exception):
    def __init__(self, status, body):
        super().__init__(f"HTTP {status}")
        self.status, self.body = status, body


def _connect(url, timeout):
    u = urllib.parse.urlsplit(url)
    cls = http.client.HTTPSConnection if u.scheme == "https" else http.client.HTTPConnection
    conn = cls(u.hostname, u.port, timeout=timeout)
    return conn, (u.path or "/") + (f"?{u.query}" if u.query else "")


def get_json(url, timeout=3):
    conn, path = _connect(url, timeout)
    try:
        conn.request("GET", path)
        resp = conn.getresponse()
        body = resp.read()
        if resp.status != 200:
            raise HttpError(resp.status, body.decode("utf-8", "replace"))
        return json.loads(body)
    finally:
        conn.close()


def sse_post(url, headers, body, cancel, timeout):
    """POST JSON and yield each server-sent event's parsed data."""
    conn, path = _connect(url, timeout)

    def close():
        if conn.sock is not None:
            conn.sock.shutdown(socket.SHUT_RDWR)

    try:
        conn.connect()
        cancel.attach(close)
        conn.request("POST", path, json.dumps(body), {"Content-Type": "application/json", **headers})
        resp = conn.getresponse()
        if resp.status != 200:
            raise HttpError(resp.status, resp.read().decode("utf-8", "replace"))
        for raw in resp:
            line = raw.decode("utf-8", "replace").rstrip("\r\n")
            if not line.startswith("data:"):
                continue
            data = line[5:].strip()
            if data == "[DONE]":
                return
            try:
                yield json.loads(data)
            except ValueError:
                continue
    finally:
        conn.close()


def prepare_image(path, cfg):
    """The screenshot as PNG bytes, scaled so a vision model can read it."""
    from PIL import Image

    img = Image.open(path)
    if img.mode in ("RGBA", "LA", "P"):
        img = img.convert("RGBA")
        canvas = Image.new("RGBA", img.size, "white")
        canvas.alpha_composite(img)
        img = canvas
    img = img.convert("RGB")
    long_side = max(img.size)
    lo, hi = cfg["image"]["min_side"], cfg["image"]["max_side"]
    scale = min(lo / long_side, 4.0) if long_side < lo else (hi / long_side if long_side > hi else 1.0)
    if scale != 1.0:
        img = img.resize((round(img.width * scale), round(img.height * scale)), Image.LANCZOS)
    out = io.BytesIO()
    img.save(out, "PNG")
    return out.getvalue()


def system_prompt(cfg, turns, has_tool):
    parts = [cfg["prompt"]["system"].strip()]
    if not has_tool:
        parts.append(cfg["prompt"]["no_tool_note"])
    if sum(t["role"] == "user" for t in turns) > 1:
        parts.append(cfg["prompt"]["followup_note"])
    return "\n\n".join(parts)


PYTHON_TOOL = {
    "type": "function",
    "function": {
        "name": "python",
        "description": "Run Python 3 in a sandbox with sympy and numpy installed. Use it for arithmetic, algebra, "
                       "calculus and numeric checks. There is no network or file access, and nothing carries over "
                       "between calls, so include all your definitions each time. print() what you need; the value "
                       "of a final bare expression is printed too.",
        "parameters": {
            "type": "object",
            "properties": {"code": {"type": "string", "description": "The Python source to run."}},
            "required": ["code"],
        },
    },
}


class Local:
    kind = "local"
    cloud = False

    def __init__(self, key, cfg):
        self.key, self.cfg = key, cfg
        self.model = cfg["models"][key]
        self.endpoint = cfg["local"]["endpoint"].rstrip("/")
        self.server_model = self.model.get("server_model", key)   # the llama-swap model id

    def _messages(self, turns):
        msgs = [{"role": "system", "content": system_prompt(self.cfg, turns, True)}]
        for t in turns:
            if t["role"] == "assistant":
                msgs.append({"role": "assistant", "content": t["text"]})
            elif t.get("image"):
                b64 = base64.b64encode(prepare_image(t["image"], self.cfg)).decode()
                msgs.append({"role": "user", "content": [
                    {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64}"}},
                    {"type": "text", "text": t["text"]}]})
            else:
                msgs.append({"role": "user", "content": t["text"]})
        return msgs

    def _is_loaded(self):
        data = get_json(f"{self.endpoint}/running")
        return any(m.get("model") == self.server_model and m.get("state") == "ready" for m in data.get("running", []))

    def run(self, turns, emit, cancel):
        name = self.model.get("label", self.key)
        try:
            cold = not self._is_loaded()
        except (OSError, http.client.HTTPException, ValueError, HttpError) as e:
            raise BackendError(f"The local model server isn't reachable at {self.endpoint} ({e}).") from e
        emit({"ev": "status", "state": "loading" if cold else "reading",
              "text": f"Loading {name} model…" if cold else "Reading the screenshot…"})

        started = time.monotonic()
        messages = self._messages(turns)
        limit = self.cfg["local"]["max_tool_rounds"]
        text_parts, reasoning_parts = [], []
        metrics = {"gen_tokens": 0, "gen_ms": 0.0, "prompt_tokens": 0, "prompt_ms": 0.0}
        first_token_at = None
        truncated = False
        tool_calls_run = 0

        for round_no in range(limit + 1):
            body = {"model": self.server_model, "messages": messages, "stream": True,
                    "max_tokens": self.cfg["local"]["max_tokens"], **self.model.get("sampling", {})}
            if round_no < limit:    # the last round has no tools, which forces a final answer
                body["tools"] = [PYTHON_TOOL]
            content, reasoning, calls = "", "", {}
            finish = None
            try:
                timeout = self.cfg["local"]["load_timeout_seconds"] + 60
                for chunk in sse_post(f"{self.endpoint}/v1/chat/completions", {}, body, cancel, timeout):
                    if "error" in chunk:
                        err = chunk["error"]
                        raise BackendError(f"The local model reported an error: {err.get('message', err) if isinstance(err, dict) else err}")
                    t = chunk.get("timings")
                    if t:
                        metrics["gen_tokens"] += t.get("predicted_n") or 0
                        metrics["gen_ms"] += t.get("predicted_ms") or 0.0
                        metrics["prompt_tokens"] += t.get("prompt_n") or 0
                        metrics["prompt_ms"] += t.get("prompt_ms") or 0.0
                    choices = chunk.get("choices") or []
                    if not choices:
                        continue
                    delta = choices[0].get("delta") or {}
                    finish = choices[0].get("finish_reason") or finish
                    r, c = delta.get("reasoning_content"), delta.get("content")
                    if first_token_at is None and (r or c or delta.get("tool_calls")):
                        first_token_at = time.monotonic()
                        emit({"ev": "status", "state": "generating", "text": ""})
                    if r:
                        reasoning += r
                        emit({"ev": "thinking", "delta": r})
                    if c:
                        if not content and text_parts:   # continuing after a tool call
                            emit({"ev": "answer", "delta": "\n\n"})
                        content += c
                        emit({"ev": "answer", "delta": c})
                    for tc in delta.get("tool_calls") or []:
                        slot = calls.setdefault(tc.get("index", 0), {"id": "", "name": "", "args": ""})
                        slot["id"] = tc.get("id") or slot["id"]
                        fn = tc.get("function") or {}
                        slot["name"] = fn.get("name") or slot["name"]
                        slot["args"] += fn.get("arguments") or ""
            except HttpError as e:
                raise BackendError(f"The local model server returned {e.status}: {_short(e.body)}") from e
            except (OSError, http.client.HTTPException) as e:
                cancel.check()
                raise BackendError(f"Lost the connection to the local model server ({e}).") from e
            cancel.check()

            if content:
                text_parts.append(content)
            if reasoning:
                reasoning_parts.append(reasoning)
            truncated = truncated or finish == "length"
            if not calls:
                break

            messages.append({"role": "assistant", "content": content, **({"reasoning_content": reasoning} if reasoning else {}),
                             "tool_calls": [{"id": c["id"], "type": "function",
                                             "function": {"name": c["name"], "arguments": c["args"]}}
                                            for _, c in sorted(calls.items())]})
            for _, call in sorted(calls.items()):
                tool_calls_run += 1
                messages.append({"role": "tool", "tool_call_id": call["id"], "content": self._run_tool(call, emit, cancel)})

        text = "".join(p if i == 0 else "\n\n" + p for i, p in enumerate(text_parts))
        if not text.strip():
            raise BackendError("The local model finished without writing an answer.")
        elapsed = time.monotonic() - started
        gen_s, prompt_s = metrics["gen_ms"] / 1000, metrics["prompt_ms"] / 1000
        meta = {"backend": self.key, "label": name, "model_name": self.model.get("name", self.key), "cloud": False,
                "elapsed": round(elapsed, 1), "tool_calls": tool_calls_run, "truncated": truncated,
                "gen_tokens": metrics["gen_tokens"],
                "gen_tps": round(metrics["gen_tokens"] / gen_s, 1) if gen_s else None,
                "prompt_tokens": metrics["prompt_tokens"],
                "prompt_tps": round(metrics["prompt_tokens"] / prompt_s, 1) if prompt_s else None}
        if cold and first_token_at:
            meta["load_s"] = round(max(first_token_at - started - prompt_s, 0.0), 1)
        return {"text": text, "reasoning": "\n\n".join(reasoning_parts), "meta": meta}

    def _run_tool(self, call, emit, cancel):
        cancel.check()
        try:
            code = json.loads(call["args"] or "{}").get("code", "")
        except (ValueError, AttributeError):
            code = None
        if call["name"] != "python" or not code:
            problem = f"unknown tool {call['name']!r}" if call["name"] != "python" else "the arguments must be JSON with a \"code\" string"
            emit({"ev": "tool_call", "id": call["id"], "code": call["args"]})
            emit({"ev": "tool_result", "id": call["id"], "ok": False, "output": f"Error: {problem}.", "seconds": 0})
            return f"Error: {problem}."
        emit({"ev": "tool_call", "id": call["id"], "code": code})
        s = self.cfg["sandbox"]
        result = sandbox.run(code, timeout=s["timeout_seconds"], memory_mib=s["memory_mib"], max_output=s["max_output_bytes"])
        emit({"ev": "tool_result", "id": call["id"], "ok": result["ok"], "output": result["output"], "seconds": result["seconds"]})
        return result["output"]


def _short(text, n=240):
    text = " ".join((text or "").split())
    try:
        err = json.loads(text).get("error")
        text = err.get("message", text) if isinstance(err, dict) else (err or text)
    except (ValueError, AttributeError):
        pass
    return text if len(text) <= n else text[:n] + "…"


class Claude:
    kind = "claude"
    cloud = True
    # Variables that could move Claude Code off the subscription and onto paid API billing.
    STRIP_PREFIXES = ("ANTHROPIC_", "CLAUDE_CODE_", "CLAUDECODE", "AWS_BEARER_TOKEN_BEDROCK")

    def __init__(self, key, cfg):
        self.key, self.cfg = key, cfg
        self.model = cfg["models"][key]

    @classmethod
    def clean_env(cls):
        return {k: v for k, v in os.environ.items() if not k.startswith(cls.STRIP_PREFIXES)}

    def _prompt(self, turns):
        lines = ["The problem is in the screenshot file problem.png in the current directory. "
                 "Read that file first, then follow your instructions."]
        users = [t for t in turns if t["role"] == "user"]
        if len(users) > 1:    # each call is stateless, so the conversation so far goes in the prompt
            lines.append("\nConversation so far:")
            for t in turns[:-1]:
                lines.append(f"\n[{t['role']}]\n{t['text']}")
            lines.append(f"\nNew question from the student:\n{turns[-1]['text']}")
        return "\n".join(lines)

    def _command(self, turns):
        exe = shutil.which("claude")
        if not exe:
            raise BackendError("The claude command isn't installed.")
        cmd = [exe, "-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
               "--restricted", "--safe-mode", "--strict-mcp-config", "--no-session-persistence", "--no-chrome",
               "--disable-slash-commands", "--permission-prompts", "none",
               "--tools", "Read", "--allowedTools", "Read",
               "--system-prompt", system_prompt(self.cfg, turns, False)]
        if self.model.get("name"):
            cmd += ["--model", self.model["name"]]
        if self.model.get("effort"):
            cmd += ["--effort", self.model["effort"]]
        return cmd

    def run(self, turns, emit, cancel):
        cmd = self._command(turns)
        image = next((t["image"] for t in turns if t.get("image")), None)
        emit({"ev": "status", "state": "reading", "text": "Waiting for Claude…"})
        started = time.monotonic()
        text, reasoning = "", ""
        result, model_name = None, ""
        with tempfile.TemporaryDirectory(prefix="mathlens-claude-") as work:
            if image:
                with open(os.path.join(work, "problem.png"), "wb") as f:
                    f.write(prepare_image(image, self.cfg))
            proc = subprocess.Popen(cmd, cwd=work, env=self.clean_env(), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, text=True, start_new_session=True)

            def stop():
                try:
                    os.killpg(proc.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass

            cancel.attach(stop)
            try:
                proc.stdin.write(self._prompt(turns))
                proc.stdin.close()
            except BrokenPipeError:
                pass
            started_output, pending_gap = False, False
            for line in proc.stdout:
                try:
                    ev = json.loads(line)
                except ValueError:
                    continue
                kind = ev.get("type")
                if kind == "system" and ev.get("subtype") == "init":
                    model_name = ev.get("model") or ""
                    if ev.get("apiKeySource") not in (None, "none"):
                        stop()
                        proc.wait()
                        raise BackendError(f"Claude Code would have used paid API credentials ({ev['apiKeySource']}), so "
                                           "mathlens stopped it. Remove that key or log in with your subscription.")
                elif kind == "stream_event":
                    e = ev.get("event") or {}
                    if e.get("type") == "content_block_start" and (e.get("content_block") or {}).get("type") == "tool_use":
                        emit({"ev": "status", "state": "reading", "text": "Claude is reading the screenshot…"})
                        pending_gap = bool(text)
                    if e.get("type") == "content_block_delta":
                        d = e.get("delta") or {}
                        piece = d.get("text") if d.get("type") == "text_delta" else None
                        think = d.get("thinking") if d.get("type") == "thinking_delta" else None
                        if (piece or think) and not started_output:
                            started_output = True
                            emit({"ev": "status", "state": "generating", "text": ""})
                        if think:
                            reasoning += think
                            emit({"ev": "thinking", "delta": think})
                        if piece:
                            if pending_gap:
                                text += "\n\n"
                                emit({"ev": "answer", "delta": "\n\n"})
                                pending_gap = False
                            text += piece
                            emit({"ev": "answer", "delta": piece})
                elif kind == "result":
                    result = ev
            stderr = proc.stderr.read()
            code = proc.wait()
        cancel.check()
        if result and result.get("is_error"):
            raise BackendError(f"Claude Code: {_short(str(result.get('result') or result.get('subtype')))}")
        if code != 0 and not (result and text):
            raise BackendError(f"Claude Code exited with {code}: {_short(stderr) or 'no error output'}. Is it logged in? Run: claude auth status")
        if not text.strip():
            text = (result or {}).get("result") or ""
        if not text.strip():
            raise BackendError("Claude Code returned no answer.")
        usage = (result or {}).get("usage") or {}
        return {"text": text, "reasoning": reasoning, "meta": {
            "backend": self.key, "label": self.model.get("label", self.key), "model_name": model_name or "Claude Code",
            "cloud": True, "elapsed": round(time.monotonic() - started, 1), "tool_calls": 0, "truncated": False,
            "gen_tokens": usage.get("output_tokens"), "prompt_tokens": usage.get("input_tokens")}}


def make(key, cfg):
    return {"local": Local, "claude": Claude}[cfg["models"][key]["kind"]](key, cfg)
