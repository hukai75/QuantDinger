# GitNexus Local Code Intelligence Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Install and enable a pinned, project-local GitNexus for QuantDinger with repository indexing, MCP access, strategy-code validation, and automatic post-commit incremental updates.

**Architecture:** Install GitNexus 1.6.9 under ignored `.local_tools/gitnexus`, persist its graph under ignored `.gitnexus`, and expose it through a project-local stdio MCP command. A tracked PowerShell wrapper owns indexing and locking; a tracked `post-commit` hook calls that wrapper after every successful commit.

**Tech Stack:** Node.js 22.23.1, npm 10.9.8, GitNexus 1.6.9, PowerShell 5.1+, Git hooks, MCP stdio.

## Global Constraints

- Use GitNexus only for local non-commercial development testing and technical evaluation.
- Pin GitNexus exactly to `1.6.9`; do not use `latest`.
- Install dependencies only under `.local_tools/gitnexus/`.
- Persist index data only under `.gitnexus/`; never commit index data or logs.
- Index the complete QuantDinger repository so cross-module strategy dependencies remain visible.
- Every analyze invocation must include `--skip-agents-md`.
- Do not generate or overwrite GitNexus agent skills.
- Do not expose an HTTP port or upload source code.
- Post-commit indexing must not invalidate or rewrite a completed commit.
- Do not delete existing GitNexus indexes or user data.

---

### Task 1: Project-local installation contract

**Files:**
- Modify: `.gitignore`
- Create: `scripts/install_gitnexus.ps1`
- Create: `backend_api_python/tests/test_gitnexus_local_contract.py`

**Interfaces:**
- Consumes: workspace Node path `../.tools/node-v22.23.1-win-x64`, repository root.
- Produces: `scripts/install_gitnexus.ps1`, `.local_tools/gitnexus/node_modules/gitnexus/`, ignored `.gitnexus/`.

- [ ] **Step 1: Write the failing ignore/install contract**

```python
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_gitnexus_runtime_data_is_ignored():
    ignored = (ROOT / ".gitignore").read_text(encoding="utf-8")
    assert "/.gitnexus/" in ignored


def test_gitnexus_installer_pins_version_and_local_prefix():
    script = (ROOT / "scripts" / "install_gitnexus.ps1").read_text(encoding="utf-8")
    assert "gitnexus@1.6.9" in script
    assert ".local_tools" in script
    assert "GITNEXUS_SKIP_OPTIONAL_GRAMMARS" in script
```

- [ ] **Step 2: Run the contract and confirm RED**

Run:

```powershell
docker compose run --rm --no-deps -v "${PWD}:/workspace" -w /workspace/backend_api_python backend sh -lc "pip install -q pytest && python -m pytest tests/test_gitnexus_local_contract.py -q -p no:cacheprovider"
```

Expected: FAIL because the ignore rule and installer do not exist.

- [ ] **Step 3: Add the ignored runtime paths**

Append exactly:

```gitignore
# GitNexus local code-intelligence runtime
/.gitnexus/
```

`.local_tools/` is already ignored and must not be duplicated.

- [ ] **Step 4: Implement the pinned installer**

`scripts/install_gitnexus.ps1` must:

```powershell
param(
    [string]$Version = "1.6.9"
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$workspaceRoot = Split-Path $repoRoot -Parent
$nodeRoot = Join-Path $workspaceRoot ".tools\node-v22.23.1-win-x64"
$npm = Join-Path $nodeRoot "npm.cmd"
$prefix = Join-Path $repoRoot ".local_tools\gitnexus"

if (-not (Test-Path $npm)) {
    throw "Workspace npm runtime not found: $npm"
}
New-Item -ItemType Directory -Force -Path $prefix | Out-Null
$env:GITNEXUS_SKIP_OPTIONAL_GRAMMARS = "1"
& $npm install --prefix $prefix --no-package-lock --save-exact "gitnexus@$Version"
if ($LASTEXITCODE -ne 0) {
    throw "GitNexus installation failed."
}
$cli = Join-Path $prefix "node_modules\gitnexus\dist\cli\index.js"
& (Join-Path $nodeRoot "node.exe") $cli --version
if ($LASTEXITCODE -ne 0) {
    throw "GitNexus CLI verification failed."
}
```

- [ ] **Step 5: Run the contract and install**

