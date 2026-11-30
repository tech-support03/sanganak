#!/usr/bin/env bash
# 06-bootloader-limine.sh — bare-metal Secure Boot path: Limine + sbctl.
# Hashes kernel assets with BLAKE2B and signs everything on every pacman/mkinitcpio update.
# Runs in two contexts:
#   - directly on an installed system (sudo elevates)
#   - inside arch-chroot during bare-metal install (IS_CHROOT=1, root)
#
# Boot-chain integrity (firmware → ... → kernel):
#   1. UEFI Secure Boot verifies the Limine EFI binary  (sbctl signature).
#   2. Limine verifies limine.conf                       (BLAKE2B checksum baked
#                                                          into the EFI binary via
#                                                          `limine enroll-config`).
#   3. limine.conf verifies each kernel/initramfs        (per-file BLAKE2B `#hash`
#                                                          appended to its path).
# Both checks (2 and 3) are enforced when UEFI Secure Boot is active — Limine
# forces hash_mismatch_panic=yes in that state. Links 2+3 are coupled: limine.conf
# and the binary's enrolled checksum MUST be updated together or Limine panics with
# "CHECKSUM MISMATCH FOR CONFIG FILE" and halts. The resign helper below therefore
# stages everything on temp files and only swaps the live copies in after every
# fallible step has succeeded, and a separate UNENROLLED *rescue* binary (no config
# checksum baked in) lets you recover a config-checksum mismatch from the firmware
# boot menu without a USB.
#
# Link 3 is the fragile one: ANYTHING that rebuilds the initramfs (a kernel, but
# also a DKMS module, firmware, microcode, a manual `mkinitcpio -P`) changes its
# BLAKE2B, and Limine then refuses to boot it — the rescue binary too, since it
# still checks per-file hashes. It halted the boot twice: 2026-10-31 (a kmod-only
# -Syu; the post hook below was the fix) and 2026-11-20 (a DKMS module, VMware:
# that post hook had died on PATH every run, and the package-name pacman hook
# didn't fire). Four layers now re-pin the hashes, each verified afterwards
# (limine-verify), and any failure raises a critical desktop notification:
#   a. mkinitcpio post hook      — right after every image build, pacman or not
#   b. pacman hook (every transaction, last of all hooks) — --if-stale
#   c. limine-guard.service      — at every boot, and before every shutdown/reboot
#   d. limine-resign's own final limine-verify
set -Eeuo pipefail

if [[ $EUID -eq 0 ]]; then
    sudo() { "$@"; }
fi
command -v log  >/dev/null 2>&1 || log()  { printf '\033[1;34m>>>\033[0m %s\n' "$*"; }
command -v ok   >/dev/null 2>&1 || ok()   { printf '\033[1;32m  ok\033[0m %s\n' "$*"; }
command -v warn >/dev/null 2>&1 || warn() { printf '\033[1;33m  !!\033[0m %s\n' "$*"; }

if [[ ! -d /sys/firmware/efi ]]; then
    warn "Secure Boot requires UEFI; firmware is not EFI. Aborting."
    exit 1
fi

# Guard: this sbctl path enrolls our keys into the firmware's db, which requires
# Setup Mode and rewrites PCR 7 — fine for a machine we own, catastrophic for a
# portable stick (triggers BitLocker on every Windows host). USB targets MUST use
# the shim+MOK module instead. See CLAUDE.md §11.
if [[ "${TARGET_TYPE:-ssd}" == "usb" ]]; then
    warn "Refusing sbctl/enroll-keys on a USB target — use modules/10-bootloader-shim-mok.sh"
    warn "(shim+MOK). That avoids touching firmware keys and BitLocker (CLAUDE.md §11)."
    exit 1
fi

log "Installing Limine + sbctl + helpers"
# limine + efibootmgr + sbctl are in extra. BLAKE2B hashing uses b2sum from
# coreutils (always present) — Limine wants BLAKE2B, not BLAKE3.
sudo pacman -S --needed --noconfirm efibootmgr sbctl
# Force-reinstall limine on every run so /usr/share/limine/BOOTX64.EFI is the
# pristine package copy. The resign helper always rebuilds the ESP binaries from
# this pristine source (cp → enroll → sign), so a prior in-place sbctl signature
# or stacked enroll-config edit can never corrupt the next build.
sudo pacman -S --noconfirm limine

