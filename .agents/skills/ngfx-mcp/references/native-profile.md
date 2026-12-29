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

## Working Bifrost integration

Zed still cannot connect to Native, so direct clients are provided:

- `scripts/ngfx_mcp/ngfx_native_client.py` - stdio (default) or HTTP MCP `2026-07-28`
  client with `server/discover` and catalog dispatch. Env: `NGFX_MCP_EXE` (server path),
  `NGFX_NATIVE_URL` (HTTP endpoint).
- `scripts/ngfx_mcp/native_trace.py inspect <trace>` - offline analysis: hardware
  metric catalog/value queries for occupancy/warp metrics, shader catalog summary,
  and PC-sampling hotspots/source/stalls when samples exist.
- `scripts/ngfx_mcp/native_trace.py collect ...` - GPU Trace with PC sampling. Requires
  an elevated Native HTTP server (driver privilege):
  ```sh
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/ngfx_mcp/start-ngfx-mcp.ps1 -Profile native -Elevate
  python scripts/ngfx_mcp/native_trace.py collect --profile Debug --label pc-debug \
      --warmup-frames 60 --url http://127.0.0.1:7662/mcp
  ```

Observed on 2026.4.1 / RTX 3080 (`Ampere GA10x`, `Throughput Metrics`):

- `get_metric_catalog query=key_metric_groups` includes `SM Warp Occupancy` and
  `Active Threads Per Warp`; `get_metric_data query=value` returns hardware occupancy
  percentages (e.g. Pixel Warps, CS SM Warp Occupancy, Unallocated Warps, per-stage
  shader warps, and warp-stall occupancy contributors) even without PC sampling.
- `trace_configuration.architectures[].real_time_shader_profiler=true` (plus
  `metric_set: "Throughput Metrics"`) enables PC sampling. A one-frame trace produced
  ~38.6k samples. `per_line_active_threads_per_warp` is rejected by the target with a
  warning (SASS counters need a replayer).
- Debug builds (shader debug info enabled) give `source_files`, source-mapped
  `hotspots_global` records with file/line and stall-reason percentages. Release
  traces have no source names unless shader debug info was compiled in.
- `gpu_trace.get_shader_profile query=hotspots_global` returned zero records on a
  Release trace without shader debug info even though samples existed; prefer Debug for
  source-level hotspots and use the stage occupancy metrics regardless.
