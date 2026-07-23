# Backend Architecture Documentation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build an evidence-backed, maintainable Markdown documentation set that explains the responsibilities, mechanisms, dependencies, and design rationale of the `backend_api_python` core domains.

**Architecture:** Create one indexed documentation collection under `docs/backend/`, with one file per backend domain and a cross-domain decision register. Every important claim must be tied to current source, tests, migrations, runtime configuration, or existing formal documentation and labeled by evidence strength.

**Tech Stack:** Markdown, Mermaid, Python/Flask source inspection, PostgreSQL migrations, Redis/Celery runtime configuration, repository documentation scripts, Git.

## Global Constraints

- Do not modify backend behavior or refactor source code.
- Do not overwrite or stage the existing user changes in `AGENTS.md` or `docs/architecture/PROCESS_ROLES_AND_TASKS.md`.
- Do not copy secrets, passwords, tokens, cookies, connection credentials, or private runtime values into documentation.
- Use module paths for ownership boundaries; do not invent personnel or code owners.
- Label architectural statements as `代码确认`, `现有文档确认`, `合理推断`, or `待确认`.
- Keep current behavior separate from proposals and historical speculation.
- Prefer source and test links over copied implementations.
- Each domain document must contain at least one verified end-to-end flow.
- Use Mermaid only for cross-module relationships that are materially clearer as diagrams.
- Stage and commit only the files listed in the current task.

---

## File Structure

| File | Responsibility |
| --- | --- |
| `docs/backend/README.md` | Documentation index, ownership map, role-based and question-based reading paths, maintenance rules. |
| `docs/backend/00-system-overview.md` | Backend boundaries, layering, process topology, synchronous and asynchronous execution paths. |
| `docs/backend/01-human-web-api.md` | Human-facing Flask/OpenAPI registration, validation, authentication, response envelopes, and service delegation. |
| `docs/backend/02-agent-gateway-and-mcp.md` | Agent token model, scopes, risk classes, Agent Gateway endpoints, jobs, and QuantDinger MCP adaptation. |
| `docs/backend/03-market-data.md` | Market registry, symbol normalization, providers, source selection, visibility, caching, and catalog synchronization. |
| `docs/backend/04-backtesting.md` | Backtest request, limits, execution, caching, result persistence, and Agent Gateway exposure. |
| `docs/backend/05-strategy-runtime.md` | Strategy authoring, deployment, lifecycle, commands, trading worker execution, state, events, and health. |
| `docs/backend/06-trading-adapters.md` | Credentials, broker/exchange adapters, quick trade, order lifecycle, fill synchronization, and reconciliation. |
| `docs/backend/07-users-auth-and-tenancy.md` | Users, login, JWT/token versioning, roles, permissions, tenant context, and profile operations. |
| `docs/backend/08-billing-and-entitlements.md` | Billing configuration, credits, memberships, payment services, idempotency, and capability checks. |
| `docs/backend/09-workers-storage-and-runtime.md` | Process roles, startup, PostgreSQL, cache Redis, Celery Redis, scheduler, Celery, and worker boundaries. |
| `docs/backend/10-security-observability.md` | Security controls, audit, logging, metrics, health, rate limits, failure handling, and operational recovery. |
| `docs/backend/decision-register.md` | Cross-domain decisions with rationale, alternatives, evidence strength, and impact. |
| `backend_api_python/README.md` | Add the discoverability link to the new documentation index. |

---

### Task 1: System Evidence Map and Overview

**Files:**
- Create: `docs/backend/00-system-overview.md`

**Interfaces:**
- Consumes: `backend_api_python/app/__init__.py`, `backend_api_python/app/startup.py`, `backend_api_python/app/openapi/register.py`, `backend_api_python/app/runtime/roles.py`, `backend_api_python/app/runtime/process.py`, `backend_api_python/app/celery_app.py`, `docker-compose.yml`, `docs/architecture/ARCHITECTURE.md`, `docs/architecture/MODULE_BOUNDARIES.md`, `docs/architecture/PROCESS_ROLES_AND_TASKS.md`
- Produces: Canonical system vocabulary, layer names, process names, and end-to-end flow terminology reused by every later document.

- [ ] **Step 1: Capture the current entry points and process roles**

Run:

```powershell
rg -n "create_app|register_blueprint|register_openapi|QD_PROCESS_ROLE|ProcessRole|Celery|worker|scheduler|migration" backend_api_python/app backend_api_python/run.py docker-compose.yml
```

Expected: matches for Flask application creation, OpenAPI blueprint registration, API/scheduler/trading/Celery process roles, and Compose service commands.