Run the pytest command from Step 2; expect PASS. Then run:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/install_gitnexus.ps1
```

Expected: CLI reports version `1.6.9`; no global npm package is added.

- [ ] **Step 6: Commit**

```powershell
git add .gitignore scripts/install_gitnexus.ps1 backend_api_python/tests/test_gitnexus_local_contract.py
git commit -m "build: add project-local GitNexus installer"
```

---

### Task 2: Safe incremental index wrapper

**Files:**
- Create: `scripts/gitnexus_reindex.ps1`
- Modify: `backend_api_python/tests/test_gitnexus_local_contract.py`

**Interfaces:**
- Consumes: local CLI from Task 1.
- Produces: `scripts/gitnexus_reindex.ps1 -Force`, `.gitnexus/logs/reindex.log`, process-safe lock.

- [ ] **Step 1: Add failing wrapper assertions**

```python
def test_reindex_wrapper_preserves_agent_rules_and_uses_lock():
    script = (ROOT / "scripts" / "gitnexus_reindex.ps1").read_text(encoding="utf-8")
    assert "--skip-agents-md" in script
    assert "FileShare]::None" in script
    assert ".gitnexus" in script
    assert "analyze" in script
```

- [ ] **Step 2: Run the test and confirm RED**

Run the Task 1 pytest command. Expected: FAIL because the wrapper is missing.

- [ ] **Step 3: Implement the wrapper**

The script must resolve the same Node/CLI paths as Task 1, create `.gitnexus/logs`, acquire `.gitnexus/reindex.lock` with:

```powershell
$lock = [System.IO.File]::Open(
    $lockPath,
    [System.IO.FileMode]::OpenOrCreate,
    [System.IO.FileAccess]::ReadWrite,
    [System.IO.FileShare]::None
)
```

When the lock is unavailable, retry for the bounded production wait (300 seconds); if it remains unavailable, exit nonzero so the post-commit hook can warn while keeping the commit successful. Invoke:

```powershell
& $node $cli analyze $repoRoot --skip-agents-md 2>&1 |
    Tee-Object -FilePath $logPath -Append
```

If `-Force` is supplied, append `--force`. Always release the lock in `finally`.

- [ ] **Step 4: Verify GREEN and run initial full index**

Run the contract tests; expect PASS. Then:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/gitnexus_reindex.ps1 -Force
```

Expected: `.gitnexus/` is created and QuantDinger is registered without modifying `AGENTS.md`.

- [ ] **Step 5: Commit**

```powershell
git add scripts/gitnexus_reindex.ps1 backend_api_python/tests/test_gitnexus_local_contract.py
git commit -m "feat: add safe GitNexus repository indexing"
```

---

### Task 3: Repository-level post-commit automation

**Files:**
- Create: `.githooks/post-commit`
- Create: `scripts/enable_gitnexus.ps1`
- Modify: `backend_api_python/tests/test_gitnexus_local_contract.py`

**Interfaces:**
- Consumes: `scripts/gitnexus_reindex.ps1`.
- Produces: tracked post-commit hook and idempotent hook activation.

- [ ] **Step 1: Add failing hook contract**

```python
def test_post_commit_hook_calls_reindex_without_rewriting_git_history():
    hook = (ROOT / ".githooks" / "post-commit").read_text(encoding="utf-8")
    assert "gitnexus_reindex.ps1" in hook
    assert "reset" not in hook
    assert "checkout" not in hook


def test_enable_script_sets_repo_local_hooks_path():
    script = (ROOT / "scripts" / "enable_gitnexus.ps1").read_text(encoding="utf-8")
    assert "core.hooksPath" in script
    assert ".githooks" in script
```

- [ ] **Step 2: Confirm RED**

Run the contract tests. Expected: FAIL because hook files are absent.

- [ ] **Step 3: Implement the hook**

`.githooks/post-commit`:

```sh
#!/bin/sh
repo_root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
powershell.exe -NoProfile -ExecutionPolicy Bypass \
  -File "$repo_root/scripts/gitnexus_reindex.ps1"
status=$?
if [ "$status" -ne 0 ]; then
  echo "warning: GitNexus post-commit reindex failed; run scripts/gitnexus_reindex.ps1 manually." >&2
fi
exit 0
```

- [ ] **Step 4: Implement idempotent activation**

`scripts/enable_gitnexus.ps1` must call the installer when the CLI is absent, run an initial forced index when `.gitnexus/` is absent, and execute:

```powershell
& $git -C $repoRoot config core.hooksPath .githooks
```

It must print the effective hooks path and never modify global Git config.

- [ ] **Step 5: Verify and activate**

Run contract tests; expect PASS. Then:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/enable_gitnexus.ps1
git config --get core.hooksPath
```

Expected: `.githooks`.

- [ ] **Step 6: Commit**

```powershell
git add .githooks/post-commit scripts/enable_gitnexus.ps1 backend_api_python/tests/test_gitnexus_local_contract.py
git commit -m "feat: reindex GitNexus after every commit"
```

Observe the hook output and confirm the index timestamp advances after this commit.

---

### Task 4: MCP configuration and operator documentation

**Files:**
- Create: `docs/agent/gitnexus-mcp.example.toml`
- Create: `docs/agent/GITNEXUS_SETUP_CN.md`
- Modify: `backend_api_python/tests/test_gitnexus_local_contract.py`
- Local-only create: `.codex/config.toml`

**Interfaces:**
- Consumes: local Node and GitNexus CLI paths.
- Produces: project-local `gitnexus` MCP registration and reusable documentation.

- [ ] **Step 1: Add failing documentation contract**

```python
def test_mcp_example_is_pinned_and_uses_stdio():
    example = (ROOT / "docs" / "agent" / "gitnexus-mcp.example.toml").read_text(encoding="utf-8")
    assert "[mcp_servers.gitnexus]" in example
    assert "dist/cli/index.js" in example
    assert '\"mcp\"' in example
    assert "latest" not in example
