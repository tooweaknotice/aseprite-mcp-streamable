#!/usr/bin/env bash
set -euo pipefail

DEFAULT_ASE="${STEAM_INSTALL_DIR}/aseprite"

# Optional: install Aseprite via Steam if credentials provided and not
# already installed (e.g. on the persisted steam volume).
if [[ -n "${STEAM_USERNAME:-}" && -n "${STEAM_PASSWORD:-}" && ! -x "$DEFAULT_ASE" ]]; then
  echo "[entrypoint] Installing Aseprite via SteamCMD..." >&2
  /app/scripts/install-aseprite-steam.sh || echo "[entrypoint] Steam install attempted. Proceeding..." >&2
fi

# If ASEPRITE_PATH not set but default path exists, set it
if [[ -z "${ASEPRITE_PATH:-}" && -x "$DEFAULT_ASE" ]]; then
  export ASEPRITE_PATH="$DEFAULT_ASE"
fi

# Show what will be used
echo "ASEPRITE_PATH=${ASEPRITE_PATH:-aseprite}" >&2
if [[ -z "${ASEPRITE_PATH:-}" ]]; then
  echo "[entrypoint] WARNING: no Aseprite binary found; drawing tools will fail. Set STEAM_USERNAME/STEAM_PASSWORD in .env (Linux build, same account) or ASEPRITE_PATH to a Linux binary in the container." >&2
fi

# Run the MCP server via uv
exec uv run -m aseprite_mcp
