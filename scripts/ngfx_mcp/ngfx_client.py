"""Minimal Nsight Graphics MCP client (Streamable HTTP, MCP 2025-11-25).

Used by the Bifrost trace harness because Zed's HTTP MCP transport can drop
long or concurrent requests. Uses only the Python standard library.

Environment:
  NGFX_MCP_URL       Override endpoint (default http://127.0.0.1:7661/mcp)
  NGFX_MCP_TOKEN     Bearer token (normally read from the private auth file)
  NGFX_MCP_AUTH_FILE Override auth file path
  NGFX_MCP_NO_AUTH   Set to 1 to connect without Authorization
"""

from __future__ import annotations

import json
import os
import pathlib
import time
import urllib.error
import urllib.request
import uuid
from typing import Any


DEFAULT_URL = "http://127.0.0.1:7661/mcp"
PROTOCOL_VERSION = "2025-11-25"


class NgfxError(RuntimeError):
    """Raised when the MCP server or a tool call fails."""


def default_auth_file() -> pathlib.Path:
    local = os.environ.get("LOCALAPPDATA")
    if local:
        return pathlib.Path(local) / "NVIDIA" / "NgfxMcp" / "private-auth" / "workflow.secret"
    return pathlib.Path.home() / ".config" / "ngfx-mcp" / "workflow.secret"


def read_token() -> str | None:
    if os.environ.get("NGFX_MCP_NO_AUTH") == "1":
        return None
    token = os.environ.get("NGFX_MCP_TOKEN")
    if token:
        return token.strip()
    auth_file = pathlib.Path(os.environ.get("NGFX_MCP_AUTH_FILE", str(default_auth_file())))
    try:
        value = auth_file.read_text(encoding="utf-8").strip()
    except OSError:
        return None
    return value or None


