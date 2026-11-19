#!/usr/bin/env bash
# sanganak-lock — lock the session with hyprlock, the clock / date / password
# pill / power row on the main monitor only. Every other screen is still locked
# (ext-session-lock covers all outputs) but shows just the blurred wallpaper.
#
# Bound to Mod+L and the power flyout's Lock. Does nothing if already locked.
#
# The main monitor is PRIMARY when it is connected and on (DP-1, the
# "primary" output in dotfiles/niri/config.base.kdl), else the output niri has
# focused (laptop, USB stick on another machine). The widgets that follow it are
# the ones whose line in hyprlock.conf reads `monitor =   # lock-main`: this
# script fills in the output name on a copy of the config and runs hyprlock on
# that. A bare `hyprlock` reads the empty value, so it draws them on every
# screen — locking never depends on this script working.
set -uo pipefail

PRIMARY="DP-1"
CONF="$HOME/.config/hypr/hyprlock.conf"
RUN="${XDG_RUNTIME_DIR:-/tmp}/sanganak-lock.conf"

pgrep -x hyprlock >/dev/null && exit 0

main="$(niri msg --json outputs 2>/dev/null \
    | jq -r --arg p "$PRIMARY" 'if (.[$p].current_mode // null) != null then $p else empty end' 2>/dev/null)"
[[ -n "$main" ]] || main="$(niri msg --json focused-output 2>/dev/null | jq -r '.name // empty' 2>/dev/null)"

if [[ -n "$main" && -r "$CONF" ]] \
    && sed -E "s|^([[:space:]]*monitor[[:space:]]*=)[[:space:]]*#[[:space:]]*lock-main.*$|\1 $main|" \
        "$CONF" >"$RUN.tmp" 2>/dev/null \
    && mv -f "$RUN.tmp" "$RUN"; then
    exec hyprlock -c "$RUN"
fi
rm -f "$RUN.tmp"
exec hyprlock
