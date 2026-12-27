"""Live-view bridge: refresh the open sprite from a file drawn by batch tools.

The batch tools edit files on disk. ``live_refresh`` copies one layer/frame
from such a file onto the sprite open in the Aseprite GUI on the host: it
writes a JSON request into ``$ASEPRITE_LIVE_QUEUE`` and the ``live-view``
extension on the host opens the file and composites it in. The extension
never draws -- all drawing happens server-side. The GUI must be open with
the extension installed; nothing here replaces the batch engine.
"""
import json
import os
import time
import uuid

from .. import mcp


def queue_dir() -> str:
    return os.environ.get("ASEPRITE_LIVE_QUEUE", "/work/.live")


def _request_result(op: str, payload: dict, timeout: float = 15.0) -> dict:
    """Send a request, return the extension's result dict (ok/message)."""
    q = queue_dir()
    try:
        os.makedirs(q, exist_ok=True)
    except OSError:
        return {"ok": False, "message": (
            f"Live-view queue not usable: {q}. Is /work bind-mounted, and is "
            "the live-view extension installed on the host?"
        )}
    rid = uuid.uuid4().hex[:12]
    req_path = os.path.join(q, f"req-{rid}.json")
    res_path = os.path.join(q, f"res-{rid}.json")
    try:
        tmp = req_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump({"id": rid, "op": op, **payload}, fh)
        os.replace(tmp, req_path)  # atomic: extension only sees complete requests
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if os.path.isfile(res_path):
                with open(res_path, encoding="utf-8") as fh:
                    return json.load(fh)
            time.sleep(0.25)
        return {"ok": False, "message": (
            f"Live-view timed out after {timeout:g}s waiting for the extension "
            "(is Aseprite open with live-view installed?)"
        )}
    finally:
        for path in (req_path, res_path):
            try:
                os.remove(path)
            except OSError:
                pass


def _request(op: str, payload: dict, timeout: float = 15.0) -> str:
    result = _request_result(op, payload, timeout)
    return result.get("message", "OK") if result.get("ok") else (
        f"Live-view error: {result.get('message', 'unknown error')}"
    )


@mcp.tool()
async def live_view_ping() -> str:
    """Check that the live-view extension in the open Aseprite GUI is responding.

    Use before live_refresh. Returns an error if the queue folder is
    missing or the extension does not answer within 15 seconds.
    """
    return _request("ping", {})


@mcp.tool()
async def live_sprite_info() -> str:
    """Report the sprite open in the Aseprite GUI: filename, size, frames, layers.

    Use to confirm which file a live_refresh will target before calling it.
    """
    return _request("sprite_info", {})


@mcp.tool()
async def live_refresh(
    filename: str,
    layer_name: str = "pixel",
    frame_index: int = 1,
) -> str:
    """Copy one layer/frame from a file onto the sprite open in the GUI.

    Draw with the batch tools first (draw_rows, draw_line, ...), then
    call this to see the result in the open Aseprite window. The open
    sprite must be saved as ``filename``; the requested layer/frame is
    cleared and replaced with the file's version. The
    ``filename`` must be readable by the GUI (an absolute host path).
    """
    if not os.path.exists(filename):
        return f"File {filename} not found"
    return _request(
        "refresh",
        {"filename": filename, "file": filename,
         "layer_name": layer_name, "frame_index": frame_index},
    )
