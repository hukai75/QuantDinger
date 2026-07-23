# Backend “Why This Architecture” Chinese Q&A Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a standalone Chinese Q&A that answers 35 cross-module “why is it written this way?” questions with a fixed six-column decision table, explicit evidence levels, risks, exceptions, and source links.

**Architecture:** Treat the existing Chinese backend domain documents as the evidence-backed source set, then synthesize—not duplicate—their cross-module conclusions into one stable-numbered Q&A. Track the existing Chinese document suite first so the Q&A and its index links remain valid in a clean checkout, author the Q&A chapter by chapter, update the Chinese index, and finish with structural, semantic, encoding, secret, and source-preservation checks.

**Tech Stack:** Markdown, repository-local documentation checkers (`scripts/check_docs.py`, `scripts/check_mojibake.py`), Git, PowerShell.

## Global Constraints

- Create `docs/backend/WHY_ARCHITECTURE_QA_CN.md`.
- Modify only `docs/backend/README_CN.md` for navigation.
- Track the 13 already-generated `docs/backend/*_CN.md` prerequisite documents before committing Q&A links.
- Do not modify or stage business code, configuration, English backend documents, `docs/architecture/PROCESS_ROLES_AND_TASKS.md`, `AGENTS.md`, or `docs/backend/.obsidian/`.
- Preserve code identifiers, routes, environment variables, table names, function names, file paths, and source links verbatim.
- Use exactly these evidence labels: `代码确认`, `现有文档确认`, `合理推断`, `待负责人确认`.
- Every question must contain the six columns `决策`, `当前做法`, `原因和约束`, `放弃的替代方案`, `证据等级`, `影响范围`.
- Do not present inferred historical motivation, rejected alternatives, personnel ownership, product policy, or operating objectives as confirmed fact.
- Do not include passwords, keys, tokens, cookies, private data, or secret-bearing payloads.
- Keep stable question IDs `Q01` through `Q35`.

---

### Task 1: Establish the tracked Chinese backend documentation baseline

**Files:**
- Add: `docs/backend/README_CN.md`
- Add: `docs/backend/00-system-overview_CN.md`
- Add: `docs/backend/01-human-web-api_CN.md`
- Add: `docs/backend/02-agent-gateway-and-mcp_CN.md`
- Add: `docs/backend/03-market-data_CN.md`
- Add: `docs/backend/04-backtesting_CN.md`
- Add: `docs/backend/05-strategy-runtime_CN.md`
- Add: `docs/backend/06-trading-adapters_CN.md`
- Add: `docs/backend/07-users-auth-and-tenancy_CN.md`
- Add: `docs/backend/08-billing-and-entitlements_CN.md`
- Add: `docs/backend/09-workers-storage-and-runtime_CN.md`
- Add: `docs/backend/10-security-observability_CN.md`
- Add: `docs/backend/decision-register_CN.md`

**Interfaces:**
- Consumes: Existing untracked Chinese translations in `docs/backend`.
- Produces: A clean-checkout Chinese documentation baseline that later Q&A links can target.

- [ ] **Step 1: Verify the exact prerequisite inventory**

Run:

```powershell
$expected = @(
  'README_CN.md',
  '00-system-overview_CN.md',
  '01-human-web-api_CN.md',
  '02-agent-gateway-and-mcp_CN.md',
  '03-market-data_CN.md',
  '04-backtesting_CN.md',
  '05-strategy-runtime_CN.md',
  '06-trading-adapters_CN.md',
  '07-users-auth-and-tenancy_CN.md',
  '08-billing-and-entitlements_CN.md',
  '09-workers-storage-and-runtime_CN.md',
  '10-security-observability_CN.md',
  'decision-register_CN.md'
)
$actual = Get-ChildItem docs/backend -Filter '*_CN.md' | ForEach-Object Name
Compare-Object $expected $actual
```

Expected: no output.

- [ ] **Step 2: Verify English source contents are unchanged**

Run:

```powershell
$changed = @()
Get-ChildItem docs/backend -Filter '*.md' |
  Where-Object Name -NotLike '*_CN.md' |
  ForEach-Object {
    $relative = 'docs/backend/' + $_.Name
    if ((git hash-object -- $relative).Trim() -ne (git rev-parse "HEAD:$relative").Trim()) {
      $changed += $_.Name
    }
  }
$changed
```

