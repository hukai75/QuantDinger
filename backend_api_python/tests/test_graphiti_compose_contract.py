from pathlib import Path

import yaml
from dotenv import dotenv_values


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


def test_graphiti_env_escapes_dotenv_syntax_characters(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(ROOT))
    monkeypatch.syspath_prepend(str(ROOT / "backend_api_python"))
    from app.utils.config_loader import clear_config_cache
    from scripts.export_graphiti_env import render_graphiti_env

    values = {
        "OPENAI_API_KEY": 'key\\value\n# injected=value',
        "OPENAI_BASE_URL": 'https://example.invalid/v1?note="quoted"',
        "OPENAI_MODEL": 'model\\name\n"quoted"',
    }
    for key, value in values.items():
        monkeypatch.setenv(key, value)
    clear_config_cache()

    target = tmp_path / "graphiti.env"
    target.write_text(render_graphiti_env(), encoding="utf-8")

    assert dotenv_values(target) == {
        **values,
        "GRAPHITI_TELEMETRY_ENABLED": "false",
    }
