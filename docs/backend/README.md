# Backend Architecture Guide

## What this documentation explains

This guide is the evidence-backed entry point to QuantDinger's current backend
architecture. It maps the Human API, Agent Gateway and MCP adapter, market data,
backtesting, strategy runtime, trading adapters, identity and user-scoped
tenancy, billing, process roles, storage, security, and observability. Start
with the [system overview](00-system-overview.md), use the indexes below to
follow a task or question, and consult the
[decision register](decision-register.md) for cross-domain rationale and
unresolved owner decisions.

The guide describes current behavior; it is not a product roadmap, personnel
ownership directory, API contract, or substitute for source and tests. Every
material statement in the domain documents is labeled by its evidence level.

## Backend domain map

| Domain | Logical ownership and boundary | Primary document |
| --- | --- | --- |
| System topology | Shared vocabulary, application layers, synchronous and asynchronous flows, storage ownership, and extension rules. | [Backend System Overview](00-system-overview.md) |
| Human Web API | Browser-oriented `/api/...` registration, Human JWT/role checks, request/response mapping, and service handoff. | [Human Web API](01-human-web-api.md) |
| Agent Gateway and MCP | `/api/agent/v1` machine identity, scopes, allowlists, audit, jobs, risk gates, and the external MCP-to-REST adapter. | [Agent Gateway and QuantDinger MCP](02-agent-gateway-and-mcp.md) |
| Market data | Canonical market/instrument identity, symbol catalog and search, data-source/provider adapters, quotes, K-lines, and caching. | [Market Data](03-market-data.md) |
| Backtesting | Human and Agent submissions, input preparation, historical data acquisition, finite execution, frame caching, result persistence/handling, and isolation. | [Backtesting](04-backtesting.md) |
| Strategy runtime | Strategy lifecycle, durable commands and leases, trading-worker runtime ownership, state/events, and order intents. | [Strategy Runtime](05-strategy-runtime.md) |
| Trading adapters | Owned credential references, venue selection and normalization, order submission, fills, synchronization, and reconciliation. | [Trading Adapters](06-trading-adapters.md) |
| Users, authentication, and tenancy | User records, Human sessions, role/permission checks, authenticated user ownership, and current isolation limits. | [Users, Authentication, and Tenancy](07-users-auth-and-tenancy.md) |
| Billing and entitlements | Credits, memberships, feature checks, ledgers, payment orders, watchers, fulfillment, and billing reconciliation. | [Billing and Entitlements](08-billing-and-entitlements.md) |
| Workers, storage, and runtime | API, migration, trading, scheduler, Celery worker/Beat roles; PostgreSQL, cache Redis, and Celery Redis responsibilities. | [Workers, Storage, and Runtime](09-workers-storage-and-runtime.md) |
| Security and observability | Shared security controls, secrets/redaction, audit/security events, logs, metrics, health, detection, and recovery evidence. | [Security and Observability](10-security-observability.md) |
| Cross-domain decisions | Confirmed choices, reasonable inferences, owner-confirmation items, alternatives, evidence, and impact. | [Backend Decision Register](decision-register.md) |

Ownership in this map is architectural ownership by domain, module, process, or
durable store. Personnel and operational escalation ownership are not
established by the inspected repository evidence.

## Read by role

