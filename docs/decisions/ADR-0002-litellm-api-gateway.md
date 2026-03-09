# ADR-0002: LiteLLM as Central API Gateway

- Status: Accepted
- Date: 2026-03-09
- Deciders: Josh (platform owner)

## Context

The Coalescent-Emergence cluster has multiple LLM consumers that all speak the OpenAI-compatible `/v1/chat/completions` wire format:

| Consumer | Purpose | Model Needs |
|----------|---------|-------------|
| PicoClaw (x2) | Personal assistant chat | Llama 3.2 3B (fast, conversational) |
| memU | Memory extraction + embeddings | nomic-embed-text + small chat model |
| em-react-rlm | Recursive agent research | Per-task model routing (planner, explorer, critic) |
| Kerrigan | Future embedding/RAG | Embedding model |

These consumers need to hit a single stable endpoint without knowing:
- Which GPU backend is serving (cluster GTX 1060 vs. optional desktop RTX 3080)
- Which physical model file maps to which model alias
- Whether a backend is online or offline

Additionally, the system needs:
- Per-consumer token tracking for cost/usage visibility
- Model aliasing (consumers request `gpt-3.5-turbo`, routed to local model)
- Automatic failover when optional backends go offline
- A single audit point for all LLM calls

## Decision

**Deploy LiteLLM as the central API gateway in the `llm-runtime` namespace, fronting all llama.cpp backends.**

All LLM consumers in the cluster route through:
```
http://litellm.llm-runtime.svc.cluster.local:4000/v1/chat/completions
```

No consumer calls llama.cpp directly. This is an architectural invariant.

### LiteLLM Configuration Model

```yaml
model_list:
  # Primary: cluster GPU (always-on GTX 1060)
  - model_name: "llama3.2:3b"
    litellm_params:
      model: "openai/llama-3.2-3b"
      api_base: "http://llama-cpp.llm-runtime.svc.cluster.local:8080/v1"
      api_key: "sk-local"  # llama.cpp doesn't validate, but LiteLLM requires a value

  # Embedding model (cluster GPU)
  - model_name: "nomic-embed-text"
    litellm_params:
      model: "openai/nomic-embed-text"
      api_base: "http://llama-cpp-embed.llm-runtime.svc.cluster.local:8081/v1"
      api_key: "sk-local"

  # Optional: desktop GPU (RTX 3080, heavier models)
  - model_name: "llama3.1:8b"
    litellm_params:
      model: "openai/llama-3.1-8b"
      api_base: "http://desktop-llm.llm-runtime.svc.cluster.local:8080/v1"
      api_key: "sk-local"

  # Model aliases — consumers use OpenAI model names, routed locally
  - model_name: "gpt-3.5-turbo"
    litellm_params:
      model: "openai/llama-3.2-3b"
      api_base: "http://llama-cpp.llm-runtime.svc.cluster.local:8080/v1"
      api_key: "sk-local"

# Failover: if desktop backend is offline, fall back to cluster 3B
router_settings:
  routing_strategy: "simple-shuffle"
  num_retries: 2
  timeout: 120
  fallbacks:
    - "llama3.1:8b": ["llama3.2:3b"]
```

### Multi-Backend Routing

```
┌─────────────┐     ┌──────────┐     ┌──────────────────────┐
│  PicoClaw    │────▶│          │────▶│ llama.cpp (cluster)   │
│  memU        │     │  LiteLLM │     │ GTX 1060, 3B Q4_K_M  │
│  em-react-rlm│────▶│  :4000   │     └──────────────────────┘
│  Kerrigan    │     │          │────▶┌──────────────────────┐
└─────────────┘     └──────────┘     │ llama.cpp (desktop)   │
                                      │ RTX 3080, 8B+ models  │
                                      └──────────────────────┘
```

### Desktop GPU Integration

The desktop RTX 3080 is not a Talos node. To make it accessible in-cluster:

**Option A — K8s headless Service + manual Endpoints**:
```yaml
apiVersion: v1
kind: Service
metadata:
  name: desktop-llm
  namespace: llm-runtime
spec:
  clusterIP: None
  ports:
    - port: 8080
      targetPort: 8080
---
apiVersion: v1
kind: Endpoints
metadata:
  name: desktop-llm
  namespace: llm-runtime
subsets:
  - addresses:
      - ip: "<desktop-lan-ip>"
    ports:
      - port: 8080
```

**Option B — Direct IP in LiteLLM config**:
```yaml
- model_name: "llama3.1:8b"
  litellm_params:
    api_base: "http://<desktop-lan-ip>:8080/v1"
```

Option A is preferred because it keeps all routing within K8s DNS. Option B is simpler for initial setup.

## Alternatives Considered

1. **No gateway (direct llama.cpp access)**: Each consumer configured with backend URL directly. Breaks when backends change, no failover, no token tracking, no model aliasing. Rejected.

2. **Nginx reverse proxy**: Handles routing but no model aliasing, no per-consumer tracking, no automatic failover, no OpenAI API awareness. Too generic.

3. **Custom Go proxy**: Could be purpose-built but significant development effort for features LiteLLM provides out of the box.

4. **Ollama as gateway**: Ollama can route to its own models but cannot proxy to external llama.cpp backends or non-Ollama endpoints. Not a general gateway.

## Consequences

### Positive
- Single stable endpoint for all consumers — `litellm.llm-runtime.svc.cluster.local:4000`
- Model aliasing — consumers use `gpt-3.5-turbo` or `llama3.2:3b` interchangeably
- Per-consumer token tracking and rate limiting
- Automatic failover when desktop GPU is offline
- Multi-backend routing enables hybrid cluster + desktop inference
- Clean audit trail for all LLM calls across the platform
- ~100 MiB system RAM — lightweight Python proxy

### Negative
- Additional hop adds ~5-10ms latency per request (acceptable for throughput-oriented workload)
- Python dependency in an otherwise Go-heavy cluster
- LiteLLM config must be updated when backends change (ConfigMap + pod restart)
- Additional pod to monitor and maintain

### Neutral
- em-react-rlm's existing multi-model routing (ADR-0007) maps directly to LiteLLM model names
- Kerrigan's `LLM_API_BASE` config simply points to LiteLLM instead of Ollama — no code change

## Verification

- [ ] LiteLLM pod starts and responds to `/health` endpoint
- [ ] All consumers can reach `litellm.llm-runtime.svc.cluster.local:4000/v1/chat/completions`
- [ ] Model aliasing works: request `gpt-3.5-turbo` → routed to llama.cpp 3B model
- [ ] Failover works: stop desktop backend → requests fall back to cluster 3B
- [ ] Token tracking shows per-consumer usage in LiteLLM dashboard/logs
- [ ] No consumer has direct network access to llama.cpp (verified via NetworkPolicy)

## Links

- [LiteLLM documentation](https://docs.litellm.ai/)
- [ADR-0001: LLM Runtime Selection](ADR-0001-llm-runtime-selection.md) — llama.cpp as the backend
- [ADR-0007 (mvp-control-plane): Multi-Model Routing](../../mvp-control-plane/docs/decisions/ADR-0007-multi-model-routing.md) — em-react-rlm per-task model overrides
- [ADR-0005 (org): Local-Only Inference Policy](../../mvp-control-plane/docs/decisions/ADR-0005-local-only-inference-policy.md)
