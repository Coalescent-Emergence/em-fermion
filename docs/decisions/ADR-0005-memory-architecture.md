# ADR-0005: Memory Architecture — memU + pgvector

- Status: Accepted
- Date: 2026-03-09
- Deciders: Josh (platform owner)

## Context

PicoClaw includes a built-in `MEMORY.md` flat-file memory system. For a "remembers everything" personal assistant, this is insufficient because it lacks:

- Semantic search (find relevant memories by meaning, not just keyword)
- Hierarchical categorization (preferences, facts, relationships, tasks)
- Proactive intent prediction (surface relevant context before the user asks)
- Scalable storage (flat file doesn't scale beyond hundreds of entries)

The cluster already runs PostgreSQL 15 (shared by Kerrigan). PostgreSQL supports the `pgvector` extension for vector similarity search, enabling RAG-style memory retrieval without a separate vector database.

## Decision

**Deploy memU as a standalone service in the `fermion` namespace, backed by pgvector on the existing PostgreSQL instance.**

### Architecture

```
PicoClaw → memU API → PostgreSQL (pgvector)
                 ↓
           LiteLLM → llama.cpp (embedding generation)
```

### memU Responsibilities

1. **Memorize**: Extract facts, preferences, and relationships from conversations
2. **Retrieve**: Semantic similarity search over stored memories using pgvector
3. **Categorize**: Hierarchical memory taxonomy (preference, fact, relationship, task, schedule)
4. **Predict**: Proactive context loading based on conversation patterns
5. **Embed**: Generate embeddings via LiteLLM → llama.cpp (nomic-embed-text model)

### Integration Pattern

PicoClaw connects to memU via MCP client:
- On each user message: `memorize(conversation_context)` — extract and store new facts
- Before LLM call: `retrieve(user_query)` — fetch relevant memories for context injection
- Proactive: memU monitors patterns and pre-loads likely-relevant memories

### Database Schema (on existing PostgreSQL)

```sql
CREATE DATABASE memu;
\c memu

CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE memories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id TEXT NOT NULL,
    category TEXT NOT NULL,  -- preference, fact, relationship, task, schedule
    content TEXT NOT NULL,
    embedding vector(768),   -- nomic-embed-text dimension
    confidence FLOAT DEFAULT 1.0,
    source_conversation_id TEXT,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now()
);

CREATE INDEX idx_memories_user ON memories(user_id);
CREATE INDEX idx_memories_embedding ON memories USING ivfflat (embedding vector_cosine_ops);
```

## Alternatives Considered

1. **PicoClaw's built-in MEMORY.md**: Flat-file, no semantic search, no categorization, no proactive loading. Fine for "remember my name" but not "surface the relevant preference from 3 months ago."

2. **Dedicated vector DB (Weaviate, Qdrant, Milvus)**: Adds another service to the constrained 8 GiB node. pgvector on existing PostgreSQL achieves the same with zero additional infrastructure.

3. **ChromaDB**: Lightweight but still a separate process. pgvector is zero-marginal-cost on existing PostgreSQL.

4. **Custom memory in PicoClaw**: Build memory features directly into PicoClaw. Rejected — separation of concerns; memory is a shared service that other consumers (e.g., Kerrigan) could use.

## Consequences

### Positive
- Semantic similarity search over all stored memories
- Hierarchical categorization enables targeted retrieval
- Proactive intent prediction surfaces context before user asks
- Zero new infrastructure — reuses existing PostgreSQL
- pgvector indexes are battle-tested at scale
- memU is a shared service — other consumers can integrate later

### Negative
- memU adds ~200-400 MiB RAM to the node budget (Python service)
- Embedding generation adds LLM call overhead per memorize operation
- PostgreSQL shared_buffers may need tuning for vector index performance
- Additional service to monitor and maintain

### Neutral
- nomic-embed-text (~0.3 GiB VRAM) is small enough to co-reside with the chat model on the GTX 1060
- Memory extraction quality depends on LLM capability (3B model is adequate for fact extraction, may struggle with nuanced preference inference)

## Verification

- [ ] pgvector extension enabled on PostgreSQL (`SELECT * FROM pg_extension WHERE extname = 'vector'`)
- [ ] memU service responds to health check
- [ ] Embedding generation works via LiteLLM → llama.cpp path
- [ ] "I prefer morning meetings" → stored as preference with embedding
- [ ] "When do I like meetings?" → retrieves morning preference via semantic search
- [ ] Cross-user isolation: User A's memories not visible to User B's queries

## Links

- [pgvector documentation](https://github.com/pgvector/pgvector)
- [ADR-0002: LiteLLM API Gateway](ADR-0002-litellm-api-gateway.md) — embedding requests route through LiteLLM
- [ADR-0003: Gateway Selection](ADR-0003-gateway-selection.md) — PicoClaw as MCP client to memU
