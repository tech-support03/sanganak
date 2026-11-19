"""Region capture: slurp picks the box (in the theme's colours), grim takes the shot."""
import pathlib
import shutil
import subprocess
import time

from . import theme
from .config import CACHE_DIR


class CaptureError(Exception):
    pass


def captures_dir():
    d = CACHE_DIR / "captures"
    d.mkdir(parents=True, exist_ok=True)
    return d


def prune(keep):
    shots = sorted(captures_dir().glob("*.png"))
    for old in shots[:max(len(shots) - max(keep, 1), 0)]:
        old.unlink(missing_ok=True)


def capture(cfg):
    """Return the screenshot's path, or None if the selection was cancelled."""
    for tool in ("slurp", "grim"):
        if not shutil.which(tool):
            raise CaptureError(f"{tool} isn't installed.")
    p = theme.palette(cfg)
    accent, base = p["c1"].lstrip("#"), p["base"].lstrip("#")
    pick = subprocess.run(["slurp", "-b", f"{base}66", "-c", f"{accent}ff", "-s", f"{accent}22", "-w", "2"],
                          capture_output=True, text=True)
    geometry = pick.stdout.strip()
    if pick.returncode != 0 or not geometry:
        return None     # Esc in slurp
    out = captures_dir() / time.strftime("%Y%m%d-%H%M%S.png")
    shot = subprocess.run(["grim", "-g", geometry, "-t", "png", str(out)], capture_output=True, text=True)
    if shot.returncode != 0:
        raise CaptureError(f"grim failed: {shot.stderr.strip()}")
    prune(cfg["general"].get("keep_captures", 30))
    return pathlib.Path(out)
