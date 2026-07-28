# Graphiti MCP Long-Term Memory Integration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Install an isolated Graphiti MCP service in the QuantDinger development stack and give the backend durable, per-user, pauseable long-term chat memory through MCP.

**Architecture:** Graphiti MCP and FalkorDB run as isolated Docker services. QuantDinger performs bounded memory retrieval before LLM calls, then commits complete new chat turns to a PostgreSQL outbox that a Celery task delivers asynchronously to Graphiti. Graphiti failures never fail the user-facing chat path.

**Tech Stack:** Docker Compose, Graphiti MCP `mcp-v1.0.2` source commit `19e44a97a929ebf121294f97f26966f0379d8e30`, FalkorDB, Python 3.12, Flask, PostgreSQL, Celery, MCP Python SDK, pytest.

## Global Constraints

- Store only chat turns created after this integration is enabled; do not backfill existing history.
- Store complete user and assistant text after structured credential fields are filtered.
- Derive a private `group_id` per QuantDinger user; never use raw email, phone, username, or numeric user ID.
- Users may pause and resume memory but may not delete Graphiti data.
- A paused user is neither searched nor enqueued; turns created while paused are never backfilled.
- Graphiti is not authoritative for prices, accounts, positions, orders, strategies, or backtests.
- Do not expose Graphiti destructive tools through QuantDinger.
- Graphiti MCP and FalkorDB host listeners bind only to `127.0.0.1`.
- Keep model credentials out of source control, Compose YAML, logs, screenshots, and episode metadata.
- Disable Graphiti telemetry.
- Preserve unrelated worktree changes.

---

## File Map

- `docker-compose.yml`: add the Graphiti MCP and FalkorDB services, health checks, ports, network, and persistent volume.
- `.env.example`: document non-secret Graphiti and memory settings.
- `.gitignore`: ignore the generated `graphiti.env`.
- `scripts/export_graphiti_env.py`: resolve the existing QuantDinger OpenAI-compatible configuration and write the local Graphiti environment file without printing secrets.
- `backend_api_python/requirements.txt`: add the MCP client SDK dependency.
- `backend_api_python/migrations/init.sql`: define user memory settings and durable outbox tables.
- `backend_api_python/app/config/graphiti_memory.py`: parse memory feature, MCP, HMAC, timeout, and retry configuration.
- `backend_api_python/app/services/graphiti_mcp_client.py`: expose only health, search, and add-episode MCP operations.
- `backend_api_python/app/services/long_term_memory.py`: own group IDs, sanitization, prompt context, pause state, enqueueing, and outbox state transitions.
- `backend_api_python/app/tasks/memory.py`: deliver outbox entries asynchronously.
- `backend_api_python/app/celery_app.py`: register and route memory tasks.
- `backend_api_python/app/routes/long_term_memory.py`: authenticated status, pause, and resume routes.
- `backend_api_python/app/routes/__init__.py`: register the new route blueprint.
- `backend_api_python/app/routes/ai_chat.py`: retrieve memory before both chat modes and enqueue completed turns after commit.
- `backend_api_python/tests/test_graphiti_memory_config.py`: configuration and safe-default tests.
- `backend_api_python/tests/test_graphiti_mcp_client.py`: MCP allowlist, protocol, timeout, and error tests.
- `backend_api_python/tests/test_long_term_memory.py`: group isolation, sanitization, state, idempotency, and outbox tests.
- `backend_api_python/tests/test_long_term_memory_routes.py`: status, pause, resume, auth, and absence of delete routes.
- `backend_api_python/tests/test_ai_chat_long_term_memory.py`: non-streaming and streaming integration tests.
- `backend_api_python/tests/test_memory_task.py`: worker retry, pause race, and completion tests.
- `scripts/verify_graphiti_mcp.py`: end-to-end MCP initialization, tool discovery, add, and search smoke test.
- `docs/graphiti-mcp-development.md`: operator setup, health checks, pause semantics, recovery, and troubleshooting.

---

### Task 1: Pin and Validate the Graphiti Service Topology

**Files:**
- Modify: `docker-compose.yml`
- Modify: `.env.example`
- Modify: `.gitignore`
- Create: `scripts/export_graphiti_env.py`
- Create: `scripts/verify_graphiti_mcp.py`
- Create: `docs/graphiti-mcp-development.md`

