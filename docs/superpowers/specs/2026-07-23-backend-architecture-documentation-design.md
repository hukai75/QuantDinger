# Backend Architecture Documentation Design

## 1. Purpose

Create a durable, evidence-backed documentation set for `backend_api_python` so that a
new developer or AI agent can quickly answer:

- what each core backend domain owns;
- how requests, tasks, data, and state move through the system;
- which files, services, tables, workers, and tests implement the behavior;
- why the current design exists, including constraints and trade-offs;
- how to extend a domain without bypassing its security, tenancy, or runtime boundaries.

The documentation must explain mechanisms and rationale rather than paraphrasing source
files.

## 2. Scope

The documentation covers:

1. backend system boundaries and end-to-end execution paths;
2. Human Web API;
3. Agent Gateway and the relationship between REST, MCP, and shared services;
4. market registration, market data providers, normalization, caching, and visibility;
5. backtesting;
6. strategy lifecycle and runtime execution;
7. broker and exchange trading adapters, orders, reconciliation, and credentials;
8. users, authentication, authorization, and tenancy;
9. billing, credits, membership, payment, and entitlement checks;
10. process roles, workers, PostgreSQL, Redis, Celery, scheduling, and storage;
11. security, audit, observability, failures, and recovery;
12. a cross-domain decision register.

## 3. Non-goals

- Do not modify backend behavior or refactor source code.
- Do not duplicate every route, function, class, or configuration key.
- Do not invent historical decisions, personnel, or ownership assignments.
- Do not replace OpenAPI, deployment guides, or strategy authoring guides.
- Do not document secrets or copy credential values from runtime configuration.
- Do not overwrite user changes in `AGENTS.md` or
  `docs/architecture/PROCESS_ROLES_AND_TASKS.md`.

## 4. Information Architecture

Create the following documentation set:

```text
docs/backend/
├── README.md
├── 00-system-overview.md
├── 01-human-web-api.md
├── 02-agent-gateway-and-mcp.md
├── 03-market-data.md
├── 04-backtesting.md
├── 05-strategy-runtime.md
├── 06-trading-adapters.md
├── 07-users-auth-and-tenancy.md
├── 08-billing-and-entitlements.md
├── 09-workers-storage-and-runtime.md
├── 10-security-observability.md
└── decision-register.md
```

Add a discoverability link from `backend_api_python/README.md`. Do not use the untracked
project `AGENTS.md` as the documentation entry point.

### 4.1 Index behavior

`docs/backend/README.md` must provide:

- a system-level summary;
- a domain ownership table;
- reading paths by role, such as API developer, strategy developer, operator, security
  reviewer, and AI agent;
- reading paths by question, such as “where is authentication enforced?” or “how does a
  strategy command reach a worker?”;
- links to existing architecture, API, Agent Gateway, deployment, and strategy guides;
- documentation maintenance rules.

### 4.2 Standard domain template

Each domain document uses the same structure:

1. purpose;
2. responsibilities and explicit non-responsibilities;
3. code ownership boundary, expressed as modules rather than unverified people;
4. entry points and key implementation files;
5. request, data, and state flow;
6. implementation mechanisms and algorithms;
7. upstream and downstream dependencies;
8. design decisions and rationale;
9. security, authorization, tenancy, concurrency, and idempotency;
10. failure modes and recovery;
11. correct extension path;
12. tests and verification evidence;
13. known limitations and items requiring owner confirmation;
14. related documents.

Use Mermaid only when a cross-module flow is materially clearer as a diagram. Keep code
snippets short and link to source instead of copying implementations.

## 5. Evidence Model

Every important architectural statement must have one of these evidence levels:

| Evidence level | Meaning |
| --- | --- |
| `代码确认` | Directly demonstrated by current source, schema, runtime configuration, or tests. |
| `现有文档确认` | Explicitly stated in an existing project document. |
| `合理推断` | Strongly suggested by implementation, but no historical decision record exists. |
| `待确认` | The implementation does not safely reveal the intended reason or ownership. |