ESP="${ESP:-/boot}"
if ! mountpoint -q "$ESP"; then
    for cand in /boot/efi /efi; do
        mountpoint -q "$cand" && { ESP="$cand"; break; }
    done
fi
log "ESP: $ESP"

sudo mkdir -p "$ESP/EFI/BOOT" "$ESP/EFI/limine" "$ESP/EFI/limine-rescue"
sudo cp -v /usr/share/limine/limine.sys "$ESP/EFI/limine/" 2>/dev/null || true

# ---- on-target helper scripts ---------------------------------------------
# Installed first because the initial setup below runs limine-resign itself, so
# install-time and update-time use the exact same code path.

# limine-emit-theme — print the general-section theme keys (branding + colours)
# from /etc/limine-theme.conf. Called by limine-regen-conf below. Colours are
# data in /etc/limine-theme.conf (NOT baked into the generator) so the look can
# be re-themed from the rice palette (scripts/theme-limine.sh) without editing
# this script, and an absent/empty file falls back to plain "Arch Linux"
# branding — i.e. exactly the previous behaviour, so it can never break boot.
# These keys live INSIDE limine.conf, so they're covered by the enrolled BLAKE2B
# config checksum and ride through limine-resign like every other entry.
# NOTE: keep this byte-identical to the copy installed by scripts/theme-limine.sh.
sudo install -Dm755 /dev/stdin /usr/local/bin/limine-emit-theme <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
# All colours are bare RRGGBB hex (NO leading '#'). Empty => Limine default.
LIMINE_BRANDING="Arch Linux"
LIMINE_BRANDING_COLOUR=""
LIMINE_HELP_COLOUR=""
LIMINE_HELP_COLOUR_BRIGHT=""
LIMINE_BACKDROP=""
LIMINE_TERM_BG=""
LIMINE_TERM_BG_BRIGHT=""
LIMINE_TERM_FG=""
LIMINE_TERM_FG_BRIGHT=""
LIMINE_PALETTE=""
LIMINE_PALETTE_BRIGHT=""
LIMINE_TERM_MARGIN=""
LIMINE_TERM_MARGIN_GRADIENT=""
[[ -f /etc/limine-theme.conf ]] && . /etc/limine-theme.conf
emit() { [[ -n "$2" ]] && echo "$1: $2"; return 0; }
echo "interface_branding: $LIMINE_BRANDING"
emit interface_branding_colour   "$LIMINE_BRANDING_COLOUR"
emit interface_help_colour        "$LIMINE_HELP_COLOUR"
emit interface_help_colour_bright "$LIMINE_HELP_COLOUR_BRIGHT"
emit backdrop                     "$LIMINE_BACKDROP"
emit term_background              "$LIMINE_TERM_BG"
emit term_background_bright       "$LIMINE_TERM_BG_BRIGHT"
emit term_foreground              "$LIMINE_TERM_FG"
emit term_foreground_bright       "$LIMINE_TERM_FG_BRIGHT"
emit term_palette                 "$LIMINE_PALETTE"
emit term_palette_bright          "$LIMINE_PALETTE_BRIGHT"
emit term_margin                  "$LIMINE_TERM_MARGIN"
emit term_margin_gradient         "$LIMINE_TERM_MARGIN_GRADIENT"
EOF

# Default theme data — indigo rice palette, Omarchy-style flat menu with a soft
# accent margin-gradient frame. Installed only if absent so a re-run never
# clobbers a palette the user has since synced from rice-theme. Bare RRGGBB hex.
if [[ ! -f /etc/limine-theme.conf ]]; then
    sudo install -Dm644 /dev/stdin /etc/limine-theme.conf <<'EOF'
# /etc/limine-theme.conf — colours + branding for the Limine boot menu.
# Sourced by /usr/local/bin/limine-emit-theme. Re-theme from your rice palette
# with: sudo scripts/theme-limine.sh   (then it re-signs via limine-resign).
# All colours are bare RRGGBB hex (NO leading '#'). Empty => Limine default.
LIMINE_BRANDING="Arch Linux"
LIMINE_BRANDING_COLOUR="7d8cff"
LIMINE_HELP_COLOUR="8e8e96"
LIMINE_HELP_COLOUR_BRIGHT="c9c9d0"
LIMINE_BACKDROP="14141b"
LIMINE_TERM_BG="14141b"
LIMINE_TERM_BG_BRIGHT="222230"
LIMINE_TERM_FG="c9c9d0"
LIMINE_TERM_FG_BRIGHT="f4f4f6"
LIMINE_PALETTE="2a2a35;f43f5e;2dd4bf;e0af68;60a5fa;5b6ee0;22d3ee;c9c9d0"
LIMINE_PALETTE_BRIGHT="3a3a48;ff6b81;3ee6cf;f0c07a;7db4ff;7d8cff;5fe0f5;f4f4f6"
LIMINE_TERM_MARGIN="48"
LIMINE_TERM_MARGIN_GRADIENT="4"
EOF
fi