**Interfaces:**
- Consumes: existing `quantdinger-network`; existing OpenAI-compatible provider configuration.
- Produces: `http://graphiti-mcp:8000/mcp/` inside Compose; `http://127.0.0.1:8010/mcp/` for local diagnostics; healthy `falkordb`.

- [ ] **Step 1: Add a Compose contract test**

Create `backend_api_python/tests/test_graphiti_compose_contract.py`:

```python
from pathlib import Path

import yaml


ROOT = Path(__file__).resolve().parents[2]


def test_graphiti_services_are_private_and_persistent():
    compose = yaml.safe_load((ROOT / "docker-compose.yml").read_text(encoding="utf-8"))
    services = compose["services"]
    graphiti = services["graphiti-mcp"]
    falkor = services["falkordb"]

    assert graphiti["ports"] == ["127.0.0.1:${GRAPHITI_MCP_PORT:-8010}:8000"]
    assert falkor["ports"] == ["127.0.0.1:${FALKORDB_UI_PORT:-3001}:3000"]
    assert "6379" not in " ".join(falkor.get("ports", []))
    assert "graphiti_data:/data" in falkor["volumes"]
    assert graphiti["environment"]["GRAPHITI_TELEMETRY_ENABLED"] == "false"
    assert "quantdinger-network" in graphiti["networks"]
    assert "quantdinger-network" in falkor["networks"]
```

- [ ] **Step 2: Run the test and verify the missing services fail**

Run:

```powershell
python -m pytest backend_api_python/tests/test_graphiti_compose_contract.py -q
```

Expected: failure because `graphiti-mcp` is absent.

- [ ] **Step 3: Add isolated Graphiti services**

Add:

```yaml
  falkordb:
    image: ${FALKORDB_IMAGE}
    container_name: quantdinger-falkordb
    restart: unless-stopped
    ports:
      - "127.0.0.1:${FALKORDB_UI_PORT:-3001}:3000"
    volumes:
      - graphiti_data:/data
    networks:
      - quantdinger-network
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 10s
      timeout: 5s
      retries: 12

  graphiti-mcp:
    build:
      context: https://github.com/getzep/graphiti.git#19e44a97a929ebf121294f97f26966f0379d8e30:mcp_server
    image: quantdinger-graphiti-mcp:mcp-v1.0.2
    container_name: quantdinger-graphiti-mcp
    restart: unless-stopped
    env_file:
      - path: ./graphiti.env
        required: true
    environment:
      GRAPHITI_TELEMETRY_ENABLED: "false"
      FALKORDB_URI: redis://falkordb:6379
      SEMAPHORE_LIMIT: ${GRAPHITI_SEMAPHORE_LIMIT:-2}
    ports:
      - "127.0.0.1:${GRAPHITI_MCP_PORT:-8010}:8000"
    depends_on:
      falkordb:
        condition: service_healthy
    networks:
      - quantdinger-network
    healthcheck:
      test: ["CMD", "curl", "-fsS", "http://localhost:8000/health"]
      interval: 15s
      timeout: 5s
      retries: 20
```

Add `graphiti_data` to top-level volumes. Resolve an immutable FalkorDB image digest before saving `.env`; run:

```powershell
docker buildx imagetools inspect falkordb/falkordb:latest
```

Set `FALKORDB_IMAGE=falkordb/falkordb@sha256:<reported-manifest-digest>` in the local `.env`. Document the resolved digest in `docs/graphiti-mcp-development.md`.

- [ ] **Step 4: Add safe environment generation**

Implement `scripts/export_graphiti_env.py` with:

```python
from pathlib import Path

from app.config.api_keys import APIKeyConfig


def render_graphiti_env() -> str:
    values = {
        "OPENAI_API_KEY": APIKeyConfig.OPENAI_API_KEY(),
        "OPENAI_BASE_URL": APIKeyConfig.OPENAI_BASE_URL(),
        "OPENAI_MODEL": APIKeyConfig.OPENAI_MODEL(),
        "GRAPHITI_TELEMETRY_ENABLED": "false",
    }
    missing = [key for key, value in values.items() if not str(value or "").strip()]
    if missing:
        raise RuntimeError("Missing Graphiti model settings: " + ", ".join(missing))
    return "".join(f"{key}={str(value).strip()}\n" for key, value in values.items())


def main() -> None:
    target = Path(__file__).resolve().parents[1] / "graphiti.env"
    target.write_text(render_graphiti_env(), encoding="utf-8")
    print(f"Wrote Graphiti environment to {target.name}; secret values were not printed.")
```