- [ ] **Step 2: Read the existing architecture contracts**

Run:

```powershell
Get-Content docs/architecture/ARCHITECTURE.md -Raw
Get-Content docs/architecture/MODULE_BOUNDARIES.md -Raw
Get-Content docs/architecture/PROCESS_ROLES_AND_TASKS.md -Raw
Get-Content backend_api_python/README.md -Raw
```

Expected: documented module ownership, runtime boundaries, storage model, and process responsibilities.

- [ ] **Step 3: Write the system overview**

Create `docs/backend/00-system-overview.md` with these exact top-level sections:

```markdown
# Backend System Overview
## Purpose and scope
## Responsibility boundaries
## Application layering
## Runtime process topology
## Synchronous request flow
## Asynchronous task flow
## Strategy command flow
## Storage and state ownership
## Why these boundaries exist
## Failure isolation and recovery
## Extension rules
## Evidence and related documents
```

Include:

- one Mermaid diagram showing Human API, Agent Gateway, services, PostgreSQL, both Redis roles, Celery, scheduler, and trading worker;
- one table distinguishing API request, Celery task, scheduled task, and strategy runtime command;
- source links for every process role;
- explicit evidence labels on design rationale;
- a warning that `docs/architecture/PROCESS_ROLES_AND_TASKS.md` contains user work in progress and must be cited without rewriting it.

- [ ] **Step 4: Validate the overview**

Run:

```powershell
rg -n "^## " docs/backend/00-system-overview.md
rg -n "代码确认|现有文档确认|合理推断|待确认" docs/backend/00-system-overview.md
git diff --check -- docs/backend/00-system-overview.md
```

Expected: all required headings, evidence labels, and no whitespace errors.

- [ ] **Step 5: Commit the overview**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/00-system-overview.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: explain backend system topology"
```

---

### Task 2: Human Web API

**Files:**
- Create: `docs/backend/01-human-web-api.md`

**Interfaces:**
- Consumes: System terminology from Task 1; `backend_api_python/app/openapi/blueprint.py`, `backend_api_python/app/openapi/register.py`, `backend_api_python/app/openapi/schemas/`, `backend_api_python/app/routes/`, `backend_api_python/app/utils/auth.py`, `backend_api_python/app/utils/request_guard.py`, `backend_api_python/app/utils/http.py`
- Produces: Canonical explanation of route registration, validation, authentication, envelopes, service delegation, and the boundary between HTTP handling and domain logic.

- [ ] **Step 1: Inventory blueprint registration and cross-cutting decorators**

Run:

```powershell
rg -n "Blueprint\\(|route\\(|arguments\\(|response\\(|login_required|admin_required|jsonify|request_id" backend_api_python/app/openapi backend_api_python/app/routes backend_api_python/app/utils
```

Expected: blueprint registry, schema decorators, authentication decorators, and response construction.

- [ ] **Step 2: Select representative request paths**

Trace these flows in source:

```text
POST /api/auth/login
GET /api/market or /api/kline representative read path
POST/PUT strategy representative write path
GET/POST admin settings representative privileged path
```

Record route, schema, decorator, service call, persistence/external dependency, response envelope, and tests for each path.

- [ ] **Step 3: Write the Human API document**

Use these exact sections:

```markdown
# Human Web API
## Purpose and non-responsibilities
## Registration and URL ownership
## Validation and response contracts
## Authentication and authorization
## Tenant and request context
## Representative read flow
## Representative write flow
## Privileged administration flow
## Service-layer boundary
## Error handling and observability
## Why the API is structured this way
## Adding or changing an endpoint
## Tests and evidence
```

Include a route-to-service evidence table and explain why routes should not own reusable business logic.

- [ ] **Step 4: Validate links and headings**

Run:

```powershell
rg -n "^## " docs/backend/01-human-web-api.md
rg -n "app/openapi|app/routes|app/services|tests/" docs/backend/01-human-web-api.md
git diff --check -- docs/backend/01-human-web-api.md
```

Expected: all required sections and links into routes, services, and tests.

- [ ] **Step 5: Commit**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/01-human-web-api.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: explain human web api"
```

---

### Task 3: Agent Gateway and QuantDinger MCP

**Files:**
- Create: `docs/backend/02-agent-gateway-and-mcp.md`

