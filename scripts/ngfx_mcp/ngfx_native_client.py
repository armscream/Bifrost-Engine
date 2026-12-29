"""Nsight Graphics MCP Native-catalog client (MCP 2026-07-28).

Zed 1.31 cannot talk to the Native profile, so this stdlib client speaks the
newer discovery protocol directly. Supports stdio (default) and HTTP.

Environment:
  NGFX_MCP_EXE       Override ngfx-mcp.exe path for stdio mode
  NGFX_NATIVE_URL    HTTP endpoint for an already-running Native server
  NGFX_NATIVE_TOKEN  Optional bearer token for HTTP mode
"""

from __future__ import annotations

import json
import os
import pathlib
import queue
import re
import subprocess
import threading
import time
import urllib.error
import urllib.request
import uuid
from typing import Any


NATIVE_PROTOCOL = "2026-07-28"
CLIENT_INFO = {"name": "bifrost-ngfx-native-scripts", "version": "1.0"}


class NativeError(RuntimeError):
    """Raised when the Native MCP server or a Native tool call fails."""


def _version_key(name: str) -> tuple[int, ...]:
    match = re.search(r"Nsight Graphics\s+([0-9]+(?:\.[0-9]+)*)", name)
    if not match:
        return (0,)
    return tuple(int(part) for part in match.group(1).split("."))


def find_ngfx_mcp() -> pathlib.Path:
    override = os.environ.get("NGFX_MCP_EXE")
    if override:
        path = pathlib.Path(override)
        if path.is_file():
            return path
        raise NativeError(f"NGFX_MCP_EXE does not point to a file: {override}")
    program_files = os.environ.get("ProgramFiles", r"C:\Program Files")
    base = pathlib.Path(program_files) / "NVIDIA Corporation"
    if base.is_dir():
        installs = sorted(
            (p for p in base.iterdir() if p.is_dir() and p.name.startswith("Nsight Graphics ")),
            key=lambda p: _version_key(p.name),
            reverse=True,
        )
        for install in installs:
            for variant in ("windows-desktop-nomad-x64", "windows-desktop-nomad-t23x-a64"):
                candidate = install / "host" / variant / "ngfx-mcp.exe"
                if candidate.is_file():
                    return candidate
    raise NativeError(
        "Could not find ngfx-mcp.exe under Program Files/NVIDIA Corporation. "
        "Install Nsight Graphics or set NGFX_MCP_EXE."
    )