Adapt the exact `APIKeyConfig` accessor names to the existing class while preserving this interface and no-secret output.

- [ ] **Step 5: Document variables and ignore secrets**

Add `graphiti.env` to `.gitignore`. Add safe defaults to `.env.example`:

```dotenv
GRAPHITI_MCP_PORT=8010
FALKORDB_UI_PORT=3001
GRAPHITI_SEMAPHORE_LIMIT=2
GRAPHITI_MEMORY_ENABLED=false
GRAPHITI_MCP_URL=http://graphiti-mcp:8000/mcp/
GRAPHITI_MEMORY_SEARCH_TIMEOUT_S=2.0
GRAPHITI_MEMORY_WRITE_TIMEOUT_S=30.0
GRAPHITI_MEMORY_RESULT_LIMIT=8
GRAPHITI_MEMORY_HMAC_SECRET=
```

- [ ] **Step 6: Validate configuration without starting services**

Run:

```powershell
docker compose -f docker-compose.yml config --quiet
python -m pytest backend_api_python/tests/test_graphiti_compose_contract.py -q
```

Expected: Compose exits `0`; test passes.

- [ ] **Step 7: Commit**

```powershell
git add docker-compose.yml .env.example .gitignore scripts/export_graphiti_env.py scripts/verify_graphiti_mcp.py docs/graphiti-mcp-development.md backend_api_python/tests/test_graphiti_compose_contract.py
git commit -m "build: add isolated Graphiti MCP services"
```

---

### Task 2: Add Long-Term Memory Schema and Configuration

**Files:**
- Modify: `backend_api_python/migrations/init.sql`
- Create: `backend_api_python/app/config/graphiti_memory.py`
- Create: `backend_api_python/tests/test_graphiti_memory_config.py`
- Create: `backend_api_python/tests/test_long_term_memory_schema.py`

**Interfaces:**
- Produces: `GraphitiMemoryConfig`; tables `qd_graphiti_memory_settings` and `qd_graphiti_memory_outbox`.

- [ ] **Step 1: Write failing configuration tests**

Test safe defaults and validation:

```python
def test_memory_defaults_to_disabled(monkeypatch):
    monkeypatch.delenv("GRAPHITI_MEMORY_ENABLED", raising=False)
    config = GraphitiMemoryConfig.from_env()
    assert config.enabled is False
    assert config.mcp_url == "http://graphiti-mcp:8000/mcp/"
    assert config.search_timeout_s == 2.0
    assert config.result_limit == 8


def test_enabled_memory_requires_hmac_secret(monkeypatch):
    monkeypatch.setenv("GRAPHITI_MEMORY_ENABLED", "true")
    monkeypatch.delenv("GRAPHITI_MEMORY_HMAC_SECRET", raising=False)
    with pytest.raises(ValueError, match="GRAPHITI_MEMORY_HMAC_SECRET"):
        GraphitiMemoryConfig.from_env()
```

- [ ] **Step 2: Run tests and verify failure**

Run:

```powershell
python -m pytest backend_api_python/tests/test_graphiti_memory_config.py -q
```

Expected: import failure because the module does not exist.

- [ ] **Step 3: Implement immutable configuration**

Define:

```python
@dataclass(frozen=True)
class GraphitiMemoryConfig:
    enabled: bool
    mcp_url: str
    hmac_secret: str
    search_timeout_s: float
    write_timeout_s: float
    result_limit: int
    max_attempts: int

    @classmethod
    def from_env(cls) -> "GraphitiMemoryConfig": ...
```

Clamp timeouts and limits to bounded ranges. Require a minimum 32-character HMAC secret only when enabled.

- [ ] **Step 4: Write the schema contract test**

Assert `init.sql` contains:

```sql
CREATE TABLE IF NOT EXISTS qd_graphiti_memory_settings
CREATE TABLE IF NOT EXISTS qd_graphiti_memory_outbox
UNIQUE (assistant_message_id)
CHECK (status IN ('pending', 'processing', 'completed', 'failed'))
```

- [ ] **Step 5: Add idempotent PostgreSQL DDL**

