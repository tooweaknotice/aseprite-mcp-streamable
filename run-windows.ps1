# Run the aseprite-mcp server natively on Windows (streamable-http).
# Uses the locally installed Aseprite instead of a container.
# Pi already points at http://host.docker.internal:8000/mcp, so no Pi
# config change is needed. Stop the Docker server first (port 8000 clash):
#   docker compose down
#
# Usage:  .\run-windows.ps1
# Optional:  .\run-windows.ps1 -AsepritePath "C:\path\to\aseprite.exe"

param(
    [string]$AsepritePath = "C:\Program Files\Aseprite\aseprite.exe"
)

if (-not (Test-Path $AsepritePath)) {
    Write-Host "Aseprite not found at $AsepritePath" -ForegroundColor Red
    Write-Host "Pass -AsepritePath with the real location of aseprite.exe"
    exit 1
}

$env:ASEPRITE_PATH = $AsepritePath
$env:ASEPRITE_MCP_TRANSPORT = "streamable-http"
$env:ASEPRITE_MCP_HOST = "0.0.0.0"
$env:ASEPRITE_MCP_PORT = "8000"
# Same folder the live-view extension polls (%APPDATA%\aseprite-mcp),
# so live view works unchanged.
$env:ASEPRITE_LIVE_QUEUE = Join-Path $env:APPDATA "aseprite-mcp"
$env:ASEPRITE_SNAPSHOT_DIR = Join-Path $env:USERPROFILE ".aseprite-mcp\snapshots"

Write-Host "Starting aseprite-mcp on http://0.0.0.0:8000/mcp (ASEPRITE_PATH=$AsepritePath)"
uv run -m aseprite_mcp
