# Live View extension

Draws into the sprite open in the Aseprite GUI from JSON request files
written by the server's `live_view_ping` / `live_draw_rows` tools. The
batch tools remain the engine; this is for watching edits happen live.
Nothing is saved unless you save.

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
`live-view extension responding`. Then `live_draw_rows` draws into the
open sprite (matched by filename) and reports back within a few seconds.

## Protocol

- Request: `req-<id>.json` — `{"id", "op", ...}`; ops: `ping`, `draw_rows`.
- Result: `res-<id>.json` — `{"id", "ok", "message"}`; the extension
  deletes the request file after answering.
- The extension polls every 1 s via a `Timer`; Aseprite Lua has no
  sockets, so a file queue is the transport.
