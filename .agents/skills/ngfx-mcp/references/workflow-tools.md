# Nsight Graphics MCP Workflow profile - tool reference

The runnable schema is authoritative: call `ngfx_get_api_manifest` and `tools/list`-driven
schemas from the live server when unsure. This file summarizes the 14 Workflow tools
(profile revision 3, `NGFX_PROFILE_ARGUS`, catalog fingerprint
`sha256:be27f75ba95328468316ff4e873009a62933e06d506866062d14adc1e1fb6806`).

## Tool inventory

| Tool | Purpose |
| --- | --- |
| `ngfx_get_api_manifest` | Installed API/provider/features/contracts. Call first. No args. |
| `ngfx_list_artifacts` | List retained capture/trace/crash-dump artifacts. Args: `artifactKind?`, `projectId?`, `projectPath?`, `scope?: "active" \| "archived" \| "all"`. |
| `ngfx_open_artifact` | Open `.ngfx-capture` / `.ngfx-gputrace` (or artifact id). Args: `path` (required). Returns `artifactId`. |
| `ngfx_get_aftermath_status` | Check Aftermath inspector readiness. Args: `projectId?`, `projectPath?`. |
| `ngfx_open_aftermath_dump` | Open `.nv-gpudmp`. Args: `dumpPath` (required), `openInNsightGraphics?`, `shaderBinarySearchPaths?`, `shaderDebugInfoSearchPaths?`, `shaderSourceSearchPaths?`, `projectId?`, `projectPath?`. |
| `ngfx_describe_artifact` | Entity inventory / counts / optional bounded previews. Args: `artifactId` (required), `previewEntities?: string[]`. |
| `ngfx_get_schema` | Fields for an entity, or mutation contract. Args: `{artifactId, entity}` or `{schemaDomain: "mutation", kind: "shader.source.override", kindVersion: 1}`. |
| `ngfx_query` | Bounded rows from an advertised entity. Args: `artifactId`, `from` (required); `select?`, `where?`, `orderBy?`, `limit?`, `aggregate?`. |
| `ngfx_launch_session` | Launch target with capture/trace instrumentation. Args: `mode` (default `"launch"`), `activity: "capture" \| "trace"` (both required); `exe?`, `cwd?`, `args?`, `env?`, `attachPolicy?: "auto" \| "manual" \| "detached"`, `platform?`, `outputDir?`, `hostname?`, `projectId?`, `projectPath?`. |
| `ngfx_get_session_status` | State of a live session. Args: `sessionId` (required). |
| `ngfx_terminate_session` | Stop an owned target/session. Args: `sessionId` (required); `reason?`, `force?`. |
| `ngfx_take_capture` | Collect a frame-delimited capture. Args: `acquisitionId`, `sessionId` (required); `trigger?`, `captureScope?`, `completionAction?: "none" \| "detach" \| "terminate"`, `outputDir?`, `outputPath?`, `projectId?`, `projectPath?`. |
| `ngfx_take_gpu_trace` | Collect a GPU Trace. Args: `acquisitionId`, `sessionId` (required); `traceScope?`, `completionAction?`, `outputDir?`, `projectId?`, `projectPath?`. |
| `ngfx_mutate` | Prepare/apply/restore a replay shader override. Requires auth + operator approval. Args: `action: "prepare" \| "apply" \| "restore"`, `operationId`, `scope`, plus `mutation` or `changeSet`. |

## `ngfx_take_capture` scope

`captureScope` is optional; `mode` and `framesToCapture` are required inside it.

- `mode`: `"frameDelimited"`
- `delimiter`: `"present"` (Vulkan present), `"graphicsCaptureApi"`, `"vkFrameBoundaryExt"`
- `framesBeforeStart`: integer >= 0
- `framesToCapture`: 1..60
- Optional metadata: `firstFrame`, `lastFrame`, `focusFrame`, `capturedFrameCount`
- `acquisitionId`: pattern `^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$`; new id per capture,
  reuse only for byte-equivalent retry.

## `ngfx_take_gpu_trace` scope

`traceScope.mode`: `"frameLimited"`, `"submitLimited"`, `"timeLimited"`, `"oneShot"`.

- `limitToFrames?: int >= 1`, `limitToSubmits?: int >= 1`, `maxDurationMs?: int >= 1`
- `startAfter`: `{type: "manualTrigger" | "frameCount" | "submitCount" | "elapsedMs" | "sdkStart", count?, ms?, issuer?: "application" | "appControl", iterationKind?: "renderLoop" | "simulationTick" | "dispatchBatch" | "custom", description?}`
- Observed on the Bifrost Vulkan target (2026.4.1): `frameCount` start-after returned
  `provider tool failed after dispatch`; `manualTrigger` after a fixed warmup works.
  `completionAction: "terminate"` returns a terminated session and avoids a hanging
  follow-up `ngfx_terminate_session`.
- `startPolicy`, `stopPolicy` for one-shot SDK-controlled ranges
- `safety`: `{timeoutMs?, onTimeout: "failTrace" | "stopAndMarkTruncated"}`

## `ngfx_query` predicates

`where` accepts exactly one operator key (unless using `and`/`or`/`not`):

- Comparison: `{"eq": ["field.path", value]}`, `ne`, `gt`, `gte`, `lt`, `lte`
- Membership/existence: `{"in": ["field.path", [values...]]}`, `{"exists": "field.path"}`
- Substring/collection: `{"contains": ["field.path", value]}`
- Boolean: `{"and": [pred, ...]}`, `{"or": [pred, ...]}`, `{"not": pred}`

Other query args:

- `select`: array of dot-path fields (omit for entity default projection)
- `orderBy`: `[{"field": "path", "direction": "asc" | "desc"}]`
- `limit`: integer >= 1 (always set a bound)
- `aggregate`: `{"op": "count" | "sum" | "min" | "max" | "avg", "field"?: "path"}`

## Recovery notes

- Automation helpers live in `scripts/ngfx_mcp/`: `ngfx_client.py`, `trace_summary.py`
  (`summarize` / `latest` / `diff`), `trace_harness.py` (elevated trace + copied
  artifact + metadata + optional baseline diff), `native_trace.py` (Native occupancy/
  PC-sampling inspect and collect), and `aftermath_report.py` (open/summarize a
  `.nv-gpudmp`). They use direct stdlib HTTP/stdio, not Zed's session, and issue calls
  sequentially.
- Bifrost can now generate Aftermath dumps itself when started with `BF_GPU_AFTERMATH=1`;
  dumps and `.nvdbg` files land in `<exe_dir>/aftermath_dumps`. Pass that directory as
  `shaderDebugInfoSearchPaths` to `ngfx_open_aftermath_dump`.

- `requires_online_replay` is a Native-catalog pattern; in Workflow, prefer offline
  metadata/schema/query evidence and report when live replay is needed.
- A supported entity with zero rows is different from an unavailable entity; report the
  distinction from `ngfx_describe_artifact`.
- Reopen a file with `ngfx_open_artifact` after restarting the MCP server.
