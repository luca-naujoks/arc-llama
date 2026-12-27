# arc-llama
> [!IMPORTANT]
> ### AI Disclaimer
> AI was used to clean up the build process for readability cause i just threw it together.

This repo just builds an AOT Compiled version of the official `ghcr.io/ggml-org/llama.cpp:server-intel`
I pre compile the Intel Arc 380 Kernel so the container doesn't have to do it on boot or when the neo cache is invalidated.

## Benefits
- No GPU Kernel Compilation inside the Container
- Smaller Image Size than the official images (missing development One API Layer)

## When Can you use this OCI Image?
Only if you have an Intel Arc 380 Card you want to run LLama.cpp with the SYCL Backend on.

## Tested Models
- Qwen3 4b-Instruct 2507
- Qwen3.5-4B-Q4_K_M.gguf

## Example Usage
```zsh
podman run --rm \
  --name arc-test \
  --userns=keep-id \
  --user "$(id -u):$(id -g)" \
  --annotation run.oci.keep_original_groups=1 \
  --device /dev/dri/renderD128:/dev/dri/renderD128 \
  -e NEO_CACHE_PERSISTENT=1 \
  -e OMP_WAIT_POLICY=PASSIVE \
  -e KMP_BLOCKTIME=0 \
  -p 127.0.0.1:8081:8080 \
  -v "<path to models>:/models" \
  -v "<path to llama key>:/run/llama-keys" \
  localhost/arc-llama:a380 \
  --model "/models/<your model name>" \
  --alias arc-chat \
  --api-key-file /run/llama-keys/api.key \
  --no-webui \
  --device SYCL0 \
  --fit off \
  --gpu-layers 99 \
  --reasoning off \
  --ctx-size 8192 \
  --flash-attn on \
  --cache-type-k f16 \
  --cache-type-v f16 \
  --parallel 1 \
  --batch-size 256 \
  --ubatch-size 128 \
  --jinja
```