**Interfaces:**
- Consumes: `backend_api_python/app/routes/agent_v1/`, `backend_api_python/app/utils/agent_auth.py`, `backend_api_python/app/services/agent_token_service.py`, `backend_api_python/app/services/agent_jobs.py`, `backend_api_python/app/services/ai_tool_registry.py`, `mcp_server/src/quantdinger_mcp/server.py`, `mcp_server/src/quantdinger_mcp/security.py`, `docs/agent/AI_INTEGRATION_DESIGN.md`, `docs/agent/AGENT_QUICKSTART.md`, `docs/agent/MCP_SETUP.md`
- Produces: The authoritative distinction between Human API, Agent Gateway, MCP adapter, scopes, risk classes, jobs, and trading safety.

- [ ] **Step 1: Inventory Agent Gateway surfaces**

Run:

```powershell
rg -n "agent_v1|require_agent|scope|paper_only|Idempotency-Key|live|audit|job" backend_api_python/app/routes/agent_v1 backend_api_python/app/utils/agent_auth.py backend_api_python/app/services/agent_token_service.py backend_api_python/app/services/agent_jobs.py
```

Expected: token enforcement, capability scopes, job endpoints, quick-trade gates, and audit calls.

- [ ] **Step 2: Map MCP tools to Agent Gateway endpoints**

Run:

```powershell
rg -n "MCP_TOOL_NAMES|@mcp.tool|/api/agent/v1|AGENT_TOKEN|MCP_AUTH_TOKEN|ALLOW_INSECURE" mcp_server/src/quantdinger_mcp
```

Expected: MCP tool registry, Agent Gateway HTTP delegation, separate inbound/upstream tokens, and public-listener safety checks.

- [ ] **Step 3: Write the Agent Gateway document**

Use these exact sections:

```markdown
# Agent Gateway and QuantDinger MCP
## Purpose and boundaries
## Identity and token model
## Capability and risk classes
## Endpoint organization
## Job lifecycle and progress
## MCP as an adapter
## Trading safety gates
## Multi-tenancy and audit
## Failure handling and limits
## Why REST remains the source of truth
## Adding an Agent capability
## Tests and evidence
```

Include:

- a three-column comparison of Human API, Agent Gateway, and MCP;
- one sequence diagram for MCP client → MCP Server → Agent Gateway → service;
- a statement that GitNexus/Graphiti MCP products are unrelated to QuantDinger MCP;
- required checks when adding a tool: scope, risk class, schema, audit, idempotency, tests, docs.

- [ ] **Step 4: Validate**

Run:

```powershell
rg -n "Human API|Agent Gateway|QuantDinger MCP|GitNexus|Graphiti" docs/backend/02-agent-gateway-and-mcp.md
rg -n "代码确认|现有文档确认|合理推断|待确认" docs/backend/02-agent-gateway-and-mcp.md
git diff --check -- docs/backend/02-agent-gateway-and-mcp.md
```

Expected: all three product interfaces are distinguished and rationale is evidence-labeled.

- [ ] **Step 5: Commit**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/02-agent-gateway-and-mcp.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: explain agent gateway and mcp"
```

---

### Task 4: Market Data

**Files:**
- Create: `docs/backend/03-market-data.md`

**Interfaces:**
- Consumes: `backend_api_python/app/markets/registry.py`, `backend_api_python/app/markets/models.py`, `backend_api_python/app/data_sources/`, `backend_api_python/app/data_providers/`, `backend_api_python/app/services/market/`, `backend_api_python/app/services/kline.py`, `backend_api_python/app/services/market_catalog_sync.py`, `backend_api_python/app/services/universe.py`, `backend_api_python/app/utils/market_visibility.py`, market migrations and market tests
- Produces: Market, symbol, provider, source-selection, normalization, cache, and visibility vocabulary used by backtest, strategy, and trading documents.

- [ ] **Step 1: Inventory the market registry and source factory**

Run:

```powershell
rg -n "register|MarketDefinition|normalize|canonical|factory|fallback|circuit|rate.limit|cache|visibility" backend_api_python/app/markets backend_api_python/app/data_sources backend_api_python/app/services/market backend_api_python/app/utils/market_visibility.py
```

Expected: market definitions, canonicalization, source construction, fallback, circuit breaker, rate limiting, and cache handling.

- [ ] **Step 2: Trace two representative data flows**

Trace:

```text
symbol search/catalog synchronization
kline request from route through service and selected source
```

For each, record canonical market/symbol, user visibility, cache key/TTL behavior, fallback behavior, persistence, and tests.

- [ ] **Step 3: Write the market data document**

Use these exact sections:

```markdown
# Market Data
## Purpose and boundaries
## Market and symbol model
## Registry and capability metadata
## Data source and provider layers
## Symbol search and catalog synchronization
## Kline and quote flow
## Normalization and canonical identity
## Cache, rate limit, circuit breaker, and fallback
## Visibility and tenancy
## Why market-specific behavior is isolated
## Adding a market or data source
## Failure modes and recovery
## Tests and evidence
```

Include a dependency table showing which downstream domains consume normalized market data.

- [ ] **Step 4: Validate**

Run:

```powershell
rg -n "^## " docs/backend/03-market-data.md
rg -n "registry.py|data_sources|data_providers|market_catalog_sync|market_visibility|tests/" docs/backend/03-market-data.md
git diff --check -- docs/backend/03-market-data.md
```

Expected: complete sections and evidence across registry, source, cache, visibility, and tests.

- [ ] **Step 5: Commit**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/03-market-data.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: explain market data architecture"
```

