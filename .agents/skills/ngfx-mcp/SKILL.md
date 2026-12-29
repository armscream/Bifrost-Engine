---
name: ngfx-mcp
description: Use when capturing, tracing, replaying, or debugging Bifrost Engine GPU frames with NVIDIA Nsight Graphics via its MCP server (`ngfx-mcp`) - launch the built game/editor under Nsight, collect `.ngfx-capture` or `.ngfx-gputrace` artifacts from Bifrost's Vulkan renderer, inspect existing captures/traces, inspect shaders or render passes, or investigate Aftermath `.nv-gpudmp` dumps. Covers Zed's Workflow MCP connection, the 14 `ngfx_*` tools, and Bifrost executable/cwd specifics.
---

# NVIDIA Nsight Graphics MCP for Bifrost Engine

Use this skill when the user asks about GPU frame capture, frame debugging, GPU profiling
or tracing, shader inspection, render-pass/timing evidence, or Nsight Graphics artifacts
for Bifrost Engine.

## 1. Connection (wired into Zed user settings)

- MCP server id: `nsight-graphics-workflow` (remote HTTP MCP).
- Endpoint: `http://127.0.0.1:7661/mcp` (Streamable HTTP, MCP `2025-11-25`).
- Auth: `Authorization: Bearer <token>` from
  `%LOCALAPPDATA%\NVIDIA\NgfxMcp\private-auth\workflow.secret`
  (64 lowercase hex characters, private ACL).
- Profile: **Workflow** (14 `ngfx_*` tools). Zed 1.31 sends MCP `2025-11-25` or
  `2025-06-18`; Nsight's Native profile requires MCP `2026-07-28` with `server/discover`
  and rejects `initialize`, so do **not** configure Native for Zed. Native is used through
  the direct scripts in `scripts/ngfx_mcp/` (see `references/native-profile.md`).
- Native HTTP server (for occupancy metrics/PC sampling) is separate: start it with the
  task **`Nsight Graphics MCP: Start Native server (elevated / PC sampling)`** or
  `... start-ngfx-mcp.ps1 -Profile native -Elevate` on `http://127.0.0.1:7662/mcp`; stop
  with the matching Stop Native task. Native client scripts spawn stdio offline or use
  `--url http://127.0.0.1:7662/mcp` when elevated collection is needed.
