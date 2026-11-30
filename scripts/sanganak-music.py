#!/usr/bin/env python3
"""sanganak-music — YouTube Music in a terminal, in the rice's colours.

Super+M opens it, as does the media notch's play button when nothing else is
playing (bars/TopBar.qml); the launcher lists it (sanganak.music.desktop).
Search, your library (liked songs, playlists, albums) and a queue. Playback is
mpv + yt-dlp: the best Opus stream the account gets (Premium: 256 kbps), at
48 kHz with nothing resampled or normalised, gapless. It is an MPRIS player, so
the notch, the media keys and playerctl all drive it.

Sign-in borrows Chrome's YouTube session. At every start the youtube.com
cookies are read from Chrome's profile and decrypted with Chrome's key from the
Secret Service, the way yt-dlp's --cookies-from-browser does it. While Chrome is
signed in to YouTube there is nothing to set up. Without a session it still
searches and plays; `i` explains how to sign in, or takes pasted request headers.

  sanganak-music           open the player (it opens its own terminal if needed)
  sanganak-music --play    the same, and resume the last queue (the top bar)
  sanganak-music --status  print the sign-in state and exit

Colours follow ~/.config/rice/colors live (rice-theme). The queue and position
are kept in ~/.local/state/sanganak/music.json.
"""
from __future__ import annotations

import argparse
import asyncio
import colorsys
import hashlib
import json
import os
import random
import re
import shutil
import signal
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
from dataclasses import asdict, dataclass, field, fields
from pathlib import Path

APP_ID = "sanganak.music"
TITLE = "YouTube Music"
BUS_NAME = "org.mpris.MediaPlayer2.sanganak_music"
MPRIS_PATH = "/org/mpris/MediaPlayer2"
MUSIC = "https://music.youtube.com"

HOME = Path.home()
COLORS_FILE = HOME / ".config/rice/colors"
STATE_FILE = HOME / ".local/state/sanganak/music.json"
HEADERS_FILE = HOME / ".config/sanganak/music-headers.json"
RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir())

# Nerd Font (Material Design) glyphs, written as escapes: typed literally they
# get lost on the way into the file.
G_MUSIC = "\U000F075A"
G_NOTE = "\U000F0387"
G_SEARCH = "\U000F0349"
G_HEART = "\U000F02D1"
G_HEART_O = "\U000F02D5"
G_PLAYLIST = "\U000F0CB8"
G_ALBUM = "\U000F0025"
G_ARTIST = "\U000F0803"
G_QUEUE = "\U000F0411"
G_SHUFFLE = "\U000F049D"
G_REPEAT = "\U000F0456"
G_REPEAT_ONE = "\U000F0458"
G_PREV = "\U000F04AE"
G_NEXT = "\U000F04AD"
G_PLAY = "\U000F040A"
G_PAUSE = "\U000F03E4"
G_VOLUME = "\U000F057E"
G_ACCOUNT = "\U000F0009"
G_MORE = "\U000F0142"

# Fixed greys + the semantic red, as in quickshell/theme/Theme.qml.
FG0, FG1, FG2, FG3 = "#f4f4f6", "#c9c9d0", "#8e8e96", "#5e5e66"
DANGER = "#e87575"
DEFAULT_PALETTE = ["#f0522d", "#dfe5eb", "#39d98a", "#9fb4c7", "#111215"]  # deccan
LEGACY_BASE = "#0f1016"


# --------------------------------------------------------------------------
#  palette (mirrors Theme.qml: c1..c4 + base, shades derived the Qt way)
# --------------------------------------------------------------------------
def read_palette() -> list[str]:
    """c1..c4 + base from ~/.config/rice/colors. A file with only four colours
    gets the legacy base; a missing file keeps the deccan defaults."""
    try:
        hexes = re.findall(r"#[0-9a-fA-F]{6}", COLORS_FILE.read_text())
    except OSError:
        return list(DEFAULT_PALETTE)
    pal = list(DEFAULT_PALETTE)
    for i, h in enumerate(hexes[:4]):
        pal[i] = h.lower()
    pal[4] = hexes[4].lower() if len(hexes) > 4 else LEGACY_BASE
    return pal


def _rgb(h):
    return tuple(int(h[i:i + 2], 16) / 255 for i in (1, 3, 5))


def _hex(rgb):
    return "#%02x%02x%02x" % tuple(round(max(0.0, min(1.0, c)) * 255) for c in rgb)


def lighter(h, f):
    """Qt.lighter: scale HSV value; past full value, give up saturation."""
    hh, s, v = colorsys.rgb_to_hsv(*_rgb(h))
    v *= f
    if v > 1:
        s, v = max(0.0, s - (v - 1)), 1.0
    return _hex(colorsys.hsv_to_rgb(hh, s, v))


def darker(h, f):
    hh, s, v = colorsys.rgb_to_hsv(*_rgb(h))
    return _hex(colorsys.hsv_to_rgb(hh, s, v / f))


def mix(base, top, alpha):
    """`top` at `alpha` over `base`: what Theme.tint() looks like on the base."""
    return _hex(tuple(b + (t - b) * alpha for b, t in zip(_rgb(base), _rgb(top))))


def theme_variables(pal):
    c1, c2, c3, c4, base = pal
    return {
        "c1": c1, "c1-bright": lighter(c1, 1.30), "c1-dim": darker(c1, 1.45),
        "c2": c2, "c2-bright": lighter(c2, 1.30), "c3": c3, "c4": c4,
        "fg0": FG0, "fg1": FG1, "fg2": FG2, "fg3": FG3, "danger": DANGER,
        "base": base, "base-raised": lighter(base, 1.35),
        "sel": mix(base, c1, 0.22),            # Theme.selectFill
        "hover": mix(base, "#ffffff", 0.06),   # Theme.hoverFill
        "line": mix(base, "#ffffff", 0.14),    # Theme.line, a touch stronger
    }


def rice_theme(name, pal):
    from textual.theme import Theme
    c1, c2, c3, c4, base = pal
    return Theme(
        name=name, primary=c1, secondary=c2, accent=c3, warning=c4,
        error=DANGER, success=c3, foreground=FG0, background=base,
        surface=base, panel=lighter(base, 1.35), dark=True,
        variables=theme_variables(pal),
    )


# --------------------------------------------------------------------------
#  tracks
# --------------------------------------------------------------------------
@dataclass
class Track:
    vid: str
    title: str
    artists: str = ""
    album: str = ""
    length: int = 0          # seconds, 0 = unknown
    thumb: str = ""
    liked: bool = False

    @classmethod
    def from_api(cls, d, album="", thumbs=None):
        """A Track from any ytmusicapi song shape (search, album, playlist,
        watch playlist); None for unplayable entries."""
        vid = d.get("videoId")
        if not vid or d.get("isAvailable") is False:
            return None
        alb = d.get("album")
        alb = alb.get("name", "") if isinstance(alb, dict) else (alb or album)
        length = d.get("duration_seconds") or parse_duration(d.get("duration") or d.get("length"))
        return cls(
            vid=vid,
            title=d.get("title") or "Untitled",
            artists=join_artists(d.get("artists")),
            album=alb or "",
            length=int(length or 0),
            thumb=best_thumb(d.get("thumbnails") or d.get("thumbnail") or thumbs),
            liked=d.get("likeStatus") == "LIKE",
        )

    @classmethod
    def from_dict(cls, d):
        names = {f.name for f in fields(cls)}
        return cls(**{k: v for k, v in d.items() if k in names})


def parse_duration(s):
    if not s or not isinstance(s, str):
        return 0
    total = 0
    for part in s.split(":"):
        if not part.isdigit():
            return 0
        total = total * 60 + int(part)
    return total


def join_artists(artists):
    return ", ".join(a.get("name", "") for a in (artists or []) if isinstance(a, dict) and a.get("name"))


def best_thumb(thumbs):
    """The largest thumbnail, asked for at 544px (the notch shows it at 72)."""
    if not thumbs:
        return ""
    url = (thumbs[-1] or {}).get("url", "")
    return re.sub(r"=w\d+-h\d+", "=w544-h544", url)


def fmt_time(s):
    s = int(s or 0)
    return f"{s // 3600}:{s % 3600 // 60:02d}:{s % 60:02d}" if s >= 3600 else f"{s // 60}:{s % 60:02d}"


def short_error(e):
    msg = str(e).strip().splitlines()
    return (msg[0] if msg else type(e).__name__)[:120]


# --------------------------------------------------------------------------
#  sign-in: Chrome's YouTube session
# --------------------------------------------------------------------------
# (config folder, Secret Service "application" attribute, label)
CHROMES = (("google-chrome", "chrome", "Chrome"), ("chromium", "chromium", "Chromium"))
YT_HOSTS = ("music.youtube.com", ".music.youtube.com", "youtube.com", ".youtube.com")
AUTH_COOKIE = "__Secure-3PAPISID"   # ytmusicapi signs every request with it
CHROME_EPOCH = 11644473600          # 1601-01-01 → 1970-01-01, in seconds


def _chrome_key(password: bytes) -> bytes:
    # Chrome's Linux cookie key: PBKDF2-SHA1, salt "saltysalt", 1 iteration.
    return hashlib.pbkdf2_hmac("sha1", password, b"saltysalt", 1, 16)