---

### Task 5: Backtesting

**Files:**
- Create: `docs/backend/04-backtesting.md`

**Interfaces:**
- Consumes: Market vocabulary from Task 4; `backend_api_python/app/routes/backtest_center.py`, `backend_api_python/app/routes/agent_v1/backtests.py`, `backend_api_python/app/services/backtest_execution.py`, `backend_api_python/app/services/backtest_limits.py`, `backend_api_python/app/services/backtest_presets.py`, `backend_api_python/app/services/backtest_cache.py`, strategy/backtest tests
- Produces: Backtest request, execution, limit, cache, result, and failure semantics reused by strategy documentation.

- [ ] **Step 1: Inventory backtest entry points and execution services**

Run:

```powershell
rg -n "backtest|limit|preset|cache|execute|result|timeout|warmup|date.range" backend_api_python/app/routes/backtest_center.py backend_api_python/app/routes/agent_v1/backtests.py backend_api_python/app/services/backtest_*.py
```

Expected: human and agent routes, execution delegation, range limits, presets, and cache behavior.

- [ ] **Step 2: Read behavioral tests**

Run:

```powershell
Get-Content backend_api_python/tests/test_backtest_execution.py -Raw
Get-Content backend_api_python/tests/test_backtest_limits.py -Raw
Get-Content backend_api_python/tests/test_backtest_presets.py -Raw
```

Expected: executable evidence for request validation, provider range constraints, and output behavior.

- [ ] **Step 3: Write the backtesting document**

Use these exact sections:

```markdown
# Backtesting
## Purpose and non-responsibilities
## Human and Agent entry points
## Request and strategy inputs
## Market data acquisition
## Execution pipeline
## Limits, warmup, and presets
## Cache and result handling
## Isolation and safety
## Failure behavior
## Why backtest execution is separated
## Adding a backtest capability
## Tests and evidence
```

Include one request-to-result sequence and distinguish indicator-style backtesting from executable Strategy API V2 runtime where the code supports that distinction.

- [ ] **Step 4: Validate**

Run:

```powershell
rg -n "Human|Agent|market data|execution|limit|cache|failure" docs/backend/04-backtesting.md
git diff --check -- docs/backend/04-backtesting.md
```

Expected: both API surfaces, execution pipeline, limits, cache, and failure behavior are present.

- [ ] **Step 5: Commit**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/04-backtesting.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: explain backtest execution"
```

---

### Task 6: Strategy Runtime

**Files:**
- Create: `docs/backend/05-strategy-runtime.md`

**Interfaces:**
- Consumes: `backend_api_python/app/routes/strategy*.py`, `backend_api_python/app/services/strategy.py`, `backend_api_python/app/services/strategy_lifecycle.py`, `backend_api_python/app/services/strategy_command_client.py`, `backend_api_python/app/services/strategy_command_repository.py`, `backend_api_python/app/services/strategy_runtime/`, `backend_api_python/app/services/strategy_v2/`, `backend_api_python/app/commands/trading_worker.py`, `backend_api_python/app/workers/trading.py`
- Produces: Strategy lifecycle, command, runtime identity, event, state, health, and worker terminology used by trading and runtime documents.

- [ ] **Step 1: Inventory strategy lifecycle and command handling**

Run:

```powershell
rg -n "create|deploy|start|stop|pause|resume|command|claim|heartbeat|state|event|executor|position" backend_api_python/app/services/strategy_lifecycle.py backend_api_python/app/services/strategy_command_*.py backend_api_python/app/services/strategy_runtime backend_api_python/app/services/strategy_v2 backend_api_python/app/commands/trading_worker.py
```

Expected: lifecycle transitions, command persistence/claiming, runtime state, execution loop, and worker health.

- [ ] **Step 2: Trace start and stop paths**

Trace from a Human API and Agent Gateway strategy start/stop request through:

```text
route → lifecycle/service → command repository → trading worker → executor/runtime state → persistence/log/event
```

Record transaction boundaries, idempotency or duplicate suppression, recovery, and tests.

- [ ] **Step 3: Write the strategy runtime document**

Use these exact sections:

```markdown
# Strategy Runtime
## Purpose and boundaries
## Strategy models and authoring layers
## Lifecycle state machine
## Deployment and snapshots
## Command delivery
## Trading worker execution
## Runtime identity, state, events, and health
## Position and order intent boundaries
## Start flow
## Stop and recovery flow
## Why execution is isolated from the API
## Adding a lifecycle operation or executor
## Tests and evidence
```

Include one lifecycle table and one API-to-worker sequence diagram.

- [ ] **Step 4: Validate**

Run:

```powershell
rg -n "lifecycle|command|trading worker|runtime|health|recovery|代码确认" docs/backend/05-strategy-runtime.md
git diff --check -- docs/backend/05-strategy-runtime.md
```

Expected: lifecycle, command, execution, health, and recovery are all documented with evidence.

- [ ] **Step 5: Commit**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/05-strategy-runtime.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: explain strategy runtime"
```