- The server process must be running or the tools are unavailable. For automation use
  `scripts/ngfx_mcp/ngfx_client.py` / `trace_harness.py` directly (see section 3); they
  bypass Zed's HTTP session. Start the server from Zed with the task
  **`Nsight Graphics MCP: Start Workflow server`**, or from the repo root:
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/ngfx_mcp/start-ngfx-mcp.ps1
  ```
  Stop it with Ctrl+C in that task, with the task **`Nsight Graphics MCP: Stop Workflow
  server`**, or with `... start-ngfx-mcp.ps1 -Stop`. The script auto-detects the newest
  installed `ngfx-mcp.exe`, creates the private token on first run, and exits without
  starting a duplicate if port 7661 is already listening.
- **GPU Trace needs the driver's profiling permission.** A non-elevated server fails
  `ngfx_launch_session(activity:"trace")` with `provider tool failed after dispatch` /
  `NVPA_STATUS_INSUFFICIENT_PRIVILEGE`. Start it with the task
  **`Nsight Graphics MCP: Start Workflow server (elevated / GPU Trace)`** or add
  `-Elevate` to the script (accept the UAC prompt). GPU Capture and artifact inspection
  work non-elevated. The normal Stop task requests elevation automatically when the
  server is elevated.
- Artifact ids and session ids are scoped to one server process. After restarting the
  server, reopen the file with `ngfx_open_artifact` to get a fresh artifact id.

If the `ngfx_*` tools are missing or every call fails:

1. Confirm the start task/terminal is running and the endpoint is reachable.
2. Check **Settings -> AI -> MCP Servers** for `nsight-graphics-workflow` (green = active).
3. HTTP 401 means the `Authorization` header in Zed user settings does not match the
   token file. Update that header, then restart the server and reconnect Zed (changing
   the setting triggers a reconnect while the server is up).
4. `-AllowUnauthenticated` is a local troubleshooting escape hatch only: it removes
   bearer auth and makes `ngfx_mutate` unavailable. Prefer the authenticated default.
5. Issue `ngfx_*` calls sequentially; concurrent calls (or long idle gaps) can make
   Zed's HTTP transport drop with `error sending request for url` or `server shut down`
   even though the server is still listening. Retry once; if it keeps failing, trigger a
   settings reload/reconnect. A dropped client session can end the owned target process,
   so relaunch if needed. Completed artifacts remain available in the server runtime.
6. After a GPU Trace, `ngfx_terminate_session` was observed to hang if the target had
   already exited, followed by the elevated server disappearing. Check the port/process
   and restart the server task; the finalized `.ngfx-gputrace` file on disk remains valid
   and can be reopened with `ngfx_open_artifact`.

## 2. Bifrost launch targets

Build from the repo root (`rune.exe` lives in `Project/`):

| Build | Command | Executable | Working dir |
| --- | --- | --- | --- |
| Debug game | `cd Project && ./rune.exe build DEBUG` | `Project/bin/Debug/New Project - Debug.exe` | `Project/bin/Debug` |
| Editor | `cd Project && ./rune.exe build EDITOR` | `Project/bin/Editor/New Project - Editor.exe` | `Project/bin/Editor` |
| Release | `cd Project && ./rune.exe build RELEASE` | `Project/bin/Release/New Project.exe` | `Project/bin/Release` |

- `New Project` is `project_name` in `Project/config/project.toml`. If the project is
  renamed, derive the exe name from `project_name` instead of hardcoding it.
- Always pass the executable's own directory as `cwd` in `ngfx_launch_session`: it holds
  `BF_*.dll`, `SDL3.dll`, `assets/`, `config/`, `scripts/`, and `shaders/`.
- Use the **Debug** game for shader/validation debugging (`-debug`, validation on),
  **Release** for representative performance traces, and **Editor** for editor/UI issues.
- Default scene: `startup_map = "CCdemo"` in `Project/config/project.toml`, passed
  through to `--map <name>` or env `BF_MAP`; `BF_MAP_PATH` selects a `.bmap` directly.
  Keep `args: []` and `env: {}` unless the user asks for a map or env override.
  No-argument runs are standalone; `--offline`, `--headless`/`--server`, `--listen`,
  `--connect host:port`, `--port`, `--max-players` are networking options and are not
  needed for a capture.
- Bifrost has a separate built-in screenshot mode, unrelated to Nsight: setting
  `BF_GPU_CAPTURE=1` writes `bf_gpu_capture.png` beside the executable and exits
  (`BF_GPU_CAPTURE_FRAME=<n>` overrides the settle heuristic). `bf_gpu_diagnostics.txt`
  / `.json` are written beside the executable with pass timings. Do not confuse these
  with Nsight artifacts.
- Shader sources live under `Engine/src/Modules/BF_GPU/Shaders/**` (and project shaders
  under `Project/Shaders/**`); `rune` compiles them to
  `<profile output>/shaders/**/*.spv`.
- **Shader debug info:** Debug/Editor profiles compile SPIR-V with debug info
  (`shaderc_compile_options_set_generate_debug_info`, or `-g` for the glslang fallback),
  so Nsight can map shader instructions to GLSL source and include files. Release omits it.
  Set `BF_GPU_SHADER_DEBUG_INFO=1` before `./rune.exe shaders <PROFILE>` or `./rune.exe build
  <PROFILE>` to include debug info in a Release/profile build; `0`/`off`/`false` disables it
  for Debug. Debug and non-debug SPIR-V cache entries are kept separate.
- **Debug labels / object names:** validation builds enable them automatically; Release/
  perf builds enable them when `BF_GPU_DEBUG_LABELS` is set to any non-empty value other
  than `0`/`off`/`false`. The trace harness sets `BF_GPU_DEBUG_LABELS=1` automatically for
  non-Debug profiles. `bf_gpu_diagnostics.txt` reports `labels=Enabled_With_Validation`
  (Debug), `labels=Enabled` (Release with env), or `labels=Unsupported`. In captures, named
  images/buffers appear in `resources` and named shaders/each debug-info source in
  `shader_sources` (includes expand the source count).
- Put captures/traces in `repro_out/` (gitignored) and pass absolute paths to the tools.
- **Aftermath GPU crash dumps (opt-in):** set `BF_GPU_AFTERMATH=1` to enable
  `VK_NV_device_diagnostics_config` (shader debug info, resource tracking, automatic
  checkpoints, shader error reporting) plus `VK_NV_device_diagnostic_checkpoints` (pass
  name markers). Dumps write to `<exe_dir>/aftermath_dumps/` by default (override
  `BF_GPU_AFTERMATH_DUMP_DIR`) as `bf_crash_<pid>_<n>.nv-gpudmp` plus `shader-<id>.nvdbg`.
  `GFSDK_Aftermath_Lib.x64.dll` is auto-discovered from the Nsight install or beside the
  exe; override `BF_GPU_AFTERMATH_DLL`. Keep this off for benchmarks/production; Debug
  builds provide the best shader source mapping. A real crash dump was written and parsed
  through Workflow MCP; `shader_debug_info` reported `nvidiaDebugInfoAvailable=true` but
  `sourceMappingAvailable=false` in that test even with the `.nvdbg` beside the dump.

## 3. Standard workflows

Always call `ngfx_get_api_manifest` first when starting an interactive Nsight session;
it reports the installed API/provider contract, profile revision, and features.

### Inspect an existing capture or trace

1. `ngfx_open_artifact` with `{"path": "E:\\...\\repro_out\\thing.ngfx-capture"}` (or
   `.ngfx-gputrace`). Keep the returned `artifactId`.
2. `ngfx_describe_artifact` with `{"artifactId": "..."}` to see available entities and
   counts. Pass `previewEntities` only for entities you need previews of.
3. `ngfx_get_schema` with `{"artifactId": "...", "entity": "<entity>"}` before querying.
4. `ngfx_query` with `{"artifactId": "...", "from": "<entity>", "select": ["field", ...],
   "where": {...}, "orderBy": [{"field": "...", "direction": "asc"}], "limit": 50}`.
   Use only schema-advertised fields. `where` is a typed predicate AST with one operator
   key: `eq`, `ne`, `gt`, `gte`, `lt`, `lte`, `contains`, `exists`, `in`, `and`, `or`,
   `not` (comparisons are `["field.path", value]` pairs).
5. Use `ngfx_list_artifacts` to find artifacts retained by the current server process.

### Capture the Bifrost game or editor

Ask the user before launching or terminating any process.

1. Make sure the build is current and tell the user which executable/cwd you will launch.
2. Launch:
   ```json
   {
     "mode": "launch",
     "activity": "capture",
     "attachPolicy": "auto",
     "exe": "E:\\Syncthing\\Programming\\Odin\\Bifrost Engine\\Project\\bin\\Debug\\New Project - Debug.exe",
     "cwd": "E:\\Syncthing\\Programming\\Odin\\Bifrost Engine\\Project\\bin\\Debug",
     "args": [],
     "env": {},
     "platform": "windows"
   }
   ```
   Keep the returned `sessionId`; check `ngfx_get_session_status` if needed.
3. Let the user reach the desired scene/state (map load, camera, editor panel) before
   requesting the frame. If a capture tool call needs user interaction, ask first.
4. Take the capture:
   ```json
   {
     "acquisitionId": "bifrost-capture-001",
     "sessionId": "<sessionId>",
     "trigger": "programmatic",
     "captureScope": {
       "mode": "frameDelimited",
       "delimiter": "present",
       "framesBeforeStart": 0,
       "framesToCapture": 1
     },
     "completionAction": "none"
   }
   ```
   Use a new `acquisitionId` for each capture; reuse an id only for an exact retry.
5. Inspect the returned artifact id with `ngfx_describe_artifact`, `ngfx_get_schema`, and
   `ngfx_query` (bounded `limit`).
6. The target stays running with `completionAction: "none"`. Call
   `ngfx_terminate_session` with the session id only when the user wants it stopped.

### GPU Trace (performance)

Confirm the server is running elevated (section 1); a non-elevated launch fails with
`NVPA_STATUS_INSUFFICIENT_PRIVILEGE`.

Capture and GPU Trace are separate live sessions: terminate/finish the capture session
before launching with `activity: "trace"`; never pass a capture session id to
`ngfx_take_gpu_trace`.

```json
{
  "acquisitionId": "bifrost-trace-001",
  "sessionId": "<traceSessionId>",
  "traceScope": {
    "mode": "frameLimited",
    "startAfter": {"type": "manualTrigger"},
    "limitToFrames": 1,
    "maxDurationMs": 1000
  },
  "completionAction": "none"
}
```

A successful trace session can be reused with a new `acquisitionId`. Query trace
artifacts with `ngfx_describe_artifact` / `ngfx_get_schema` / `ngfx_query`. Do not treat
missing profiler rows as zero: only report sections the artifact marks available.

Observed on Nsight 2026.4.1 with the Debug build (RTX 3080):

- A one-frame trace exposed `frames`, `markers`, `actions`, `events`, `metrics` (164
  hardware metric rows: SM/L1/L2/DRAM/PCIe throughput, warp/CTA activity, register and
  shared-memory allocation, stalls, dispatch/draw counts) and `shader_profiler` (29
  rows).
- `shader_profiler` has an `occupancy` field, but it is omitted (`null`) when GTAPI does
  not report PC sampling; that trace had `samples = 0` and `occupancy = null` for every
  shader row. `shader_profiler_hotspots` and `shader_sources` were supported-empty
  (0 rows).
- No occupancy-named row appeared in the default Workflow trace `metrics` set. Use the
  Native catalog (below) for hardware occupancy metrics and PC sampling; warps-active and
  CTA-active proxies in Workflow traces are not a substitute for Native occupancy values.

### Deterministic trace harness, summaries and baseline diffs

These scripts talk to the same Workflow HTTP server with `scripts/ngfx_mcp/ngfx_client.py`
and use stdlib only. The server must still be elevated for GPU Trace.

1. **Record a trace** (copies artifact, writes summary and metadata under
   `repro_out/nsight/<label>/`):
   ```sh
   python scripts/ngfx_mcp/trace_harness.py --profile Debug --label debug-base --warmup-sec 5 --force
   python scripts/ngfx_mcp/trace_harness.py --profile Release --label release-base --baseline repro_out/nsight/debug-base/summary.json
   ```
   Options: `--map <name>` (sets `BF_MAP`), `--map-path`, `--env KEY=VALUE`, `--arg`,
   `--warmup-sec`, `--frames`, `--max-duration-ms`, `--threshold-pct`, `--min-ms`,
   `--fail-on-regression`. Outputs: `trace.ngfx-gputrace`, `summary.json`, `summary.md`,
   `metadata.json` (git commit/dirty, exe and `project.toml` hashes, GPU/driver, args, env,
   trace scope) and, with `--baseline`, `diff.json` / `diff.md`.
2. **Summarize an existing artifact** (trace or capture; trace sections are the focus):
   ```sh
   python scripts/ngfx_mcp/trace_summary.py summarize repro_out/nsight/debug-base/trace.ngfx-gputrace --print-markdown
   python scripts/ngfx_mcp/trace_summary.py latest --print-markdown
   ```
   Default output is `<artifact>.summary.json` and `.summary.md` beside the artifact. The
   summary covers artifact metadata/entity counts, frame GPU/presentation time, marker GPU
   timings, action counts/totals/top actions, all hardware metric rows, and Shader Profiler
   rows with an explicit sampled/occupancy availability flag. Missing occupancy/stalls stay
   `null` with a note; they are never reported as zero.
3. **Diff two summaries**:
   ```sh
   python scripts/ngfx_mcp/trace_summary.py diff base.json current.json --threshold-pct 3 --print-markdown
   ```
   Reports frame GPU delta, per-marker timing deltas (aggregated by label), action-kind total
   deltas, hardware metric drift sorted by percent change, and Shader Profiler deltas when both
   sides have sampled rows. Timing increases above threshold are regressions; hardware metric
   direction is reported without assuming higher/lower is better. `--fail-on-regression` exits 1
   for CI/automation.

Observed on the Vulkan target:

- `startAfter: {"type": "frameCount"}` was rejected by the provider
  (`provider tool failed after dispatch`); the harness uses `manualTrigger` after
  `--warmup-sec`. Keep map/camera/state fixed and use the same warmup when comparing runs.
- `completionAction: "terminate"` returns a terminated session; a follow-up
  `ngfx_terminate_session` is unnecessary and can hang.
- Zed tasks are provided for **GPU Trace Debug build**, **GPU Trace Release build (labels)**,
  and **Summarize latest trace**.

### Native profile: occupancy metrics and PC sampling

Use Native when the user needs occupancy, warp stalls, or source-level shader hotspots
(Workflow default trace PC sampling is off). Native speaks MCP `2026-07-28`; use the direct
client scripts, not Zed.

- Offline inspection (stdio, no elevation):
  ```sh
  python scripts/ngfx_mcp/native_trace.py inspect repro_out/nsight/debug-smoke/trace.ngfx-gputrace --print-markdown
  ```
  Queries hardware metrics from `gpu_trace.get_metric_catalog` / `get_metric_data`
  (`SM Warp Occupancy`, `Active Threads Per Warp`, per-stage warps, warp-stall occupancy
  contributors), shader catalog summary, and source-mapped `hotspots_global` + stall reasons
  when PC samples exist. Outputs `<trace>.native.json` / `.native.md` by default.
- PC-sampling collection requires the elevated Native HTTP server:
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/ngfx_mcp/start-ngfx-mcp.ps1 -Profile native -Elevate
  ```
  ```sh
  python scripts/ngfx_mcp/native_trace.py collect --profile Debug --label native-pc-debug \
      --warmup-frames 60 --url http://127.0.0.1:7662/mcp --force
  ```
  Auto-selects the architecture/metric set (`Ampere GA10x` + `Throughput Metrics` on RTX
  3080), sets `real_time_shader_profiler=true`, copies `trace.ngfx-gputrace` and writes
  `native_summary.json/md` + `metadata.json` under `repro_out/nsight/<label>/`. Debug builds
  give source files/hotspots; Release traces have no source mapping unless shader debug info
  was compiled in. `per_line_active_threads_per_warp` is target-rejected with a warning
  (SASS counters require a replayer). Verified ~38.6k PC samples in one frame and occupancy
  values such as Pixel Warps 21.7%, CS SM Warp Occupancy 7.2% (Release) / 3.98% + 4.51%
  (Debug).