Important claims should link to one or more of:

- source files and relevant line numbers;
- migrations or table definitions;
- tests;
- existing architecture documents;
- process and Docker configuration.

Historical motivation must not be promoted from `合理推断` to a confirmed decision
without code evidence, formal documentation, or explicit owner confirmation.

## 6. Decision Records

Use the following table shape in domain documents and in `decision-register.md`:

| Decision | Current approach | Reason and constraints | Rejected or alternative approach | Evidence level | Impact |
| --- | --- | --- | --- | --- | --- |

The decision register should prioritize cross-domain choices, including:

- routes and Agent Gateway sharing service-layer behavior;
- REST remaining the source of truth while MCP adapts a curated surface;
- API, scheduler, trading worker, and Celery process separation;
- PostgreSQL as durable state and Redis instances having distinct cache/job roles;
- strategy runtime isolation and command delivery;
- market and symbol normalization boundaries;
- credential encryption and reference-based access;
- tenant filtering and high-risk operation gates;
- idempotency, audit, and reconciliation boundaries;
- billing and entitlement checks remaining separate from execution logic.

Only record decisions supported by evidence. Unknown historical alternatives remain
explicitly marked as inference or pending confirmation.

## 7. Analysis Method

Trace implementation from external entry point to durable effect:

```text
Human API / Agent Gateway / command / Celery task
  → authentication and validated input
  → route or task handler
  → service/domain logic
  → market, provider, backtest, strategy, or trading adapter
  → PostgreSQL, Redis, worker command, or external system
  → audit, metrics, notification, and response
```

For each domain:

1. inventory routes, services, tables, workers, adapters, and tests;
2. select representative end-to-end paths rather than enumerating everything;
3. verify responsibility boundaries against current architecture documents;
4. identify security, tenancy, idempotency, and recovery controls;
5. record rationale with an evidence level;
6. cross-check names and links against the current tree.

## 8. Cross-domain Flows to Explain

At minimum, the documentation must explain:

- Human API request to service and persistence;
- Agent token to Agent Gateway scope enforcement and shared service behavior;
- MCP client to QuantDinger MCP to Agent Gateway;
- market symbol request through registry/provider/normalization/cache;
- backtest submission through execution and persisted result;
- strategy create/start/stop through commands and trading worker state;
- order request through credential resolution, adapter execution, ledger, and
  reconciliation;
- user login through token/session validation and tenant context;
- billable operation through entitlement and credit accounting;
- scheduler/Celery task through worker execution, retries, and observability.

## 9. Validation

The completed documentation must pass:

- source path and Markdown link checks;
- repository documentation checks;
- mojibake/encoding checks;
- a scan for placeholders such as `TBD`, incomplete `TODO`, and invented owners;
- consistency review across domain ownership, process roles, data stores, and API
  boundaries;
- `git diff --check`.

No backend test suite is required because business code is not changed. Relevant existing
tests must still be cited as behavioral evidence.

## 10. Completion Criteria

The documentation is complete when:

- every listed domain has its own document;
- the index supports both role-based and question-based discovery;
- every domain contains at least one verified end-to-end flow;
- important design rationale has an evidence level;
- Human API, Agent Gateway, MCP, synchronous API work, asynchronous tasks, strategy
  runtime, and trading execution are clearly distinguished;
- extension guidance identifies the correct module and required tests;
- links and symbol names match the current repository;
- no secret, password, token, or private credential value appears in the documentation;
- existing unrelated user modifications remain untouched.

## 11. Maintenance Rules

- Update the relevant domain document when a core execution path changes.
- Update dependency and security sections when adding a market, provider, broker,
  exchange, worker, or high-risk Agent tool.
- Preserve previous decisions in the register when useful, but clearly mark them as
  superseded.
- Keep current behavior separate from proposals and future work.
- Prefer links to source and tests over copied implementation.
- Re-run documentation and encoding checks after documentation changes.