---

### Task 7: Trading Adapters and Reconciliation

**Files:**
- Create: `docs/backend/06-trading-adapters.md`

**Interfaces:**
- Consumes: Strategy runtime vocabulary from Task 6; `backend_api_python/app/routes/credentials.py`, `backend_api_python/app/routes/quick_trade.py`, `backend_api_python/app/routes/ibkr.py`, `backend_api_python/app/routes/alpaca.py`, `backend_api_python/app/services/exchange_execution.py`, `backend_api_python/app/services/quick_trade/`, `backend_api_python/app/services/ibkr_trading/`, `backend_api_python/app/services/alpaca_trading/`, `backend_api_python/app/services/pending_orders/`, `backend_api_python/app/services/pending_order_worker.py`, `backend_api_python/app/utils/credential_crypto.py`, `backend_api_python/app/utils/broker_session.py`
- Produces: Adapter, credential, order, fill, ledger, and reconciliation boundaries.

- [ ] **Step 1: Inventory adapters and credential access**

Run:

```powershell
rg -n "credential|encrypt|decrypt|exchange|broker|adapter|place_order|order_id|fill|position|reconcile|idempot" backend_api_python/app/routes/credentials.py backend_api_python/app/services/exchange_execution.py backend_api_python/app/services/quick_trade backend_api_python/app/services/ibkr_trading backend_api_python/app/services/alpaca_trading backend_api_python/app/services/pending_orders backend_api_python/app/utils/credential_crypto.py
```

Expected: encrypted credential handling, adapter dispatch, order placement, fill records, position sync, and recovery phases.

- [ ] **Step 2: Trace a representative order**

Trace:

```text
quick-trade request → validation/confirmation → credential reference → adapter → venue response → local record → pending-order synchronization → fill/position reconciliation
```

Record where irreversible action begins, how external IDs are persisted, and which tests prove retry/recovery behavior.

- [ ] **Step 3: Write the trading adapters document**

Use these exact sections:

```markdown
# Trading Adapters
## Purpose and risk boundary
## Credentials and broker sessions
## Adapter selection
## Order normalization
## Quick-trade flow
## Strategy order-intent flow
## External IDs, fills, and local records
## Pending-order synchronization
## Reconciliation and recovery
## Idempotency and irreversible actions
## Why adapters are isolated
## Adding a broker or exchange
## Tests and evidence
```

Do not include credential values or runnable live-order examples.

- [ ] **Step 4: Validate**

Run:

```powershell
rg -n "credential|adapter|order|fill|reconcil|idempot|recovery" docs/backend/06-trading-adapters.md
rg -n -i "api[_ -]?key\\s*=|secret\\s*=|password\\s*=" docs/backend/06-trading-adapters.md
git diff --check -- docs/backend/06-trading-adapters.md
```

Expected: the first command finds all required mechanisms; the secret-pattern command produces no credential assignments.

