#!/usr/bin/env bash
# Shows how many bytes of the model are already in the Hugging Face cache on the host.
set -euo pipefail
cd "$(dirname "$0")"

ENV_FILE=${ENV_FILE:-.env}
CACHE_DIR=${CACHE_DIR:-$HOME/.cache}
INTERVAL=${INTERVAL:-5}
DEFAULT_MODEL=Qwen/Qwen4-35B-A3B-FP8

die() { echo "Error: $*" >&2; exit 1; }
env_get() { [ -f "$ENV_FILE" ] && sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1; }

model=$(env_get MODEL || true)
model=${model:-$DEFAULT_MODEL}
[[ $model =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "MODEL '$model' is not a Hugging Face repo id, nothing to download"

dir="$CACHE_DIR/huggingface/hub/models--${model//\//--}"
token=$(env_get HF_TOKEN || true)
auth=()
[ -z "$token" ] || auth=(-H "Authorization: Bearer $token")

total=$(curl -fsS "${auth[@]}" "https://huggingface.co/api/models/$model/tree/main?recursive=true" |
    python3 -c 'import sys, json; print(sum(f.get("size", 0) for f in json.load(sys.stdin) if f["type"] == "file"))') ||
    die "could not get the file list of $model from Hugging Face"
[ "$total" -gt 0 ] || die "$model has no files on Hugging Face"

echo "$model: $total bytes in $dir (Ctrl+C to stop)"
while :; do
    done_bytes=0
    [ -d "$dir" ] && done_bytes=$(du -s --block-size=1 "$dir" | cut -f1)
    incomplete=0
    [ -d "$dir/blobs" ] && incomplete=$(find "$dir/blobs" -name '*.incomplete' | wc -l)
    pct=$(awk -v d="$done_bytes" -v t="$total" 'BEGIN { p = 100 * d / t; printf "%.1f", (p > 100 ? 100 : p) }')
    printf '\r%d / %d bytes (%s%%), files in progress: %d   ' "$done_bytes" "$total" "$pct" "$incomplete"
    if [ "$done_bytes" -ge "$total" ] && [ "$incomplete" -eq 0 ]; then
        echo
        echo "Download complete"
        exit 0
    fi
    sleep "$INTERVAL"
done
