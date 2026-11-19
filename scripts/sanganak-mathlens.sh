#!/usr/bin/env bash
# sanganak-mathlens — turn mathlens (the Super+Shift+S homework solver) on or off.
#
# It's optional because its models take about 25 GiB and only run well with
# about 12 GB of VRAM. Finish setup asks; the sanganak menu opens this.
#
#   sanganak-mathlens                show the state and choose
#   sanganak-mathlens status
#   sanganak-mathlens enable [--yes]   packages, code links, models, service, binds
#   sanganak-mathlens disable [--yes]  stops it and deletes the models
#   sanganak-mathlens ask [--timeout]  only the question: prints enable, disable or keep
#
# Off means off: no service, no binds, no models. ~/.config/mathlens stays, so
# turning it back on keeps your settings. The packages stay too (about 0.4 GiB);
# disable prints the command that removes them.
set -uo pipefail

REPO="${SANGANAK_DIR:-$HOME/arch-setup}"
CODE="$REPO/mathlens"
CLI="$CODE/bin/mathlens"
FETCH="$CODE/tools/fetch-models.sh"
SHARE_LINK="$HOME/.local/share/mathlens"
BIN_LINK="$HOME/.local/bin/mathlens"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
NIRI_SRC="$REPO/dotfiles/niri/mathlens.kdl"
NIRI_LINK="$CONFIG/niri/mathlens.kdl"     # config.base.kdl includes it if it exists
UNIT="$HOME/.config/systemd/user/llama-swap.service"

MODELS_GIB=25
VRAM_WANTED_MIB=12000
YES=0

[[ -r "$HOME/.config/rice/colors.sh" ]] && source "$HOME/.config/rice/colors.sh"
say() { printf '\033[%sm::\033[0m %s\n' "${RICE_ACCENT_SGR:-1}" "$*"; }
die() { printf 'sanganak-mathlens: %s\n' "$*" >&2; exit 1; }
confirm() { (( YES )) || gum confirm "$1"; }

[[ -f "$REPO/modules/lib.sh" ]] || die "can't find the sanganak repo at $REPO (set SANGANAK_DIR)"
[[ -x "$CLI" ]] || die "can't find mathlens at $CODE"
source "$REPO/modules/lib.sh"

is_on() { [[ -e "$NIRI_LINK" ]]; }
models_dir() { "$CLI" backend models-dir; }

# Bytes of model files actually on disk.
models_bytes() {
    local f total=0 dir
    dir="$(models_dir)"
    while IFS= read -r f; do
        [[ -f "$f" ]] && total=$(( total + $(stat -c %s "$f") ))
    done < <("$FETCH" --list "$dir")
    echo "$total"
}
models_size() { awk -v b="$(models_bytes)" 'BEGIN { printf "%.1f GiB", b / 1073741824 }'; }

# Why this machine might be a poor fit, or nothing.
hardware_note() {
    local vram=0 f t ram
    for f in /sys/class/drm/card*/device/mem_info_vram_total; do
        [[ -r "$f" ]] || continue
        t=$(( $(<"$f") / 1048576 ))
        (( t > vram )) && vram=$t
    done
    if (( vram == 0 )) && command -v nvidia-smi >/dev/null; then
        vram="$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | sort -rn | head -1)"
        vram="${vram:-0}"
    fi
    ram=$(( $(awk '/^MemTotal:/ { print $2 }' /proc/meminfo) / 1048576 ))
    if (( vram == 0 )); then
        echo "No GPU memory found on this PC, so the models would run on the CPU and be very slow."
    elif (( vram < VRAM_WANTED_MIB )); then
        echo "This GPU has $vram MiB of VRAM and the models want about $VRAM_WANTED_MIB, so the rest runs from RAM, more slowly."
    fi
    (( ram < 16 )) && echo "This PC has $ram GiB of RAM, so the models may not load at all."
    return 0
}

# Replaces an old link; anything real at the destination is moved aside, not deleted.
link_to() {
    local src="$1" dst="$2" bak
    mkdir -p "$(dirname "$dst")"
    if [[ -L "$dst" ]]; then
        rm -f "$dst"
    elif [[ -e "$dst" ]]; then
        bak="$dst.bak.$(date +%s)"
        say "Moving the existing $dst to $bak"
        mv "$dst" "$bak" || return 1
    fi
    ln -s "$src" "$dst"
}

reload_niri() { command -v niri >/dev/null && niri msg action load-config-file >/dev/null 2>&1; return 0; }

not_installed() {
    local p
    for p in "$@"; do pacman -Q "$p" >/dev/null 2>&1 || printf '%s\n' "$p"; done
}

