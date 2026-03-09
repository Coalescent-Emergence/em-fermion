# em-fermion Implementation Plan

> Local AI Personal Assistant Platform — llama.cpp + LiteLLM + PicoClaw + memU

**Status**: Phase 0 complete. Phase 1 next.
**Last updated**: 2026-03-09

---

## Phase 0: Repository & Documentation ✅

- [x] Create `Coalescent-Emergence/em-fermion` repository
- [x] Initialize with README, LICENSE, .gitignore, Makefile
- [x] Write `.github/copilot-instructions.md`
- [x] ADR-0001: LLM Runtime Selection (llama.cpp over Ollama)
- [x] ADR-0002: LiteLLM as Central API Gateway
- [x] ADR-0003: Agent Gateway Selection (PicoClaw)
- [x] ADR-0004: Single GPU Worker Consolidation
- [x] ADR-0005: Memory Architecture (memU + pgvector)
- [x] Helm chart: llama-cpp (deployment, service, PVC, init container)
- [x] Helm chart: litellm (deployment, service, configmap, secret)
- [x] Helm chart stubs: picoclaw, memu (Chart.yaml + values.yaml)
- [x] Push to GitHub

---

## Phase 1: Cluster Consolidation (em-infra)

Replace `dev-worker-1` with GPU-enabled `dev-gpu-1`. All work in the `em-infra` repo.

- [ ] Downsize `dev-cp-1` from 4 GiB → 3 GiB in `inventory/dev/nodes.yaml`
- [ ] Uncomment `dev-gpu-1`: 8 GiB RAM / 4 vCPU / 80 GB disk + GPU passthrough (`0000:01:00.0`)
- [ ] Enable VFIO GPU bind on Proxmox host (`vfio-pci` for GTX 1060)
- [ ] Drain `dev-worker-1` workloads
- [ ] Provision `dev-gpu-1` via Terraform + Talos machine config
- [ ] Install NVIDIA device plugin DaemonSet for Talos
- [ ] Verify GPU: `nvidia-smi` from debug pod shows GTX 1060
- [ ] Migrate all workloads to `dev-gpu-1`
- [ ] Delete `dev-worker-1` after validation
- [ ] Downsize PostgreSQL resource limits (512Mi request / 1.5Gi limit)
- [ ] Downsize MinIO resource limits (256Mi request / 512Mi limit)
- [ ] Remove Loki + Jaeger (saves ~1.5 GiB); keep Prometheus + Grafana

**Verification**:
- `kubectl get nodes -o wide` → `dev-cp-1` (3 GiB) + `dev-gpu-1` (8 GiB)
- `nvidia-smi` → GTX 1060, CUDA CC 6.1
- NVIDIA device plugin → `nvidia.com/gpu: 1` allocatable
- All existing workloads healthy on `dev-gpu-1`

---

## Phase 2: Deploy LLM Runtime (llama.cpp + LiteLLM)

Stand up the inference stack. Both services deploy to `llm-runtime` namespace.

### 2a: llama.cpp Server
- [ ] Create namespace `llm-runtime`
- [ ] Provision PVC (`local-path`, 20 Gi) for GGUF model storage
- [ ] Download models to PVC (init container or manual):
  - [ ] `Llama-3.2-3B-Instruct-Q4_K_M.gguf` (~2 GiB)
  - [ ] `nomic-embed-text-v1.5.Q8_0.gguf` (~0.3 GiB)
- [ ] Deploy llama-cpp chart with `nvidia.com/gpu: 1`
- [ ] Verify: `--parallel 4`, `--cache-type-k q8_0`, `--flash-attn` in pod args
- [ ] Verify: in-cluster `curl http://llama-cpp.llm-runtime.svc.cluster.local:8080/health`
- [ ] Verify: chat completion via `/v1/chat/completions`
- [ ] Verify: embedding endpoint via `:8081/v1/embeddings`
- [ ] Verify: GPU utilization in `nvidia-smi` during inference