# limine-regen-conf <ESP> [outfile] — write a limine.conf with BLAKE2B path
# hashes. Defaults to the live config; the resign helper passes a temp outfile.
sudo install -Dm755 /dev/stdin /usr/local/bin/limine-regen-conf <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
# Callers' PATHs can't be trusted (mkinitcpio post hooks get /usr/bin:/bin only),
# and limine-emit-theme lives in /usr/local/bin.
export PATH=/usr/local/sbin:/usr/local/bin:/usr/bin
ESP="${1:-/boot}"
OUT="${2:-$ESP/limine.conf}"
ROOT_UUID="$(findmnt -no UUID /)"
TMP="$(mktemp)"
{
    echo "timeout: 5"
    echo "default_entry: 1"
    limine-emit-theme        # branding + colours from /etc/limine-theme.conf
    echo ""
    for vmlinuz in "$ESP"/vmlinuz-*; do
        [[ -f "$vmlinuz" ]] || continue
        kernel="$(basename "$vmlinuz")"
        flavour="${kernel#vmlinuz-}"
        initramfs="initramfs-${flavour}.img"
        [[ -f "$ESP/$initramfs" ]] || initramfs="initramfs-${flavour}-fallback.img"
        kern_hash="$(b2sum "$vmlinuz" | awk '{print $1}')"
        init_hash="$(b2sum "$ESP/$initramfs" | awk '{print $1}')"
        # acpi_enforce_resources=lax: the B650 board's ACPI declares an OpRegion
        # (\GSA1.SMBI) over the PIIX4 SMBus IO range, so the kernel refuses to
        # register the SMBus adapter by default → DDR5 SPD invisible → OpenRGB
        # can't see the RAM RGB. `lax` lets the driver claim it anyway. Boot-time
        # param only (no runtime/modprobe equivalent), so it must live here — and
        # it MUST stay in this generator, or a kernel-update regen drops it and
        # the RAM RGB silently dies. See memory: project-openrgb-setup.
        cat <<E
/Arch Linux ($flavour)
    protocol: linux
    kernel_path: boot():/$kernel#$kern_hash
    kernel_cmdline: root=UUID=$ROOT_UUID rw quiet loglevel=3 acpi_enforce_resources=lax
    module_path: boot():/$initramfs#$init_hash

E
    done

    # --- Windows (chainload), optional ------------------------------------
    # /etc/limine-windows.conf is written once at install time (see the probe
    # below) with WINDOWS_ESP_GUID=<GPT partition GUID of the Windows ESP>.
    # Chainloading is the documented Secure Boot EXCEPTION (Limine USAGE.md):
    # the firmware verifies bootmgfw.efi against db — where our `sbctl
    # enroll-keys --microsoft` already placed Microsoft's CAs — so this needs
    # NO blake2b #hash and touches NO firmware keys. Secure Boot stays enabled
    # and unchanged. Arch (entry 1) stays default; Windows is just listed below.
    if [[ -f /etc/limine-windows.conf ]]; then
        WINDOWS_ESP_GUID=""
        WINDOWS_EFI_PATH="/EFI/Microsoft/Boot/bootmgfw.efi"
        . /etc/limine-windows.conf
        if [[ -n "$WINDOWS_ESP_GUID" ]]; then
            printf '/Windows\n    protocol: efi_chainload\n    path: guid(%s):%s\n\n' \
                "$WINDOWS_ESP_GUID" "$WINDOWS_EFI_PATH"
        fi
    fi
} > "$TMP"
install -Dm644 "$TMP" "$OUT"
rm -f "$TMP"
EOF

