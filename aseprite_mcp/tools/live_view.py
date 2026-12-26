"""Live-view bridge: draw into the Aseprite GUI on the host via a file queue.

The batch tools edit files on disk. These tools instead write a JSON
request into ``$ASEPRITE_LIVE_QUEUE`` (default ``/work/.live``, a
bind-mounted folder shared with the host) and wait for the ``live-view``
Aseprite extension on the host to draw on the open sprite and write a
result file back. The GUI must be open with the extension installed;
nothing here replaces the batch engine.
"""
import json
import os
import time
import uuid

from mcp.server.fastmcp import Image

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

    Use before live_draw_rows. Returns an error if the queue folder is
    missing or the extension does not answer within 15 seconds.
    """
    return _request("ping", {})


@mcp.tool()
async def live_preview_png(frame_index: int = 1):
    """Return an image of the frame open in the Aseprite GUI, as I see it.

    The extension composites the frame (visible layers, opacity, blend
    modes) and saves a PNG into the queue folder; this tool returns it
    as an image. Use to check live drawings without asking the user.
    """
    output = os.path.join(queue_dir(), f"live-preview-{uuid.uuid4().hex[:12]}.png")
    result = _request_result("preview_png", {"output": output, "frame_index": frame_index})
    if not result.get("ok"):
        return f"Live-view error: {result.get('message', 'unknown error')}"
    try:
        with open(output, "rb") as fh:
            data = fh.read()
    except OSError as e:
        return f"Live-view preview written by extension but unreadable: {e}"
    finally:
        try:
            os.remove(output)
        except OSError:
            pass
    return [f"Live preview of frame {frame_index} from the open sprite.",
            Image(data=data, format="png")]


@mcp.tool()
async def live_clear_region(
    filename: str,
    layer_name: str,
    frame_index: int,
    x: int,
    y: int,
    width: int,
    height: int,
) -> str:
    """Erase a rectangle on the open sprite (transparent pixels, live view).

    Use before redrawing over existing art at a different size/position.
    """
    return _request(
        "clear_region",
        {"filename": filename, "layer_name": layer_name, "frame_index": frame_index,
         "x": x, "y": y, "width": width, "height": height},
    )


@mcp.tool()
async def live_resize_canvas(width: int, height: int) -> str:
    """Resize the canvas of the open sprite (live view), anchored at 0,0.

    Pixels outside the new bounds are discarded. Draw afterwards with
    live_draw_rows at (0, 0).
    """
    return _request("resize_canvas", {"width": width, "height": height})


@mcp.tool()
async def live_delete_frame(frame_index: int) -> str:
    """Delete one frame from the open sprite (live view)."""
    return _request("delete_frame", {"frame_index": frame_index})


@mcp.tool()
async def live_sprite_info() -> str:
    """Report the sprite open in the Aseprite GUI: size, frames, layers.

    Use to confirm what the live-view extension is drawing into before
    calling live_draw_rows.
    """
    return _request("sprite_info", {})


@mcp.tool()
async def live_draw_rows(
    filename: str,
    layer_name: str,
    frame_index: int,
    x: int,
    y: int,
    rows: list,
    legend: dict,
    create_if_missing: bool = True,
) -> str:
    """Draw rows of characters into the sprite open in the Aseprite GUI (live view).

    Same rows/legend format as draw_rows, but the pixels are drawn by the
    live-view extension on the sprite open in the host GUI instead of by
    editing a file on disk. The open sprite must match ``filename``
    (unsaved sprites with no file path are drawn into as-is); use
    live_view_ping first. Edits are visible immediately and undoable in
    the GUI; they are not saved unless the user saves.
    """
    return _request(
        "draw_rows",
        {
            "filename": filename,
            "layer_name": layer_name,
            "frame_index": frame_index,
            "x": x,
            "y": y,
            "rows": rows,
            "legend": legend,
            "create_if_missing": create_if_missing,
        },
    )
