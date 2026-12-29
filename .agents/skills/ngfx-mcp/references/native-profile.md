# Nsight Graphics MCP Native profile (opt-in, not for Zed 1.31)

`ngfx-mcp.exe --profile native` is a separate, experimental tool catalog. It is **not**
usable from Zed 1.31.0:

- Native requires MCP protocol `2026-07-28` and `server/discover`; it rejects the
  standard `initialize` handshake.
- Zed 1.31 implements MCP `2025-11-25` / `2025-06-18` and standard `initialize`.
- The Workflow profile (default, HTTP) is the Zed integration.

## Native catalog

- Launch: `ngfx-mcp.exe --profile native --transport stdio` (or HTTP with an explicit
  port). Version snapshot: 2026.4.1.0, MCP `2026-07-28`, 73 registered tools,
  5 progressive catalog tools across 6 families.
- Progressive discovery: `server/discover` -> `tools/list` ->
  `ngfx_mcp.list_tool_families` -> `ngfx_mcp.get_tool_family_details` /
  `ngfx_mcp.get_tool_group_details` -> `ngfx_mcp.get_tool_details` ->
  `ngfx_mcp.call_tool`.
- Every request must carry `params._meta` with protocol version, client info, and
  client capabilities.
- Families: `nsight_graphics_ui.*`, `graphics_debugging_capture.*`,
  `graphics_debugging_replay.*`, `gpu_trace.*`, `gpu_crash_debugging.*`.
- Useful direct tools include `graphics_debugging_replay.open_capture`,
  `graphics_debugging_replay.get_capture_metadata`,
  `graphics_debugging_replay.get_metadata_screenshot`,
  `graphics_debugging_replay.get_event_info`, `graphics_debugging_replay.go_online`,
  `graphics_debugging_replay.get_shader_source`,
  `graphics_debugging_replay.apply_shader_bytecode`, `gpu_trace.launch_session`,
  `gpu_trace.open_trace`, `gpu_crash_debugging.open_dump`.

Use Native only with a client that supports its protocol revision. The vendor docs are
installed at:
`<Nsight Graphics install>\host\windows-desktop-nomad-x64\docs\ngfx-mcp\McpAgentReference.md`.