class NgfxNativeClient:
    def __init__(
        self,
        exe: str | None = None,
        url: str | None = None,
        timeout: float = 300.0,
    ) -> None:
        self.url = url or os.environ.get("NGFX_NATIVE_URL")
        self.exe = pathlib.Path(exe) if exe else None
        self.timeout = timeout
        self.process: subprocess.Popen[str] | None = None
        self._queue: queue.Queue[str | None] = queue.Queue()
        self._stderr_lines: list[str] = []
        self._next_id = 0
        self._initialized = False

    # -- lifecycle ---------------------------------------------------------

    def _meta(self) -> dict[str, Any]:
        return {
            "io.modelcontextprotocol/protocolVersion": NATIVE_PROTOCOL,
            "io.modelcontextprotocol/clientInfo": CLIENT_INFO,
            "io.modelcontextprotocol/clientCapabilities": {},
        }

    def start(self) -> None:
        if self._initialized:
            return
        if self.url:
            self._initialized = True
            return
        server_exe = self.exe or find_ngfx_mcp()
        self.process = subprocess.Popen(
            [str(server_exe), "--profile", "native", "--transport", "stdio"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
            bufsize=1,
        )

        def read_stdout() -> None:
            assert self.process and self.process.stdout
            for line in self.process.stdout:
                self._queue.put(line)
            self._queue.put(None)

        def read_stderr() -> None:
            assert self.process and self.process.stderr
            for line in self.process.stderr:
                self._stderr_lines.append(line.rstrip())
                if len(self._stderr_lines) > 200:
                    del self._stderr_lines[:50]

        threading.Thread(target=read_stdout, daemon=True).start()
        threading.Thread(target=read_stderr, daemon=True).start()
        self._initialized = True

    def close(self) -> None:
        process = self.process
        self.process = None
        self._initialized = False
        if process is None:
            return
        try:
            if process.stdin:
                process.stdin.close()
        except OSError:
            pass
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.terminate()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()

    def __enter__(self) -> "NgfxNativeClient":
        self.start()
        return self

    def __exit__(self, *_: Any) -> None:
        self.close()

    # -- transport ---------------------------------------------------------

    def _rpc_http(self, payload: dict[str, Any]) -> dict[str, Any]:
        assert self.url
        headers = {
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
            "MCP-Protocol-Version": NATIVE_PROTOCOL,
            "Mcp-Method": payload["method"],
        }
        if payload["method"] == "tools/call":
            headers["Mcp-Name"] = payload["params"]["name"]
        token = os.environ.get("NGFX_NATIVE_TOKEN")
        if token:
            headers["Authorization"] = f"Bearer {token}"
        request = urllib.request.Request(
            self.url,
            data=json.dumps(payload).encode("utf-8"),
            headers=headers,
            method="POST",
        )
        try:
            with urllib.request.urlopen(request, timeout=self.timeout) as response:
                raw = response.read().decode("utf-8", "replace")
                content_type = response.headers.get("Content-Type")
        except urllib.error.HTTPError as exc:
            detail = ""
            try:
                detail = exc.read().decode("utf-8", "replace")[:400]
            except OSError:
                pass
            raise NativeError(f"Native MCP HTTP {exc.code}: {detail or exc.reason}") from exc
        except urllib.error.URLError as exc:
            raise NativeError(f"Cannot reach Native MCP at {self.url}: {exc.reason}") from exc
        if not raw.strip():
            return {}
        if "text/event-stream" in (content_type or "") or raw.lstrip().startswith(("event:", "data:")):
            for block in raw.replace("\r\n", "\n").split("\n\n"):
                data = "\n".join(
                    line[5:].strip() for line in block.split("\n") if line.startswith("data:")
                )
                if data:
                    message = json.loads(data)
                    if message.get("id") == payload.get("id"):
                        return message
            raise NativeError(f"No SSE response matching id {payload.get('id')!r}")
        return json.loads(raw)

    def _rpc_stdio(self, payload: dict[str, Any]) -> dict[str, Any]:
        assert self.process and self.process.stdin
        self.process.stdin.write(json.dumps(payload) + "\n")
        self.process.stdin.flush()
        deadline = time.monotonic() + self.timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise NativeError(f"Native MCP request timed out after {self.timeout:.0f}s: {payload.get('method')}")
            try:
                line = self._queue.get(timeout=remaining)
            except queue.Empty as exc:
                raise NativeError(f"Native MCP request timed out: {payload.get('method')}") from exc
            if line is None:
                stderr = "\n".join(self._stderr_lines[-20:])
                raise NativeError(f"Native MCP server closed stdout. stderr: {stderr}")
            line = line.strip()
            if not line:
                continue
            try:
                message = json.loads(line)
            except json.JSONDecodeError:
                continue
            if message.get("id") == payload.get("id"):
                return message

    def _request(self, method: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
        self.start()
        self._next_id += 1
        body = dict(params or {})
        body["_meta"] = self._meta()
        payload = {
            "jsonrpc": "2.0",
            "id": f"native-{self._next_id}-{uuid.uuid4().hex[:6]}",
            "method": method,
            "params": body,
        }
        message = self._rpc_http(payload) if self.url else self._rpc_stdio(payload)
        if "error" in message:
            raise NativeError(f"Native MCP {method} error: {message['error']}")
        result = message.get("result", {})
        if isinstance(result, dict) and result.get("resultType") == "input_required":
            raise NativeError(f"Native MCP {method} requested input: {result}")
        return result

    # -- protocol ----------------------------------------------------------

    def discover(self) -> dict[str, Any]:
        return self._request("server/discover")

    def list_tools(self) -> list[dict[str, Any]]:
        result = self._request("tools/list")
        return list(result.get("tools", []))

    @staticmethod
    def _extract_result(result: dict[str, Any]) -> Any:
        if result.get("isError"):
            text = "\n".join(
                item.get("text", "")
                for item in result.get("content", [])
                if isinstance(item, dict) and item.get("type") == "text"
            )
            raise NativeError(f"Native tool failed: {text or result}")
        if result.get("structuredContent") is not None:
            return result["structuredContent"]
        texts = [
            item.get("text", "")
            for item in result.get("content", [])
            if isinstance(item, dict) and item.get("type") == "text"
        ]
        joined = "\n".join(text for text in texts if text)
        try:
            return json.loads(joined)
        except json.JSONDecodeError:
            return joined

    def call_tool(self, name: str, arguments: dict[str, Any] | None = None) -> Any:
        result = self._request("tools/call", {"name": name, "arguments": arguments or {}})
        return self._extract_result(result)

    def tool_details(self, tool_name: str) -> dict[str, Any]:
        result = self.call_tool("ngfx_mcp.get_tool_details", {"tool_name": tool_name})
        return result if isinstance(result, dict) else {"result": result}

    def call_native(self, tool_name: str, arguments: dict[str, Any] | None = None) -> Any:
        result = self.call_tool(
            "ngfx_mcp.call_tool",
            {"tool_name": tool_name, "arguments": arguments or {}},
        )
        return result


def main(argv: list[str] | None = None) -> int:
    import argparse

    parser = argparse.ArgumentParser(description="Call a Native-catalog Nsight Graphics MCP tool.")
    parser.add_argument("tool", help="Native tool name, e.g. gpu_trace.get_metric_sets")
    parser.add_argument("arguments", nargs="?", default="{}", help="JSON object of arguments")
    parser.add_argument("--exe", help="ngfx-mcp.exe path")
    parser.add_argument("--url", help="Native HTTP endpoint")
    parser.add_argument("--timeout", type=float, default=300.0)
    args = parser.parse_args(argv)
    with NgfxNativeClient(exe=args.exe, url=args.url, timeout=args.timeout) as client:
        client.discover()
        result = client.call_native(args.tool, json.loads(args.arguments))
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
