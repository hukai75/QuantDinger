# Backend System Overview

## Purpose and scope

**代码确认。** QuantDinger uses one Python backend image in several explicit runtime roles: `api`, `trading`, `scheduler`, and `celery`; an unset role falls back to `legacy` ([`backend_api_python/app/runtime/roles.py:9-23`](../../backend_api_python/app/runtime/roles.py#L9-L23)). This overview is the shared vocabulary for the backend's HTTP, asynchronous, scheduled, and strategy-runtime paths.

**现有文档确认。** The backend directory contains the Flask API, services, workers, migrations, OpenAPI integration, and tests ([`backend_api_python/README.md:1-4`](../../backend_api_python/README.md#L1-L4)). This document describes current boundaries; it does not propose a refactor or change runtime behavior.

> **现有文档确认 — usage warning.** [`docs/architecture/PROCESS_ROLES_AND_TASKS.md`](../architecture/PROCESS_ROLES_AND_TASKS.md) contains user work in progress. Cite it for its stated process terminology, but do not rewrite it here or elevate an unverified detail to a code-confirmed fact.

Evidence labels used below: **代码确认** is verified in the linked current-branch source; **现有文档确认** is stated in an existing project document; **合理推断** explains a consequence of verified behavior; **待确认** marks a useful boundary not established by the inspected evidence.

## Responsibility boundaries

| Surface | Current responsibility | Boundary evidence |
| --- | --- | --- |
| Human API | Human-facing `/api/...` routes and OpenAPI registration. | **代码确认.** [`app/routes/__init__.py:7-13`](../../backend_api_python/app/routes/__init__.py#L7-L13) initializes OpenAPI and separately mounts the agent gateway; human blueprints are registered in [`app/openapi/register.py:56-113`](../../backend_api_python/app/openapi/register.py#L56-L113). |
| Agent Gateway | A separate, versioned `/api/agent/v1` surface for agents. | **代码确认.** [`app/routes/agent_v1/__init__.py:1-11`](../../backend_api_python/app/routes/agent_v1/__init__.py#L1-L11) documents the distinct identity/audit/capability boundary, and [`:34-50`](../../backend_api_python/app/routes/agent_v1/__init__.py#L34-L50) mounts it. |
| Services and adapters | Domain use cases, market-data access, and venue-specific integration live below the HTTP facades. | **现有文档确认.** [`docs/architecture/ARCHITECTURE.md:26-38`](../architecture/ARCHITECTURE.md#L26-L38) assigns module ownership; [`MODULE_BOUNDARIES.md:46-68`](../architecture/MODULE_BOUNDARIES.md#L46-L68) specifies route, service, and adapter rules. |
| Durable execution | The trading worker owns strategy-runtime command processing and runtime leases; Celery owns finite tasks. | **代码确认.** [`app/workers/trading.py:42-69`](../../backend_api_python/app/workers/trading.py#L42-L69) is the durable command loop; [`app/celery_app.py:25-80`](../../backend_api_python/app/celery_app.py#L25-L80) defines Celery queues and periodic dispatch. |

## Application layering

**现有文档确认.** The current ownership contract is `routes` for HTTP mapping, `openapi` for schemas/metadata, `services` for workflows, `services/live_trading` for venue adapters, `data_sources` and `data_providers` for market data, `utils` for low-level helpers, `config` for configuration, and `migrations` for schema/seed data ([`docs/architecture/MODULE_BOUNDARIES.md:6-19`](../architecture/MODULE_BOUNDARIES.md#L6-L19)).

**代码确认.** `create_app()` configures Flask, conditionally registers HTTP routes, and always invokes startup hooks ([`backend_api_python/app/__init__.py:127-155`](../../backend_api_python/app/__init__.py#L127-L155)). The `register_http_routes=False` path is used by the trading, scheduler, and Celery entry paths, so those roles obtain Flask application context without exposing HTTP routes ([`app/commands/trading_worker.py:9-25`](../../backend_api_python/app/commands/trading_worker.py#L9-L25), [`app/commands/scheduler.py:8-25`](../../backend_api_python/app/commands/scheduler.py#L8-L25), [`app/celery_app.py:15-22`](../../backend_api_python/app/celery_app.py#L15-L22)).

**待确认.** This overview does not assign ownership below module paths or infer any personnel ownership; repository history and deployment ownership are outside the inspected sources.

## Runtime process topology

**代码确认.** Docker Compose starts the migration job before the API and worker services, and assigns API, trading, scheduler, and Celery runtime roles ([`docker-compose.yml:160-203`](../../docker-compose.yml#L160-L203), [`:267-380`](../../docker-compose.yml#L267-L380)).

```mermaid
flowchart LR
    human["Human API clients"] --> human_api
    agent["Agent Gateway clients"] --> gateway
    subgraph api_process["API process"]
        direction TB
        human_api["Human API\napp/routes + app/openapi"]
        gateway["Agent Gateway\n/api/agent/v1 (mounted route surface)"]
    end
    human_api --> services["Services and adapters"]
    gateway --> services
    human_api --> commands["Strategy command rows"]
    commands --> trading["Trading worker\nstrategy runtime + exchange services"]
    scheduler["Scheduler worker\nlong-lived scheduler services"] --> services
    beat["Celery Beat\nperiodic dispatch"] --> jobs["redis-jobs\nCelery broker/result tier"]
    services --> jobs
    jobs --> celery["Celery worker\nfinite tasks"]
    celery --> services
    services --> cache["redis\nevictable application cache"]
    human_api --> pg["PostgreSQL\nsystem-of-record state"]
    gateway --> pg
    trading --> pg
    scheduler --> pg
    celery --> pg
```

| Process role | Entrypoint and scope | Source |
| --- | --- | --- |
| Migration | Fail-fast schema application before dependent services start. | **代码确认.** [`docker-compose.yml:160-180`](../../docker-compose.yml#L160-L180); [`app/commands/migrate.py:1-13`](../../backend_api_python/app/commands/migrate.py#L1-L13). |
| API | HTTP process with `QD_PROCESS_ROLE=api`; it serves the human API and mounts the Agent Gateway. | **代码确认.** [`docker-compose.yml:185-235`](../../docker-compose.yml#L185-L235); [`app/routes/__init__.py:7-13`](../../backend_api_python/app/routes/__init__.py#L7-L13). |
| Trading | Long-running strategy command processor, strategy-runtime lease owner, and global trading-service lease owner. | **代码确认.** [`docker-compose.yml:267-292`](../../docker-compose.yml#L267-L292); [`app/commands/trading_worker.py:9-25`](../../backend_api_python/app/commands/trading_worker.py#L9-L25); [`app/workers/trading.py:231-260`](../../backend_api_python/app/workers/trading.py#L231-L260). |
| Scheduler | Long-running scheduler services under a renewable global process lease. | **代码确认.** [`docker-compose.yml:298-322`](../../docker-compose.yml#L298-L322); [`app/commands/scheduler.py:8-53`](../../backend_api_python/app/commands/scheduler.py#L8-L53). |
| Celery worker | Consumes finite jobs from the `jobs`, `ai`, and `maintenance` queues. | **代码确认.** [`docker-compose.yml:328-354`](../../docker-compose.yml#L328-L354); [`app/celery_app.py:25-58`](../../backend_api_python/app/celery_app.py#L25-L58). |
| Celery Beat | Dispatches the configured periodic tasks and uses the `celery` process role. | **代码确认.** [`docker-compose.yml:360-380`](../../docker-compose.yml#L360-L380); [`app/celery_app.py:59-80`](../../backend_api_python/app/celery_app.py#L59-L80). |
| Legacy | Compatibility/default role when `QD_PROCESS_ROLE` is absent; it is not a Compose service name. | **代码确认.** [`app/runtime/roles.py:9-23`](../../backend_api_python/app/runtime/roles.py#L9-L23). |

## Synchronous request flow

**代码确认.** A synchronous HTTP request enters the API process created by `create_app()`, which conditionally calls `register_routes()` ([`backend_api_python/app/__init__.py:127-155`](../../backend_api_python/app/__init__.py#L127-L155)). `register_routes()` initializes the human OpenAPI blueprints and then registers the Agent Gateway ([`app/routes/__init__.py:7-13`](../../backend_api_python/app/routes/__init__.py#L7-L13)); `init_openapi()` registers the human blueprints ([`app/openapi/__init__.py:111-149`](../../backend_api_python/app/openapi/__init__.py#L111-L149)).

**现有文档确认.** The intended route boundary is request parsing, authentication, service invocation, and HTTP response mapping; routes must not start background threads or perform long workflows inline ([`docs/architecture/ARCHITECTURE.md:70-89`](../architecture/ARCHITECTURE.md#L70-L89)).

| Work type | Caller-to-owner path | Completion boundary |
| --- | --- | --- |
| API request | Human or agent client → API route → service/adapter → HTTP response. | **代码确认.** HTTP routes are registered only when `register_http_routes=True` ([`app/__init__.py:127-153`](../../backend_api_python/app/__init__.py#L127-L153)). |
| Celery task | Producer → `redis-jobs` → Celery worker → persisted result/progress. | **代码确认.** The broker/result URLs are configured on Celery ([`app/celery_app.py:25-44`](../../backend_api_python/app/celery_app.py#L25-L44)); Agent jobs persist before dispatch ([`app/utils/agent_jobs.py:76-161`](../../backend_api_python/app/utils/agent_jobs.py#L76-L161)). |
| Scheduled task | Celery Beat → configured Celery task → Celery worker. The separate scheduler process owns long-lived scheduler services, not this Beat dispatch. | **代码确认.** Beat schedules finite tasks ([`app/celery_app.py:59-80`](../../backend_api_python/app/celery_app.py#L59-L80)); the scheduler entrypoint acquires its own process lease ([`app/commands/scheduler.py:27-53`](../../backend_api_python/app/commands/scheduler.py#L27-L53)). |
| Strategy runtime command | API route → durable PostgreSQL command → trading worker → leased runtime. | **代码确认.** The command client enqueues lifecycle commands ([`app/services/strategy_command_client.py:26-55`](../../backend_api_python/app/services/strategy_command_client.py#L26-L55)); the worker claims and executes them ([`app/workers/trading.py:42-60`](../../backend_api_python/app/workers/trading.py#L42-L60)). |

## Asynchronous task flow

**代码确认.** A supported Agent Gateway backtest is a verified asynchronous flow: the endpoint imports and submits through `submit_job` ([`backend_api_python/app/routes/agent_v1/backtests.py:10-20`](../../backend_api_python/app/routes/agent_v1/backtests.py#L10-L20)); `submit_job` persists a queued `qd_agent_jobs` row and, when Celery is enabled, calls `execute_agent_job.delay(job_id)` ([`app/utils/agent_jobs.py:76-161`](../../backend_api_python/app/utils/agent_jobs.py#L76-L161)). The Celery task reloads the persisted job, sets execution status, runs the supported kind, and persists result or failure ([`app/tasks/agent_jobs.py:13-67`](../../backend_api_python/app/tasks/agent_jobs.py#L13-L67)).

**合理推断.** Persisting the job before dispatch makes the durable job row the recovery/observation point if an API process exits after accepting the request; it does not guarantee that every job kind uses Celery because unsupported kinds fall back to a local executor ([`app/utils/agent_jobs.py:142-154`](../../backend_api_python/app/utils/agent_jobs.py#L142-L154)).

## Strategy command flow

**代码确认 — verified end-to-end flow.** `POST /api/strategies/<strategy_id>/start` updates the desired strategy status, obtains the executor, starts it, and can return `202` while the command remains queued ([`backend_api_python/app/routes/strategy.py:123-144`](../../backend_api_python/app/routes/strategy.py#L123-L144)). In the API role with strategy commands enabled, `get_trading_executor()` returns `StrategyCommandClient` instead of a local `TradingExecutor` ([`backend_api_python/app/startup.py:21-33`](../../backend_api_python/app/startup.py#L21-L33)).

**代码确认.** The client inserts a lifecycle command into `qd_strategy_commands` ([`app/services/strategy_command_repository.py:51-105`](../../backend_api_python/app/services/strategy_command_repository.py#L51-L105)). The trading worker claims one eligible command using `FOR UPDATE ... SKIP LOCKED`, marks it processing with a lease, and executes it ([`app/services/strategy_command_repository.py:107-154`](../../backend_api_python/app/services/strategy_command_repository.py#L107-L154), [`app/workers/trading.py:42-60`](../../backend_api_python/app/workers/trading.py#L42-L60)). For a start command, the worker acquires a strategy runtime lease before starting the executor and releases it on start failure ([`app/workers/trading.py:127-146`](../../backend_api_python/app/workers/trading.py#L127-L146)).

**代码确认.** Runtime ownership is renewable and fenced in `qd_strategy_runtime_leases` ([`app/services/strategy_command_repository.py:231-283`](../../backend_api_python/app/services/strategy_command_repository.py#L231-L283)); lost renewals stop the local runtime ([`app/workers/trading.py:180-196`](../../backend_api_python/app/workers/trading.py#L180-L196)).

## Storage and state ownership

| Store | Owns | Evidence |
| --- | --- | --- |
| PostgreSQL | System-of-record data, durable strategy commands, runtime/process leases, and worker heartbeats. | **现有文档确认.** [`backend_api_python/README.md:27-36`](../../backend_api_python/README.md#L27-L36). **代码确认.** The command, lease, heartbeat, and process-lease tables are defined in [`migrations/init.sql:1722-1785`](../../backend_api_python/migrations/init.sql#L1722-L1785). |
| `redis` | Evictable application-cache role. | **代码确认.** Its Compose command configures `allkeys-lru` ([`docker-compose.yml:116-137`](../../docker-compose.yml#L116-L137)). |
| `redis-jobs` | Celery broker/result role, with persistence and a non-evicting memory policy. | **代码确认.** Its Compose command enables AOF and `noeviction` ([`docker-compose.yml:138-158`](../../docker-compose.yml#L138-L158)); Celery loads broker and result URLs ([`app/celery_app.py:25-28`](../../backend_api_python/app/celery_app.py#L25-L28)). |

**合理推断.** Separating the two Redis roles prevents an application-cache eviction policy from directly controlling the configured Celery queue tier; this is a deployment boundary, not a claim of exactly-once task delivery.

## Why these boundaries exist

**现有文档确认.** Routes are kept free of long-running work and exchange-specific logic, while services own use-case flow and adapters normalize external APIs ([`docs/architecture/ARCHITECTURE.md:70-103`](../architecture/ARCHITECTURE.md#L70-L103)).

**代码确认.** The implementation applies role isolation at startup: `api` and `celery` start no process-local background services, while `trading` and `scheduler` are controlled by their dedicated entrypoints ([`backend_api_python/app/startup.py:195-224`](../../backend_api_python/app/startup.py#L195-L224)).

**合理推断.** These boundaries make failure domains easier to reason about: a request-serving process does not need to be the owner of a long-lived strategy loop, and finite work can be queued independently of HTTP response lifetime. The source establishes the separation; the operational benefit is an inference.

## Failure isolation and recovery

**代码确认.** Compose requires a successful migration process before API and worker services start ([`docker-compose.yml:195-203`](../../docker-compose.yml#L195-L203), [`:274-280`](../../docker-compose.yml#L274-L280), [`:305-311`](../../docker-compose.yml#L305-L311)).

**代码确认.** Strategy commands in `processing` status become eligible for claim after lease expiry, while commands beyond the maximum attempts are marked failed ([`app/services/strategy_command_repository.py:107-154`](../../backend_api_python/app/services/strategy_command_repository.py#L107-L154), [`:394-415`](../../backend_api_python/app/services/strategy_command_repository.py#L394-L415)). A stopped trading or scheduler worker records its stopped state ([`app/workers/trading.py:61-69`](../../backend_api_python/app/workers/trading.py#L61-L69), [`app/commands/scheduler.py:50-53`](../../backend_api_python/app/commands/scheduler.py#L50-L53)).

**代码确认.** Celery is configured for late acknowledgements and worker-loss rejection, which supports re-delivery behavior at the queue layer ([`app/celery_app.py:34-44`](../../backend_api_python/app/celery_app.py#L34-L44)).

**待确认.** Recovery objectives, alert thresholds, and production runbooks are not specified by the inspected sources and should not be inferred from the health-check configuration alone.

## Extension rules

**现有文档确认.** Keep HTTP parsing and response mapping in `app/routes`; put business orchestration in `app/services`; keep exchange/broker normalization in `app/services/live_trading`; and keep raw market access separate from trading-state mutation ([`docs/architecture/MODULE_BOUNDARIES.md:6-19`](../architecture/MODULE_BOUNDARIES.md#L6-L19)).

**现有文档确认.** Add finite, serializable, retryable work to Celery; keep long-lived strategy loops, exchange polling, broker sessions, and grid runtime state in the trading process ([`docs/architecture/PROCESS_ROLES_AND_TASKS.md:24-38`](../architecture/PROCESS_ROLES_AND_TASKS.md#L24-L38)).

**代码确认.** New process-local startup work must be assigned to a role rather than relying on the API default: startup hooks deliberately return for `api` and `celery`, and dedicated commands set `trading` or `scheduler` before creating the app ([`app/startup.py:195-211`](../../backend_api_python/app/startup.py#L195-L211), [`app/commands/trading_worker.py:9-17`](../../backend_api_python/app/commands/trading_worker.py#L9-L17), [`app/commands/scheduler.py:8-17`](../../backend_api_python/app/commands/scheduler.py#L8-L17)).

## Evidence and related documents

- **代码确认:** application factory and startup: [`backend_api_python/app/__init__.py:127-155`](../../backend_api_python/app/__init__.py#L127-L155), [`backend_api_python/app/startup.py:195-252`](../../backend_api_python/app/startup.py#L195-L252).
- **代码确认:** process roles and Compose topology: [`backend_api_python/app/runtime/roles.py:9-30`](../../backend_api_python/app/runtime/roles.py#L9-L30), [`docker-compose.yml:116-158`](../../docker-compose.yml#L116-L158), [`docker-compose.yml:160-380`](../../docker-compose.yml#L160-L380).
- **代码确认:** durable strategy command ownership: [`backend_api_python/app/workers/trading.py:42-69`](../../backend_api_python/app/workers/trading.py#L42-L69), [`backend_api_python/app/services/strategy_command_repository.py:51-154`](../../backend_api_python/app/services/strategy_command_repository.py#L51-L154).
- **现有文档确认:** [`docs/architecture/ARCHITECTURE.md:15-103`](../architecture/ARCHITECTURE.md#L15-L103), [`docs/architecture/MODULE_BOUNDARIES.md:1-77`](../architecture/MODULE_BOUNDARIES.md#L1-L77), and the work-in-progress [`docs/architecture/PROCESS_ROLES_AND_TASKS.md:1-53`](../architecture/PROCESS_ROLES_AND_TASKS.md#L1-L53).
