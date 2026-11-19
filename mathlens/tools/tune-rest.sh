#!/usr/bin/env bash
# Tuning runs: every config under the same 12 GB model budget (Zen stays open).
set -u
cd "$HOME/.local/share/mathlens"
R=tests/results; MD="$HOME/.local/share/models"; OUT="$R/tune.jsonl"
card() { for c in /sys/class/drm/card*/device; do [ -r "$c/mem_info_vram_total" ] && echo "$(cat "$c/mem_info_vram_total") $c"; done | sort -n | tail -1 | cut -d' ' -f2; }
CARD=$(card)
target() {
  local total=$(( $(cat "$CARD/mem_info_vram_total")/1048576 )) used=$(( $(cat "$CARD/mem_info_vram_used")/1048576 ))
  local t=$(( total - used - 12000 )); [ "$t" -lt 1024 ] && t=1024; echo "$t"
}
QS8='{"temperature":1.0,"top_p":0.95,"top_k":20,"min_p":0.0,"presence_penalty":0.0}'
GEM='{"temperature":1.0,"top_p":0.95,"top_k":64,"min_p":0.0}'
run() { # name sampling model mmproj extra...
  local name=$1 samp=$2 model=$3 mm=$4; shift 4
  local t; t=$(target)
  echo "[$name] fit-target=$t"
  llama-fit-params -m "$MD/$model" --device Vulkan0 -c 32768 -fa on -np 1 --fit-target "$t" "$@" 2>/dev/null | tail -1 | cut -c1-200 > "$R/$name.fit"
  python3 tools/bench.py --name "$name" --image tests/problems/calculus-integral.png --sampling "$samp" \
    --save "$R/$name.md" --log "$R/$name.log" -- -m "$MD/$model" --mmproj "$MD/$mm" --device Vulkan0 \
    -c 32768 -fa on -np 1 --reasoning on --reasoning-format deepseek --fit-target "$t" "$@" | tee -a "$OUT"
  sleep 3
}
Q=Qwen3.8-27B-GGUF; G=gemma-4-26B-A4B-it-qat-GGUF
run acc-iq3xxs            "$QS8" $Q/Qwen3.8-27B-UD-IQ3_XXS.gguf $Q/mmproj-F16.gguf
run acc-iq3xxs-cpuvision  "$QS8" $Q/Qwen3.8-27B-UD-IQ3_XXS.gguf $Q/mmproj-F16.gguf --no-mmproj-offload
run alt-qat-q4            "$GEM" $G/gemma-4-26B-A4B-it-qat-UD-Q4_K_XL.gguf $G/mmproj-F16.gguf
echo done