| Role | Recommended path |
| --- | --- |
| New backend contributor | [System overview](00-system-overview.md) → [Human Web API](01-human-web-api.md) → the relevant domain document → [decision register](decision-register.md) |
| Human API contributor | [Human Web API](01-human-web-api.md) → [users/auth/tenancy](07-users-auth-and-tenancy.md) → [security/observability](10-security-observability.md) |
| Agent or MCP contributor | [Agent Gateway and MCP](02-agent-gateway-and-mcp.md) → the delegated domain document → [security/observability](10-security-observability.md) |
| Market-data or research contributor | [Market Data](03-market-data.md) → [Backtesting](04-backtesting.md) → [workers/storage/runtime](09-workers-storage-and-runtime.md) |
| Strategy or trading contributor | [Strategy Runtime](05-strategy-runtime.md) → [Trading Adapters](06-trading-adapters.md) → [workers/storage/runtime](09-workers-storage-and-runtime.md) |
| Identity, billing, or product-policy contributor | [Users/auth/tenancy](07-users-auth-and-tenancy.md) → [billing/entitlements](08-billing-and-entitlements.md) → [owner-confirmation items](decision-register.md#items-requiring-owner-confirmation) |
| Operator, SRE, or security reviewer | [Workers/storage/runtime](09-workers-storage-and-runtime.md) → [security/observability](10-security-observability.md) → [decision register](decision-register.md) |
| Architecture reviewer or AI agent | [System overview](00-system-overview.md) → [question index](#read-by-question) → [decision register](decision-register.md); retain each document's evidence labels in summaries |

## Read by question

| Question | Direct answer and evidence path |
| --- | --- |
| Where is a Human API endpoint registered? | Human blueprints are mounted with URL prefixes in the OpenAPI registration table while handler bodies remain in `app/routes`; see [Human Web API — Registration and URL ownership](01-human-web-api.md#registration-and-url-ownership). |
| How does Agent Gateway authentication differ from user authentication? | Human routes verify signed JWTs, but the signed role claim is not freshly reloaded from the database and persisted token-version comparison occurs only when both freshness claims exist; role/status changes can therefore leave stale privilege, while password changes can leave existing sessions valid until another version bump or expiry. Agent routes look up hashed `qd_agent_...` tokens and enforce scopes, allowlists, paper/live posture, expiry, and a process-local per-token rate limit rather than a distributed limiter; see [Agent Gateway and MCP — Identity and token model](02-agent-gateway-and-mcp.md#identity-and-token-model), [Users/Auth/Tenancy — JWT and token-version model](07-users-auth-and-tenancy.md#jwt-and-token-version-model), and [Security/Observability — Authentication and authorization layers](10-security-observability.md#authentication-and-authorization-layers). |
| How does MCP reach backend services? | QuantDinger MCP is an external adapter that calls the authoritative `/api/agent/v1/...` REST surface, which then uses backend services; see [Agent Gateway and MCP — MCP as an adapter](02-agent-gateway-and-mcp.md#mcp-as-an-adapter). |
| How is a market or symbol normalized? | Routes and services build canonical market/instrument context before provider- or venue-specific conversion; see [Market Data — Normalization and canonical identity](03-market-data.md#normalization-and-canonical-identity). |
| How does a backtest execute? | Human or Agent input is compiled and bounded, historical data is acquired, and finite execution is dispatched through the documented pipeline; see [Backtesting — Execution pipeline](04-backtesting.md#execution-pipeline). |
| How does a strategy reach the trading worker? | The API persists a durable lifecycle command; a trading worker claims it under command/lease rules and starts or stops its local runtime; see [Strategy Runtime — Command delivery](05-strategy-runtime.md#command-delivery) and [Start flow](05-strategy-runtime.md#start-flow). |
| How is a live order submitted and reconciled? | Reconciliation is path-specific. Normal Strategy V2 persists an intent and pending row before `PendingOrderWorker` submits and attempts to record outcomes. Quick Trade reconciles only persisted `qd_quick_trades` rows with external ids, leaving venue-before-row/external-id gaps. Specialized live grid directly places initial/resting orders and uses its own poller/fill handler with documented recovery gaps. Direct IBKR/Alpaca routes return venue results without a local order row or reconciliation loop; see [Trading Adapters — Purpose and risk boundary](06-trading-adapters.md#purpose-and-risk-boundary), [Quick-trade flow](06-trading-adapters.md#quick-trade-flow), [Strategy order-intent flow](06-trading-adapters.md#strategy-order-intent-flow), and [Reconciliation and recovery](06-trading-adapters.md#reconciliation-and-recovery). |
| How are tenant data and permissions enforced? | Where implemented, explicit authenticated `user_id` predicates and ownership checks combine with route-specific role, permission, scope, and object checks. There is no automatic global ownership middleware or proof of complete legacy-route coverage, and administrative Human routes intentionally perform cross-user operations after admin-role checks; see [Users/Auth/Tenancy — Tenant context and data isolation](07-users-auth-and-tenancy.md#tenant-context-and-data-isolation). |
| Where are credits and memberships checked? | `BillingService` owns credit and membership decisions, while each feature caller defines its charge/refund timing and error behavior; see [Billing and Entitlements — Credits and membership](08-billing-and-entitlements.md#credits-and-membership) and [Entitlement checks](08-billing-and-entitlements.md#entitlement-checks). |
| Which process owns each background job? | Trading owns long-lived strategy/exchange loops and scheduler owns long-lived schedules. When Celery is enabled and a job kind is supported, Celery workers own finite tasks and Beat dispatches periodic tasks; when disabled or unsupported, persisted Agent jobs can execute in the API process's local `ThreadPoolExecutor` fallback. The `legacy` role combines trading/scheduler compatibility services, and migration separately owns schema application; see [Workers, Storage, and Runtime — Process responsibility matrix](09-workers-storage-and-runtime.md#process-responsibility-matrix) and [Scheduler and Celery tasks](09-workers-storage-and-runtime.md#scheduler-and-celery-tasks). |
| Where are audit logs and metrics produced? | Human auth flows emit selected security events and Agent routes attempt gateway audit records. Request/process logs are structured only when `LOG_FORMAT=json`; text is the default. Observability modules expose HTTP/runtime metrics and health signals; see [Security and Observability — Audit and security events](10-security-observability.md#audit-and-security-events), [Request context and structured logging](10-security-observability.md#request-context-and-structured-logging), and [Metrics and health](10-security-observability.md#metrics-and-health). |
| Why was a cross-domain design choice made? | Read the current approach, constraints, alternatives, evidence level, and impact in the [Backend Decision Register](decision-register.md). |

## End-to-end flow index

| Cross-domain flow | Reading path |
| --- | --- |
| Human market-data read | [Human Web API — Representative read flow](01-human-web-api.md#representative-read-flow) → [Market Data — Kline and quote flow](03-market-data.md#kline-and-quote-flow) → [Security/Observability — Request context and structured logging](10-security-observability.md#request-context-and-structured-logging) |
| MCP/Agent backtest | [Agent Gateway and MCP — Job lifecycle and progress](02-agent-gateway-and-mcp.md#job-lifecycle-and-progress) → [Backtesting — Human and Agent entry points](04-backtesting.md#human-and-agent-entry-points) → [Backtesting — Execution pipeline](04-backtesting.md#execution-pipeline) → [Workers/Storage/Runtime — Scheduler and Celery tasks](09-workers-storage-and-runtime.md#scheduler-and-celery-tasks) |
| Human strategy start | [Human Web API — Representative write flow](01-human-web-api.md#representative-write-flow) → [Strategy Runtime — Start flow](05-strategy-runtime.md#start-flow) → [Workers/Storage/Runtime — Trading worker](09-workers-storage-and-runtime.md#trading-worker) |
| Strategy signal to live venue (normal Strategy V2) | [Strategy Runtime — Position and order intent boundaries](05-strategy-runtime.md#position-and-order-intent-boundaries) → persisted intent and pending row → [Trading Adapters — Strategy order-intent flow](06-trading-adapters.md#strategy-order-intent-flow) → `PendingOrderWorker` → [Pending-order synchronization](06-trading-adapters.md#pending-order-synchronization) → [Reconciliation and recovery](06-trading-adapters.md#reconciliation-and-recovery). This path does not describe Quick Trade, specialized live-grid direct/poller execution, or direct IBKR/Alpaca routes. |
| Agent quick trade | [Agent Gateway and MCP — Trading safety gates](02-agent-gateway-and-mcp.md#trading-safety-gates) → [Trading Adapters — Quick-trade flow](06-trading-adapters.md#quick-trade-flow) → row-based reconciliation only when the Quick Trade row and external id persist → [Security/Observability — Audit and security events](10-security-observability.md#audit-and-security-events) |
| Billable operation and payment fulfillment | [Billing and Entitlements — Billable operation flow](08-billing-and-entitlements.md#billable-operation-flow) → [Payment order lifecycle](08-billing-and-entitlements.md#payment-order-lifecycle) → [Chain watchers and confirmation](08-billing-and-entitlements.md#chain-watchers-and-confirmation) → [Failure, expiry, and reconciliation](08-billing-and-entitlements.md#failure-expiry-and-reconciliation) |
| Periodic/background work | [System Overview — Asynchronous task flow](00-system-overview.md#asynchronous-task-flow) → [Workers/Storage/Runtime — Scheduler and Celery tasks](09-workers-storage-and-runtime.md#scheduler-and-celery-tasks) → [Health, retries, and recovery](09-workers-storage-and-runtime.md#health-retries-and-recovery) |

## Evidence levels

The guide uses four labels consistently:

- **代码确认** — verified in linked current-branch implementation or focused
  tests.
- **现有文档确认** — explicitly stated by an existing repository document.
- **合理推断** — a rationale or consequence that follows from verified
  behavior but is not itself an encoded policy.
- **待确认** — a useful boundary, owner decision, or operational contract that
  the inspected evidence does not establish.

Evidence labels are not confidence scores. A source-confirmed behavior can
still expose a risk, and an existing document can be less current than code.
Keep inference separate from policy, and do not convert a gap or preferred
alternative into a confirmed decision. The
[decision-register instructions](decision-register.md#how-to-read-and-update-this-register)
define how cross-domain decisions move between categories.

## Existing documentation relationships

This guide complements rather than replaces the existing documentation:

- [`ARCHITECTURE.md`](../architecture/ARCHITECTURE.md) and
  [`MODULE_BOUNDARIES.md`](../architecture/MODULE_BOUNDARIES.md) define the
  intended layering and module boundaries used as documentary evidence here.
- [`PROCESS_ROLES_AND_TASKS.md`](../architecture/PROCESS_ROLES_AND_TASKS.md)
  records process terminology and task placement. It contains user work in
  progress, so this guide cites but does not rewrite or silently elevate it.
- [`API_CONVENTIONS.md`](../architecture/API_CONVENTIONS.md), the committed
  [Human OpenAPI artifact](../api/openapi.yaml), and the
  [Agent OpenAPI artifact](../agent/agent-openapi.json) remain the interface
  contracts.
- [`AI_INTEGRATION_DESIGN.md`](../agent/AI_INTEGRATION_DESIGN.md) supplies
  integration intent; current Agent/MCP behavior is verified separately in the
  corresponding domain document.
- The [backend contributor and operator README](../../backend_api_python/README.md)
  remains the quick reference for setup, runtime commands, storage, health, and
  quality checks.
- The deployment [Observability guide](../deployment/OBSERVABILITY.md) covers
  monitoring setup; [Security and Observability](10-security-observability.md)
  explains what the current code emits and what remains operational policy.

When these documents disagree, verify current source and focused tests, record
the discrepancy with the correct evidence label, and seek an explicit decision
before changing a contract or architecture boundary.

## Maintenance rules

1. Update the affected domain document when behavior, ownership, a durable
   boundary, or a cross-domain flow changes. Link current source or focused
   tests and retain the evidence label.
2. Update the [decision register](decision-register.md) with any cross-domain
   choice, alternative, constraint, evidence level, and impact. Do not describe
   an option as rejected or superseded without repository evidence.
3. Keep this domain, role, question, and flow index synchronized with renamed
   sections or new stable entry points. Use relative links and run the
   repository documentation and mojibake checks.
4. Do not invent personnel owners. Record unresolved policy or operational
   ownership in the owner-confirmation queue until the responsible project
   owner confirms it.
5. Do not copy credentials, tokens, private keys, customer data, or
   secret-bearing payloads into documentation, examples, logs, or reports.
6. Preserve current caveats: authenticated user ownership is not a proven
   organization-tenant model; health is detection rather than remediation; and
   idempotency mechanisms do not establish universal exactly-once effects.

The current owner-confirmation queue is maintained in
[Items requiring owner confirmation](decision-register.md#items-requiring-owner-confirmation):

- whether to retain user-only ownership or introduce a separate
  tenant/organization model;
- distributed admission, quota, and abuse policy;
- production credential/bootstrap and password-hash enforcement;
- Human JWT freshness and revocation policy;
- trusted-proxy and client-IP parsing policy;
- audit completeness, safe Agent error disclosure, and diagnostic exposure;
- capability-specific recovery for ambiguous external side effects;
- billing entitlement and refund consistency;
- observability ownership, alerts, retention, RTO/RPO, backups, and incident
  runbooks;
- mandatory Redis workload separation outside the declared Compose topology.

Keep these items as **待确认** until an explicit decision is implemented or
governed by an authoritative project document; then update both the register
and every affected domain document.
