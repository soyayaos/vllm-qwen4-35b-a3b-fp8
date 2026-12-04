ARG BASE=vllm/vllm-openai:qwen4

FROM ${BASE} AS base-amd64
ENV GPU_MEMORY_UTILIZATION=0.94

FROM ${BASE} AS base-arm64
ENV GPU_MEMORY_UTILIZATION=0.55

FROM base-${TARGETARCH}

ENV MODEL=Qwen/Qwen4-35B-A3B-FP8 \
    PORT=8000 \
    MAX_MODEL_LEN=auto \
    SPECULATIVE_CONFIG='{"method":"mtp","num_speculative_tokens":3,"index_share_for_mtp_iteration":true}'

COPY --chmod=755 entrypoint.sh /usr/local/bin/entrypoint.sh

EXPOSE 8000
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD []
