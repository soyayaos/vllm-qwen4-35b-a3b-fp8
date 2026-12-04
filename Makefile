REGISTRY  := press-any-key-to-continue.soyayaos.com
IMAGE     := $(REGISTRY)/soyayaos/vllm-qwen4-35b-a3b-fp8:latest
CONTAINER := vllm-qwen4-35b-a3b-fp8
ENV_FILE  := .env
HOST_PORT ?= 42424
VLLM_PORT ?= 8000
CACHE_DIR ?= $(HOME)/.cache
PULL      ?= always
# Jetson Thor: the image needs CUDA 13.2, the JetPack 7 driver reports 13.0, and the
# NVIDIA runtime refuses to start the container; CUDA minor version compatibility runs it.
ARCH_ENV  := $(if $(filter aarch64 arm64,$(shell uname -m)),-e NVIDIA_DISABLE_REQUIRE=1)

.PHONY: build build-amd64 build-arm64 login logs progress push prepare remove start stop

build: build-amd64 build-arm64

build-amd64 build-arm64: build-%:
	docker build --platform linux/$* -t $(IMAGE)-$* .

login:
	docker login $(REGISTRY)

logs:
	docker logs -f $(CONTAINER)

push: build
	docker push $(IMAGE)-amd64
	docker push $(IMAGE)-arm64
	docker buildx imagetools create -t $(IMAGE) $(IMAGE)-amd64 $(IMAGE)-arm64

progress:
	@ENV_FILE=$(ENV_FILE) CACHE_DIR=$(CACHE_DIR) ./progress.sh

prepare:
	@ENV_FILE=$(ENV_FILE) HOST_PORT=$(HOST_PORT) VLLM_PORT=$(VLLM_PORT) NAME=$(CONTAINER) ./prepare.sh

start:
	@[ -f $(ENV_FILE) ] || { echo "$(ENV_FILE) not found, run 'make prepare' first" >&2; exit 1; }
	@old=$$(docker ps -aq | xargs -r docker inspect --format '{{.Id}} {{.Config.Image}} {{.Name}}' | awk 'tolower($$0) ~ /vllm/'); \
	if [ -n "$$old" ]; then \
		echo "Removing old vLLM containers:"; \
		echo "$$old" | cut -c1-12,65-; \
		docker rm -f $$(echo "$$old" | cut -d' ' -f1) > /dev/null; \
	fi
	docker run -d --name $(CONTAINER) --restart unless-stopped --pull $(PULL) \
		--runtime=nvidia --gpus all --shm-size 10g \
		-p 127.0.0.1:$(VLLM_PORT):8000 \
		--env-file $(ENV_FILE) \
		-e TRITON_CACHE_DIR=/root/.cache/triton $(ARCH_ENV) \
		-v $(CACHE_DIR):/root/.cache \
		$(IMAGE)
	@echo "API: https://$$(sed -n 's/^DOMAIN=//p' $(ENV_FILE) | tail -n 1):$(HOST_PORT)/v1   Logs: make logs"

stop:
	@if [ -n "$$(docker ps -q --filter name=^/$(CONTAINER)$$)" ]; then \
		docker stop $(CONTAINER) > /dev/null && echo "Stopped $(CONTAINER)"; \
	else \
		echo "$(CONTAINER) is not running"; \
	fi

remove: stop
	@if [ -n "$$(docker ps -aq --filter name=^/$(CONTAINER)$$)" ]; then \
		docker rm $(CONTAINER) > /dev/null && echo "Removed $(CONTAINER)"; \
	else \
		echo "$(CONTAINER) does not exist"; \
	fi