Expected: no output. A modified marker caused only by Windows line-ending metadata is acceptable only when hashes match.

- [ ] **Step 3: Validate the prerequisite documents**

Run:

```powershell
python scripts/check_docs.py
python scripts/check_mojibake.py
rg -n "ZXQ|QXZ|KEEP[0-9]|31415926" docs/backend -g "*_CN.md"
```

Expected: both Python checks pass; `rg` returns no matches.

- [ ] **Step 4: Stage only the 13 Chinese prerequisite files**

Run:

```powershell
git add -- docs/backend/README_CN.md docs/backend/00-system-overview_CN.md docs/backend/01-human-web-api_CN.md docs/backend/02-agent-gateway-and-mcp_CN.md docs/backend/03-market-data_CN.md docs/backend/04-backtesting_CN.md docs/backend/05-strategy-runtime_CN.md docs/backend/06-trading-adapters_CN.md docs/backend/07-users-auth-and-tenancy_CN.md docs/backend/08-billing-and-entitlements_CN.md docs/backend/09-workers-storage-and-runtime_CN.md docs/backend/10-security-observability_CN.md docs/backend/decision-register_CN.md
git diff --cached --name-only
```

Expected: exactly the 13 paths listed above; no English file, `.obsidian`, `AGENTS.md`, or architecture work-in-progress file.

- [ ] **Step 5: Commit the Chinese documentation baseline**

Run:

```powershell
git commit -m "docs: add Chinese backend architecture guides"
```

Expected: one commit containing only the 13 Chinese documents.

### Task 2: Create the Q&A frame and Human API / Agent / MCP chapter

**Files:**
- Create: `docs/backend/WHY_ARCHITECTURE_QA_CN.md`

**Interfaces:**
- Consumes: `README_CN.md`, `00-system-overview_CN.md`, `01-human-web-api_CN.md`, `02-agent-gateway-and-mcp_CN.md`, `07-users-auth-and-tenancy_CN.md`, `09-workers-storage-and-runtime_CN.md`, `10-security-observability_CN.md`, `decision-register_CN.md`.
- Produces: Document preamble, evidence policy, chapter navigation, and complete `Q01`–`Q05`.

- [ ] **Step 1: Add the document contract and stable table of contents**

Create:

```markdown
# QuantDinger 后端“为什么这样写”Q&A

> 本文解释当前实现的跨模块机制及其原因和约束。它不是历史会议记录，也不替代代码、测试、OpenAPI 或领域文档。

## 如何阅读证据等级

- **代码确认**：当前实现或重点测试可以直接验证。
- **现有文档确认**：仓库文档明确规定。
- **合理推断**：根据已验证行为推导的收益、风险或约束。
- **待负责人确认**：代码和文档不能确认的历史动机、产品政策或运维目标。

## 问题目录

- [一、Human API、Agent Gateway 与 MCP](#一human-apiagent-gateway-与-mcp)
- [二、市场数据与回测](#二市场数据与回测)
- [三、策略运行时与交易](#三策略运行时与交易)
- [四、用户、权限、租户与计费](#四用户权限租户与计费)
- [五、进程、Worker 与存储](#五进程worker-与存储)
- [六、安全、可观测性与未决事项](#六安全可观测性与未决事项)
```

- [ ] **Step 2: Write complete Q01–Q05**

Use these exact questions:

1. `Q01：为什么 Human API 与 Agent Gateway 共用 Service 层？`
2. `Q02：为什么 Human API 与 Agent Gateway 的身份认证必须分开？`
3. `Q03：为什么 MCP 只是 Agent Gateway 的适配层？`
4. `Q04：为什么 REST 是服务端权威入口？`
5. `Q05：为什么长任务使用 Job，而不是阻塞 HTTP 请求？`

For every question include `简短回答`, `当前实现机制`, `“为什么这样写”决策表`, `边界、风险与例外`, and `证据`.

Evidence routing:

- Q01: `01-human-web-api_CN.md`, `02-agent-gateway-and-mcp_CN.md`, `docs/architecture/MODULE_BOUNDARIES.md`.
- Q02: `02-agent-gateway-and-mcp_CN.md`, `07-users-auth-and-tenancy_CN.md`, `10-security-observability_CN.md`.
- Q03–Q04: `02-agent-gateway-and-mcp_CN.md`, `docs/agent/AI_INTEGRATION_DESIGN.md`.
- Q05: `02-agent-gateway-and-mcp_CN.md`, `09-workers-storage-and-runtime_CN.md`.

Each table must use:

```markdown
| 决策 | 当前做法 | 原因和约束 | 放弃的替代方案 | 证据等级 | 影响范围 |
| --- | --- | --- | --- | --- | --- |
```

- [ ] **Step 3: Run chapter-level structural checks**

Run:

```powershell
$path = 'docs/backend/WHY_ARCHITECTURE_QA_CN.md'
(Select-String -Path $path -Pattern '^## Q0[1-5]：').Count
(Select-String -Path $path -Pattern '^\| 决策 \| 当前做法 \| 原因和约束 \| 放弃的替代方案 \| 证据等级 \| 影响范围 \|').Count
python scripts/check_docs.py
```

Expected: `5`, `5`, then documentation check passes.

- [ ] **Step 4: Commit the first chapter**

Run:

```powershell
git add -- docs/backend/WHY_ARCHITECTURE_QA_CN.md
git commit -m "docs: explain API and agent architecture decisions"
```

Expected: commit contains only the Q&A file.

### Task 3: Add market data, backtesting, strategy runtime, and trading chapters

**Files:**
- Modify: `docs/backend/WHY_ARCHITECTURE_QA_CN.md`

**Interfaces:**
- Consumes: `03-market-data_CN.md`, `04-backtesting_CN.md`, `05-strategy-runtime_CN.md`, `06-trading-adapters_CN.md`, and relevant rows in `decision-register_CN.md`.
- Produces: Complete Q06–Q19.

- [ ] **Step 1: Write Q06–Q10 under `二、市场数据与回测`**

Use these exact questions:

- Q06: 为什么需要规范化市场、交易标的、交易场所和产品类型？
- Q07: 为什么提供方差异必须留在适配器层？
- Q08: 股票池和基本面为什么需要时点语义？
- Q09: 缓存、限流、熔断和回退分别解决什么问题？
- Q10: 为什么回测和实时策略运行必须隔离？

Evidence routing:

- Q06–Q07: `03-market-data_CN.md`, `app/services/market_context.py`, `app/data_sources/factory.py`.
- Q08: `03-market-data_CN.md`, `04-backtesting_CN.md`, `docs/trading/PUBLIC_UNIVERSE_AND_FUNDAMENTALS_CN.md`.
- Q09: `03-market-data_CN.md`, cache and provider guard sources linked from that document.
- Q10: `04-backtesting_CN.md`, `05-strategy-runtime_CN.md`, execution worker sources linked from those documents.

- [ ] **Step 2: Write Q11–Q19 under `三、策略运行时与交易`**

Use the nine approved questions covering API lifecycle commands, Trading Worker ownership, command/lease/fencing, credential references, encrypted storage, order intent, idempotency limits, reconciliation, and the separate Quick Trade/grid/direct-broker paths.

Evidence routing:

- Q11–Q13: `05-strategy-runtime_CN.md`, `app/workers/trading.py`, `app/services/strategy_command_repository.py`.
- Q14–Q15: `06-trading-adapters_CN.md`, `app/utils/credential_crypto.py`, `tests/test_strategy_secret_handling.py`.
- Q16–Q18: `05-strategy-runtime_CN.md`, `06-trading-adapters_CN.md`, `app/services/strategy_v2/live_execution.py`, `app/services/pending_order_worker.py`.
- Q19: `06-trading-adapters_CN.md`, direct IBKR/Alpaca route sources, grid engine/poller sources, and quick-trade sources linked there.

- [ ] **Step 3: Verify counts and high-risk wording**

Run:

