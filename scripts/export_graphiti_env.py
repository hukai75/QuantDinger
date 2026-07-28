"""Create the local Graphiti environment from the backend's OpenAI settings."""

import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
BACKEND_ROOT = ROOT / "backend_api_python"
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app.config.api_keys import APIKeys
from app.utils.config_loader import load_addon_config


def _openai_setting(name: str) -> str:
    return str(load_addon_config().get("openai", {}).get(name, "")).strip()


def _dotenv_quote(value: str) -> str:
    escaped = (
        value.replace("\\", "\\\\")
        .replace("\r", "\\r")
        .replace("\n", "\\n")
        .replace('"', '\\"')
    )
    return f'"{escaped}"'


def render_graphiti_env() -> str:
    values = {
        "OPENAI_API_KEY": APIKeys.OPENAI_API_KEY,
        "OPENAI_BASE_URL": _openai_setting("base_url"),
        "OPENAI_MODEL": _openai_setting("model"),
        "GRAPHITI_TELEMETRY_ENABLED": "false",
    }
    missing = [key for key, value in values.items() if not str(value or "").strip()]
    if missing:
        raise RuntimeError("Missing Graphiti model settings: " + ", ".join(missing))
    return "".join(f"{key}={_dotenv_quote(str(value).strip())}\n" for key, value in values.items())


def main() -> None:
    target = ROOT / "graphiti.env"
    target.write_text(render_graphiti_env(), encoding="utf-8")
    print(f"Wrote Graphiti environment to {target.name}; secret values were not printed.")


if __name__ == "__main__":
    main()

