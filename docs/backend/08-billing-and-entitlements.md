# Billing and Entitlements

## Purpose and boundaries

**代码确认。** Billing owns environment-backed feature prices, the user credit balance and ledger, membership state, membership purchase fulfillment, and USDT order reconciliation. It does not own AI generation, strategy execution, broker orders, or chain custody; billable callers ask `BillingService` for a decision before invoking those capabilities ([`app/services/billing_service.py:1-16`](../../backend_api_python/app/services/billing_service.py#L1-L16), [`app/services/billing_service.py:407-462`](../../backend_api_python/app/services/billing_service.py#L407-L462)).

**现有文档确认。** Human billing routes inherit the identity model described in [Users, Authentication, and Tenancy](07-users-auth-and-tenancy.md): `login_required` establishes `g.user_id`, while isolation is explicit `user_id` filtering rather than a global `tenant_id` middleware guarantee ([`app/routes/billing.py:23-32`](../../backend_api_python/app/routes/billing.py#L23-L32), [`07-users-auth-and-tenancy.md`](07-users-auth-and-tenancy.md)).

**代码确认。** The current public billing API is limited to plan/snapshot retrieval, enabled-chain discovery, USDT order creation, and owner-scoped order retrieval. No billing webhook or callback route is present; settlement is polling-based ([`app/routes/billing.py:23-104`](../../backend_api_python/app/routes/billing.py#L23-L104), [`app/services/usdt_payment/service.py:364-418`](../../backend_api_python/app/services/usdt_payment/service.py#L364-L418)).

## Billing configuration

**代码确认。** `load_billing_config()` reads a global enable switch and integer credit costs for AI analysis, code generation, indicator-to-strategy generation, tuning, Copilot chat, image analysis, and opportunity radar. Missing or invalid integer values fall back to code defaults; a cost at or below zero is treated as free, and disabled billing bypasses credit deduction ([`app/services/billing_config.py:5-47`](../../backend_api_python/app/services/billing_config.py#L5-L47), [`app/services/billing_service.py:45-54`](../../backend_api_python/app/services/billing_service.py#L45-L54), [`app/services/billing_service.py:419-425`](../../backend_api_python/app/services/billing_service.py#L419-L425)).

**代码确认。** `BillingService` caches this configuration for 60 seconds and exposes an explicit cache clear. Changes are therefore not necessarily visible to a running process immediately ([`app/services/billing_service.py:23-48`](../../backend_api_python/app/services/billing_service.py#L23-L48)).

**代码确认。** Membership plans are separately environment-backed: monthly and yearly plans have USD display prices, one-time credits, and fixed 30/365-day durations; lifetime has a USD display price and a recurring 30-day credit amount ([`app/services/billing_config.py:50-84`](../../backend_api_python/app/services/billing_config.py#L50-L84)).

**代码确认。** USDT payment enablement, confirmation delay, and order expiry are separate payment settings. An order can be created only when global billing and USDT payment are both enabled; the background worker also requires both switches before scanning ([`app/routes/billing.py:73-85`](../../backend_api_python/app/routes/billing.py#L73-L85), [`app/services/usdt_payment/service.py:56-67`](../../backend_api_python/app/services/usdt_payment/service.py#L56-L67), [`app/services/usdt_payment/service.py:638-672`](../../backend_api_python/app/services/usdt_payment/service.py#L638-L672)).

**待确认。** The configuration is process-global, not tenant-specific, and the inspected code does not provide versioned price snapshots beyond the amount stored on each order. Operational ownership, rollout procedure, and acceptable propagation delay for price changes require a product/operations decision.

## Credits and membership

**代码确认。** `qd_users.credits` is the materialized balance. `qd_credits_log` records `user_id`, action, signed amount, balance after the change, optional feature/reference/remark/operator metadata, and creation time. Membership fields live on `qd_users`; legacy membership orders and USDT orders are separate tables ([`migrations/init.sql:9-31`](../../backend_api_python/migrations/init.sql#L9-L31), [`migrations/init.sql:43-74`](../../backend_api_python/migrations/init.sql#L43-L74), [`migrations/init.sql:89-107`](../../backend_api_python/migrations/init.sql#L89-L107)).

**代码确认。** Monthly/yearly activation extends from the later of now or the current non-expired VIP date and grants one-time credits. Lifetime activation records a long-dated expiry plus a lifetime flag, grants the first monthly allocation immediately, and later grants elapsed 30-day periods when VIP status is read, capped at six catch-up periods per call ([`app/services/billing_service.py:150-194`](../../backend_api_python/app/services/billing_service.py#L150-L194), [`app/services/billing_service.py:227-281`](../../backend_api_python/app/services/billing_service.py#L227-L281), [`app/services/billing_service.py:343-405`](../../backend_api_python/app/services/billing_service.py#L343-L405)).

**代码确认。** A lifetime member buying monthly/yearly retains lifetime status and receives the plan credits as a top-up. USDT fulfillment suppresses the legacy `qd_membership_orders` row so the corresponding `qd_usdt_orders` row remains the paid-order record ([`app/services/billing_service.py:171-225`](../../backend_api_python/app/services/billing_service.py#L171-L225), [`app/services/usdt_payment/service.py:531-537`](../../backend_api_python/app/services/usdt_payment/service.py#L531-L537)).

**代码确认。** Credit consumption writes the balance update and a `consume` ledger row in one database transaction. Credit additions lock the user row and, when a `reference_id` is supplied, reuse an existing `(user_id, action, reference_id)` ledger result rather than adding again ([`app/services/billing_service.py:432-458`](../../backend_api_python/app/services/billing_service.py#L432-L458), [`app/services/billing_service.py:464-526`](../../backend_api_python/app/services/billing_service.py#L464-L526)).

**待确认。** `check_and_consume()` reads the balance before opening its update transaction and does not lock the row or deduplicate `reference_id`; concurrent consumers can race, and retries can charge twice. The credits table has indexes but no uniqueness constraint on the logical idempotency tuple ([`app/services/billing_service.py:428-455`](../../backend_api_python/app/services/billing_service.py#L428-L455), [`migrations/init.sql:43-58`](../../backend_api_python/migrations/init.sql#L43-L58)).

## Entitlement checks

**代码确认。** The implemented usage entitlement is credit-based: disabled billing returns `billing_disabled`, non-positive feature cost returns `free_feature`, insufficient balance rejects, and a successful positive-cost check consumes credits before returning `consumed` ([`app/services/billing_service.py:407-462`](../../backend_api_python/app/services/billing_service.py#L407-L462)).

**代码确认。** Membership is a separate status/snapshot mechanism. `get_user_vip_status()` tests `vip_expires_at` against UTC, while the billing snapshot returns credits, VIP/lifetime flags, expiry, billing enablement, and feature costs ([`app/services/billing_service.py:75-107`](../../backend_api_python/app/services/billing_service.py#L75-L107), [`app/services/billing_service.py:671-713`](../../backend_api_python/app/services/billing_service.py#L671-L713)).

**待确认。** The inspected `check_and_consume()` path does not grant free access merely because `is_vip` is true, and no generic capability registry maps membership plan to allowed features. Any product rule such as “VIP includes feature X” must be implemented and tested explicitly rather than inferred from membership state.

**代码确认。** Callers are not uniform. Strategy generation rejects a failed debit with HTTP 402 before calling the LLM; indicator generation emits an SSE error; AI decision converts failure to a domain error; fast analysis describes billing as best-effort and catches billing exceptions ([`app/routes/strategy.py:196-225`](../../backend_api_python/app/routes/strategy.py#L196-L225), [`app/routes/indicator.py:1135-1151`](../../backend_api_python/app/routes/indicator.py#L1135-L1151), [`app/services/ai_decision.py:350-364`](../../backend_api_python/app/services/ai_decision.py#L350-L364), [`app/routes/fast_analysis.py:71-110`](../../backend_api_python/app/routes/fast_analysis.py#L71-L110)).

## Billable operation flow

**代码确认 — verified flow.** The strategy-generation route is a complete representative flow:

1. `login_required` establishes the authenticated user; the route ignores any caller-selected billing owner and uses `int(g.user_id)`.
2. It validates the prompt and verifies that the LLM is configured before charging.
3. It calls `check_and_consume(user_id, "ai_code_gen", reference_id)`.
4. Disabled/free billing continues without a debit; insufficient credits or a billing error stops with HTTP 402.
5. A successful debit updates `qd_users.credits` and appends the `consume` ledger row in the same transaction, after which the route invokes the LLM ([`app/routes/strategy.py:196-225`](../../backend_api_python/app/routes/strategy.py#L196-L225), [`app/services/billing_service.py:419-458`](../../backend_api_python/app/services/billing_service.py#L419-L458)).

**代码确认。** Fast analysis demonstrates compensating recovery: it pre-charges, tracks the charge, and its asynchronous task helper can add an idempotency-probed `refund` ledger entry when analysis fails after charging ([`app/routes/fast_analysis.py:71-108`](../../backend_api_python/app/routes/fast_analysis.py#L71-L108), [`app/services/fast_analysis_tasks.py:67-87`](../../backend_api_python/app/services/fast_analysis_tasks.py#L67-L87)).

**待确认。** Refund behavior is capability-specific rather than a BillingService transaction spanning execution. Every billable caller must define whether downstream failure is non-refundable, synchronously refundable, or reconciled asynchronously; otherwise identical failures can have different customer outcomes.

## Payment order lifecycle

**代码确认。** The persisted states are documented as `pending`, `paid`, `confirmed`, `expired`, `cancelled`, and `failed`, but the inspected active implementation transitions only `pending → paid → confirmed` and `pending → expired`; a late matching transfer can revive `expired → paid` ([`migrations/init.sql:89-107`](../../backend_api_python/migrations/init.sql#L89-L107), [`app/services/usdt_payment/service.py:420-510`](../../backend_api_python/app/services/usdt_payment/service.py#L420-L510)).

**代码确认。** Order creation validates the payment switch, plan, enabled chain, and positive plan price. It creates a user-owned order using a fixed receiving address for the selected chain and a unique low-decimal amount suffix, then stores a payment URI and expiry ([`app/services/usdt_payment/service.py:125-169`](../../backend_api_python/app/services/usdt_payment/service.py#L125-L169), [`app/services/usdt_payment/service.py:175-235`](../../backend_api_python/app/services/usdt_payment/service.py#L175-L235)).

**代码确认。** The database partial unique index prevents two active orders on one chain from claiming the same final amount. Creation retries suffix collisions up to ten times; a stale legacy address index produces a dedicated failure instead of futile retries ([`migrations/init.sql:109-122`](../../backend_api_python/migrations/init.sql#L109-L122), [`app/services/usdt_payment/service.py:171-268`](../../backend_api_python/app/services/usdt_payment/service.py#L171-L268)).

**代码确认。** A user reads an order only through `WHERE id = ? AND user_id = ?`. The default read refreshes that order from the chain before re-reading it, so the request path and background worker share the same reconciliation function ([`app/routes/billing.py:91-104`](../../backend_api_python/app/routes/billing.py#L91-L104), [`app/services/usdt_payment/service.py:310-360`](../../backend_api_python/app/services/usdt_payment/service.py#L310-L360)).

## Chain watchers and confirmation

**代码确认。** A daemon worker loads at most 100 `pending`/`paid` orders in creation order, releases the database connection before network work, and refreshes each order independently. The same refresh can be triggered by owner-scoped order retrieval ([`app/services/usdt_payment/service.py:364-418`](../../backend_api_python/app/services/usdt_payment/service.py#L364-L418), [`app/services/usdt_payment/service.py:420-458`](../../backend_api_python/app/services/usdt_payment/service.py#L420-L458)).

**代码确认。** Chain-specific watchers match the configured destination, exact final amount, and a transfer not older than order creation. TRON requests confirmed transfers; EVM can use RPC/explorer paths; Solana resolves the token account and compares token balance deltas ([`app/services/usdt_payment/watchers/tron.py:44-132`](../../backend_api_python/app/services/usdt_payment/watchers/tron.py#L44-L132), [`app/services/usdt_payment/watchers/evm.py:505-542`](../../backend_api_python/app/services/usdt_payment/watchers/evm.py#L505-L542), [`app/services/usdt_payment/watchers/solana.py:171-277`](../../backend_api_python/app/services/usdt_payment/watchers/solana.py#L171-L277)).

**代码确认。** A match stores transaction hash and `paid_at`. Confirmation waits until the configured delay has elapsed from the chain timestamp when available, otherwise a later scan uses `paid_at`; confirmation then records `confirmed_at` and calls membership fulfillment ([`app/services/usdt_payment/service.py:440-490`](../../backend_api_python/app/services/usdt_payment/service.py#L440-L490), [`app/services/usdt_payment/service.py:510-540`](../../backend_api_python/app/services/usdt_payment/service.py#L510-L540)).

**合理推断。** This is confirmation-delay logic, not a chain-finality abstraction: watcher behavior and timestamps differ by chain, and the service does not persist confirmation depth. Required finality and reorg handling should be specified per supported chain before treating a delay as irreversible settlement.

## Idempotency and duplicate prevention

**代码确认。** Reopening checkout reuses an unexpired `pending` order scoped to `(user_id, plan, chain)`. A different user or chain gets a different order, and an expired pending order no longer blocks creation ([`app/services/usdt_payment/service.py:157-167`](../../backend_api_python/app/services/usdt_payment/service.py#L157-L167), [`app/services/usdt_payment/service.py:270-308`](../../backend_api_python/app/services/usdt_payment/service.py#L270-L308), [`backend_api_python/tests/test_usdt_payment_idempotency.py:195-289`](../../backend_api_python/tests/test_usdt_payment_idempotency.py#L195-L289)).

**代码确认。** `_confirm_and_activate()` returns immediately when the order is already `confirmed`; membership credit grants receive `usdt_order:<order_id>` as their fulfillment reference ([`app/services/usdt_payment/service.py:510-537`](../../backend_api_python/app/services/usdt_payment/service.py#L510-L537)).

**待确认。** Confirmation and membership activation are separate transactions, and the order is committed as `confirmed` before activation. If activation fails, later refreshes skip the confirmed order, so the current guard can prevent recovery rather than guarantee fulfillment. There is no persisted fulfillment state or focused test for this crash window ([`app/services/usdt_payment/service.py:510-540`](../../backend_api_python/app/services/usdt_payment/service.py#L510-L540)).

**待确认。** Membership’s in-transaction credit helper catches and suppresses its own errors, and its fulfillment reference has no database uniqueness constraint. End-to-end exactly-once entitlement is therefore not established even though order reuse and confirmed-state guards reduce common duplicates ([`app/services/billing_service.py:323-341`](../../backend_api_python/app/services/billing_service.py#L323-L341), [`migrations/init.sql:43-58`](../../backend_api_python/migrations/init.sql#L43-L58)).

## Failure, expiry, and reconciliation

**代码确认。** No match by the expiry time changes `pending` to `expired`. Expired orders are not in the worker’s bulk candidate query, but a direct refresh of an expired row can still detect a late transfer and move it to `paid` ([`app/services/usdt_payment/service.py:364-390`](../../backend_api_python/app/services/usdt_payment/service.py#L364-L390), [`app/services/usdt_payment/service.py:432-508`](../../backend_api_python/app/services/usdt_payment/service.py#L432-L508)).

**代码确认。** Watcher/network failures are logged and isolated per order. Database reads happen in a short transaction before network calls, and state updates use guarded status predicates. The worker emits transition logs and periodic heartbeat logs for operator visibility ([`app/services/usdt_payment/service.py:364-418`](../../backend_api_python/app/services/usdt_payment/service.py#L364-L418), [`app/services/usdt_payment/service.py:460-508`](../../backend_api_python/app/services/usdt_payment/service.py#L460-L508), [`app/services/usdt_payment/service.py:638-672`](../../backend_api_python/app/services/usdt_payment/service.py#L638-L672)).

**代码确认。** Order and credit records carry `user_id`; the credits ledger carries action/reference/operator metadata, and payment reconciliation logs include order/user/chain/status context. These are useful audit trails, but they are separate records rather than one immutable end-to-end event stream ([`migrations/init.sql:43-53`](../../backend_api_python/migrations/init.sql#L43-L53), [`migrations/init.sql:89-106`](../../backend_api_python/migrations/init.sql#L89-L106), [`app/services/usdt_payment/service.py:460-465`](../../backend_api_python/app/services/usdt_payment/service.py#L460-L465)).

**待确认。** There is no inspected webhook retry queue, dead-letter state, automatic scan of confirmed-but-unfulfilled orders, or explicit reconciliation command for ledger/balance drift. Recovery currently depends on repeated polling, owner refresh, logs, and manual operator intervention for gaps.

## Why billing is separated from execution

**代码确认。** Billing exposes a small decision/accounting API while feature routes and services retain execution-specific validation, error responses, and refund policy. Payment watchers perform external network I/O outside long database transactions, and membership fulfillment calls BillingService only after payment matching and delay ([`app/services/billing_service.py:407-526`](../../backend_api_python/app/services/billing_service.py#L407-L526), [`app/services/usdt_payment/service.py:364-422`](../../backend_api_python/app/services/usdt_payment/service.py#L364-L422), [`app/services/usdt_payment/service.py:510-540`](../../backend_api_python/app/services/usdt_payment/service.py#L510-L540)).

**合理推断。** This boundary keeps pricing and ledger rules out of AI/trading implementations, prevents slow chain providers from holding business transactions open, and lets execution fail or retry without pretending that an external operation is part of the same database transaction. The trade-off is the need for explicit idempotency and compensation at every boundary.

## Adding a billable capability

1. **代码确认。** Add one feature key, display name, and default cost to the billing configuration, then expose it in the billing snapshot if clients need to display it ([`app/services/billing_config.py:7-26`](../../backend_api_python/app/services/billing_config.py#L7-L26), [`app/services/billing_service.py:698-712`](../../backend_api_python/app/services/billing_service.py#L698-L712)).
2. **现有文档确认。** Derive the billing owner from authenticated human or agent context, never from a request-selected user id, and preserve the explicit ownership filtering rules in [Users, Authentication, and Tenancy](07-users-auth-and-tenancy.md).
3. **合理推断。** Validate inputs and external-service readiness before charging. Choose a stable operation id as `reference_id`; do not use a timestamp when retries must represent the same logical operation.
4. **待确认。** Decide and document the failure contract before implementation: fail closed or best-effort, charge timing, refund conditions, partial-batch behavior, and who reconciles an interrupted refund.
5. **合理推断。** Make balance check, debit, and ledger insert atomic with a row lock or conditional update, and enforce the logical idempotency key with a database uniqueness constraint before relying on retries.
6. **合理推断。** Test disabled/free billing, insufficient credits, success, concurrent debit, duplicate retry, downstream failure/refund, and cross-user isolation. For paid memberships, also test confirmation/activation crash recovery and duplicate watcher delivery.

## Tests and evidence

| Evidence | What it establishes | Evidence label |
| --- | --- | --- |
| [`backend_api_python/tests/test_usdt_payment_idempotency.py:195-289`](../../backend_api_python/tests/test_usdt_payment_idempotency.py#L195-L289) | Same-user/same-plan/same-chain pending order reuse; different-chain and different-user separation; expired order replacement. | 代码确认 |
| [`backend_api_python/tests/test_usdt_payment_chains.py:37-180`](../../backend_api_python/tests/test_usdt_payment_chains.py#L37-L180) | Amount suffix precision/retry behavior and payment URI construction across supported chain formats. | 代码确认 |
| [`backend_api_python/tests/test_usdt_payment_chains.py:199-240`](../../backend_api_python/tests/test_usdt_payment_chains.py#L199-L240) | Unconfigured, disabled, and unknown chains are hidden or rejected. | 代码确认 |
| [`backend_api_python/tests/test_usdt_payment_solana_watcher.py:80-253`](../../backend_api_python/tests/test_usdt_payment_solana_watcher.py#L80-L253) | Solana account resolution, exact-amount matching, unrelated/failed transaction rejection, and fallback/error behavior. | 代码确认 |
| [`backend_api_python/tests/test_usdt_payment_evm_watcher.py:284-509`](../../backend_api_python/tests/test_usdt_payment_evm_watcher.py#L284-L509) | EVM RPC/explorer selection and fallback behavior. | 代码确认 |
| [`backend_api_python/tests/test_high_risk_api_contracts.py:12-30`](../../backend_api_python/tests/test_high_risk_api_contracts.py#L12-L30) | USDT order creation is included in the typed high-risk API contract inventory. | 代码确认 |

**待确认。** No inspected focused test covers `BillingService.check_and_consume()`, membership date/credit semantics, credit refunds, simultaneous debits, duplicate consumption references, `paid → confirmed → activated`, or recovery after activation failure. Those gaps prevent claiming atomic or exactly-once billing beyond the narrower behaviors above.
