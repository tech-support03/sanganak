#!/usr/bin/env bash
# wallpaper-init — start the wallpaper daemon and pick a wallpaper from
# ~/Pictures/Wallpapers. The `swww` AUR package now ships its binaries as
# `awww`/`awww-daemon`, so resolve whichever name exists.
set -Eeuo pipefail

WP_DIR="$HOME/Pictures/Wallpapers"
TRANSITION_ARGS=(--transition-type grow --transition-pos 0.85,0.95 --transition-step 60 --transition-fps 60)

mapfile -t imgs < <(find "$WP_DIR" -maxdepth 1 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) | sort)
[[ ${#imgs[@]} -eq 0 ]] && exit 0

# Deterministic-on-startup but rotates across reboots: pick by day-of-year.
idx=$(( $(date +%j) % ${#imgs[@]} ))

# First-login race: niri brings the output up and kanshi re-applies its
# display profile a few milliseconds later, reconfiguring that same output. A
# wallpaper mapped in between races the reconfigure and comes up blank — which
# is why a manual `wallpaper-next` (Mod+Shift+B) was needed to get a wallpaper
# on boot. Wait for an output that has a current mode, then let kanshi settle,
# before mapping the background.
if command -v niri >/dev/null 2>&1; then
    for _ in $(seq 1 50); do
        niri msg --json outputs 2>/dev/null | grep -q '"current_mode":[0-9]' && break
        sleep 0.1
    done
    sleep 0.5
fi

if command -v awww >/dev/null 2>&1; then
    WP_CLI=awww; WP_DAEMON=awww-daemon
elif command -v swww >/dev/null 2>&1; then
    WP_CLI=swww; WP_DAEMON=swww-daemon
else
    WP_CLI=""
fi

if [[ -n "$WP_CLI" ]]; then
    WP_DAEMON="${WP_CLI}-daemon"
    if ! pgrep -x "$WP_DAEMON" >/dev/null 2>&1; then
        rm -f "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"/wayland-*-"$WP_DAEMON".sock 2>/dev/null || true
        "$WP_DAEMON" &
        disown
    fi
    for _ in $(seq 1 50); do
        "$WP_CLI" query >/dev/null 2>&1 && break
        sleep 0.1
    done
fi

# One redraw at a time with wallpaper-next (same lock); swaybg closes fd 9 so
# it doesn't hold the lock for good. `wallpaper span on` gives
# "OUTPUT<TAB>CROP" per screen; empty while it's off (the default) or with one
# screen, and then every screen gets the whole image.
img="${imgs[$idx]}"
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/wallpaper.lock"
flock -w 20 9 || true
mapfile -t span < <(wallpaper-span "$img" 2>/dev/null || true)

if [[ -n "$WP_CLI" ]]; then
    if (( ${#span[@]} )); then
        for s in "${span[@]}"; do "$WP_CLI" img -o "${s%%$'\t'*}" "${s#*$'\t'}" "${TRANSITION_ARGS[@]}"; done
    else
        "$WP_CLI" img "$img" "${TRANSITION_ARGS[@]}"
    fi
elif command -v swaybg >/dev/null 2>&1; then
    # `*` (the whole image) covers a screen plugged in after the crops were cut.
    args=(-o '*' -i "$img" -m fill)
    for s in "${span[@]}"; do args+=(-o "${s%%$'\t'*}" -i "${s#*$'\t'}" -m fill); done
    pkill -x swaybg 2>/dev/null || true
    # setsid -f fully detaches swaybg from this short-lived init script so it
    # outlives the spawn-at-startup scope and keeps redrawing on output changes.
    setsid -f swaybg "${args[@]}" >/dev/null 2>&1 9>&- || \
        { swaybg "${args[@]}" 9>&- & disown; }
else
    exit 0
fi
exec 9>&-
# Remember it (rice-theme's pywal theme reads it), and re-theme from it when
# the wallpaper theme is active — `wal-sync` does nothing under a named theme.
printf '%s\n' "$img" > "$HOME/.cache/wallpaper-current"
command -v rice-theme >/dev/null 2>&1 && rice-theme wal-sync "$img" >/dev/null 2>&1 || true
# Pre-blurred copy for hyprlock's lock background (kept in sync with wallpaper).
if command -v magick >/dev/null 2>&1; then
    magick "$img" -resize 2560x1440^ -gravity center -extent 2560x1440 \
        -blur 0x16 -modulate 72 "$HOME/.cache/lockscreen-bg.jpg" || true
fi