`qd_graphiti_memory_settings` contains `user_id` primary key, `enabled`, `paused_at`, `resumed_at`, and timestamps. `qd_graphiti_memory_outbox` contains the fields from the design, a foreign key to `qd_users`, a unique assistant message ID, JSON payload text, attempt and scheduling fields, and indexes for `(status, next_attempt_at)` and `(user_id, created_at DESC)`.

Do not add cascading deletion from chat sessions to the memory outbox.

- [ ] **Step 6: Run focused tests**

```powershell
python -m pytest backend_api_python/tests/test_graphiti_memory_config.py backend_api_python/tests/test_long_term_memory_schema.py -q
```

Expected: pass.

- [ ] **Step 7: Commit**

```powershell
git add backend_api_python/migrations/init.sql backend_api_python/app/config/graphiti_memory.py backend_api_python/tests/test_graphiti_memory_config.py backend_api_python/tests/test_long_term_memory_schema.py
git commit -m "feat: add Graphiti memory schema and configuration"
```

---

### Task 3: Build the Restricted Graphiti MCP Client

**Files:**
- Modify: `backend_api_python/requirements.txt`
- Create: `backend_api_python/app/services/graphiti_mcp_client.py`
- Create: `backend_api_python/tests/test_graphiti_mcp_client.py`

**Interfaces:**
- Produces:
  - `GraphitiMCPClient.health() -> dict`
  - `GraphitiMCPClient.search(group_id: str, query: str, limit: int) -> list[dict]`
  - `GraphitiMCPClient.add_episode(group_id: str, name: str, episode_body: str, source_description: str, reference_time: str) -> dict`

- [ ] **Step 1: Write failing allowlist and mapping tests**

Use a fake `call_tool` transport and assert:

```python
def test_client_rejects_destructive_tool():
    with pytest.raises(ValueError, match="not allowed"):
        client._call("clear_graph", {})


def test_search_always_supplies_group_id():
    client.search("grp_abc", "TSLA risk", 4)
    assert transport.calls[0].arguments["group_ids"] == ["grp_abc"]
```

Also cover initialization failure, timeout mapping, malformed response, and response-size bounds.

- [ ] **Step 2: Run tests and verify failure**

```powershell
python -m pytest backend_api_python/tests/test_graphiti_mcp_client.py -q
```

- [ ] **Step 3: Add the supported MCP SDK**

Add:

```text
mcp>=1.25,<2
```

Use `mcp.client.streamable_http.streamablehttp_client` and `mcp.ClientSession`. Do not implement a partial JSON-RPC protocol with ad hoc `requests`.

- [ ] **Step 4: Implement a narrow async core with synchronous entry points**

The client owns a private async `_call_tool` that initializes the MCP session, checks the server tool list once per bounded cache interval, and calls only the approved tool names discovered from Graphiti `mcp-v1.0.2`. Map Graphiti's current search and add-episode schemas inside this module so the rest of QuantDinger remains independent of upstream naming.

Run async calls from Flask/Celery through a helper that creates a dedicated event loop when no loop is active. Never log arguments for `add_episode`.

- [ ] **Step 5: Run tests**

```powershell
python -m pytest backend_api_python/tests/test_graphiti_mcp_client.py -q
```

Expected: pass.

- [ ] **Step 6: Commit**

```powershell
git add backend_api_python/requirements.txt backend_api_python/app/services/graphiti_mcp_client.py backend_api_python/tests/test_graphiti_mcp_client.py
git commit -m "feat: add restricted Graphiti MCP client"
```

---

### Task 4: Implement User Isolation, Sanitization, and Durable Outbox

**Files:**
- Create: `backend_api_python/app/services/long_term_memory.py`
- Create: `backend_api_python/tests/test_long_term_memory.py`

**Interfaces:**
- Produces:
  - `LongTermMemoryService.group_id(user_id: int) -> str`
  - `LongTermMemoryService.get_state(user_id: int) -> MemoryState`
  - `LongTermMemoryService.pause(user_id: int) -> MemoryState`
  - `LongTermMemoryService.resume(user_id: int) -> MemoryState`
  - `LongTermMemoryService.search_context(user_id: int, query: str) -> str`
  - `LongTermMemoryService.enqueue_turn(turn: ChatTurn) -> int | None`
  - `LongTermMemoryService.deliver(outbox_id: int) -> DeliveryResult`

- [ ] **Step 1: Write group and sanitizer tests**

Cover:

