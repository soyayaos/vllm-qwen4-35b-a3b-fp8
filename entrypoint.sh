#!/usr/bin/env bash
set -euo pipefail

if [[ ! -e "$MODEL" ]]; then
  echo "Checking $MODEL in the Hugging Face cache, missing files are downloaded now"
  HF_HUB_DISABLE_UPDATE_CHECK=1 hf download "$MODEL"
fi

args=(
  "$MODEL"
  --host 0.0.0.0
  --port "$PORT"
  --max-model-len "$MAX_MODEL_LEN"
  --gpu-memory-utilization "$GPU_MEMORY_UTILIZATION"
  --trust-remote-code
  --enable-prefix-caching
  --disable-flashinfer-autotune
  --kv-cache-dtype nvfp4
  --attention-config.indexer_kv_dtype fp8
  --reasoning-parser qwen4
  --enable-auto-tool-choice
  --tool-call-parser qwen4
  --language-model-only
)

if [[ -n "${SPECULATIVE_CONFIG:-}" ]]; then
  args+=(--speculative-config "$SPECULATIVE_CONFIG")
fi

exec vllm serve "${args[@]}" "$@"
