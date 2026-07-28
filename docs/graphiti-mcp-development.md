# Graphiti MCP development

The development stack runs Graphiti as a private Compose service at
`http://graphiti-mcp:8000/mcp/`. Its host diagnostic endpoint is bound only to
`http://127.0.0.1:8010/mcp/` by default. FalkorDB exposes its web UI only at
`http://127.0.0.1:3001`; its Redis port is not published to the host.

## Image pins and storage

The Graphiti MCP build is pinned to Graphiti commit `19e44a97a929ebf121294f97f26966f0379d8e30`. FalkorDB is set
in the local, ignored `.env` as:

```dotenv
FALKORDB_IMAGE=falkordb/falkordb@sha256:9042fdc4e53f5390ca5a3993aa71506523970efb40ffb9a98e6a4b1a9a4f8862
```

That digest is the manifest-list digest resolved from `falkordb/falkordb:latest`
on 2026-07-28. Its `/data` directory is stored in the named `graphiti_data`
volume.

## Configure and start

Graphiti requires Docker Compose >= 2.30.0 because its required env file uses `format: raw`. The health verification script checks this prerequisite before contacting Graphiti.

Set the usual OpenAI-compatible values (`OPENAI_API_KEY`, `OPENAI_BASE_URL`,
and `OPENAI_MODEL`) in the backend configuration, then generate the ignored
runtime file:

```powershell
python scripts/export_graphiti_env.py
docker compose -f docker-compose.yml config --quiet
docker compose -f docker-compose.yml up -d falkordb graphiti-mcp
python scripts/verify_graphiti_mcp.py
```

`graphiti.env` is required by Compose and is intentionally ignored. The export
command fails when any model setting is empty and never prints secret values. Compose loads this file with `format: raw`, so `$`, `${VAR}`, quotes, backslashes, and `#` remain literal. The exporter rejects CR, LF, and NUL values because they cannot be represented safely in a single raw dotenv assignment.
Graphiti telemetry is disabled by both the generated file and the Compose
environment override. Do not commit `.env` or `graphiti.env`.

## Runtime controls

The project-root `.env.example` provides the non-secret controls:

- `GRAPHITI_MCP_PORT` (default `8010`)
- `FALKORDB_UI_PORT` (default `3001`)
- `GRAPHITI_SEMAPHORE_LIMIT` (default `2`)
- `GRAPHITI_MEMORY_*` feature, timeout, result-limit, and HMAC controls

Backend containers should use `GRAPHITI_MCP_URL=http://graphiti-mcp:8000/mcp/`
