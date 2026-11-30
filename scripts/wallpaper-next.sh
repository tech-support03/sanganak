#!/usr/bin/env bash
# wallpaper-next — advance to the next wallpaper in ~/Pictures/Wallpapers/.
# Persists the current index in ~/.cache/wallpaper-index so cycles survive
# across invocations without repeating.
#
#   wallpaper-next          the next one (Mod+Shift+B)
#   wallpaper-next IMAGE    show IMAGE (a file in that folder) — `wallpaper`
#                           uses this to add / set / remove
set -Eeuo pipefail

WP_DIR="$HOME/Pictures/Wallpapers"
CACHE="$HOME/.cache/wallpaper-index"
TRANSITION_ARGS=(--transition-type grow --transition-pos 0.85,0.95 --transition-step 60 --transition-fps 60)

mapfile -t imgs < <(find "$WP_DIR" -maxdepth 1 -type f \
    \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) | sort)
[[ ${#imgs[@]} -eq 0 ]] && exit 0

if [[ -n "${1:-}" ]]; then
    want="$(readlink -f "$1")"; idx=-1
    for i in "${!imgs[@]}"; do [[ "$(readlink -f "${imgs[$i]}")" == "$want" ]] && idx=$i; done
    (( idx >= 0 )) || { echo "wallpaper-next: $1 is not in $WP_DIR" >&2; exit 1; }
elif [[ -f "$CACHE" ]]; then
    idx=$(<"$CACHE")
    idx=$(( (idx + 1) % ${#imgs[@]} ))
else
    idx=0
fi
echo "$idx" > "$CACHE"
img="${imgs[$idx]}"
# Showing the one that's already up again (`wallpaper span` does, to redraw it)
# leaves the theme and the lock background alone.
[[ "$(head -n1 "$HOME/.cache/wallpaper-current" 2>/dev/null)" == "$img" ]] && redraw=1 || redraw=""

# One redraw at a time, so a burst of Mod+Shift+B can't leave two swaybgs, or
# one pointed at span crops the next run has cleaned up. Daemons started here
# close fd 9, or they would hold the lock for good.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/wallpaper.lock"
flock -w 20 9 || true
# `wallpaper span on`: "OUTPUT<TAB>CROP" for each screen. Empty while it's off
# (the default) or with one screen — then every screen gets the whole image.
mapfile -t span < <(wallpaper-span "$img" 2>/dev/null || true)

if command -v awww >/dev/null 2>&1; then WP_CLI=awww
elif command -v swww >/dev/null 2>&1; then WP_CLI=swww
else WP_CLI=""
fi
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
    # Run from a terminal (the menu's "Add wallpaper", `wallpaper add` / `rm`),
    # swaybg must outlive it: the hangup when the terminal closes killed it, so
    # the new image showed for a moment and then the screen went grey. setsid
    # alone isn't enough, since `setsid -f` returns before the child has left
    # the terminal's process group and a script that exits at once still beats
    # it. So it starts with SIGHUP ignored (inherited through fork and exec,
    # no gap) in a session of its own, with no terminal on any fd.
    trap '' HUP
    setsid -f swaybg "${args[@]}" </dev/null >/dev/null 2>&1 9>&- || \
        { swaybg "${args[@]}" </dev/null >/dev/null 2>&1 9>&- & disown; }
    trap - HUP
else
    exit 0
fi
exec 9>&-
[[ -z "$redraw" ]] || exit 0
# Remember it (rice-theme's pywal theme reads it), and re-theme from it when
# the wallpaper theme is active — `wal-sync` does nothing under a named theme.
printf '%s\n' "$img" > "$HOME/.cache/wallpaper-current"
command -v rice-theme >/dev/null 2>&1 && rice-theme wal-sync "$img" >/dev/null 2>&1 || true
# Pre-blurred copy for hyprlock's lock background (kept in sync with wallpaper).
if command -v magick >/dev/null 2>&1; then
    magick "$img" -resize 2560x1440^ -gravity center -extent 2560x1440 \
        -blur 0x16 -modulate 72 "$HOME/.cache/lockscreen-bg.jpg" || true
fi
