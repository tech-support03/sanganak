#!/usr/bin/env bash
# zen-live-hook — put the rice's live-theme AutoConfig into every Zen install,
# so open Zen windows take a new palette without a restart (zen-theme, §13).
#
#     sudo zen-live-hook
#
# Copies sanganak-live.cfg and sanganak-chrome.css (Zen's corners, which the
# .cfg loads) next to the zen binary and sanganak-live-prefs.js into its
# defaults/pref/, from /usr/local/share/sanganak/zen (staged there by
# 08-link-dotfiles.sh from dotfiles/zen/). The pacman hook
# /etc/pacman.d/hooks/sanganak-zen-live.hook runs it after every Zen install or
# upgrade; the files aren't Zen's, so an upgrade leaves them anyway, and this
# keeps them current. Takes effect at Zen's next start.
set -Eeuo pipefail

[[ $EUID -eq 0 ]] || { echo "run with sudo: sudo $0" >&2; exit 1; }
SRC=/usr/local/share/sanganak/zen
[[ -f "$SRC/sanganak-live.cfg" && -f "$SRC/sanganak-live-prefs.js" && -f "$SRC/sanganak-chrome.css" ]] \
    || { echo "zen-live-hook: nothing (or not everything) staged in $SRC" >&2; exit 1; }

found=0
for dir in /opt/zen* /usr/lib/zen*; do
    [[ -f "$dir/omni.ja" && -x "$dir/zen-bin" ]] || continue
    install -Dm644 "$SRC/sanganak-live.cfg" "$dir/sanganak-live.cfg"
    install -Dm644 "$SRC/sanganak-chrome.css" "$dir/sanganak-chrome.css"
    install -Dm644 "$SRC/sanganak-live-prefs.js" "$dir/defaults/pref/sanganak-live-prefs.js"
    echo "zen-live-hook: $dir"
    found=1
done
(( found )) || echo "zen-live-hook: no Zen install found (the pacman hook adds it when Zen is installed)"
