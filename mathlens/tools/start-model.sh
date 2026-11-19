#!/usr/bin/env bash
# start-model.sh PORT DEVICE_MATCH BUDGET_MIB MARGIN_MIB [llama-server args...]
#
# What llama-swap launches. Starts llama-server on the discrete GPU with --fit
# limited so the model takes at most BUDGET_MIB of VRAM, however much happens to
# be free right now, and always leaves MARGIN_MIB free. Without the cap, a model
# loaded while the browser is light would fill the card and leave the browser
# no room to grow back. With less free than the budget, it fits what it can and
# the rest of the model stays in system RAM.
set -u
port=$1 match=$2 budget=$3 margin=$4
shift 4

card="" total=0
for c in /sys/class/drm/card*/device; do
  [ -r "$c/mem_info_vram_total" ] || continue
  t=$(<"$c/mem_info_vram_total")
  if [ "$t" -gt "$total" ]; then card=$c total=$t; fi
done
fit=$margin
if [ -n "$card" ]; then
  used=$(<"$card/mem_info_vram_used")
  fit=$(( total/1048576 - used/1048576 - budget ))
  [ "$fit" -lt "$margin" ] && fit=$margin
fi

# Device numbers aren't guaranteed stable, so look the GPU up by name. "auto" takes
# the biggest discrete one: an integrated GPU reports system RAM as its size, so it
# could look bigger than the real card, and is skipped by name.
devices=$(llama-server --list-devices 2>/dev/null)
if [ "$match" = auto ]; then
  dev=$(printf '%s\n' "$devices" | grep -Eiv 'Processor|Graphics|llvmpipe' \
        | sed -n 's/^ *\(Vulkan[0-9]*\):.*(\([0-9]*\) MiB.*/\2 \1/p' | sort -rn | head -1 | cut -d' ' -f2)
else
  dev=$(printf '%s\n' "$devices" | sed -n "s/^ *\(Vulkan[0-9]*\):.*${match}.*/\1/p" | head -1)
fi

exec llama-server --host 127.0.0.1 --port "$port" --device "${dev:-Vulkan0}" --fit-target "$fit" \
  --cors-origins localhost --no-cors-credentials "$@"