- Zed task **Native PC-sample trace (Release)** runs the collect command; data output is
  `repro_out/nsight/native-pc-task/`.

### Aftermath crash dumps

Bifrost writes dumps when launched with `BF_GPU_AFTERMATH=1` (see section 2). Inspect a
dump (or the newest under `repro_out` / `Project/bin`) with Workflow MCP:

```sh
python scripts/ngfx_mcp/aftermath_report.py --latest
python scripts/ngfx_mcp/aftermath_report.py Project/bin/Debug/aftermath_dumps/bf_crash_1.nv-gpudmp --print-markdown
```

The script calls `ngfx_get_aftermath_status`, `ngfx_open_aftermath_dump` with the dump
directory as shader debug-info/binary search path (`openInNsightGraphics: false`), then
queries all schema fields for `crash_summary`, `page_faults`, `shader_faults`,
`crash_markers`, `diagnostic_checkpoints`, `shader_debug_info`, `resource_accesses`, and
`aftermath_open_results`. It writes `<dump>.aftermath.json` and `.aftermath.md`. Example real
dump: Vulkan `gpu_page_fault`, `deviceState=Error_DMA_PageFault`, read fault at
`0xfdceb000`, shader `compute_01` stage Compute, PC `0x00001410`. If the user supplies a
dump elsewhere, pass its path directly. Zed task **Inspect latest Aftermath dump** wraps
`--latest`.

