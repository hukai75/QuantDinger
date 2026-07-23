# Strategy Runtime

## Purpose and boundaries

**代码确认。** This document follows a strategy from authored Strategy API V2 source, through a stopped deployment and durable lifecycle command, into a leased `TradingExecutor` runtime and its order paths. The API process owns request/authentication mapping, PostgreSQL owns durable desired state and handoff records, and the trading worker owns long-lived execution. The pending-order worker owns venue dispatch for the normal Strategy V2 signal/live path; specialized live grid is an explicit exception whose runner places its initial market and resting limit orders directly through an exchange client ([`app/startup.py:21-33`](../../backend_api_python/app/startup.py#L21-L33), [`app/workers/trading.py:42-69`](../../backend_api_python/app/workers/trading.py#L42-L69), [`app/services/pending_order_worker.py:179-255`](../../backend_api_python/app/services/pending_order_worker.py#L179-L255), [`app/services/trading_executor.py:432-447`](../../backend_api_python/app/services/trading_executor.py#L432-L447), [`app/services/grid/engine.py:323-363`](../../backend_api_python/app/services/grid/engine.py#L323-L363)).

**现有文档确认。** This is the detailed strategy-runtime view of the process boundary introduced in the system overview: API route → durable PostgreSQL command → trading worker → leased runtime ([`00-system-overview.md:89-95`](00-system-overview.md#L89-L95)). It uses the Human API and Agent Gateway names established in the preceding interface documents.

**代码确认。** The current implementation has three related but separate state planes:

| State plane | Durable artifact | Current values used by the runtime | Owner |
| --- | --- | --- | --- |
| Desired deployment state | `qd_strategies_trading.status` | `stopped`, `running` | `StrategyService` and lifecycle routes ([`app/services/strategy.py:120-140`](../../backend_api_python/app/services/strategy.py#L120-L140)) |
| Command delivery state | `qd_strategy_commands.status` | `pending`, `processing`, `succeeded`, `failed`, `cancelled` | `StrategyCommandRepository` and `TradingWorker` ([`migrations/init.sql:1722-1749`](../../backend_api_python/migrations/init.sql#L1722-L1749)) |
| Run/execution state | `strategy_runs.runtime_status`, runtime lease, executor thread | code writes `running` and `stopped`; active-run lookup also recognizes `recovering`, `paused`, and `needs_review` | runtime identity helpers and the trading worker ([`app/services/strategy_runtime/identity.py:41-69`](../../backend_api_python/app/services/strategy_runtime/identity.py#L41-L69), [`:151-179`](../../backend_api_python/app/services/strategy_runtime/identity.py#L151-L179)) |

**合理推断。** Operators and callers must not treat one plane as proof of another. A deployment can say `running` while its start command is pending, and a stopped desired state can precede local thread shutdown. Runtime health and the active lease are the better evidence of current execution.

**待确认。** No service-level objective, alert policy, or guarantee of exactly-once command/exchange execution is established by the inspected code. This document describes current behavior and safe extension points; it does not propose a replacement runtime or recount historical implementations.

## Strategy models and authoring layers

**代码确认。** The canonical authored model is Strategy API V2 Python source. The machine-readable authoring contract assigns universe, market/instrument type, frequency, direction, sizing, entries, exits, risk, and schedules to source; it requires `initialize(context)` plus an executable handler or schedule, and instructs callers to compile, save, and backtest before creating a stopped deployment ([`app/services/strategy_authoring.py:38-79`](../../backend_api_python/app/services/strategy_authoring.py#L38-L79)).

**代码确认。** Human and Agent surfaces both persist reusable source assets through `ScriptSourceService`. Creating and updating a source also inserts a numbered row in `qd_script_source_versions`; restoring a version updates the current source and inserts another version snapshot ([`app/services/script_source.py:101-145`](../../backend_api_python/app/services/script_source.py#L101-L145), [`:246-350`](../../backend_api_python/app/services/script_source.py#L246-L350), [`:391-452`](../../backend_api_python/app/services/script_source.py#L391-L452)). Agent source routes compile before create/update and require `confirm=true` before restore ([`app/routes/agent_v1/strategy_sources.py:135-196`](../../backend_api_python/app/routes/agent_v1/strategy_sources.py#L135-L196), [`:209-230`](../../backend_api_python/app/routes/agent_v1/strategy_sources.py#L209-L230)).

**代码确认。** A deployment is a separate `qd_strategies_trading` row that references a source through `trading_config.script_source_id`. Deployment validation compiles the current source, validates execution mode/account/direction/leverage, stores a source-derived manifest plus run parameters, and creates new deployments with desired status `stopped` ([`app/services/strategy_v2/deployment.py:18-115`](../../backend_api_python/app/services/strategy_v2/deployment.py#L18-L115), [`:117-161`](../../backend_api_python/app/services/strategy_v2/deployment.py#L117-L161)).

**代码确认。** “Built-in executor” in `app/services/strategy_runtime/executors.py` is an authoring layer, not another runtime supervisor. Grid, DCA, martingale, and layered-martingale inputs are normalized and previewed, then converted into editable Strategy API V2 source and a stopped deployment payload; every created strategy enters `TradingExecutor`. Ordinary strategies continue through the normal `StrategyV2LiveSession` loop. A live strategy with `bot_type=grid` constructs the session and run identity but branches to `GridRestingRunner` before protection restore and the normal session signal loop ([`app/services/strategy_runtime/executors.py:9-31`](../../backend_api_python/app/services/strategy_runtime/executors.py#L9-L31), [`:221-257`](../../backend_api_python/app/services/strategy_runtime/executors.py#L221-L257), [`:356-455`](../../backend_api_python/app/services/strategy_runtime/executors.py#L356-L455), [`app/services/trading_executor.py:403-453`](../../backend_api_python/app/services/trading_executor.py#L403-L453), [`:707-824`](../../backend_api_python/app/services/trading_executor.py#L707-L824)).

**代码确认。** The Agent Gateway currently supports authoring, source versioning, and stopped deployment create/update, but it does not expose a strategy-start route or MCP `start_strategy` tool. Its curated MCP runtime surface contains `runtime_overview` and confirmed `stop_strategy` only ([`app/routes/agent_v1/strategies.py:65-115`](../../backend_api_python/app/routes/agent_v1/strategies.py#L65-L115), [`mcp_server/src/quantdinger_mcp/server.py:30-66`](../../mcp_server/src/quantdinger_mcp/server.py#L30-L66), [`:310-330`](../../mcp_server/src/quantdinger_mcp/server.py#L310-L330)).

## Lifecycle state machine

**代码确认。** The following table is the current lifecycle contract. “Pause” is a user-facing meaning of stop-without-closing positions; it is not a distinct persisted deployment status or command.

| From | Trigger | Durable transition | Runtime effect | Notes |
| --- | --- | --- | --- | --- |
| No deployment | Human/Agent create or built-in executor create | Insert deployment as `stopped` | None | Source is compiled and deployment inputs are validated first ([`app/services/strategy_v2/deployment.py:18-40`](../../backend_api_python/app/services/strategy_v2/deployment.py#L18-L40), [`:148-159`](../../backend_api_python/app/services/strategy_v2/deployment.py#L148-L159)). |
| `stopped` | Human `POST /api/strategies/{id}/start` | Desired state becomes `running`; a `start` command is enqueued | Worker acquires runtime lease and starts a local executor thread | Status update and command enqueue are separate transactions ([`app/routes/strategy.py:123-144`](../../backend_api_python/app/routes/strategy.py#L123-L144)). |
| Start command `pending` | Trading worker claim | Command becomes `processing`, attempt count increments, command lease is set | No strategy thread yet | Claim uses `FOR UPDATE ... SKIP LOCKED` ([`app/services/strategy_command_repository.py:107-154`](../../backend_api_python/app/services/strategy_command_repository.py#L107-L154)). |
| `processing` start | Worker execution | Command becomes `succeeded`, or returns to `pending` with backoff, or becomes `failed` | Start checks desired state, obtains strategy lease, starts thread, and waits for startup liveness | Exhausted start/restart failure changes desired state to `stopped` ([`app/workers/trading.py:93-146`](../../backend_api_python/app/workers/trading.py#L93-L146)). |
| `running` | Human stop without close | A `stop` command is enqueued; route later writes desired state `stopped` | Owning worker removes the local thread and releases its runtime lease | Response message calls this “paused,” but persistence says `stopped` ([`app/routes/strategy.py:147-168`](../../backend_api_python/app/routes/strategy.py#L147-L168), [`app/workers/trading.py:148-162`](../../backend_api_python/app/workers/trading.py#L148-L162)). |
| `running` | Human stop-and-close | Same stop command with `close_positions=true` | Executor stops, then creates reduce/close order requests for recorded strategy positions; partial queue failures are returned | Closing is asynchronous order work, not proof that the account is already flat ([`app/services/trading_executor.py:207-301`](../../backend_api_python/app/services/trading_executor.py#L207-L301)). |
| `running` | Fatal/repeated exchange error or repeated runtime-cycle failure | Desired state becomes `stopped` | Local executor is stopped, or the loop exits and closes its run | Auto-stop is in-process deduplicated per strategy ([`app/services/strategy_lifecycle.py:75-157`](../../backend_api_python/app/services/strategy_lifecycle.py#L75-L157), [`app/services/trading_executor.py:534-564`](../../backend_api_python/app/services/trading_executor.py#L534-L564)). |
| Desired `running`, worker restart | Trading worker boot | Desired state remains `running` | Worker acquires each available strategy lease and restores its runtime; failed restores change status to `stopped` | Restore runs before command polling ([`app/workers/trading.py:42-47`](../../backend_api_python/app/workers/trading.py#L42-L47), [`:74-91`](../../backend_api_python/app/workers/trading.py#L74-L91)). |

**代码确认。** Durable lifecycle command types are only `start`, `stop`, `restart`, and `reconcile`; deployment status accepts only `running` and `stopped` ([`app/services/strategy_command_repository.py:51-64`](../../backend_api_python/app/services/strategy_command_repository.py#L51-L64), [`app/services/strategy.py:120-123`](../../backend_api_python/app/services/strategy.py#L120-L123)). There are no current pause/resume command handlers. `restart` is worker-local stop then start; `reconcile` reports whether that worker has a local runtime ([`app/workers/trading.py:93-107`](../../backend_api_python/app/workers/trading.py#L93-L107), [`:164-170`](../../backend_api_python/app/workers/trading.py#L164-L170)).

## Deployment and snapshots

**代码确认。** Source versions and deployments have different mutability. `qd_script_source_versions` snapshots authored code during source changes, while a deployment stores the mutable source id plus validated configuration. At runtime, `_load_source` reads the source row that exists then and compiles that code ([`app/services/script_source.py:104-145`](../../backend_api_python/app/services/script_source.py#L104-L145), [`app/services/trading_executor.py:1213-1225`](../../backend_api_python/app/services/trading_executor.py#L1213-L1225)).

**代码确认。** Starting a runtime calls `ensure_strategy_run` with the code, complete `trading_config` parameter snapshot, exchange/credential/instrument identity, and `source_version_id=str(source_id)`. The run stores a SHA-256 code hash and an immutable parameter JSON snapshot; despite the column name, the current caller supplies the source id, not a `qd_script_source_versions.id` ([`app/services/trading_executor.py:412-425`](../../backend_api_python/app/services/trading_executor.py#L412-L425), [`app/services/strategy_runtime/identity.py:75-138`](../../backend_api_python/app/services/strategy_runtime/identity.py#L75-L138)).

**代码确认。** If an active run already exists, the identity helper reuses it even when current source code has changed, preserving the original run's code hash for audit/recovery ([`app/services/strategy_runtime/identity.py:41-69`](../../backend_api_python/app/services/strategy_runtime/identity.py#L41-L69), [`:88-93`](../../backend_api_python/app/services/strategy_runtime/identity.py#L88-L93)). A normal stop closes the run so a later start gets a new identity ([`app/services/strategy_runtime/identity.py:151-179`](../../backend_api_python/app/services/strategy_runtime/identity.py#L151-L179)).

**代码确认。** `MarketDataSnapshotStore` is a different, content-addressed facility for reproducible backtest input. It hashes canonical frame bytes and writes compressed snapshot files; the live runtime fetches current frames instead of loading this store ([`app/services/strategy_v2/snapshot.py:18-56`](../../backend_api_python/app/services/strategy_v2/snapshot.py#L18-L56), [`app/services/trading_executor.py:329-371`](../../backend_api_python/app/services/trading_executor.py#L329-L371)).

**合理推断.** Editing a source while a deployment is stopped affects the next run because the deployment points to the current source row. Editing it while a run is active does not hot-reload the already compiled session, but a crash/restart can reload current source while reusing an older active run identity. Change control should therefore stop, version, validate, and restart deliberately.

## Command delivery

**代码确认.** In the API role with strategy commands enabled, `get_trading_executor()` returns `StrategyCommandClient`; other roles receive the local `TradingExecutor` ([`app/startup.py:21-33`](../../backend_api_python/app/startup.py#L21-L33)). This executor-compatible facade inserts commands and polls their rows, so HTTP request lifetime is not the owner of the strategy thread ([`app/services/strategy_command_client.py:19-55`](../../backend_api_python/app/services/strategy_command_client.py#L19-L55)).

**代码确认.** Enqueue is one PostgreSQL transaction: it takes a per-strategy advisory transaction lock, returns an existing active command of the same type if present, otherwise inserts by a unique idempotency key, then commits; exceptions roll back ([`app/services/strategy_command_repository.py:51-105`](../../backend_api_python/app/services/strategy_command_repository.py#L51-L105)). Default keys are random UUIDs, so duplicate suppression is for an already `pending`/`processing` same-type command; a retry after a terminal command creates a new command unless an explicit key is supplied.

**代码确认.** Claim is a separate transaction. It selects the oldest eligible command with `FOR UPDATE OF command SKIP LOCKED`, reclaims expired `processing` commands below the attempt limit, and atomically sets claimant, command lease, and incremented attempt count ([`app/services/strategy_command_repository.py:107-154`](../../backend_api_python/app/services/strategy_command_repository.py#L107-L154)). Stop commands are eligible only when the strategy has no active runtime lease, the claimant owns it, or it has expired; this steers stop work to the runtime owner ([`app/services/strategy_command_repository.py:113-145`](../../backend_api_python/app/services/strategy_command_repository.py#L113-L145)).

**代码确认.** Command completion, retry scheduling, desired-state updates, runtime-lease changes, run creation, event append, and order creation each commit independently ([`app/services/strategy_command_repository.py:156-202`](../../backend_api_python/app/services/strategy_command_repository.py#L156-L202), [`app/services/strategy.py:120-140`](../../backend_api_python/app/services/strategy.py#L120-L140), [`app/services/strategy_runtime/events.py:14-48`](../../backend_api_python/app/services/strategy_runtime/events.py#L14-L48)). There is no transaction spanning the Human route's desired-state update and command enqueue.

**代码确认.** The command client remembers the most recent command id only in process memory and polls until terminal or timeout ([`app/services/strategy_command_client.py:126-143`](../../backend_api_python/app/services/strategy_command_client.py#L126-L143)). Human start can return `202`/`starting` while the command remains asynchronous; stop can return a failure-shaped `stopping` result after its wait timeout even though the durable command remains queued ([`app/routes/strategy.py:133-144`](../../backend_api_python/app/routes/strategy.py#L133-L144), [`app/services/strategy_command_client.py:78-115`](../../backend_api_python/app/services/strategy_command_client.py#L78-L115)).

**代码确认.** Strategy runtime leases are keyed by strategy id and contain owner, expiry, heartbeat, and an incrementing fencing token. The worker renews leases for local threads and stops a local runtime after a lost renewal ([`app/services/strategy_command_repository.py:231-283`](../../backend_api_python/app/services/strategy_command_repository.py#L231-L283), [`app/workers/trading.py:172-196`](../../backend_api_python/app/workers/trading.py#L172-L196)). The worker currently discards the returned token after checking it is non-null, so the token is not propagated to executor, state, or order writes.

**合理推断.** Command delivery is lease-based at-least-once processing, not exactly-once execution. Active-command deduplication, local-runtime checks, desired-state checks, strategy leases, and order idempotency reduce duplicate effects, but a command whose lease expires before completion can be reclaimed.

## Trading worker execution

**代码确认.** `app.commands.trading_worker` creates the Flask app without HTTP routes, installs SIGINT/SIGTERM handlers, constructs `TradingWorker(get_trading_executor())`, and runs its durable loop ([`app/commands/trading_worker.py:9-27`](../../backend_api_python/app/commands/trading_worker.py#L9-L27)). The loop records worker health, restores desired-running strategies, renews runtime/global leases, claims one command at a time, and gracefully stops local runtimes on exit ([`app/workers/trading.py:42-69`](../../backend_api_python/app/workers/trading.py#L42-L69)).

**代码确认.** Start execution first reloads the deployment. It completes with a `skipped` result if desired state is no longer `running`, and returns `running` immediately if that worker already has a local runtime. Only the new-runtime branch acquires the per-strategy lease, starts `TradingExecutor`, and checks that the daemon thread remains alive for approximately three seconds; it releases the lease if that check fails ([`app/workers/trading.py:127-146`](../../backend_api_python/app/workers/trading.py#L127-L146), [`app/services/trading_executor.py:168-178`](../../backend_api_python/app/services/trading_executor.py#L168-L178)). Success on that new-runtime branch confirms thread liveness, not completed compilation, universe/data loading, run persistence, grid startup, or runtime readiness.

**代码确认.** `TradingExecutor` preflights live account/direction conflicts, enforces a local thread limit, and creates one daemon thread per strategy ([`app/services/trading_executor.py:51-94`](../../backend_api_python/app/services/trading_executor.py#L51-L94), [`:96-166`](../../backend_api_python/app/services/trading_executor.py#L96-L166)). Inside that thread, source loading/compilation, universe resolution, and data loading happen before session/run construction ([`app/services/trading_executor.py:308-425`](../../backend_api_python/app/services/trading_executor.py#L308-L425)). Ordinary strategies then restore protection state and execute the risk-tick/signal-poll loop; specialized live grid instead enters `GridRestingRunner` and returns without running that normal session loop ([`app/services/trading_executor.py:432-459`](../../backend_api_python/app/services/trading_executor.py#L432-L459), [`:707-824`](../../backend_api_python/app/services/trading_executor.py#L707-L824)).

**代码确认.** Each cycle synchronizes persisted positions into the session, evaluates protection exits, fetches/processes new bars when due, emits order intents, persists protection state, and records runtime health. Five consecutive cycle errors terminate the runtime, persist desired `stopped`, and finish the run ([`app/services/trading_executor.py:468-564`](../../backend_api_python/app/services/trading_executor.py#L468-L564)).

**代码确认.** One trading worker also acquires the `trading-global-services` process lease before starting the pending-order worker and grid fill poller. Loss of that leadership lease stops the process; other trading workers can still claim lifecycle work and runtime leases ([`app/workers/trading.py:231-260`](../../backend_api_python/app/workers/trading.py#L231-L260), [`app/startup.py:215-219`](../../backend_api_python/app/startup.py#L215-L219)).

## Runtime identity, state, events, and health

**代码确认.** `strategy_runs` is the audit identity for an execution attempt: it stores strategy/user identity, source marker, code hash, parameter snapshot, account/instrument fields, runtime status/epoch, and start/stop facts ([`migrations/init.sql:1612-1632`](../../backend_api_python/migrations/init.sql#L1612-L1632)). `ensure_strategy_run` appends `strategy_started`; `finish_strategy_run` transitions an active row to `stopped` and appends `strategy_stopped` ([`app/services/strategy_runtime/identity.py:75-138`](../../backend_api_python/app/services/strategy_runtime/identity.py#L75-L138), [`:151-179`](../../backend_api_python/app/services/strategy_runtime/identity.py#L151-L179)).

**代码确认.** `RuntimeStateStore` is a JSON upsert keyed by `(strategy_run_id, strategy_id, state_key)` and increments a version on every save. The executor currently uses `protection`, while heartbeat recording uses `health` ([`app/services/strategy_runtime/state.py:14-85`](../../backend_api_python/app/services/strategy_runtime/state.py#L14-L85), [`app/services/trading_executor.py:448-453`](../../backend_api_python/app/services/trading_executor.py#L448-L453), [`app/services/strategy_runtime/health.py:44-73`](../../backend_api_python/app/services/strategy_runtime/health.py#L44-L73)). The version is not checked optimistically on update. Runtime leasing is the intended single-owner coordination mechanism, but it is not a write fence: the worker discards the acquired fencing token and executor/state/order writes do not carry it, so a stale owner can overlap a replacement after lease expiry ([`app/workers/trading.py:172-196`](../../backend_api_python/app/workers/trading.py#L172-L196), [`app/services/strategy_command_repository.py:231-283`](../../backend_api_python/app/services/strategy_command_repository.py#L231-L283)).

**代码确认.** Runtime events are append-only best-effort rows with type, severity, message, JSON payload, and run/strategy identity. Event persistence catches failures; it is observability, not the transaction coordinator ([`app/services/strategy_runtime/events.py:14-48`](../../backend_api_python/app/services/strategy_runtime/events.py#L14-L48)). Order-intent creation also appends `order_intent_created` after its own commit ([`app/services/strategy_runtime/order_intents.py:103-175`](../../backend_api_python/app/services/strategy_runtime/order_intents.py#L103-L175)).

**代码确认.** There are two heartbeat scopes. `TradingWorker` writes a process heartbeat roughly every ten seconds with its local strategy count and marks itself stopped on graceful exit ([`app/workers/trading.py:206-219`](../../backend_api_python/app/workers/trading.py#L206-L219), [`:61-69`](../../backend_api_python/app/workers/trading.py#L61-L69)). Each strategy loop writes price, pending-signal count, latency, status, and error into runtime state ([`app/services/strategy_runtime/health.py:44-73`](../../backend_api_python/app/services/strategy_runtime/health.py#L44-L73)).

**代码确认.** Human strategy list/detail responses aggregate the latest run, health state, runtime event, pending/failed orders, positions/exposure, and latest fill. Health is `inactive` for desired-not-running, then `degraded`, `unknown`, `healthy`, `stale`, or `offline` according to evidence and heartbeat age ([`app/routes/strategy.py:54-80`](../../backend_api_python/app/routes/strategy.py#L54-L80), [`app/services/strategy_runtime/health.py:15-41`](../../backend_api_python/app/services/strategy_runtime/health.py#L15-L41), [`:260-276`](../../backend_api_python/app/services/strategy_runtime/health.py#L260-L276)).

**代码确认.** Run creation falls back to an ephemeral run id `0` after a persistence failure, but the order gateway rejects a non-positive run id. A runtime that needs to submit orders therefore cannot silently proceed without durable run identity ([`app/services/strategy_runtime/identity.py:139-148`](../../backend_api_python/app/services/strategy_runtime/identity.py#L139-L148), [`app/services/strategy_v2/live_execution.py:149-170`](../../backend_api_python/app/services/strategy_v2/live_execution.py#L149-L170)).

## Position and order intent boundaries

**代码确认.** In the normal, non-grid session path, strategy code does not write exchange orders directly. `StrategyV2LiveSession` compiles source in the Strategy API V2 contract, mirrors persisted position rows into its portfolio before each decision, evaluates protection state, and returns in-memory Strategy V2 `OrderIntent` values to `TradingExecutor` ([`app/services/strategy_v2/runtime.py:1383-1458`](../../backend_api_python/app/services/strategy_v2/runtime.py#L1383-L1458), [`:1468-1542`](../../backend_api_python/app/services/strategy_v2/runtime.py#L1468-L1542)).

**代码确认.** On that normal path, `TradingExecutor` resolves target intent against current `qd_strategy_positions`, converts target changes into canonical open/add/reduce/close actions, validates market/direction/minimum-notional rules, and creates `LiveOrderRequest` values ([`app/services/trading_executor.py:566-656`](../../backend_api_python/app/services/trading_executor.py#L566-L656), [`:1130-1175`](../../backend_api_python/app/services/trading_executor.py#L1130-L1175)).

**代码确认.** `StrategyV2OrderGateway` is the normal session path's durable order boundary. It validates runtime identity and canonical action, builds an idempotency key from run, strategy, symbol, action, and signal timestamp, persists a `strategy_order_intents` row, then inserts `pending_orders` with the same key using `ON CONFLICT DO NOTHING` ([`app/services/strategy_v2/live_execution.py:38-134`](../../backend_api_python/app/services/strategy_v2/live_execution.py#L38-L134), [`:149-181`](../../backend_api_python/app/services/strategy_v2/live_execution.py#L149-L181)). Both tables enforce uniqueness for that boundary ([`migrations/init.sql:1646-1675`](../../backend_api_python/migrations/init.sql#L1646-L1675), [`migrations/init.sql:554-586`](../../backend_api_python/migrations/init.sql#L554-L586)).

**合理推断.** The intent insert and pending-order insert are separate transactions, but a repeat submit with the same key can find the existing intent and create or return the pending row. This is duplicate-effect suppression, not proof of exactly-once venue execution.

**代码确认.** For pending rows, `PendingOrderWorker`, not the strategy thread, claims work, requeues stale processing rows, dispatches signal/live behavior, updates intent/order status, and persists fills/position effects ([`app/services/pending_order_worker.py:222-255`](../../backend_api_python/app/services/pending_order_worker.py#L222-L255), [`:1122-1194`](../../backend_api_python/app/services/pending_order_worker.py#L1122-L1194), [`:2161-2228`](../../backend_api_python/app/services/pending_order_worker.py#L2161-L2228)). `qd_strategy_positions` is therefore feedback into strategy decisions and stop-and-close planning, not mutable script-owned state.

**代码确认 — specialized live-grid boundary.** `TradingExecutor` constructs `GridRestingRunner` with a direct exchange-client factory and a separate `enqueue_market` callback ([`app/services/trading_executor.py:736-798`](../../backend_api_python/app/services/trading_executor.py#L736-L798)). Grid startup calls `run_initial_market_position` and `sync_grid_orders`; the former directly invokes `execute_grid_market_order` and only then records the fill/local runtime state, while `_place_limit` calls `place_grid_limit_order` before inserting the corresponding `qd_grid_resting_orders` row. If that insert fails, it attempts to cancel the now-orphaned venue order ([`app/services/grid/runner.py:187-226`](../../backend_api_python/app/services/grid/runner.py#L187-L226), [`app/services/grid/engine.py:300-369`](../../backend_api_python/app/services/grid/engine.py#L300-L369), [`:1013-1068`](../../backend_api_python/app/services/grid/engine.py#L1013-L1068)). These direct venue-before-local-persistence steps are not mediated by `strategy_order_intents`, `pending_orders`, or `PendingOrderWorker`.

**代码确认.** Live-grid resting orders use their own recovery ledger and fill path. `GridRestingOrderRepository` stores exchange/client ids, fill totals, and `processed_fill_qty` in `qd_grid_resting_orders`; `GridFillPoller` queries the venue, computes only the unprocessed fill delta, calls `GridEngine.on_order_filled`, and advances that marker after local position/trade application ([`app/services/grid/resting_orders_repo.py:18-55`](../../backend_api_python/app/services/grid/resting_orders_repo.py#L18-L55), [`:194-228`](../../backend_api_python/app/services/grid/resting_orders_repo.py#L194-L228), [`app/services/grid/poller.py:157-227`](../../backend_api_python/app/services/grid/poller.py#L157-L227), [`app/services/grid/fill_handler.py:59-113`](../../backend_api_python/app/services/grid/fill_handler.py#L59-L113)). Initial market recovery separately probes the deterministic client order id and exchange position before retrying, then records recovered/executed fills through `record_grid_market_fill` ([`app/services/grid/engine.py:300-369`](../../backend_api_python/app/services/grid/engine.py#L300-L369), [`app/services/grid/fill_handler.py:116-165`](../../backend_api_python/app/services/grid/fill_handler.py#L116-L165)).

**代码确认.** The pending-order gateway is still used by the specialized grid for market exits routed through its callback: runner risk exits and boundary `stop_loss` call `_enqueue_market`, which `TradingExecutor` wires to `_execute_signal` and thus the normal gateway. Initial market positioning, resting entry/exit placement, cancellation, and grid fill polling remain on the direct grid path ([`app/services/grid/runner.py:262-273`](../../backend_api_python/app/services/grid/runner.py#L262-L273), [`app/services/grid/engine.py:1212-1219`](../../backend_api_python/app/services/grid/engine.py#L1212-L1219), [`app/services/trading_executor.py:751-771`](../../backend_api_python/app/services/trading_executor.py#L751-L771)).

## Start flow

**代码确认 — source-traced Human API-to-worker-runtime flow.** The following path is present in current source; it is not claimed as a single end-to-end test result:

```mermaid
sequenceDiagram
    actor Human
    participant API as "Human API route"
    participant Desired as "StrategyService / deployment row"
    participant Client as "StrategyCommandClient"
    participant Commands as "qd_strategy_commands"
    participant Worker as "TradingWorker"
    participant Lease as "runtime lease"
    participant Executor as "TradingExecutor thread"
    participant Run as "run/state/event persistence"
    participant Orders as "normal or grid order boundary"

    Human->>API: POST /api/strategies/{id}/start
    API->>Desired: status = running (commit)
    API->>Client: start_strategy(id)
    Client->>Commands: enqueue start (commit)
    par API observes command immediately
        Client->>Commands: poll status immediately
        alt still pending/processing at API deadline
            Client-->>API: startQueued
            API-->>Human: 202 starting (can precede worker claim/start)
        else worker has completed command
            Client-->>API: command succeeded
            API-->>Human: 200 running
        end
    and worker executes independently
        Worker->>Commands: claim oldest eligible (commit)
        Worker->>Desired: reload desired state
        alt desired state changed
            Worker->>Commands: complete succeeded with skipped result
        else runtime already local
            Worker->>Commands: complete succeeded with running result
        else new runtime required
            Worker->>Lease: acquire strategy lease (commit)
            Worker->>Executor: start daemon thread
            par worker liveness check
                Worker->>Executor: verify thread stays alive for about 3 seconds
                Worker->>Commands: complete succeeded (commit)
            and runtime initialization
                Executor->>Executor: load/compile source, resolve universe, load data
                Executor->>Run: ensure run, start event, initial heartbeat
            end
        end
    end
    Note over Worker,Run: Command success has no readiness or persistence barrier
    alt ordinary session path
        loop Risk tick / signal poll
            Executor->>Executor: sync positions and process Strategy API V2
            Executor->>Orders: persist intent + pending order
        end
    else specialized live grid
        Executor->>Orders: direct market/limit venue calls + grid ledger
    end
```

**代码确认.** Route ownership/auth and desired-state persistence are at [`app/routes/strategy.py:123-144`](../../backend_api_python/app/routes/strategy.py#L123-L144); API-role proxy selection at [`app/startup.py:21-33`](../../backend_api_python/app/startup.py#L21-L33); enqueue and immediate polling at [`app/services/strategy_command_client.py:26-55`](../../backend_api_python/app/services/strategy_command_client.py#L26-L55) and [`:126-135`](../../backend_api_python/app/services/strategy_command_client.py#L126-L135); claim/start/complete at [`app/workers/trading.py:42-60`](../../backend_api_python/app/workers/trading.py#L42-L60) and [`:93-146`](../../backend_api_python/app/workers/trading.py#L93-L146); and asynchronous runtime initialization at [`app/services/trading_executor.py:308-453`](../../backend_api_python/app/services/trading_executor.py#L308-L453). A `202` may be returned before worker claim or thread start. A `200` means only that the command row reached `succeeded`; its result may be `skipped`, already-local `running`, or a newly started thread that survived the liveness window. Neither response proves run/state/event persistence or readiness of the selected runtime branch.

**代码确认.** Agent Gateway has no equivalent start request today. Agent-created deployments remain stopped until started through a supported Human API/internal path; adding an Agent start surface would be a new high-risk lifecycle operation, not documentation of current parity.

## Stop and recovery flow

**代码确认.** Human stop calls the command client with an optional close policy, waits for a terminal result up to the configured timeout, then writes desired state `stopped` regardless of whether the result reports success. The owning worker removes the local runtime, optionally queues close orders, releases its strategy lease, and completes the command ([`app/routes/strategy.py:147-168`](../../backend_api_python/app/routes/strategy.py#L147-L168), [`app/services/strategy_command_client.py:65-124`](../../backend_api_python/app/services/strategy_command_client.py#L65-L124), [`app/workers/trading.py:148-162`](../../backend_api_python/app/workers/trading.py#L148-L162)). The thread observes removal/DB status and closes its run in `finally` ([`app/services/trading_executor.py:553-564`](../../backend_api_python/app/services/trading_executor.py#L553-L564)).

**代码确认 — current Agent discrepancy.** Agent Gateway exposes tenant-scoped `POST /api/agent/v1/strategies/{id}/stop`, persists `stopped`, and verifies that persisted state. It then imports `get_trading_executor` from `app.routes.strategy_services`, but that module defines only `get_strategy_service`; the exception is caught and the response reports `executor_stopped=false` ([`app/routes/agent_v1/runtime.py:105-143`](../../backend_api_python/app/routes/agent_v1/runtime.py#L105-L143), [`app/routes/strategy_services.py:1-13`](../../backend_api_python/app/routes/strategy_services.py#L1-L13)). Consequently this Agent path does not currently enqueue the durable stop command. A local loop can still observe desired `stopped` on its DB check and exit, but Agent stop does not have the same command-result/close-policy semantics as Human stop.

**代码确认.** A gracefully stopping worker removes local executor registrations without changing desired status and releases strategy leases; a replacement worker restores rows still desired `running` ([`app/workers/trading.py:61-91`](../../backend_api_python/app/workers/trading.py#L61-L91), [`:221-229`](../../backend_api_python/app/workers/trading.py#L221-L229)). After an ungraceful stop, an expired processing command becomes claimable and an expired runtime lease can be acquired by another worker ([`app/services/strategy_command_repository.py:107-154`](../../backend_api_python/app/services/strategy_command_repository.py#L107-L154), [`:231-258`](../../backend_api_python/app/services/strategy_command_repository.py#L231-L258)).

**代码确认.** Command execution failures are retried with exponential backoff capped at 60 seconds until the configured maximum; expired processing rows at or above the maximum are marked failed by worker heartbeat maintenance ([`app/workers/trading.py:108-125`](../../backend_api_python/app/workers/trading.py#L108-L125), [`app/services/strategy_command_repository.py:394-415`](../../backend_api_python/app/services/strategy_command_repository.py#L394-L415)). Fatal exchange/auth/connectivity errors and repeated failures can instead auto-stop desired state and the local executor to avoid endless retry loops ([`app/services/strategy_lifecycle.py:23-103`](../../backend_api_python/app/services/strategy_lifecycle.py#L23-L103), [`:112-157`](../../backend_api_python/app/services/strategy_lifecycle.py#L112-L157)).

**待确认.** There is no verified automated repair for the current Agent stop import discrepancy, no caller-visible lifecycle command id in the HTTP response, and no runbook or recovery-time objective in the inspected sources.

## Why execution is isolated from the API

**现有文档确认.** Routes are intended to parse/authenticate/map HTTP while services own workflows; routes must not start long-running background threads ([`docs/architecture/ARCHITECTURE.md:70-89`](../architecture/ARCHITECTURE.md#L70-L89)). Strategy runtimes are long-lived, exchange-facing, stateful loops and therefore belong to the trading process.

**代码确认.** API startup explicitly starts no process-local background services, while the trading entrypoint owns command polling, runtime leases, strategy threads, and exchange support services ([`app/startup.py:195-219`](../../backend_api_python/app/startup.py#L195-L219), [`app/commands/trading_worker.py:9-27`](../../backend_api_python/app/commands/trading_worker.py#L9-L27)).

**合理推断.** This separation lets an API restart after committing a command without being the runtime owner, lets workers recover expired commands/leases, and prevents multiple HTTP replicas from each restoring the same strategy thread. It also makes PostgreSQL command/lease/run records the observation boundary instead of a request process's memory.

## Adding a lifecycle operation or executor

**现有文档确认.** Preserve module ownership: HTTP authentication/request/response mapping belongs in `app/routes`; workflow and persistence behavior belongs in `app/services`; exchange normalization belongs in `app/services/live_trading`; long-lived strategy execution belongs in the trading process ([`docs/architecture/MODULE_BOUNDARIES.md:6-19`](../architecture/MODULE_BOUNDARIES.md#L6-L19), [`docs/architecture/PROCESS_ROLES_AND_TASKS.md:24-38`](../architecture/PROCESS_ROLES_AND_TASKS.md#L24-L38)).

**代码确认 — lifecycle extension checklist.**

1. Define the desired-state semantics first. The current deployment model has only `running`/`stopped`; a true pause/resume state requires an explicit persistence contract rather than reusing a response label ([`app/services/strategy.py:120-123`](../../backend_api_python/app/services/strategy.py#L120-L123)).
2. Add the command to both repository/schema allowlists, expose it through `StrategyCommandClient`, and dispatch it explicitly in `TradingWorker`; do not let the worker's current `else` silently turn an unknown type into `reconcile` ([`app/services/strategy_command_repository.py:51-64`](../../backend_api_python/app/services/strategy_command_repository.py#L51-L64), [`app/workers/trading.py:93-107`](../../backend_api_python/app/workers/trading.py#L93-L107), [`migrations/init.sql:1722-1742`](../../backend_api_python/migrations/init.sql#L1722-L1742)).
3. Keep desired-state and command failure/timeout behavior explicit because they are separate commits. Define idempotency, active-command conflicts, lease eligibility, retryability, and terminal result payload.
4. Add tenant/auth checks and risk confirmation independently to Human and Agent surfaces. Do not claim Agent parity until its route and MCP tool exist and exercise the same durable handoff.
5. Test route → client → repository → worker → executor/result, duplicate active commands, expired claim recovery, wrong-owner lease behavior, desired-state changes during queueing, and failure after maximum attempts.

**代码确认 — built-in executor extension checklist.**

1. Treat a new built-in executor as a source generator unless a distinct runtime engine is intentionally designed. Add its name to `EXECUTOR_TYPES`, normalization/validation, preview/template output, and generated Strategy API V2 source ([`app/services/strategy_runtime/executors.py:9-31`](../../backend_api_python/app/services/strategy_runtime/executors.py#L9-L31), [`:221-353`](../../backend_api_python/app/services/strategy_runtime/executors.py#L221-L353)).
2. Compile the generated source and create it through the existing source plus deployment services; keep the initial deployment stopped ([`app/routes/strategy_executor_routes.py:78-118`](../../backend_api_python/app/routes/strategy_executor_routes.py#L78-L118)).
3. Choose and test the order boundary explicitly. Normal signal/live executors should reuse `StrategyV2LiveSession` → `TradingExecutor` → `StrategyV2OrderGateway`. Existing live grid is precedent only for an intentionally specialized, worker-owned engine with separately reviewed direct venue calls, persistence ordering, and fill recovery; neither model belongs in the generator or route.
4. Add preview/generation/route tests and runtime-contract tests for signal semantics, direction, position synchronization, idempotent order intent, recovery state, and live-account guards.

**待确认.** A genuinely different execution engine would require an explicit architecture decision for runtime selection, lease ownership, health, state/event schema, and order boundary. No plugin registry or supported parallel runtime-engine interface is established by the inspected code.

## Tests and evidence

**代码确认.** Focused tests cover the durable command facade's asynchronous start, terminal failure, stop payload, and lease-based `is_running` behavior ([`tests/test_strategy_command_client.py:37-85`](../../backend_api_python/tests/test_strategy_command_client.py#L37-L85)); worker stop ownership and retry backoff ([`tests/test_trading_worker_boundaries.py:51-70`](../../backend_api_python/tests/test_trading_worker_boundaries.py#L51-L70)); runtime health attachment and heartbeat state ([`tests/test_strategy_runtime_health.py:5-61`](../../backend_api_python/tests/test_strategy_runtime_health.py#L5-L61)); signal validation/sizing/intent construction ([`tests/test_strategy_runtime_pipeline_v2.py:19-58`](../../backend_api_python/tests/test_strategy_runtime_pipeline_v2.py#L19-L58)); fatal/repeated auto-stop classification ([`tests/test_strategy_lifecycle.py:6-41`](../../backend_api_python/tests/test_strategy_lifecycle.py#L6-L41)); and idempotent desired-state persistence ([`tests/test_strategy_stop_persistence.py:41-65`](../../backend_api_python/tests/test_strategy_stop_persistence.py#L41-L65)).

**代码确认.** Despite its filename, `test_executor_strategy_routes_e2e.py` is route integration with injected fake strategy/source/deployment services and a fake trading executor; it verifies create/start HTTP wiring but does not exercise the command repository, trading worker, runtime thread, exchange, or persistence implementations ([`tests/test_executor_strategy_routes_e2e.py:4-61`](../../backend_api_python/tests/test_executor_strategy_routes_e2e.py#L4-L61), [`:72-124`](../../backend_api_python/tests/test_executor_strategy_routes_e2e.py#L72-L124)). MCP tests verify that `stop_strategy` requires confirmation, but the inspected backend tests do not exercise the Agent stop route's executor import/handoff ([`mcp_server/tests/test_security_and_tools.py:126-130`](../../mcp_server/tests/test_security_and_tools.py#L126-L130)).

**待确认.** Repository integration tests for PostgreSQL advisory locks, `SKIP LOCKED` multi-worker claiming, command-lease expiry during a long execution, runtime fencing-token propagation, and crash recovery between intent and pending-order commits were not found in the focused test inventory. These remain the highest-value concurrency evidence gaps.