# limine-verify — READ-ONLY check that Limine will boot what is on the ESP right
# now: every BLAKE2B pin in limine.conf matches its file, the primary binary's
# enrolled checksum matches limine.conf, limine.conf is what the generator would
# write today (kernels added/removed, settings), both binaries are signed and
# carry the installed Limine version. Prints each problem; exit 0 = in step,
# 1 = out of step, 2 = couldn't check. limine-resign --if-stale is built on it.
sudo install -Dm755 /dev/stdin /usr/local/bin/limine-verify <<'EOF'
#!/usr/bin/env bash
set -Euo pipefail          # no -e: collect every problem, not just the first
export PATH=/usr/local/sbin:/usr/local/bin:/usr/bin
QUIET=0; [[ "${1:-}" == --quiet ]] && QUIET=1
[[ $EUID -eq 0 ]] || { echo "limine-verify: run as root (the ESP is root-only)" >&2; exit 2; }

PRISTINE=/usr/share/limine/BOOTX64.EFI
ESP="$(mountpoint -q /boot && echo /boot || (mountpoint -q /efi && echo /efi || echo /boot/efi))"
CONF="$ESP/limine.conf"
PRIMARY="$ESP/EFI/BOOT/BOOTX64.EFI"
RESCUE="$ESP/EFI/limine-rescue/BOOTX64.EFI"
problems=()
bad() { problems+=("$*"); }
b2() { b2sum "$1" | awk '{print $1}'; }
limine_version() { LC_ALL=C grep -ao 'Limine [0-9]\+\.[0-9]\+\.[0-9]\+' "$1" 2>/dev/null | head -n1; }

for f in "$CONF" "$PRIMARY" "$RESCUE"; do
    [[ -f "$f" ]] || bad "$f is missing"
done

