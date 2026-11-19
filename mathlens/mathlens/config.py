"""Config (TOML, merged over the shipped defaults) and remembered state (JSON)."""
import json
import os
import pathlib
import shutil
import tomllib

HOME = pathlib.Path.home()
ROOT = pathlib.Path(__file__).resolve().parent.parent
CONFIG_DIR = pathlib.Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config")) / "mathlens"
CONFIG_PATH = CONFIG_DIR / "config.toml"
DEFAULT_PATH = ROOT / "config.default.toml"
STATE_PATH = pathlib.Path(os.environ.get("XDG_STATE_HOME", HOME / ".local/state")) / "mathlens/state.json"
CACHE_DIR = pathlib.Path(os.environ.get("XDG_CACHE_HOME", HOME / ".cache")) / "mathlens"
SWAP_YAML = CONFIG_DIR / "llama-swap.yaml"


def _merge(base, over):
    out = dict(base)
    for k, v in over.items():
        out[k] = _merge(out[k], v) if isinstance(v, dict) and isinstance(out.get(k), dict) else v
    return out


def load():
    """Return (config, error). A broken user file falls back to defaults plus an error to show."""
    defaults = tomllib.loads(DEFAULT_PATH.read_text())
    if not CONFIG_PATH.exists():
        CONFIG_DIR.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(DEFAULT_PATH, CONFIG_PATH)
    try:
        return _merge(defaults, tomllib.loads(CONFIG_PATH.read_text())), None
    except (tomllib.TOMLDecodeError, OSError) as e:
        return defaults, f"{CONFIG_PATH}: {e}. Using default settings."


def expand(path):
    return pathlib.Path(os.path.expanduser(str(path)))


def read_state():
    try:
        return json.loads(STATE_PATH.read_text())
    except (OSError, ValueError):
        return {}


def write_state(**changes):
    state = {**read_state(), **changes}
    STATE_PATH.parent.mkdir(parents=True, exist_ok=True)
    tmp = STATE_PATH.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=2))
    tmp.replace(STATE_PATH)
    return state


def current_model(cfg):
    model = read_state().get("model")
    return model if model in cfg["models"] else cfg["general"]["default_model"]


def cycle_model(cfg, step=1):
    order = [m for m in cfg["general"]["cycle"] if m in cfg["models"]]
    cur = current_model(cfg)
    i = order.index(cur) if cur in order else -1
    new = order[(i + step) % len(order)]
    write_state(model=new)
    return new
