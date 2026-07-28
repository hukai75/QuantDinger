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
