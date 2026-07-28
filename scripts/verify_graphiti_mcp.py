"""Validate Docker Compose support and local Graphiti MCP health without secrets."""

import os
import re
import subprocess
from urllib.error import HTTPError, URLError
from urllib.request import urlopen


MINIMUM_COMPOSE_VERSION = (2, 30, 0)


def require_compose_raw_env_file_support(version: str) -> None:
    match = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)(?:[-+][0-9A-Za-z.-]+)?", version.strip())
    if not match:
        raise RuntimeError(f"Could not parse Docker Compose version: {version!r}")

    parsed = tuple(int(part) for part in match.groups())
    if parsed < MINIMUM_COMPOSE_VERSION:
        raise RuntimeError(
            "Docker Compose >= 2.30.0 is required because Graphiti uses env_file.format: raw "
            f"(found {version.strip()})."
        )


def verify_compose_raw_env_file_support() -> None:
    result = subprocess.run(
        ["docker", "compose", "version", "--short"],
        capture_output=True,
        check=False,
        text=True,
    )
    if result.returncode:
        detail = result.stderr.strip() or "no error output"
        raise RuntimeError(f"Could not determine Docker Compose version: {detail}")
    require_compose_raw_env_file_support(result.stdout)


def main() -> None:
    verify_compose_raw_env_file_support()
    port = os.getenv("GRAPHITI_MCP_PORT", "8010")
    health_url = f"http://127.0.0.1:{port}/health"
    try:
        with urlopen(health_url, timeout=5) as response:
            if response.status != 200:
                raise RuntimeError(f"Graphiti MCP health check returned HTTP {response.status}")
    except (HTTPError, URLError) as error:
        raise RuntimeError(f"Graphiti MCP health check failed at {health_url}: {error}") from error

    print(f"Graphiti MCP is healthy at {health_url}.")


if __name__ == "__main__":
    main()