"""Where the popup's colours come from. Read at runtime so it follows wallpaper changes."""
import json
import pathlib
import re

from .config import expand

RICE_COLORS = pathlib.Path.home() / ".config/rice/colors"
RICE_PROFILE = pathlib.Path.home() / ".config/rice/profile"
WAL_COLORS = pathlib.Path.home() / ".cache/wal/colors.json"
HEX = re.compile(r"#[0-9a-fA-F]{6}")
FALLBACK_BASE = "#0f1016"   # what Theme.qml uses for 4-colour themes


def palette(cfg):
    """{c1, c2, c3, c4, base} from the configured source; bad or missing files use the static colours."""
    t = cfg["theme"]
    static = dict(t["static"])
    source = t.get("source", "rice")
    try:
        if source == "rice":
            found = HEX.findall(RICE_COLORS.read_text())
            if len(found) >= 4:
                return {"c1": found[0], "c2": found[1], "c3": found[2], "c4": found[3],
                        "base": found[4] if len(found) > 4 else FALLBACK_BASE}
        elif source == "wal":
            data = json.loads(WAL_COLORS.read_text())
            c = data["colors"]
            return {"c1": c["color1"], "c2": c["color2"], "c3": c["color3"], "c4": c["color4"],
                    "base": data["special"]["background"]}
    except (OSError, ValueError, KeyError):
        pass
    return static


def profile():
    try:
        return RICE_PROFILE.read_text().strip() or "full"
    except OSError:
        return "full"


def tokens(cfg):
    """Everything the page needs to style itself."""
    t = cfg["theme"]
    prof = profile()
    return {**palette(cfg), "profile": prof, "alpha": 1.0 if prof == "light" else float(t.get("background_alpha", 0.88)),
            "font_sans": t.get("font_sans", "sans-serif"), "font_mono": t.get("font_mono", "monospace")}


def watched_files(cfg):
    source = cfg["theme"].get("source", "rice")
    return [RICE_PROFILE] + ([RICE_COLORS] if source == "rice" else [WAL_COLORS] if source == "wal" else [])
