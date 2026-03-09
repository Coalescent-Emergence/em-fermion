# ADR-0001: LLM Runtime Selection — llama.cpp over Ollama

- Status: Accepted
- Date: 2026-03-09
- Deciders: Josh (platform owner)

## Context

em-fermion requires a local LLM inference runtime deployed on a Talos Kubernetes cluster with a GTX 1060 Mobile (6 GiB VRAM, CUDA CC 6.1). The runtime must support:

1. **4-6 concurrent inference requests** from PicoClaw (x2 instances), memU, and potential overflow from Kerrigan/em-react-rlm
2. **OpenAI-compatible API** (`/v1/chat/completions`) — all existing consumers (Kerrigan, em-react-rlm) already use this wire format
3. **Minimal system RAM** — the GPU worker node has only 8 GiB shared across all workloads
4. **CUDA CC 6.1 compatibility** — the GTX 1060 Mobile is the primary always-on backend
5. **GGUF model format** — standard quantized format for consumer GPU inference

Ollama was the initial candidate due to ease of use (`ollama pull`, built-in model management, official Helm chart). However, analysis revealed critical limitations for a multi-agent system with concurrent inference demand.

## Considered Options

1. **Ollama** — Go wrapper around llama.cpp with model management layer
2. **llama.cpp server** — Direct C++ inference server with built-in OpenAI-compatible API
3. **vLLM** — Python inference engine with PagedAttention
4. **LocalAI** — Go wrapper around llama.cpp with additional features
5. **TabbyAPI (ExLlamaV2)** — Python server with EXL2 quantization

## Decision

**Use llama.cpp server (`ghcr.io/ggerganov/llama.cpp:server-cuda`) as the LLM inference runtime.**

### Why llama.cpp Wins

| Factor | llama.cpp | Ollama | vLLM | LocalAI |
|--------|-----------|--------|------|---------|
| Parallel slots | `--parallel N` with continuous batching | `OLLAMA_NUM_PARALLEL` (subdivides KV cache) | Best-in-class PagedAttention | Inherits llama.cpp |
| CUDA CC 6.1 support | Yes | Yes | **No (requires CC ≥ 7.0)** | Yes |
| System RAM | ~50-100 MiB | ~500 MiB | ~1-2 GiB (Python) | ~300-500 MiB |
| KV cache quantization | `--cache-type-k q8_0` — 50% VRAM savings | Limited | N/A | Inherits |
| Flash attention | `--flash-attn` | Limited control | Yes | Inherits |
| Speculative decoding | Yes (draft model acceleration) | No | Yes | Inherits |
| Prefix caching | `--slot-save-path` (agent prompt reuse) | Limited | Automatic | Inherits |
| OpenAI-compatible API | Built-in `/v1/` | Yes `/v1/` | Yes | Yes |
| Model management | Manual (GGUF files on PVC) | Built-in `pull`/`push` | Manual | Built-in |
| Container image | Official CUDA image | Official Helm chart | Official | Official |

### Critical Factors

1. **Concurrency**: With 6 GiB VRAM, a 3B Q4_K_M model (~2 GiB) leaves ~4 GiB for KV cache. llama.cpp's `--parallel 4` with `--cache-type-k q8_0 --cache-type-v q8_0` can serve 4 concurrent requests efficiently. Ollama's `OLLAMA_NUM_PARALLEL` subdivides the KV cache less efficiently, and on 6 GiB VRAM, realistic parallelism is 2-3 slots before OOM.

2. **RAM savings**: 50 MiB vs 500 MiB saves ~400 MiB of system RAM — significant on an 8 GiB node where every workload competes for memory.

3. **Prefix caching**: PicoClaw sends the same system prompts on every agent call. llama.cpp's slot-level prefix caching avoids re-processing these tokens, dramatically improving throughput for multi-agent patterns.

4. **Speculative decoding**: Using a tiny draft model (e.g., Llama 3.2 1B) to accelerate 3B generation improves throughput at near-zero additional VRAM cost.

### Eliminations

- **vLLM**: Requires CUDA CC ≥ 7.0. The GTX 1060 (CC 6.1) is the primary always-on backend. vLLM could run on the optional desktop RTX 3080 (CC 8.6) but cannot serve as the reliable cluster runtime.
- **LocalAI**: Wraps llama.cpp but adds Go overhead and is less actively maintained than upstream. If we're using llama.cpp's features, go direct.
- **TabbyAPI**: Niche community, EXL2 model format less portable than GGUF. Strong technically but poor ecosystem fit.

### Operational Trade-off

llama.cpp lacks Ollama's `pull` model management. Models are loaded via:
- PVC with GGUF files downloaded by an init container or manually
- `--model` flag pointing to PVC mount path
- Model updates require PVC content update + pod restart

This is acceptable because model changes are infrequent (weeks/months) and can be scripted.

## Consequences

### Positive
- 4× improvement in concurrent request handling vs Ollama on same hardware
- ~400 MiB system RAM freed for other workloads
- Direct access to llama.cpp tuning knobs (KV cache quantization, flash attention, speculative decoding)
- Prefix caching optimizes multi-agent patterns
- No abstraction layer between application and inference engine

### Negative
- No built-in model management — requires init container or manual PVC population
- Custom Helm chart needed (no upstream Ollama Helm chart to reuse)
- Slightly steeper operational learning curve

### Neutral
- Same OpenAI-compatible API surface — zero consumer code changes
- Same GGUF model format ecosystem

## Verification

- [ ] llama.cpp pod starts with CUDA and `nvidia-smi` shows GPU allocation
- [ ] `--parallel 4` serves 4 concurrent requests without OOM
- [ ] System RAM usage < 200 MiB (vs Ollama's ~500 MiB)
- [ ] Prefix caching measurably reduces repeated-prompt latency
- [ ] All existing consumers (Kerrigan, em-react-rlm) connect without code changes via LiteLLM

## VRAM Budget

| Component | VRAM | Notes |
|-----------|------|-------|
| Llama 3.2 3B Q4_K_M | ~2.0 GiB | Main model |
| KV cache (4 slots, q8_0) | ~1.5 GiB | 4 concurrent requests |
| nomic-embed-text | ~0.3 GiB | Embedding model |
| Flash attention overhead | ~0.2 GiB | |
| **Total** | **~4.0 GiB** | **~2 GiB headroom on 6 GiB GPU** |

## Links

- [llama.cpp server documentation](https://github.com/ggerganov/llama.cpp/tree/master/examples/server)
- [ADR-0002: LiteLLM API Gateway](ADR-0002-litellm-api-gateway.md) — all consumers route through LiteLLM, not directly to llama.cpp
- [ADR-0005 (org): Local-Only Inference Policy](../../mvp-control-plane/docs/decisions/ADR-0005-local-only-inference-policy.md)
