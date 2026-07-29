from pathlib import Path

import pytest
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
    assert graphiti["build"] == {
        "context": "https://github.com/getzep/graphiti.git#19e44a97a929ebf121294f97f26966f0379d8e30:mcp_server",
        "dockerfile": "docker/Dockerfile.standalone",
        "args": {
            "GRAPHITI_CORE_VERSION": "0.28.2",
            "MCP_SERVER_VERSION": "1.0.2",
            "VCS_REF": "19e44a97a929ebf121294f97f26966f0379d8e30",
        },
    }
    assert graphiti["env_file"] == [{"path": "./graphiti.env", "required": True, "format": "raw"}]
    assert "quantdinger-network" in graphiti["networks"]
    assert "quantdinger-network" in falkor["networks"]


def test_graphiti_env_preserves_raw_dotenv_characters(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(ROOT))
    monkeypatch.syspath_prepend(str(ROOT / "backend_api_python"))
    from scripts import export_graphiti_env

    values = {
        "OPENAI_API_KEY": "key\\value#literal",
        "OPENAI_BASE_URL": 'https://example.invalid/v1?note="quoted"&token=${QD_TEST_INTERPOLATION}',
        "OPENAI_MODEL": "model\\name$literal",
    }
    monkeypatch.setenv("QD_TEST_INTERPOLATION", "must-not-be-expanded")
    for key, value in values.items():
        monkeypatch.setenv(key, value)
    monkeypatch.setattr(
        export_graphiti_env,
        "_openai_setting",
        lambda name: values[{"base_url": "OPENAI_BASE_URL", "model": "OPENAI_MODEL"}[name]],
    )

    target = tmp_path / "graphiti.env"
    target.write_text(export_graphiti_env.render_graphiti_env(), encoding="utf-8")

    assert target.read_text(encoding="utf-8") == "".join(
        f"{key}={value}\n" for key, value in {**values, "GRAPHITI_TELEMETRY_ENABLED": "false"}.items()
    )


@pytest.mark.parametrize("invalid", ["line\nbreak", "line\rbreak"])
def test_graphiti_env_rejects_unsafe_raw_values(invalid, monkeypatch):
    monkeypatch.syspath_prepend(str(ROOT))
    monkeypatch.syspath_prepend(str(ROOT / "backend_api_python"))
    from scripts import export_graphiti_env

    monkeypatch.setenv("OPENAI_API_KEY", invalid)
    monkeypatch.setattr(export_graphiti_env, "_openai_setting", lambda name: "valid")

    with pytest.raises(ValueError, match="unsafe control character"):
        export_graphiti_env.render_graphiti_env()


def test_graphiti_env_rejects_null_bytes():
    from scripts.export_graphiti_env import _validate_raw_value

    with pytest.raises(ValueError, match="unsafe control character"):
        _validate_raw_value("OPENAI_API_KEY", "null\x00byte")


@pytest.mark.parametrize("version", ["2.30.0", "2.30.1", "5.3.1"])
def test_graphiti_requires_compose_raw_env_file_version(version, monkeypatch):
    monkeypatch.syspath_prepend(str(ROOT))
    from scripts.verify_graphiti_mcp import require_compose_raw_env_file_support

    require_compose_raw_env_file_support(version)


def test_graphiti_rejects_compose_version_without_raw_env_file_support(monkeypatch):
    monkeypatch.syspath_prepend(str(ROOT))
    from scripts.verify_graphiti_mcp import require_compose_raw_env_file_support

    with pytest.raises(RuntimeError, match=r"Docker Compose >= 2\.30\.0"):
        require_compose_raw_env_file_support("2.29.9")