### 2b: LiteLLM Gateway
- [ ] Deploy litellm chart
- [ ] Verify: `http://litellm.llm-runtime.svc.cluster.local:4000/health`
- [ ] Verify: model aliasing — request `gpt-3.5-turbo` → routed to llama.cpp 3B
- [ ] Verify: embedding aliasing — `text-embedding-ada-002` → nomic-embed-text
- [ ] Verify: all existing consumers (Kerrigan, em-react-rlm) can connect without code changes
- [ ] Update Kerrigan Helm values: `LLM_API_BASE` → `http://litellm.llm-runtime.svc.cluster.local:4000/v1/chat/completions`
- [ ] Update em-react-rlm deployment: `LLM_API_BASE` → same LiteLLM endpoint

### 2c: Desktop GPU integration (optional, defer if not needed immediately)
- [ ] Run llama.cpp server via Docker on desktop (RTX 3080)
- [ ] Create headless Service + Endpoints in `llm-runtime` namespace pointing to desktop LAN IP
- [ ] Uncomment `llama3.1:8b` model entry in LiteLLM config
- [ ] Verify: LiteLLM routes `llama3.1:8b` → desktop, `llama3.2:3b` → cluster
- [ ] Verify: failover — stop desktop → requests fall back to cluster 3B

**Verification**:
- 4 concurrent requests served without OOM
- System RAM < 200 MiB for llama.cpp (vs Ollama's ~500 MiB)
- LiteLLM per-consumer tracking visible in logs
- All existing MVP services (Kerrigan, em-react-rlm) still functional

---

## Phase 3: Deploy PicoClaw (Telegram Agent Gateway)

Dual-instance deployment in `fermion` namespace — one bot per user.

- [ ] Create namespace `fermion`
- [ ] Create 2 Telegram bots via @BotFather (e.g., `@JoshAI_bot`, `@FianceeAI_bot`)
- [ ] Complete PicoClaw Helm chart templates (deployment, service, secret, PVC)
- [ ] Deploy PicoClaw instance 1 (your bot):
  - [ ] ConfigMap: model → `llama3.2:3b`, api_base → LiteLLM endpoint
  - [ ] Secret: Telegram bot token
  - [ ] `allowFrom` → your Telegram user ID only
  - [ ] `restrictToWorkspace: true`
  - [ ] Workspace PVC (`local-path`, 1 Gi)
- [ ] Deploy PicoClaw instance 2 (fiancée's bot):
  - [ ] Same config, different bot token + `allowFrom`
- [ ] Create Traefik IngressRoute for PicoClaw web UI (e.g., `assistant.jhax.dev`)
- [ ] Verify: send Telegram message → receive LLM-backed response
- [ ] Verify: User A cannot message User B's bot
- [ ] Verify: pod RAM stays under 64 MiB limit

**Verification**:
- Both bots respond to Telegram messages
- Responses route through LiteLLM → llama.cpp (visible in LiteLLM logs)
- User isolation confirmed (cross-bot access denied)

---

## Phase 4: Deploy memU + Integrate

Proactive memory layer backed by pgvector on existing PostgreSQL.

- [ ] Enable `pgvector` extension on existing PostgreSQL
- [ ] Create `memu` database on existing PostgreSQL
- [ ] Apply memU schema (memories table, vector index)
- [ ] Complete memU Helm chart templates (deployment, service, secret)
- [ ] Deploy memU in `fermion` namespace
- [ ] Configure memU → LiteLLM for embedding generation (nomic-embed-text)
- [ ] Configure memU → LiteLLM for fact extraction (llama3.2:3b)
- [ ] Wire PicoClaw → memU: MCP client connects to memU's `memorize()` and `retrieve()` APIs
- [ ] Verify: mention a preference in Telegram → memU extracts and stores it
- [ ] Verify: ask about the preference later → memU surfaces it via semantic search
- [ ] Verify: cross-user isolation — User A's memories not visible to User B

**Verification**:
- "I prefer morning meetings" → stored as preference with embedding
- "When do I like meetings?" → retrieves morning preference
- pgvector index performing well at query time
- Memory extraction quality acceptable with 3B model

---

## Phase 5: IAM, Segmentation & Audit

Harden the deployment for multi-user security.

- [ ] NetworkPolicy: `llm-runtime` namespace
  - [ ] llama-cpp pods: `deny-all-egress` (model files on PVC, no outbound needed)
  - [ ] litellm: allow egress to llama-cpp + desktop-llm only
- [ ] NetworkPolicy: `fermion` namespace
  - [ ] PicoClaw: allow egress to `api.telegram.org` + LiteLLM + memU only
  - [ ] memU: allow egress to LiteLLM + PostgreSQL only
- [ ] Verify: `kubectl exec` into PicoClaw pod → attempt external IP → blocked
- [ ] Secret management audit: all bot tokens, DB credentials as K8s Secrets, none in git
- [ ] Audit logging:
  - [ ] PicoClaw logs all agent interactions
  - [ ] memU logs all memorize/retrieve operations
  - [ ] LiteLLM logs all inference calls with consumer identity
  - [ ] All logs scraped by Prometheus
- [ ] Grafana dashboard for em-fermion:
  - [ ] LLM request rate + latency (per consumer, per model)
  - [ ] GPU utilization (VRAM, compute)
  - [ ] Memory usage (per pod)
  - [ ] memU operation counts

**Verification**:
- NetworkPolicy blocks unauthorized egress (tested from debug pod)
- Grafana dashboard shows end-to-end request flow
- No secrets in git (audited)

---

## Phase 6: Extended Integrations (Stretch)

Optional enhancements — add only when needed.

- [ ] Deploy SearXNG for air-gapped web search (or DuckDuckGo as free fallback)
- [ ] Wire PicoClaw's MCP client to em-react-rlm tools:
  - [ ] `recursive_research` — deep research from Telegram
  - [ ] `summarize_transcript` — transcript intelligence access
- [ ] **If Google Sheets/Calendar/SaaS integrations needed:**
  - [ ] Deploy n8n (official Helm chart, PostgreSQL backend, 300-500 MiB)
  - [ ] Wire n8n → LiteLLM for AI-augmented workflows
  - [ ] Connect PicoClaw → n8n via webhook for task delegation
- [ ] LiteLLM advanced features:
  - [ ] Per-consumer rate limiting
  - [ ] Budget management (per-user token caps)
  - [ ] Caching for repeated prompts

---

## Resource Budget Summary

### System RAM (8 GiB GPU Worker)

| Service | Request | Limit |
|---------|---------|-------|
| K8s system + Traefik + MetalLB | ~600 MiB | — |
| PostgreSQL 15 | 512 MiB | 1.5 GiB |
| MinIO | 256 MiB | 512 MiB |
| Kerrigan + kerrUI | ~300 MiB | ~500 MiB |
| llama.cpp server | 100 MiB | 200 MiB |
| LiteLLM | 100 MiB | 200 MiB |
| PicoClaw x2 | 32 MiB | 128 MiB |
| memU | 200 MiB | 400 MiB |
| Prometheus + Grafana | 400 MiB | 800 MiB |
| **Total** | **~2.5 GiB** | **~4.3 GiB** |
| **Headroom** | | **~3.7 GiB** |

### VRAM Budget (GTX 1060, 6 GiB)

| Component | VRAM |
|-----------|------|
| Llama 3.2 3B Q4_K_M | ~2.0 GiB |
| KV cache (4 slots, q8_0) | ~1.5 GiB |
| nomic-embed-text | ~0.3 GiB |
| Flash attention overhead | ~0.2 GiB |
| **Total** | **~4.0 GiB** |
| **Headroom** | **~2.0 GiB** |

---

## Key Architecture Decisions

| # | Decision | Rationale |
|---|----------|-----------|
| ADR-0001 | llama.cpp over Ollama | 4× concurrency, ~400MB less RAM, KV cache quant, speculative decoding |
| ADR-0002 | LiteLLM as central gateway | Model aliasing, multi-backend routing, failover, per-consumer tracking |
| ADR-0003 | PicoClaw over Nanobot | Go stack, 16MiB RAM, native Telegram, MCP client |
| ADR-0004 | Single GPU worker | Replaces dev-worker-1, VFIO passthrough |
| ADR-0005 | memU + pgvector | Semantic search on existing PostgreSQL, proactive memory |

---

## Request Flow

```
Telegram → PicoClaw → LiteLLM (:4000) → llama.cpp (:8080) [cluster GTX 1060]
                                       → llama.cpp (:8080) [desktop RTX 3080, optional]
                                       → llama.cpp-embed (:8081) [embeddings]

Kerrigan → em-react-rlm → LiteLLM → llama.cpp
memU → LiteLLM → llama.cpp (embedding) + llama.cpp (extraction)
```

**Invariant**: No consumer calls llama.cpp directly. All inference routes through LiteLLM.
