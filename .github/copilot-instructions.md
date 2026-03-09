# Copilot Instructions for em-fermion

This file orients GitHub Copilot (and any AI agent) when working in the `em-fermion` repository.

## Project Overview

`em-fermion` is the **local AI personal assistant platform** for the Coalescent-Emergence ecosystem. It deploys a multi-agent system on a consolidated single-GPU-worker Talos cluster, with Telegram as the primary user interface.

**Core Responsibilities**:
- LLM inference runtime (llama.cpp server) on local GPU hardware
- API gateway and model routing (LiteLLM) for all LLM consumers across the cluster
- Agent gateway (PicoClaw) providing per-user Telegram-connected AI assistants
- Proactive memory layer (memU) with hierarchical memory and pgvector semantic search
- Network-isolated, air-gapped inference — zero PHI egress to external APIs

> **Local-Only Inference Policy (ADR-0005, org-level)**: em-fermion **must never** route data to external LLM APIs. All inference endpoints resolve to cluster-internal addresses (`*.svc.cluster.local`). See [ADR-0005](../../mvp-control-plane/docs/decisions/ADR-0005-local-only-inference-policy.md).

## Technology Stack

| Layer | Technology | Notes |
|-------|-----------|-------|
| LLM Runtime | llama.cpp server | GGUF models, CUDA, continuous batching |
| API Gateway | LiteLLM | OpenAI-compatible routing, model aliasing, per-consumer tracking |
| Agent Gateway | PicoClaw (Go) | Telegram bot, cron, tools, MCP client |
| Memory Layer | memU | Proactive intent prediction, pgvector on shared PostgreSQL |
| Messaging | Telegram Bot API | Native PicoClaw integration |
| Orchestration | Kubernetes (Talos) | Deployed via Helm charts in `k8s/charts/` |

## Repository Structure

```
em-fermion/
├── .github/
│   └── copilot-instructions.md   # This file
├── docs/
│   └── decisions/                 # ADRs (MADR format)
│       ├── README.md              # ADR index
│       ├── ADR-0001-llm-runtime-selection.md
│       ├── ADR-0002-litellm-api-gateway.md
│       ├── ADR-0003-gateway-selection.md
│       ├── ADR-0004-cluster-consolidation.md
│       └── ADR-0005-memory-architecture.md
├── k8s/
│   └── charts/
│       ├── llama-cpp/             # llama.cpp server Helm chart
│       ├── litellm/               # LiteLLM proxy Helm chart
│       ├── picoclaw/              # PicoClaw agent gateway chart
│       └── memu/                  # memU memory layer chart
├── scripts/                       # Utility scripts
├── Makefile                       # Canonical command interface
├── README.md
└── LICENSE
```

## Architecture

### Cluster Topology

```
Proxmox Host (12 GiB RAM)
├── dev-cp-1 (Talos, 3 GiB) — K8s control plane only
└── dev-gpu-1 (Talos, 8 GiB + GTX 1060 6GB VRAM) — all workloads
    ├── Existing: PostgreSQL, MinIO, Kerrigan, kerrUI, Traefik, Prometheus, Grafana
    ├── llama-cpp (llm-runtime ns) — GPU inference, GGUF models
    ├── LiteLLM (llm-runtime ns) — API routing gateway
    ├── PicoClaw x2 (fermion ns) — one per user, Telegram-connected
    └── memU (fermion ns) — proactive memory, PostgreSQL backend
```

### Request Flow

```
Telegram → PicoClaw → LiteLLM → llama.cpp (cluster GPU)
                                    ↘ llama.cpp (desktop 3080, optional)
Kerrigan → em-react-rlm → LiteLLM → llama.cpp
memU embedding requests → LiteLLM → llama.cpp
```

**LiteLLM is the single entry point** for all LLM inference. No consumer calls llama.cpp directly. This enables:
- Model aliasing (consumers request `gpt-3.5-turbo`, routed to local `llama3.2:3b`)
- Per-consumer token tracking and rate limiting
- Multi-backend routing (cluster GPU + optional desktop GPU)
- Failover (if desktop backend is offline, fall back to smaller cluster model)

### Namespaces

| Namespace | Contents |
|-----------|----------|
| `llm-runtime` | llama.cpp server, LiteLLM proxy |
| `fermion` | PicoClaw instances, memU |
| `platform` | PostgreSQL (shared), MinIO |

## Key Design Decisions

| ADR | Decision | Rationale |
|-----|----------|-----------|
| ADR-0001 | llama.cpp over Ollama | Continuous batching, parallel slots, KV cache quantization, ~50MB vs ~500MB RAM, speculative decoding support |
| ADR-0002 | LiteLLM as central API gateway | Single `/v1/chat/completions` endpoint for all consumers, model routing, token tracking, multi-backend support |
| ADR-0003 | PicoClaw over Nanobot/ZeroClaw | Go alignment with org stack, 16MiB RAM, native Telegram, first-class MCP client |
| ADR-0004 | Single GPU worker consolidation | Replaces dev-worker-1 with dev-gpu-1, GPU passthrough via VFIO |
| ADR-0005 | memU over built-in memory | Hierarchical categorization, pgvector similarity search, proactive intent prediction |

