#!/usr/bin/env bash
# The on/off tool (scripts/sanganak-mathlens.sh), start to finish, in a throwaway
# home. sudo, pacman, yay, systemctl, niri, pkill, curl, gum and llama-swap are
# all stubs that only write to a log, so this installs, downloads and stops nothing.
set -uo pipefail

REPO="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/mathlens-toggle-XXXXXX")"
trap 'rm -rf "$T"' EXIT
H="$T/home"; mkdir -p "$H" "$T/bin"
LOG="$T/log"; : > "$LOG"
: > "$T/installed"; echo 500 > "$T/free_gib"; echo "Leave it off" > "$T/answer"
fails=0

check() {  # name, then a command that must succeed
    local name="$1"; shift
    if "$@" >/dev/null 2>&1; then echo "PASS  $name"; else echo "FAIL  $name"; fails=$((fails + 1)); fi
}
nope() { ! "$@"; }
logged() { command grep -q -- "$1" "$LOG"; }
clearlog() { : > "$LOG"; }

stub() { printf '#!/bin/bash\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
stub sudo        "echo \"sudo \$*\" >> $LOG"
stub yay         "echo \"yay \$*\" >> $LOG"
stub pacman      "echo \"pacman \$*\" >> $LOG; [ \"\$1\" = -Q ] && exec grep -qx -- \"\$2\" $T/installed; exit 0"
stub systemctl   "echo \"systemctl \$*\" >> $LOG; [ \"\$2\" = is-active ] && echo inactive; exit 0"
stub niri        "echo \"niri \$*\" >> $LOG; [ \"\$1\" = validate ] && [ -e $T/niri_rejects ] && exit 1; exit 0"
stub pkill       "echo \"pkill \$*\" >> $LOG; exit 1"
stub curl        "echo \"curl \$*\" >> $LOG; exit 7"
stub gum         "echo \"gum \$*\" >> $LOG; [ -e $T/gum_times_out ] && exit 124; cat $T/answer"
stub df          "echo ' Avail'; echo \" \$(cat $T/free_gib)G\""
stub notify-send "exit 0"
stub llama-swap  "exit 0"

tool() { env -i HOME="$H" PATH="$T/bin:/usr/bin" SANGANAK_DIR="$REPO" LANG=C.UTF-8 PYTHONDONTWRITEBYTECODE=1 \
             bash "$REPO/scripts/sanganak-mathlens.sh" "$@"; }
fetch() { env -i HOME="$H" PATH="$T/bin:/usr/bin" "$REPO/mathlens/tools/fetch-models.sh" "$@"; }
is_link_to() { [ -L "$1" ] && [ "$(readlink -f "$1")" = "$(readlink -f "$2")" ]; }

MODELS="$H/.local/share/models"
seed_models() { fetch --list | while read -r f; do mkdir -p "$(dirname "$f")"; truncate -s 1M "$f"; done; }
NIRI_LINK="$H/.config/niri/mathlens.kdl"
BIN_LINK="$H/.local/bin/mathlens"
SHARE_LINK="$H/.local/share/mathlens"
UNIT="$H/.config/systemd/user/llama-swap.service"

# --- off, to begin with --------------------------------------------------------
check "starts off" bash -c "[[ \$($(declare -f tool); T=$T H=$H REPO=$REPO; tool status | head -1) == 'mathlens is off' ]]"
check "listing the models creates nothing" nope test -e "$MODELS/$(fetch --list | head -1 | xargs dirname | xargs basename)"

answer() { printf '%s\n' "$1" > "$T/answer"; }
answer "Leave it off";  check "ask: leaving it off changes nothing" test "$(tool ask)" = keep
answer "Turn it on";    check "ask: turning it on says enable" test "$(tool ask)" = enable
logged "25 GiB";        check "ask: the question states the download size" logged "25 GiB"
touch "$T/gum_times_out"
check "ask: nobody answers, so nothing changes" test "$(tool ask --timeout)" = keep
check "ask --timeout gives gum a timeout" logged "--timeout 120s"
rm "$T/gum_times_out"

# --- refusing to start ---------------------------------------------------------
clearlog; echo 5 > "$T/free_gib"
check "too little disk: refuses" nope tool enable --yes
check "too little disk: touched nothing" nope logged "sudo"
check "too little disk: still off" nope test -e "$NIRI_LINK"
echo 500 > "$T/free_gib"

clearlog
check "a failed download: reports failure" nope tool enable --yes
check "a failed download: stays off" nope test -e "$NIRI_LINK"
check "a failed download: tried the network" logged "curl"

# --- on ----------------------------------------------------------------------
clearlog; seed_models
check "enable succeeds" tool enable --yes
check "installs the mathlens packages with pacman" logged "sudo pacman -S --needed --noconfirm llama-cpp ggml-vulkan python-sympy webkitgtk-6.0"
check "builds llama-swap with yay" logged "yay -S --needed --noconfirm --sudoloop llama-swap-bin"
check "downloads nothing it already has" nope logged "curl"
check "links the code to the repo" is_link_to "$SHARE_LINK" "$REPO/mathlens"
check "links the command" is_link_to "$BIN_LINK" "$REPO/mathlens/bin/mathlens"
check "links the binds" is_link_to "$NIRI_LINK" "$REPO/dotfiles/niri/mathlens.kdl"
check "tells niri to reload" logged "niri msg action load-config-file"
check "installs the service" test -f "$UNIT"
check "starts the service" logged "systemctl --user enable --now llama-swap.service"
check "serves the two local models" command grep -q '"accurate":' "$H/.config/mathlens/llama-swap.yaml"
check "says it's on" bash -c "$(declare -f tool); T=$T H=$H REPO=$REPO; tool status | head -1 | grep -q 'is on'"

llist() { env -i HOME="$H" PATH="/usr/bin" NIRI_CONFIG="$H/.config/niri/config.kdl" python3 "$REPO/scripts/sanganak-keybindings.py" --print; }
mkdir -p "$H/.config/niri"
cat > "$H/.config/niri/config.kdl" <<'KDL'
// include "commented-out.kdl"
binds {
    Mod+Return hotkey-overlay-title="Terminal" { spawn "alacritty"; }
}
include optional=true "mathlens.kdl"
include optional=true "not-there.kdl"
KDL
check "Super+K lists the binds in the main block" bash -c "$(declare -f llist); H=$H REPO=$REPO; llist | grep -q Terminal"
check "Super+K lists mathlens' binds while it's on" bash -c "$(declare -f llist); H=$H REPO=$REPO; llist | grep -q 'mathlens: solve'"
check "the real niri config accepts mathlens.kdl" /usr/bin/niri validate -c "$REPO/dotfiles/niri/mathlens.kdl"

clearlog; printf '%s\n' llama-cpp ggml-vulkan python-sympy webkitgtk-6.0 llama-swap-bin > "$T/installed"
check "enabling again is fine" tool enable --yes
check "with the packages there it never asks for sudo" nope logged "sudo"
check "and builds nothing" nope logged "yay"

answer "Keep it on";  check "ask while on: keep" test "$(tool ask)" = keep
answer "Turn it off"; check "ask while on: turn off" test "$(tool ask)" = disable
check "ask while on warns that models get deleted" logged "deletes the models"

clearlog; touch "$T/niri_rejects"; rm -f "$NIRI_LINK"
check "niri rejecting the binds: reports failure" nope tool enable --yes
check "niri rejecting the binds: leaves them out" nope test -e "$NIRI_LINK"
rm "$T/niri_rejects"; tool enable --yes >/dev/null 2>&1

# --- off ---------------------------------------------------------------------
echo mine > "$MODELS/my-own-model.gguf"
echo "# my settings" >> "$H/.config/mathlens/config.toml"
mkdir -p "$H/.cache/mathlens/captures"; echo x > "$H/.cache/mathlens/captures/a.png"
clearlog
out="$(tool disable --yes)"
check "stops the popup, with a pattern that can't match itself" logged "pkill -f \[b\]in/mathlens --serve"
check "stops and disables the service" logged "systemctl --user disable --now llama-swap.service"
check "removes the service file" nope test -e "$UNIT"
check "removes the binds" nope test -e "$NIRI_LINK"
check "tells niri to reload" logged "niri msg action load-config-file"
check "Super+K no longer lists mathlens" nope bash -c "$(declare -f llist); H=$H REPO=$REPO; llist | grep -q mathlens"
check "the repo's own binds file is still there" test -f "$REPO/dotfiles/niri/mathlens.kdl"
check "removes the command" nope test -e "$BIN_LINK"
check "removes the code link" nope test -L "$SHARE_LINK"
check "the repo's code is still there" test -x "$REPO/mathlens/bin/mathlens"
remaining=0; while read -r f; do [ -e "$f" ] && remaining=$((remaining + 1)); done < <(fetch --list)
check "deletes every model file" test "$remaining" = 0
check "leaves other files in the models folder" test -f "$MODELS/my-own-model.gguf"
check "keeps your settings" command grep -q "my settings" "$H/.config/mathlens/config.toml"
check "deletes the saved screenshots" nope test -e "$H/.cache/mathlens"
check "deletes the generated server config" nope test -e "$H/.config/mathlens/llama-swap.yaml"
check "doesn't run sudo" nope logged "sudo"
check "prints how to remove the packages" grep -q "sudo pacman -Rns llama-cpp" <<<"$out"
check "disabling twice is fine" tool disable --yes

rm -f "$MODELS/my-own-model.gguf"
check "an empty models folder is removed" bash -c "$(declare -f tool); T=$T H=$H REPO=$REPO; tool disable --yes; ! test -e $MODELS"

# --- a real folder where the link should be ------------------------------------
mkdir -p "$SHARE_LINK"; echo keep > "$SHARE_LINK/notes"
check "disable leaves a real folder alone" tool disable --yes
check "its contents survive" test -f "$SHARE_LINK/notes"
seed_models
check "enable moves a real folder aside" tool enable --yes
check "the code link took its place" is_link_to "$SHARE_LINK" "$REPO/mathlens"
check "the old contents are in the backup" bash -c "cat $SHARE_LINK.bak.*/notes | grep -q keep"

# --- the real Finish setup script, with the same stubs ----------------------------
stub curl "case \"\$*\" in *archlinux.org*) exit 0 ;; esac; echo \"curl \$*\" >> $LOG; exit 7"
stub reflector "exit 0"
DONE="$H/.local/state/sanganak/setup-done"
finish() {
    env -i HOME="$H" PATH="$T/bin:/usr/bin" SANGANAK_DIR="$REPO" SANGANAK_SETUP_LOGGED=1 TERM=dumb LANG=C.UTF-8 \
        PYTHONDONTWRITEBYTECODE=1 bash "$REPO/scripts/sanganak-finish-setup.sh" "$@" </dev/null >"$T/setup.out" 2>&1
}
line_of() { command grep -n -m1 -- "$1" "$LOG" | cut -d: -f1; }
before() { local a b; a="$(line_of "$1")"; b="$(line_of "$2")"; [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; }

tool disable --yes >/dev/null 2>&1; rm -rf "$SHARE_LINK".bak.*; rm -f "$DONE"; : > "$T/installed"

clearlog; answer "Leave it off"; finish
check "Finish setup: asks about mathlens" logged "gum choose --timeout 120s"
check "Finish setup: left off, it finishes" test -e "$DONE"
check "Finish setup: left off, none of mathlens' packages are installed" nope logged "llama-cpp"
check "Finish setup: left off, llama-swap isn't built" nope logged "llama-swap-bin"
check "Finish setup: left off, no binds" nope test -e "$NIRI_LINK"
check "Finish setup: the normal apps still install" logged "sudo pacman -S --needed --noconfirm"

rm -f "$DONE"; clearlog; touch "$T/gum_times_out"; finish; rm "$T/gum_times_out"
check "Finish setup: nobody answers, so it carries on and stays off" bash -c "test -e $DONE && ! test -e $NIRI_LINK"

rm -f "$DONE"; clearlog; answer "Turn it on"; finish
check "Finish setup: a failed download is reported" command grep -q "mathlens didn't finish turning on" "$T/setup.out"
check "Finish setup: a failed download means it opens again" nope test -e "$DONE"
check "Finish setup: a failed download stays off" nope test -e "$NIRI_LINK"

rm -f "$DONE"; clearlog; seed_models; answer "Turn it on"; finish
check "Finish setup: turned on, it finishes" test -e "$DONE"
check "Finish setup: asks before the long part, so it can run unattended" before "gum choose" "sudo pacman -Syu"
check "Finish setup: the models come after the rest of the install" before "yay -S --needed --noconfirm --sudoloop spotify" "llama-swap-bin"
check "Finish setup: turned on, the service starts" logged "systemctl --user enable --now llama-swap.service"
check "Finish setup: turned on, the binds are in" is_link_to "$NIRI_LINK" "$REPO/dotfiles/niri/mathlens.kdl"

clearlog; answer "Keep it on"; finish --force
check "Finish setup re-run: keeping it on changes nothing" bash -c "test -e $NIRI_LINK && test -e $DONE && test -n \"\$(env -i HOME=$H PATH=$T/bin:/usr/bin $REPO/mathlens/tools/fetch-models.sh --list | head -1 | xargs ls 2>/dev/null)\""

clearlog; answer "Turn it off"; finish --force
check "Finish setup re-run: turned off, it finishes" test -e "$DONE"
check "Finish setup re-run: turned off, the binds are gone" nope test -e "$NIRI_LINK"
remaining=0; while read -r f; do [ -e "$f" ] && remaining=$((remaining + 1)); done < <(fetch --list)
check "Finish setup re-run: turned off, the models are gone" test "$remaining" = 0

# --- which GPU the model server picks -------------------------------------------
picks() {  # the device list, one line per argument; prints the --device chosen
    printf '#!/bin/bash\nif [ "$1" = --list-devices ]; then cat %s/devices; exit 0; fi\necho "$@"\n' "$T" > "$T/bin/llama-server"
    chmod +x "$T/bin/llama-server"
    printf '%s\n' "${@:2}" > "$T/devices"
    env -i HOME="$H" PATH="$T/bin:/usr/bin" "$REPO/mathlens/tools/start-model.sh" 1234 "$1" 12000 1024 | sed -n 's/.*--device \([^ ]*\).*/\1/p'
}
DGPU="  Vulkan0: AMD Radeon RX 7800 XT (RADV NAVI32) (16368 MiB, 13873 MiB free)"
IGPU="  Vulkan1: AMD Ryzen 7 7800X3D 8-Core Processor (RADV RAPHAEL_MENDOCINO) (16122 MiB, 16085 MiB free)"
check "auto: this PC's card, not the integrated GPU" test "$(picks auto "Available devices:" "$DGPU" "$IGPU")" = Vulkan0
check "auto: the numbering can change" test "$(picks auto "Available devices:" "  Vulkan0: AMD Ryzen 7 7800X3D 8-Core Processor (RADV) (16122 MiB, 1 MiB free)" "  Vulkan1: AMD Radeon RX 7800 XT (RADV NAVI32) (16368 MiB, 1 MiB free)")" = Vulkan1
check "auto: an integrated GPU can report more than the real card" test "$(picks auto "Available devices:" "  Vulkan0: AMD Radeon Graphics (RADV) (32000 MiB, 1 MiB free)" "  Vulkan1: NVIDIA GeForce RTX 3060 (12288 MiB, 1 MiB free)")" = Vulkan1
check "auto: an integrated GPU is still used if it's all there is" test "$(picks auto "Available devices:" "  Vulkan0: Intel(R) UHD Graphics (RADV) (8000 MiB, 1 MiB free)")" = Vulkan0
check "a name in the config still wins" test "$(picks "Ryzen" "Available devices:" "$DGPU" "$IGPU")" = Vulkan1

echo "failures: $fails"
exit $(( fails > 0 ))
