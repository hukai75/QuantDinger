# Workers, Storage, and Runtime

## Purpose and process model

**代码确认。** QuantDinger deploys one backend image in explicit `api`, `trading`, `scheduler`, and `celery` roles. An unset role falls back to the compatibility `legacy` role, while an unknown value fails fast ([`app/runtime/roles.py:9-23`](../../backend_api_python/app/runtime/roles.py#L9-L23)). The migration process is a separate one-shot command rather than a `QD_PROCESS_ROLE` value ([`app/commands/migrate.py:1-13`](../../backend_api_python/app/commands/migrate.py#L1-L13)).

**代码确认。** The application factory can create a Flask application without registering HTTP routes. The trading and scheduler commands use that mode immediately; a Celery task creates the same non-HTTP application lazily on its first invocation ([`app/__init__.py:127-155`](../../backend_api_python/app/__init__.py#L127-L155), [`app/commands/trading_worker.py:9-25`](../../backend_api_python/app/commands/trading_worker.py#L9-L25), [`app/commands/scheduler.py:8-25`](../../backend_api_python/app/commands/scheduler.py#L8-L25), [`app/celery_app.py:11-22`](../../backend_api_python/app/celery_app.py#L11-L22)).

**代码确认。** Startup hooks launch no process-local background services for `api` or `celery`; dedicated entrypoints control the `trading` and `scheduler` roles. Only `legacy` startup combines trading support, scheduler services, and runtime restoration in one process ([`app/startup.py:195-212`](../../backend_api_python/app/startup.py#L195-L212)).

> **Boundary warning:** Do not run strategy or broker polling loops in the API process. The API role must keep request handling bounded; the current compatibility path may persist an Agent job and submit that finite work to a process-local thread pool when Celery is disabled or the job kind lacks Celery support, but this does not authorize long-lived trading or scheduler loops. Do not point cache clients and Celery clients at one interchangeable Redis tier: their persistence and eviction requirements conflict.

> **现有文档确认 — work-in-progress caveat.** [`docs/architecture/PROCESS_ROLES_AND_TASKS.md`](../architecture/PROCESS_ROLES_AND_TASKS.md) is user work in progress. It is useful terminology context, but this document treats only linked source, schema, Compose configuration, and tests as confirmation of current behavior.

Evidence labels used below are **代码确认** for current source/configuration/test behavior, **现有文档确认** for a statement made by another project document, **合理推断** for an operational consequence of verified behavior, and **待确认** where the repository does not establish the intended policy.

```mermaid
flowchart LR
    migration["Migration process<br/>strict schema/seed apply"] --> pg["PostgreSQL<br/>canonical durable state"]
    clients["HTTP clients"] --> api["API process<br/>bounded request work"]
    api --> pg
    api -. "recomputable cache" .-> cache["cache Redis<br/>TTL + allkeys-lru"]
    api --> jobs["Celery Redis<br/>broker DB + result DB"]
    beat["Celery Beat<br/>periodic dispatch"] --> jobs
    jobs --> celery["Celery worker<br/>finite jobs"]
    celery --> pg
    scheduler["Scheduler worker<br/>long-lived schedulers"] --> pg
    scheduler -. "optional application cache" .-> cache
    pg --> trading["Trading worker<br/>commands + leased runtimes"]
    trading --> pg
    trading -. "optional application cache" .-> cache
```

**代码确认。** The Docker topology is encoded in the migration, backend, trading, scheduler, Celery worker, and Celery Beat service definitions ([`docker-compose.yml:160-203`](../../docker-compose.yml#L160-L203), [`docker-compose.yml:267-387`](../../docker-compose.yml#L267-L387)). The diagram shows ownership and data flow, not a claim that every process performs every possible read shown.

## Process responsibility matrix

| Process or store | Durable state | Transient state | Allowed background work | Startup dependencies | Recovery behavior |
| --- | --- | --- | --- | --- | --- |
| API process | Writes canonical business records, durable strategy commands, and durable job rows to PostgreSQL through routes/services/repositories; it does not own a runtime loop. | Requests, Flask/Gunicorn state, finite threads used by the Agent-job compatibility fallback, and per-process memory/cache clients. | Bounded request work and explicit dispatch. A persisted Agent job may run in a local `ThreadPoolExecutor` when Celery is disabled or its kind lacks Celery support; startup hooks still launch no long-lived trading or scheduler service ([`app/utils/agent_jobs.py:55-69`](../../backend_api_python/app/utils/agent_jobs.py#L55-L69), [`app/utils/agent_jobs.py:142-154`](../../backend_api_python/app/utils/agent_jobs.py#L142-L154)). | Compose waits for healthy PostgreSQL, cache Redis, Celery Redis, and successful migration. | A process restart discards request/process memory, including in-flight local fallback execution. Persisted commands and job rows remain observable; clients must retry an interrupted HTTP request according to endpoint idempotency. **合理推断:** process restart alone cannot prove whether an interrupted request committed. |
| Migration process | Applies schema and seed SQL to PostgreSQL and commits the successful apply. | One database connection/pool, loaded SQL text, and permission-probe state. | One fail-fast migration invocation only; no HTTP, schedules, or worker loop. | Healthy PostgreSQL. | Exits after one attempt and has `restart: "no"`. A failure prevents dependent Compose services from passing `service_completed_successfully`; operator correction and rerun are required. |
| Scheduler worker | PostgreSQL holds its process lease, heartbeat, and durable effects produced by scheduler-owned services. | Leader flag, renewal timer, portfolio monitor, USDT order worker, indicator-alert worker, and boot-time market-catalog sync. | Long-lived non-Celery scheduler services only. | Healthy PostgreSQL and cache Redis, then successful migration. | A replacement may acquire the process lease after expiry. The current leader exits its loop if renewal fails and marks its heartbeat stopped during graceful shutdown. |
| Trading worker | PostgreSQL holds desired strategy status, lifecycle commands, command attempts/results, strategy/process leases, worker heartbeat, and trading/runtime records. | `TradingExecutor`, live strategy loops, broker/exchange sessions, pending-order/grid support services, and locally running strategy IDs. | Long-lived strategy execution and exchange-facing support work; no HTTP serving. The global process lease gates support services, not the worker's command loop or restoration attempts. | Healthy PostgreSQL and cache Redis, then successful migration. | On startup each worker attempts desired-strategy restoration, but starts a strategy only after acquiring that strategy's runtime lease. Expired command leases become reclaimable; lost runtime leases stop local runtimes; failures are delayed and retried up to the configured attempt limit. |
| Celery worker | Canonical task/domain status belongs in PostgreSQL where the task implements it; broker delivery and result metadata live in Celery Redis. | Executing task state, lazily created Flask context, and Celery child-process state. | Finite serializable jobs from `jobs`, `ai`, and `maintenance`; no strategy runtime loop. | Healthy PostgreSQL, cache Redis, and Celery Redis, then successful migration. | Late acknowledgement and worker-loss rejection allow redelivery after worker loss. Ordinary exceptions retry only where a task declares retry behavior; task effects therefore need idempotency. |
| Celery Beat | No canonical business state. Its schedule cursor file is placed under the shared backend data volume. | The Beat scheduler process and next-due calculations. | Periodic dispatch only; the Celery worker performs the task. | Healthy PostgreSQL and Celery Redis, then successful migration. | Compose restarts an exited process under its restart policy. The health check proves PID 1 is alive, not that periodic tasks are executing or PostgreSQL heartbeats are fresh. |
| PostgreSQL | System of record for users, strategies, jobs, trading data, lifecycle commands, leases, and worker heartbeats. | Transactions, advisory/row locks, connections, and the application pools that borrow them. | Database durability, locking, and query execution; application loops do not belong in the database tier. | Its configured data volume and server initialization. | Transaction errors are rolled back by the connection context; broken connections are discarded. Container data is mounted to persistent storage, but backup/restore objectives are not specified here. |
| cache Redis | None by contract; values must be safe to miss, expire, or evict. | Namespaced JSON cache values with TTLs. | Application caching only. | Independent Redis process; Compose consumers wait for its ping health check. | Code can fall back to in-process memory when caching is disabled or Redis connection fails. The Compose stack is stricter and waits for Redis health before starting its consumers. |
| Celery Redis (`redis-jobs`) | Persistent operational queue/result data via AOF, snapshots, and a volume; it is not the canonical business database. | Enqueued messages, result metadata, and finite-work coordination keys such as fast-analysis in-flight guards. | Celery broker, result backend, and task coordination only. | Independent Redis process and persistent volume. | AOF/snapshot configuration supports restart recovery and `noeviction` avoids cache-style eviction. **合理推断:** this improves queue survivability but does not provide exactly-once execution or replace PostgreSQL job state. |

Matrix evidence: role gating and startup ownership are verified in [`app/startup.py:195-252`](../../backend_api_python/app/startup.py#L195-L252); Compose dependencies and health checks are in [`docker-compose.yml:160-203`](../../docker-compose.yml#L160-L203) and [`docker-compose.yml:267-387`](../../docker-compose.yml#L267-L387); Redis policies are in [`docker-compose.yml:113-158`](../../docker-compose.yml#L113-L158); command, lease, and heartbeat tables are in [`migrations/init.sql:1719-1785`](../../backend_api_python/migrations/init.sql#L1719-L1785).

## Startup and migration order

**代码确认。** The Docker runtime follows this gate sequence:

1. PostgreSQL starts with a persistent data mount, an initialization SQL mount, and a `pg_isready` health check. Both Redis services start independently and expose ping health checks ([`docker-compose.yml:81-111`](../../docker-compose.yml#L81-L111), [`docker-compose.yml:113-158`](../../docker-compose.yml#L113-L158)).
2. The one-shot migration service waits for PostgreSQL health and runs `python -m app.commands.migrate` ([`docker-compose.yml:160-180`](../../docker-compose.yml#L160-L180)).
3. That command calls `init_database(strict_migrations=True)`. Initialization verifies connectivity, applies `init.sql` plus available market-symbol/template seed SQL unless auto-migration is explicitly skipped, commits the apply, and probes critical-table access ([`app/commands/migrate.py:6-13`](../../backend_api_python/app/commands/migrate.py#L6-L13), [`app/utils/db.py:56-88`](../../backend_api_python/app/utils/db.py#L56-L88), [`app/utils/db.py:109-158`](../../backend_api_python/app/utils/db.py#L109-L158)).
4. API and worker services wait for successful migration plus the stores they directly declare. The API and Celery worker require both Redis tiers; trading and scheduler require PostgreSQL plus cache Redis; Beat requires PostgreSQL plus Celery Redis ([`docker-compose.yml:195-203`](../../docker-compose.yml#L195-L203), [`docker-compose.yml:274-280`](../../docker-compose.yml#L274-L280), [`docker-compose.yml:305-311`](../../docker-compose.yml#L305-L311), [`docker-compose.yml:335-343`](../../docker-compose.yml#L335-L343), [`docker-compose.yml:367-373`](../../docker-compose.yml#L367-L373)).
5. API, trading, and scheduler create their Flask/application contexts during process startup. Celery creates one lazily when a worker executes a task; Beat only imports configuration and dispatches due messages ([`app/commands/trading_worker.py:9-25`](../../backend_api_python/app/commands/trading_worker.py#L9-L25), [`app/commands/scheduler.py:8-25`](../../backend_api_python/app/commands/scheduler.py#L8-L25), [`app/celery_app.py:11-22`](../../backend_api_python/app/celery_app.py#L11-L22)).

**代码确认.** Compose sets `SKIP_AUTO_MIGRATE` for API/worker environments so schema application belongs to the migration gate, while every application factory still verifies PostgreSQL and probes table access during bootstrap ([`docker-compose.yml:50-75`](../../docker-compose.yml#L50-L75), [`docker-compose.yml:211-242`](../../docker-compose.yml#L211-L242), [`app/__init__.py:104-124`](../../backend_api_python/app/__init__.py#L104-L124)).

**待确认。** `init.sql` is the current idempotent schema source, not a numbered migration ledger with recorded versions. The repository does not specify online-migration compatibility, rollback sequencing, backup validation, or a zero-downtime schema policy.

## PostgreSQL durable state

**代码确认。** PostgreSQL is the only application database exposed by `app.utils.db`. The module re-exports pooled PostgreSQL connections and treats an unavailable database as a startup error ([`app/utils/db.py:22-28`](../../backend_api_python/app/utils/db.py#L22-L28), [`app/utils/db.py:79-88`](../../backend_api_python/app/utils/db.py#L79-L88)).

The worker-control tables make process recovery explicit:

- `qd_strategy_commands` stores idempotency keys, payload/result JSON, attempts, availability, claimant, lease expiry, and terminal timing.
- `qd_strategy_runtime_leases` stores one current owner and fencing token per strategy.
- `qd_worker_heartbeats` stores role, status, metadata, and heartbeat time.
- `qd_process_leases` elects one owner for scheduler/trading global services.

**代码确认。** These schemas and their claim/expiry indexes are defined together in [`migrations/init.sql:1719-1785`](../../backend_api_python/migrations/init.sql#L1719-L1785). Durable Agent Gateway jobs separately persist request, status, result, error, progress, and idempotency metadata in `qd_agent_jobs` ([`migrations/init.sql:1949-1970`](../../backend_api_python/migrations/init.sql#L1949-L1970)).

**代码确认。** Repository writes use explicit transactions. Enqueue takes a per-strategy advisory transaction lock and deduplicates active actions; claim selects one eligible command with `FOR UPDATE ... SKIP LOCKED`, changes it to `processing`, increments attempts, and commits atomically ([`app/services/strategy_command_repository.py:51-105`](../../backend_api_python/app/services/strategy_command_repository.py#L51-L105), [`app/services/strategy_command_repository.py:107-154`](../../backend_api_python/app/services/strategy_command_repository.py#L107-L154)). The pooled connection context rolls back on exceptions and discards broken sockets before returning capacity to the pool ([`app/utils/db_postgres.py:611-646`](../../backend_api_python/app/utils/db_postgres.py#L611-L646)).

**合理推断。** PostgreSQL rows are the recovery and observation point, but persistence does not make a multi-system action exactly once. A task may commit an external side effect and fail before committing its local completion row; reconciliation or an idempotency key is still required at that boundary.

## Cache Redis

**代码确认。** `CacheManager` is local-first. When caching is disabled it uses a process-local `MemoryCache`; when enabled, it connects to `cache_redis_url()`, but connection failure falls back to memory. Read failure behaves as a miss and write/delete failure is logged without becoming durable state ([`app/utils/cache.py:64-118`](../../backend_api_python/app/utils/cache.py#L64-L118)).

**代码确认。** Cache keys receive a configurable namespace, and cache Redis uses the general Redis endpoint rather than the Celery endpoint ([`app/config/redis_urls.py:14-23`](../../backend_api_python/app/config/redis_urls.py#L14-L23), [`app/config/redis_urls.py:50-52`](../../backend_api_python/app/config/redis_urls.py#L50-L52)). In Compose this Redis has bounded memory, `allkeys-lru`, and no data volume, making eviction and loss expected cache behavior ([`docker-compose.yml:113-137`](../../docker-compose.yml#L113-L137)).

**合理推断.** A feature is safe for cache Redis only if it can recompute or refetch the value after a miss. Queue messages, task results, leases, lifecycle commands, balances, orders, or audit records fail that test and must not be stored here as their only copy.

## Celery broker and result Redis

**代码确认。** Broker and result URL builders support explicit overrides and prefer the Celery Redis host. For compatibility, however, both builders fall back to the general Redis host and password when the Celery-specific host or password is omitted; the broker's default logical database can then be the same database used by cache Redis. The helper therefore does not itself enforce cache/broker separation ([`app/config/redis_urls.py:14-47`](../../backend_api_python/app/config/redis_urls.py#L14-L47)).

**代码确认。** Compose enforces the intended deployment split by setting the cache host to `redis` and the Celery host to `redis-jobs`, with distinct service policies and volumes ([`docker-compose.yml:50-67`](../../docker-compose.yml#L50-L67), [`docker-compose.yml:113-158`](../../docker-compose.yml#L113-L158)). Tests verify that explicitly distinct settings produce distinct cache/broker/result endpoints and that explicit URLs take precedence; they do not prove separation when Celery-specific settings are omitted ([`tests/test_redis_tiers.py:9-32`](../../backend_api_python/tests/test_redis_tiers.py#L9-L32)).

**代码确认。** The `redis-jobs` service uses a persistent volume, AOF with periodic snapshotting, and `noeviction`; the cache Redis service uses neither the same volume nor the same memory policy ([`docker-compose.yml:113-158`](../../docker-compose.yml#L113-L158), [`docker-compose.yml:455-458`](../../docker-compose.yml#L455-L458)).

**代码确认。** Celery serializes tasks/results as JSON, tracks started state, expires results, acknowledges tasks late, rejects work when a worker is lost, limits prefetch, recycles children after a configured task count, and applies soft/hard task limits plus a broker visibility timeout ([`app/celery_app.py:25-44`](../../backend_api_python/app/celery_app.py#L25-L44)).

> **Do not mix Redis roles.** In Compose, cache Redis is configured to evict keys under memory pressure while Celery Redis is configured to retain job data and refuse cache-style eviction. Outside that Compose configuration, set Celery-specific endpoints explicitly: the compatibility fallback can collapse the cache and broker onto the same host and logical database. Sharing one endpoint couples queue delivery to cache churn and makes the declared health, persistence, capacity, and recovery boundaries misleading.

**合理推断。** Late acknowledgement plus worker-loss rejection creates possible redelivery, not exactly-once execution. New tasks must tolerate a repeated invocation, and canonical progress/result state should be committed to PostgreSQL when recovery or user observation matters.

## Scheduler and Celery tasks

**代码确认。** The scheduler worker and Celery Beat solve different scheduling problems:

- The scheduler worker acquires `scheduler-global-services`, starts long-lived portfolio monitoring, USDT order processing, indicator-signal alerts, and boot-time market-catalog sync, then renews the lease and heartbeat every loop ([`app/commands/scheduler.py:17-53`](../../backend_api_python/app/commands/scheduler.py#L17-L53), [`app/startup.py:221-240`](../../backend_api_python/app/startup.py#L221-L240)).
- Celery Beat dispatches finite reflection, AI-calibration, market-catalog, worker-heartbeat, and metadata-cleanup tasks. The Celery worker consumes the routed `maintenance`, `jobs`, and `ai` queues ([`app/celery_app.py:45-80`](../../backend_api_python/app/celery_app.py#L45-L80), [`docker-compose.yml:328-366`](../../docker-compose.yml#L328-L366)).

| Task class | Queue | Retry and durable-effect boundary |
| --- | --- | --- |
| Agent job | `jobs` | No task-local autoretry declaration. It reloads a persisted `qd_agent_jobs` row, skips an already-succeeded job, persists running/result/failure state, and re-raises failures ([`app/tasks/agent_jobs.py:34-72`](../../backend_api_python/app/tasks/agent_jobs.py#L34-L72)). |
| Fast analysis | `ai` | No task-local autoretry declaration. The service finalizes or fails persisted analysis state and releases a Celery-Redis in-flight guard ([`app/tasks/fast_analysis.py:8-12`](../../backend_api_python/app/tasks/fast_analysis.py#L8-L12), [`app/services/fast_analysis_tasks.py:90-159`](../../backend_api_python/app/services/fast_analysis_tasks.py#L90-L159)). |
| Reflection, AI calibration, market-catalog sync | `maintenance` | Each declares automatic retry for exceptions with backoff, jitter, and at most three retries; feature switches may return a skipped result ([`app/tasks/maintenance.py:36-98`](../../backend_api_python/app/tasks/maintenance.py#L36-L98)). |
| Worker heartbeat and metadata cleanup | `maintenance` | No task-local autoretry declaration. Heartbeat upserts PostgreSQL; cleanup deletes expired runtime metadata according to retention settings ([`app/tasks/maintenance.py:15-33`](../../backend_api_python/app/tasks/maintenance.py#L15-L33)). |

**代码确认 — verified scheduled/Celery/worker flow.** Beat dispatches `quantdinger.tasks.worker_heartbeat` every 10 seconds to the `maintenance` queue; a Celery worker executes it and upserts a `role='celery'` heartbeat in PostgreSQL; the worker health command succeeds only when a recent running heartbeat exists ([`app/celery_app.py:50-57`](../../backend_api_python/app/celery_app.py#L50-L57), [`app/celery_app.py:72-75`](../../backend_api_python/app/celery_app.py#L72-L75), [`app/tasks/maintenance.py:15-23`](../../backend_api_python/app/tasks/maintenance.py#L15-L23), [`app/commands/worker_health.py:24-40`](../../backend_api_python/app/commands/worker_health.py#L24-L40)).

**代码确认 — verified API-to-worker flow.** `submit_job()` commits a `qd_agent_jobs` row before calling `execute_agent_job.delay(job_id)` for a supported kind; the worker reloads that row and persists its terminal state ([`app/utils/agent_jobs.py:76-112`](../../backend_api_python/app/utils/agent_jobs.py#L76-L112), [`app/utils/agent_jobs.py:142-161`](../../backend_api_python/app/utils/agent_jobs.py#L142-L161), [`app/tasks/agent_jobs.py:34-72`](../../backend_api_python/app/tasks/agent_jobs.py#L34-L72)). Unsupported Agent job kinds and deployments with Celery disabled use a local thread-pool fallback, so not every asynchronous API path is guaranteed to cross Celery ([`app/utils/agent_jobs.py:142-154`](../../backend_api_python/app/utils/agent_jobs.py#L142-L154)).

## Trading worker

**代码确认。** In the API role, `get_trading_executor()` returns `StrategyCommandClient` when durable strategy commands are enabled; other roles obtain a local `TradingExecutor` ([`app/startup.py:21-33`](../../backend_api_python/app/startup.py#L21-L33)). A start request updates desired status and can return `202` while the durable command remains queued ([`app/routes/strategy.py:123-144`](../../backend_api_python/app/routes/strategy.py#L123-L144)); the command client inserts the start action in PostgreSQL ([`app/services/strategy_command_client.py:19-55`](../../backend_api_python/app/services/strategy_command_client.py#L19-L55)).

**代码确认 — verified worker flow.** The trading worker:

1. attempts the global trading-support lease; only the holder starts pending-order and grid support services;
2. records a heartbeat and attempts desired-strategy restoration even if it did not acquire the global support lease; each strategy starts only after its own runtime lease is acquired;
3. repeatedly renews any owned global/per-strategy leases and atomically claims one eligible lifecycle command from PostgreSQL;
4. starts, stops, restarts, or reconciles the local runtime;
5. commits success, or returns the command to `pending` with exponential delay until the maximum attempt count is reached.

The loop and independent restoration path are in [`app/workers/trading.py:42-91`](../../backend_api_python/app/workers/trading.py#L42-L91), execution/retry behavior is in [`app/workers/trading.py:93-125`](../../backend_api_python/app/workers/trading.py#L93-L125), per-strategy lease renewal/loss is in [`app/workers/trading.py:172-219`](../../backend_api_python/app/workers/trading.py#L172-L219), and the global support-service lease is in [`app/workers/trading.py:231-262`](../../backend_api_python/app/workers/trading.py#L231-L262).

**代码确认。** Multiple trading workers can therefore run command loops and attempt restoration even when they do not hold `trading-global-services`; that process lease elects only the owner of trading support services. Per-strategy runtime leases independently select at most one current restorer/runtime owner for each strategy ([`app/workers/trading.py:42-91`](../../backend_api_python/app/workers/trading.py#L42-L91), [`app/workers/trading.py:172-178`](../../backend_api_python/app/workers/trading.py#L172-L178), [`app/workers/trading.py:231-262`](../../backend_api_python/app/workers/trading.py#L231-L262)).

**代码确认。** Command claiming accepts expired `processing` leases and uses `SKIP LOCKED`; exhausted expired commands are marked failed by the trading heartbeat path ([`app/services/strategy_command_repository.py:107-154`](../../backend_api_python/app/services/strategy_command_repository.py#L107-L154), [`app/services/strategy_command_repository.py:394-415`](../../backend_api_python/app/services/strategy_command_repository.py#L394-L415), [`app/workers/trading.py:206-219`](../../backend_api_python/app/workers/trading.py#L206-L219)).

**合理推断.** A runtime lease prevents two healthy workers from intentionally owning the same strategy, but the fencing token is only effective where downstream writes or adapters validate it. The inspected worker acquires and increments the token but reduces it to a boolean before starting the executor ([`app/services/strategy_command_repository.py:231-263`](../../backend_api_python/app/services/strategy_command_repository.py#L231-L263), [`app/workers/trading.py:172-178`](../../backend_api_python/app/workers/trading.py#L172-L178)); external venue operations still require idempotency and reconciliation.

## Concurrency and database pools

**代码确认。** Each Python process lazily owns a global `ThreadedConnectionPool`. Pool limits come from environment settings and can be capped against probed PostgreSQL capacity; the cap divides available server connections across the configured Gunicorn worker count ([`app/utils/db_postgres.py:33-76`](../../backend_api_python/app/utils/db_postgres.py#L33-L76), [`app/utils/db_postgres.py:127-185`](../../backend_api_python/app/utils/db_postgres.py#L127-L185), [`app/utils/db_postgres.py:244-304`](../../backend_api_python/app/utils/db_postgres.py#L244-L304)).

**代码确认。** Pool checkout waits with bounded backoff when all slots are busy, optionally validates a borrowed connection, and discards dead connections. Exhaustion or a server-level client limit eventually raises rather than waiting forever ([`app/utils/db_postgres.py:311-411`](../../backend_api_python/app/utils/db_postgres.py#L311-L411)).

**合理推断.** Capacity planning must sum all process-local pools: API Gunicorn workers, trading, scheduler, Celery worker children, and short-lived operational commands. The per-process cap does not establish a whole-deployment admission controller. Thread/worker concurrency should not be increased independently of PostgreSQL connection capacity and the duration of transaction scopes.

**代码确认.** A successful write is not auto-committed by the context manager; repository/service code must call `commit()`. Exceptions trigger rollback, and synchronous callers that bypass the context manager must explicitly close the wrapper ([`app/utils/db_postgres.py:580-659`](../../backend_api_python/app/utils/db_postgres.py#L580-L659)).

## Health, retries, and recovery

| Component | Current health signal | Failure/retry behavior |
| --- | --- | --- |
| PostgreSQL | `pg_isready` in Compose. | Migration and application bootstrap fail when a connection cannot be established; pooled dead connections are discarded. |
| cache Redis / Celery Redis | Independent Redis ping checks. | Cache code can degrade to memory outside the Compose gate; Celery dispatch/execution requires the job tier. |
| API process | HTTP `/api/health`. | Compose restart policy handles process exit; request-level recovery depends on committed state and endpoint idempotency. |
| Trading worker | A recent `role='trading'` PostgreSQL heartbeat plus the credential-key guard in `worker_health`. | Commands retry with bounded exponential delay; expired command leases are reclaimable; lost strategy lease stops the local runtime. |
| Scheduler worker | A recent `role='scheduler'` PostgreSQL heartbeat plus the same key guard. | A global process lease selects the service leader; failure permits takeover after lease expiry. The health query proves freshness, not leadership. |
| Celery worker | Beat-driven task writes a recent `role='celery'` PostgreSQL heartbeat. | Worker loss can redeliver late-acknowledged tasks. Regular exception retries are task-specific. |
| Celery Beat | `kill -0 1` only. | The schedule file is on the backend data volume, but the check does not prove dispatch or downstream completion. |

**代码确认.** Compose definitions for these checks and restart policies are in [`docker-compose.yml:81-158`](../../docker-compose.yml#L81-L158), [`docker-compose.yml:185-265`](../../docker-compose.yml#L185-L265), and [`docker-compose.yml:267-387`](../../docker-compose.yml#L267-L387). The shared worker health query requires a running heartbeat no older than its age threshold ([`app/commands/worker_health.py:12-40`](../../backend_api_python/app/commands/worker_health.py#L12-L40)).

**代码确认.** Trading and scheduler install signal handling and release local runtimes/owned leases during graceful shutdown ([`app/commands/trading_worker.py:19-25`](../../backend_api_python/app/commands/trading_worker.py#L19-L25), [`app/workers/trading.py:61-69`](../../backend_api_python/app/workers/trading.py#L61-L69), [`app/commands/scheduler.py:18-53`](../../backend_api_python/app/commands/scheduler.py#L18-L53)).

**合理推断.** Health is detection, not proof of remediation. In particular, the Celery worker health chain depends on Beat, Celery Redis, task routing, worker execution, and PostgreSQL; a stale heartbeat identifies a broken chain but not which link failed. Alerting thresholds, recovery-time objectives, and backup/restore procedures remain **待确认**.

## Why process and Redis roles are separated

| Decision | Current approach | Reason and constraints | Rejected or alternative approach | Evidence level | Impact |
| --- | --- | --- | --- | --- | --- |
| Keep HTTP separate from long-running execution | API startup launches no process-local background services; trading and scheduler have dedicated commands. | Prevent request-serving lifecycle, Gunicorn scaling, or API restart from implicitly owning strategy/broker loops. | Combined behavior remains only in `legacy` compatibility startup. | **代码确认** for separation; operational benefit is **合理推断**. | API can scale/restart independently; durable handoffs require PostgreSQL/Celery. |
| Split long-lived and finite background work | Trading owns strategy runtimes, scheduler owns long-lived schedulers, Celery owns bounded serializable tasks, and Beat only dispatches periodic tasks. | These classes have different shutdown, lease, retry, concurrency, and health needs. | A single generic worker would blur ownership and recovery semantics. | **代码确认** for current routing; rationale is **合理推断**. | New work must be classified before implementation. |
| Split Redis by workload | Compose assigns evictable cache Redis and persistent non-evicting Celery Redis services. URL helpers retain a compatibility fallback that can collapse them when Celery-specific settings are omitted. | Cache pressure must not intentionally evict broker messages or results. | A shared endpoint remains technically possible outside the declared Compose settings. | **代码确认** for Compose, helper fallback, and explicit-configuration tests; failure-isolation rationale is **合理推断**. | Operators must preserve separate endpoints explicitly outside Compose; capacity, persistence, health, and incident response remain separate. |
| Keep canonical state in PostgreSQL | Commands, leases, heartbeats, jobs, and domain state are relational rows; Redis carries cache or job transport state. | Transactions, constraints, row locks, and durable observation are required for recovery. | Redis-only business state would inherit eviction/transport semantics. | **代码确认**. | Recovery reads PostgreSQL first, then reconciles external/queue state. |

## Adding a task or process role

Classify the work before choosing a module:

| New work | Correct placement | Required integration |
| --- | --- | --- |
| Bounded HTTP use case | Route parsing/authentication in `app/routes`, orchestration in `app/services`, durable effects in an existing/new repository table. | Keep the request bounded. Persist before dispatch where user-visible recovery matters; add route/service tests. |
| Finite, serializable background job | `app/tasks/` as a thin task wrapper around an `app/services/` operation. | Add the task import/route in `app/celery_app.py`, choose `jobs`, `ai`, or `maintenance`, define explicit retry/idempotency behavior, persist observable status in PostgreSQL, and test routing plus repeated execution. |
| Periodic finite job | Celery task plus `beat_schedule`. | Keep Beat limited to dispatch. Ensure the task is safe if delivered late or more than once, and add schedule assertions to `tests/test_celery_boundaries.py`. |
| Long-lived non-trading scheduler | Scheduler-owned service started by `_start_scheduler_services()`. | Define durable checkpoint/lease semantics, shutdown behavior, heartbeat implications, and tests that distinguish scheduler from Celery ownership. |
| Strategy, broker, order-polling, or exchange-runtime loop | `app/workers/trading.py`, trading-owned support startup, or a trading-domain service called from that worker. | Use PostgreSQL desired state and leases, stop on ownership loss, reconcile external effects, and never start it from an API route. |
| Recomputable acceleration data | `app/utils/cache.py` or a domain cache using the cache Redis URL. | Namespace and TTL the key; make misses/eviction correct. Never store the only copy of a command, job, balance, order, or lease. |
| New canonical durable state | PostgreSQL schema in `migrations/` plus a service/repository transaction boundary. | Make upgrades idempotent under the current migration model, define tenancy/constraints/indexes, and add migration/repository tests. |
| Entirely new process role | `app/runtime/roles.py`, a command under `app/commands/`, Compose service/environment/dependencies, and startup gating. | Update the heartbeat schema role constraint, health command choices or a new health probe, graceful shutdown, database-pool budgeting, runtime tests, and this document. |

**现有文档确认.** General module ownership remains routes for HTTP mapping, services for workflows, adapters for external venue normalization, utilities for low-level shared mechanisms, configuration for settings, and migrations for schema/seed data ([`docs/architecture/MODULE_BOUNDARIES.md:6-19`](../architecture/MODULE_BOUNDARIES.md#L6-L19)). [Strategy Runtime](05-strategy-runtime.md) is the detailed lifecycle/lease reference; this document is the process and storage ownership reference.

## Tests and evidence

Focused tests encode the current boundaries:

- Process-role defaults, invalid-role failure, and the rule that API startup launches no process-local services: [`tests/test_process_roles.py:10-37`](../../backend_api_python/tests/test_process_roles.py#L10-L37).
- Celery queue routing, the absence of strategy tasks, Beat ownership of periodic maintenance, and fast-analysis dispatch: [`tests/test_celery_boundaries.py:6-35`](../../backend_api_python/tests/test_celery_boundaries.py#L6-L35).
- Separate cache/job endpoints and cache-key namespacing: [`tests/test_redis_tiers.py:9-40`](../../backend_api_python/tests/test_redis_tiers.py#L9-L40).
- Trading-worker stop ownership and command retry delay: [`tests/test_trading_worker_boundaries.py:51-70`](../../backend_api_python/tests/test_trading_worker_boundaries.py#L51-L70).
- Database-pool capping across Gunicorn workers and pool statistics: [`tests/test_db_pool_limits.py:46-145`](../../backend_api_python/tests/test_db_pool_limits.py#L46-L145).
- Migration apply/commit behavior, permission probing, and `SKIP_AUTO_MIGRATE`: [`tests/test_db_bootstrap.py:71-176`](../../backend_api_python/tests/test_db_bootstrap.py#L71-L176).

Primary runtime evidence:

- Process roles and startup gates: [`app/runtime/roles.py`](../../backend_api_python/app/runtime/roles.py), [`app/startup.py`](../../backend_api_python/app/startup.py).
- Entrypoints and health: [`app/commands/`](../../backend_api_python/app/commands/), [`app/workers/trading.py`](../../backend_api_python/app/workers/trading.py).
- Celery queues, schedules, and task implementations: [`app/celery_app.py`](../../backend_api_python/app/celery_app.py), [`app/tasks/`](../../backend_api_python/app/tasks/).
- PostgreSQL connections, migrations, and worker-control tables: [`app/utils/db.py`](../../backend_api_python/app/utils/db.py), [`app/utils/db_postgres.py`](../../backend_api_python/app/utils/db_postgres.py), [`migrations/init.sql:1719-1785`](../../backend_api_python/migrations/init.sql#L1719-L1785).
- Redis endpoints and Docker runtime: [`app/config/redis_urls.py`](../../backend_api_python/app/config/redis_urls.py), [`app/utils/cache.py`](../../backend_api_python/app/utils/cache.py), [`docker-compose.yml:81-387`](../../docker-compose.yml#L81-L387).

Related reading: [Backend System Overview](00-system-overview.md), [Strategy Runtime](05-strategy-runtime.md), [Module Boundaries](../architecture/MODULE_BOUNDARIES.md), and the user-owned work-in-progress [Process Roles and Tasks](../architecture/PROCESS_ROLES_AND_TASKS.md).