- [ ] **Step 5: Commit**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/06-trading-adapters.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: explain trading adapters"
```

---

### Task 8: Users, Authentication, and Tenancy

**Files:**
- Create: `docs/backend/07-users-auth-and-tenancy.md`

**Interfaces:**
- Consumes: `backend_api_python/app/routes/auth.py`, `backend_api_python/app/routes/user.py`, `backend_api_python/app/utils/auth.py`, `backend_api_python/app/services/auth_session.py`, `backend_api_python/app/services/user_service.py`, `backend_api_python/app/services/user_preferences.py`, `backend_api_python/app/services/security_service.py`, authentication and user tests
- Produces: User identity, JWT, token-version, role, permission, tenant, and session semantics used by billing and security documents.

- [ ] **Step 1: Inventory identity and authorization controls**

Run:

```powershell
rg -n "login|generate_token|token_version|login_required|admin_required|role|permission|user_id|tenant|authenticate|password|MFA" backend_api_python/app/routes/auth.py backend_api_python/app/routes/user.py backend_api_python/app/utils/auth.py backend_api_python/app/services/auth_session.py backend_api_python/app/services/user_service.py backend_api_python/app/services/security_service.py
```

Expected: authentication, JWT creation/validation, token-version enforcement, authorization decorators, user lookups, rate limits, and MFA hooks.

- [ ] **Step 2: Trace login and an authenticated request**

Trace:

```text
credentials → security checks → password verification → token version increment → JWT → authenticated route → user/role context → tenant-filtered service call
```

Explicitly document the single-current-token effect of token-version increments and cite its tests or implementation.

- [ ] **Step 3: Write the users/authentication document**

Use these exact sections:

```markdown
# Users, Authentication, and Tenancy
## Purpose and boundaries
## User records and roles
## Login flow
## JWT and token-version model
## Authorization decorators and permissions
## Tenant context and data isolation
## Password, MFA, OAuth, and recovery paths
## Session invalidation and concurrent login behavior
## Failure and abuse controls
## Why identity is centralized
## Adding a protected capability
## Tests and evidence
```

- [ ] **Step 4: Validate**

Run:

```powershell
rg -n "token.version|tenant|permission|MFA|OAuth|concurrent|代码确认" docs/backend/07-users-auth-and-tenancy.md
git diff --check -- docs/backend/07-users-auth-and-tenancy.md
```

Expected: token-version behavior, tenancy, permissions, alternate login paths, and evidence labels are present.

- [ ] **Step 5: Commit**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/07-users-auth-and-tenancy.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: explain users auth and tenancy"
```

---

### Task 9: Billing and Entitlements

**Files:**
- Create: `docs/backend/08-billing-and-entitlements.md`

**Interfaces:**
- Consumes: User/tenant semantics from Task 8; `backend_api_python/app/routes/billing.py`, `backend_api_python/app/services/billing_service.py`, `backend_api_python/app/services/billing_config.py`, `backend_api_python/app/services/usdt_payment_service.py`, `backend_api_python/app/services/usdt_payment/`, billing/payment migrations and tests
- Produces: Billing, credit, membership, payment, entitlement, and idempotency boundaries.

- [ ] **Step 1: Inventory billable actions and payment state**

Run:

```powershell
rg -n "credit|membership|billing|entitle|charge|refund|payment|order|idempot|confirm|expire|activate" backend_api_python/app/routes/billing.py backend_api_python/app/services/billing_*.py backend_api_python/app/services/usdt_payment_service.py backend_api_python/app/services/usdt_payment backend_api_python/migrations backend_api_python/tests/test_usdt_payment_*.py
```

Expected: credit accounting, membership checks, payment order state, chain watchers, idempotency, confirmation, and activation.

- [ ] **Step 2: Trace entitlement and payment flows**

Trace:

```text
billable operation → entitlement/credit check → debit or rejection → audit/result
payment order → chain watcher → confirmation → membership activation
```

Separate code-confirmed behavior from configuration-dependent or inferred product policy.

- [ ] **Step 3: Write the billing document**

Use these exact sections:

```markdown
# Billing and Entitlements
## Purpose and boundaries
## Billing configuration
## Credits and membership
## Entitlement checks
## Billable operation flow
## Payment order lifecycle
## Chain watchers and confirmation
## Idempotency and duplicate prevention
## Failure, expiry, and reconciliation
## Why billing is separated from execution
## Adding a billable capability
## Tests and evidence
```

Do not include wallet secrets, private RPC credentials, API keys, or production addresses.

- [ ] **Step 4: Validate**

Run:

```powershell
rg -n "credit|membership|entitlement|payment|confirm|idempot|reconcil" docs/backend/08-billing-and-entitlements.md
rg -n -i "private.key|api[_ -]?key\\s*=|secret\\s*=|password\\s*=" docs/backend/08-billing-and-entitlements.md
git diff --check -- docs/backend/08-billing-and-entitlements.md
```

Expected: complete billing mechanisms and no copied secret assignments.

