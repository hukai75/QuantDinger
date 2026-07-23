# Users, Authentication, and Tenancy

## Purpose and boundaries

**代码确认。** This document records the current browser-facing user identity, authorization, account, and user-ownership behavior. The human API authenticates a signed Bearer JWT and sets request-local Flask context; it does not establish a separately modelled tenant object ([`app/utils/auth.py:155-186`](../../backend_api_python/app/utils/auth.py#L155-L186)).

**代码确认。** The Agent Gateway is a different credential pipeline: a persisted, scoped machine token is looked up and supplies `g.agent_user_id`, rather than using the human JWT decorator ([`app/utils/agent_auth.py:364-417`](../../backend_api_python/app/utils/agent_auth.py#L364-L417)). Its scopes and token lifecycle are documented in [Agent Gateway and MCP](02-agent-gateway-and-mcp.md); this document does not redefine them.

**待确认。** No inspected source proves a global tenant resolver, database row-level security policy, or universal service-layer ownership guard. References to “tenant” below mean the current `user_id` ownership key only, not a guaranteed multi-tenant security boundary.

## User records and roles

**代码确认。** `qd_users` stores the identity/profile and account-control fields consumed here: id, username, email, nickname, avatar, status, role, timezone, credits, timestamps, and login-derived metadata ([`app/services/user_service.py:530-575`](../../backend_api_python/app/services/user_service.py#L530-L575)). Password hashes are selected only by authentication lookups and are removed before a successful password-auth result is returned ([`app/services/user_service.py:580-659`](../../backend_api_python/app/services/user_service.py#L580-L659)).

**代码确认。** Roles are ordered as `viewer`, `user`, `manager`, and `admin`; permissions are a static role-to-capability mapping rather than per-user grants ([`app/services/user_service.py:67-76`](../../backend_api_python/app/services/user_service.py#L67-L76), [`app/services/user_service.py:1103-1105`](../../backend_api_python/app/services/user_service.py#L1103-L1105)). A normal self-service profile read uses the authenticated `g.user_id`, adds the role-derived permissions, and joins only that user’s billing/profile data ([`app/routes/user.py:460-509`](../../backend_api_python/app/routes/user.py#L460-L509)).

**代码确认。** Administration is intentionally cross-user: list, detail, create, update, delete, password reset, and role inspection routes require `login_required` and `admin_required` ([`app/routes/user.py:50-305`](../../backend_api_python/app/routes/user.py#L50-L305)). In contrast, profile update accepts only nickname, avatar, and timezone for the caller; it does not accept client-selected role, status, or email ([`app/routes/user.py:515-564`](../../backend_api_python/app/routes/user.py#L515-L564)).

## Login flow

**代码确认 — verified login-to-context-to-owner flow.** Password login validates typed input, applies Turnstile/clearance and login-rate checks, calls `UserService.authenticate`, rejects disabled or pending accounts, pauses for MFA when required, increments token version through `issue_login_token`, and returns the JWT ([`app/routes/auth.py:144-293`](../../backend_api_python/app/routes/auth.py#L144-L293), [`app/services/auth_session.py:87-103`](../../backend_api_python/app/services/auth_session.py#L87-L103)). On the next protected request, `login_required` verifies that JWT and puts its subject, `user_id`, and role in `g` ([`app/utils/auth.py:155-184`](../../backend_api_python/app/utils/auth.py#L155-L184)). A strategy read then passes `int(g.user_id)` into `StrategyService`, whose query adds `AND user_id = ?`; an unowned id is therefore returned as 404 by that route ([`app/routes/strategy.py:50-80`](../../backend_api_python/app/routes/strategy.py#L50-L80), [`app/services/strategy.py:142-152`](../../backend_api_python/app/services/strategy.py#L142-L152)).

**代码确认。** The focused strategy route test issues a JWT for user 7 and verifies authenticated create/start behavior. Its fake service contains owner-mismatch logic, but the test itself exercises only owner 7; it proves authenticated owner propagation and create/start behavior, not cross-user denial ([`backend_api_python/tests/test_executor_strategy_routes_e2e.py:4-19`](../../backend_api_python/tests/test_executor_strategy_routes_e2e.py#L4-L19), [`backend_api_python/tests/test_executor_strategy_routes_e2e.py:64-123`](../../backend_api_python/tests/test_executor_strategy_routes_e2e.py#L64-L123)).

**代码确认。** Password authentication accepts username or email, requires an active account, and reports passwordless code-login accounts to the route so it can direct them to code login or password setup ([`app/services/user_service.py:622-659`](../../backend_api_python/app/services/user_service.py#L622-L659)). The environment-backed legacy identity path is only reached when explicit single-user mode is enabled; a test verifies it is not called when that mode is off ([`app/routes/auth.py:191-223`](../../backend_api_python/app/routes/auth.py#L191-L223), [`backend_api_python/tests/test_auth_legacy_fallback.py:1-35`](../../backend_api_python/tests/test_auth_legacy_fallback.py#L1-L35)).

## JWT and token-version model

**代码确认。** A human JWT is HS256-signed and contains expiry, issued-at time, subject, `user_id`, role, and `token_version`; its configured lifetime is seven days ([`app/utils/auth.py:47-78`](../../backend_api_python/app/utils/auth.py#L47-L78)). Verification checks signature/expiry and, when both claims exist, compares the token’s version with the current `qd_users.token_version` value ([`app/utils/auth.py:81-142`](../../backend_api_python/app/utils/auth.py#L81-L142)).

**代码确认.** Interactive password/MFA login uses `issue_login_token()`, which increments the persisted version before generating the JWT ([`app/routes/auth.py:265-270`](../../backend_api_python/app/routes/auth.py#L265-L270), [`app/services/auth_session.py:87-103`](../../backend_api_python/app/services/auth_session.py#L87-L103)). Email-code and OAuth callbacks perform the same increment-and-issue sequence ([`app/routes/auth.py:530-543`](../../backend_api_python/app/routes/auth.py#L530-L543), [`app/routes/auth.py:1077-1092`](../../backend_api_python/app/routes/auth.py#L1077-L1092)). The increment is persisted before its new value is read and returned ([`app/services/user_service.py:700-727`](../../backend_api_python/app/services/user_service.py#L700-L727)).

**代码确认.** Consequently, after a successful login that increments the version, any earlier human JWT with the old version fails the version comparison on its next protected request: this is the current single-current-token effect. Registration’s immediate JWT instead uses the newly created account’s existing version ([`app/routes/auth.py:826-838`](../../backend_api_python/app/routes/auth.py#L826-L838)). There is no inspected dedicated token-version regression test; this statement is implementation-confirmed rather than test-confirmed.

## Authorization decorators and permissions

**代码确认。** `login_required` is the common human identity decorator. `admin_required` requires role `admin`, `manager_required` accepts manager or admin, and `permission_required(name)` resolves the current role’s static permission list; role/permission decorators must follow successful login context establishment ([`app/utils/auth.py:155-246`](../../backend_api_python/app/utils/auth.py#L155-L246)). A missing or invalid human token returns 401; role or permission denial returns 403.

**代码确认。** A role guard answers whether a caller may use a privileged capability; it does not add object ownership predicates. Human routes that act on user-owned records must separately derive the owner from `g.user_id` and pass it to an ownership-aware service, as the strategy routes do for list/create/update/delete/start ([`app/routes/strategy.py:67-143`](../../backend_api_python/app/routes/strategy.py#L67-L143)).

**待确认。** `permission_required` does not prove every route has a permission decorator, and a service method that accepts `user_id=None` can be called without an owner condition by another caller ([`app/services/strategy.py:120-152`](../../backend_api_python/app/services/strategy.py#L120-L152)). Treat decorator choice and every query predicate as capability-specific review points.

## Tenant context and data isolation

**代码确认。** The human request context provides `g.user`, `g.user_id`, and `g.user_role`; it does not provide `g.tenant_id` ([`app/utils/auth.py:155-184`](../../backend_api_python/app/utils/auth.py#L155-L184)). Current tenant-like isolation is therefore explicit ownership filtering by `user_id`, not a middleware guarantee. Profile notification settings and chart templates similarly pass the caller’s id to their service helpers, whose SQL updates/selects use `WHERE id = ?` on that user’s row ([`app/routes/user.py:754-821`](../../backend_api_python/app/routes/user.py#L754-L821), [`app/services/user_preferences.py:34-75`](../../backend_api_python/app/services/user_preferences.py#L34-L75)).

**代码确认。** The strongest inspected owned-resource example is strategies: the route overwrites a create payload’s supplied owner with `g.user_id`, and reads/updates/deletes/status changes use owner-filtered service calls ([`app/routes/strategy.py:67-143`](../../backend_api_python/app/routes/strategy.py#L67-L143), [`app/services/strategy.py:120-222`](../../backend_api_python/app/services/strategy.py#L120-L222)).

**代码确认。** Administrative routes deliberately bypass that self-service boundary after an admin-role check, for example by listing all users or loading a requested user id ([`app/routes/user.py:50-155`](../../backend_api_python/app/routes/user.py#L50-L155)). This is expected privileged behavior, but it means “all authenticated requests are tenant-scoped” is false.

**待确认。** No inspected human-route middleware injects owner filters automatically, and no source reviewed proves that every user-owned table or legacy route receives an owner predicate. New user-owned capabilities must not trust a request `user_id`; derive it from `g`, pass it through every service/repository operation, and add a cross-user 404/403 test.

**代码确认。** Agent identity is distinct: an Agent Gateway token row has a `user_id`, is checked for active/expiry/scope/rate limit, and sets `g.agent_user_id` ([`app/utils/agent_auth.py:63-101`](../../backend_api_python/app/utils/agent_auth.py#L63-L101), [`app/utils/agent_auth.py:364-417`](../../backend_api_python/app/utils/agent_auth.py#L364-L417)). Agent job reads call `current_user_id()` and query by job id plus that user id ([`app/routes/agent_v1/jobs.py:21-38`](../../backend_api_python/app/routes/agent_v1/jobs.py#L21-L38)). It is user-scoped machine access, not a replacement for human JWT context or proof of a global tenant model.

## Password, MFA, OAuth, and recovery paths

**代码确认。** Registration verifies an email code, validates password strength, creates an active `user`-role account, and returns an immediate JWT ([`app/routes/auth.py:701-877`](../../backend_api_python/app/routes/auth.py#L701-L877)). Email-code login verifies a login code, can create a passwordless active user when registration is enabled, and applies MFA to an existing user before issuing its JWT ([`app/routes/auth.py:371-595`](../../backend_api_python/app/routes/auth.py#L371-L595)).

**代码确认。** MFA is authenticator-app/TOTP based: password login can return a challenge instead of a JWT, and `/mfa/verify-login` verifies it, reloads an active user, and only then issues the token ([`app/routes/auth.py:236-263`](../../backend_api_python/app/routes/auth.py#L236-L263), [`app/routes/auth.py:300-364`](../../backend_api_python/app/routes/auth.py#L300-L364)). Logged-in users can inspect, set up, confirm, or disable their own MFA state using `g.user_id` ([`app/routes/user.py:567-639`](../../backend_api_python/app/routes/user.py#L567-L639)).

**代码确认。** Password recovery verifies an email code and password strength, updates the account password, clears account login attempts, and records a security event ([`app/routes/auth.py:884-945`](../../backend_api_python/app/routes/auth.py#L884-L945)). The authenticated password-change endpoint independently verifies a code tied to the current user’s email ([`app/routes/auth.py:948-1005`](../../backend_api_python/app/routes/auth.py#L948-L1005)). These password updates do not themselves increment `token_version` in the inspected implementation ([`app/services/user_service.py:902-926`](../../backend_api_python/app/services/user_service.py#L902-L926)).

**代码确认。** Google and GitHub OAuth callbacks validate provider state through the OAuth service, get or create a local user, increment token version, generate a human JWT, and redirect the browser with it ([`app/routes/auth.py:1037-1104`](../../backend_api_python/app/routes/auth.py#L1037-L1104), [`app/routes/auth.py:1136-1201`](../../backend_api_python/app/routes/auth.py#L1136-L1201)). OAuth availability is configuration-dependent; no provider credential values belong in documentation or logs.

## Session invalidation and concurrent login behavior

**代码确认。** A new successful password, MFA-completed password, email-code, or OAuth login normally advances the account token version and causes older versioned human JWTs to become invalid on verification ([`app/services/auth_session.py:87-103`](../../backend_api_python/app/services/auth_session.py#L87-L103), [`app/utils/auth.py:81-142`](../../backend_api_python/app/utils/auth.py#L81-L142)). This is a database-backed, single-current-token model rather than a per-device session registry.

**代码确认。** `/logout` is explicitly stateless and only returns a successful response; the client removes its token and the route does not revoke server-side state ([`app/routes/auth.py:1210-1217`](../../backend_api_python/app/routes/auth.py#L1210-L1217)). Disabling an account blocks future login; already-issued JWTs are not shown here to be checked against current account status on every request ([`app/routes/auth.py:225-232`](../../backend_api_python/app/routes/auth.py#L225-L232), [`app/utils/auth.py:81-103`](../../backend_api_python/app/utils/auth.py#L81-L103)).

**待确认。** There is no inspected atomic concurrency test for two simultaneous logins, no per-device logout, and no guaranteed revocation-on-password-reset path. The version increment reduces the usual repeated-login window, but security-sensitive lifecycle changes should be reviewed for explicit token-version increment and a regression test.

## Failure and abuse controls

**代码确认。** Login checks Turnstile or a short-lived clearance when enabled, then rate-limits both IP and account before credential verification; blocked attempts return 429 ([`app/routes/auth.py:175-187`](../../backend_api_python/app/routes/auth.py#L175-L187), [`app/services/security_service.py:185-197`](../../backend_api_python/app/services/security_service.py#L185-L197), [`app/services/security_service.py:288-307`](../../backend_api_python/app/services/security_service.py#L288-L307)). Failed attempts are persisted and successful authentication clears the relevant records ([`app/services/security_service.py:203-232`](../../backend_api_python/app/services/security_service.py#L203-L232), [`app/routes/auth.py:217-284`](../../backend_api_python/app/routes/auth.py#L217-L284)).

**代码确认。** Verification-code requests are throttled per email and IP, although the inspected service returns allowed on a database error; security events are best-effort persisted separately ([`app/services/security_service.py:371-413`](../../backend_api_python/app/services/security_service.py#L371-L413), [`app/services/security_service.py:334-365`](../../backend_api_python/app/services/security_service.py#L334-L365)). Treat that fail-open verification-code limiter as an availability/security trade-off, not an unconditional abuse barrier.

**代码确认。** Typed high-risk API contracts cover login, registration, reset, and change-password endpoints; malformed login input is tested to receive the standard validation envelope ([`backend_api_python/tests/test_high_risk_api_contracts.py:12-49`](../../backend_api_python/tests/test_high_risk_api_contracts.py#L12-L49)).

## Why identity is centralized

**代码确认。** Centralizing human JWT parsing/version checks in `login_required` gives protected routes one source for request identity and role context ([`app/utils/auth.py:155-184`](../../backend_api_python/app/utils/auth.py#L155-L184)). Centralizing role permissions in `UserService` likewise prevents each UI route from inventing a separate role table ([`app/services/user_service.py:67-76`](../../backend_api_python/app/services/user_service.py#L67-L76)).

**合理推断。** This centralization should be used to derive identity, but not mistaken for ownership enforcement: object-specific service predicates remain the enforcement point. Keeping machine tokens in the Agent Gateway avoids treating an automation credential as a browser session, while still retaining an accountable user relationship ([`app/utils/agent_auth.py:364-417`](../../backend_api_python/app/utils/agent_auth.py#L364-L417)).

## Adding a protected capability

1. **代码确认。** Put the browser route behind `login_required`; add `admin_required`, `manager_required`, or `permission_required` only when the capability requires that role/capability level ([`app/utils/auth.py:155-246`](../../backend_api_python/app/utils/auth.py#L155-L246)).
2. **代码确认。** For a user-owned object, ignore any client owner field and use `int(g.user_id)` for create, read, update, delete, and state transitions, following the strategy route/service pattern ([`app/routes/strategy.py:67-143`](../../backend_api_python/app/routes/strategy.py#L67-L143), [`app/services/strategy.py:120-222`](../../backend_api_python/app/services/strategy.py#L120-L222)).
3. **合理推断。** Add focused tests for missing/invalid JWT (401), denied role/permission (403), and a second user unable to read or mutate the first user’s object. Do not claim tenant protection until that path carries and predicates on the authenticated owner.
4. **代码确认。** For an Agent Gateway capability, use `agent_required` with the minimum scope and use `g.agent_user_id`/`current_user_id()` rather than a human JWT or caller-provided owner id ([`app/utils/agent_auth.py:364-443`](../../backend_api_python/app/utils/agent_auth.py#L364-L443), [`app/routes/agent_v1/jobs.py:21-38`](../../backend_api_python/app/routes/agent_v1/jobs.py#L21-L38)).
5. **合理推断。** Add explicit session-invalidation behavior when changing credentials, roles, status, or account ownership. Current password-update code alone is not evidence of revocation.

## Tests and evidence

| Evidence | What it establishes | 证据状态 |
| --- | --- | --- |
| [`backend_api_python/tests/test_auth_legacy_fallback.py:1-35`](../../backend_api_python/tests/test_auth_legacy_fallback.py#L1-L35) | Database authentication failure does not fall back to legacy credentials unless single-user mode is enabled. | 代码确认 |
| [`backend_api_python/tests/test_executor_strategy_routes_e2e.py:4-19`](../../backend_api_python/tests/test_executor_strategy_routes_e2e.py#L4-L19), [`:64-123`](../../backend_api_python/tests/test_executor_strategy_routes_e2e.py#L64-L123) | The representative authenticated strategy flow carries user 7 into create/start behavior. The fake service has ownership-mismatch logic, but this test does not exercise a second user or prove cross-user denial. | 代码确认 |
| [`backend_api_python/tests/test_high_risk_api_contracts.py:12-49`](../../backend_api_python/tests/test_high_risk_api_contracts.py#L12-L49) | Auth mutation endpoints have typed contracts; invalid login input gets the shared envelope. | 代码确认 |
| [`backend_api_python/tests/test_agent_v1_saas_guard.py:218-247`](../../backend_api_python/tests/test_agent_v1_saas_guard.py#L218-L247), [`:249-280`](../../backend_api_python/tests/test_agent_v1_saas_guard.py#L249-L280) | A human-authenticated user can issue/list an Agent token. The revoke test uses id 999 and a stubbed delete result with no matching row, so it proves that no-match 404 contract only. | 代码确认 |

**待确认。** No inspected test directly exercises human-JWT token-version invalidation, password-reset revocation, concurrent logins, direct cross-user Agent-token revocation, or an exhaustive cross-user denial matrix. Those are the highest-value additions before relying on tenant isolation beyond the explicitly cited routes and services.
