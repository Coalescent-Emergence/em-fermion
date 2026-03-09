# em-fermion

Local AI personal assistant platform for the Coalescent-Emergence ecosystem.

Deploys a multi-agent system on a consolidated single-GPU-worker Talos cluster with Telegram as the primary user interface.

## Architecture

```
Telegram → PicoClaw → LiteLLM → llama.cpp (cluster GPU)
                                    ↘ llama.cpp (desktop 3080, optional)
Kerrigan → em-react-rlm → LiteLLM → llama.cpp
memU embedding requests → LiteLLM → llama.cpp
```

### Components

| Component | Purpose | Namespace |
|-----------|---------|-----------|
| **llama.cpp server** | GPU inference runtime (GGUF models, CUDA, continuous batching) | `llm-runtime` |
| **LiteLLM** | API gateway — model routing, aliasing, per-consumer token tracking | `llm-runtime` |
| **PicoClaw** | Go agent gateway — Telegram bot, cron, tools, MCP client | `fermion` |
| **memU** | Proactive memory — hierarchical categorization, pgvector search | `fermion` |

### Why This Stack

- **llama.cpp** over Ollama: 4× parallel slots with continuous batching, KV cache quantization, ~50MB vs ~500MB system RAM, speculative decoding support. Critical for multi-agent concurrency on constrained hardware.
- **LiteLLM** as central gateway: Single `/v1/chat/completions` endpoint for all consumers (PicoClaw, memU, Kerrigan, em-react-rlm). Model aliasing, multi-backend routing (cluster GPU + optional desktop GPU), failover, per-consumer token tracking.
- **PicoClaw** over Nanobot: Go (matches org stack), 16MiB RAM (vs 200MiB), native Telegram, MCP client.
- **memU** over built-in memory: Hierarchical categorization, pgvector similarity search, proactive intent prediction — PicoClaw's MEMORY.md is too basic.

See [docs/decisions/](docs/decisions/README.md) for full ADRs.

## Hardware Requirements

### Cluster GPU Worker (always-on)
- GPU: NVIDIA with CUDA support (GTX 1060 6GB minimum)
- RAM: 8 GiB system
- Models: Llama 3.2 3B Q4_K_M (~2 GiB VRAM) + nomic-embed-text (~0.3 GiB)

### Desktop GPU (optional, LiteLLM-routed)
- GPU: NVIDIA RTX 3080 10GB+ (runs heavier 7B-13B models)
- Not a Talos node — runs llama.cpp via Docker
- LiteLLM routes by model name with automatic failover

## Quick Start

```bash
# Deploy from em-infra (requires cluster access)
make deploy-llama-cpp TAG=latest
make deploy-litellm TAG=latest
make deploy-picoclaw TAG=latest
make deploy-memu TAG=latest

# Verify
kubectl get pods -n llm-runtime
kubectl get pods -n fermion
```

## Development

See [docs/decisions/](docs/decisions/README.md) for architecture decisions.

All infrastructure commands must run via Docker/Makefile — never execute `helm`, `kubectl`, or `terraform` directly on the Windows host.

## License

Copyright (c) 2026 Coalescent-Emergence. All rights reserved.