install_packages() {
    local listed repo aur
    mapfile -t listed < <(read_list "$REPO/packages/mathlens.txt")
    mapfile -t repo < <(not_installed "${listed[@]}")
    mapfile -t listed < <(read_list "$REPO/packages/mathlens-aur.txt")
    mapfile -t aur < <(not_installed "${listed[@]}")
    if (( ${#repo[@]} )); then
        say "Installing ${repo[*]}"
        sudo pacman -S --needed --noconfirm "${repo[@]}" || return 1
    fi
    if (( ${#aur[@]} )); then
        command -v yay >/dev/null || { echo "yay is missing, so ${aur[*]} can't be built."; return 1; }
        say "Building ${aur[*]}"
        yay -S --needed --noconfirm --sudoloop "${aur[@]}" || return 1
    fi
}

# These aren't in mathlens' lists because other listed packages already pull them in.
check_tools() {
    local gone=() c m
    for c in grim slurp bwrap prlimit wl-copy; do
        command -v "$c" >/dev/null || gone+=("$c")
    done
    for m in PIL numpy sympy gi; do
        python3 -c "import $m" 2>/dev/null || gone+=("python: $m")
    done
    (( ${#gone[@]} == 0 )) && return 0
    printf 'mathlens also needs these, which are missing: %s\n' "${gone[*]}"
    return 1
}

enable() {
    local have_gib need_gib free_gib
    hardware_note
    confirm "Download about $MODELS_GIB GiB of models and turn mathlens on?" || return 0

    have_gib=$(( $(models_bytes) / 1073741824 ))
    need_gib=$(( MODELS_GIB + 2 - have_gib ))
    free_gib="$(df -BG --output=avail "$HOME" | tail -1 | tr -dc '0-9')"
    (( free_gib >= need_gib )) || die "needs $need_gib GiB free, and only $free_gib GiB is. Nothing was changed."

    install_packages || die "couldn't install mathlens' packages"
    check_tools || die "not turning on until those are installed"
    link_to "$CODE" "$SHARE_LINK" || die "couldn't link $SHARE_LINK"
    link_to "$SHARE_LINK/bin/mathlens" "$BIN_LINK" || die "couldn't link $BIN_LINK"

    say "Getting the models (a re-run resumes)"
    "$FETCH" "$(models_dir)" || die "the model download didn't finish. Run this again to resume."
    "$CLI" backend install || die "couldn't start the model server"

    # Last, so "on" always means everything above worked.
    link_to "$NIRI_SRC" "$NIRI_LINK" || die "couldn't link $NIRI_LINK"
    if command -v niri >/dev/null && ! niri validate >/dev/null 2>&1; then
        rm -f "$NIRI_LINK"
        die "niri rejected the mathlens binds, so they were left out"
    fi
    reload_niri
    say "mathlens is on. Press Super+Shift+S and drag a box around a problem."
}

disable() {
    local dir size listed
    dir="$(models_dir)"
    size="$(models_size)"
    confirm "Turn mathlens off and delete its models ($size)?" || return 0

    pkill -f '[b]in/mathlens --serve' 2>/dev/null
    systemctl --user disable --now llama-swap.service 2>/dev/null
    rm -f "$UNIT"
    systemctl --user daemon-reload 2>/dev/null
    rm -f "$NIRI_LINK"
    reload_niri
    rm -f "$BIN_LINK"
    if [[ -L "$SHARE_LINK" ]]; then
        rm -f "$SHARE_LINK"
    elif [[ -e "$SHARE_LINK" ]]; then
        say "Leaving $SHARE_LINK alone: it's a real folder, not the usual link to the repo."
    fi
    "$FETCH" --remove "$dir" || die "couldn't delete the models in $dir"
    rm -f "$CONFIG/mathlens/llama-swap.yaml"
    rm -rf "${XDG_CACHE_HOME:-$HOME/.cache}/mathlens"    # the screenshots it kept

    mapfile -t listed < <(read_list "$REPO/packages/mathlens.txt"; read_list "$REPO/packages/mathlens-aur.txt")
    say "mathlens is off, and $size is free again. Your settings are still in $CONFIG/mathlens."
    printf 'Its packages stay. To remove them too: sudo pacman -Rns %s\n' "${listed[*]}"
}

status() {
    local service
    service="$(systemctl --user is-active llama-swap.service 2>/dev/null)"
    if is_on; then echo "mathlens is on"; else echo "mathlens is off"; fi
    echo "  models  $(models_size) in $(models_dir)"
    echo "  server  ${service:-inactive}"
}

# Prints the decision on stdout; gum draws on the terminal.
ask() {
    local wait=() choice header
    [[ "${1:-}" == "--timeout" ]] && wait=(--timeout 120s)    # nobody there: change nothing
    if is_on; then
        header="mathlens is on and using $(models_size). Turning it off deletes the models."
        choice="$(gum choose "${wait[@]}" --header "$header" "Keep it on" "Turn it off")" || choice=""
        [[ "$choice" == "Turn it off" ]] && echo disable || echo keep
    else
        header="mathlens: Super+Shift+S, drag a box around a math or physics problem, get a worked solution."
        header+=$'\n'"It's optional: the models run on this PC and take about $MODELS_GIB GiB, plus about 0.4 GiB of packages."
        local note; note="$(hardware_note)"
        [[ -n "$note" ]] && header+=$'\n'"$note"
        choice="$(gum choose "${wait[@]}" --header "$header" "Leave it off" "Turn it on")" || choice=""
        [[ "$choice" == "Turn it on" ]] && echo enable || echo keep
    fi
}

action="${1:-}"
[[ $# -gt 0 ]] && shift
for arg in "$@"; do [[ "$arg" == "--yes" ]] && YES=1; done

case "$action" in
    "")
        status; echo
        YES=1     # choosing in the menu below is the confirmation
        case "$(ask)" in
            enable)  enable ;;
            disable) disable ;;
        esac
        echo
        read -rsn1 -p 'Press any key to close.'
        echo
        ;;
    status)  status ;;
    enable)  enable ;;
    disable) disable ;;
    ask)     ask "$@" ;;
    *)       sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
