# Human Web API

## Purpose and non-responsibilities

**代码确认。** The human web API is the Flask surface that serves the browser-oriented `/api/...` endpoints. `create_app()` enables CORS, HTTP observability, and route registration only when `register_http_routes=True` ([`app/__init__.py:127-153`](../../backend_api_python/app/__init__.py#L127-L153)); `register_routes()` initializes this surface through OpenAPI and separately mounts the Agent Gateway ([`app/routes/__init__.py:7-13`](../../backend_api_python/app/routes/__init__.py#L7-L13)). The Agent Gateway under `/api/agent/v1` is therefore outside this document's contract.

**现有文档确认。** HTTP routes own request parsing, authentication, service invocation, and HTTP response mapping; they must not own long-running workflows or exchange-specific logic ([`docs/architecture/ARCHITECTURE.md:70-103`](../architecture/ARCHITECTURE.md#L70-L103)). This document records the current human API boundary, not a proposal to migrate or refactor route handlers.

## Registration and URL ownership

**代码确认。** `init_openapi()` creates the shared `flask-smorest` `Api`, registers common schemas, and calls `register_human_blueprints()` ([`app/openapi/__init__.py:29-146`](../../backend_api_python/app/openapi/__init__.py#L29-L146)). The registration table imports route-owned blueprints and supplies the URL prefix: for example `auth_blp` is mounted at `/api/auth`, `kline_blp` at `/api/indicator`, `strategy_blp` at `/api`, and `settings_blp` at `/api/settings` ([`app/openapi/register.py:56-113`](../../backend_api_python/app/openapi/register.py#L56-L113)). Thus, `@kline_blp.route('/kline')` becomes `GET /api/indicator/kline`, while `@strategy_blp.route('/strategies/...')` becomes `/api/strategies/...`.

**代码确认.** Route bodies remain in `backend_api_python/app/routes/`; OpenAPI registration is a wiring and specification boundary rather than a replacement handler layer ([`app/openapi/register.py:1-6`](../../backend_api_python/app/openapi/register.py#L1-L6)). `HumanBlueprint` adds standard 200 and 400 envelope schemas to non-SSE routes when a handler has not supplied them ([`app/openapi/blueprint.py:18-35`](../../backend_api_python/app/openapi/blueprint.py#L18-L35)).

**合理推断.** Keeping prefixes in one registration table makes URL ownership reviewable without moving the existing handler modules. It does not mean every handler has identical parsing or response implementation.

## Validation and response contracts

**代码确认.** Typed endpoints use `@arguments(...)` schemas from `app/openapi/schemas/`. For example, login applies `LoginRequestSchema` to JSON before entering `login(data)` and declares `LoginResponseSchema` ([`app/routes/auth.py:144-147`](../../backend_api_python/app/routes/auth.py#L144-L147)); that request schema requires a password and either `username` or `account` ([`app/openapi/schemas/high_risk.py:8-18`](../../backend_api_python/app/openapi/schemas/high_risk.py#L8-L18)). A 422 validation failure is translated centrally to HTTP 400 with `{code: 0, msg: "Invalid request data", data: {errors: ...}}` ([`app/openapi/__init__.py:113-123`](../../backend_api_python/app/openapi/__init__.py#L113-L123)).

**代码确认.** The documented standard success body is `{code: 1, msg, data}` and the documented error body is `{code: 0, msg, data}` ([`app/openapi/schemas/common.py:11-28`](../../backend_api_python/app/openapi/schemas/common.py#L11-L28)); the `ok()` and `fail()` helpers encode the same convention ([`app/openapi/helpers.py:11-18`](../../backend_api_python/app/openapi/helpers.py#L11-L18)). Route handlers also return `jsonify` envelopes directly, including strategy helpers ([`app/routes/strategy.py:42-47`](../../backend_api_python/app/routes/strategy.py#L42-L47)).

**待确认.** Envelope shape is a broad current convention, not a proven invariant for every legacy route: some existing responses add fields such as `meta` on kline reads ([`app/routes/kline.py:154-162`](../../backend_api_python/app/routes/kline.py#L154-L162)). New endpoint work should declare its request/response schema and preserve the established envelope unless a separately approved contract change is needed.

## Authentication and authorization

**代码确认.** `login_required` reads a Bearer token, verifies it, and places `g.user`, `g.user_id`, and `g.user_role` in Flask request context; missing or invalid tokens receive a 401 envelope ([`app/utils/auth.py:155-186`](../../backend_api_python/app/utils/auth.py#L155-L186)). Token verification also checks the persisted token version when it is present ([`app/utils/auth.py:81-142`](../../backend_api_python/app/utils/auth.py#L81-L142)).

**代码确认.** `admin_required` must follow `login_required` and permits only `g.user_role == 'admin'`; otherwise it returns 403. `manager_required` and `permission_required` provide the corresponding manager/admin and named-permission checks ([`app/utils/auth.py:189-246`](../../backend_api_python/app/utils/auth.py#L189-L246)). Login itself is public, validates its body, delegates security and user checks, and only permits legacy environment authentication in explicit single-user mode ([`app/routes/auth.py:144-215`](../../backend_api_python/app/routes/auth.py#L144-L215)).

## Tenant and request context

**代码确认.** The present request identity boundary is the authenticated user, not a documented tenant object: strategy routes pass `int(g.user_id)` to service calls when reading, creating, and updating strategies ([`app/routes/strategy.py:50-103`](../../backend_api_python/app/routes/strategy.py#L50-L103)). The strategy service adds `user_id` to its database predicates for user-scoped reads and status changes ([`app/services/strategy.py:120-152`](../../backend_api_python/app/services/strategy.py#L120-L152)).

**代码确认.** HTTP observability accepts a syntactically valid `X-Request-ID` or generates one, stores it in `g` and a context variable, attaches it to the response, and records request metrics by method, route, and status ([`app/observability/http.py:18-56`](../../backend_api_python/app/observability/http.py#L18-L56)). This middleware is initialized only for the HTTP application path ([`app/__init__.py:134-152`](../../backend_api_python/app/__init__.py#L134-L152)).

**待确认.** No inspected source establishes a separate multi-tenant identifier, tenant-resolution policy, or cross-tenant administrator policy. Do not treat `g.user_id` as a substitute for such a model if one is introduced later.

## Representative read flow

**代码确认 — verified end-to-end flow.** `GET /api/indicator/kline` is registered by mounting `kline_blp` at `/api/indicator` ([`app/openapi/register.py:62-91`](../../backend_api_python/app/openapi/register.py#L62-L91)). The route parses and bounds query parameters, constructs `MarketContext` for crypto input, rejects unsupported exchanges and invalid market/symbol pairs, then calls `guarded_cached()` around `KlineService.get_kline()` ([`app/routes/kline.py:64-131`](../../backend_api_python/app/routes/kline.py#L64-L131)).

**代码确认.** The request guard coalesces identical in-flight work, caps concurrent work by namespace, uses fresh/stale cache entries, and returns stale data on timeout or upstream failure when available ([`app/utils/request_guard.py:55-132`](../../backend_api_python/app/utils/request_guard.py#L55-L132)). `KlineService` then normalizes the market and delegates retrieval to `DataSourceFactory.get_kline`, with its own cache for non-historical requests ([`app/services/kline.py:21-69`](../../backend_api_python/app/services/kline.py#L21-L69)). The route returns the human success envelope plus context and bar count, or maps `RequestGuardError` to its declared status ([`app/routes/kline.py:154-170`](../../backend_api_python/app/routes/kline.py#L154-L170)).

```mermaid
flowchart LR
    client["Browser client"] --> route["GET /api/indicator/kline\nroute parsing + market checks"]
    route --> guard["guarded_cached\nsingleflight / concurrency / stale cache"]
    guard --> service["KlineService"]
    service --> source["DataSourceFactory\nmarket-data provider"]
    guard --> response["JSON envelope + meta"]
```

**合理推断.** This split keeps request-specific parameter handling and response shape at the route, while the reusable market-data lookup and cache policy stay below the HTTP boundary.

## Representative write flow

**代码确认.** `POST /api/strategies/<strategy_id>/start` requires `login_required`, first loads the strategy for `g.user_id`, persists status `running` through `StrategyService`, then delegates lifecycle execution to `get_trading_executor()` ([`app/routes/strategy.py:123-144`](../../backend_api_python/app/routes/strategy.py#L123-L144)). A missing/unowned strategy returns 404; a queued start can return HTTP 202 with `status: starting`; failure resets the persisted status and returns 409.

**代码确认.** In the API role, the executor can be `StrategyCommandClient`, which persists a durable start command and waits only for its configured short observation window ([`app/startup.py:21-33`](../../backend_api_python/app/startup.py#L21-L33), [`app/services/strategy_command_client.py:19-55`](../../backend_api_python/app/services/strategy_command_client.py#L19-L55)). The trading worker later acquires the runtime lease and starts the executor ([`app/workers/trading.py:127-146`](../../backend_api_python/app/workers/trading.py#L127-L146)).

**合理推断.** The route can acknowledge a queued command without owning the strategy runtime; persistence and worker execution are distinct from the HTTP request lifetime.

## Privileged administration flow

**代码确认.** `GET /api/settings/values` is mounted by `settings_blp` under `/api/settings` and is guarded by `login_required` plus `admin_required` ([`app/openapi/register.py:74-102`](../../backend_api_python/app/openapi/register.py#L74-L102), [`app/routes/settings.py:1742-1765`](../../backend_api_python/app/routes/settings.py#L1742-L1765)). It reads current configuration values, returns configured state for password-type fields, and deliberately emits an empty string instead of the stored secret.

**代码确认.** `POST /api/settings/save` has the same authorization decorators, filters submitted keys through `CONFIG_SCHEMA`, writes the permitted values, clears configuration cache, reloads runtime environment, refreshes services, and returns updated key names plus restart/reload status. When it attempted administrator-email synchronization, the response additionally includes the resulting `admin_email_sync` object, which can contain a message ([`app/routes/settings.py:1805-1908`](../../backend_api_python/app/routes/settings.py#L1805-L1908)). It does not expose stored secret values in its response.

**合理推断.** Administrative configuration is a privileged route-local integration point because it coordinates configuration persistence and runtime refresh. Its sensitive read behavior is explicitly covered by a masking test, so extensions should preserve masked output rather than echoing submitted values.

## Service-layer boundary

**代码确认.** Services own reusable domain/persistence work. For example, `StrategyService.create_strategy()` delegates deployment persistence, and `update_strategy()` merges permitted changes before saving through the deployment service ([`app/services/strategy.py:154-187`](../../backend_api_python/app/services/strategy.py#L154-L187)); `UserService.list_users()` owns its paginated database query ([`app/services/user_service.py:975-1048`](../../backend_api_python/app/services/user_service.py#L975-L1048)). Route code should translate HTTP input to those calls, enforce route-level access, and map results to HTTP.

**现有文档确认.** The repository's module-boundary document assigns HTTP mapping to `routes`, workflows to `services`, and venue-specific normalization to `services/live_trading` ([`docs/architecture/MODULE_BOUNDARIES.md:6-19`](../architecture/MODULE_BOUNDARIES.md#L6-L19)).

**合理推断.** Routes should not own reusable business logic because the same use case may be called by other HTTP routes, workers, or command clients; copying it into each handler would split validation, persistence, and failure behavior across entry points.

## Error handling and observability

**代码确认.** Schema validation is normalized by the global 422 handler, authentication and authorization decorators return 401/403 envelopes, and individual handlers map domain or infrastructure failures to route-specific HTTP status codes ([`app/openapi/__init__.py:113-123`](../../backend_api_python/app/openapi/__init__.py#L113-L123), [`app/utils/auth.py:172-199`](../../backend_api_python/app/utils/auth.py#L172-L199)). Kline overload/timeout failures are explicitly represented by `RequestGuardError` as 429, 503, or 504 depending on the condition ([`app/utils/request_guard.py:26-31`](../../backend_api_python/app/utils/request_guard.py#L26-L31), [`app/routes/kline.py:164-170`](../../backend_api_python/app/routes/kline.py#L164-L170)).

**代码确认.** Request middleware records in-progress, count, and duration metrics and returns `X-Request-ID`; the JSON logger reads the same context variable into log records ([`app/observability/http.py:25-56`](../../backend_api_python/app/observability/http.py#L25-L56), [`app/utils/logger.py:11-26`](../../backend_api_python/app/utils/logger.py#L11-L26)).

**待确认.** A uniform domain-exception-to-HTTP mapping, production alert thresholds, and a complete error-code catalogue are not established by the inspected sources. New endpoints should follow the relevant local route convention and add tests for non-success behavior.

## Why the API is structured this way

**代码确认.** OpenAPI can document shared schemas and registered route handlers without forcing all legacy handlers to move at once ([`app/openapi/__init__.py:1-6`](../../backend_api_python/app/openapi/__init__.py#L1-L6), [`app/openapi/register.py:56-113`](../../backend_api_python/app/openapi/register.py#L56-L113)). Authentication supplies a single request identity context, while observability supplies an independent request correlation context ([`app/utils/auth.py:155-184`](../../backend_api_python/app/utils/auth.py#L155-L184), [`app/observability/http.py:25-47`](../../backend_api_python/app/observability/http.py#L25-L47)).

**合理推断.** This arrangement lets human-facing compatibility remain at the HTTP edge while services, persistence, workers, and external adapters can evolve behind it. The inference is architectural rationale; it does not claim that every route has already reached the intended boundary.

## Adding or changing an endpoint

1. **代码确认.** Put the handler in the relevant `backend_api_python/app/routes/` module and expose its `HumanBlueprint` through `app/openapi/register.py`; URL prefixes are assigned there ([`app/openapi/register.py:56-113`](../../backend_api_python/app/openapi/register.py#L56-L113)).
2. **现有文档确认.** Keep HTTP parsing, authorization, and response mapping in the route; move reusable workflow and persistence work to `app/services/`, and venue integration to `app/services/live_trading/` when applicable ([`docs/architecture/MODULE_BOUNDARIES.md:6-19`](../architecture/MODULE_BOUNDARIES.md#L6-L19)).
3. **代码确认.** Apply `login_required` before role/permission decorators, and pass `g.user_id` to user-owned service operations rather than trusting a client-supplied owner identifier ([`app/utils/auth.py:155-246`](../../backend_api_python/app/utils/auth.py#L155-L246), [`app/routes/strategy.py:83-103`](../../backend_api_python/app/routes/strategy.py#L83-L103)).
4. **代码确认.** For typed or high-risk inputs, add or reuse a Marshmallow schema in `app/openapi/schemas/` and use `@arguments`; validation failures will receive the shared 400 envelope ([`app/openapi/schemas/high_risk.py:8-18`](../../backend_api_python/app/openapi/schemas/high_risk.py#L8-L18), [`app/openapi/__init__.py:113-123`](../../backend_api_python/app/openapi/__init__.py#L113-L123)).
5. **合理推断.** Preserve the human `{code, msg, data}` contract, do not return secret material, and add focused route/service tests covering authorization, invalid input, success, and relevant persistence or external-dependency behavior.

## Tests and evidence

| Evidence | What it verifies | 证据状态 |
| --- | --- | --- |
| [`backend_api_python/tests/test_high_risk_api_contracts.py:28-49`](../../backend_api_python/tests/test_high_risk_api_contracts.py#L28-L49) | High-risk operations appear with typed OpenAPI input, and invalid login input returns the shared validation envelope. | 代码确认 |
| [`backend_api_python/tests/test_auth_legacy_fallback.py:1-35`](../../backend_api_python/tests/test_auth_legacy_fallback.py#L1-L35) | Database authentication failure does not fall back to legacy credentials unless single-user mode is enabled. | 代码确认 |
| [`backend_api_python/tests/test_executor_strategy_routes_e2e.py:72-123`](../../backend_api_python/tests/test_executor_strategy_routes_e2e.py#L72-L123) | Authenticated strategy executor creation and subsequent start route delegation using fakes. | 代码确认 |
| [`backend_api_python/tests/test_settings_secret_masking.py:1-53`](../../backend_api_python/tests/test_settings_secret_masking.py#L1-L53) | Privileged settings reads mask password fields while indicating configuration state. | 代码确认 |

| Route | Input / guards | Delegation and durable or external boundary | Response and evidence | 证据状态 |
| --- | --- | --- | --- | --- |
| `POST /api/auth/login` | `LoginRequestSchema`; public | `SecurityService`, `UserService`, MFA/security logging, then token issue and last-login update ([`app/routes/auth.py:144-293`](../../backend_api_python/app/routes/auth.py#L144-L293)). | Human envelope; invalid typed input is tested in [`test_high_risk_api_contracts.py`](../../backend_api_python/tests/test_high_risk_api_contracts.py#L41-L49). | 代码确认 |
| `GET /api/indicator/kline` | Query parsing and market/symbol checks; public | `guarded_cached` → `KlineService` → `DataSourceFactory` market-data access ([`app/routes/kline.py:64-131`](../../backend_api_python/app/routes/kline.py#L64-L131), [`app/services/kline.py:46-69`](../../backend_api_python/app/services/kline.py#L46-L69)). | Envelope with `meta`; route-specific HTTP test **待确认** in the inspected test set. | 代码确认 |
| `POST /api/strategies/<id>/start` | `login_required`; owner read via `g.user_id` | `StrategyService` status persistence → executor; API-role client can enqueue a durable command for the trading worker ([`app/routes/strategy.py:123-144`](../../backend_api_python/app/routes/strategy.py#L123-L144), [`app/services/strategy_command_client.py:26-55`](../../backend_api_python/app/services/strategy_command_client.py#L26-L55)). | 200/202 success or 404/409 error; exercised by [`test_executor_strategy_routes_e2e.py`](../../backend_api_python/tests/test_executor_strategy_routes_e2e.py#L72-L123). | 代码确认 |
| `GET /api/settings/values` and `POST /api/settings/save` | `login_required`, then `admin_required` | Configuration read/write and runtime refresh; optional `UserService` admin-email sync ([`app/routes/settings.py:1742-1765`](../../backend_api_python/app/routes/settings.py#L1742-L1765), [`app/routes/settings.py:1805-1908`](../../backend_api_python/app/routes/settings.py#L1805-L1908)). | Masked configuration-read envelope; masking verified by [`test_settings_secret_masking.py`](../../backend_api_python/tests/test_settings_secret_masking.py#L1-L53). | 代码确认 |

**待确认.** The evidence above establishes route and contract behavior, but does not prove production deployment policy, tenant semantics, or complete endpoint-by-endpoint OpenAPI parity.
