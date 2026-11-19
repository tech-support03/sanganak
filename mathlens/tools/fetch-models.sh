#!/usr/bin/env bash
# fetch-models.sh — download mathlens' GGUFs from Hugging Face.
# Resumable (re-run after an interruption), sha256-verified against the hash
# Hugging Face publishes for each LFS file.
#   fetch-models.sh [DEST]           download what's missing
#   fetch-models.sh --list [DEST]    print the model files' paths
#   fetch-models.sh --remove [DEST]  delete those files, and nothing else
set -euo pipefail
action=fetch
case "${1:-}" in --list|--remove) action="${1#--}"; shift ;; esac
DEST="${1:-${MATHLENS_MODELS:-$HOME/.local/share/models}}"
FILES=(
  "unsloth/gemma-4-26B-A4B-it-qat-GGUF   mmproj-F16.gguf"
  "unsloth/gemma-4-26B-A4B-it-qat-GGUF   gemma-4-26B-A4B-it-qat-UD-Q4_K_XL.gguf"
  "unsloth/Qwen3.8-27B-GGUF              mmproj-F16.gguf"
  "unsloth/Qwen3.8-27B-GGUF              Qwen3.8-27B-UD-IQ3_XXS.gguf"
)
for entry in "${FILES[@]}"; do
  read -r repo file <<<"$entry"
  dir="$DEST/${repo#*/}"; out="$dir/$file"
  case "$action" in
    list) echo "$out"; continue ;;
    remove) rm -f "$out" "$out.part"; rmdir "$dir" 2>/dev/null || true; continue ;;
  esac
  mkdir -p "$dir"
  if [ -f "$out" ]; then echo "[have] $out"; continue; fi
  sha=$(curl -sf --retry 5 "https://huggingface.co/api/models/$repo/tree/main" |
        python3 -I -c 'import sys,json; print(next(f["lfs"]["oid"] for f in json.load(sys.stdin) if f["path"]==sys.argv[1]))' "$file")
  echo "[get ] $repo/$file  (sha256 $sha)"
  for try in $(seq 1 20); do
    curl -fL --progress-bar -C - -o "$out.part" "https://huggingface.co/$repo/resolve/main/$file" && break
    echo "  retry $try"; sleep 5
  done
  if echo "$sha  $out.part" | sha256sum -c --status -; then mv "$out.part" "$out"; echo "[ok  ] $out"
  else echo "[BAD ] checksum mismatch: $out.part (kept for inspection)"; exit 1; fi
done
if [ "$action" = remove ]; then
  rm -f "$DEST/fetch.log"; rmdir "$DEST" 2>/dev/null || true
elif [ "$action" = fetch ]; then
  echo "[done] all model files in $DEST"
fi