### Controlled shader mutation (`ngfx_mutate`)

Requires the authenticated server (default) plus separate interactive operator approval;
never assume approval. Only use when the user explicitly asks to test a shader override.
Start with `ngfx_get_schema` using
`{"schemaDomain": "mutation", "kind": "shader.source.override", "kindVersion": 1}` and
follow prepare -> apply -> restore with operator approval for each step. It never
changes project files or the live application.

## 4. Evidence and safety rules

- Report artifact ids, entity names, query limits, and exact evidence; separate observed
  data from hypotheses. Missing evidence stays missing; never invent rows or values.
- Ask before launching a target, terminating a session/process, or applying/restoring a
  mutation unless the user already requested that exact action.
- Some tools return screenshot/thumbnail payloads as MCP resources. If the client does
  not expose a resource-read tool, report the returned resource URI/path instead of
  describing unseen image content.
- Capture, GPU Trace, and live replay can take longer than the default 60 s. Zed's server
  entry has a 180 s timeout; if a call times out, check `ngfx_get_session_status` and
  tell the user rather than silently retrying.
- Keep paths absolute in tool arguments. JSON strings need escaped backslashes or `/`.

## 5. Reference files

- `references/workflow-tools.md` - the 14 Workflow tools, argument details, and examples.
- `references/native-profile.md` - Native catalog (73 tools, MCP `2026-07-28`) details
  for clients other than Zed 1.31.
- `scripts/ngfx_mcp/ngfx_client.py` - direct stdlib MCP client used by the scripts.
- `scripts/ngfx_mcp/ngfx_native_client.py` - Native MCP `2026-07-28` stdio/HTTP client.
- `scripts/ngfx_mcp/trace_summary.py` - summary (`summarize`/`latest`) and baseline `diff`.
- `scripts/ngfx_mcp/trace_harness.py` - Workflow elevated GPU Trace + metadata + summary/diff.
- `scripts/ngfx_mcp/native_trace.py` - Native occupancy/shader-profiler inspection and
  PC-sampling trace collection.
- `scripts/ngfx_mcp/aftermath_report.py` - Aftermath `.nv-gpudmp` report via Workflow MCP.
- Vendor docs are installed beside the server, e.g.
  `C:\Program Files\NVIDIA Corporation\Nsight Graphics <version>\host\windows-desktop-nomad-x64\docs\ngfx-mcp\`
  (`README.md`, `McpWorkflowReference.md`, `McpArgusMode.md`, `McpAgentReference.md`).