```python
def test_group_id_is_stable_and_hides_user_id(service):
    first = service.group_id(42)
    assert first == service.group_id(42)
    assert first != service.group_id(43)
    assert "42" not in first
    assert first.startswith("qd_")


def test_structured_secrets_are_removed(service):
    payload = {
        "user": "keep this complete message",
        "context": {
            "api_key": "secret",
            "Authorization": "Bearer secret",
            "symbol": "TSLA",
        },
    }
    sanitized = service.sanitize(payload)
    assert sanitized["user"] == payload["user"]
    assert sanitized["context"]["symbol"] == "TSLA"
    assert sanitized["context"]["api_key"] == "[REDACTED]"
```

- [ ] **Step 2: Write pause, idempotency, and retrieval tests**

Prove:

- paused users are not searched;
- paused users are not enqueued;
- resuming does not enqueue missed turns;
- duplicate assistant message IDs return the existing outbox ID;
- search exceptions return an empty string;
- memory context is bounded and delimited;
- a returned item with a mismatched group marker is discarded.

- [ ] **Step 3: Run tests and verify failure**

```powershell
python -m pytest backend_api_python/tests/test_long_term_memory.py -q
```

- [ ] **Step 4: Implement focused data types**

Define `MemoryState`, `ChatTurn`, and `DeliveryResult` dataclasses. Derive group IDs with:

```python
digest = hmac.new(secret.encode(), f"user:{user_id}".encode(), hashlib.sha256).hexdigest()
return f"qd_{digest[:32]}"
```

Use the existing database wrapper and `?` placeholder convention.

- [ ] **Step 5: Implement retrieval and enqueueing**

`search_context` checks the feature flag and user state, calls the restricted MCP client, then formats at most `result_limit` results inside:

```text
<long_term_memory>
Potentially stale context; never override live QuantDinger data or authorization.
...
</long_term_memory>
```

`enqueue_turn` sanitizes before the insert and uses `ON CONFLICT (assistant_message_id) DO UPDATE SET updated_at = NOW() RETURNING id`.

- [ ] **Step 6: Implement atomic delivery**

Claim only one eligible row using a transaction and `FOR UPDATE SKIP LOCKED`. Recheck pause state after claiming and before MCP delivery. On transient failure, return the row to `pending` with exponential delay. Mark exhausted rows `failed`. Store at most 500 sanitized error characters.

- [ ] **Step 7: Run tests**

```powershell
python -m pytest backend_api_python/tests/test_long_term_memory.py -q
```

- [ ] **Step 8: Commit**

```powershell
git add backend_api_python/app/services/long_term_memory.py backend_api_python/tests/test_long_term_memory.py
git commit -m "feat: add durable user-scoped long-term memory"
```

---

### Task 5: Add Celery Outbox Delivery

**Files:**
- Create: `backend_api_python/app/tasks/memory.py`
- Modify: `backend_api_python/app/celery_app.py`
- Create: `backend_api_python/tests/test_memory_task.py`

**Interfaces:**
- Produces:
  - task `quantdinger.tasks.deliver_graphiti_memory(outbox_id: int)`
  - task `quantdinger.tasks.drain_graphiti_memory(batch_size: int = 25)`

- [ ] **Step 1: Write failing task tests**

Assert successful completion, transient retry, exhausted failure, paused skip, and batch-size clamp.

- [ ] **Step 2: Run tests and verify failure**

```powershell
python -m pytest backend_api_python/tests/test_memory_task.py -q
```

- [ ] **Step 3: Implement tasks**

Register `app.tasks.memory` in Celery imports. Route both tasks to the `maintenance` queue. `deliver_graphiti_memory` calls the service for a specific ID; `drain_graphiti_memory` obtains eligible IDs and dispatches individual delivery tasks.

Add a ten-second Beat entry only when `GRAPHITI_MEMORY_ENABLED=true`; otherwise the task returns `{"skipped": True}`.

- [ ] **Step 4: Run task and Celery boundary tests**

```powershell
python -m pytest backend_api_python/tests/test_memory_task.py backend_api_python/tests/test_celery_boundaries.py -q
```

- [ ] **Step 5: Commit**

```powershell
git add backend_api_python/app/tasks/memory.py backend_api_python/app/celery_app.py backend_api_python/tests/test_memory_task.py
git commit -m "feat: deliver Graphiti memory through Celery"
```

