# vllm-qwen4-35b-a3b-fp8

Docker image and scripts for serving [Qwen/Qwen4-35B-A3B-FP8](https://huggingface.co/Qwen/Qwen4-35B-A3B-FP8) with vLLM through an OpenAI-compatible API. The API is published over HTTPS by nginx on the host with a Let's Encrypt certificate.

The vLLM flags follow the [vLLM recipe](https://recipes.vllm.ai/Qwen/Qwen4-35B-A3B) for one GPU with tool calling, reasoning, MTP speculative decoding and text-only mode: NVFP4 KV cache, FP8 indexer cache, `qwen4` parsers, `--max-model-len auto`.

## Supported hosts

The project targets two kinds of hosts:

| Host | Platform | Base image | `GPU_MEMORY_UTILIZATION` |
|---|---|---|---|
| x86_64 server with an NVIDIA GPU | `linux/amd64` | `vllm/vllm-openai:qwen4` | `0.94` |
| NVIDIA Jetson Thor (JetPack 7) | `linux/arm64` | `vllm/vllm-openai:qwen4` | `0.55` |

- Both platforms use the same base image tag: its arm64 variant is built with kernels for Jetson Thor (sm_110).
- Jetson Thor has unified memory shared by the CPU and the GPU. The model keeps its N-gram table (about 20.5 GB) in host memory, outside the `GPU_MEMORY_UTILIZATION` share, so the default is lower there to leave memory for the table and the system.
- The base image uses CUDA 13.2, and the JetPack 7 driver reports CUDA 13.0, so the NVIDIA container runtime refuses to start it (`requirements not met: cuda>=13.2`). On arm64 hosts `make start` passes `NVIDIA_DISABLE_REQUIRE=1`, which skips that check: CUDA minor version compatibility lets a 13.2 image run on a 13.0 driver. If vLLM on Jetson Thor fails with a message that the CUDA driver is too old, add `VLLM_ENABLE_CUDA_COMPATIBILITY=1` to `.env`: the image includes the CUDA compatibility libraries. Updating JetPack also fixes it.

`make push` pushes the `latest-amd64` and `latest-arm64` tags and joins them into one `latest` tag that contains both platforms. Docker on each host pulls only the variant for its own platform, so `make start` is the same on both hosts.

## Image size

| Variant | Download size (compressed) |
|---|---|
| amd64 | about 9.7 GB |
| arm64 (Jetson Thor) | about 11.0 GB |

- Each host downloads only its own variant: adding arm64 does not make the download bigger on the amd64 server.
- The registry stores both variants (about 20.7 GB). The first `make push` uploads both; later pushes upload only the changed layer of a few kilobytes.
- The build machine downloads each platform variant of the base image once and keeps it in the local Docker image store. Later builds use these local copies and download nothing. `docker rmi` of a base image makes the next build download it again.
- The model weights (about 60 GB, of them about 20 GB of N-gram table) are not in the image. They are downloaded on the first start into `~/.cache/huggingface` on the host and reused after that. The download runs before vLLM starts, and `make logs` shows its progress as `Fetching 55 files: N/55`; `make progress` shows it in bytes; vLLM itself downloads without any progress output.

## Requirements

- Docker with the NVIDIA Container Toolkit.
- An NVIDIA GPU with 80 GB of memory or more (H100, H200, RTX PRO 6000, B200 and newer): the weights on the GPU take about 40 GB.
- About 32 GB of free host RAM or more: the N-gram table takes about 20.5 GB of it.
- About 70 GB of free disk space in `CACHE_DIR` for the weights and compile caches.
- A domain whose DNS A record points to the host (without the Cloudflare proxy), and open ports 80 and `HOST_PORT`.
- For building: Docker with Buildx. Both platforms are built on one machine, x86_64 or arm64, without QEMU, because the Dockerfile has no `RUN` steps.

## Usage

On the host:

```bash
make prepare
make start
make logs
```

The API is then available at `https://<DOMAIN>:42424/v1`; the API key is `VLLM_API_KEY` in `.env`.

## Commands

| Command | What it does |
|---|---|
| `make prepare` | Creates `.env` (API key, Hugging Face token, domain), gets the TLS certificate and configures nginx on the host |
| `make start` | Removes old vLLM containers, pulls the image and starts the container |
| `make logs` | Follows the container logs |
| `make progress` | Shows how many bytes of the model are already downloaded into the cache, out of the full size from Hugging Face; stops when the download is complete |
| `make stop` | Stops the container; the container and its logs are kept |
| `make remove` | Stops and deletes the container |
| `make login` | Logs in to the image registry |
| `make build` | Builds the local images `latest-amd64` and `latest-arm64` |
| `make build-amd64`, `make build-arm64` | Builds the image for one platform only |
| `make push` | Builds both images, pushes them and updates the `latest` tag |

## Settings

Make variables: `HOST_PORT` (42424), `VLLM_PORT` (8000), `CACHE_DIR` (`$HOME/.cache`), `PULL` (`always`). Pass the same values to `make prepare` and `make start`, for example `make prepare HOST_PORT=8443` and `make start HOST_PORT=8443`.

Values in `.env` override the defaults of the image, for example `GPU_MEMORY_UTILIZATION`, `MAX_MODEL_LEN` or `SPECULATIVE_CONFIG`.

- `MAX_MODEL_LEN=auto` uses the full 1,048,576-token context when the KV cache fits it and otherwise lowers it to fit; vLLM logs the chosen value at startup. A number pins the limit.
- An empty `SPECULATIVE_CONFIG` turns MTP speculative decoding off.

## Client usage

- Thinking is on by default. `reasoning_effort` sets its level: `xhigh`, `high` (default), `low`, or `none` to turn it off.
- Recommended sampling with thinking: `temperature=1.0`, `top_p=0.95`, `top_k=20`; without thinking: `temperature=0.7`, `top_p=0.8`, `top_k=20`, `presence_penalty=1.5`.
- The server runs in text-only mode (`--language-model-only`): images and video are not supported.