- [ ] **Step 5: Commit**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/08-billing-and-entitlements.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: explain billing and entitlements"
```

---

### Task 10: Workers, Storage, and Runtime

**Files:**
- Create: `docs/backend/09-workers-storage-and-runtime.md`

**Interfaces:**
- Consumes: Task 1 and Task 6 terminology; `backend_api_python/app/runtime/`, `backend_api_python/app/commands/`, `backend_api_python/app/workers/`, `backend_api_python/app/celery_app.py`, `backend_api_python/app/tasks/`, `backend_api_python/app/utils/db.py`, `backend_api_python/app/utils/db_postgres.py`, `backend_api_python/app/utils/cache.py`, Compose service definitions, runtime tests
- Produces: Canonical process, storage, queue, ownership, retry, and health boundaries.

- [ ] **Step 1: Inventory process commands and data stores**

Run:

```powershell
rg -n "QD_PROCESS_ROLE|DATABASE_URL|REDIS_|CELERY_|queue|task|beat|scheduler|health|pool|cache|transaction" backend_api_python/app/runtime backend_api_python/app/commands backend_api_python/app/workers backend_api_python/app/celery_app.py backend_api_python/app/tasks backend_api_python/app/utils/db.py backend_api_python/app/utils/db_postgres.py backend_api_python/app/utils/cache.py docker-compose.yml
```

Expected: process roles, command entry points, database pools, cache Redis, Celery broker/result Redis, task routing, and health behavior.

- [ ] **Step 2: Build the responsibility matrix**

Document exact ownership for:

```text
API process
migration process
scheduler worker
trading worker
Celery worker
Celery beat
PostgreSQL
cache Redis
Celery Redis
```

For each, record durable state, transient state, allowed background work, startup dependencies, and recovery behavior.

- [ ] **Step 3: Write the runtime document**

Use these exact sections:

```markdown
# Workers, Storage, and Runtime
## Purpose and process model
## Process responsibility matrix
## Startup and migration order
## PostgreSQL durable state
## Cache Redis
## Celery broker and result Redis
## Scheduler and Celery tasks
## Trading worker
## Concurrency and database pools
## Health, retries, and recovery
## Why process and Redis roles are separated
## Adding a task or process role
## Tests and evidence
```

Include one topology diagram and explicitly warn against running trading loops in the API process or mixing cache and job Redis responsibilities.

- [ ] **Step 4: Validate**

Run:

```powershell
rg -n "API process|migration|scheduler|trading worker|Celery|PostgreSQL|cache Redis|Celery Redis" docs/backend/09-workers-storage-and-runtime.md
git diff --check -- docs/backend/09-workers-storage-and-runtime.md
```

Expected: every process and store appears with an explicit responsibility.

- [ ] **Step 5: Commit**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/09-workers-storage-and-runtime.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: explain workers storage and runtime"
```

---

### Task 11: Security, Observability, and Decision Register

**Files:**
- Create: `docs/backend/10-security-observability.md`
- Create: `docs/backend/decision-register.md`

**Interfaces:**
- Consumes: All domain documents from Tasks 1–10; `backend_api_python/app/services/security_service.py`, `backend_api_python/app/utils/auth.py`, `backend_api_python/app/utils/agent_auth.py`, `backend_api_python/app/utils/request_guard.py`, `backend_api_python/app/utils/resource_guard.py`, `backend_api_python/app/observability/`, `backend_api_python/app/utils/logger.py`, security/observability tests
- Produces: Cross-cutting controls and the evidence-backed rationale register used by the final index.

- [ ] **Step 1: Inventory security and observability controls**

Run:

```powershell
rg -n "rate|block|audit|security.event|request_id|metric|histogram|counter|health|redact|resource|limit|log" backend_api_python/app/services/security_service.py backend_api_python/app/utils/auth.py backend_api_python/app/utils/agent_auth.py backend_api_python/app/utils/request_guard.py backend_api_python/app/utils/resource_guard.py backend_api_python/app/observability backend_api_python/app/utils/logger.py backend_api_python/tests/test_agent_security.py backend_api_python/tests/test_observability.py
```

Expected: rate limits, security events, guards, redaction, request context, metrics, logs, and tests.

- [ ] **Step 2: Write the security and observability document**

Use these exact sections:

```markdown
# Security and Observability
## Purpose and shared responsibility
## Authentication and authorization layers
## Input, resource, and execution guards
## Secrets and redaction
## Rate limits and abuse prevention
## Audit and security events
## Request context and structured logging
## Metrics and health
## Failure detection and recovery
## Why controls are layered
## Adding a high-risk capability
## Tests and evidence
```

- [ ] **Step 3: Write the cross-domain decision register**

Create `docs/backend/decision-register.md` with:

```markdown
# Backend Decision Register
## How to read and update this register
## Confirmed decisions
## Reasonable inferences
## Items requiring owner confirmation
## Superseded decisions
```