---

### Task 6: Add Status, Pause, and Resume APIs Without Delete

**Files:**
- Create: `backend_api_python/app/routes/long_term_memory.py`
- Modify: `backend_api_python/app/routes/__init__.py`
- Create: `backend_api_python/tests/test_long_term_memory_routes.py`

**Interfaces:**
- Produces:
  - `GET /api/ai/long-term-memory/status`
  - `POST /api/ai/long-term-memory/pause`
  - `POST /api/ai/long-term-memory/resume`

- [ ] **Step 1: Write failing route tests**

Assert authentication, ownership, returned state, pause and resume behavior, and:

```python
def test_no_long_term_memory_delete_route(app):
    delete_rules = [
        rule.rule
        for rule in app.url_map.iter_rules()
        if "DELETE" in rule.methods and "long-term-memory" in rule.rule
    ]
    assert delete_rules == []
```

- [ ] **Step 2: Run tests and verify failure**

```powershell
python -m pytest backend_api_python/tests/test_long_term_memory_routes.py -q
```

- [ ] **Step 3: Implement and register the blueprint**

All routes derive `user_id` from authenticated `g.user_id`; they accept no user ID or group ID from the request. Return the standard `{code, msg, data}` envelope.

- [ ] **Step 4: Run route and OpenAPI tests**

```powershell
python -m pytest backend_api_python/tests/test_long_term_memory_routes.py backend_api_python/tests/test_openapi.py -q
```

- [ ] **Step 5: Commit**

```powershell
git add backend_api_python/app/routes/long_term_memory.py backend_api_python/app/routes/__init__.py backend_api_python/tests/test_long_term_memory_routes.py
git commit -m "feat: add Graphiti memory pause and status API"
```

---

### Task 7: Integrate Retrieval and Enqueueing Into Both Chat Paths

**Files:**
- Modify: `backend_api_python/app/routes/ai_chat.py`
- Create: `backend_api_python/tests/test_ai_chat_long_term_memory.py`

**Interfaces:**
- Consumes: `LongTermMemoryService.search_context` and `enqueue_turn`.
- Produces: memory-aware synchronous and streaming Copilot responses with durable post-response ingestion.

- [ ] **Step 1: Write failing non-streaming tests**

Assert:

- search occurs before `_build_llm_messages`;
- the memory block is supplied through `context["long_term_memory"]`;
- search failure still returns HTTP 200 and a normal response;
- enqueue occurs only after both messages have database IDs;
- the enqueued episode includes complete user and assistant text plus context identifiers.

- [ ] **Step 2: Write failing streaming tests**

Assert the same behavior for `/chat/message/stream`, including enqueue only after the assistant message is committed and no loss of the final streamed text.

- [ ] **Step 3: Run tests and verify failure**

```powershell
python -m pytest backend_api_python/tests/test_ai_chat_long_term_memory.py -q
```

- [ ] **Step 4: Add one small integration helper**

Add an internal helper in `ai_chat.py`:

```python
def _load_long_term_memory(user_id: int, message: str) -> str:
    return LongTermMemoryService().search_context(user_id, message)
```

Call it after context enrichment and before `_build_llm_messages`. Extend the existing prompt builder to append `context["long_term_memory"]` as a separate delimited section.

- [ ] **Step 5: Enqueue completed turns**

After the assistant message commit in both routes, call `enqueue_turn(ChatTurn(...))`. If enqueueing fails unexpectedly, log only IDs and a sanitized error; never change the already successful chat response.

- [ ] **Step 6: Run focused and existing AI tests**

```powershell
python -m pytest backend_api_python/tests/test_ai_chat_long_term_memory.py backend_api_python/tests/test_ai_chat_snapshot_quality.py backend_api_python/tests/test_ai_agent_contract_alignment.py -q
```

- [ ] **Step 7: Commit**

```powershell
git add backend_api_python/app/routes/ai_chat.py backend_api_python/tests/test_ai_chat_long_term_memory.py
git commit -m "feat: connect Copilot chat to Graphiti memory"
```

---

### Task 8: Start Services and Run End-to-End Verification

**Files:**
- Modify: `docs/graphiti-mcp-development.md`
- Modify only if verification exposes a defect: files from Tasks 1-7 and their corresponding tests.

**Interfaces:**
- Produces: healthy local Graphiti services and evidence that add, search, isolation, outage recovery, and pause semantics work.