class NgfxClient:
    def __init__(
        self,
        url: str | None = None,
        token: str | None = None,
        timeout: float = 300.0,
        max_attempts: int = 2,
    ) -> None:
        self.url = url or os.environ.get("NGFX_MCP_URL") or DEFAULT_URL
        self.token = read_token() if token is None else token
        self.timeout = timeout
        self.max_attempts = max_attempts
        self.session_id: str | None = None
        self._initialized = False
        self._next_id = 0

    # -- transport ---------------------------------------------------------

    def _next_request_id(self) -> str:
        self._next_id += 1
        return f"bifrost-{self._next_id}-{uuid.uuid4().hex[:8]}"

    def _headers(self) -> dict[str, str]:
        headers = {
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
            "MCP-Protocol-Version": PROTOCOL_VERSION,
        }
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        if self.session_id:
            headers["Mcp-Session-Id"] = self.session_id
        return headers

    @staticmethod
    def _parse_response(raw: str, content_type: str | None) -> list[dict[str, Any]]:
        messages: list[dict[str, Any]] = []
        stripped = raw.strip()
        if not stripped:
            return messages
        if "text/event-stream" in (content_type or "") or stripped.startswith(("event:", "data:")):
            for block in stripped.replace("\r\n", "\n").split("\n\n"):
                data_lines: list[str] = []
                for line in block.split("\n"):
                    if line.startswith("data:"):
                        data_lines.append(line[5:].strip())
                if not data_lines:
                    continue
                payload = "\n".join(data_lines)
                if payload:
                    messages.append(json.loads(payload))
        else:
            try:
                parsed = json.loads(stripped)
            except json.JSONDecodeError as exc:
                raise NgfxError(f"MCP server returned non-JSON response: {stripped[:200]!r}") from exc
            if isinstance(parsed, list):
                messages.extend(parsed)
            else:
                messages.append(parsed)
        return messages

    def _post(self, payload: dict[str, Any], *, notify: bool = False) -> Any:
        body = json.dumps(payload).encode("utf-8")
        request = urllib.request.Request(self.url, data=body, headers=self._headers(), method="POST")
        try:
            with urllib.request.urlopen(request, timeout=self.timeout) as response:
                session_id = response.headers.get("Mcp-Session-Id")
                if session_id:
                    self.session_id = session_id
                raw = response.read().decode("utf-8", "replace")
                content_type = response.headers.get("Content-Type")
        except urllib.error.HTTPError as exc:
            detail = ""
            try:
                detail = exc.read().decode("utf-8", "replace")[:500]
            except OSError:
                pass
            if exc.code == 401:
                raise NgfxError(
                    "Nsight MCP rejected the bearer token (HTTP 401). "
                    "Check scripts/ngfx_mcp/start-ngfx-mcp.ps1 and your auth file."
                ) from exc
            raise NgfxError(f"Nsight MCP HTTP {exc.code}: {detail or exc.reason}") from exc
        except urllib.error.URLError as exc:
            raise NgfxError(
                f"Cannot reach Nsight MCP at {self.url}: {exc.reason}. "
                "Start the Workflow server with scripts/ngfx_mcp/start-ngfx-mcp.ps1."
            ) from exc
        except TimeoutError as exc:
            raise NgfxError(f"Nsight MCP request timed out after {self.timeout:.0f}s: {payload.get('method')}") from exc

        if notify:
            return None
        messages = self._parse_response(raw, content_type)
        request_id = payload.get("id")
        for message in messages:
            if message.get("id") == request_id:
                return message
        if len(messages) == 1:
            return messages[0]
        raise NgfxError(f"No JSON-RPC response matching id {request_id!r} (got {len(messages)} messages)")

    def _rpc(self, method: str, params: dict[str, Any] | None = None, *, notify: bool = False) -> Any:
        payload: dict[str, Any] = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            payload["params"] = params
        if not notify:
            payload["id"] = self._next_request_id()

        last_error: Exception | None = None
        for attempt in range(1, self.max_attempts + 1):
            try:
                message = self._post(payload, notify=notify)
                if notify:
                    return None
                if "error" in message:
                    raise NgfxError(f"MCP {method} error: {message['error']}")
                return message.get("result")
            except NgfxError:
                raise
            except (ConnectionError, TimeoutError, OSError) as exc:
                last_error = exc
                if attempt < self.max_attempts:
                    time.sleep(1.0)
                    self.session_id = None
                    self._initialized = False
                    self._ensure_initialized()
                    continue
        raise NgfxError(f"MCP {method} failed: {last_error}")

    # -- protocol ----------------------------------------------------------

    def _ensure_initialized(self) -> None:
        if self._initialized:
            return
        result = self._rpc(
            "initialize",
            {
                "protocolVersion": PROTOCOL_VERSION,
                "capabilities": {},
                "clientInfo": {"name": "bifrost-ngfx-scripts", "version": "1.0"},
            },
        )
        if not result:
            raise NgfxError("MCP initialize returned no result")
        self._rpc("notifications/initialized", {}, notify=True)
        self._initialized = True

    def connect(self) -> None:
        self._ensure_initialized()

    def list_tools(self) -> list[dict[str, Any]]:
        self._ensure_initialized()
        result = self._rpc("tools/list", {})
        return list(result.get("tools", [])) if result else []

    # -- tools -------------------------------------------------------------

    def call_tool(self, name: str, arguments: dict[str, Any] | None = None) -> Any:
        self._ensure_initialized()
        result = self._rpc("tools/call", {"name": name, "arguments": arguments or {}})
        if not isinstance(result, dict):
            return result

        texts = [
            item.get("text", "")
            for item in result.get("content", [])
            if isinstance(item, dict) and item.get("type") == "text"
        ]
        if result.get("isError"):
            detail = " | ".join(t for t in texts if t) or "tool returned isError"
            raise NgfxError(f"{name} failed: {detail}")
        if not texts:
            return result
        text = "\n".join(texts)
        try:
            return json.loads(text)
        except json.JSONDecodeError:
            return text


def main(argv: list[str] | None = None) -> int:
    import argparse

    parser = argparse.ArgumentParser(description="Call one Nsight Graphics MCP tool.")
    parser.add_argument("tool", help="Workflow tool name, e.g. ngfx_list_artifacts")
    parser.add_argument("arguments", nargs="?", default="{}", help="JSON object of tool arguments")
    args = parser.parse_args(argv)
    client = NgfxClient()
    result = client.call_tool(args.tool, json.loads(args.arguments))
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
