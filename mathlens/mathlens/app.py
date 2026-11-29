"""The popup: a borderless GTK4 window holding one WebKit view, and no other widgets.

Everything visible is the page in web/. This process stays running (hidden) after
the first use so later captures open instantly, and takes requests from the
`mathlens` client over a Unix socket in the user's runtime directory.
"""
import base64
import io
import json
import os
import signal
import socket
import subprocess
import threading

import gi

gi.require_version("Gdk", "4.0")
gi.require_version("Gtk", "4.0")
gi.require_version("WebKit", "6.0")
from gi.repository import Gdk, Gio, GLib, Gtk, WebKit  # noqa: E402

from . import config, theme  # noqa: E402
from .cli import send, socket_path  # noqa: E402
from .engine import Engine  # noqa: E402

APP_ID = "sanganak.mathlens"     # also the Wayland app-id that niri's window rules match
PAGE = config.ROOT / "web/index.html"
THUMB_MAX = 1400


def thumbnail(path):
    """A data: URL for the page (CSP allows images only from data:)."""
    from PIL import Image

    img = Image.open(path)
    if max(img.size) > THUMB_MAX:
        img.thumbnail((THUMB_MAX, THUMB_MAX), Image.LANCZOS)
    out = io.BytesIO()
    img.save(out, "PNG")
    return "data:image/png;base64," + base64.b64encode(out.getvalue()).decode()