```powershell
$path = 'docs/backend/WHY_ARCHITECTURE_QA_CN.md'
(Select-String -Path $path -Pattern '^## Q(0[6-9]|1[0-9])：').Count
rg -n "恰好一次|一次性保证|合理推断|待负责人确认|凭证明文|fencing" $path
python scripts/check_docs.py
```

Expected: `14`; risk terms appear in the relevant questions; documentation check passes.

- [ ] **Step 4: Commit the market and execution chapters**

Run:

```powershell
git add -- docs/backend/WHY_ARCHITECTURE_QA_CN.md
git commit -m "docs: explain market strategy and trading decisions"
```

### Task 4: Add identity, billing, process, storage, security, and unresolved chapters

**Files:**
- Modify: `docs/backend/WHY_ARCHITECTURE_QA_CN.md`

**Interfaces:**
- Consumes: `07-users-auth-and-tenancy_CN.md`, `08-billing-and-entitlements_CN.md`, `09-workers-storage-and-runtime_CN.md`, `10-security-observability_CN.md`, `decision-register_CN.md`.
- Produces: Complete Q20–Q35.

- [ ] **Step 1: Write Q20–Q25 under `四、用户、权限、租户与计费`**

Cover identity/role/permission layering, `user_id` isolation, absence of a confirmed organization tenant model, billing/execution separation, credit/membership/refund differences, and payment confirmation/fulfillment reconciliation.

Evidence routing:

- Q20–Q22: `07-users-auth-and-tenancy_CN.md`, `02-agent-gateway-and-mcp_CN.md`, auth decorators and owned-query sources linked there.
- Q23–Q25: `08-billing-and-entitlements_CN.md`, `app/services/billing_service.py`, USDT payment service and watcher sources linked there.

- [ ] **Step 2: Write Q26–Q31 under `五、进程、Worker 与存储`**

Cover the API/Trading/Scheduler/Celery/Beat/Migration matrix, long-loop ownership, PostgreSQL durable state, cache Redis versus Celery Redis, scheduler/trading failure boundaries, and health-as-detection.

Evidence routing:

- Q26–Q30: `09-workers-storage-and-runtime_CN.md`, `00-system-overview_CN.md`, `docker-compose.yml`, startup role sources.
- Q31: `10-security-observability_CN.md`, health route and worker heartbeat sources linked there.

- [ ] **Step 3: Write Q32–Q35 under `六、安全、可观测性与未决事项`**

Cover layered security controls, distinct audit/log/metric/business-state roles, database/external-side-effect transaction boundaries, and the distinction between reasonable inference and owner confirmation.

Evidence routing:

- Q32–Q34: `10-security-observability_CN.md`, `06-trading-adapters_CN.md`, `08-billing-and-entitlements_CN.md`.
- Q35: `decision-register_CN.md`, especially `合理推断` and `需要负责人确认的事项`.

- [ ] **Step 4: Verify the complete document shape**

Run:

```powershell
$path = 'docs/backend/WHY_ARCHITECTURE_QA_CN.md'
$questions = Select-String -Path $path -Pattern '^## Q(0[1-9]|[12][0-9]|3[0-5])：'
$tables = Select-String -Path $path -Pattern '^\| 决策 \| 当前做法 \| 原因和约束 \| 放弃的替代方案 \| 证据等级 \| 影响范围 \|'
$ids = $questions.Matches.Value
"questions=$($questions.Count)"
"tables=$($tables.Count)"
"unique=$(@($ids | Sort-Object -Unique).Count)"
```

Expected:

```text
questions=35
tables=35
unique=35
```

- [ ] **Step 5: Commit the remaining chapters**

Run:

```powershell
git add -- docs/backend/WHY_ARCHITECTURE_QA_CN.md
git commit -m "docs: complete backend architecture Q&A"
```

### Task 5: Add Chinese guide navigation

**Files:**
- Modify: `docs/backend/README_CN.md`

**Interfaces:**
- Consumes: Completed `WHY_ARCHITECTURE_QA_CN.md`.
- Produces: Discoverable top-level and question-index navigation.

- [ ] **Step 1: Add the top-level Q&A entry**

Immediately after the introductory reading recommendation, add:

