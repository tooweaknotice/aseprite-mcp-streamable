import os
import sys

from . import mcp
from .tools import *

if __name__ == "__main__":
    transport = os.environ.get("ASEPRITE_MCP_TRANSPORT", "stdio").strip().lower()
    if transport == "stdio":
        mcp.run(transport="stdio")
    elif transport == "streamable-http":
        host = os.environ.get("ASEPRITE_MCP_HOST", "0.0.0.0")
        try:
            port = int(os.environ.get("ASEPRITE_MCP_PORT", "8000"))
        except ValueError:
            sys.exit("ASEPRITE_MCP_PORT must be an integer")
        if not 1 <= port <= 65535:
            sys.exit("ASEPRITE_MCP_PORT must be between 1 and 65535")
        if host not in ("127.0.0.1", "localhost", "::1"):
            # No auth on this server, and the localhost-only DNS-rebinding
            # allowlist set at import would reject non-loopback clients.
            mcp.settings.transport_security = None
        mcp.settings.host = host
        mcp.settings.port = port
        mcp.run(transport="streamable-http")
    else:
        sys.exit(
            f"ASEPRITE_MCP_TRANSPORT must be 'stdio' or 'streamable-http', got {transport!r}"
        )