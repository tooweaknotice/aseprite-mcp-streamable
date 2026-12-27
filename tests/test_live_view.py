"""Unit tests for the live-view file queue (no Aseprite needed).

A thread plays the extension: it watches the queue folder, answers each
request with a result file, and removes the request — the same protocol
as extension/live-view/live-view.lua.
"""
import asyncio
import json
import threading
import time

import pytest

from aseprite_mcp.tools import live_view


def run(coro):
    return asyncio.run(coro)


def fake_extension(queue, stop):
    while not stop.is_set():
        for name in sorted(queue.iterdir()):
            if not (name.name.startswith("req-") and name.suffix == ".json"):
                continue
            req = json.loads(name.read_text())
            res = queue / f"res-{req['id']}.json"
            res.write_text(json.dumps(
                {"id": req["id"], "ok": True, "message": f"did {req['op']}"}))
            name.unlink()
        time.sleep(0.05)


@pytest.fixture
def queue(tmp_path, monkeypatch):
    monkeypatch.setenv("ASEPRITE_LIVE_QUEUE", str(tmp_path))
    return tmp_path


def test_ping_round_trip(queue):
    stop = threading.Event()
    thread = threading.Thread(target=fake_extension, args=(queue, stop), daemon=True)
    thread.start()
    try:
        assert run(live_view.live_view_ping()) == "did ping"
    finally:
        stop.set()


def test_sprite_info_round_trip(queue):
    stop = threading.Event()
    thread = threading.Thread(target=fake_extension, args=(queue, stop), daemon=True)
    thread.start()
    try:
        assert run(live_view.live_sprite_info()) == "did sprite_info"
    finally:
        stop.set()


def test_refresh_round_trip(queue, tmp_path):
    art = tmp_path / "art.aseprite"
    art.write_bytes(b"fake")
    stop = threading.Event()
    thread = threading.Thread(target=fake_extension, args=(queue, stop), daemon=True)
    thread.start()
    try:
        assert run(live_view.live_refresh(str(art), "pixel", 2)) == "did refresh"
    finally:
        stop.set()


def test_refresh_missing_file(tmp_path):
    assert "not found" in run(live_view.live_refresh(str(tmp_path / "nope.aseprite")))


def test_missing_queue_dir_is_created(tmp_path, monkeypatch):
    missing = tmp_path / "nope"
    monkeypatch.setenv("ASEPRITE_LIVE_QUEUE", str(missing))
    assert "timed out" in live_view._request("ping", {}, timeout=0.3)
    assert missing.is_dir()


def test_timeout_when_no_extension(queue):
    assert "timed out" in live_view._request("ping", {}, timeout=0.3)