Use this exact table for every entry:

```markdown
| Decision | Current approach | Reason and constraints | Alternative | Evidence level | Impact |
| --- | --- | --- | --- | --- | --- |
```

Cover only evidence-backed decisions concerning shared services, REST/MCP boundaries, process roles, data stores, strategy isolation, market normalization, credential handling, tenancy, idempotency/reconciliation, and billing separation.

- [ ] **Step 4: Cross-check decision claims**

Run:

```powershell
rg -n "代码确认|现有文档确认|合理推断|待确认" docs/backend/10-security-observability.md docs/backend/decision-register.md
rg -n "\\| Decision \\| Current approach \\|" docs/backend/decision-register.md
git diff --check -- docs/backend/10-security-observability.md docs/backend/decision-register.md
```

Expected: evidence labels in both files, decision-table header present, and no whitespace errors.

- [ ] **Step 5: Commit**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/10-security-observability.md docs/backend/decision-register.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: record backend security and decisions"
```

---

### Task 12: Index, Discoverability, and Full Validation

**Files:**
- Create: `docs/backend/README.md`
- Modify: `backend_api_python/README.md`
- Verify: all files under `docs/backend/`

**Interfaces:**
- Consumes: All domain documents and the decision register.
- Produces: Stable entry points for developers and AI agents, plus a validated documentation set.

- [ ] **Step 1: Write the documentation index**

Create `docs/backend/README.md` with these exact sections:

```markdown
# Backend Architecture Guide
## What this documentation explains
## Backend domain map
## Read by role
## Read by question
## End-to-end flow index
## Evidence levels
## Existing documentation relationships
## Maintenance rules
```

The question-based index must include direct answers for:

```text
Where is a Human API endpoint registered?
How does Agent Gateway authentication differ from user authentication?
How does MCP reach backend services?
How is a market or symbol normalized?
How does a backtest execute?
How does a strategy reach the trading worker?
How is a live order submitted and reconciled?
How are tenant data and permissions enforced?
Where are credits and memberships checked?
Which process owns each background job?
Where are audit logs and metrics produced?
Why was a cross-domain design choice made?
```

- [ ] **Step 2: Add the backend README entry point**

Modify `backend_api_python/README.md` near its architecture/directory guidance with a concise link:

```markdown
For an evidence-backed explanation of core domains, execution flows, and design rationale,
see the [Backend Architecture Guide](../docs/backend/README.md).
```

Do not reformat unrelated README content.

- [ ] **Step 3: Validate file completeness and internal links**

Run:

```powershell
$expected = @(
  'README.md',
  '00-system-overview.md',
  '01-human-web-api.md',
  '02-agent-gateway-and-mcp.md',
  '03-market-data.md',
  '04-backtesting.md',
  '05-strategy-runtime.md',
  '06-trading-adapters.md',
  '07-users-auth-and-tenancy.md',
  '08-billing-and-entitlements.md',
  '09-workers-storage-and-runtime.md',
  '10-security-observability.md',
  'decision-register.md'
)
$actual = Get-ChildItem docs/backend -File | Select-Object -ExpandProperty Name
Compare-Object $expected $actual
```

Expected: no output.

- [ ] **Step 4: Run repository documentation checks**

Run:

```powershell
python scripts/check_docs.py
python scripts/check_mojibake.py
git diff --check
```

Expected: both scripts exit successfully and `git diff --check` emits no errors.

- [ ] **Step 5: Scan for unfinished markers, invented owners, and secrets**

Run:

```powershell
rg -n "TBD|FIXME|待补充|某某负责人" docs/backend
rg -n -i "api[_ -]?key\\s*=|secret\\s*=|password\\s*=|bearer\\s+[A-Za-z0-9_-]{20,}" docs/backend
```

Expected: no output.

- [ ] **Step 6: Confirm only documentation files changed**

Run:

```powershell
git status --short
git diff --name-only
```

Expected: changes are limited to `docs/backend/` and `backend_api_python/README.md`, apart from the pre-existing user changes in `AGENTS.md` and `docs/architecture/PROCESS_ROLES_AND_TASKS.md`.

- [ ] **Step 7: Commit the index and entry point**

```powershell
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger add -- docs/backend/README.md backend_api_python/README.md
git -c safe.directory=C:/Users/ts/Documents/Codex/QuantDinger commit -m "docs: index backend architecture guide"
```

- [ ] **Step 8: Produce the completion report**

Report:

- created and modified files;
- validation commands and outcomes;
- evidence-level policy;
- unresolved owner-confirmation items;
- confirmation that no business code or unrelated user changes were modified.