def _keyring_password(app):
    """Chrome's "Safe Storage" secret from gnome-keyring (libsecret's CLI)."""
    try:
        out = subprocess.run(["secret-tool", "lookup", "application", app],
                             capture_output=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    return out.rstrip(b"\n") or None


def _decrypt(ciphertext, keys, hash_prefix):
    """AES-128-CBC with Chrome's fixed IV. A wrong key shows up as bad PKCS#7
    padding or non-UTF-8 text, so each key is tried until one fits."""
    from yt_dlp.aes import aes_cbc_decrypt_bytes   # pure Python; yt-dlp is a dependency anyway
    if not ciphertext or len(ciphertext) % 16:
        return None
    for key in keys:
        plain = aes_cbc_decrypt_bytes(ciphertext, key, b" " * 16)
        pad = plain[-1]
        if not 1 <= pad <= 16 or plain[-pad:] != bytes([pad]) * pad:
            continue
        plain = plain[:-pad]
        if hash_prefix:          # cookie DB v24+: a SHA-256 of the host comes first
            plain = plain[32:]
        try:
            return plain.decode()
        except UnicodeDecodeError:
            continue
    return None


def _profiles(root):
    """Chrome profile folders, the last used first."""
    order, names = [], {}
    try:
        prof = json.loads((root / "Local State").read_text()).get("profile", {})
        cache = prof.get("info_cache", {})
        names = {k: v.get("name") or k for k, v in cache.items()}
        order = [prof.get("last_used")] + sorted(cache, key=lambda k: cache[k].get("active_time", 0), reverse=True)
    except (OSError, ValueError, AttributeError):
        pass
    seen = set()
    for p in order + ["Default"]:
        if p and p not in seen and (root / p).is_dir():
            seen.add(p)
            yield p, names.get(p, p)


def _read_cookie_db(db):
    """Rows for the YouTube hosts. Chrome keeps the database open, so read a
    private copy (WAL included) instead of the live file."""
    with tempfile.TemporaryDirectory(dir=RUNTIME) as tmp:
        for suffix in ("", "-wal", "-journal"):
            src = Path(str(db) + suffix)
            if src.is_file():
                shutil.copyfile(src, Path(tmp) / ("Cookies" + suffix))
        con = sqlite3.connect(Path(tmp) / "Cookies")
        try:
            row = con.execute("SELECT value FROM meta WHERE key = 'version'").fetchone()
            version = int(row[0]) if row else 0
            marks = ",".join("?" * len(YT_HOSTS))
            rows = con.execute(
                f"SELECT host_key, name, value, encrypted_value, expires_utc FROM cookies "
                f"WHERE host_key IN ({marks}) ORDER BY host_key DESC", YT_HOSTS).fetchall()
        finally:
            con.close()
    return rows, version


def chrome_cookies():
    """({name: value}, "Chrome · Person 1") for the first Chrome / Chromium
    profile signed in to YouTube, else (None, why not)."""
    reason = "Chrome isn't installed"
    now = (time.time() + CHROME_EPOCH) * 1_000_000
    for folder, keyring_app, label in CHROMES:
        root = HOME / ".config" / folder
        if not root.is_dir():
            continue
        reason = f"{label} isn't signed in to YouTube"
        # v10 = Chrome's built-in key ("peanuts"), v11 = the keyring's; an empty
        # password is Chrome's own fallback when the keyring was unreachable.
        keys = {"v10": [_chrome_key(b"peanuts"), _chrome_key(b"")], "v11": None}
        for prof, name in _profiles(root):
            db = next((p for p in (root / prof / "Network" / "Cookies", root / prof / "Cookies") if p.is_file()), None)
            if db is None:
                continue
            try:
                rows, version = _read_cookie_db(db)
            except (OSError, sqlite3.Error):
                continue
            jar = {}
            # ORDER BY host DESC: ".youtube.com" comes last and wins a clash.
            for _host, cname, value, enc, expires in rows:
                if expires and expires < now:
                    continue
                if not value and enc:
                    tag = bytes(enc[:3]).decode("ascii", "replace")
                    if tag == "v11" and keys["v11"] is None:
                        pw = _keyring_password(keyring_app)
                        keys["v11"] = ([_chrome_key(pw)] if pw else []) + [_chrome_key(b"")]
                    value = _decrypt(bytes(enc[3:]), keys.get(tag) or [], version >= 24)
                if value:
                    jar[cname] = value
            if AUTH_COOKIE in jar:
                return jar, f"{label} · {name}"
    return None, reason


def browser_headers(jar):
    """ytmusicapi "browser" auth from a cookie jar. It recomputes the
    SAPISIDHASH from the cookie on every request; the placeholder only marks
    the auth type. The signing cookie goes first: ytmusicapi's cookie parser
    stops at the first value it dislikes."""
    from ytmusicapi.helpers import initialize_headers
    names = [AUTH_COOKIE] + [k for k in jar if k != AUTH_COOKIE]
    cookie = "; ".join(f"{k}={jar[k]}" for k in names if ";" not in jar[k] and jar[k].isprintable())
    headers = dict(initialize_headers())
    headers.update({"cookie": cookie, "authorization": "SAPISIDHASH 0_0",
                    "x-goog-authuser": "0", "origin": MUSIC, "x-origin": MUSIC})
    return headers


class Session:
    """The YTMusic client: Chrome's session, else pasted headers, else anonymous
    (search and playback still work; the library doesn't)."""

    def __init__(self):
        self.yt = None
        self.signed_in = False
        self.account = ""
        self.source = ""
        self.reason = ""
        self.jar = None

    def connect(self):   # blocking — run it in a thread
        from ytmusicapi import YTMusic
        self.signed_in, self.account, self.source, self.jar = False, "", "", None
        candidates = []
        try:
            jar, info = chrome_cookies()
        except Exception as e:   # a broken profile must not keep the player from starting
            jar, info = None, f"couldn't read Chrome's cookies: {short_error(e)}"
        if jar:
            candidates.append((browser_headers(jar), info, jar))
        self.reason = "" if jar else info
        if HEADERS_FILE.is_file():
            candidates.append((str(HEADERS_FILE), "pasted headers", headers_jar()))
        for auth, source, cookies in candidates:
            try:
                yt = YTMusic(auth)
                info = yt.get_account_info()
            except Exception as e:
                import requests
                if isinstance(e, requests.RequestException):
                    self.reason = f"can't reach YouTube ({short_error(e)})"
                else:
                    self.reason = f"the {source} session was rejected; sign in to YouTube there again"
                continue
            self.yt, self.signed_in, self.source, self.jar = yt, True, source, cookies
            self.account = info.get("accountName") or info.get("channelHandle") or "Signed in"
            self.reason = ""
            return
        self.yt = YTMusic()

    def cookie_text(self):
        """The account's cookies in Netscape form, for yt-dlp: with them it
        gets the account's streams (Premium's 256 kbps Opus, age-restricted
        songs, uploads)."""
        if not self.jar:
            return None
        lines = ["# Netscape HTTP Cookie File"]
        lines += [f".youtube.com\tTRUE\t/\tTRUE\t0\t{k}\t{v}" for k, v in self.jar.items()]
        return "\n".join(lines) + "\n"


def headers_jar():
    """The cookies inside pasted request headers, so yt-dlp can use the
    account when sign-in came from them."""
    try:
        headers = json.loads(HEADERS_FILE.read_text())
        raw = next((v for k, v in headers.items() if k.lower() == "cookie"), "")
    except (OSError, ValueError, AttributeError):
        return None
    jar = dict(part.strip().split("=", 1) for part in raw.split(";") if "=" in part)
    return jar or None


# --------------------------------------------------------------------------
#  playback: mpv over its JSON socket, stream URLs resolved ahead by yt-dlp
# --------------------------------------------------------------------------
class Mpv:
    def __init__(self, on_event):
        self.on_event = on_event
        self.proc = None
        self.writer = None
        self.sock = str(RUNTIME / f"sanganak-music-{os.getpid()}.sock")
        self._rid = 0
        self._pending = {}
        self._reader_task = None

    async def start(self, volume):
        # --ytdl=no: streams come resolved (Resolver); mpv's own yt-dlp hook
        # is the slow path (~17 s a track) and is never wanted here.
        # The sound is left as YouTube sent it: --no-config keeps mpv on its
        # defaults, so the output is at the stream's own rate (Opus: 48 kHz,
        # which is the rate PipeWire runs at, so nothing resamples), in float,
        # with no ReplayGain, normalisation or filters. 100 % volume is unity
        # gain, and the cap keeps it from boosting into clipping. Gapless:
        # the next track waits in mpv's playlist (Player._arm_next), opened
        # before this one ends, and the audio output stays open across.
        cmd = ["mpv", "--idle=yes", "--no-video", "--no-terminal", "--no-config", "--ytdl=no",
               f"--input-ipc-server={self.sock}", f"--volume={volume}", "--volume-max=100",
               "--gapless-audio=yes", "--prefetch-playlist=yes",
               "--cache=yes", "--audio-client-name=sanganak-music", f"--title={TITLE}"]
        # mpv must not outlive the player, even if the terminal is killed.
        if shutil.which("setpriv"):
            cmd = ["setpriv", "--pdeathsig", "TERM", "--"] + cmd
        self.proc = await asyncio.create_subprocess_exec(
            *cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(200):
            try:
                reader, self.writer = await asyncio.open_unix_connection(self.sock)
                break
            except OSError:
                if self.proc.returncode is not None:
                    raise RuntimeError("mpv exited at startup")
                await asyncio.sleep(0.05)
        else:
            raise RuntimeError("mpv didn't open its socket")
        self._reader_task = asyncio.create_task(self._read(reader))
        for i, name in enumerate(("pause", "time-pos", "duration", "volume", "idle-active"), 1):
            self.send("observe_property", i, name)

    async def _read(self, reader):
        while line := await reader.readline():
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            fut = self._pending.pop(msg.get("request_id"), None)
            if fut is not None:
                if not fut.done():
                    fut.set_result(msg)
            elif "event" in msg:
                self.on_event(msg)
        self.on_event({"event": "mpv-exit"})

    def _write(self, args):
        self._rid += 1
        if self.writer is not None and not self.writer.is_closing():
            self.writer.write((json.dumps({"command": list(args), "request_id": self._rid}) + "\n").encode())
        return self._rid

    def send(self, *args):
        self._write(args)

    async def call(self, *args):
        fut = asyncio.get_running_loop().create_future()
        rid = self._write(args)
        self._pending[rid] = fut
        try:
            msg = await asyncio.wait_for(fut, 5)
        except TimeoutError:
            self._pending.pop(rid, None)
            return None
        return msg.get("data") if msg.get("error") == "success" else None

    async def quit(self):
        if self.proc is None:
            return
        self.send("quit")
        try:
            await asyncio.wait_for(self.proc.wait(), 2)
        except (TimeoutError, ProcessLookupError):
            with _quiet():
                self.proc.kill()
        with _quiet():
            os.unlink(self.sock)


class _quiet:
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return True


# The best audio YouTube has, as it was mastered: Opus first (Premium's
# 256 kbps format 774, else 251 at ~130–160 kbps), because Opus is 48 kHz like
# PipeWire and the DAC, where AAC (141 / 140) is 44.1 kHz and would be
# resampled. Never a "-drc" format: those are dynamic-range compressed.
AUDIO_FORMAT = "bestaudio[acodec=opus][format_id!*=drc]/bestaudio[format_id!*=drc]/bestaudio/best"


def file_options(ua, start=0.0):
    """loadfile's per-file options: the user agent the URL was issued to
    (%len% quoting, it has commas) and a start position."""
    opts = [f"user-agent=%{len(ua)}%{ua}"] if ua else []
    if start > 1:
        opts.append(f"start={start:.1f}")
    return ",".join(opts)


class Resolver:
    """Stream URLs from yt-dlp. YouTube answers 403 for the first ~5 s of a
    fresh URL (yt-dlp reports when it opens: `available_at`), so the next track
    is resolved while the current one plays and then starts at once; a cold
    start waits out the remainder."""

    def __init__(self):
        self.cache = {}      # vid → (url, user agent, available at, expires)
        self.tasks = {}
        self.cookies = None  # the account's cookies (Session.cookie_text)

    async def resolve(self, vid, account=True):
        cmd = ["yt-dlp", "-q", "--no-warnings", "--no-playlist", "-f", AUDIO_FORMAT,
               "-O", "%(url)s", "-O", "%(http_headers)j", "-O", "%(available_at)s"]
        jar = None
        if account and self.cookies:
            # A private copy per call: yt-dlp writes its cookie file back on exit.
            fd, jar = tempfile.mkstemp(prefix="sanganak-music-", suffix=".cookies", dir=RUNTIME)
            with os.fdopen(fd, "w") as f:
                f.write(self.cookies)
            cmd += ["--cookies", jar]
        cmd.append(f"{MUSIC}/watch?v={vid}")
        proc = None
        try:
            proc = await asyncio.create_subprocess_exec(
                *cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
            out, _ = await asyncio.wait_for(proc.communicate(), 40)
        except (OSError, TimeoutError, asyncio.CancelledError) as e:
            if proc is not None:
                with _quiet():
                    proc.kill()
            if isinstance(e, asyncio.CancelledError):
                raise
            return None
        finally:
            if jar:
                with _quiet():
                    os.unlink(jar)
        lines = out.decode(errors="replace").splitlines() + ["", ""]
        if proc.returncode or not lines[0].startswith("http"):
            return None
        url = lines[0]
        try:
            ua = json.loads(lines[1]).get("User-Agent", "")
        except (ValueError, AttributeError):
            ua = ""
        ready = float(lines[2]) if re.fullmatch(r"\d+(\.\d+)?", lines[2]) else 0.0
        m = re.search(r"[?&]expire=(\d+)", url)
        hit = (url, ua, ready, int(m.group(1)) if m else time.time() + 3600)
        self.cache[vid] = hit
        return hit

    def cached(self, vid, length):
        hit = self.cache.get(vid)
        # Only while the URL outlives the track by a margin.
        if hit and hit[3] - time.time() > (length or 600) + 300:
            return hit
        return None

    def forget(self, vid):
        self.cache.pop(vid, None)

    def prefetch(self, track):
        if track is None or self.cached(track.vid, track.length) or track.vid in self.tasks:
            return
        task = asyncio.create_task(self.resolve(track.vid))
        self.tasks[track.vid] = task
        task.add_done_callback(lambda _t, v=track.vid: self.tasks.pop(v, None))


class Player:
    """The queue and the transport, on top of mpv."""

    def __init__(self, app):
        self.app = app
        self.mpv = Mpv(self._event)
        self.resolver = Resolver()
        self.queue: list[Track] = []
        self.index = -1
        self.paused = True
        self.idle = True           # mpv has nothing loaded
        self.loading = False
        self.pos = 0.0
        self.dur = 0.0
        self.volume = 100
        self.shuffle = False
        self.repeat = "off"        # off | all | one
        self.radio = False         # queue came from a song: keep extending it
        self._unshuffled = None
        self._entry = None         # mpv playlist entry of the current load
        self._next = None          # (entry, index, track) waiting behind it in mpv
        self._arm = 0              # bumps whenever that is dropped
        self._attempt = 0
        self._errors = 0
        self._gen = 0              # bumps on every load; stale loads bail out
        self._seeking = False
        self._extending = False

    @property
    def track(self):
        return self.queue[self.index] if 0 <= self.index < len(self.queue) else None

    @property
    def playing(self):
        """Sound is (about to be) coming out: loaded or loading, not paused."""
        return self.track is not None and not self.paused and not (self.idle and self._entry is None and not self.loading)

    # -- loading -------------------------------------------------------------
    async def play_index(self, i, start=0.0, attempt=0):
        """Load queue[i]. Attempt 0 takes a prefetched URL, 1 resolves afresh,
        2 resolves without the account (in case its stream is refused)."""
        if not 0 <= i < len(self.queue):
            return
        self._disarm()     # or the old track's end would start the armed one
        self._gen += 1
        gen = self._gen
        self.index, self._attempt = i, attempt
        t = self.track
        self.loading, self.paused, self.idle = True, False, False
        self.pos, self.dur = start, float(t.length)
        self._entry = None
        self.app.on_track()
        hit = None
        if attempt == 0:
            hit = self.resolver.cached(t.vid, t.length)
            if hit is None and t.vid in self.resolver.tasks:
                hit = await self.resolver.tasks[t.vid]   # its prefetch is under way
        else:
            self.resolver.forget(t.vid)
        if hit is None:
            hit = await self.resolver.resolve(t.vid, account=attempt < 2)
        if gen != self._gen:
            return      # the user moved on meanwhile
        if hit is None:
            self.failed(attempt)
            return
        url, ua, ready, _ = hit
        if (wait := ready - time.time()) > 0:
            await asyncio.sleep(min(wait, 10))
            if gen != self._gen:
                return
        data = await self.mpv.call("loadfile", url, "replace", -1, file_options(ua, start))
        if gen == self._gen:
            self._entry = data.get("playlist_entry_id") if isinstance(data, dict) else None
            self.mpv.send("set_property", "pause", False)

    # -- gapless ---------------------------------------------------------------
    def _upcoming(self):
        """The queue index that plays when the current track ends (advance)."""
        if self.track is None:
            return None
        if self.repeat == "one":
            return self.index
        if self.index + 1 < len(self.queue):
            return self.index + 1
        return 0 if self.repeat == "all" else None

    async def _arm_next(self):
        """Put the track that follows into mpv's playlist behind the current
        one, so it starts with no gap (albums that run on, live sets)."""
        self._arm += 1
        token, gen = self._arm, self._gen
        i = self._upcoming()
        if i is None or self._entry is None:
            return
        t = self.queue[i]
        hit = self.resolver.cached(t.vid, t.length)
        if hit is None:
            self.resolver.prefetch(t)
            task = self.resolver.tasks.get(t.vid)
            hit = await asyncio.shield(task) if task else None
        if hit is None or token != self._arm or gen != self._gen:
            return
        url, ua, ready, _ = hit
        if (wait := ready - time.time()) > 0:
            await asyncio.sleep(wait)
        if token != self._arm or gen != self._gen or self._entry is None:
            return
        if self._upcoming() != i or self.queue[i] is not t:
            return
        # Marked before the reply, so a _disarm meanwhile still clears it.
        self._next = (None, i, t)
        self.mpv.send("playlist-clear")     # played entries; keeps the current one
        data = await self.mpv.call("loadfile", url, "append", -1, file_options(ua))
        if token != self._arm:
            return
        entry = data.get("playlist_entry_id") if isinstance(data, dict) else None
        if entry is None:
            self._disarm()
        else:
            self._next = (entry, self._next[1] if self._next else i, t)

    def _disarm(self):
        self._arm += 1
        if self._next is not None:
            self._next = None
            self.mpv.send("playlist-clear")

    def _refresh_next(self):
        """After a queue, shuffle or repeat change: re-arm if what follows changed."""
        i = self._upcoming()
        t = self.queue[i] if i is not None else None
        if self._next is not None and self._next[2] is t:
            self._next = (self._next[0], i, t)
            return
        self._disarm()
        if t is not None and self._entry is not None and not self.loading:
            self.app.run_worker(self._arm_next(), group="arm")

    def _take_next(self):
        """The current track ended and mpv went straight on to the armed one:
        follow it. False when nothing usable was armed."""
        if self._next is None:
            return False
        entry, i, t = self._next
        self._next = None
        self._arm += 1
        if entry is None:
            return False
        if not (0 <= i < len(self.queue) and self.queue[i] is t):
            i = next((j for j, x in enumerate(self.queue) if x is t), -1)
            if i < 0:
                return False
        self._gen += 1
        self.index, self._attempt, self._entry = i, 0, entry
        self.loading, self.pos, self.dur = True, 0.0, float(t.length)
        self.app.on_track()
        return True

    def failed(self, attempt):
        """A track wouldn't load: retry it, then give up and move on."""
        limit = 2 if self.app.session.jar else 1
        if attempt < limit:
            self.app.run_worker(self.play_index(self.index, self.pos, attempt + 1), group="player")
            return
        self._errors += 1
        t = self.track
        self.app.notify(f"Couldn't play “{t.title if t else '?'}”", severity="error")
        if self._errors < 5:
            self.app.run_worker(self.advance(auto=True), group="player")
        else:
            self.stop()

    def _event(self, msg):
        ev = msg.get("event")
        if ev == "property-change":
            name, data = msg.get("name"), msg.get("data")
            if name == "time-pos":
                if data is not None:
                    self.pos = float(data)
            elif name == "duration":
                if data:
                    self.dur = float(data)
                    self.app.on_metadata()
            elif name == "pause":
                self.paused = bool(data)
                self.app.on_state()
            elif name == "volume":
                if data is not None:
                    self.volume = round(data)
                    self.app.on_state(rows=False)
            elif name == "idle-active":
                self.idle = bool(data)
        elif ev == "file-loaded":
            self.loading = False
            self._errors = 0
            self.app.on_state()
            if self.radio and self.index >= len(self.queue) - 3:
                self.app.run_worker(self.extend_radio(), group="radio")
            self.app.run_worker(self._arm_next(), group="arm")
        elif ev == "playback-restart":
            if self._seeking:
                self._seeking = False
                self.app.on_seeked()
        elif ev == "end-file":
            if self._entry is None or msg.get("playlist_entry_id") != self._entry:
                return      # a file we already replaced
            reason = msg.get("reason")
            if reason == "eof":
                if not self._take_next():
                    self.app.run_worker(self.advance(auto=True), group="player")
            elif reason == "error":
                self.failed(self._attempt)
        elif ev == "mpv-exit":
            self.app.on_mpv_exit()

    async def extend_radio(self):
        """A radio never runs dry: top it up from the last track's up-next."""
        if self._extending or not self.queue:
            return
        self._extending = True
        try:
            seed = self.queue[-1].vid
            yt = await self.app.api()
            data = await asyncio.to_thread(yt.get_watch_playlist, videoId=seed, limit=25)
            have = {t.vid for t in self.queue}
            new = [t for t in (Track.from_api(d) for d in data.get("tracks", [])) if t and t.vid not in have]
            if new:
                self.queue.extend(new)
                self._refresh_next()
                self.app.on_queue()
        except Exception:
            pass
        finally:
            self._extending = False

    # -- transport -----------------------------------------------------------
    async def advance(self, auto=False):
        if self.track is None:
            return
        if auto and self.repeat == "one":
            await self.play_index(self.index)
            return
        nxt = self.index + 1
        if nxt >= len(self.queue):
            if self.repeat == "all":
                nxt = 0
            else:
                if auto:
                    self.stop()
                return
        await self.play_index(nxt)

    async def back(self):
        if self.track is None:
            return
        if self.pos > 3 or self.index == 0:
            self.seek_to(0)
        else:
            await self.play_index(self.index - 1)

    async def play(self):
        if self.track is None:
            return
        if self.idle or self._entry is None:
            await self.play_index(self.index, self.pos)
        else:
            self.mpv.send("set_property", "pause", False)

    def pause(self):
        if self.loading and self._entry is None:
            # Still resolving: call the start off rather than pause nothing.
            self._gen += 1
            self.loading, self.paused = False, True
            self.app.on_state()
        elif not self.idle:
            self.mpv.send("set_property", "pause", True)

    async def toggle(self):
        if self.playing:
            self.pause()
        else:
            await self.play()

    def stop(self):
        """End of the queue: keep it, rewind, wait for play."""
        self._disarm()
        self._gen += 1
        self.mpv.send("stop")
        self._entry = None
        self.paused, self.loading, self.pos = True, False, 0.0
        self.app.on_state()

    def seek(self, delta):
        if self.track is not None:
            self.seek_to(max(0.0, self.pos + delta))

    def seek_to(self, secs):
        if self.track is None:
            return
        secs = max(0.0, min(secs, self.dur or secs))
        self.pos = secs
        if self.idle or self._entry is None:
            self.app.on_seeked()
        else:
            self._seeking = True
            self.mpv.send("seek", secs, "absolute")

    def set_volume(self, v):
        self.mpv.send("set_property", "volume", max(0, min(100, int(v))))

    # -- queue ---------------------------------------------------------------
    def set_queue(self, tracks, start=0, radio=False):
        tracks = [t for t in tracks if t]
        if not tracks:
            return
        start = max(0, min(start, len(tracks) - 1))
        self.radio, self._unshuffled = radio, None
        if self.shuffle and len(tracks) > 1:
            self._unshuffled = list(tracks)
            rest = tracks[:start] + tracks[start + 1:]
            random.shuffle(rest)
            tracks, start = [tracks[start]] + rest, 0
        self.queue = list(tracks)
        self.app.on_queue()
        self.app.run_worker(self.play_index(start), group="player")

    def add(self, track, play_next=False):
        if not self.queue:
            self.set_queue([track])
            return
        if play_next:
            self.queue.insert(self.index + 1, track)
        else:
            self.queue.append(track)
        if self._unshuffled is not None:
            self._unshuffled.append(track)
        self._refresh_next()
        self.app.on_queue()

    def remove(self, i):
        if not 0 <= i < len(self.queue):
            return
        gone = self.queue.pop(i)
        if self._unshuffled is not None and gone in self._unshuffled:
            self._unshuffled.remove(gone)
        if i == self.index:
            if self.index < len(self.queue):
                self.app.run_worker(self.play_index(self.index), group="player")
            else:
                self.index = len(self.queue) - 1
                self.stop()
        else:
            if i < self.index:
                self.index -= 1
            self._refresh_next()
        self.app.on_queue()

    def toggle_shuffle(self):
        self.shuffle = not self.shuffle
        cur = self.track
        if self.shuffle:
            self._unshuffled = list(self.queue)
            rest = self.queue[self.index + 1:]
            random.shuffle(rest)
            self.queue = self.queue[:self.index + 1] + rest
        elif self._unshuffled is not None:
            self.queue = self._unshuffled
            self._unshuffled = None
            self.index = next((i for i, t in enumerate(self.queue) if t is cur), self.index)
        self._refresh_next()
        self.app.on_queue()
        self.app.on_state()

    def cycle_repeat(self):
        self.repeat = {"off": "all", "all": "one", "one": "off"}[self.repeat]
        self._refresh_next()
        self.app.on_state()

    # -- persistence ---------------------------------------------------------
    def snapshot(self):
        return {"queue": [asdict(t) for t in self.queue], "index": self.index,
                "position": round(self.pos, 1), "volume": self.volume,
                "shuffle": self.shuffle, "repeat": self.repeat, "radio": self.radio}

    def restore(self, d):
        self.queue = [Track.from_dict(t) for t in d.get("queue", []) if isinstance(t, dict) and t.get("vid")]
        self.index = d.get("index", -1) if self.queue else -1
        if not 0 <= self.index < len(self.queue):
            self.index = 0 if self.queue else -1
        self.pos = float(d.get("position") or 0)
        self.dur = float(self.track.length) if self.track else 0.0
        self.volume = int(d.get("volume") or 100)
        self.shuffle = bool(d.get("shuffle"))
        self.repeat = d.get("repeat") if d.get("repeat") in ("off", "all", "one") else "off"
        self.radio = bool(d.get("radio"))


# --------------------------------------------------------------------------
#  MPRIS (the notch, media keys, playerctl) — Gio, on its own GLib thread
# --------------------------------------------------------------------------
MPRIS_XML = """<node>
 <interface name="org.mpris.MediaPlayer2">
  <method name="Raise"/><method name="Quit"/>
  <property name="CanQuit" type="b" access="read"/>
  <property name="CanRaise" type="b" access="read"/>
  <property name="HasTrackList" type="b" access="read"/>
  <property name="Identity" type="s" access="read"/>
  <property name="DesktopEntry" type="s" access="read"/>
  <property name="SupportedUriSchemes" type="as" access="read"/>
  <property name="SupportedMimeTypes" type="as" access="read"/>
 </interface>
 <interface name="org.mpris.MediaPlayer2.Player">
  <method name="Next"/><method name="Previous"/><method name="Pause"/>
  <method name="PlayPause"/><method name="Stop"/><method name="Play"/>
  <method name="Seek"><arg direction="in" name="Offset" type="x"/></method>
  <method name="SetPosition"><arg direction="in" name="TrackId" type="o"/><arg direction="in" name="Position" type="x"/></method>
  <method name="OpenUri"><arg direction="in" name="Uri" type="s"/></method>
  <signal name="Seeked"><arg name="Position" type="x"/></signal>
  <property name="PlaybackStatus" type="s" access="read"/>
  <property name="LoopStatus" type="s" access="readwrite"/>
  <property name="Rate" type="d" access="readwrite"/>
  <property name="Shuffle" type="b" access="readwrite"/>
  <property name="Metadata" type="a{sv}" access="read"/>
  <property name="Volume" type="d" access="readwrite"/>
  <property name="Position" type="x" access="read"/>
  <property name="MinimumRate" type="d" access="read"/>
  <property name="MaximumRate" type="d" access="read"/>
  <property name="CanGoNext" type="b" access="read"/>
  <property name="CanGoPrevious" type="b" access="read"/>
  <property name="CanPlay" type="b" access="read"/>
  <property name="CanPause" type="b" access="read"/>
  <property name="CanSeek" type="b" access="read"/>
  <property name="CanControl" type="b" access="read"/>
 </interface>
</node>"""

PLAYER_IFACE = "org.mpris.MediaPlayer2.Player"
SIGNATURES = {
    "CanQuit": "b", "CanRaise": "b", "HasTrackList": "b", "Identity": "s", "DesktopEntry": "s",
    "SupportedUriSchemes": "as", "SupportedMimeTypes": "as", "PlaybackStatus": "s",
    "LoopStatus": "s", "Rate": "d", "Shuffle": "b", "Volume": "d", "Position": "x",
    "MinimumRate": "d", "MaximumRate": "d", "CanGoNext": "b", "CanGoPrevious": "b",
    "CanPlay": "b", "CanPause": "b", "CanSeek": "b", "CanControl": "b",
}


class Mpris:
    def __init__(self):
        self.conn = None
        self.values = {
            "CanQuit": True, "CanRaise": True, "HasTrackList": False, "Identity": TITLE,
            "DesktopEntry": APP_ID, "SupportedUriSchemes": ["https"], "SupportedMimeTypes": [],
            "PlaybackStatus": "Stopped", "LoopStatus": "None", "Rate": 1.0, "Shuffle": False,
            "Volume": 1.0, "MinimumRate": 1.0, "MaximumRate": 1.0, "CanGoNext": False,
            "CanGoPrevious": False, "CanPlay": False, "CanPause": True, "CanSeek": True,
            "CanControl": True,
        }
        self.metadata = {}
        self.position = lambda: 0       # microseconds, set by the app
        self.dispatch = None            # (method, args) → runs on the app's loop

    def start(self):
        """Publish on the session bus from a GLib thread. True when this
        instance owns the name, False when another player does, None when
        there's no bus (the player still works, just without MPRIS)."""
        ready, result = threading.Event(), {}

        def run():
            try:
                from gi.repository import Gio, GLib
                ctx = GLib.MainContext.new()
                ctx.push_thread_default()
                conn = Gio.bus_get_sync(Gio.BusType.SESSION, None)
                node = Gio.DBusNodeInfo.new_for_xml(MPRIS_XML)
                # Objects first, then the name: clients query the moment it appears.
                for iface in node.interfaces:
                    conn.register_object(MPRIS_PATH, iface, self._method, self._get, self._set)
                reply = conn.call_sync(
                    "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                    "RequestName", GLib.Variant("(su)", (BUS_NAME, 4)),   # 4 = DO_NOT_QUEUE
                    GLib.VariantType("(u)"), Gio.DBusCallFlags.NONE, -1, None).unpack()[0]
                result["ok"] = reply in (1, 4)
                if result["ok"]:
                    self.conn = conn
            except Exception:
                result["ok"] = None
            ready.set()
            if result.get("ok"):
                GLib.MainLoop.new(ctx, False).run()

        threading.Thread(target=run, name="mpris", daemon=True).start()
        ready.wait(5)
        return result.get("ok")

    # GLib thread ---------------------------------------------------------------
    def _method(self, conn, sender, path, iface, method, params, invocation):
        invocation.return_value(None)
        if self.dispatch:
            self.dispatch(method, params.unpack())

    def _get(self, conn, sender, path, iface, prop):
        from gi.repository import GLib
        if prop == "Metadata":
            return GLib.Variant("a{sv}", self.metadata)
        if prop == "Position":
            return GLib.Variant("x", int(self.position()))
        return GLib.Variant(SIGNATURES[prop], self.values[prop])

    def _set(self, conn, sender, path, iface, prop, value):
        if self.dispatch:
            self.dispatch("set:" + prop, (value.unpack(),))
        return True

    # app thread ----------------------------------------------------------------
    def changed(self, metadata=None, **props):
        if self.conn is None:
            return
        from gi.repository import GLib
        out = {}
        for k, v in props.items():
            if self.values.get(k) != v:
                self.values[k] = v
                out[k] = GLib.Variant(SIGNATURES[k], v)
        if metadata is not None:
            meta = self._metadata(metadata)
            if meta != self.metadata:
                self.metadata = meta
                out["Metadata"] = GLib.Variant("a{sv}", meta)
        if out:
            self.conn.emit_signal(None, MPRIS_PATH, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                                  GLib.Variant("(sa{sv}as)", (PLAYER_IFACE, out, [])))

    def seeked(self, usecs):
        if self.conn is not None:
            from gi.repository import GLib
            self.conn.emit_signal(None, MPRIS_PATH, PLAYER_IFACE, "Seeked", GLib.Variant("(x)", (int(usecs),)))

    @staticmethod
    def _metadata(m):
        from gi.repository import GLib
        if not m:
            return {"mpris:trackid": GLib.Variant("o", "/org/mpris/MediaPlayer2/TrackList/NoTrack")}
        t, length, n = m
        meta = {
            "mpris:trackid": GLib.Variant("o", f"/org/sanganak/music/track/{n}"),
            "xesam:title": GLib.Variant("s", t.title),
            "xesam:artist": GLib.Variant("as", [t.artists] if t.artists else []),
            "xesam:album": GLib.Variant("s", t.album),
            "xesam:url": GLib.Variant("s", f"{MUSIC}/watch?v={t.vid}"),
            "mpris:length": GLib.Variant("x", int(length * 1_000_000)),
        }
        if t.thumb:
            meta["mpris:artUrl"] = GLib.Variant("s", t.thumb)
        return meta


def raise_window():
    """Focus the player's terminal through niri (MPRIS Raise)."""
    try:
        out = subprocess.run(["niri", "msg", "--json", "windows"], capture_output=True, text=True, timeout=3).stdout
        for w in json.loads(out or "[]"):
            if w.get("app_id") == APP_ID:
                subprocess.run(["niri", "msg", "action", "focus-window", "--id", str(w["id"])],
                               capture_output=True, timeout=3)
                return True
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    return False


def hand_off(play):
    """If a player is already running: raise it (and resume, for --play)."""
    try:
        from gi.repository import Gio, GLib
        bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        owned = bus.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                              "NameHasOwner", GLib.Variant("(s)", (BUS_NAME,)), GLib.VariantType("(b)"),
                              Gio.DBusCallFlags.NONE, 2000, None).unpack()[0]
        if not owned:
            return False
        calls = ([(PLAYER_IFACE, "Play")] if play else []) + [("org.mpris.MediaPlayer2", "Raise")]
        for iface, method in calls:
            bus.call_sync(BUS_NAME, MPRIS_PATH, iface, method, None, None, Gio.DBusCallFlags.NONE, 2000, None)
        return True
    except Exception:
        return False


# --------------------------------------------------------------------------
#  the TUI
# --------------------------------------------------------------------------
def build_app():
    """Textual and ytmusicapi load only here, so the launcher path (open a
    terminal, or hand off to a running player) stays instant."""
    from textual import events, on
    from textual.app import App, ComposeResult
    from textual.binding import Binding
    from textual.containers import Horizontal, Vertical
    from textual.content import Content
    from textual.reactive import reactive
    from textual.screen import ModalScreen
    from textual.visual import Visual
    from textual.widget import Widget
    from textual.widgets import Input, OptionList, Static, TextArea
    from textual.widgets.option_list import Option

    def C(text, style=""):
        """Plain text, never parsed as markup (titles can contain brackets)."""
        return Content.styled(text, style) if style else Content(text)

    class Cols(Visual):
        """One list row: fixed-width cells, flexible cells share the rest by
        ratio, laid out at render time so it follows the window's width.
        Optional cells drop out on narrow windows."""
        GAP = 2

        def __init__(self, *cells):
            self.cells = cells   # (Content, int width | float ratio, "l"|"r", optional)

        def get_optimal_width(self, rules, container_width):
            return container_width

        def get_height(self, rules, width):
            return 1

        def render_strips(self, width, height, style, options):
            cells = [c for c in self.cells if not (len(c) > 3 and c[3] and width < 72)]
            fixed = sum(w for _, w, *_ in cells if isinstance(w, int))
            flex = max(0, width - fixed - self.GAP * (len(cells) - 1))
            ratios = [w for _, w, *_ in cells if isinstance(w, float)]
            total, used, seen, parts = sum(ratios) or 1.0, 0, 0, []
            for content, w, align, *_ in cells:
                if isinstance(w, float):
                    seen += 1
                    cw = flex - used if seen == len(ratios) else int(flex * w / total)
                    used += cw
                else:
                    cw = w
                c = content.truncate(max(0, cw), ellipsis=True)
                gap = max(0, cw - c.cell_length)
                parts.append(c.pad_left(gap) if align == "r" else c.pad_right(gap))
            return Content(" " * self.GAP).join(parts).render_strips(width, 1, style, options)

    class Bar(Widget):
        """The progress line; click (or drag across) it to seek."""
        ratio = reactive(0.0)
        hot = reactive(False)

        def render(self):
            w = max(1, self.size.width)
            fill = self.ratio * w
            full = min(w, int(fill))
            half = full < w and fill - full >= 0.5
            color = "$c1-bright" if self.hot else "$c1"
            rest = w - full - (1 if half else 0)
            parts = [("━" * full, color), ("╸" if half else "", color), ("─" * rest, "$fg3")]
            if self.hot and full < w:   # a knob where the click will land
                parts = [("━" * full, color), ("●", "$c1-bright"), ("─" * (w - full - 1), "$fg3")]
            return Content.assemble(*parts)

        def on_enter(self, _):
            self.hot = True

        def on_leave(self, _):
            self.hot = False

        def on_click(self, event):
            self.app.seek_fraction(event.x / max(1, self.size.width))

    class Ctl(Static):
        """A clickable glyph / key hint with its own hover state (Textual's
        link styling would repaint the spans in one colour)."""

        def __init__(self, content="", action="", **kw):
            super().__init__(content, **kw)
            self.action = action

        async def on_click(self, event):
            event.stop()
            if self.action:
                await self.app.run_action(self.action)

    class HelpScreen(ModalScreen):
        BINDINGS = [Binding("escape,question_mark,q", "dismiss", show=False)]
        KEYS = [
            ("Playback", [("space", "play / pause"), ("n  /  p", "next / previous"),
                          ("←  /  →", "seek 10 s"), ("+  /  -", "volume"),
                          ("s", "shuffle"), ("r", "repeat: off · all · one"), ("l", "like / unlike")]),
            ("Browse", [("/", "search"), ("enter", "play · open"), ("a", "add to queue"),
                        ("A", "play next"), ("d", "remove from queue"),
                        ("backspace", "back"), ("tab", "sidebar ↔ list")]),
            ("Other", [("i", "sign-in"), ("?", "this list"), ("q", "quit")]),
        ]

        def compose(self) -> ComposeResult:
            rows = []
            for title, keys in self.KEYS:
                rows.append(C(title.upper(), "bold $fg3"))
                rows += [Content.assemble((f"  {k:<12}", "$c1"), (d, "$fg1")) for k, d in keys]
                rows.append(Content(""))
            rows.append(C("esc to close", "$fg3"))
            with Vertical(id="dialog"):
                yield Static(C("Keys", "bold $c2-bright"), id="dialog-title")
                yield Static(Content("\n").join(rows))

    class SignInScreen(ModalScreen):
        BINDINGS = [Binding("escape", "dismiss", show=False),
                    Binding("ctrl+r", "retry", "retry", priority=True),
                    Binding("ctrl+s", "save", "save headers", priority=True)]

        def compose(self) -> ComposeResult:
            s = self.app.session
            if s.signed_in:
                status = Content.assemble(("Signed in as ", "$fg2"), (s.account, "bold $fg0"), (f"  via {s.source}", "$fg3"))
            else:
                status = Content.assemble(("Not signed in", "bold $danger"), (f" · {s.reason}" if s.reason else "", "$fg3"))
            steps = Content.assemble(
                ("This player uses Chrome's YouTube session: open ", "$fg1"), ("music.youtube.com", "$c1"),
                (" in Chrome, sign in there, then press ", "$fg1"), ("ctrl+r", "$c1"), (" here.\n\n", "$fg1"),
                ("Or paste request headers instead: on music.youtube.com open DevTools (F12) → Network, "
                 "click a ", "$fg2"), ("browse", "$c1"), (" request, right-click → Copy → Copy request headers, "
                 "paste them below, then press ", "$fg2"), ("ctrl+s", "$c1"), (".", "$fg2"))
            with Vertical(id="dialog"):
                yield Static(C("Sign in", "bold $c2-bright"), id="dialog-title")
                yield Static(status, id="signin-status")
                yield Static(steps, id="signin-steps")
                yield TextArea(id="headers", soft_wrap=True, show_line_numbers=False)
                yield Static(Content.assemble(("ctrl+r", "$c1"), (" try Chrome again   ", "$fg3"),
                                              ("ctrl+s", "$c1"), (" save headers   ", "$fg3"),
                                              ("esc", "$c1"), (" close", "$fg3")))

        def action_retry(self):
            self.dismiss()
            self.app.connect()

        def action_save(self):
            raw = self.query_one("#headers", TextArea).text.strip()
            if not raw:
                self.app.notify("Paste the request headers first", severity="warning")
                return
            try:
                import ytmusicapi
                HEADERS_FILE.parent.mkdir(parents=True, exist_ok=True)
                ytmusicapi.setup(filepath=str(HEADERS_FILE), headers_raw=raw)
                os.chmod(HEADERS_FILE, 0o600)
            except Exception as e:
                self.app.notify(f"Those headers didn't parse: {short_error(e)}", severity="error")
                return
            self.dismiss()
            self.app.connect()

    @dataclass
    class View:
        key: str                 # the sidebar section it belongs to
        title: str
        subtitle: str = ""
        items: list = field(default_factory=list)   # (kind, payload)
        tracks: list = field(default_factory=list)  # playable songs, in order
        loading: bool = False
        error: str = ""
        empty: str = ""
        cursor: int = 0

    NAV = [("search", G_SEARCH, "Search"), ("liked", G_HEART, "Liked songs"),
           ("songs", G_NOTE, "Songs"), ("playlists", G_PLAYLIST, "Playlists"),
           ("albums", G_ALBUM, "Albums"), ("queue", G_QUEUE, "Queue")]
    LIBRARY = {"liked", "songs", "playlists", "albums"}
    KEY_HINTS = [("space", "play", "app.toggle"), ("n", "next", "app.next"), ("p", "prev", "app.prev"),
                 ("/", "search", "app.search"), ("a", "add to queue", "app.add"), ("l", "like", "app.like"),
                 ("s", "shuffle", "app.shuffle"), ("r", "repeat", "app.repeat"), ("?", "keys", "app.help"),
                 ("q", "quit", "app.quit")]
    SPINNER = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"

    class Music(App):
        CSS = """
        Screen { background: ansi_default; color: $fg1; }
        #body { height: 1fr; }
        #side { width: 28; padding: 1 1 0 2; border-right: solid $line; }
        #brand { height: 2; padding: 0 1; }
        #nav, #list {
            background: ansi_default; border: none; padding: 0; height: auto; max-height: 100%;
            scrollbar-size-vertical: 1; scrollbar-background: ansi_default;
            scrollbar-background-hover: ansi_default; scrollbar-background-active: ansi_default;
            scrollbar-color: $line; scrollbar-color-hover: $c1-dim; scrollbar-color-active: $c1;
        }
        #nav:focus, #list:focus { border: none; background-tint: 0%; }
        #nav > .option-list--option, #list > .option-list--option { padding: 0 1; }
        #nav > .option-list--option-highlighted, #list > .option-list--option-highlighted {
            background: $hover; color: $fg1; text-style: none;
        }
        #nav:focus > .option-list--option-highlighted, #list:focus > .option-list--option-highlighted {
            background: $sel; color: $fg0; text-style: none;
        }
        #nav > .option-list--option-hover, #list > .option-list--option-hover { background: $hover; }
        #nav > .option-list--option-disabled, #list > .option-list--option-disabled { color: $fg3; }
        #side-fill { height: 1fr; }
        #account { height: auto; padding: 1 1; }
        #main { width: 1fr; padding: 1 2 0 2; }
        #head { height: 2; }
        #title { width: 1fr; }
        #spin { width: 2; color: $c1; }
        #search {
            margin: 0 0 1 0; background: ansi_default; color: $fg0;
            border: round $line; padding: 0 1;
        }
        #search:focus { border: round $c1-dim; background-tint: 0%; }
        #search > .input--placeholder { color: $fg3; }
        #search > .input--cursor { background: $c1; color: $base; }
        #search > .input--selection { background: $sel; }
        #list { height: 1fr; }
        #empty { height: 1fr; content-align: center middle; text-align: center; color: $fg3; }
        #np { height: auto; padding: 1 2 0 2; border-top: solid $line; }
        #np-top, #np-bottom { height: 1; }
        #np-title { width: 1fr; }
        #np-flags { width: auto; height: 1; }
        #np-ctl { width: auto; height: 1; margin-right: 2; }
        #np-pos, #np-len { width: auto; color: $fg2; }
        #np-pos { margin-right: 1; }
        #np-len { margin-left: 1; }
        #np-bar { width: 1fr; height: 1; }
        Ctl { width: auto; height: 1; padding: 0 1; color: $fg1; }
        Ctl:hover { background: $hover; color: $c1-bright; }
        Ctl.on { color: $c1; }
        Ctl.off { color: $fg3; }
        Ctl.big { color: $c1; text-style: bold; }
        Ctl.big:hover { color: $c1-bright; }
        #np-vol { width: auto; margin-left: 2; }
        #keys { height: 1; padding: 0 1; margin-top: 1; }
        #keys Ctl { padding: 0 1; margin-right: 1; }
        #account { text-wrap: nowrap; text-overflow: ellipsis; }
        ModalScreen { background: transparent; align: center middle; }
        #dialog {
            width: 76; max-width: 90%; height: auto; max-height: 90%;
            background: $base-raised; border: round $c1-dim; padding: 1 2;
        }
        #dialog-title { margin-bottom: 1; }
        #signin-status { margin-bottom: 1; }
        #signin-steps { margin-bottom: 1; }
        #headers { height: 8; margin-bottom: 1; background: $base; border: round $line; }
        #headers:focus { border: round $c1-dim; }
        Toast { background: $base-raised; color: $fg1; border-left: outer $c1; }
        Toast.-error { border-left: outer $danger; }
        Toast.-warning { border-left: outer $c4; }
        .toast--title { color: $c1; text-style: bold; }
        """

        BINDINGS = [
            Binding("space", "toggle", "play/pause"),
            Binding("n", "next", "next"),
            Binding("p", "prev", "prev"),
            Binding("right", "seek(10)", show=False),
            Binding("left", "seek(-10)", show=False),
            Binding("plus,equals_sign", "volume(5)", show=False),
            Binding("minus", "volume(-5)", show=False),
            Binding("s", "shuffle", "shuffle"),
            Binding("r", "repeat", "repeat"),
            Binding("l", "like", "like"),
            Binding("slash", "search", "search", priority=False),
            Binding("i", "signin", "sign in"),
            Binding("question_mark", "help", "keys"),
            Binding("q", "quit", "quit"),
            Binding("ctrl+c", "quit", show=False, priority=True),
        ]

        def __init__(self, mpris, play=False):
            super().__init__(ansi_color=True)   # lets the background stay the terminal's (translucent) one
            self.mpris = mpris
            self.play_on_start = play
            self.session = Session()
            self.player = Player(self)
            self.views = {}             # sidebar section → root view
            self.stack = []             # drill-down views on top of the root
            self.section = "search"
            self.track_serial = 0
            self.connecting = True
            self.connected = asyncio.Event()   # set once the first sign-in attempt is done
            self.spin_frame = 0
            self._theme_flip = False
            self._palette = read_palette()
            self._colors_mtime = self._mtime()
            self._quitting = False
            self.register_theme(rice_theme("rice-a", self._palette))
            self.theme = "rice-a"

        def get_theme_variable_defaults(self):
            return theme_variables(DEFAULT_PALETTE)

        # -- layout --------------------------------------------------------------
        def compose(self) -> ComposeResult:
            with Horizontal(id="body"):
                with Vertical(id="side"):
                    yield Static(Content.assemble((f"{G_MUSIC}  ", "$c1"), (TITLE, "bold $fg0")), id="brand")
                    yield OptionList(id="nav")
                    yield Static(id="side-fill")
                    yield Static(id="account")
                with Vertical(id="main"):
                    with Horizontal(id="head"):
                        yield Static(id="title")
                        yield Static(id="spin")
                    yield Input(placeholder="Search songs, albums, artists, playlists", id="search")
                    yield OptionList(id="list")
                    yield Static(id="empty")
            with Vertical(id="np"):
                with Horizontal(id="np-top"):
                    yield Static(id="np-title")
                    with Horizontal(id="np-flags"):
                        yield Ctl(G_HEART_O, "app.like", id="np-like")
                        yield Ctl(G_SHUFFLE, "app.shuffle", id="np-shuffle")
                        yield Ctl(G_REPEAT, "app.repeat", id="np-repeat")
                        yield Static(id="np-vol")
                with Horizontal(id="np-bottom"):
                    with Horizontal(id="np-ctl"):
                        yield Ctl(G_PREV, "app.prev")
                        yield Ctl(G_PLAY, "app.toggle", id="np-play", classes="big")
                        yield Ctl(G_NEXT, "app.next")
                    yield Static(id="np-pos")
                    yield Bar(id="np-bar")
                    yield Static(id="np-len")
            with Horizontal(id="keys"):
                for key, label, action in KEY_HINTS:
                    yield Ctl(Content.assemble((key, "$c1"), (" " + label, "$fg3")), action)

        def on_resize(self, event):
            self.query_one("#side").display = event.size.width >= 64

        async def on_mount(self):
            loop = asyncio.get_running_loop()
            self.mpris.position = lambda: self.player.pos * 1_000_000
            self.mpris.dispatch = lambda m, a: loop.call_soon_threadsafe(self.mpris_call, m, a)
            with _quiet():
                loop.add_signal_handler(signal.SIGHUP, self._hangup)
                loop.add_signal_handler(signal.SIGTERM, self._hangup)
            try:
                state = json.loads(STATE_FILE.read_text())
            except (OSError, ValueError):
                state = {}
            self.player.restore(state)
            try:
                await self.player.mpv.start(self.player.volume)
            except (OSError, RuntimeError) as e:
                self.notify(f"mpv didn't start: {short_error(e)}", severity="error", timeout=30)
            self.render_nav()
            self.on_track(save=False)
            self.on_state()
            self.views["search"] = View("search", "Search", empty="Type a song, album, artist or playlist, then enter.")
            # The resumed track is resolved now, so play starts at once.
            self.player.resolver.prefetch(self.player.track)
            if self.play_on_start and self.player.track:
                self.open_section("queue")
                self.run_worker(self.player.play(), group="player")
            else:
                self.open_section("search")
            self.set_interval(0.25, self.tick)
            self.set_interval(1.5, self.watch_colors)
            self.set_interval(15, self.save_state)
            self.connect()

        # -- sign-in ---------------------------------------------------------------
        def connect(self):
            self.connecting = True
            self.render_account()
            self.run_worker(self._connect(), group="connect", exclusive=True)

        async def _connect(self):
            await asyncio.to_thread(self.session.connect)
            # The account's streams from now on (URLs resolved before are
            # the ones without it).
            self.player.resolver.cookies = self.session.cookie_text()
            self.player.resolver.cache.clear()
            self.connecting = False
            self.connected.set()
            # Library views from a previous session are stale now.
            for key in LIBRARY:
                self.views.pop(key, None)
            self.render_account()
            self.render_nav()
            if self.section in LIBRARY and not self.stack:
                self.open_section(self.section)

        async def api(self):
            """The YTMusic client, once the start-up sign-in has settled."""
            await self.connected.wait()
            return self.session.yt

        # -- views -----------------------------------------------------------------
        @property
        def view(self):
            return self.stack[-1] if self.stack else self.views.get(self.section)

        def open_section(self, key):
            if (v := self.view) is not None:
                v.cursor = self.query_one("#list", OptionList).highlighted or 0
            self.section, self.stack = key, []
            nav = self.query_one("#nav", OptionList)
            nav.highlighted = next(i for i, (k, *_) in enumerate(NAV) if k == key)
            if key == "queue":
                self.views["queue"] = self.queue_view()
            elif key in LIBRARY:
                if self.connecting:
                    self.views[key] = View(key, dict((k, l) for k, _, l in NAV)[key], loading=True)
                elif not self.session.signed_in:
                    self.views[key] = View(key, dict((k, l) for k, _, l in NAV)[key], empty=(
                        "Your library needs a YouTube sign-in.\n"
                        "Sign in to music.youtube.com in Chrome, then press i."))
                elif key not in self.views or self.views[key].error:
                    self.views[key] = View(key, dict((k, l) for k, _, l in NAV)[key], loading=True)
                    self.run_worker(self.load_library(key), group="load", exclusive=True)
            self.render_view()
            search = self.query_one("#search", Input)
            if key == "search" and not self.views["search"].items:
                search.focus()
            else:
                self.query_one("#list", OptionList).focus()

        def push(self, view):
            if (v := self.view) is not None:
                v.cursor = self.query_one("#list", OptionList).highlighted or 0
            self.stack.append(view)
            self.render_view()
            self.query_one("#list", OptionList).focus()

        def action_back(self):
            if self.stack:
                self.stack.pop()
                self.render_view()
                self.query_one("#list", OptionList).focus()

        def render_view(self):
            v = self.view
            if v is None:
                return
            sub = Content.assemble(("\n", ""), (v.subtitle, "$fg3")) if v.subtitle else Content("")
            self.query_one("#title", Static).update(Content.assemble(C(v.title, "bold $c2-bright"), sub))
            self.query_one("#search", Input).display = v.key == "search" and not self.stack
            lst = self.query_one("#list", OptionList)
            empty = self.query_one("#empty", Static)
            options = [self.option(kind, payload, v) for kind, payload in v.items]
            lst.set_options(options)
            if options:
                lst.highlighted = self._first_enabled(lst, min(v.cursor, len(options) - 1))
            lst.display = bool(options)
            msg = (C(f"Couldn't load this: {v.error}", "$danger") if v.error
                   else C("Loading…", "$fg3") if v.loading else C(v.empty, "$fg3"))
            empty.update(msg)
            empty.display = not options
            self.query_one("#spin", Static).update(SPINNER[self.spin_frame] if v.loading else "")
            # Hiding the list while it loaded dropped the focus; give it back.
            if options and self.focused is None and self.screen is self.screen_stack[0]:
                lst.focus()

        @staticmethod
        def _first_enabled(lst, i):
            n = lst.option_count
            for j in list(range(i, n)) + list(range(i - 1, -1, -1)):
                if not lst.get_option_at_index(j).disabled:
                    return j
            return None

        def option(self, kind, p, view):
            if kind == "header":
                return Option(Content.assemble(("\n" if p.get("gap") else "", ""), (p["text"].upper(), "bold $fg3")),
                              disabled=True)
            if kind == "song":
                t, n = p["track"], p.get("n")
                now = self.player.track
                playing = now is not None and now.vid == t.vid and (view.key != "queue" or p.get("qi") == self.player.index)
                mark = (G_PLAY if self.player.playing else G_PAUSE) if playing else (str(n) if n else "")
                heart = C(G_HEART, "$c1") if t.liked else C("")
                return Option(Cols(
                    (C(mark, "$c1" if playing else "$fg3"), 4, "r"),
                    (C(t.title, "bold $c1-bright" if playing else "$fg0"), 5.0, "l"),
                    (C(t.artists, "$fg2"), 3.0, "l"),
                    (C(t.album, "$fg3"), 3.0, "l", True),
                    (heart, 1, "l"),
                    (C(fmt_time(t.length) if t.length else "", "$fg3"), 7, "r")))
            if kind == "more":
                return Option(Cols((C(G_MORE, "$c1"), 4, "r"), (C(p["text"], "$c1"), 1.0, "l")))
            glyph = {"album": G_ALBUM, "artist": G_ARTIST, "playlist": G_PLAYLIST}[kind]
            return Option(Cols(
                (C(glyph, "$c1-dim"), 4, "r"),
                (C(p.get("title", ""), "$fg0"), 5.0, "l"),
                (C(p.get("by", ""), "$fg2"), 3.0, "l"),
                (C(p.get("info", ""), "$fg3"), 3.0, "l", True),
                (C(""), 1, "l"),
                (C(""), 7, "r")))

        def render_nav(self):
            nav = self.query_one("#nav", OptionList)
            keep = nav.highlighted
            opts = []
            for key, glyph, label in NAV:
                dim = key in LIBRARY and not self.session.signed_in and not self.connecting
                count = str(len(self.player.queue)) if key == "queue" and self.player.queue else ""
                opts.append(Option(Cols(
                    (C(glyph, "$fg3" if dim else "$c1"), 2, "l"),
                    (C(label, "$fg3" if dim else "$fg1"), 1.0, "l"),
                    (C(count, "$fg3"), 4, "r")), id=key))
            nav.set_options(opts)
            nav.highlighted = keep if keep is not None else 0

        def render_account(self):
            s = self.session
            if self.connecting:
                body = Content.assemble((f"{G_ACCOUNT}  ", "$fg3"), ("Signing in…", "$fg3"))
            elif s.signed_in:
                body = Content.assemble((f"{G_ACCOUNT}  ", "$c1"), (s.account, "$fg1"), ("\n   " + s.source, "$fg3"))
            else:
                body = Content.assemble((f"{G_ACCOUNT}  ", "$fg3"), ("Not signed in", "$fg2"),
                                        ("\n   press ", "$fg3"), ("i", "$c1"), (" to sign in", "$fg3"))
            self.query_one("#account", Static).update(body)

        # -- loading ---------------------------------------------------------------
        async def guarded(self, view, coro):
            view.loading, view.error = True, ""
            self.render_if_current(view)
            try:
                await coro
            except Exception as e:
                view.error = short_error(e)
            view.loading = False
            self.render_if_current(view)

        def render_if_current(self, view):
            if self.view is view:
                keep = self.query_one("#list", OptionList).highlighted
                if keep is not None:
                    view.cursor = keep
                self.render_view()

        async def load_library(self, key):
            v = self.views[key]
            yt = await self.api()

            async def go():
                if key == "liked":
                    await self.fill_playlist(v, "LM", liked=True)
                elif key == "songs":
                    # Library → Songs: the first hundred at once, the rest after.
                    data = await asyncio.to_thread(yt.get_library_songs, limit=100)
                    self.set_songs(v, data)
                    if len(data) >= 100:
                        v.loading = True
                        self.render_if_current(v)
                        self.set_songs(v, await asyncio.to_thread(yt.get_library_songs, limit=None))
                elif key == "playlists":
                    data = await asyncio.to_thread(yt.get_library_playlists, limit=None)
                    v.items = [("playlist", self.playlist_payload(d)) for d in data]
                    v.empty = "No playlists in your library yet."
                elif key == "albums":
                    data = await asyncio.to_thread(yt.get_library_albums, limit=None)
                    v.items = [("album", self.album_payload(d)) for d in data]
                    v.empty = "No albums in your library yet."
            await self.guarded(v, go())

        async def fill_playlist(self, v, pid, liked=False):
            """Songs of a playlist: the first hundred at once, the rest after."""
            yt = await self.api()
            data = await asyncio.to_thread(yt.get_playlist, pid, limit=100)
            self.set_tracks(v, data, liked)
            total = data.get("trackCount") or 0
            if total > len(data.get("tracks") or []):
                v.loading = True
                self.render_if_current(v)
                data = await asyncio.to_thread(yt.get_playlist, pid, limit=None)
                self.set_tracks(v, data, liked)

        def set_tracks(self, v, data, liked=False):
            if not v.title or v.title in ("Liked songs", "Playlist"):
                v.title = "Liked songs" if liked else (data.get("title") or "Playlist")
            tracks = [Track.from_api(d) for d in data.get("tracks") or []]
            tracks = [t for t in tracks if t]
            if liked:
                for t in tracks:
                    t.liked = True
            v.tracks = tracks
            v.items = [("song", {"track": t, "n": i + 1, "ti": i}) for i, t in enumerate(tracks)]
            author = data.get("author")
            author = author.get("name") if isinstance(author, dict) else (author or "")
            bits = ["Playlist" if not liked else "", author, f"{len(tracks)} songs",
                    data.get("duration") or ""]
            v.subtitle = " · ".join(b for b in bits if b)
            v.empty = "Nothing here yet."
            if liked and not tracks:
                # YouTube counts likes on plain videos but doesn't list them here.
                v.subtitle = ""
                v.empty = ("YouTube Music lists no liked songs for this account.\n"
                           "Press l while a song plays to like it; your saved songs are under Songs.")

        def set_songs(self, v, data):
            v.tracks = [t for t in (Track.from_api(d) for d in data or []) if t]
            v.items = [("song", {"track": t, "n": i + 1, "ti": i}) for i, t in enumerate(v.tracks)]
            total = sum(t.length for t in v.tracks)
            v.subtitle = " · ".join(b for b in (f"{len(v.tracks)} songs in your library",
                                                fmt_time(total) if total else "") if b)
            v.empty = "No songs in your library yet."

        @staticmethod
        def playlist_payload(d):
            pid = d.get("playlistId") or d.get("browseId") or ""
            by = d.get("author")
            by = join_artists(by) if isinstance(by, list) else (by.get("name") if isinstance(by, dict) else (by or ""))
            count = d.get("count") or d.get("itemCount") or ""
            info = f"{count} songs" if str(count).replace(",", "").isdigit() else str(count or "")
            return {"id": pid, "title": d.get("title") or "Playlist", "by": by, "info": info}

        @staticmethod
        def album_payload(d):
            kind = d.get("type") or "Album"
            info = " · ".join(str(b) for b in (kind, d.get("year")) if b)
            return {"id": d.get("browseId") or "", "title": d.get("title") or "Album",
                    "by": join_artists(d.get("artists")), "info": info}

        async def search(self, query):
            v = self.views["search"]
            v.cursor = 0

            async def go():
                yt = await self.api()
                wants = (("songs", 20), ("artists", 3), ("albums", 6), ("playlists", 6))
                res = await asyncio.gather(*(asyncio.to_thread(yt.search, query, filter=f, limit=n) for f, n in wants),
                                           return_exceptions=True)
                if all(isinstance(r, Exception) for r in res):
                    raise res[0]
                songs, artists, albums, playlists = [r[:n] if isinstance(r, list) else [] for r, (_, n) in zip(res, wants)]
                tracks = [t for t in (Track.from_api(d) for d in songs) if t]
                sections = {
                    "songs": [("song", {"track": t, "ti": i, "radio": True}) for i, t in enumerate(tracks)],
                    "artists": [("artist", {"id": d.get("browseId"), "title": d.get("artist") or d.get("title") or "",
                                            "by": "Artist", "info": d.get("subscribers") and f"{d['subscribers']} subscribers" or ""})
                                for d in artists if d.get("browseId")],
                    "albums": [("album", self.album_payload(d)) for d in albums if d.get("browseId")],
                    "playlists": [("playlist", self.playlist_payload(d)) for d in playlists],
                }
                order = ["songs", "artists", "albums", "playlists"]
                if artists and (artists[0].get("artist") or "").casefold() == query.casefold():
                    order = ["artists", "songs", "albums", "playlists"]
                v.items, v.tracks = [], tracks
                for name in order:
                    if sections[name]:
                        v.items.append(("header", {"text": name, "gap": bool(v.items)}))
                        v.items += sections[name]
                v.title, v.subtitle = "Search", f"Results for “{query}”"
                v.empty = f"Nothing found for “{query}”."
            await self.guarded(v, go())
            if self.view is v and v.items:
                self.query_one("#list", OptionList).focus()

        async def open_album(self, p):
            v = View(self.section, p.get("title") or "Album", "Album")
            self.push(v)

            async def go():
                data = await asyncio.to_thread((await self.api()).get_album, p["id"])
                thumbs = data.get("thumbnails")
                tracks = [Track.from_api(d, album=data.get("title", ""), thumbs=thumbs) for d in data.get("tracks") or []]
                v.tracks = [t for t in tracks if t]
                v.items = [("song", {"track": t, "n": i + 1, "ti": i}) for i, t in enumerate(v.tracks)]
                v.title = data.get("title") or v.title
                bits = [data.get("type") or "Album", join_artists(data.get("artists")), data.get("year"),
                        f"{len(v.tracks)} songs", data.get("duration")]
                v.subtitle = " · ".join(str(b) for b in bits if b)
                v.empty = "This album has nothing playable."
            await self.guarded(v, go())

        async def open_playlist(self, p):
            v = View(self.section, p.get("title") or "Playlist", "Playlist")
            self.push(v)
            await self.guarded(v, self.fill_playlist(v, p["id"]))

        async def open_artist(self, p):
            v = View(self.section, p.get("title") or "Artist", "Artist")
            self.push(v)

            async def go():
                data = await asyncio.to_thread((await self.api()).get_artist, p["id"])
                v.title = data.get("name") or v.title
                v.subtitle = " · ".join(b for b in ("Artist", data.get("subscribers") and f"{data['subscribers']} subscribers") if b)
                songs = data.get("songs") or {}
                v.tracks = [t for t in (Track.from_api(d) for d in songs.get("results") or []) if t]
                items = []
                if v.tracks:
                    items.append(("header", {"text": "Top songs"}))
                    items += [("song", {"track": t, "ti": i}) for i, t in enumerate(v.tracks)]
                    if songs.get("browseId"):
                        items.append(("more", {"text": "All songs", "id": songs["browseId"], "title": f"{v.title} · songs"}))
                for key, label in (("albums", "Albums"), ("singles", "Singles & EPs")):
                    rows = [d for d in (data.get(key) or {}).get("results") or [] if d.get("browseId")]
                    if rows:
                        items.append(("header", {"text": label, "gap": bool(items)}))
                        items += [("album", self.album_payload({**d, "artists": d.get("artists") or [{"name": v.title}],
                                                                  "type": d.get("type") or label.rstrip("s").split(" ")[0]}))
                                  for d in rows]
                v.items = items
                v.empty = "Nothing to show for this artist."
            await self.guarded(v, go())

        def queue_view(self):
            q = self.player.queue
            v = View("queue", "Queue", empty="The queue is empty. Play something from Search or your library.")
            v.tracks = list(q)
            v.items = [("song", {"track": t, "n": i + 1, "qi": i}) for i, t in enumerate(q)]
            if q:
                total = sum(t.length for t in q)
                bits = [f"{len(q)} songs", fmt_time(total) if total else "",
                        "radio" if self.player.radio else "", "shuffled" if self.player.shuffle else ""]
                v.subtitle = " · ".join(b for b in bits if b)
                v.cursor = max(0, self.player.index)
            return v

        # -- list actions ----------------------------------------------------------
        @on(OptionList.OptionSelected, "#nav")
        def nav_selected(self, event):
            self.open_section(event.option.id)

        @on(OptionList.OptionSelected, "#list")
        def list_selected(self, event):
            v = self.view
            if v is None or not 0 <= event.option_index < len(v.items):
                return
            kind, p = v.items[event.option_index]
            if kind == "song":
                if "qi" in p:
                    self.run_worker(self.player.play_index(p["qi"]), group="player")
                elif p.get("radio"):
                    self.start_radio(p["track"])
                else:
                    self.player.set_queue(v.tracks, p["ti"])
            elif kind == "album":
                self.run_worker(self.open_album(p), group="load", exclusive=True)
            elif kind == "playlist":
                self.run_worker(self.open_playlist(p), group="load", exclusive=True)
            elif kind == "artist":
                self.run_worker(self.open_artist(p), group="load", exclusive=True)
            elif kind == "more":
                self.run_worker(self.open_playlist(p), group="load", exclusive=True)

        def start_radio(self, track):
            """A song from search plays, then YouTube Music's up-next follows."""
            self.player.set_queue([track], radio=True)
            self.run_worker(self._radio(track), group="radio", exclusive=True)

        async def _radio(self, seed):
            try:
                yt = await self.api()
                data = await asyncio.to_thread(yt.get_watch_playlist, videoId=seed.vid, limit=50)
            except Exception as e:
                self.notify(f"Couldn't load what plays next: {short_error(e)}", severity="warning")
                return
            if self.player.queue[:1] != [seed]:
                return   # something else started meanwhile
            have = {seed.vid}
            for d in data.get("tracks") or []:
                t = Track.from_api(d)
                if t and t.vid not in have:
                    have.add(t.vid)
                    self.player.queue.append(t)
            self.on_queue()
            if self.player.index + 1 < len(self.player.queue):
                self.player.resolver.prefetch(self.player.queue[self.player.index + 1])

        def highlighted_song(self):
            v = self.view
            i = self.query_one("#list", OptionList).highlighted
            if v is None or i is None or not 0 <= i < len(v.items):
                return None, None
            kind, p = v.items[i]
            return (p, v) if kind == "song" else (None, None)

        def action_add(self, play_next=False):
            p, _ = self.highlighted_song()
            if p is None:
                return
            t = p["track"]
            self.player.add(Track.from_dict(asdict(t)), play_next=play_next)
            self.notify(f"{'Plays next' if play_next else 'Added to queue'}: {t.title}", timeout=2)

        def action_remove(self):
            p, v = self.highlighted_song()
            if p is not None and v.key == "queue" and "qi" in p:
                self.player.remove(p["qi"])

        def on_key(self, event: events.Key):
            focused = self.focused
            if isinstance(focused, Input):
                if event.key == "escape":
                    event.stop()
                    if self.view and self.view.items:
                        self.query_one("#list", OptionList).focus()
                    else:
                        self.query_one("#nav", OptionList).focus()
                return
            if isinstance(focused, TextArea):
                return
            if event.key in ("backspace", "escape") and self.stack:
                event.stop()
                self.action_back()
            elif event.character == "a":
                event.stop()
                self.action_add()
            elif event.character == "A":
                event.stop()
                self.action_add(play_next=True)
            elif event.key in ("d", "delete"):
                event.stop()
                self.action_remove()

        @on(Input.Submitted, "#search")
        def search_submitted(self, event):
            q = event.value.strip()
            if q:
                self.run_worker(self.search(q), group="load", exclusive=True)

        # -- transport actions -----------------------------------------------------
        def action_toggle(self):
            self.run_worker(self.player.toggle(), group="player")

        def action_next(self):
            self.run_worker(self.player.advance(), group="player")

        def action_prev(self):
            self.run_worker(self.player.back(), group="player")

        def action_seek(self, delta):
            self.player.seek(float(delta))

        def seek_fraction(self, f):
            if self.player.dur:
                self.player.seek_to(f * self.player.dur)

        def action_volume(self, delta):
            self.player.set_volume(self.player.volume + int(delta))

        def action_shuffle(self):
            self.player.toggle_shuffle()

        def action_repeat(self):
            self.player.cycle_repeat()

        def action_search(self):
            self.open_section("search")
            search = self.query_one("#search", Input)
            search.focus()
            search.select_all()

        def action_help(self):
            self.push_screen(HelpScreen())

        def action_signin(self):
            self.push_screen(SignInScreen())

        def action_like(self):
            t = self.player.track
            if t is None:
                return
            if not self.session.signed_in:
                self.notify("Liking needs a YouTube sign-in (press i)", severity="warning")
                return
            self.run_worker(self._like(t), group="like")

        async def _like(self, t):
            from ytmusicapi.models.content.enums import LikeStatus
            want = not t.liked
            try:
                await asyncio.to_thread(self.session.yt.rate_song, t.vid, LikeStatus.LIKE if want else LikeStatus.INDIFFERENT)
            except Exception as e:
                self.notify(f"Couldn't update the like: {short_error(e)}", severity="error")
                return
            for q in self.player.queue:
                if q.vid == t.vid:
                    q.liked = want
            self.views.pop("liked", None)   # reload it next time
            self.on_state()
            self.refresh_list()

        async def action_quit(self):
            self._quitting = True
            self.save_state()
            await self.player.mpv.quit()
            self.exit()

        def _hangup(self):
            # The terminal window closed: keep the queue and position.
            self._quitting = True
            self.save_state()
            self.exit()

        # -- MPRIS -----------------------------------------------------------------
        def mpris_call(self, method, args):
            p = self.player
            if method == "Play":
                self.run_worker(p.play(), group="player")
            elif method in ("Pause", "Stop"):
                p.pause()
            elif method == "PlayPause":
                self.action_toggle()
            elif method == "Next":
                self.action_next()
            elif method == "Previous":
                self.action_prev()
            elif method == "Seek":
                p.seek(args[0] / 1_000_000)
            elif method == "SetPosition":
                p.seek_to(args[1] / 1_000_000)
            elif method == "OpenUri":
                if m := re.search(r"[?&]v=([\w-]{11})", args[0]):
                    self.start_radio(Track(vid=m.group(1), title="Loading…"))
            elif method == "Raise":
                self.run_worker(asyncio.to_thread(raise_window), group="raise")
            elif method == "Quit":
                self.run_worker(self.action_quit())
            elif method == "set:LoopStatus":
                p.repeat = {"None": "off", "Track": "one", "Playlist": "all"}.get(args[0], "off")
                self.on_state()
            elif method == "set:Shuffle":
                if bool(args[0]) != p.shuffle:
                    p.toggle_shuffle()
            elif method == "set:Volume":
                p.set_volume(round(float(args[0]) * 100))

        def publish(self, metadata=False):
            p = self.player
            t = p.track
            status = "Stopped" if t is None else ("Playing" if p.playing else "Paused")
            extra = {"metadata": (t, p.dur or t.length, self.track_serial) if t else ()} if metadata else {}
            self.mpris.changed(
                PlaybackStatus=status,
                LoopStatus={"off": "None", "one": "Track", "all": "Playlist"}[p.repeat],
                Shuffle=p.shuffle, Volume=p.volume / 100,
                CanPlay=t is not None, CanGoNext=t is not None and (p.index + 1 < len(p.queue) or p.repeat == "all"),
                CanGoPrevious=t is not None, **extra)

        # -- player callbacks -----------------------------------------------------
        def on_track(self, save=True):
            self.track_serial += 1
            self.publish(metadata=True)
            self.render_np()
            self.refresh_list()
            if save:
                self.save_state()

        def on_metadata(self):
            self.publish(metadata=True)
            self.render_np()

        def on_state(self, rows=True):
            self.publish()
            self.render_np()
            if rows:
                self.refresh_list()

        def on_queue(self):
            self.render_nav()
            if self.section == "queue" and not self.stack:
                lst = self.query_one("#list", OptionList)
                keep = lst.highlighted
                self.views["queue"] = self.queue_view()
                if keep is not None:
                    self.views["queue"].cursor = keep
                self.render_view()
            self.publish()

        def on_seeked(self):
            self.mpris.seeked(self.player.pos * 1_000_000)
            self.render_np()

        def on_mpv_exit(self):
            if not self._quitting:
                self.notify("mpv stopped; restarting it", severity="warning")
                self.run_worker(self._restart_mpv(), group="mpv", exclusive=True)

        async def _restart_mpv(self):
            p = self.player
            p.mpv = Mpv(p._event)
            p._entry, p._next, p.idle, p.paused = None, None, True, True
            try:
                await p.mpv.start(p.volume)
            except (OSError, RuntimeError) as e:
                self.notify(f"mpv didn't start: {short_error(e)}", severity="error", timeout=30)
            self.on_state()

        def refresh_list(self):
            """Re-render rows in place (now-playing marker, hearts) without
            losing the scroll position."""
            v = self.view
            if v is None or not v.items:
                return
            lst = self.query_one("#list", OptionList)
            keep, scroll = lst.highlighted, lst.scroll_offset
            lst.set_options([self.option(kind, payload, v) for kind, payload in v.items])
            if keep is not None:
                lst.highlighted = keep
            lst.scroll_to(scroll.x, scroll.y, animate=False, immediate=True)

        # -- now playing -----------------------------------------------------------
        def render_np(self):
            p = self.player
            t = p.track
            title = self.query_one("#np-title", Static)
            if t is None:
                title.update(C("Nothing playing — press / to search", "$fg3"))
            else:
                by = " · ".join(b for b in (t.artists, t.album) if b)
                title.update(Content.assemble((t.title, "bold $c2-bright"), ("   " if by else "", ""), (by, "$fg2")))
            def flag(wid, glyph, on):
                w = self.query_one(wid, Ctl)
                w.update(glyph)
                w.set_class(on, "on")
                w.set_class(not on, "off")
            liked = bool(t and t.liked)
            flag("#np-like", G_HEART if liked else G_HEART_O, liked)
            flag("#np-shuffle", G_SHUFFLE, p.shuffle)
            flag("#np-repeat", G_REPEAT_ONE if p.repeat == "one" else G_REPEAT, p.repeat != "off")
            self.query_one("#np-vol", Static).update(Content.assemble((f"{G_VOLUME} ", "$fg3"), (f"{p.volume:>3}", "$fg2")))
            self.query_one("#np-play", Ctl).update(G_PAUSE if p.playing else G_PLAY)
            self.render_progress()

        def render_progress(self):
            p = self.player
            dur = p.dur or (p.track.length if p.track else 0)
            pos = min(p.pos, dur) if dur else p.pos
            if p.loading:   # YouTube holds a fresh stream back for a few seconds
                self.query_one("#np-pos", Static).update(C(SPINNER[self.spin_frame], "$c1"))
            else:
                self.query_one("#np-pos", Static).update(C(fmt_time(pos) if p.track else "", "$fg2"))
            self.query_one("#np-len", Static).update(C(fmt_time(dur) if dur else "", "$fg2"))
            self.query_one("#np-bar", Bar).ratio = (pos / dur) if dur else 0.0

        def tick(self):
            v = self.view
            busy = v is not None and v.loading
            if busy or self.player.loading:
                self.spin_frame = (self.spin_frame + 1) % len(SPINNER)
            if busy:
                self.query_one("#spin", Static).update(SPINNER[self.spin_frame])
            if self.player.track is not None and (not self.player.paused or self.player.loading):
                self.render_progress()

        # -- theme + state ---------------------------------------------------------
        @staticmethod
        def _mtime():
            try:
                return COLORS_FILE.stat().st_mtime
            except OSError:
                return 0

        def watch_colors(self):
            """rice-theme rewrites the palette file; follow it, no restart."""
            m = self._mtime()
            if m == self._colors_mtime:
                return
            self._colors_mtime = m
            pal = read_palette()
            if pal == self._palette:
                return
            self._palette = pal
            # A new name each time: re-setting the same theme is a no-op.
            self._theme_flip = not self._theme_flip
            name = "rice-b" if self._theme_flip else "rice-a"
            self.register_theme(rice_theme(name, pal))
            self.theme = name
            self.render_nav()
            self.render_view()
            self.render_np()
            self.render_account()

        def save_state(self):
            try:
                STATE_FILE.parent.mkdir(parents=True, exist_ok=True)
                tmp = STATE_FILE.with_suffix(".tmp")
                tmp.write_text(json.dumps(self.player.snapshot()))
                tmp.replace(STATE_FILE)
            except OSError:
                pass

    return Music


# --------------------------------------------------------------------------
#  entry
# --------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(prog="sanganak-music", description="YouTube Music in a terminal.")
    ap.add_argument("--play", action="store_true", help="resume the last queue (the top bar's play button)")
    ap.add_argument("--status", action="store_true", help="print the sign-in state and exit")
    args = ap.parse_args()

    if args.status:
        s = Session()
        s.connect()
        if s.signed_in:
            print(f"signed in as {s.account} ({s.source})")
        else:
            print(f"not signed in: {s.reason or 'no session found'}")
            sys.exit(1)
        return

    # Already running: bring it up instead of starting a second one.
    if hand_off(args.play):
        return
    # Its packages come with Finish setup (packages/apps.txt); say so rather
    # than open a terminal that dies on an import.
    import importlib.util
    missing = [p for p, ok in (("mpv", shutil.which("mpv")), ("yt-dlp", shutil.which("yt-dlp")),
                                ("python-textual", importlib.util.find_spec("textual")),
                                ("python-ytmusicapi", importlib.util.find_spec("ytmusicapi"))) if not ok]
    if missing:
        msg = "Missing " + ", ".join(missing) + " (Finish setup installs them)"
        if not sys.stdin.isatty() and shutil.which("notify-send"):
            subprocess.run(["notify-send", "-a", TITLE, TITLE, msg])
        sys.exit(f"sanganak-music: {msg}")
    # Started from the bar or the launcher: open our own terminal.
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        argv = [sys.executable, os.path.abspath(__file__)] + (["--play"] if args.play else [])
        os.execvp("alacritty", ["alacritty", "--class", APP_ID, "--title", TITLE, "-e", *argv])

    mpris = Mpris()
    if mpris.start() is False:      # lost a race with another instance
        hand_off(args.play)
        return
    build_app()(mpris, play=args.play).run()


if __name__ == "__main__":
    main()
