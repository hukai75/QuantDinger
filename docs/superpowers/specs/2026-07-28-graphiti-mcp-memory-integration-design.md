# Graphiti MCP Long-Term Memory Integration Design

## Goal

Install Graphiti in the QuantDinger development and test environment and connect it to the QuantDinger backend over MCP. The AI assistant will retrieve user-scoped long-term memory before generating a response and asynchronously persist every new complete chat turn after the response is generated.

This integration starts collecting data only after deployment. It does not import existing chat history.

## Scope

The first release provides:

- Graphiti MCP and FalkorDB services in the local Docker Compose stack.
- Backend-initiated Graphiti MCP search and episode ingestion.
- Full chat-turn persistence for new conversations.
- Strict per-user graph isolation.
- A PostgreSQL outbox for durable asynchronous writes.
- Per-user pause and resume controls.
- Health, status, retry, and isolation tests.

The first release does not provide:

- Historical chat backfill.
- User-facing or backend deletion of Graphiti data.
- Graphiti as a source of truth for market data, accounts, orders, positions, or backtests.
- Direct use of the Graphiti Python SDK inside the QuantDinger backend.
- Public exposure of Graphiti MCP or FalkorDB.

## Architecture

QuantDinger remains the owner of chat history and application state. Graphiti is an auxiliary long-term-memory index reached through its HTTP MCP endpoint.

Before an AI response, the backend performs a bounded Graphiti memory search for the current user. Search failure or timeout is non-fatal: the assistant continues without long-term-memory context.

After the response is committed, the backend inserts a complete chat-turn payload into a PostgreSQL outbox. A Celery worker claims outbox rows and calls Graphiti MCP `add_episode`. This separates user-facing response latency from graph extraction, model latency, and graph database availability.

```mermaid
flowchart LR
    U["User"] --> Q["QuantDinger AI Chat"]
    Q --> S["Graphiti MCP search"]
    S --> F["FalkorDB"]
    S --> Q
    Q --> U
    Q --> O["PostgreSQL memory outbox"]
    O --> C["Celery memory worker"]
    C --> A["Graphiti MCP add_episode"]
    A --> F
    A --> L["Existing OpenAI-compatible API"]
```

## Deployment Topology

The existing Compose stack gains two services:

- `graphiti-mcp`: official Graphiti MCP server, pinned to MCP version `v1.0.2` or a newer reviewed security release that requires `graphiti-core >= 0.28.2`.
- `falkordb`: dedicated Graphiti graph database with a persistent volume.

Both services join `quantdinger-network`. The backend and Celery worker address Graphiti by its Compose service name.

Development-only host bindings:

- Graphiti MCP: `127.0.0.1:8010` mapped to the container MCP port.
- FalkorDB UI: `127.0.0.1:3001` mapped to the container UI port.

The FalkorDB data port is not exposed to the LAN. Graphiti MCP is not a required dependency for backend startup or backend health. Its own health check reports memory availability independently.

Anonymous Graphiti telemetry is disabled with `GRAPHITI_TELEMETRY_ENABLED=false`.

## Model Configuration

Graphiti reuses QuantDinger's current OpenAI/OpenAI-compatible provider settings:

- API base URL
- API key
- chat model
- embedding model

The resolved values are injected into Graphiti through a local, ignored environment file. Secrets must not appear in Compose YAML, committed configuration, application logs, MCP payload logs, screenshots, or chat episodes.

The environment file is generated or maintained locally and is covered by `.gitignore`. Example files contain variable names and safe placeholders only.

## User Isolation

Each QuantDinger user receives a server-generated Graphiti group identifier. The identifier:

- is deterministic for the same deployment and user;
- is not the username, email address, phone number, or raw numeric user ID;
- cannot be selected by a request parameter supplied by the client;
- is used for every search and ingestion operation;
- prevents results from one user appearing in another user's context.

A keyed HMAC over the internal user ID and a deployment-scoped secret is the preferred group identifier format.

## Chat Episode Format

One completed user-assistant turn becomes one Graphiti episode. The episode contains:

- schema version;
- QuantDinger conversation ID;
- user message ID;
- assistant message ID;
- full user message;
- full assistant response;
- event timestamp;
- active market and symbol context when present;
- strategy, backtest, and task identifiers when present;
- locale and client surface when available.

The user and assistant text is stored in full. Structured credential fields are removed before the outbox row is created. The sanitizer removes API keys, access tokens, cookies, authorization headers, broker secrets, exchange secrets, private keys, and password fields. It does not attempt broad prose redaction that would silently alter ordinary chat content.

The user message ID is the ingestion idempotency key. Reprocessing the same outbox row must not create a second logical episode.

## Memory Retrieval

The AI chat flow searches Graphiti before constructing the final model prompt.

Retrieval rules:

- always use the authenticated user's server-generated group identifier;
- use the current user message as the primary query;
- apply a short timeout and a bounded result count;
- include returned memory in a clearly delimited long-term-memory prompt section;
- label memory as potentially stale contextual evidence;
- never allow memory to override live QuantDinger data or authorization checks.

