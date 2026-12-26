# Live View extension

Refreshes the sprite open in the Aseprite GUI from a file drawn by the
server's batch tools. The server writes a `refresh` request; the
extension opens the referenced `.aseprite` file and composites the
requested layer/frame onto the open sprite. The extension never draws —
all drawing happens server-side. Nothing is saved unless you save.

## Install (Windows)

1. Copy `live-view/` into `%APPDATA%\Roaming\Aseprite\extensions\live-view\`
   (or zip the folder, rename to `live-view.aseprite-extension`, and add it
   via Edit > Preferences > Extensions).
2. Restart Aseprite. On Windows the queue folder is auto-detected as
   `%APPDATA%\aseprite-mcp` (the server bind-mounts it as `/queue` — see
   `docker-compose.yml`); no dialog needed. Use
   **File > Live View: Set Queue Folder...** only to override it with a
   different shared folder (the server creates it on first use).

## Aseprite security prompts

On first start the extension asks once for file Read/Write access to the
queue folder (it warms up with a probe file at startup). Click **Allow**
and tick **don't show again** (full access if offered) — otherwise the
prompt repeats. No command-execution access is needed: polling uses
`app.fs.listFiles`, not `io.popen`.

## Test

With a sprite open, ask Pi to call `live_view_ping` — it should return
`live-view extension responding`. Then draw with a batch tool (e.g.
`draw_rows` on the same file) and call `live_refresh(filename)` — the
open sprite updates within a few seconds. The file must be readable by
the GUI (absolute host path when running natively).

## Protocol

- Request: `req-<id>.json` — `{"id", "op", ...}`; ops: `ping`, `refresh`
  (`file`, `filename`, `layer_name`, `frame_index`).
- Result: `res-<id>.json` — `{"id", "ok", "message"}`; the extension
  deletes the request file after answering.
- The extension polls every 1 s via a `Timer`; Aseprite Lua has no
  sockets, so a file queue is the transport.