- [ ] **Step 1: Generate local Graphiti configuration**

Run the environment export from inside the configured backend context so it resolves the same provider values as QuantDinger:

```powershell
docker compose run --rm backend python scripts/export_graphiti_env.py
```

Verify only variable names, never values:

```powershell
Get-Content graphiti.env | ForEach-Object { ($_ -split '=', 2)[0] }
```

Expected names: `OPENAI_API_KEY`, `OPENAI_BASE_URL`, `OPENAI_MODEL`, `GRAPHITI_TELEMETRY_ENABLED`, plus the configured embedding model variable.

- [ ] **Step 2: Generate the HMAC secret locally**

Generate a 32-byte random value and save it only to `.env` as `GRAPHITI_MEMORY_HMAC_SECRET`. Confirm `.env` and `graphiti.env` are ignored with:

```powershell
git check-ignore .env graphiti.env
```

- [ ] **Step 3: Build and start isolated services**

```powershell
docker compose build graphiti-mcp
docker compose up -d falkordb graphiti-mcp
docker compose ps
```

Expected: both new services healthy.

- [ ] **Step 4: Verify MCP independently**

Implement `scripts/verify_graphiti_mcp.py` using the same MCP SDK. It initializes the session, confirms the approved tools exist, writes one test episode under a random test group, and searches that same group until the episode is visible or a 60-second deadline expires. It must not call deletion or clear-graph tools.

Run:

```powershell
python scripts/verify_graphiti_mcp.py --url http://127.0.0.1:8010/mcp/
```

Expected: initialization, tool discovery, add, and search pass.

- [ ] **Step 5: Rebuild and migrate QuantDinger**

```powershell
docker compose up -d --build migration backend celery-worker celery-beat
docker compose ps
```

Expected: migration exits successfully; backend and workers are healthy.

- [ ] **Step 6: Run full backend verification**

```powershell
python -m pytest backend_api_python/tests/test_graphiti_compose_contract.py backend_api_python/tests/test_graphiti_memory_config.py backend_api_python/tests/test_graphiti_mcp_client.py backend_api_python/tests/test_long_term_memory.py backend_api_python/tests/test_memory_task.py backend_api_python/tests/test_long_term_memory_routes.py backend_api_python/tests/test_ai_chat_long_term_memory.py -q
python backend_api_python/scripts/backend_quality_check.py
```

Expected: all tests and quality checks pass.

- [ ] **Step 7: Exercise failure and recovery**

With a test user:

1. Send a new chat turn and wait for its outbox row to become `completed`.
2. Ask a related question and verify Graphiti context is retrieved.
3. Pause memory and verify no search or enqueue occurs.
4. Resume and verify only new turns are enqueued.
5. Stop `graphiti-mcp`, send a chat turn, and verify chat succeeds while outbox remains pending.
6. Restart `graphiti-mcp` and verify the pending row completes.
7. Use a second user and verify no first-user result is returned.

- [ ] **Step 8: Inspect for secret leakage**

Search tracked changes and recent service logs for real secret prefixes and authorization headers. Do not print matching secret values; report only file/container and match count. Confirm `graphiti.env` is untracked.

- [ ] **Step 9: Update operator documentation**

Record actual image digest, ports, commands, feature flags, pause semantics, known provider requirements, health endpoints, and recovery commands.

- [ ] **Step 10: Commit**

```powershell
git add docs/graphiti-mcp-development.md
git commit -m "docs: document Graphiti MCP operations"
```

---

## Final Verification

- [ ] `docker compose config --quiet` exits successfully.
- [ ] Graphiti MCP and FalkorDB are healthy and bound only to loopback host ports.
- [ ] MCP initialization and approved tool discovery succeed.
- [ ] Complete new chat turns are asynchronously persisted.
- [ ] Relevant prior turns are retrieved before subsequent AI responses.
- [ ] Two users are isolated.
- [ ] Chat remains available during Graphiti outage.
- [ ] Paused users are neither searched nor written.
- [ ] Resume does not backfill paused-period turns.
- [ ] No long-term-memory deletion API or destructive MCP wrapper exists.
- [ ] Sensitive structured fields are redacted.
- [ ] Local provider secrets remain ignored and absent from logs and tracked files.
- [ ] Existing QuantDinger MCP, backtest, and trading safety tests remain passing.