```

- [ ] **Step 2: Confirm RED**

Run the contract tests. Expected: FAIL because the MCP example is absent.

- [ ] **Step 3: Write the MCP example**

Use placeholders only in the reusable example:

```toml
[mcp_servers.gitnexus]
command = "D:\\path\\to\\workspace\\.tools\\node-v22.23.1-win-x64\\node.exe"
args = [
  "D:\\path\\to\\QuantDinger\\.local_tools\\gitnexus\\node_modules\\gitnexus\\dist\\cli\\index.js",
  "mcp",
]
```

The actual ignored `.codex/config.toml` must contain resolved absolute local paths and no secrets.

- [ ] **Step 4: Write Chinese operations documentation**

Document license limitation, install, enable, manual reindex, index storage, MCP restart requirement, strategy queries, stale-index recovery, and the rule that `AGENTS.md` must not be overwritten.

- [ ] **Step 5: Verify MCP initialization**

Start the CLI as stdio and use an MCP client probe to assert:

- initialization succeeds;
- tools and resources are non-empty;
- `gitnexus://repos` includes QuantDinger;
- repository context reports an existing non-stale index.

- [ ] **Step 6: Commit**

```powershell
git add docs/agent/gitnexus-mcp.example.toml docs/agent/GITNEXUS_SETUP_CN.md backend_api_python/tests/test_gitnexus_local_contract.py
git commit -m "docs: add GitNexus MCP setup"
```

---

### Task 5: Strategy structure and automatic-update acceptance

**Files:**
- Create: `scripts/verify_gitnexus.ps1`
- Generate locally (ignored): `reports/gitnexus-strategy-acceptance.json`
- Modify: `backend_api_python/tests/test_gitnexus_local_contract.py`
- Modify: `Codex/TODO.md` only if an unresolved operational limitation remains.

**Interfaces:**
- Consumes: indexed repository, MCP CLI, enabled post-commit hook.
- Produces: repeatable status verification and strategy-focused acceptance evidence.

- [ ] **Step 1: Add failing verification-script contract**

```python
def test_verifier_checks_version_index_hook_and_strategy_queries():
    script = (ROOT / "scripts" / "verify_gitnexus.ps1").read_text(encoding="utf-8")
    for required in ("1.6.9", "core.hooksPath", "strategy_v2", "backtest", ".gitnexus"):
        assert required in script
```

- [ ] **Step 2: Confirm RED**

Run the contract tests. Expected: FAIL because the verifier is absent.

- [ ] **Step 3: Implement the verifier**

The verifier must fail non-zero unless:

- CLI version equals `1.6.9`;
- `.gitnexus/` exists;
- `core.hooksPath` equals `.githooks`;
- MCP lists QuantDinger;
- queries find `strategy_v2`, strategy runtime, backtest execution, and live-trading adapter symbols;
- an impact query for `strategy_v2/runtime.py` returns related symbols or processes.

Write a sanitized JSON result to `reports/gitnexus-strategy-acceptance.json`; it is an ignored runtime artifact and must be regenerated after the final code commit. Include no source contents, secrets, or absolute user-home paths.

- [ ] **Step 4: Verify post-commit freshness**

Record the repository context/index timestamp, create an empty acceptance commit:

```powershell
git commit --allow-empty -m "test: verify GitNexus post-commit refresh"
```

Wait on the lock file/process condition, then run the verifier again. Expected: index timestamp or commit metadata advances to the new HEAD.

- [ ] **Step 5: Run complete verification**

```powershell
powershell -ExecutionPolicy Bypass -File scripts/verify_gitnexus.ps1
docker compose run --rm --no-deps -v "${PWD}:/workspace" -w /workspace/backend_api_python backend sh -lc "pip install -q pytest && python -m pytest tests/test_gitnexus_local_contract.py -q -p no:cacheprovider"
```

Expected: verifier exits `0`; all GitNexus contract tests pass.

- [ ] **Step 6: Commit**

```powershell
git add scripts/verify_gitnexus.ps1 backend_api_python/tests/test_gitnexus_local_contract.py Codex/TODO.md
git commit -m "test: verify GitNexus strategy intelligence"
```

If `Codex/TODO.md` is unchanged, omit it from `git add`.