```markdown
如果你希望从具体问题理解“为什么这样写”，请阅读[后端“为什么这样写”Q&A](WHY_ARCHITECTURE_QA_CN.md)。
```

- [ ] **Step 2: Add the question-index row**

Add this row under `## 按问题阅读`:

```markdown
| 为什么后端要采用这些跨模块边界？ | 阅读[后端“为什么这样写”Q&A](WHY_ARCHITECTURE_QA_CN.md)，再按每题的证据链接进入对应领域文档、代码和测试。 |
```

- [ ] **Step 3: Verify navigation**

Run:

```powershell
rg -n "WHY_ARCHITECTURE_QA_CN.md" docs/backend/README_CN.md
python scripts/check_docs.py
```

Expected: two Q&A links; documentation check passes.

- [ ] **Step 4: Commit navigation**

Run:

```powershell
git add -- docs/backend/README_CN.md
git commit -m "docs: link backend architecture Q&A"
```

### Task 6: Run the final structural, semantic, and safety audit

**Files:**
- Verify: `docs/backend/WHY_ARCHITECTURE_QA_CN.md`
- Verify: `docs/backend/README_CN.md`
- Verify: `docs/backend/*_CN.md`

**Interfaces:**
- Consumes: Complete Q&A and navigation.
- Produces: Evidence that the deliverable is structurally valid, semantically scoped, secret-free, and isolated from unrelated changes.

- [ ] **Step 1: Run repository documentation checks**

Run:

```powershell
python scripts/check_docs.py
python scripts/check_mojibake.py
git diff --check b6f3c39..HEAD
```

Expected: all commands pass.

- [ ] **Step 2: Check question and table invariants**

Run:

```powershell
$path = 'docs/backend/WHY_ARCHITECTURE_QA_CN.md'
$questions = Select-String -Path $path -Pattern '^## Q(0[1-9]|[12][0-9]|3[0-5])：'
$tables = Select-String -Path $path -Pattern '^\| 决策 \| 当前做法 \| 原因和约束 \| 放弃的替代方案 \| 证据等级 \| 影响范围 \|'
if ($questions.Count -ne 35) { throw "Expected 35 questions, got $($questions.Count)" }
if ($tables.Count -ne 35) { throw "Expected 35 tables, got $($tables.Count)" }
```

Expected: no output.

- [ ] **Step 3: Scan evidence labels, placeholders, and secrets**

Run:

```powershell
rg -n "TBD|TODO|待补|ZXQ|QXZ|KEEP[0-9]|31415926|password\\s*[:=]|api[_-]?key\\s*[:=]|token\\s*[:=]" docs/backend/WHY_ARCHITECTURE_QA_CN.md
rg -n "代码确认|现有文档确认|合理推断|待负责人确认" docs/backend/WHY_ARCHITECTURE_QA_CN.md
```

Expected: first command returns no matches; second confirms evidence labels are present.

- [ ] **Step 4: Manually audit high-risk claims**

Review Q02, Q08, Q13, Q15–Q19, Q21–Q25, Q29, and Q31–Q35. Confirm:

- no universal exactly-once claim;
- no complete organization-tenant claim;
- no claim that health checks perform recovery;
- no claim that audit writes are always fail-closed;
- no claim that Redis replaces PostgreSQL durable state;
- historical alternatives without evidence are labeled as unconfirmed options;
- owner-confirmation items remain explicitly unresolved.

Expected: every claim matches the cited domain document and evidence level.

- [ ] **Step 5: Verify unrelated files were not included**

Run:

```powershell
git status --short
git log --name-only --pretty=format: b6f3c39..HEAD
```

Expected: changes after the approved design contain only this implementation plan, the 13 Chinese prerequisite documents, `WHY_ARCHITECTURE_QA_CN.md`, and `README_CN.md`. Existing unrelated worktree changes remain unstaged.

- [ ] **Step 6: Record final verification**

If Step 4 required wording corrections, make only those corrections, rerun Steps 1–5, then commit:

```powershell
git add -- docs/backend/WHY_ARCHITECTURE_QA_CN.md docs/backend/README_CN.md
git commit -m "docs: verify backend architecture Q&A"
```

If no corrections were needed, do not create an empty commit.