class Popup:
    def __init__(self, cfg, first_message, config_error):
        self.cfg = cfg
        self.first_message = first_message
        self.config_error = config_error
        self.engine = Engine(cfg, self._from_worker)
        self.engine.verify = bool(config.read_state().get("verify", cfg["general"].get("verify", False)))
        self.model = config.current_model(cfg)
        self.page_ready = False
        self.queue = []
        self.monitors = []
        self.theme_timer = 0
        self.idle_timer = 0
        self.gtk = Gtk.Application(application_id=APP_ID, flags=Gio.ApplicationFlags.NON_UNIQUE)
        self.gtk.connect("activate", self._on_activate)

    # --- window ---------------------------------------------------------
    def _on_activate(self, _app):
        self.gtk.hold()      # stay alive with no visible window
        self._build_window()
        self._watch_theme()
        self._start_socket()
        if self.first_message:
            self._handle(self.first_message)

    def _build_window(self):
        # Not fully transparent: GTK doesn't attach a buffer for an empty frame, and
        # WebKit paints nothing until the window is on screen, so a clear background
        # never maps the window. It only showed up under GTK's built-in Adwaita, whose
        # `window.tiled` box-shadow drew something; adw-gtk3 has none. 1% black is
        # invisible under the page, which covers the window in --base at 88%.
        css = Gtk.CssProvider()
        css.load_from_string("window, window.background { background: rgba(0, 0, 0, 0.01); }")
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

        self.win = Gtk.ApplicationWindow(application=self.gtk, title="mathlens", decorated=False)
        w = self.cfg["window"]
        self.win.set_default_size(w["width"], w["height"])
        self.win.connect("close-request", self._on_close_request)

        manager = WebKit.UserContentManager()
        manager.register_script_message_handler("ml", None)
        manager.connect("script-message-received::ml", self._on_message)
        self.view = WebKit.WebView(user_content_manager=manager, network_session=WebKit.NetworkSession.new_ephemeral())
        self.view.set_background_color(Gdk.RGBA(0, 0, 0, 0))
        s = self.view.get_settings()
        s.set_allow_file_access_from_file_urls(True)      # the page's own fonts and scripts
        s.set_allow_universal_access_from_file_urls(False)
        s.set_enable_developer_extras(False)
        s.set_enable_webaudio(False)
        s.set_enable_webgl(False)
        s.set_enable_media(False)
        s.set_javascript_can_access_clipboard(False)
        self.view.connect("decide-policy", self._on_policy)
        self.view.connect("context-menu", lambda *_: True)
        self.view.connect("web-process-terminated", self._on_crash)

        # Backstop for Esc, if the page can't take it because its process is gone.
        keys = Gtk.EventControllerKey()
        keys.connect("key-pressed", self._on_key)
        self.win.add_controller(keys)

        self.win.set_child(self.view)
        self.view.load_uri(PAGE.as_uri())

    def _on_key(self, _ctl, keyval, _code, _state):
        if keyval == Gdk.KEY_Escape and not self.page_ready:
            self._close()
            return True
        return False

    def _on_policy(self, _view, decision, kind):
        if kind == WebKit.PolicyDecisionType.NAVIGATION_ACTION:
            uri = decision.get_navigation_action().get_request().get_uri()
            if uri != PAGE.as_uri():
                decision.ignore()    # model output must never be able to navigate this page
                return True
        elif kind == WebKit.PolicyDecisionType.NEW_WINDOW_ACTION:
            decision.ignore()
            return True
        return False

    def _on_crash(self, view, _reason):
        self.page_ready = False
        view.load_uri(PAGE.as_uri())

    def _on_close_request(self, _win):
        self._close()
        return True

    def _close(self):
        self.engine.stop()
        self.win.set_visible(False)
        minutes = self.cfg["general"].get("idle_exit_minutes", 0)
        if minutes > 0 and not self.idle_timer:
            self.idle_timer = GLib.timeout_add_seconds(int(minutes * 60), self._idle_exit)

    def _idle_exit(self):
        self.idle_timer = 0
        if not self.win.get_visible():
            self.gtk.quit()
        return False

    def _show(self):
        if self.idle_timer:
            GLib.source_remove(self.idle_timer)
            self.idle_timer = 0
        self.win.present()

    # --- page bridge ----------------------------------------------------
    def push(self, event):
        if not self.page_ready:
            self.queue.append(event)
            return False
        self.view.evaluate_javascript(f"ml.on({json.dumps(event)})", -1, None, None, None, None, None)
        return False

    def _from_worker(self, event):
        GLib.idle_add(self.push, event)

    def _on_message(self, _manager, value):
        try:
            msg = json.loads(value.to_string())
        except ValueError:
            return
        handler = getattr(self, f"_cmd_{msg.get('cmd')}", None)
        if handler:
            handler(msg)

    def _push_init(self):
        models = [{"key": k, "label": m.get("label", k), "name": m.get("name", ""), "cloud": m["kind"] != "local"}
                  for k, m in self.cfg["models"].items()]
        self.push({"ev": "init", "models": models, "current": self.model, "verify": self.engine.verify,
                   "keys": self.cfg["keys"], "error": self.config_error})
        self.push({"ev": "theme", "tokens": theme.tokens(self.cfg)})

    # --- commands from the page -----------------------------------------
    def _cmd_ready(self, _msg):
        self.page_ready = True
        self._push_init()
        pending, self.queue = self.queue, []
        for event in pending:
            self.push(event)

    def _cmd_close(self, _msg):
        self._close()

    def _cmd_select_model(self, msg):
        if msg.get("model") in self.cfg["models"]:
            self.model = msg["model"]
            config.write_state(model=self.model)
            self.push({"ev": "selected", "model": self.model})

    def _cmd_cycle_model(self, _msg):
        self.model = config.cycle_model(self.cfg)
        self.push({"ev": "selected", "model": self.model})

    def _cmd_verify(self, msg):
        self.engine.verify = bool(msg.get("on"))
        config.write_state(verify=self.engine.verify)

    def _cmd_rerun(self, _msg):
        self.push({"ev": "clear"})
        self.engine.rerun(self.model)

    def _cmd_stop(self, _msg):
        self.engine.stop()

    def _cmd_followup(self, msg):
        self.engine.followup(msg.get("text", ""), self.model)

    def _cmd_second_opinion(self, msg):
        if msg.get("model") in self.cfg["models"]:
            self.engine.second_opinion(msg["model"])

    def _cmd_copy(self, msg):
        what = msg.get("what")
        text = self.engine.final_answer() if what == "answer" else self.engine.full_solution()
        label = "the final answer" if what == "answer" else "the full solution"
        try:
            # wl-copy stays behind to serve the clipboard, so its output must not hold a pipe open.
            proc = subprocess.Popen(["wl-copy"], stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            proc.communicate(text.encode(), timeout=3)
            self.push({"ev": "copied", "what": label, "ok": proc.returncode == 0, "error": f"wl-copy exited {proc.returncode}"})
        except (OSError, subprocess.TimeoutExpired) as e:
            self.push({"ev": "copied", "what": label, "ok": False, "error": str(e)})

    # --- requests from the mathlens client ------------------------------
    def _handle(self, msg):
        cmd = msg.get("cmd")
        if cmd == "open":
            one_off = msg.get("model")
            model = one_off if one_off in self.cfg["models"] else config.current_model(self.cfg)
            self.model = model     # one-off choices show in the switcher but aren't remembered
            self.push({"ev": "selected", "model": model})
            self.push({"ev": "problem", "image": thumbnail(msg["image"])})
            self._show()
            self.engine.new_problem(msg["image"], model)
        elif cmd == "sync":
            self.model = config.current_model(self.cfg)
            self.push({"ev": "selected", "model": self.model})
        return False

    def _start_socket(self):
        path = socket_path()
        try:
            path.unlink()
        except FileNotFoundError:
            pass
        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        old = os.umask(0o177)     # only this user may connect
        server.bind(str(path))
        os.umask(old)
        server.listen(4)

        def loop():
            while True:
                conn, _ = server.accept()
                with conn:
                    conn.settimeout(2)
                    data = b""
                    try:
                        while not data.endswith(b"\n"):
                            chunk = conn.recv(65536)
                            if not chunk:
                                break
                            data += chunk
                        GLib.idle_add(self._handle, json.loads(data))
                    except (OSError, ValueError):
                        continue

        threading.Thread(target=loop, daemon=True).start()

    # --- live theme -----------------------------------------------------
    def _watch_theme(self):
        for path in theme.watched_files(self.cfg):
            monitor = Gio.File.new_for_path(str(path)).monitor_file(Gio.FileMonitorFlags.NONE, None)
            monitor.connect("changed", self._on_theme_file)
            self.monitors.append(monitor)    # a dropped monitor stops firing

    def _on_theme_file(self, *_):
        if self.theme_timer:
            GLib.source_remove(self.theme_timer)
        self.theme_timer = GLib.timeout_add(150, self._push_theme)

    def _push_theme(self):
        self.theme_timer = 0
        self.push({"ev": "theme", "tokens": theme.tokens(self.cfg)})
        return False

    def run(self):
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, self.gtk.quit)
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGINT, self.gtk.quit)
        try:
            return self.gtk.run([])
        finally:
            socket_path().unlink(missing_ok=True)


def main(cfg, first_message, config_error):
    # A second popup process hands its request over and leaves.
    if first_message and send(first_message):
        return 0
    return Popup(cfg, first_message, config_error).run()