if [[ -f "$CONF" ]]; then
    # 1. Every pinned file still hashes to its pin (what Limine checks at boot).
    pins=0
    while IFS= read -r ref; do
        pins=$((pins + 1))
        file="${ref%%#*}"; want="${ref##*#}"
        if [[ ! -f "$ESP$file" ]]; then
            bad "$file is gone but limine.conf still boots it"
        elif [[ "$(b2 "$ESP$file")" != "$want" ]]; then
            bad "$file: BLAKE2B mismatch, Limine will refuse to boot it"
        fi
    done < <(grep -oE 'boot\(\):/[^[:space:]#]+#[0-9a-f]{128}' "$CONF" | sed 's/^boot()://')
    (( pins )) || bad "limine.conf pins no kernel at all"

    # 2. The primary binary enforces exactly this config.
    if [[ -f "$PRIMARY" ]]; then
        enrolled="$(LC_ALL=C grep -ao '++CONFIG_B2SUM_SIGNATURE++[0-9a-f]\{128\}' "$PRIMARY" | tail -n1)"
        enrolled="${enrolled#++CONFIG_B2SUM_SIGNATURE++}"
        [[ "$enrolled" == "$(b2 "$CONF")" ]] ||
            bad "the primary binary's enrolled checksum doesn't match limine.conf (CHECKSUM MISMATCH FOR CONFIG FILE at boot)"
    fi

    # 3. Nothing else drifted: a fresh build would be byte-identical. Only worth
    #    saying when the pins above were fine (otherwise it's the same problem).
    if (( ${#problems[@]} == 0 )); then
        fresh="$(mktemp)"
        if limine-regen-conf "$ESP" "$fresh" >/dev/null 2>&1; then
            cmp -s "$fresh" "$CONF" ||
                bad "limine.conf is out of date (a kernel was added or removed, or its settings changed)"
        else
            bad "limine-regen-conf failed"
        fi
        rm -f "$fresh"
    fi
fi

# 4. Secure Boot will only start signed binaries.
if command -v sbctl >/dev/null; then
    signed="$(sbctl verify 2>&1)"
    for f in "$PRIMARY" "$RESCUE"; do
        [[ -f "$f" ]] && grep -qF "$f is not signed" <<<"$signed" && bad "$f is not signed"
    done
fi

# 5. A Limine upgrade gets deployed (the pacman hook relies on this check).
if [[ -f "$PRIMARY" ]]; then
    have="$(limine_version "$PRIMARY")"; want="$(limine_version "$PRISTINE")"
    [[ "$have" == "$want" ]] || bad "the ESP runs ${have:-an unknown Limine} but ${want:-?} is installed"
fi

if (( ${#problems[@]} )); then
    printf 'limine-verify: %s\n' "${problems[@]}"
    exit 1
fi
(( QUIET )) || echo "limine-verify: OK, Limine will boot what's on $ESP"
exit 0
EOF

# limine-resign — the failure-safe rebuild. Order matters: rebuild everything on
# temp paths (regen conf, pristine→enroll→sign primary, pristine→sign rescue),
# and only swap the live copies in once every fallible step has succeeded. A
# failed sign/enroll then leaves the previous, still-matching config + binary
# untouched instead of stranding a half-updated pair that panics on next boot.
# --if-stale: run limine-verify first and change nothing when it passes (what the
# pacman hook and limine-guard.service use, so the ESP isn't rewritten for nothing).
sudo install -Dm755 /dev/stdin /usr/local/bin/limine-resign <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
# Never trust the caller's PATH. mkinitcpio runs post hooks with PATH=/usr/bin:/bin
# and pkexec drops /usr/local too; a bare `limine-regen-conf` made the post hook
# fail on every run from 2026-11-01 to 2026-11-20, until a DKMS-only initramfs
# rebuild went un-re-pinned and Limine refused to boot.
export PATH=/usr/local/sbin:/usr/local/bin:/usr/bin
[[ $EUID -eq 0 ]] || { echo "limine-resign: run as root (sudo limine-resign)" >&2; exit 1; }

# alert MSG — make a failure impossible to miss: the journal (crit), a critical
# notification for whoever is logged in now, and /run/limine-stale, which
# sanganak-finish-setup --auto announces at the next login (a failure at boot
# has no one to tell yet). Never fails itself.
alert() {
    local msg="$1" bus uid user
    echo "limine-resign: $msg" >&2
    logger -t limine-resign -p user.crit -- "$msg" 2>/dev/null || true
    printf '%s\n' "$msg" > /run/limine-stale 2>/dev/null || true
    command -v notify-send >/dev/null || return 0
    for bus in /run/user/*/bus; do
        [[ -S "$bus" ]] || continue
        uid="${bus#/run/user/}"; uid="${uid%/bus}"
        user="$(id -nu "$uid" 2>/dev/null)" || continue
        runuser -u "$user" -- env DBUS_SESSION_BUS_ADDRESS="unix:path=$bus" \
            notify-send -u critical -a "Boot loader" "Arch may not boot next time" "$msg" \
            >/dev/null 2>&1 || true
    done
    return 0
}
on_err() {
    alert "limine-resign failed (line $1), so Limine's boot hashes may be stale. Open a terminal and run: sudo limine-resign"
}
trap 'on_err $LINENO' ERR

# One run at a time: the post hook, the pacman hook, the guard and a manual run
# can overlap.
exec 9>/run/limine-resign.lock
flock 9

if [[ "${1:-}" == --if-stale ]]; then
    if why="$(limine-verify --quiet 2>&1)"; then
        rm -f /run/limine-stale
        exit 0
    fi
    echo "limine-resign: the boot chain is out of step, rebuilding it:"
    printf '%s\n' "$why"
fi

PRISTINE=/usr/share/limine/BOOTX64.EFI
ESP="$(mountpoint -q /boot && echo /boot || (mountpoint -q /efi && echo /efi || echo /boot/efi))"
PRIMARY="$ESP/EFI/BOOT/BOOTX64.EFI"
RESCUE="$ESP/EFI/limine-rescue/BOOTX64.EFI"
mkdir -p "$(dirname "$PRIMARY")" "$(dirname "$RESCUE")"

# 0. Bring every kernel to its FINAL bytes before hashing it. sbctl's own
#    mkinitcpio post hook (and zz-sbctl.hook) sign /boot/vmlinuz-* in place, and
#    a fresh signature changes the file's BLAKE2B. Signing here first turns those
#    later sbctl calls into no-ops ("File has already been signed"), so the hash
#    pinned in step 1 stays valid whichever hook runs last. Best-effort: with no
#    keys yet sbctl's hooks can't sign either, so the bytes we hash are final.
for vmlinuz in "$ESP"/vmlinuz-*; do
    [[ -f "$vmlinuz" ]] || continue
    sbctl sign "$vmlinuz" >/dev/null 2>&1 || true
done

# 1. Regenerate the config to a temp file (NOT the live path).
CONF_NEW="$ESP/limine.conf.new"
limine-regen-conf "$ESP" "$CONF_NEW"
CONF_HASH="$(b2sum "$CONF_NEW" | awk '{print $1}')"

# 2. Primary binary on a temp path: pristine copy → enroll config checksum →
#    sign. Starting from the pristine package binary avoids stacking enroll-config
#    edits and stale signatures across updates.
cp -f "$PRISTINE" "$PRIMARY.new"
limine enroll-config "$PRIMARY.new" "$CONF_HASH" --quiet
sbctl sign "$PRIMARY.new"

# 3. Rescue binary on a temp path: pristine copy → sign, NO enroll. With no
#    enrolled checksum it skips the config-checksum check (it still honours the
#    per-file kernel/initramfs #hash entries, which match because we just
#    regenerated the config), so a config-checksum mismatch is recoverable from
#    the firmware boot menu without a USB.
cp -f "$PRISTINE" "$RESCUE.new"
sbctl sign "$RESCUE.new"

# 4. Everything signed — commit. Renames on one filesystem are ~atomic and no
#    fallible command runs between them, so the config and the binary that
#    enforces its checksum land together.
mv -f "$PRIMARY.new" "$PRIMARY"
mv -f "$RESCUE.new"  "$RESCUE"
mv -f "$CONF_NEW"    "$ESP/limine.conf"

# 5. Record the canonical paths in sbctl's db so its own hook keeps them signed
#    across key rotations. Idempotent and non-bricking if it fails — the live
#    binaries are already validly signed from steps 2-3.
for efi in "$PRIMARY" "$RESCUE"; do
    sbctl remove-file "$efi" 2>/dev/null || true
    sbctl sign -s "$efi" || true
done

# 6. Prove it: check what was just written, exactly as the next boot will.
if ! why="$(limine-verify 2>&1)"; then
    alert "limine-resign ran, but the boot chain still fails its check: $why"
    exit 1
fi
rm -f /run/limine-stale
EOF

# ---- sbctl setup ----------------------------------------------------------
log "Creating Secure Boot keys (idempotent)"
sudo sbctl create-keys || warn "sbctl create-keys reported an error; continuing"

# Enrollment requires firmware in Setup Mode. Detect and gracefully skip when
# we're not — the sb-finalize helper installed by iso-stage/05 will retry.
if sudo sbctl status 2>/dev/null | grep -qi 'Setup Mode:.*Enabled'; then
    log "Firmware in Setup Mode — enrolling keys with Microsoft certs"
    sudo sbctl enroll-keys --microsoft --yes-this-might-brick-my-machine || \
        warn "key enrollment failed; run 'sudo sb-finalize' after boot"
else
    warn "Firmware NOT in Setup Mode — keys are created and binaries will be signed,"
    warn "but enrollment is deferred. After first boot, place firmware in Setup Mode"
    warn "and run: sudo sb-finalize"
fi

# ---- probe for Windows → optional chainload entry -------------------------
# Find an EFI System Partition (other than our own ESP) that actually contains
# the Microsoft bootloader, and record its GPT partition GUID in
# /etc/limine-windows.conf. The generator above turns that into a chainload
# entry. Chainloading is the Secure Boot exception (firmware verifies
# bootmgfw.efi against the enrolled MS certs), so this needs no hash and touches
# no keys. Re-running the module re-probes and keeps the file current.
log "Probing for a Windows bootloader to add as a chainload entry"
ESP_SRC_DEV="$(findmnt -no SOURCE "$ESP")"
win_guid=""
while read -r _name _parttype _partuuid; do
    [[ "$_parttype" == c12a7328-f81f-11d2-ba4b-00a0c93ec93b ]] || continue  # ESP type GUID
    dev="/dev/$_name"
    [[ "$dev" == "$ESP_SRC_DEV" ]] && continue                              # skip our own ESP
    probe="$(mktemp -d)"
    if sudo mount -o ro "$dev" "$probe" 2>/dev/null; then
        [[ -f "$probe/EFI/Microsoft/Boot/bootmgfw.efi" ]] && win_guid="$_partuuid"
        sudo umount "$probe" 2>/dev/null || true
    fi
    rmdir "$probe" 2>/dev/null || true
    [[ -n "$win_guid" ]] && break
done < <(lsblk -rno NAME,PARTTYPE,PARTUUID)
if [[ -n "$win_guid" ]]; then
    log "Found Windows on GUID $win_guid — writing /etc/limine-windows.conf"
    printf 'WINDOWS_ESP_GUID=%s\nWINDOWS_EFI_PATH=%s\n' \
        "$win_guid" "/EFI/Microsoft/Boot/bootmgfw.efi" \
        | sudo install -Dm644 /dev/stdin /etc/limine-windows.conf
else
    warn "No Windows bootloader found on any ESP — skipping chainload entry"
fi

# ---- initial bootloader build (same path as every later update) -----------
log "Building limine.conf + signed primary/rescue binaries via limine-resign"
sudo /usr/local/bin/limine-resign

# ---- NVRAM entries (idempotent) -------------------------------------------
# Two entries: "Limine" (enforces the enrolled config checksum) and
# "Limine (rescue)" (same config, no enrolled checksum) so a config-checksum
# mismatch can be escaped from the firmware boot menu. Create the rescue entry FIRST so
# the later-created primary lands ahead of it in BootOrder and stays the default
# (efibootmgr --create prepends to BootOrder).
if [[ ! -d /sys/firmware/efi/efivars ]]; then
    warn "efivars not mounted — skipping efibootmgr. Most fallback firmwares will still boot \EFI\BOOT\BOOTX64.EFI."
else
    ESP_SRC="$(findmnt -no SOURCE "$ESP")"
    if [[ "$ESP_SRC" =~ ^(.*[a-z])([0-9]+)$ ]]; then
        ESP_DISK="${BASH_REMATCH[1]}"; ESP_PART="${BASH_REMATCH[2]}"
        # NVMe partitions end with pN — drop the trailing 'p'.
        [[ "$ESP_DISK" =~ p$ ]] && ESP_DISK="${ESP_DISK%p}"
    fi
    if [[ -n "${ESP_DISK:-}" && -n "${ESP_PART:-}" ]]; then
        # Exact-label match: strip the "BootNNNN* " prefix, take the label field
        # (up to the first tab that -v adds before the device path), compare whole
        # strings so "Limine" doesn't spuriously match "Limine (rescue)".
        entry_exists() {
            efibootmgr 2>/dev/null \
                | sed -n 's/^Boot[0-9A-Fa-f]\{4\}\*\? //p' \
                | cut -f1 | grep -qxF "$1"
        }
        mk_entry() {  # label loader
            entry_exists "$1" && return 0
            sudo efibootmgr --create --disk "$ESP_DISK" --part "$ESP_PART" \
                --label "$1" --loader "$2" \
                || warn "efibootmgr failed for '$1'; fallback boot path will still work"
        }
        mk_entry "Limine (rescue)" '\EFI\limine-rescue\BOOTX64.EFI'
        mk_entry "Limine"          '\EFI\BOOT\BOOTX64.EFI'

        # Make the primary (checksum-enforcing) loader the default. AMI/Gigabyte
        # firmware rewrites entries for the removable fallback path
        # \EFI\BOOT\BOOTX64.EFI into its own "UEFI OS" entry (B650 EAGLE AX:
        # "Limine" vanished, "UEFI OS" sat behind Windows, rescue became the
        # default), so match on the device path, not the label. Under Secure Boot
        # only the primary enforces the config checksum, so the primary must come
        # first and rescue second. (Written 2026-10-31 and run on the B650 from a
        # copy on the ESP; it never reached the repo until 2026-11-21.)
        # Every `|| true` below matters: no match makes grep exit 1, which under
        # `set -e -o pipefail` would abort the whole module from inside a
        # command substitution.
        esp_partuuid="$(lsblk -no PARTUUID "$ESP_SRC" 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)"
        boot_num_for() {  # loader path (lowercase) → first BootNNNN on our ESP using it
            { efibootmgr -v 2>/dev/null | tr '[:upper:]' '[:lower:]' \
                | grep -F "$esp_partuuid" | grep -F "$1" \
                | sed -n 's/^boot\([0-9a-f]\{4\}\).*/\1/p' | head -n1; } || true
        }
        primary_num=""; rescue_num=""
        if [[ -n "$esp_partuuid" ]]; then
            primary_num="$(boot_num_for '\efi\boot\bootx64.efi')"
            rescue_num="$(boot_num_for '\efi\limine-rescue\bootx64.efi')"
        fi
        cur_order="$(efibootmgr 2>/dev/null | sed -n 's/^BootOrder: //p' | tr '[:upper:]' '[:lower:]' || true)"
        if [[ -n "$primary_num" && -n "$cur_order" ]]; then
            new_order="$primary_num"
            [[ -n "$rescue_num" ]] && new_order+=",$rescue_num"
            IFS=, read -ra _order <<<"$cur_order"
            for n in "${_order[@]}"; do
                [[ "$n" == "$primary_num" || "$n" == "$rescue_num" ]] || new_order+=",$n"
            done
            if [[ "$new_order" != "$cur_order" ]]; then
                if sudo efibootmgr --bootorder "$new_order" >/dev/null; then
                    log "BootOrder: $new_order (primary Limine first, rescue second)"
                else
                    warn "could not set BootOrder; pick the primary Limine entry as default in firmware"
                fi
            fi
        else
            warn "could not locate the primary Limine NVRAM entry — leaving BootOrder unchanged"
        fi
    else
        warn "could not parse ESP source '$ESP_SRC' — skipping NVRAM entries"
    fi
fi

# ---- (a) mkinitcpio post hook --------------------------------------------
# Runs after EVERY image build, whatever started it (a kernel, DKMS, firmware,
# microcode, a hand-run `mkinitcpio -P`). /etc/initcpio/post runs before
# /usr/lib/initcpio/post (sbctl's), hence limine-resign's step 0.
log "Installing mkinitcpio post hook (re-pin after every initramfs build)"
sudo install -Dm755 /dev/stdin /etc/initcpio/post/zz-limine-resign <<'EOF'
#!/usr/bin/env bash
# mkinitcpio post hook ($1=kernel $2=initramfs $3=UKI). Installed by
# modules/06-bootloader-limine.sh: re-pins limine.conf's BLAKE2B hashes after
# every image build so a regenerated kernel/initramfs never strands Limine.
# mkinitcpio gives hooks PATH=/usr/bin:/bin, so call by absolute path only.
[[ -x /usr/local/bin/limine-resign ]] || exit 0
/usr/local/bin/limine-resign && exit 0
echo "==> ERROR: limine-resign failed after building ${2:-the initramfs}." >&2
echo "==>        limine.conf hashes are now STALE and Limine will refuse to boot Arch." >&2
echo "==>        Fix the error above, then run: sudo limine-resign" >&2
exit 1
EOF

# ---- (b) pacman hook: every transaction, last of all hooks -----------------
# It used to fire on a few package names (linux, mkinitcpio, limine, systemd)
# and missed every other initramfs rebuild. Target = * plus --if-stale costs one
# limine-verify per transaction (well under a second) and only rewrites the ESP
# when something drifted or Limine itself was upgraded. "zzz-" sorts after
# 90-mkinitcpio-install and zz-sbctl, so it pins the bytes they leave behind.
log "Installing pacman hook (check + re-pin after every transaction)"
sudo rm -f /etc/pacman.d/hooks/95-limine-resign.hook
sudo install -Dm644 /dev/stdin /etc/pacman.d/hooks/zzz-limine-resign.hook <<'EOF'
[Trigger]
Operation = Install
Operation = Upgrade
Operation = Remove
Type = Package
Target = *

[Action]
Description = Checking Limine's boot hashes (re-pin + re-sign if anything drifted)
When = PostTransaction
Exec = /usr/local/bin/limine-resign --if-stale
EOF

# ---- (c) limine-guard.service: at boot, and before shutdown/reboot ---------
# Catches what bypassed both hooks (a crash mid-update, a hand edit, a repair
# made from another OS). At boot it also heals a rescue-entry boot: the guard
# re-enrolls the primary so the next normal boot works again.
log "Installing limine-guard.service (check at boot, repair before shutdown)"
sudo install -Dm644 /dev/stdin /etc/systemd/system/limine-guard.service <<EOF
[Unit]
Description=Keep Limine's boot hashes in step with $ESP (check at boot, repair before shutdown)
# Ordered after the ESP mount, so at shutdown ExecStop runs before it's unmounted.
RequiresMountsFor=$ESP

[Service]
Type=oneshot
RemainAfterExit=yes
# "-": a failed repair at boot must not mark the unit failed, or systemd would
# skip ExecStop at shutdown. limine-resign raises its own alert either way.
ExecStart=-/usr/local/bin/limine-resign --if-stale
ExecStop=/usr/local/bin/limine-resign --if-stale
TimeoutSec=3min

[Install]
WantedBy=multi-user.target
EOF
if [[ "${IS_CHROOT:-}" == 1 || -n "${SANGANAK_CHROOT:-}" ]]; then
    sudo systemctl enable limine-guard.service
else
    sudo systemctl daemon-reload
    sudo systemctl enable --now limine-guard.service
fi

ok "Limine + sbctl Secure Boot stack configured"
