# ADR-0003: Agent Gateway Selection — PicoClaw

- Status: Accepted
- Date: 2026-03-09
- Deciders: Josh (platform owner)

## Context

em-fermion needs an agent gateway that connects LLM inference to Telegram for personal assistant functionality. Requirements:

1. **Telegram integration**: Native bot support, per-user isolation
2. **Low memory footprint**: Runs on an 8 GiB shared worker node
3. **MCP client support**: Can connect to em-react-rlm and other MCP tool servers
4. **OpenAI-compatible API**: Works with LiteLLM's `/v1/chat/completions` endpoint
5. **Built-in automation**: Cron, heartbeat, shell exec for personal assistant tasks
6. **Multi-instance**: Two users, two bots, zero cross-user data leakage
7. **Stack alignment**: Go preferred (matches Kerrigan, KUI desktop client)

## Considered Options

1. **PicoClaw** (Go, Sipeed) — Telegram bot gateway with MCP client, cron, tools
2. **Nanobot** (Python, multi-provider) — Mature multi-agent framework
3. **ZeroClaw** (Rust, Sipeed) — Ultra-lightweight, <5 MiB RAM
4. **NanoClaw** (Node.js, Sipeed) — Built around Anthropic Agent SDK

## Decision

**Use PicoClaw as the agent gateway.**

### Comparison

| Factor | PicoClaw | Nanobot | ZeroClaw | NanoClaw |
|--------|----------|---------|----------|----------|
| Language | Go | Python | Rust | Node.js |
| RAM | ~16 MiB | ~200 MiB | <5 MiB | ~100 MiB |
| Telegram | Native | Plugin | Native | Plugin |
| MCP client | First-class | Limited | First-class | Via Anthropic SDK |
| OpenAI API | Yes | Yes | Yes | Anthropic-first |
| Cron/heartbeat | Built-in | External | Built-in | External |
| Container image | `ghcr.io/sipeed/picoclaw` | Custom | Custom | Custom |
| Commercial backing | Sipeed | Community | Sipeed | Sipeed |

### Key Factors

1. **Go alignment**: Matches Kerrigan and KUI desktop client stack. Team already writes Go daily.
2. **16 MiB RAM**: At 2 instances = 32 MiB total. Nanobot at 2 instances = 400 MiB — 12× more on a constrained node.
3. **Native Telegram**: No adapter layer; direct Bot API integration with `allowFrom` user isolation.
4. **MCP client**: First-class support enables connecting to em-react-rlm tools (`recursive_research`, `summarize_transcript`) from Telegram.
5. **Built-in automation**: `cron`, `heartbeat`, `shell`, `web_search`, `spawn` (subagents) cover personal assistant automation without n8n.

### Eliminations

- **Nanobot**: 10× higher RAM (200 MiB per instance). Python dependency adds operational complexity. Multi-instance support is nice but trivially replicated with 2 K8s Deployments.
- **ZeroClaw**: Technically superior (<5 MiB) but Rust doesn't match existing stack. Both PicoClaw and ZeroClaw are from Sipeed; PicoClaw wins on stack cohesion. ZeroClaw is the fallback if PicoClaw's MCP support proves too immature.
- **NanoClaw**: Designed around Anthropic Agent SDK. Custom endpoint support exists (`ANTHROPIC_BASE_URL`) but compatibility with OpenAI-compatible API (via LiteLLM) is unclear. The SDK expects Anthropic message format, not OpenAI — risky for air-gapped deployment.

## Consequences

### Positive
- Minimal resource footprint — 32 MiB for 2 users
- Go binary deploys as a single container with no runtime dependencies
- Native Telegram support with per-user access control
- MCP client enables future tool integration without code changes
- Built-in cron/heartbeat covers 80%+ of personal assistant automation

### Negative
- Less mature than Nanobot for complex multi-agent orchestration
- MCP client support may need testing against em-react-rlm's MCP server
- Smaller community than Nanobot

### Neutral
- n8n deferred to Phase 6 — PicoClaw's built-in tools cover launch automation needs
- WhatsApp support available via `whatsmeow` if needed later

## Verification

- [ ] PicoClaw pod starts and connects to Telegram Bot API
- [ ] Responses route through LiteLLM → llama.cpp successfully
- [ ] User A's bot cannot be accessed by User B (allowFrom isolation)
- [ ] MCP client connects to em-react-rlm tools
- [ ] Cron job fires on schedule
- [ ] Pod RAM stays under 64 MiB limit

## Links

- [PicoClaw repository](https://github.com/Sipeed/PicoClaw)
- [ADR-0001: LLM Runtime Selection](ADR-0001-llm-runtime-selection.md)
- [ADR-0002: LiteLLM API Gateway](ADR-0002-litellm-api-gateway.md)
