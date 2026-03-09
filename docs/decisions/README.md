# Architecture Decision Records

Index of ADRs for the em-fermion project.

| ADR | Title | Status | Date |
|-----|-------|--------|------|
| [ADR-0001](ADR-0001-llm-runtime-selection.md) | LLM Runtime Selection: llama.cpp over Ollama | Accepted | 2026-03-09 |
| [ADR-0002](ADR-0002-litellm-api-gateway.md) | LiteLLM as Central API Gateway | Accepted | 2026-03-09 |
| [ADR-0003](ADR-0003-gateway-selection.md) | Agent Gateway Selection: PicoClaw | Accepted | 2026-03-09 |
| [ADR-0004](ADR-0004-cluster-consolidation.md) | Single GPU Worker Consolidation | Accepted | 2026-03-09 |
| [ADR-0005](ADR-0005-memory-architecture.md) | Memory Architecture: memU + pgvector | Accepted | 2026-03-09 |

## Cross-Repo ADRs

- [ADR-0005 (mvp-control-plane)](../../mvp-control-plane/docs/decisions/ADR-0005-local-only-inference-policy.md) — Local-Only Inference Policy (zero external PHI egress)
- [ADR-0007 (mvp-control-plane)](../../mvp-control-plane/docs/decisions/ADR-0007-multi-model-routing.md) — Multi-Model Routing

## Conventions

- Format: Modified MADR (Markdown Any Decision Record)
- Naming: `ADR-NNNN-<slug>.md` (immutable filenames, zero-padded 4-digit numbers)
- Status values: `Proposed`, `Accepted`, `Deprecated`, `Superseded`
- Once accepted, filenames never change. Create a new ADR to supersede.
