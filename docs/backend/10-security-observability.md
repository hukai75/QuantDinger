# Security and Observability

## Purpose and shared responsibility

**代码确认。** Security and observability are cross-cutting responsibilities rather than one gateway or service. The HTTP application installs request correlation and metrics before registering routes; Human API routes use the human JWT decorators, while `/api/agent/v1` uses a separate Agent-token decorator with scopes, limits, and audit ([`app/__init__.py:127-153`](../../backend_api_python/app/__init__.py#L127-L153), [`app/utils/auth.py:155-246`](../../backend_api_python/app/utils/auth.py#L155-L246), [`app/utils/agent_auth.py:364-443`](../../backend_api_python/app/utils/agent_auth.py#L364-L443)).

Evidence labels used here are **代码确认** for current-branch implementation, **现有文档确认** for an existing repository contract, **合理推断** for a consequence of verified behavior, and **待确认** for a policy or property not established by the inspected evidence.

| Owner | Current responsibility | Boundary |
| --- | --- | --- |
| Routes and OpenAPI schemas | Parse typed HTTP input, select the authentication/capability decorator, and map domain failures to HTTP. | **现有文档确认。** Routes do not own reusable workflows, exchange-specific logic, or long-running execution ([`docs/architecture/MODULE_BOUNDARIES.md:6-19`](../architecture/MODULE_BOUNDARIES.md#L6-L19)). |
| Identity helpers | Human JWT verification and role context; separate Agent token hashing, scope checks, allowlists, throttling, and audit context. | **代码确认。** The two token types are not interchangeable ([`07-users-auth-and-tenancy.md:27-53`](07-users-auth-and-tenancy.md#jwt-and-token-version-model), [`02-agent-gateway-and-mcp.md:20-34`](02-agent-gateway-and-mcp.md#identity-and-token-model)). |
| Domain services and repositories | Object ownership, validation, state transitions, idempotency, reconciliation, credential use, and durable records. | **代码确认。** A role/scope check alone does not add a `user_id` predicate or make an external side effect exactly once ([`07-users-auth-and-tenancy.md:35-63`](07-users-auth-and-tenancy.md#authorization-decorators-and-permissions), [`06-trading-adapters.md:145-157`](06-trading-adapters.md#idempotency-and-irreversible-actions)). |
| Observability modules and logger | Request IDs, HTTP metrics, runtime gauges, process-role/request context in JSON logs, and health endpoints. | **代码确认。** These modules observe current behavior; they do not authorize it or perform recovery ([`app/observability/http.py:18-56`](../../backend_api_python/app/observability/http.py#L18-L56), [`app/observability/metrics.py:18-135`](../../backend_api_python/app/observability/metrics.py#L18-L135)). |
| Runtime and deployment operators | Supply keys, restrict diagnostics endpoints, preserve process/store separation, collect logs/metrics, alert, back up, and run incident recovery. | **待确认。** Alert routing, retention, RTO/RPO, backup verification, and incident runbooks are not defined by the inspected source. |

The following is the verified request-security/observation flow. Agent audit is attempted by explicit success, denial, and caught route-exception branches after token lookup; schema/token lookup failures can prevent those branches from being reached. Human security events are emitted only by the authentication flows that call `SecurityService.log_security_event()`.

```mermaid
sequenceDiagram
    participant C as HTTP client
    participant O as HTTP observability
    participant A as Human or Agent auth
    participant R as Route and input guards
    participant S as Service or worker handoff
    participant P as PostgreSQL and domain records
    C->>O: request with optional X-Request-ID
    O->>O: validate/generate request ID; increment in-progress
    O->>A: correlated request
    alt Human API
        A->>A: verify signature/expiry; conditionally check version; trust role claim
    else Agent Gateway
        A->>A: hash lookup; status/expiry/scope/rate checks
        A->>A: set g.agent_user_id and token policy
    end
    A->>R: authenticated context
    R->>R: schema, allowlist, size, ownership, and risk checks
    R->>S: bounded call or durable handoff
    S->>P: domain state, audit/security event, job/command evidence
    S-->>O: response or accepted durable work
    O->>O: count status/duration; attach X-Request-ID
    O-->>C: correlated response
```

## Authentication and authorization layers

**代码确认 — Human identity.** Human JWTs are HS256-signed, expire after seven days, and can carry user id, subject, role, and token version. Verification always checks signature/expiry, but compares the persisted token version only when both `user_id` and `token_version` claims are present. `login_required` then copies the JWT's `role` claim into `g.user_role`; it does not reload the current database role or account status ([`app/utils/auth.py:47-142`](../../backend_api_python/app/utils/auth.py#L47-L142), [`app/utils/auth.py:155-246`](../../backend_api_python/app/utils/auth.py#L155-L246)).

**代码确认 — Human-token freshness limit.** Interactive login increments the stored version before issuing a new token, so older versioned tokens fail after another successful login. Administrative role/status updates and password resets update their fields without incrementing `token_version`; a previously issued JWT can therefore retain stale role or active-status authority until another version bump or expiry ([`app/services/auth_session.py:87-103`](../../backend_api_python/app/services/auth_session.py#L87-L103), [`app/services/user_service.py:828-870`](../../backend_api_python/app/services/user_service.py#L828-L870), [`app/services/user_service.py:902-926`](../../backend_api_python/app/services/user_service.py#L902-L926)). Tokens missing either freshness claim bypass the persisted-version comparison. This is current behavior, not a confirmed revocation policy.

**代码确认 — Agent identity.** Agent credentials use the `qd_agent_` prefix, are stored as hashes, and are checked for active status, expiry, scope, and a per-token rate limit. The resulting context includes the accountable `user_id`, token policy, market/instrument allowlists, and `paper_only` state ([`app/utils/agent_auth.py:165-250`](../../backend_api_python/app/utils/agent_auth.py#L165-L250), [`app/utils/agent_auth.py:364-417`](../../backend_api_python/app/utils/agent_auth.py#L364-L417)). Credential scope is excluded from self-service issuance, and live-eligible trading tokens require explicit acknowledgement ([`app/services/agent_token_service.py:102-145`](../../backend_api_python/app/services/agent_token_service.py#L102-L145)).

**代码确认 — authorization and ownership.** Roles, permissions, and Agent scopes answer whether an identity may attempt a capability. Owned-resource services must separately include the authenticated user id in reads and writes. Strategies and Agent jobs demonstrate that pattern; administrative Human routes deliberately allow cross-user operations only after an admin-role check ([`07-users-auth-and-tenancy.md:35-63`](07-users-auth-and-tenancy.md#authorization-decorators-and-permissions), [`02-agent-gateway-and-mcp.md:90-104`](02-agent-gateway-and-mcp.md#multi-tenancy-and-audit)).

**待确认。** The current context has no distinct `tenant_id`, automatic row-level tenant middleware, or complete proof that every legacy route applies ownership. Current isolation is user-scoped and capability-specific; every new owned object needs an owner-derived query and a cross-user denial test.

## Input, resource, and execution guards

| Layer | Verified control | Limitation |
| --- | --- | --- |
| HTTP contract | Typed high-risk request schemas cover authentication, strategy lifecycle, credentials, billing, and quick-trade mutations; malformed Human login receives the standard validation envelope ([`tests/test_high_risk_api_contracts.py:12-49`](../../backend_api_python/tests/test_high_risk_api_contracts.py#L12-L49)). | **代码确认。** Typed input establishes shape, not identity, ownership, entitlement, or safe external execution. |
| Agent payload | Agent routes use field allowlists, market/instrument policy, positive-value checks, and a 512 KiB source limit ([`app/routes/agent_v1/_security.py:6-33`](../../backend_api_python/app/routes/agent_v1/_security.py#L6-L33), [`app/routes/agent_v1/quick_trade.py:330-363`](../../backend_api_python/app/routes/agent_v1/quick_trade.py#L330-L363)). | **代码确认。** Each new route must opt into the relevant checks; they are not universal middleware. |
| Authored Python | Strategy/indicator compilation calls static regex/AST validation, a reduced builtin set, and a timeout before accepting executable source ([`app/utils/safe_exec.py:293-329`](../../backend_api_python/app/utils/safe_exec.py#L293-L329), [`app/utils/safe_exec.py:511-696`](../../backend_api_python/app/utils/safe_exec.py#L511-L696)). | **代码确认 — current limitation.** The active `safe_exec_with_validation()` path executes in the current process. A subprocess helper exists, but the inspected strategy compiler calls the same-process path; static validation and asynchronous exception timeout are not an OS sandbox ([`app/services/strategy_v2/contract.py:176-208`](../../backend_api_python/app/services/strategy_v2/contract.py#L176-L208), [`app/utils/safe_exec.py:244-290`](../../backend_api_python/app/utils/safe_exec.py#L244-L290)). |
| Read-load guard | `guarded_cached()` coalesces same-key work, caps concurrent work per namespace, applies a timeout, and can serve stale cache; overload without stale data returns 429 and timeout returns 504 ([`app/utils/request_guard.py:55-132`](../../backend_api_python/app/utils/request_guard.py#L55-L132)). | **代码确认。** Executor, in-flight map, and semaphores are process-local and only protect call sites that use the helper. |
| Resource breaker | Market-data and exchange paths can detect file-descriptor exhaustion, open a process-wide cooldown, fail fast, and emit a throttled error ([`app/utils/resource_guard.py:28-92`](../../backend_api_python/app/utils/resource_guard.py#L28-L92), [`app/data_sources/factory.py:235-255`](../../backend_api_python/app/data_sources/factory.py#L235-L255)). | **代码确认。** The breaker is process-local and specialized to file descriptors; it is not a global capacity or dependency circuit breaker. |
| Irreversible execution | Agent live trading requires scope `T`, a non-paper token, the server kill switch, market/instrument policy, valid input, and credential ownership. Strategy execution additionally uses durable intent/pending records and risk checks ([`app/routes/agent_v1/quick_trade.py:1-10`](../../backend_api_python/app/routes/agent_v1/quick_trade.py#L1-L10), [`app/routes/agent_v1/quick_trade.py:359-397`](../../backend_api_python/app/routes/agent_v1/quick_trade.py#L359-L397), [`06-trading-adapters.md:38-57`](06-trading-adapters.md#order-normalization)). | **合理推断。** Confirmation and kill switches reduce accidental execution; they do not resolve an ambiguous venue acknowledgement or provide exactly-once trading. |

## Secrets and redaction

**代码确认.** Persisted exchange/broker credentials are Fernet-encrypted. Encryption prefers `CREDENTIAL_ENCRYPTION_KEY`; legacy ciphertext can still be read through `SECRET_KEY`, and decryption fails closed when neither configured key matches ([`app/utils/credential_crypto.py:18-80`](../../backend_api_python/app/utils/credential_crypto.py#L18-L80), [`tests/test_credential_crypto.py:4-21`](../../backend_api_python/tests/test_credential_crypto.py#L4-L21)). User-owned credential lookup includes both credential id and user id, and strategy payloads should retain only a credential reference rather than inline secrets ([`06-trading-adapters.md:22-37`](06-trading-adapters.md#credentials-and-broker-sessions), [`tests/test_strategy_secret_handling.py:8-42`](../../backend_api_python/tests/test_strategy_secret_handling.py#L8-L42)).

**代码确认.** Full Agent tokens are shown once; the database retains a prefix and SHA-256 hash. Agent audit recursively masks common secret-key variants and bounds collection depth/list/string size. Agent strategy responses, exchange configuration logs, pending-order responses, and runtime-fill raw data have additional domain-specific redaction ([`app/utils/agent_auth.py:169-179`](../../backend_api_python/app/utils/agent_auth.py#L169-L179), [`app/utils/agent_auth.py:269-347`](../../backend_api_python/app/utils/agent_auth.py#L269-L347), [`06-trading-adapters.md:22-37`](06-trading-adapters.md#credentials-and-broker-sessions)).

**代码确认 — limitations.**

- `JsonFormatter` structures fields but performs no generic value redaction; callers must not log tokens, decrypted credential maps, passwords, or unredacted upstream payloads ([`app/utils/logger.py:14-27`](../../backend_api_python/app/utils/logger.py#L14-L27)).
- `SecurityService.log_security_event()` serializes caller-supplied details without applying the Agent redactor. Human security-event callers must keep secrets out of `details` ([`app/services/security_service.py:334-365`](../../backend_api_python/app/services/security_service.py#L334-L365)).
- The configuration has a built-in bootstrap administrator password fallback. When `qd_users` is empty, API/legacy database bootstrap creates an email-verified, active `admin` using the configured identity and password; the built-in value is intentionally not reproduced here ([`app/config/settings.py:31-36`](../../backend_api_python/app/config/settings.py#L31-L36), [`app/services/user_service.py:1107-1139`](../../backend_api_python/app/services/user_service.py#L1107-L1139)). Detection of the built-in password sets `must_change_initial_password` in user info, but login issues the token before returning that flag and no inspected authorization guard enforces it ([`app/services/user_service.py:457-493`](../../backend_api_python/app/services/user_service.py#L457-L493), [`app/services/auth_session.py:71-103`](../../backend_api_python/app/services/auth_session.py#L71-L103), [`app/routes/auth.py:265-292`](../../backend_api_python/app/routes/auth.py#L265-L292)).
- `Config.SECRET_KEY` has a development placeholder fallback. JWT setup warns when the key is short, while trading/scheduler health rejects an absent/default session key only when a dedicated credential key is also absent; this is not a universal API startup rejection ([`app/config/settings.py:24-29`](../../backend_api_python/app/config/settings.py#L24-L29), [`app/utils/auth.py:24-44`](../../backend_api_python/app/utils/auth.py#L24-L44), [`app/commands/worker_health.py:18-22`](../../backend_api_python/app/commands/worker_health.py#L18-L22)).
- Password hashing prefers bcrypt but falls back to salted SHA-256 if bcrypt cannot be imported; the service logs that the fallback is less secure ([`app/services/user_service.py:20-26`](../../backend_api_python/app/services/user_service.py#L20-L26), [`app/services/user_service.py:498-528`](../../backend_api_python/app/services/user_service.py#L498-L528)).
- The Agent decorator returns raw caught route-exception text in the response `details`; live Agent Quick Trade independently does the same for caught execution exceptions. These strings receive no generic response redaction and can disclose URLs, payload fragments, or credential-bearing upstream error text ([`app/utils/agent_auth.py:418-423`](../../backend_api_python/app/utils/agent_auth.py#L418-L423), [`app/routes/agent_v1/quick_trade.py:381-388`](../../backend_api_python/app/routes/agent_v1/quick_trade.py#L381-L388), [`app/routes/agent_v1/_helpers.py:27-34`](../../backend_api_python/app/routes/agent_v1/_helpers.py#L27-L34)).

**合理推断.** Redaction is a last-mile disclosure control, not permission to pass secrets through extra layers. Prefer references, minimize decrypted lifetime, and review every persistence/logging boundary when adding a credential-bearing workflow.

## Rate limits and abuse prevention

| Surface | Current control | Failure and scope |
| --- | --- | --- |
| Human login | PostgreSQL-backed failed-attempt records enforce configurable IP and account windows/blocks; success clears relevant attempts. Turnstile or short-lived IP-bound clearance can precede login when configured ([`app/services/security_service.py:185-327`](../../backend_api_python/app/services/security_service.py#L185-L327)). | **代码确认.** Block lookup errors return not blocked. Turnstile is disabled when keys are absent/placeholders and fails closed when the configured external verification call errors ([`app/services/security_service.py:45-70`](../../backend_api_python/app/services/security_service.py#L45-L70), [`app/services/security_service.py:108-152`](../../backend_api_python/app/services/security_service.py#L108-L152)). |
| Client-IP attribution | Authentication helpers use the first `X-Forwarded-For` value when present, otherwise `X-Real-IP`, then `remote_addr` ([`app/services/auth_session.py:57-63`](../../backend_api_python/app/services/auth_session.py#L57-L63)). | **代码确认 — trust limitation.** The application accepts these headers without verifying a trusted proxy. If an upstream proxy appends rather than replaces/sanitizes `X-Forwarded-For`, a client-supplied first value can control the IP used for Turnstile binding, per-IP limits, login/security records, MFA context, and notifications. Trusted-proxy stripping/normalization is a deployment responsibility until application policy is defined. |
| Verification code | Per-email cooldown and per-IP hourly count query `qd_verification_codes` ([`app/services/security_service.py:371-413`](../../backend_api_python/app/services/security_service.py#L371-L413)). | **代码确认.** Database errors explicitly fail open. |
| Agent Gateway | Each token row carries `rate_limit_per_min`; the decorator returns retriable 429 when its rolling minute bucket is full ([`app/utils/agent_auth.py:206-222`](../../backend_api_python/app/utils/agent_auth.py#L206-L222), [`app/utils/agent_auth.py:409-413`](../../backend_api_python/app/utils/agent_auth.py#L409-L413)). | **代码确认.** Buckets are in process memory, so limits are neither shared across API workers nor durable across restart. |
| Expensive reads | Selected market, dashboard, quick-trade read, and notification call sites use singleflight, namespace concurrency, timeout, and stale-cache fallback ([`app/utils/request_guard.py:55-132`](../../backend_api_python/app/utils/request_guard.py#L55-L132)). | **代码确认.** This is per-process load shedding, not a client quota or a global HTTP rate limiter. |

**待确认.** No inspected source establishes a distributed Agent quota, global Human API rate limit, concurrent-Agent-job admission limit, or alert threshold for sustained 429/503 responses. Those policies require explicit capacity and abuse objectives.

## Audit and security events

**代码确认.** Human authentication flows selectively call `SecurityService.log_security_event()` to append action, optional user, IP, user agent, and JSON details to `qd_security_logs`. Login attempts and verification codes are separate operational records with cleanup behavior ([`app/services/security_service.py:203-365`](../../backend_api_python/app/services/security_service.py#L203-L365), [`app/services/security_service.py:450-485`](../../backend_api_python/app/services/security_service.py#L450-L485)).

**代码确认.** Explicit branches in `agent_required()` attempt to write `qd_agent_audit` for missing/malformed/unknown/inactive/expired tokens, missing scope, rate denial, caught route exceptions, and normal route responses. The row includes route, method, scope, status, idempotency key, redacted request/response summaries, duration, and token/user metadata where known ([`app/utils/agent_auth.py:316-354`](../../backend_api_python/app/utils/agent_auth.py#L316-L354), [`app/utils/agent_auth.py:364-438`](../../backend_api_python/app/utils/agent_auth.py#L364-L438)).

**代码确认 — failure semantics.** `_ensure_schema()` and token lookup run before the decorator's normal route `try`/audit completion path; in particular, an unhandled token-lookup database failure can exit before an audit attempt. Human security-event and Agent-audit insert failures are logged but do not fail the protected operation. A missing audit row therefore does not prove a request was rejected or absent ([`app/utils/agent_auth.py:375-384`](../../backend_api_python/app/utils/agent_auth.py#L375-L384), [`app/services/security_service.py:354-365`](../../backend_api_python/app/services/security_service.py#L354-L365), [`app/utils/agent_auth.py:351-354`](../../backend_api_python/app/utils/agent_auth.py#L351-L354)).

**代码确认.** Trading orders/fills/commands, worker heartbeats, billing ledgers, payment orders, and reconciliation logs provide domain evidence, but they are distinct mutable/append-oriented records rather than one cryptographically immutable end-to-end audit stream ([`06-trading-adapters.md:102-157`](06-trading-adapters.md#external-ids-fills-and-local-records), [`08-billing-and-entitlements.md:89-97`](08-billing-and-entitlements.md#failure-expiry-and-reconciliation)).

**待确认.** Audit retention, tamper-evidence, access review, export, compliance classification, clock synchronization, and fail-closed requirements are not established. An owner must define them before audit completeness is treated as a control objective.

## Request context and structured logging

**代码确认.** HTTP middleware preserves an incoming `X-Request-ID` only when it matches `[A-Za-z0-9._:-]{1,128}`; otherwise it generates a 32-character UUID hex value. The id is stored in Flask `g` and a `ContextVar`, returned in the response, and reset during teardown ([`app/observability/http.py:15-56`](../../backend_api_python/app/observability/http.py#L15-L56)).

**代码确认.** With `LOG_FORMAT=json`, each record contains UTC timestamp, level, logger name, message, `QD_PROCESS_ROLE`, request id, and formatted exception when present. The default format is text. Logger setup adds console output and a per-role rotating UTF-8 file with configurable size and backup count; noisy loggers receive explicit levels ([`app/utils/logger.py:14-78`](../../backend_api_python/app/utils/logger.py#L14-L78)).

**代码确认 — scope.** HTTP correlation is installed only when routes are registered. Worker/Celery logs still include process role but normally have an empty request id, and the inspected Agent job/strategy command handoffs do not persist or restore the originating HTTP request id ([`app/__init__.py:134-152`](../../backend_api_python/app/__init__.py#L134-L152), [`app/observability/context.py:1-6`](../../backend_api_python/app/observability/context.py#L1-L6)).

**合理推断.** Durable job id, command id, strategy/run id, external order id, payment order id, and user/token id are the useful cross-process correlation keys. A new asynchronous handoff should log its durable identifier at acceptance and execution without copying secret-bearing request bodies.

**待确认.** Central log collection, retention, sampling, PII classification, trace propagation, and log-to-metric alert rules are deployment policies not present in the inspected repository.

## Metrics and health

**代码确认.** The API exports Prometheus counters for HTTP requests by method/route/status, a route-duration histogram, an in-progress gauge, build/process-role info, worker healthy/stale gauges, and 24-hour strategy-command counts by status. Runtime gauges refresh from PostgreSQL when `/metrics` is rendered; a refresh exception is swallowed, so scrape success does not prove the runtime query succeeded ([`app/observability/metrics.py:18-135`](../../backend_api_python/app/observability/metrics.py#L18-L135)).

| Endpoint or signal | What it proves | What it does not prove |
| --- | --- | --- |
| `/health` and `/api/health` | **代码确认.** The API process can return its role and timestamp ([`app/openapi/routes/health.py:29-68`](../../backend_api_python/app/openapi/routes/health.py#L29-L68)). | Dependency readiness, worker progress, exchange reachability, or business correctness. |
| `/api/health/ready` | **代码确认.** PostgreSQL responds; Celery Redis responds only when Celery tasks are enabled ([`app/openapi/routes/health.py:71-80`](../../backend_api_python/app/openapi/routes/health.py#L71-L80), [`app/openapi/routes/health.py:126-154`](../../backend_api_python/app/openapi/routes/health.py#L126-L154)). | Cache Redis, market providers, exchanges, scheduler/trading leadership, or queue drain. |
| `/api/health/workers` | **代码确认.** PostgreSQL can report worker heartbeats and freshness relative to 45 seconds ([`app/openapi/routes/health.py:84-112`](../../backend_api_python/app/openapi/routes/health.py#L84-L112)). | That a healthy worker owns every required lease or completes useful work. |
| Container worker checks | **代码确认.** Trading/scheduler/Celery have a recent running heartbeat; trading/scheduler also reject missing/default credential keying combinations ([`app/commands/worker_health.py:12-40`](../../backend_api_python/app/commands/worker_health.py#L12-L40)). | End-to-end correctness; Celery heartbeat depends on Beat, broker, worker, and PostgreSQL. |
| `/metrics` | **代码确认.** The API can render current process collectors and best-effort PostgreSQL runtime gauges ([`app/openapi/routes/health.py:115-123`](../../backend_api_python/app/openapi/routes/health.py#L115-L123)). | Authentication, scrape-network restriction, alerting, or a service-level objective. |

**代码确认 — exposure boundary.** These health and metrics route functions have no Human or Agent authentication decorator. Restricting diagnostic access is therefore a reverse-proxy/network/deployment responsibility in the current implementation.

## Failure detection and recovery

| Failure class | Detection evidence | Current recovery path | Known limit |
| --- | --- | --- | --- |
| HTTP failure or latency | Request counter/status, duration histogram, request id, structured exception log. | Client retry only where the endpoint contract is idempotent; committed durable state is the recovery point. | **待确认.** No SLO, alert threshold, or trace backend is defined. |
| API dependency unavailable | Readiness returns 503 for PostgreSQL or enabled Celery broker failure. | Compose/reverse proxy can stop routing and restart an exited process. | **代码确认.** Liveness remains healthy during many dependency failures. |
| Worker/process failure | PostgreSQL heartbeat freshness, worker endpoint/gauges, container health. | Compose restart, process-lease takeover, expired command/strategy lease reclaim, Celery redelivery where configured ([`09-workers-storage-and-runtime.md:153-169`](09-workers-storage-and-runtime.md#health-retries-and-recovery)). | **合理推断.** A stale heartbeat narrows the failed chain but does not identify its exact link. |
| Market/exchange pressure | Request-guard 429/504, provider backoff, file-descriptor breaker log/error. | Serve stale data where permitted, back off, skip external calls during cooldown, or retry through the owning workflow. | **代码确认.** Guards are local and capability-specific. |
| Ambiguous external side effect | Durable intent/order/payment ids, external ids, fills, account mirrors, billing ledgers, and transition logs. | Query external truth, compare durable baselines, reconcile or compensate before replay ([`06-trading-adapters.md:129-157`](06-trading-adapters.md#reconciliation-and-recovery), [`08-billing-and-entitlements.md:79-97`](08-billing-and-entitlements.md#idempotency-and-duplicate-prevention)). | **待确认.** Several paths have post-side-effect persistence windows; exactly-once execution is not established. |
| Audit/metric persistence failure | Warning/error log; possibly missing audit row or unrefreshed gauge. | Operator investigates logs and domain records. | **代码确认.** Audit writes are best effort and metrics refresh has no failure metric. |

**待确认.** Repository evidence does not define incident severity, on-call ownership, evidence retention, backup/restore tests, RTO/RPO, or a standard reconciliation runbook. Health is detection evidence, not a recovery guarantee.

## Why controls are layered

**合理推断.** Each control answers a different question:

1. Authentication establishes who or which token is calling.
2. Role/scope/allowlist checks establish which capability may be attempted.
3. Ownership predicates establish which object that identity may access.
4. Schema, size, code, resource, and risk guards bound what can execute.
5. Idempotency and reconciliation reduce duplicate or ambiguous external effects.
6. Redaction limits disclosure after data reaches a response, record, or log boundary.
7. Logs, metrics, audit rows, durable commands/jobs, and health signals show different parts of the outcome.
8. Recovery logic and operator runbooks decide what to do with that evidence.

No layer substitutes for the next: a valid JWT does not prove ownership, an idempotency key does not prove exactly-once venue execution, a redactor does not make arbitrary logging safe, and a green health endpoint does not prove business recovery.

## Adding a high-risk capability

1. **现有文档确认.** Put HTTP mapping in `routes`, reusable workflow in `services`, durable state in the owning repository, venue details in adapters, and long-lived execution in the correct process role ([`00-system-overview.md:13-28`](00-system-overview.md#responsibility-boundaries), [`09-workers-storage-and-runtime.md:171-195`](09-workers-storage-and-runtime.md#why-process-and-redis-roles-are-separated)).
2. **代码确认.** Select exactly one external identity surface: Human JWT or Agent token. For Agent exposure, add the narrowest scope, market/instrument policy, paper/live posture, token issuance restrictions, and REST endpoint before an MCP adapter ([`02-agent-gateway-and-mcp.md:106-121`](02-agent-gateway-and-mcp.md#why-rest-remains-the-source-of-truth)).
3. **合理推断.** Derive the owner from authenticated context, pass it through every service/repository call, and test cross-user denial plus the intended privileged-admin exception. Do not accept a request-selected owner.
4. **代码确认.** Add a typed request contract, reject unknown/oversized input, validate authored code before fan-out, and define concurrency/timeout/circuit-breaker behavior for expensive or external work.
5. **合理推断.** For credentials, persist references and ciphertext only, define the decrypting process, minimize plaintext lifetime, apply response/persistence/log redaction, and verify no error path returns secret-bearing upstream content. Production bootstrap must reject built-in administrator/session credentials before issuing privileged access.
6. **合理推断.** For irreversible work, state the durable-before-side-effect boundary, logical idempotency key, venue/provider duplicate semantics, external-id persistence, retry rules, reconciliation source, and compensation/manual-review path. Label any crash window.
7. **合理推断.** Define billable timing and refund/reconciliation policy independently of execution; do not assume membership, credits, or external fulfillment is atomic with the feature.
8. **合理推断.** Emit a durable operation id and bounded audit event, carry safe correlation identifiers across process handoffs, add metrics with bounded label cardinality, and define which health/readiness signal can detect loss of the new owner.
9. **待确认.** Before production enablement, define trusted-proxy client-IP sanitization, Human-token invalidation on password/role/status change, safe Agent error envelopes, diagnostic access, alert thresholds, retention, incident owner, rollback/kill switch, recovery objective, and evidence-preservation procedure.
10. **代码确认.** Add focused tests for authentication, scope/role, ownership, malformed/oversized input, secret redaction, rate/resource denial, idempotent replay, ambiguous failure/reconciliation, audit failure semantics, metrics, and health degradation.

## Tests and evidence

| Evidence | What it verifies | Evidence status |
| --- | --- | --- |
| [`backend_api_python/tests/test_observability.py:10-58`](../../backend_api_python/tests/test_observability.py#L10-L58) | Valid/invalid request-id handling, metrics rendering, and JSON log request/process context. | 代码确认 |
| [`backend_api_python/tests/test_agent_security.py:15-62`](../../backend_api_python/tests/test_agent_security.py#L15-L62) | Agent response/audit redaction and source-size rejection. | 代码确认 |
| [`backend_api_python/tests/test_high_risk_api_contracts.py:12-65`](../../backend_api_python/tests/test_high_risk_api_contracts.py#L12-L65) | Typed high-risk mutations, Human validation envelope, normalized trade input, and credential requirements. | 代码确认 |
| [`backend_api_python/tests/test_credential_crypto.py:4-21`](../../backend_api_python/tests/test_credential_crypto.py#L4-L21) and [`test_strategy_secret_handling.py:8-42`](../../backend_api_python/tests/test_strategy_secret_handling.py#L8-L42) | Dedicated-key rotation compatibility, legacy decrypt, strategy secret stripping, reference acceptance, and response redaction. | 代码确认 |
| [`backend_api_python/tests/test_auth_legacy_fallback.py:1-35`](../../backend_api_python/tests/test_auth_legacy_fallback.py#L1-L35) | Legacy environment authentication is unavailable unless explicit single-user mode is enabled. | 代码确认 |
| [`backend_api_python/tests/test_initial_password_policy.py`](../../backend_api_python/tests/test_initial_password_policy.py) | Built-in bootstrap-password detection and configured-credential synchronization safeguards; it does not establish a login/privilege block while the built-in credential remains active. | 代码确认 |
| [`backend_api_python/tests/test_health.py:1-9`](../../backend_api_python/tests/test_health.py#L1-L9), [`test_process_roles.py`](../../backend_api_python/tests/test_process_roles.py), and [`test_strategy_runtime_health.py`](../../backend_api_python/tests/test_strategy_runtime_health.py) | API liveness shape, process-role boundaries, and strategy-runtime health behavior. | 代码确认 |
| [`docs/backend/00-system-overview.md`](00-system-overview.md) through [`09-workers-storage-and-runtime.md`](09-workers-storage-and-runtime.md) | Cross-domain boundaries, ownership, failure, and recovery context synthesized here. | 现有文档确认 |

**待确认.** Focused tests prove code contracts under controlled conditions, not production key/bootstrap-administrator safety, Human-token freshness after role/status/password change, trusted-proxy IP attribution, Agent exception redaction, complete route ownership, distributed rate enforcement, log/audit delivery, metrics collection, alert delivery, external venue behavior, or incident recoverability. Verify those properties in the target environment before treating them as controls.
