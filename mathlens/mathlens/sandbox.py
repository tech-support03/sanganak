"""Run model-written Python inside bubblewrap. Nothing model-written runs outside this.

The sandbox has no network and no view of the home directory or /etc: /usr is
read-only, the only writable place is a small private tmpfs, all capabilities
are dropped and the process sees its own PID namespace. Address space, CPU time,
file size and wall-clock time are limited, and output is capped while it is being
read, so a runaway print loop can't fill memory.
"""
import os
import select
import shutil
import signal
import subprocess
import time

# Runs inside the sandbox: reads source on stdin, and prints the value of a final
# bare expression the way a REPL would, because models often forget print().
_RUNNER = r"""
import ast, sys
src = sys.stdin.read()
sys.stdin = open("/dev/null")
tree = ast.parse(src, "<python>")
last = None
if tree.body and isinstance(tree.body[-1], ast.Expr):
    last = ast.Expression(tree.body.pop().value)
ns = {"__name__": "__main__"}
exec(compile(tree, "<python>", "exec"), ns)
if last is not None:
    value = eval(compile(last, "<python>", "eval"), ns)
    if value is not None:
        print(repr(value))
"""

TMPFS_BYTES = 64 * 1024 * 1024


def _command(memory_mib, cpu_seconds):
    return [
        "bwrap",
        "--unshare-all",            # no network, IPC, PID, UTS or cgroup sharing
        "--die-with-parent",
        "--new-session",            # no controlling terminal (blocks TIOCSTI injection)
        "--cap-drop", "ALL",
        "--ro-bind", "/usr", "/usr",
        "--symlink", "usr/lib", "/lib",
        "--symlink", "usr/lib", "/lib64",
        "--symlink", "usr/bin", "/bin",
        "--symlink", "usr/bin", "/sbin",
        "--proc", "/proc",
        "--dev", "/dev",
        "--size", str(TMPFS_BYTES), "--tmpfs", "/tmp",
        "--chdir", "/tmp",
        "--clearenv",
        "--setenv", "PATH", "/usr/bin",
        "--setenv", "HOME", "/tmp",
        "--setenv", "LANG", "C.UTF-8",
        "--setenv", "OPENBLAS_NUM_THREADS", "1",
        "--setenv", "OMP_NUM_THREADS", "1",
        "--setenv", "PYTHONDONTWRITEBYTECODE", "1",
        "/usr/bin/prlimit",
        f"--as={memory_mib * 1024 * 1024}",
        f"--cpu={cpu_seconds}",
        f"--fsize={TMPFS_BYTES}",
        "--core=0",
        "--nofile=64",
        "/usr/bin/python3", "-I", "-c", _RUNNER,
    ]


def available():
    return all(shutil.which(b) for b in ("bwrap", "prlimit", "python3"))


def run(code, timeout=20, memory_mib=1024, max_output=8000):
    """Run code; return {ok, output, timed_out, truncated, seconds}. Never raises for bad code."""
    if not available():
        return {"ok": False, "output": "sandbox unavailable (bwrap or prlimit is missing); the code was not run.",
                "timed_out": False, "truncated": False, "seconds": 0.0}
    start = time.monotonic()
    proc = subprocess.Popen(_command(memory_mib, timeout + 2), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, start_new_session=True)
    try:
        proc.stdin.write(code.encode("utf-8", "replace"))
        proc.stdin.close()
    except BrokenPipeError:
        pass

    out, timed_out, truncated = bytearray(), False, False
    fd = proc.stdout.fileno()
    while True:
        left = timeout - (time.monotonic() - start)
        if left <= 0:
            timed_out = True
            break
        ready, _, _ = select.select([fd], [], [], min(left, 0.25))
        if not ready:
            continue
        chunk = os.read(fd, 65536)
        if not chunk:
            break
        out += chunk
        if len(out) > max_output:
            truncated = True
            break

    if timed_out or truncated:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    code_ = proc.wait()
    proc.stdout.close()

    text = out[:max_output].decode("utf-8", "replace")
    if truncated:
        text += f"\n[output cut off at {max_output} bytes]"
    if timed_out:
        text += f"\n[stopped: exceeded the {timeout} s time limit]"
    return {"ok": code_ == 0 and not timed_out and not truncated, "output": text.strip() or "(no output)",
            "timed_out": timed_out, "truncated": truncated, "seconds": round(time.monotonic() - start, 2)}
