# Agent Gateway and QuantDinger MCP

## Purpose and boundaries

**代码确认。** The Agent Gateway is the versioned, scoped Flask route surface at `/api/agent/v1`, registered as a blueprint on the existing API application; it is **not a separate process** ([`agent_v1/__init__.py:21-51`](../../backend_api_python/app/routes/agent_v1/__init__.py#L21-L51)). It deliberately has separate machine-token authentication and auditing from the human JWT path ([`agent_v1/__init__.py:7-10`](../../backend_api_python/app/routes/agent_v1/__init__.py#L7-L10), [`agent_auth.py:1-9`](../../backend_api_python/app/utils/agent_auth.py#L1-L9)).

| Human API | Agent Gateway | QuantDinger MCP |
| --- | --- | --- |
| Browser-oriented Flask `/api/...` routes, authenticated with human Bearer/JWT identity ([`auth.py:155-199`](../../backend_api_python/app/utils/auth.py#L155-L199)). | API-process-mounted `/api/agent/v1/...` route surface, authenticated with persisted `qd_agent_...` tokens and per-route capability scopes ([`agent_v1/__init__.py:21-51`](../../backend_api_python/app/routes/agent_v1/__init__.py#L21-L51), [`agent_auth.py:364-443`](../../backend_api_python/app/utils/agent_auth.py#L364-L443)). | External Python MCP server/package that exposes a curated tool surface and delegates HTTP calls to the Agent Gateway; it is an adapter, not another business-logic implementation ([`server.py:1-5`](../../mcp_server/src/quantdinger_mcp/server.py#L1-L5)). |
| Owns human-session and browser compatibility concerns. | Owns agent identity, capability authorization, allowlists, per-token rate limiting, audit, and the stable agent URL/version. | **代码确认。** Owns MCP transport, optional inbound listener authentication, tool-level confirmations, bounded job consumption, and result redaction; upstream authorization remains the Agent Gateway token. MCP redacts ordinary delegated responses plus streamed events/results, and validates network-listener credentials ([`server.py:103-145`](../../mcp_server/src/quantdinger_mcp/server.py#L103-L145), [`server.py:181-191`](../../mcp_server/src/quantdinger_mcp/server.py#L181-L191), [`server.py:453-456`](../../mcp_server/src/quantdinger_mcp/server.py#L453-L456), [`server.py:757-799`](../../mcp_server/src/quantdinger_mcp/server.py#L757-L799)). |

**代码确认。** REST is the canonical interface behind the adapter: the MCP module creates an HTTP client with the Agent Gateway token and tool functions call `/api/agent/v1/...` endpoints ([`server.py:140-162`](../../mcp_server/src/quantdinger_mcp/server.py#L140-L162), [`server.py:235-313`](../../mcp_server/src/quantdinger_mcp/server.py#L235-L313)).

**现有文档确认。** The integration design also describes MCP as additive and REST as the source of truth ([`AI_INTEGRATION_DESIGN.md:169-177`](../agent/AI_INTEGRATION_DESIGN.md#L169-L177)).

**合理推断。** The inspected QuantDinger integration surface contains this MCP implementation under `mcp_server/src/quantdinger_mcp/` and the Agent Gateway under `backend_api_python/app/routes/agent_v1/`; it does not establish a GitNexus or Graphiti integration ([`server.py:1-5`](../../mcp_server/src/quantdinger_mcp/server.py#L1-L5), [`agent_v1/__init__.py:34-51`](../../backend_api_python/app/routes/agent_v1/__init__.py#L34-L51)). GitNexus and Graphiti MCP products should therefore be treated as unrelated to QuantDinger MCP unless a future repository dependency or route explicitly adds one.

**合理推断。** Keeping this distinction prevents an MCP client from being treated as a privileged back door: the adapter changes the client protocol, while Agent Gateway enforcement and the existing service layer remain authoritative.

## Identity and token model

**代码确认。** Gateway credentials must be Bearer tokens with the `qd_agent_` prefix. The gateway hashes the presented token for lookup, checks active status and expiry, then stores the token row and its `user_id` in Flask request context ([`agent_auth.py:165-189`](../../backend_api_python/app/utils/agent_auth.py#L165-L189), [`agent_auth.py:227-250`](../../backend_api_python/app/utils/agent_auth.py#L227-L250), [`agent_auth.py:364-438`](../../backend_api_python/app/utils/agent_auth.py#L364-L438)). Full tokens are generated once while only a prefix and hash are retained ([`agent_auth.py:169-179`](../../backend_api_python/app/utils/agent_auth.py#L169-L179)). Human JWTs and agent tokens are separate pipelines, not interchangeable ([`AI_INTEGRATION_DESIGN.md:110-121`](../agent/AI_INTEGRATION_DESIGN.md#L110-L121)).

**代码确认。** A token has a name, scopes, market and instrument allowlists, `paper_only`, rate limit, status, and optional expiry in `qd_agent_tokens` ([`agent_auth.py:63-80`](../../backend_api_python/app/utils/agent_auth.py#L63-L80)). Self-service issuance excludes credential scope `C`; issuing a live-eligible `T` token requires explicit risk acknowledgement ([`agent_token_service.py:102-145`](../../backend_api_python/app/services/agent_token_service.py#L102-L145)).

**代码确认。** QuantDinger MCP can have two different credentials: `QUANTDINGER_AGENT_TOKEN` authenticates its upstream calls to the gateway, while `QUANTDINGER_MCP_AUTH_TOKEN` protects an inbound network MCP listener. The server rejects a short inbound token and rejects using the same value for both ([`server.py:103-145`](../../mcp_server/src/quantdinger_mcp/server.py#L103-L145), [`server.py:757-790`](../../mcp_server/src/quantdinger_mcp/server.py#L757-L790)). Do not expose either value in prompts, logs, documentation examples, or tool arguments.

## Capability and risk classes

**代码确认。** The gateway defines `R` (read), `W` (workspace write), `B` (backtest/simulation), `N` (notifications/miscellaneous side effects), `C` (credentials), and `T` (trading/capital); `agent_required(scope)` rejects an ungranted scope before the route runs ([`agent_auth.py:34-41`](../../backend_api_python/app/utils/agent_auth.py#L34-L41), [`agent_auth.py:364-413`](../../backend_api_python/app/utils/agent_auth.py#L364-L413)).

**现有文档确认。** The capability catalogue assigns `C` to credentials and `T` to trading/capital, both denied by default for new tokens, while `R`, `W`, `B`, and `N` have the stated lower-risk meanings ([`AI_INTEGRATION_DESIGN.md:45-60`](../agent/AI_INTEGRATION_DESIGN.md#L45-L60)).

**待确认。** The design draft says every endpoint or MCP tool should have exactly one class, but this document does not infer a complete, current tool-to-class inventory from tool prose alone. Route decorators and the published agent contract are the acceptance evidence for a newly added capability.

## Endpoint organization

**代码确认。** The gateway registers focused route modules for health, markets, strategies, strategy sources, backtests, portfolio, runtime, quick trading, jobs, indicators, administration, and self-service token/audit access under the one `/api/agent/v1` prefix ([`agent_v1/__init__.py:34-51`](../../backend_api_python/app/routes/agent_v1/__init__.py#L34-L51)). The public liveness endpoint is exceptional; normal job reads are `R`-scope and tenant-scoped ([`health.py:16-47`](../../backend_api_python/app/routes/agent_v1/health.py#L16-L47), [`jobs.py:21-38`](../../backend_api_python/app/routes/agent_v1/jobs.py#L21-L38)).

**代码确认.** Current examples include `B`-scope `POST /backtest/run`, `T`-scope `POST /quick-trade/orders`, and `R`-scope job polling/SSE; the route decorators are the authoritative current mapping ([`backtests.py:167-197`](../../backend_api_python/app/routes/agent_v1/backtests.py#L167-L197), [`quick_trade.py:319-409`](../../backend_api_python/app/routes/agent_v1/quick_trade.py#L319-L409), [`jobs.py:21-48`](../../backend_api_python/app/routes/agent_v1/jobs.py#L21-L48)).

**待确认。** `AI_INTEGRATION_DESIGN.md` labels its endpoint table as illustrative contract sketches rather than committed routes ([`AI_INTEGRATION_DESIGN.md:125-127`](../agent/AI_INTEGRATION_DESIGN.md#L125-L127)). Treat the route modules and `docs/agent/agent-openapi.json` as current behavior; preserve the design document as historical/design context, not endpoint proof.

## Job lifecycle and progress

**代码确认 — verified end-to-end flow.** MCP `submit_backtest` validates and forwards a request with an optional `Idempotency-Key` to `POST /api/agent/v1/backtest/run` ([`server.py:656-684`](../../mcp_server/src/quantdinger_mcp/server.py#L656-L684)). The gateway requires `B`, validates the compiled strategy manifest against token market/instrument allowlists, returns an existing same-token/same-kind job for an idempotent replay, and otherwise calls `submit_job()` with the request user id ([`backtests.py:36-112`](../../backend_api_python/app/routes/agent_v1/backtests.py#L36-L112), [`backtests.py:167-197`](../../backend_api_python/app/routes/agent_v1/backtests.py#L167-L197)). The client can then poll `GET /jobs/{id}` or consume `GET /jobs/{id}/stream`; both are constrained to the caller's `user_id` ([`jobs.py:31-105`](../../backend_api_python/app/routes/agent_v1/jobs.py#L31-L105)).

```mermaid
sequenceDiagram
    participant C as MCP client
    participant M as QuantDinger MCP server
    participant G as Agent Gateway in API process
    participant S as Backtest service/job runner
    participant D as qd_agent_jobs

    C->>M: submit_backtest(code, idempotency_key)
    M->>G: POST /api/agent/v1/backtest/run (Agent token)
    G->>G: verify B scope, allowlists, rate limit, audit
    G->>D: find duplicate or persist queued job
    G->>S: submit job runner
    G-->>M: 202 job_id (or idempotent replay)
    M-->>C: job_id
    C->>M: get_job / wait_for_job / stream_job_until_done
    M->>G: tenant-scoped job read or SSE
    G->>D: status, progress, result, or error
    G-->>M: job snapshot/SSE frames
    M-->>C: bounded tool result
```

**代码确认。** Job rows retain the requesting user, agent token, kind, status, request/result/error/progress, timestamps, and an idempotency key; a uniqueness index covers `(agent_token_id, kind, idempotency_key)` when a key exists ([`agent_auth.py:82-101`](../../backend_api_python/app/utils/agent_auth.py#L82-L101)). Gateway job SSE starts with a snapshot, produces progress/ping/result frames, supports resumption using `since` or `Last-Event-ID`, and closes after a terminal result ([`jobs.py:46-115`](../../backend_api_python/app/routes/agent_v1/jobs.py#L46-L115)). MCP polling and streaming add finite time/event bounds ([`server.py:416-457`](../../mcp_server/src/quantdinger_mcp/server.py#L416-L457), [`security.py:90-164`](../../mcp_server/src/quantdinger_mcp/security.py#L90-L164)).

**代码确认。** `with_idempotency()` is intended for writeful `W`/`B`/`T` routes, but the inspected current routes demonstrably apply it to backtests and quick orders; do not claim all workspace writes currently enforce it without route-level evidence ([`agent_auth.py:446-480`](../../backend_api_python/app/utils/agent_auth.py#L446-L480), [`backtests.py:179-196`](../../backend_api_python/app/routes/agent_v1/backtests.py#L179-L196), [`quick_trade.py:364-407`](../../backend_api_python/app/routes/agent_v1/quick_trade.py#L364-L407)).

## MCP as an adapter

**代码确认。** `MCP_TOOL_NAMES` is an explicit tool registry (currently 34 names), and the MCP tests verify that every listed name resolves to an exported tool ([`server.py:30-66`](../../mcp_server/src/quantdinger_mcp/server.py#L30-L66), [`test_security_and_tools.py:29-33`](../../mcp_server/tests/test_security_and_tools.py#L29-L33)). The tools are HTTP delegates, for example market reads, identity discovery, job operations, and source/backtest functions ([`server.py:235-313`](../../mcp_server/src/quantdinger_mcp/server.py#L235-L313), [`server.py:656-716`](../../mcp_server/src/quantdinger_mcp/server.py#L656-L716)).

**代码确认。** The adapter does add client-side safety rails: it requires explicit confirmation before stopping a strategy, placing an order, restoring a source version, or cancelling open paper orders; a live-capable token needs a second live-trading confirmation before an MCP quick order is sent ([`server.py:316-397`](../../mcp_server/src/quantdinger_mcp/server.py#L316-L397), [`server.py:640-650`](../../mcp_server/src/quantdinger_mcp/server.py#L640-L650), [`server.py:702-716`](../../mcp_server/src/quantdinger_mcp/server.py#L702-L716)). These checks complement, but do not replace, gateway authorization and server-side trade gates.

**代码确认。** For network MCP transports, unauthenticated non-loopback listeners are refused unless the operator explicitly enables the documented insecure exception; loopback and stdio have different exposure assumptions ([`server.py:719-790`](../../mcp_server/src/quantdinger_mcp/server.py#L719-L790)).

## Trading safety gates

**代码确认。** Agent quick orders require `T`, validate market/instrument allowlists and order fields, and are paper-only by default. Live routing needs **both** a token with `paper_only=false` and the API-process deployment flag `AGENT_LIVE_TRADING_ENABLED`; otherwise a live-capable request receives 501 rather than silently becoming paper trading ([`quick_trade.py:1-10`](../../backend_api_python/app/routes/agent_v1/quick_trade.py#L1-L10), [`quick_trade.py:319-409`](../../backend_api_python/app/routes/agent_v1/quick_trade.py#L319-L409), [`test_agent_current_contract.py:73-99`](../../backend_api_python/tests/test_agent_current_contract.py#L73-L99)).

**代码确认。** Paper orders are recorded separately with the agent token id and caller user id; the agent kill switch cancels only the caller's still-open paper orders. The source explicitly says cancelling live exchange orders requires the separately audited human-admin path ([`agent_auth.py:120-138`](../../backend_api_python/app/utils/agent_auth.py#L120-L138), [`quick_trade.py:412-430`](../../backend_api_python/app/routes/agent_v1/quick_trade.py#L412-L430)).

**现有文档确认.** The quickstart requires a live-capable token, server enablement, a credential reference, and explicit MCP confirmation for live execution ([`AGENT_QUICKSTART.md:76-80`](../agent/AGENT_QUICKSTART.md#L76-L80)). **待确认.** Per-order/per-day notional ceilings and a global live-order cancellation mechanism are design expectations, not verified current gateway controls; do not represent them as implemented ([`AI_INTEGRATION_DESIGN.md:181-195`](../agent/AI_INTEGRATION_DESIGN.md#L181-L195)).

## Multi-tenancy and audit

**代码确认。** The current isolation key is the agent token's `user_id`: it is placed in request context after authentication, and job reads query by both `job_id` and `user_id` ([`agent_auth.py:415-438`](../../backend_api_python/app/utils/agent_auth.py#L415-L438), [`agent_jobs.py:388-403`](../../backend_api_python/app/utils/agent_jobs.py#L388-L403)). Token, job, audit, and paper-order rows all retain a user relationship ([`agent_auth.py:63-138`](../../backend_api_python/app/utils/agent_auth.py#L63-L138)).

**代码确认。** Every decorated request, including authorization denials, attempts to create an audit record containing user/token/name, route, method, scope, status, idempotency key, redacted request/response summaries, and duration ([`agent_auth.py:316-354`](../../backend_api_python/app/utils/agent_auth.py#L316-L354), [`agent_auth.py:364-438`](../../backend_api_python/app/utils/agent_auth.py#L364-L438)). Redaction of common secret keys is tested ([`test_agent_security.py:42-54`](../../backend_api_python/tests/test_agent_security.py#L42-L54)).

**待确认。** The inspected code establishes user-scoped enforcement but not a separately modelled tenant entity or a complete cross-route isolation proof. New object routes must pass the authenticated user id to their service/query and include cross-user denial tests.

## Failure handling and limits

**代码确认。** The gateway returns machine-readable errors for missing/malformed/unknown/inactive/expired tokens (401), missing scopes (403), and exceeded per-token in-process request rate limits (429 with `retriable: true`) ([`agent_auth.py:359-413`](../../backend_api_python/app/utils/agent_auth.py#L359-L413)). MCP turns upstream timeouts into retriable 504 results and connection failures into retriable 503 results ([`server.py:160-178`](../../mcp_server/src/quantdinger_mcp/server.py#L160-L178)).

**代码确认。** Audit persistence failure is logged and swallowed by `_audit`, so it does not itself change the endpoint result ([`agent_auth.py:316-354`](../../backend_api_python/app/utils/agent_auth.py#L316-L354)). **合理推断。** Operators should treat audit-store availability as an observability risk rather than evidence that an unrecorded request was denied.

**待确认。** The per-token rate limiter is process-local, and the inspected sources do not establish a distributed quota, a global concurrent-job limit, or a retry policy for every write. Clients should reuse the same idempotency key only when retrying the same logical `B` or `T` operation, rather than inventing a new request after an ambiguous network failure.

## Why REST remains the source of truth

**代码确认。** Route registration, agent-token enforcement, data validation, job ownership, audit, and live-trading enforcement all execute at the Agent Gateway, while MCP merely issues HTTP requests using its configured upstream token ([`agent_v1/__init__.py:34-51`](../../backend_api_python/app/routes/agent_v1/__init__.py#L34-L51), [`agent_auth.py:364-443`](../../backend_api_python/app/utils/agent_auth.py#L364-L443), [`server.py:140-162`](../../mcp_server/src/quantdinger_mcp/server.py#L140-L162)).

**现有文档确认。** MCP setup explicitly calls the server a wrapper and keeps REST as source of truth ([`MCP_SETUP.md:1-3`](../agent/MCP_SETUP.md#L1-L3)). **合理推断。** New automation should therefore land as a scoped REST capability first; exposing a stable MCP tool afterward avoids duplicating authorization, persistence, risk controls, and API semantics.

## Adding an Agent capability

1. **合理推断。** Add the REST route to the appropriate `backend_api_python/app/routes/agent_v1/` module and ensure it is imported and mounted by `agent_v1/__init__.py`; the gateway is part of the API process ([`agent_v1/__init__.py:34-51`](../../backend_api_python/app/routes/agent_v1/__init__.py#L34-L51)).
2. **现有文档确认.** Declare exactly one risk class and select least privilege (`R`, `W`, `B`, `N`, `C`, or `T`) before adding a tool ([`AI_INTEGRATION_DESIGN.md:45-58`](../agent/AI_INTEGRATION_DESIGN.md#L45-L58)).
3. **合理推断。** Enforce the matching scope with `agent_required`, derive ownership from `current_user_id()`, and apply market/instrument allowlists where the capability accesses markets or instruments ([`agent_auth.py:364-443`](../../backend_api_python/app/utils/agent_auth.py#L364-L443), [`backtests.py:76-110`](../../backend_api_python/app/routes/agent_v1/backtests.py#L76-L110)).
4. **合理推断.** Define and validate a narrow request/response schema; make the endpoint's error envelope, asynchronous behavior, and pagination/stream semantics explicit in the agent contract.
5. **合理推断。** For an operation that creates work or changes state, add and test idempotency before allowing retries. **代码确认。** Current `B` and `T` examples use `Idempotency-Key` and durable job records ([`agent_auth.py:446-480`](../../backend_api_python/app/utils/agent_auth.py#L446-L480), [`backtests.py:179-196`](../../backend_api_python/app/routes/agent_v1/backtests.py#L179-L196)).
6. **合理推断。** Preserve audit coverage and redaction; do not accept, log, or return secret material ([`agent_auth.py:269-354`](../../backend_api_python/app/utils/agent_auth.py#L269-L354), [`test_agent_security.py:15-54`](../../backend_api_python/tests/test_agent_security.py#L15-L54)).
7. **合理推断.** Add focused tests for token/scope denial, cross-user ownership denial, invalid input, successful behavior, idempotent replay, and relevant `T` safety gates. Update `docs/agent/agent-openapi.json`, this boundary document where applicable, and MCP tool documentation only after the REST contract exists.
8. **合理推断。** If adding a QuantDinger MCP tool, delegate to the Agent Gateway instead of recreating service logic; include any client-side confirmation and bounded wait/stream behavior appropriate to its risk ([`server.py:316-397`](../../mcp_server/src/quantdinger_mcp/server.py#L316-L397), [`server.py:416-457`](../../mcp_server/src/quantdinger_mcp/server.py#L416-L457)).

## Tests and evidence

| Evidence | What it verifies | 证据状态 |
| --- | --- | --- |
| [`backend_api_python/tests/test_agent_current_contract.py:42-112`](../../backend_api_python/tests/test_agent_current_contract.py#L42-L112) | Backtest date/allowlist validation, rejection of restricted dynamic universe, and that a live-capable token is denied when the server flag is absent. | 代码确认 |
| [`backend_api_python/tests/test_agent_security.py:15-62`](../../backend_api_python/tests/test_agent_security.py#L15-L62) | Gateway audit and agent response redaction plus indicator code-size limits. | 代码确认 |
| [`mcp_server/tests/test_security_and_tools.py:29-171`](../../mcp_server/tests/test_security_and_tools.py#L29-L171) | MCP registry completeness, gateway endpoint delegation, confirmations, and forwarding of backtest idempotency keys. | 代码确认 |
| [`docs/agent/AGENT_QUICKSTART.md:1-80`](../agent/AGENT_QUICKSTART.md#L1-L80) and [`docs/agent/MCP_SETUP.md:1-56`](../agent/MCP_SETUP.md#L1-L56) | Operator-oriented, existing documentation for token handling, jobs, MCP setup, listener authentication, and safe workflow. | 现有文档确认 |

**待确认。** These tests and sources validate selected boundary behavior; they are not proof of production deployment topology, a complete global quota system, or exhaustive end-to-end live exchange execution coverage.
