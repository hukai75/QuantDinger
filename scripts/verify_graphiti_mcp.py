"""Check the local Graphiti MCP service health endpoint without printing secrets."""

import os
from urllib.error import HTTPError, URLError
from urllib.request import urlopen


def main() -> None:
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

