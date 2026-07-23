# Backtesting

## Purpose and non-responsibilities

**代码确认。** The current backtest contract is an executable Strategy API V2 simulation: submitted source is compiled into a manifest, receives historical frames, and is run by the event-driven `StrategyV2BacktestRunner` with capital, leverage, commission, and slippage assumptions ([`strategy_v2/service.py:123-195`](../../backend_api_python/app/services/strategy_v2/service.py#L123-L195), [`strategy_v2/runtime.py:1-25`](../../backend_api_python/app/services/strategy_v2/runtime.py#L1-L25)). Its result records the engine/fill/protection assumptions, metrics, curve, and diagnostics ([`service.py:245-273`](../../backend_api_python/app/services/strategy_v2/service.py#L245-L273)).

**代码确认。** Chart indicators are a different product: they are visual-only and cannot open, close, size, backtest, or trade. Converting an idea from an indicator to Strategy API V2 source is therefore required before using the entry points below ([`app/routes/indicator.py:181-185`](../../backend_api_python/app/routes/indicator.py#L181-L185), [`indicator.py:701-704`](../../backend_api_python/app/routes/indicator.py#L701-L704)). A successful simulation is not an order, a live-strategy start, a guarantee of provider data availability, or a claim about future performance.

**现有文档确认。** `routes` own HTTP mapping and must not own long-running jobs; services own workflows, while `data_sources` own market-data fetch policy ([`docs/architecture/MODULE_BOUNDARIES.md:10-17`](../architecture/MODULE_BOUNDARIES.md#L10-L17), [`MODULE_BOUNDARIES.md:46-61`](../architecture/MODULE_BOUNDARIES.md#L46-L61)).

## Human and Agent entry points

**代码确认。** The Human API mounts `POST /api/backtest/run` under a `login_required` route. It accepts JSON, calls the shared service synchronously, and returns its result plus `runId`; its related endpoints cover factor research, tuning, and user-scoped history/detail reads ([`app/openapi/register.py:61-90`](../../backend_api_python/app/openapi/register.py#L61-L90), [`app/routes/backtest_center.py:110-123`](../../backend_api_python/app/routes/backtest_center.py#L110-L123), [`backtest_center.py:126-311`](../../backend_api_python/app/routes/backtest_center.py#L126-L311)).

**代码确认。** The Agent Gateway exposes `POST /api/agent/v1/backtest/run`, requires capability scope `B`, and returns HTTP 202 with a job identifier. The caller later uses `R`-scope `GET /api/agent/v1/jobs/{job_id}` or its SSE stream; both reads are constrained to the caller's user id ([`app/routes/agent_v1/backtests.py:167-197`](../../backend_api_python/app/routes/agent_v1/backtests.py#L167-L197), [`app/routes/agent_v1/jobs.py:21-38`](../../backend_api_python/app/routes/agent_v1/jobs.py#L21-L38), [`jobs.py:46-105`](../../backend_api_python/app/routes/agent_v1/jobs.py#L46-L105)).

**当前行为（代码确认）。** These surfaces share `StrategyV2BacktestService`, not the HTTP lifetime or persistence destination. The Human route calls it with request-controlled `persist` defaulting to `true`; the Agent runner calls it with `persist=False`, so an agent backtest result is a job result rather than a `qd_backtest_runs` record ([`app/routes/backtest_center.py:83-107`](../../backend_api_python/app/routes/backtest_center.py#L83-L107), [`app/routes/agent_v1/backtests.py:130-164`](../../backend_api_python/app/routes/agent_v1/backtests.py#L130-L164)).

## Request and strategy inputs

**代码确认。** Human requests can supply inline `code`, or select an owned source/strategy by `sourceId`/`strategyId`; missing code or unavailable owned source/strategy is rejected. Both dates are required and parsed as `YYYY-MM-DD`; the service also rejects a non-increasing range and non-positive capital ([`app/routes/backtest_center.py:60-107`](../../backend_api_python/app/routes/backtest_center.py#L60-L107), [`app/services/strategy_v2/service.py:141-155`](../../backend_api_python/app/services/strategy_v2/service.py#L141-L155)).

**代码确认。** The Agent request has a narrower field allowlist: code, date range, capital, costs, leverage, and parameter object. It rejects extra fields, missing/misordered dates, non-object parameters, non-positive capital, oversized indicator code, and compilation failures before queuing ([`app/routes/agent_v1/backtests.py:25-74`](../../backend_api_python/app/routes/agent_v1/backtests.py#L25-L74)). The compiled source declares its universe, subscriptions/frequency, optional benchmark, warmup, and handlers; it must provide a data/rebalance handler or schedule ([`app/services/strategy_v2/contract.py:107-151`](../../backend_api_python/app/services/strategy_v2/contract.py#L107-L151), [`contract.py:176-276`](../../backend_api_python/app/services/strategy_v2/contract.py#L176-L276)).

**代码确认。** Agent validation checks every manifest market, declared instrument, subscription instrument, and benchmark against token allowlists. A restricted instrument token cannot submit a dynamic universe because its members cannot be enumerated safely at validation time ([`app/routes/agent_v1/backtests.py:76-110`](../../backend_api_python/app/routes/agent_v1/backtests.py#L76-L110)). The established market/instrument identity vocabulary, including crypto venue/product context, remains the one documented in [Market data](03-market-data.md#normalization-and-canonical-identity).

## Market data acquisition

**代码确认.** The service resolves a static declared universe or an owned dynamic universe; dynamic candidates are limited by `STRATEGY_V2_MAX_SYMBOLS` (default 600). It fetches each candidate concurrently with at most eight workers, retains non-empty frames, and returns skipped symbols as diagnostics ([`app/services/strategy_v2/service.py:300-361`](../../backend_api_python/app/services/strategy_v2/service.py#L300-L361)).

**代码确认.** `load_strategy_frame()` translates the declared frequency to the provider form, requests a small over-fetch window around the requested range, passes canonical market, symbol, exchange, and product context to `DataSourceFactory`, normalizes OHLCV columns/timestamps, trims to the requested interval, and excludes the currently open bar ([`app/services/strategy_v2/market_data.py:45-130`](../../backend_api_python/app/services/strategy_v2/market_data.py#L45-L130)). That factory boundary is the market-specific provider selection described in [Market data](03-market-data.md#data-source-and-provider-layers).

## Execution pipeline

**代码确认 — verified Human request-to-result flow.** `POST /api/backtest/run` authenticates the human user, accepts non-empty inline code directly or resolves a `sourceId`/`strategyId` through user-scoped lookups, parses inputs, and calls `StrategyV2BacktestService.run()` ([`app/routes/backtest_center.py:60-116`](../../backend_api_python/app/routes/backtest_center.py#L60-L116)). The service compiles the V2 program, resolves the universe, computes a warmup-inclusive fetch start, rejects oversized provider windows before fetching, loads frames, runs the event simulation, adds benchmark/provenance/diagnostics, and (when `persist`) stores the result before returning `(run_id, result)` to the route; the route sends an API data envelope that flattens result fields and adds `runId` ([`app/services/strategy_v2/service.py:141-298`](../../backend_api_python/app/services/strategy_v2/service.py#L141-L298), [`app/routes/backtest_center.py:114-116`](../../backend_api_python/app/routes/backtest_center.py#L114-L116)).

```mermaid
sequenceDiagram
    participant H as Human API caller
    participant R as /api/backtest/run
    participant S as StrategyV2BacktestService
    participant M as DataSourceFactory
    participant D as StrategyBacktestRepository
    H->>R: POST code/source + dates + assumptions
    R->>S: inline code or owned source/strategy + normalized inputs
    S->>S: compile, resolve universe, enforce range
    S->>M: fetch warmup-inclusive OHLCV frames
    M-->>S: normalized closed-bar frames
    S->>S: event-driven Strategy API V2 simulation
    S->>D: persist result when persist=true
    D-->>S: runId
    S-->>R: (runId, result)
    R-->>H: data: {...result, runId}
```

**代码确认。** Agent execution follows the same service pipeline only after request validation and job dispatch. `submit_job()` first inserts a queued durable job, then dispatches to Celery for supported backtests when enabled or to a bounded in-process thread pool otherwise; terminal success/failure is written back to the job row ([`app/routes/agent_v1/backtests.py:175-197`](../../backend_api_python/app/routes/agent_v1/backtests.py#L175-L197), [`app/utils/agent_jobs.py:76-161`](../../backend_api_python/app/utils/agent_jobs.py#L76-L161), [`app/tasks/agent_jobs.py:34-72`](../../backend_api_python/app/tasks/agent_jobs.py#L34-L72)).

## Limits, warmup, and presets

**代码确认。** Range policy normalizes market/timeframe and applies the strictest candidate-market limit. Limits vary by timeframe and, for US stocks and forex, by provider depth; the service validates the whole fetch window (selected dates plus warmup) before data access and returns structured remediation details when it is too large ([`app/services/backtest_limits.py:43-100`](../../backend_api_python/app/services/backtest_limits.py#L43-L100), [`strategy_v2/service.py:374-402`](../../backend_api_python/app/services/strategy_v2/service.py#L374-L402)). The range test proves an oversized one-minute request is rejected before the fetcher runs ([`tests/test_backtest_limits.py:96-128`](../../backend_api_python/tests/test_backtest_limits.py#L96-L128)).

**代码确认。** Warmup bars are converted to conservative calendar days by frequency; a rejected range reports selected/fetch days and either usable date suggestions or an explicit "warmup alone exceeds" outcome ([`app/services/backtest_limits.py:103-150`](../../backend_api_python/app/services/backtest_limits.py#L103-L150), [`backtest_limits.py:163-242`](../../backend_api_python/app/services/backtest_limits.py#L163-L242)). Script-source compilation exposes this policy to Human clients before a run ([`app/routes/script_source_routes.py:150-182`](../../backend_api_python/app/routes/script_source_routes.py#L150-L182)).

**代码确认。** Commission and slippage normalize missing or invalid non-numeric values to `0.0005`, preserve explicit zero commission, and clamp negative numeric values to `0.0` ([`app/services/backtest_execution.py:8-36`](../../backend_api_python/app/services/backtest_execution.py#L8-L36), [`tests/test_backtest_execution.py:7-16`](../../backend_api_python/tests/test_backtest_execution.py#L7-L16)). `backtest_presets` defines live-aligned and exploration defaults and never overwrites an explicit request field ([`app/services/backtest_presets.py:12-61`](../../backend_api_python/app/services/backtest_presets.py#L12-L61), [`tests/test_backtest_presets.py:8-25`](../../backend_api_python/tests/test_backtest_presets.py#L8-L25)). **待确认。** The inspected Human and Agent run routes do not call `apply_backtest_preset()`, so this document does not claim presets are currently active at either run entry point.

## Cache and result handling

**代码确认。** Frame loading uses a process-local, thread-safe cache key consisting of market, symbol, declared timeframe, market type, exchange id, and normalized start/end timestamps. Intraday `1m`/`5m`/`15m`/`30m` frames have a 300-second TTL; other frames have 1,800 seconds. The cache holds at most 64 copied DataFrames and evicts the entry nearest expiry; it is neither a result cache nor durable storage ([`app/services/strategy_v2/market_data.py:64-75`](../../backend_api_python/app/services/strategy_v2/market_data.py#L64-L75), [`app/services/backtest_cache.py:8-41`](../../backend_api_python/app/services/backtest_cache.py#L8-L41)).

**代码确认。** A persisted Human run writes inputs, manifest, code hash, complete result JSON, trade details, and equity points to `qd_backtest_runs`-related storage. List and detail reads filter by `user_id`; detail reads include the normalized result ([`app/services/strategy_v2/storage.py:13-82`](../../backend_api_python/app/services/strategy_v2/storage.py#L13-L82), [`storage.py:84-203`](../../backend_api_python/app/services/strategy_v2/storage.py#L84-L203)). Market-data provenance records content hashes and, for persisted market runs, snapshot identifiers ([`app/services/strategy_v2/service.py:223-244`](../../backend_api_python/app/services/strategy_v2/service.py#L223-L244), [`service.py:491-506`](../../backend_api_python/app/services/strategy_v2/service.py#L491-L506)).

**代码确认。** Agent results instead live on `qd_agent_jobs` with request, status, result/error/progress, timestamps, user, token, kind, and idempotency key. Polling and streaming expose only a matching user id ([`app/utils/agent_jobs.py:95-161`](../../backend_api_python/app/utils/agent_jobs.py#L95-L161), [`agent_jobs.py:358-403`](../../backend_api_python/app/utils/agent_jobs.py#L358-L403)).

## Isolation and safety

**代码确认。** Human ownership is applied while resolving source/strategy and while listing/getting runs; a caller cannot retrieve a run with a different `user_id` through these repository methods ([`app/routes/backtest_center.py:60-80`](../../backend_api_python/app/routes/backtest_center.py#L60-L80), [`backtest_center.py:277-306`](../../backend_api_python/app/routes/backtest_center.py#L277-L306)).

**代码确认。** Agent authorization occurs before queuing: `B` scope, token market/instrument allowlists, and the dynamic-universe restriction constrain what reaches the worker. The persisted job retains its user/token identity, and subsequent job reads add `R` scope plus user-scoped lookup ([`app/routes/agent_v1/backtests.py:76-110`](../../backend_api_python/app/routes/agent_v1/backtests.py#L76-L110), [`backtests.py:167-197`](../../backend_api_python/app/routes/agent_v1/backtests.py#L167-L197), [`app/routes/agent_v1/jobs.py:21-38`](../../backend_api_python/app/routes/agent_v1/jobs.py#L21-L38)).

**合理推断。** These checks protect both tenant data and provider capacity: manifest-derived instruments are checked before a potentially expensive data fan-out, and routing heavy Agent work through a job avoids holding an agent/LLM HTTP request open. They do not turn a simulation into permission to trade.

## Failure behavior

**代码确认。** Human validation/range errors return 400 with structured range data where applicable; unexpected run failures are logged and mapped to 500. The service rejects absent candidate data and returns per-symbol fetch failures as `symbolsSkipped` when some usable frames remain ([`app/routes/backtest_center.py:110-123`](../../backend_api_python/app/routes/backtest_center.py#L110-L123), [`app/services/strategy_v2/service.py:169-175`](../../backend_api_python/app/services/strategy_v2/service.py#L169-L175), [`service.py:327-361`](../../backend_api_python/app/services/strategy_v2/service.py#L327-L361)).

**代码确认。** Agent request validation returns its error before a job is created. Once queued, the runner changes status to `running`, stores result on success, or stores a bounded error and terminal `failed` progress event; polling/SSE return the resulting status, result, or error ([`app/routes/agent_v1/backtests.py:171-197`](../../backend_api_python/app/routes/agent_v1/backtests.py#L171-L197), [`app/utils/agent_jobs.py:116-140`](../../backend_api_python/app/utils/agent_jobs.py#L116-L140), [`agent_jobs.py:341-385`](../../backend_api_python/app/utils/agent_jobs.py#L341-L385)). SSE sends a snapshot first, pings idle connections, and emits a final result frame; a reconnect can specify a progress sequence ([`app/routes/agent_v1/jobs.py:46-105`](../../backend_api_python/app/routes/agent_v1/jobs.py#L46-L105)).

**待确认。** Job rows are durable and Celery tasks use late acknowledgement, but the inspected paths do not establish a stale-`running` recovery sweep, a general retry policy, or cancellation for backtests. Clients should poll a submitted job and reuse the same idempotency key only for a retry of the same logical submission; operational recovery policy needs explicit confirmation ([`app/tasks/agent_jobs.py:34-72`](../../backend_api_python/app/tasks/agent_jobs.py#L34-L72), [`app/utils/agent_auth.py:446-480`](../../backend_api_python/app/utils/agent_auth.py#L446-L480)).

## Why backtest execution is separated

**现有文档确认。** The module boundary assigns a unified V2 facade to `backtest_center`, service workflows to `services`, and says long-running work should be runnable as a job/worker task ([`docs/architecture/MODULE_BOUNDARIES.md:31-44`](../architecture/MODULE_BOUNDARIES.md#L31-L44), [`MODULE_BOUNDARIES.md:55-61`](../architecture/MODULE_BOUNDARIES.md#L55-L61)).

**合理推断。** Separating request mapping, manifest validation, market-data acquisition, simulation, result persistence, and Agent job transport lets the Human API give an immediate interactive result while the Agent API supplies bounded submit/poll behavior without duplicating financial assumptions or market-identity logic. It also keeps a transient OHLCV cache distinct from a reproducible persisted run and from a tenant-owned agent job.

## Adding a backtest capability

1. **合理推断。** Decide whether the feature is a chart-only indicator, a Strategy API V2 simulation input, a Human interactive read/write route, or an Agent asynchronous capability; do not add execution behavior to the indicator contract.
2. **现有文档确认。** Keep HTTP parsing/status mapping in the route and reusable execution/data workflow in services; make long-running Agent work a persisted job rather than a route-owned thread ([`docs/architecture/MODULE_BOUNDARIES.md:10-17`](../architecture/MODULE_BOUNDARIES.md#L10-L17), [`MODULE_BOUNDARIES.md:46-61`](../architecture/MODULE_BOUNDARIES.md#L46-L61)).
3. **合理推断。** Compile and validate source before data fan-out; preserve manifest-derived canonical market, symbol, venue, product, frequency, warmup, and provider-range checks.
4. **合理推断。** Define result owner and retention destination explicitly: user-scoped run storage for a Human historical result, or user/token-scoped job storage for Agent submission. Do not describe the in-memory frame cache as durable history.
5. **合理推断。** For a new Agent work-creating operation, define the scope, allowlists, terminal statuses, polling/SSE behavior, idempotent retry contract, and recovery observability before exposing an MCP adapter.
6. **代码确认.** Add focused tests for input rejection, range/warmup boundaries before fetch, cost/default behavior, ownership/allowlist denial, intended persistence, and terminal job behavior; existing focused tests provide examples ([`tests/test_backtest_limits.py:13-128`](../../backend_api_python/tests/test_backtest_limits.py#L13-L128), [`tests/test_backtest_execution.py:7-16`](../../backend_api_python/tests/test_backtest_execution.py#L7-L16), [`tests/test_agent_current_contract.py:42-63`](../../backend_api_python/tests/test_agent_current_contract.py#L42-L63)).

## Tests and evidence

| Evidence | What it verifies | Evidence status |
| --- | --- | --- |
| [`backend_api_python/tests/test_backtest_limits.py:13-128`](../../backend_api_python/tests/test_backtest_limits.py#L13-L128) | Provider/window limits, warmup-aware recommendations, strictest market policy, and rejection before fetching. | 代码确认 |
| [`backend_api_python/tests/test_backtest_execution.py:7-16`](../../backend_api_python/tests/test_backtest_execution.py#L7-L16) and [`test_backtest_presets.py:8-25`](../../backend_api_python/tests/test_backtest_presets.py#L8-L25) | Cost defaults/explicit zero and preset default non-overwrite behavior. | 代码确认 |
| [`backend_api_python/tests/test_strategy_v2_service.py:39-76`](../../backend_api_python/tests/test_strategy_v2_service.py#L39-L76) | V2 run output, persistence inputs, provenance/snapshot, and benchmark shape with a controlled frame fetcher. | 代码确认 |
| [`backend_api_python/tests/test_agent_current_contract.py:42-63`](../../backend_api_python/tests/test_agent_current_contract.py#L42-L63) | Agent date validation, benchmark allowlist enforcement, and restricted dynamic-universe rejection. | 代码确认 |

**待确认。** Source and focused tests establish current code behavior, not live provider coverage, cache hit rate, worker/Celery deployment topology, durable-job retry/cancellation policy, or real-world execution quality. Verify those operational properties in the target environment before setting an SLA or making trading decisions.