## Hardware Constraints

### Cluster GPU (GTX 1060 Mobile, 6 GiB VRAM, CUDA CC 6.1)
- Primary always-on inference backend
- Runs Llama 3.2 3B Q4_K_M (~2 GiB) + nomic-embed-text (~0.3 GiB)
- 4 parallel slots with KV cache quantization
- ~2 GiB VRAM headroom

### Desktop GPU (RTX 3080, 10 GiB VRAM, CUDA CC 8.6) — Optional
- Not a Talos node; runs Docker with llama.cpp server
- LiteLLM routes heavier models (7B-13B) here when available
- Exposed to cluster via K8s headless Service + manual Endpoints, or direct IP in LiteLLM config

### RAM Budget (8 GiB GPU Worker)

| Service | Request | Limit | Notes |
|---------|---------|-------|-------|
| K8s system + Traefik + MetalLB | ~600 MiB | — | Baseline |
| PostgreSQL 15 | 512 MiB | 1.5 GiB | Shared: Kerrigan, memU |
| MinIO | 256 MiB | 512 MiB | Downsized |
| Kerrigan + kerrUI | ~300 MiB | ~500 MiB | Existing |
| llama.cpp server | 100 MiB | 200 MiB | Minimal RAM; inference on VRAM |
| LiteLLM | 100 MiB | 200 MiB | Python proxy, lightweight |
| PicoClaw (user 1) | 16 MiB | 64 MiB | Go binary |
| PicoClaw (user 2) | 16 MiB | 64 MiB | Separate instance |
| memU | 200 MiB | 400 MiB | Python + pgvector ops |
| Prometheus + Grafana | 400 MiB | 800 MiB | Loki/Jaeger removed |
| **Total** | **~2.5 GiB** | **~4.3 GiB** | **~3.7 GiB headroom** |

## Coding Conventions

### Helm Charts
- Follow existing `em-infra/k8s/charts/` patterns
- `Chart.yaml`, `values.yaml`, `templates/` with `_helpers.tpl`
- `env` / `secretEnv` split for configuration
- All images from `ghcr.io/coalescent-emergence/<name>` or upstream registries
- All services `ClusterIP` — external access via Traefik `IngressRoute` only

### ADRs
- MADR format: `# ADR-NNNN: Title`, `- Status:`, `- Date:`, `- Deciders:`
- Immutable filenames: `ADR-NNNN-<slug>.md`
- Index maintained in `docs/decisions/README.md`

### Makefile
- Canonical command interface for all operations
- Mirrors `em-infra` patterns: `make deploy-<service> TAG=<tag>`

## Build & Deploy

```bash
# Deploy llama.cpp to cluster (from em-infra)
make deploy-llama-cpp TAG=latest

# Deploy LiteLLM
make deploy-litellm TAG=latest

# Deploy PicoClaw
make deploy-picoclaw TAG=latest

# Deploy memU
make deploy-memu TAG=latest
```

## Security Requirements

1. **No external LLM egress**: llama.cpp pod gets `deny-all-egress` NetworkPolicy; model files loaded via PVC
2. **LiteLLM cluster-internal only**: No external ingress; consumers reach it via `litellm.llm-runtime.svc.cluster.local`
3. **PicoClaw egress restricted**: Only `api.telegram.org` + cluster-internal services
4. **User isolation**: Separate PicoClaw instances, separate workspaces, separate Telegram bots, zero cross-user data leakage
5. **Secrets in K8s Secrets**: Bot tokens, PostgreSQL credentials — never in git

## What NOT to Do

1. **Never route inference to external APIs** — all LLM calls stay cluster-internal (ADR-0005)
2. **Never call llama.cpp directly** from application code — always go through LiteLLM
3. **Never run bare `helm upgrade`** — use Makefile targets with explicit TAG
4. **Never commit secrets** (bot tokens, DB credentials, API keys)
5. **Never run infrastructure binaries on the Windows host** — use Docker/make shell
6. **Never deploy `LOCAL-*` tagged images** to the cluster
7. **Never modify llama.cpp guardrails** (parallel slots, context size) without an ADR
8. **Never create AI agent definition files here** — those belong in `org-dot-github/agents/`

## Cross-Repo Dependencies

| Repo | Relationship |
|------|-------------|
| `em-infra` | Cluster provisioning, GPU node setup, NVIDIA device plugin |
| `Kerrigan` | Consumes LiteLLM for future embedding/LLM calls |
| `em-react-rlm` | Consumes LiteLLM for recursive agent LLM calls |
| `mvp-control-plane` | Planning orchestration, ADR governance |
| `org-dot-github` | Org-level ADRs, agent definitions |