Real-time market data, account state, positions, orders, broker configuration, strategy status, and backtest results continue to come from QuantDinger's authoritative services.

## Durable Outbox

PostgreSQL stores memory ingestion work with these logical fields:

- outbox ID;
- user ID;
- group ID;
- conversation and message identifiers;
- sanitized episode payload;
- status: `pending`, `processing`, `completed`, or `failed`;
- attempt count;
- next-attempt timestamp;
- last error summary;
- created, updated, and completed timestamps.

A unique constraint on the assistant message ID enforces idempotent enqueueing.

The Celery worker:

1. claims eligible rows without allowing concurrent double processing;
2. checks the user's current memory state;
3. skips ingestion while the user is paused;
4. calls Graphiti MCP;
5. marks success or records a bounded error summary;
6. retries transient failures with exponential backoff;
7. moves permanently exhausted rows to `failed` for operator inspection.

Worker logs include correlation IDs but never episode bodies or secrets.

## Pause and Resume

Long-term memory is enabled by default for newly active users after deployment.

When a user pauses memory:

- Graphiti searches stop immediately;
- new chat turns are not enqueued;
- workers recheck state before delivery and do not ingest queued rows while paused;
- existing PostgreSQL outbox history and Graphiti data remain intact;
- no deletion operation runs.

When the user resumes memory:

- searches resume;
- only chat turns created after resume are enqueued;
- turns produced while paused are not retroactively imported.

The backend exposes authenticated status, pause, and resume operations. It does not expose delete, clear-graph, or delete-episode operations.

## MCP Boundary

The backend uses a focused internal Graphiti MCP client that permits only the tools needed by this integration:

- search facts or nodes for retrieval;
- add an episode for ingestion;
- a non-destructive health or tool-discovery operation.

Graph-clearing and episode-deletion tools are not wrapped or callable from QuantDinger application routes. The Graphiti MCP endpoint is reachable only from the local host and the private Compose network in the development environment.

The client enforces:

- connection and request timeouts;
- bounded response sizes;
- allowed tool names;
- structured error mapping;
- no secret or episode-body logging.

## Failure Handling

- Search timeout or Graphiti outage: omit long-term-memory context and continue the chat request.
- Ingestion outage: leave the outbox item retryable; do not fail the completed chat response.
- Malformed MCP response: reject it, record a sanitized error, and retry only when classified as transient.
- LLM provider throttling: retry asynchronously with exponential backoff.
- Duplicate delivery: resolve through the message idempotency key.
- Pause race: the worker checks memory state immediately before the MCP write.
- Cross-user result: treat as a security failure, discard the result, and emit a high-severity sanitized log event.

## Observability

Operational status reports:

- Graphiti MCP health;
- FalkorDB health;
- memory retrieval latency and failure count;
- pending, processing, completed, and failed outbox counts;
- oldest pending-row age;
- last successful ingestion timestamp.

No metric or log includes full chat text, Graphiti episode bodies, API keys, authorization headers, or provider credentials.

## Testing and Acceptance

### Configuration and Service Tests

- Docker Compose configuration validates successfully.
- Graphiti MCP and FalkorDB become healthy.
- The MCP endpoint completes initialization and tool discovery.
- The Graphiti image version satisfies the selected security floor.
- Host listeners are bound only to `127.0.0.1`.

### Backend Unit Tests

- Group identifiers are stable, deployment-scoped, and do not expose raw user identifiers.
- Sanitization removes structured secrets while retaining normal full chat text.
- Memory prompt injection is bounded and clearly delimited.
- Retrieval failure does not fail chat generation.
- Outbox enqueueing is idempotent.
- Pause prevents search and enqueue.
- Resume does not backfill turns created while paused.
- The MCP client rejects unapproved destructive tool names.

### Integration Tests

- A new completed chat turn reaches `completed` in the outbox.
- A related next turn retrieves the prior episode.
- Two users cannot retrieve one another's memories.
- Stopping Graphiti does not stop chat responses.
- Restarting Graphiti causes pending outbox work to complete.
- Pausing before worker delivery prevents ingestion.
- No deletion endpoint or UI action is available.

## Rollout

1. Add and validate the isolated Graphiti services.
2. Add schema migrations, configuration, MCP client, and unit tests.
3. Add the outbox worker and integration tests.
4. Add retrieval to the AI chat flow behind a development feature flag.
5. Add pause, resume, and status endpoints.
6. Run failure, recovery, isolation, and secret-leak checks.
7. Enable the feature in the local development and test environment.

## Security Decisions

- Pin Graphiti MCP to `v1.0.2` or a reviewed newer release because MCP `v1.0.1` and earlier are affected by a Cypher injection vulnerability.
- Do not expose Graphiti MCP or FalkorDB on non-loopback host interfaces.
- Do not persist model credentials in source control.
- Do not make Graphiti authoritative for trading or financial state.
- Do not expose destructive Graphiti tools through QuantDinger.
- Preserve complete chat text except for structured credential fields.
- Preserve data indefinitely; users may pause or resume use but cannot delete stored memory.
