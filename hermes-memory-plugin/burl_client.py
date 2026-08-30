"""burl-mcp stdio client — one subprocess, line-delimited JSON-RPC.

Thread-safety: a threading.Lock serializes request/response pairs. All
MemoryProvider lifecycle calls arrive on the agent's turn thread (per the
ABC contract), but prefetch may be called from a background prefetcher, so
the lock is real, not decorative.
"""

from __future__ import annotations

import json
import logging
import shutil
import subprocess
import threading

logger = logging.getLogger(__name__)

_PROTOCOL_VERSION = "2024-11-05"
_CALL_TIMEOUT_S = 30


class BurlMcpError(RuntimeError):
    pass


class BurlClient:
    """Minimal MCP stdio client for one burl-mcp server."""

    def __init__(self, command: str, args: list[str], db_path: str):
        self._command = command
        self._args = list(args)
        self._db_path = db_path
        self._lock = threading.Lock()
        self._proc: subprocess.Popen | None = None
        self._next_id = 0

    # -- subprocess lifecycle ------------------------------------------------

    def _ensure_proc(self) -> subprocess.Popen:
        if self._proc is not None and self._proc.poll() is None:
            return self._proc
        argv = [self._command] + self._args
        if shutil.which(self._command) is None:
            raise BurlMcpError(f"burl command not found on PATH: {self._command}")
        try:
            self._proc = subprocess.Popen(
                argv,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                bufsize=0,
            )
        except OSError as exc:
            raise BurlMcpError(f"failed to spawn {self._command}: {exc}") from exc
        # MCP handshake; any failure here means the server/config is broken.
        self._request("initialize", {
            "protocolVersion": _PROTOCOL_VERSION,
            "capabilities": {},
            "clientInfo": {"name": "hermes-burl-memory", "version": "0.1.0"},
        })
        self._notify("notifications/initialized")
        return self._proc

    def close(self) -> None:
        proc, self._proc = self._proc, None
        if proc is None:
            return
        try:
            if proc.stdin:
                proc.stdin.close()
            proc.wait(timeout=5)
        except Exception:
            try:
                proc.kill()
            except Exception:
                pass

    # -- JSON-RPC ------------------------------------------------------------

    def _readline(self, proc: subprocess.Popen) -> bytes:
        assert proc.stdout is not None
        line = proc.stdout.readline()
        if not line:
            raise BurlMcpError("burl-mcp closed its stdout")
        return line

    def _request(self, method: str, params: dict | None = None) -> dict:
        proc = self._ensure_proc()
        assert proc.stdin is not None
        self._next_id += 1
        msg = {"jsonrpc": "2.0", "id": self._next_id, "method": method}
        if params is not None:
            msg["params"] = params
        try:
            proc.stdin.write((json.dumps(msg) + "\n").encode())
            proc.stdin.flush()
        except (BrokenPipeError, OSError) as exc:
            # Server died mid-session: drop it so the next call respawns.
            self.close()
            raise BurlMcpError(f"burl-mcp write failed: {exc}") from exc
        while True:
            line = self._readline(proc)
            try:
                resp = json.loads(line.decode(errors="replace"))
            except json.JSONDecodeError:
                continue
            if resp.get("id") != self._next_id:
                continue  # notification or stale response
            if "error" in resp:
                err = resp["error"]
                raise BurlMcpError(f"{method}: {err.get('message', err)}")
            return resp.get("result", {})

    def _notify(self, method: str, params: dict | None = None) -> None:
        proc = self._ensure_proc()
        assert proc.stdin is not None
        msg: dict = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            msg["params"] = params
        try:
            proc.stdin.write((json.dumps(msg) + "\n").encode())
            proc.stdin.flush()
        except (BrokenPipeError, OSError):
            self.close()

    # -- public API ----------------------------------------------------------

    def call_tool(self, name: str, arguments: dict | None = None) -> dict:
        """Call an MCP tool; returns the server's JSON payload.

        burl-mcp wraps every result as
        {"content": [{"type": "text", "text": "<json>"}], "isError": bool}.
        isError results raise; successful results parse their text as JSON,
        falling back to a raw-text envelope when it is not JSON.
        """
        with self._lock:
            result = self._request(
                "tools/call", {"name": name, "arguments": arguments or {}}
            )
        if result.get("isError"):
            text = "\n".join(
                c.get("text", "") for c in result.get("content", [])
                if isinstance(c, dict) and c.get("type") == "text"
            )
            raise BurlMcpError(f"{name} failed: {text or result}")
        payload: dict = {}
        for content in result.get("content", []):
            if not isinstance(content, dict) or content.get("type") != "text":
                continue
            text = content.get("text", "")
            try:
                parsed = json.loads(text)
                if isinstance(parsed, dict):
                    payload.update(parsed)
                else:
                    payload.setdefault("value", parsed)
            except json.JSONDecodeError:
                payload.setdefault("text", text)
        return payload

    def ping(self) -> bool:
        try:
            with self._lock:
                self._request("tools/list")
            return True
        except Exception:
            return False

    @property
    def db_path(self) -> str:
        return self._db_path
