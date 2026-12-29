"""Native-profile GPU Trace inspection and PC-sampling collection.

Unlike the Workflow profile used by Zed, the Native catalog exposes hardware
metric catalog/value queries (including warp occupancy), shader-profiler PC
sampling, and trace configuration for real_time_shader_profiler.

Examples:
  python scripts/ngfx_mcp/native_trace.py inspect repro_out/nsight/debug-smoke/trace.ngfx-gputrace
  python scripts/ngfx_mcp/native_trace.py collect --profile Release --label pc-sample --warmup-frames 60 \
      --url http://127.0.0.1:7662/mcp
"""

from __future__ import annotations

import argparse
import json
import pathlib
import re
import shutil
import subprocess
import sys
from datetime import datetime, timezone
from typing import Any

from ngfx_native_client import NativeError, NgfxNativeClient
from trace_harness import read_project_settings, repo_root, resolve_executable, sha256_file

OCCUPANCY_KEYWORDS = ("occupancy", "warp", "active thread", "register allocation")


def _fmt(value: Any, digits: int = 3) -> str:
    if value is None:
        return "-"
    if isinstance(value, (int, float)):
        if value == 0:
            return "0"
        if abs(value) >= 1000 or abs(value) < 0.001:
            return f"{value:.3g}"
        return f"{value:.{digits}f}".rstrip("0").rstrip(".")
    return str(value)


def _write_outputs(summary: dict[str, Any], markdown: str, json_path: pathlib.Path, md_path: pathlib.Path) -> None:
    json_path.parent.mkdir(parents=True, exist_ok=True)
    md_path.parent.mkdir(parents=True, exist_ok=True)
    json_path.write_text(json.dumps(summary, indent=2), encoding="utf-8")
    md_path.write_text(markdown, encoding="utf-8")


def _render_markdown(summary: dict[str, Any]) -> str:
    art = summary.get("artifact", {})
    info = art.get("trace_info", {}) or {}
    time_range = info.get("trace_time_range") or info.get("raw_trace_time_range") or {}
    duration_ms = None
    if isinstance(time_range.get("duration_ns"), (int, float)):
        duration_ms = time_range["duration_ns"] / 1_000_000.0
    lines = ["# Nsight Native GPU trace summary", ""]
    lines.append(f"- Trace: `{art.get('source_path')}`")
    lines.append(f"- Trace id: `{art.get('trace_id')}`")
    lines.append(f"- Duration: {_fmt(duration_ms)} ms; frames={info.get('frame_count')}, devices={info.get('device_count')}")
    devices = art.get("devices", [])
    if devices:
        dev = devices[0]
        lines.append(
            f"- Device: {dev.get('name')} (api={dev.get('api')}), markers={dev.get('marker_count')}, queues={dev.get('queue_count')}"
        )
    shader = summary.get("shader_profiler", {})
    lines.append(
        f"- Shader profiler: available={shader.get('available')}, sample_count={shader.get('sample_count')}, "
        f"rows={shader.get('row_count')}, stall_reason_types={shader.get('stall_reason_type_count')}"
    )
    lines.append("")

    occupancy = summary.get("occupancy_metrics", [])
    lines.append("## Occupancy / warp metrics")
    if occupancy:
        core = [
            m for m in occupancy
            if ("occupancy %" in str(m.get("sub_metric_name") or "").lower()
                or "threads/warp" in str(m.get("sub_metric_name") or "").lower()
                or "coherence" in str(m.get("sub_metric_name") or "").lower()
                or "avg ctas" in str(m.get("sub_metric_name") or "").lower())
            and not str(m.get("name") or "").lower().startswith("stalled")
            and "latency" not in str(m.get("name") or "").lower()
        ]
        core.sort(key=lambda m: m.get("value") or 0.0, reverse=True)
        lines.append("| Metric | Submetric | Value | Type |")
        lines.append("| --- | --- | --- | --- |")
        for item in core[:25]:
            lines.append(
                f"| {item.get('name')} | {item.get('sub_metric_name')} | "
                f"{_fmt(item.get('value'), 4)} | {item.get('value_type')} |"
            )
        if len(core) > 25:
            lines.append(f"\nShowing top 25 of {len(core)} core occupancy metrics; full list in JSON.")
        stalled = [
            m for m in occupancy
            if str(m.get("name") or "").lower().startswith("stalled")
            and str(m.get("sub_metric_name") or "").lower() == "occupancy %"
        ]
        stalled.sort(key=lambda m: m.get("value") or 0.0, reverse=True)
        if stalled:
            lines.append("")
            lines.append("Top warp-stall occupancy contributors:")
            lines.append("| Stalled metric | Occupancy % | Avg warps |")
            lines.append("| --- | --- | --- |")
            avg_by_metric = {
                m.get("name"): m.get("value")
                for m in occupancy
                if str(m.get("sub_metric_name") or "") == "Avg Warps"
            }
            for item in stalled[:15]:
                lines.append(
                    f"| {item.get('name')} | {_fmt(item.get('value'), 3)} | "
                    f"{_fmt(avg_by_metric.get(item.get('name')), 3)} |"
                )
    else:
        lines.append("No occupancy-like metrics were returned by the metric catalog for this trace.")
    lines.append("")

    key_groups = summary.get("key_metric_groups", [])
    key_values = summary.get("key_metric_values", [])
    lines.append("## Key metric groups")
    if key_groups:
        group_names = ", ".join(str(g.get("name")) for g in key_groups)
        lines.append(f"- Groups: {group_names}")
    if key_values:
        lines.append("| Group | Metric | Submetric | Value | Type |")
        lines.append("| --- | --- | --- | --- | --- |")
        for item in key_values:
            lines.append(
                f"| {item.get('group')} | {item.get('name')} | {item.get('sub_metric_name')} | "
                f"{_fmt(item.get('value'), 4)} | {item.get('value_type')} |"
            )
    else:
        lines.append("No key metric values were returned.")
    lines.append("")

    lines.append("## Shader profiler")
    if shader.get("sample_count", 0) > 0:
        hotspots = shader.get("global_hotspots", {})
        lines.append(
            f"- PC sampling collected {shader.get('sample_count')} samples; source files: "
            f"{shader.get('source_file_count', 0)}; hotspot rows: "
            f"{hotspots.get('record_count', 0)} (total={hotspots.get('total', 0)})."
        )
        hotspot_summary = shader.get("hotspot_summary", [])
        if hotspot_summary:
            lines.append("")
            lines.append("| # | Pipeline / shader | Source | Line | % total | Samples | Top stalls |")
            lines.append("| --- | --- | --- | --- | --- | --- | --- |")
            for item in hotspot_summary[:20]:
                stalls = ", ".join(
                    f"{s.get('name')} {_fmt(s.get('percent_of_scope'), 1)}%"
                    for s in item.get("dominant_stalls", [])[:3]
                )
                source = str(item.get("source_file") or "-")
                if len(source) > 64:
                    source = "..." + source[-61:]
                lines.append(
                    f"| {item.get('hotspot_index')} | {item.get('pipeline') or item.get('shader_index')} | "
                    f"{source} | {item.get('line_number') or '-'} | "
                    f"{_fmt(item.get('percent_of_total'), 2)} | {item.get('sample_count')} | {stalls or '-'} |"
                )
        lines.append("- Detailed source/SASS/line fields are in the JSON report.")
    else:
        lines.append(
            "- No PC sampling samples (sample_count=0). Hardware occupancy metrics above are valid, "
            "but per-shader occupancy/stalls/source hotspots require collecting with "
            "`native_trace.py collect` using real_time_shader_profiler."
        )
    if summary.get("metric_errors"):
        lines.append("")
        lines.append("## Metric query errors")
        for err in summary["metric_errors"]:
            lines.append(f"- metric {err.get('metric_index')}/{err.get('sub_metric_index')}: {err.get('error')}")
    lines.append("")
    return "\n".join(lines)


def inspect_trace(client: NgfxNativeClient, trace_path: pathlib.Path, limit: int = 200) -> dict[str, Any]:
    trace_path = trace_path.resolve()
    opened = client.call_native("gpu_trace.open_trace", {"path": str(trace_path)})
    trace_id = opened.get("trace_id")
    if not trace_id:
        raise NativeError(f"gpu_trace.open_trace returned no trace_id: {opened}")

    try:
        trace_info = opened.get("trace_info", {})
        time_range = trace_info.get("trace_time_range") or {}
        duration_ns = int(time_range.get("duration_ns") or 0)
        main_device = int(trace_info.get("main_device_index") or 0)

        devices_resp = client.call_native(
            "gpu_trace.get_timeline_structure",
            {"trace_id": trace_id, "query": "devices"},
        )
        devices = devices_resp.get("records", [])

        shader_catalog = client.call_native(
            "gpu_trace.get_shader_catalog",
            {"trace_id": trace_id, "device_index": main_device, "query": "summary"},
        )
        shader_summary = shader_catalog.get("summary", {})
        sample_summary = shader_catalog.get("sample_summary") or {}
        sample_count = int(sample_summary.get("total_sample_count") or 0)

        groups_resp = client.call_native(
            "gpu_trace.get_metric_catalog",
            {"trace_id": trace_id, "query": "key_metric_groups", "limit": 200},
        )
        key_groups = groups_resp.get("records", [])

        metrics_resp = client.call_native(
            "gpu_trace.get_metric_catalog",
            {"trace_id": trace_id, "query": "metrics", "limit": 1000},
        )
        metric_records = metrics_resp.get("records", [])
        metrics_by_index = {int(m["metric_index"]): m for m in metric_records if "metric_index" in m}

        target_indices: set[int] = set()
        group_for_metric: dict[int, str] = {}
        for group in key_groups:
            gname = str(group.get("name") or "")
            for idx in group.get("metric_indices", []) or []:
                target_indices.add(int(idx))
                group_for_metric.setdefault(int(idx), gname)
        for idx, metric in metrics_by_index.items():
            haystack = " ".join(
                [str(metric.get("name") or ""), str(metric.get("description") or "")]
                + [
                    f"{sub.get('name', '')} {sub.get('full_id', '')}"
                    for sub in metric.get("sub_metrics", []) or []
                ]
            ).lower()
            if any(keyword in haystack for keyword in OCCUPANCY_KEYWORDS):
                target_indices.add(idx)

        range_selector = {"type": "time_range", "start_ns": 0, "end_ns": duration_ns}
        metric_values: list[dict[str, Any]] = []
        key_metric_values: list[dict[str, Any]] = []
        occupancy_metrics: list[dict[str, Any]] = []
        metric_errors: list[dict[str, Any]] = []

        for metric_index in sorted(target_indices):
            metric = metrics_by_index.get(metric_index)
            if metric is None:
                continue
            metric_name = str(metric.get("name") or f"metric {metric_index}")
            group_name = group_for_metric.get(metric_index, "")
            sub_metrics = metric.get("sub_metrics") or []
            if not sub_metrics:
                sub_metrics = [{"name": metric_name, "sub_metric_index": 0, "full_id": metric.get("base_id") or ""}]
            for sub in sub_metrics:
                sub_index = int(sub.get("sub_metric_index") or 0)
                try:
                    value_resp = client.call_native(
                        "gpu_trace.get_metric_data",
                        {
                            "trace_id": trace_id,
                            "query": "value",
                            "metric_index": metric_index,
                            "sub_metric_index": sub_index,
                            "range_selector": range_selector,
                        },
                    )
                except NativeError as exc:
                    metric_errors.append(
                        {"metric_index": metric_index, "sub_metric_index": sub_index, "error": str(exc)}
                    )
                    continue
                entry = {
                    "metric_index": metric_index,
                    "name": metric_name,
                    "description": metric.get("description"),
                    "sub_metric_index": sub_index,
                    "sub_metric_name": sub.get("name"),
                    "full_id": sub.get("full_id"),
                    "value": value_resp.get("value"),
                    "value_type": value_resp.get("value_type") or sub.get("value_type"),
                    "max_value": sub.get("max_value"),
                    "group": group_name,
                }
                metric_values.append(entry)
                if group_name:
                    key_metric_values.append(entry)
                haystack = f"{metric_name} {sub.get('name', '')} {sub.get('full_id', '')}".lower()
                if any(keyword in haystack for keyword in OCCUPANCY_KEYWORDS):
                    occupancy_metrics.append(entry)

        shader_profiler: dict[str, Any] = {
            "available": bool(shader_summary.get("available")),
            "sample_count": sample_count,
            "has_unattributed_perf": bool(sample_summary.get("has_unattributed_perf")),
            "row_count": shader_summary.get("instance_count") or shader_summary.get("shader_count"),
            "pipeline_count": shader_summary.get("pipeline_count"),
            "stall_reason_type_count": shader_summary.get("stall_reason_type_count"),
        }
        if sample_count > 0:
            stall_names: dict[int, str] = {}
            try:
                stall_resp = client.call_native(
                    "gpu_trace.get_shader_catalog",
                    {"trace_id": trace_id, "device_index": main_device, "query": "stall_reason_types", "limit": 200},
                )
                for rec in stall_resp.get("records", []) or []:
                    stall_names[int(rec.get("type_index", -1))] = str(rec.get("short_name") or rec.get("name") or rec.get("type_index"))
            except NativeError as exc:
                shader_profiler["stall_reason_types_error"] = str(exc)
            try:
                sources_resp = client.call_native(
                    "gpu_trace.get_shader_catalog",
                    {"trace_id": trace_id, "device_index": main_device, "query": "source_files", "limit": 1},
                )
                shader_profiler["source_file_count"] = int(sources_resp.get("total") or 0)
            except NativeError as exc:
                shader_profiler["source_files_error"] = str(exc)
            shader_to_pipeline: dict[int, str] = {}
            try:
                pipelines_resp = client.call_native(
                    "gpu_trace.get_shader_catalog",
                    {"trace_id": trace_id, "device_index": main_device, "query": "pipelines", "limit": 500},
                )
                for rec in pipelines_resp.get("records", []) or []:
                    pname = str(rec.get("name") or "")
                    for shader_index in rec.get("shader_indices", []) or []:
                        if pname:
                            shader_to_pipeline.setdefault(int(shader_index), pname)
            except NativeError as exc:
                shader_profiler["pipelines_error"] = str(exc)
            try:
                hotspots = client.call_native(
                    "gpu_trace.get_shader_profile",
                    {
                        "trace_id": trace_id,
                        "device_index": main_device,
                        "query": "hotspots_global",
                        "range_selector": range_selector,
                        "limit": limit,
                    },
                )
                shader_profiler["global_hotspots"] = hotspots
                summaries = []
                for rec in hotspots.get("records", []) or []:
                    perf = rec.get("performance") or {}
                    loc = rec.get("source_location") or {}
                    stalls = []
                    for stall in perf.get("stall_reasons", []) or []:
                        idx = int(stall.get("type_index", -1))
                        stalls.append(
                            {
                                "name": stall_names.get(idx, f"type_{idx}"),
                                "percent_of_scope": stall.get("percent_of_scope"),
                                "sample_count": stall.get("sample_count"),
                            }
                        )
                    stalls.sort(key=lambda s: s.get("percent_of_scope") or 0.0, reverse=True)
                    summaries.append(
                        {
                            "hotspot_index": rec.get("hotspot_index"),
                            "shader_index": rec.get("shader_index"),
                            "pipeline": shader_to_pipeline.get(int(rec.get("shader_index", -1))),
                            "source_file": loc.get("file_name"),
                            "line_number": loc.get("line_number"),
                            "percent_of_total": perf.get("percent_of_total"),
                            "sample_count": perf.get("sample_count"),
                            "dominant_stalls": stalls,
                        }
                    )
                shader_profiler["hotspot_summary"] = summaries
            except NativeError as exc:
                shader_profiler["global_hotspots_error"] = str(exc)

        return {
            "schema_version": 1,
            "generated_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "artifact": {
                "source_path": str(trace_path),
                "trace_id": trace_id,
                "trace_info": trace_info,
                "devices": devices,
            },
            "shader_profiler": shader_profiler,
            "key_metric_groups": key_groups,
            "key_metric_values": key_metric_values,
            "occupancy_metrics": occupancy_metrics,
            "metric_values": metric_values,
            "metric_errors": metric_errors,
            "metric_catalog_count": len(metric_records),
        }
    finally:
        try:
            client.call_native("gpu_trace.close_trace", {"trace_id": trace_id})
        except NativeError:
            pass


def _cmd_inspect(args: argparse.Namespace) -> int:
    trace = pathlib.Path(args.trace).resolve()
    if not trace.exists():
        print(f"Trace not found: {trace}", file=sys.stderr)
        return 2
    with NgfxNativeClient(exe=args.exe, url=args.url, timeout=args.timeout) as client:
        client.discover()
        summary = inspect_trace(client, trace, limit=args.limit)
    markdown = _render_markdown(summary)
    output = pathlib.Path(args.output).resolve() if args.output else trace.with_name(trace.name + ".native.json")
    md_path = pathlib.Path(args.markdown).resolve() if args.markdown else trace.with_name(trace.name + ".native.md")
    _write_outputs(summary, markdown, output, md_path)
    if args.print_markdown:
        print(markdown)
    else:
        occupancy = summary.get("occupancy_metrics", [])
        print(f"Trace: {trace}")
        print(f"Native summary JSON: {output}")
        print(f"Native summary Markdown: {md_path}")
        print(
            f"Metric catalog={summary.get('metric_catalog_count')} metrics; "
            f"occupancy/warp metrics={len(occupancy)}; "
            f"PC samples={summary.get('shader_profiler', {}).get('sample_count')}"
        )
        for item in occupancy[:12]:
            print(f"  {item.get('name')} / {item.get('sub_metric_name')}: {_fmt(item.get('value'), 4)} ({item.get('value_type')})")
    return 0


def detect_architecture(gpu_names: list[str]) -> str | None:
    text = " ".join(gpu_names).lower()
    if "rtx 50" in text or "blackwell" in text or "b200" in text:
        return "Blackwell GB20x"
    if "rtx 40" in text or "ada" in text or "l40" in text:
        return "Ada"
    if "rtx 30" in text or "ampere" in text or "a100" in text or "a40" in text:
        return "Ampere GA10x"
    if "rtx 20" in text or "gtx 16" in text or "turing" in text or "t4" in text:
        return "Turing"
    return None


def _gpu_names() -> list[str]:
    try:
        result = subprocess.run(
            ["nvidia-smi", "--query-gpu=name", "--format=csv,noheader"],
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return []
    if result.returncode != 0:
        return []
    return [line.strip() for line in result.stdout.splitlines() if line.strip()]


def _select_metrics_config(
    configs: list[dict[str, Any]], architecture: str | None, requested_set: str | None
) -> tuple[str, str]:
    if not configs:
        raise NativeError("gpu_trace.get_metric_sets returned no metric configs")
    chosen = None
    if architecture:
        for config in configs:
            if config.get("architecture") == architecture:
                chosen = config
                break
    if chosen is None:
        # Prefer a non-mobile config that supports PC sampling.
        for config in configs:
            sets = config.get("single_pass_metric_sets", [])
            if not config.get("is_mobile") and any(s.get("supports_pc_sampling") for s in sets):
                chosen = config
                break
    if chosen is None:
        chosen = configs[0]
    arch_name = str(chosen.get("architecture"))
    sets = chosen.get("single_pass_metric_sets", []) or []
    metric_set = None
    if requested_set:
        for entry in sets:
            if entry.get("name") == requested_set:
                metric_set = requested_set
                break
        if metric_set is None:
            raise NativeError(f"metric set {requested_set!r} is not valid for {arch_name}")
    else:
        for entry in sets:
            if entry.get("supports_pc_sampling") and entry.get("name") == "Throughput Metrics":
                metric_set = "Throughput Metrics"
                break
        if metric_set is None:
            for entry in sets:
                if entry.get("supports_pc_sampling"):
                    metric_set = str(entry.get("name"))
                    break
        if metric_set is None:
            for entry in sets:
                if entry.get("default"):
                    metric_set = str(entry.get("name"))
                    break
        if metric_set is None and sets:
            metric_set = str(sets[0].get("name"))
    if not metric_set:
        raise NativeError(f"no metric set available for architecture {arch_name}")
    return arch_name, metric_set


def _cmd_collect(args: argparse.Namespace) -> int:
    root = repo_root()
    settings = read_project_settings(root)
    exe = resolve_executable(root, args.profile, args.exe)
    if not exe.exists():
        print(f"Executable not found: {exe}", file=sys.stderr)
        return 2
    cwd = pathlib.Path(args.cwd).resolve() if args.cwd else exe.parent
    label = args.label or f"native-{args.profile.lower()}-{datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S')}"
    out_dir = pathlib.Path(args.out_dir).resolve() if args.out_dir else (root / "repro_out" / "nsight")
    run_dir = out_dir / label
    if run_dir.exists() and not args.force:
        print(f"Output directory exists: {run_dir} (pass --force to overwrite)", file=sys.stderr)
        return 2
    if run_dir.exists() and args.force:
        shutil.rmtree(run_dir)
    run_dir.mkdir(parents=True, exist_ok=True)

    env: dict[str, str] = {}
    for item in args.env:
        if "=" not in item:
            print(f"--env expects KEY=VALUE, got {item!r}", file=sys.stderr)
            return 2
        key, value = item.split("=", 1)
        env[key] = value
    if args.profile != "Debug":
        env.setdefault("BF_GPU_DEBUG_LABELS", "1")
    if args.map:
        env["BF_MAP"] = args.map
    if args.map_path:
        env["BF_MAP_PATH"] = args.map_path

    url = args.url or None
    with NgfxNativeClient(exe=args.native_exe, url=url, timeout=args.timeout) as client:
        client.discover()
        metric_sets = client.call_native("gpu_trace.get_metric_sets", {})
        configs = metric_sets.get("metric_configs", [])
        gpu_names = _gpu_names()
        architecture = args.architecture or detect_architecture(gpu_names)
        arch_name, metric_set = _select_metrics_config(configs, architecture, args.metric_set)
        trace_configuration = {
            "limit_frames": args.frames,
            "trigger": {"type": "frame", "frame": args.warmup_frames},
            "architectures": [
                {
                    "architecture": arch_name,
                    "metric_set": metric_set,
                    "real_time_shader_profiler": not args.no_pc_sampling,
                    "per_line_active_threads_per_warp": not args.no_per_line_threads,
                    "pc_samples_per_pm_interval_per_sm": args.pc_samples,
                }
            ],
        }
        launch_args: dict[str, Any] = {
            "executable": str(exe),
            "working_dir": str(cwd),
            "arguments": args.arg,
            "environment": env,
            "output_dir": str(run_dir),
            "output_file": "trace.ngfx-gputrace",
            "mode": "collect",
            "terminate_after_session": True,
            "timeout_ms": args.collect_timeout_ms,
            "trace_configuration": trace_configuration,
        }
        print(f"Collecting Native GPU Trace from {exe} ({arch_name} / {metric_set}, PC sampling={not args.no_pc_sampling})...")
        try:
            collect_result = client.call_native("gpu_trace.launch_session", launch_args)
        except NativeError as exc:
            print(f"Native trace collection failed: {exc}", file=sys.stderr)
            if "INSUFFICIENT_PRIVILEGE" in str(exc):
                print(
                    "Hint: start the elevated Native HTTP server (`start-ngfx-mcp.ps1 -Profile native -Elevate`) "
                    "and pass `--url http://127.0.0.1:7662/mcp` (or set NGFX_NATIVE_URL).",
                    file=sys.stderr,
                )
            return 1

        trace_path = None
        for key in ("output_path", "trace_path", "path"):
            value = collect_result.get(key) if isinstance(collect_result, dict) else None
            if isinstance(value, str) and pathlib.Path(value).exists():
                trace_path = pathlib.Path(value).resolve()
                break
        if trace_path is None:
            candidates = sorted(run_dir.rglob("*.ngfx-gputrace"), key=lambda p: p.stat().st_mtime, reverse=True)
            if candidates:
                trace_path = candidates[0].resolve()
        if trace_path is None:
            print(f"Trace collection completed but no .ngfx-gputrace found under {run_dir}", file=sys.stderr)
            print(json.dumps(collect_result, indent=1)[:2000], file=sys.stderr)
            return 1
        # Keep the canonical artifact filename stable.
        canonical_trace = run_dir / "trace.ngfx-gputrace"
        if trace_path != canonical_trace and trace_path.exists():
            if canonical_trace.exists():
                canonical_trace.unlink()
            shutil.copy2(trace_path, canonical_trace)
            trace_path = canonical_trace

        summary = inspect_trace(client, trace_path, limit=args.limit)
        markdown = _render_markdown(summary)
        summary_json = run_dir / "native_summary.json"
        summary_md = run_dir / "native_summary.md"
        _write_outputs(summary, markdown, summary_json, summary_md)
        metadata = {
            "schema_version": 1,
            "timestamp_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "profile": args.profile,
            "label": label,
            "architecture": arch_name,
            "metric_set": metric_set,
            "pc_sampling": not args.no_pc_sampling,
            "per_line_active_threads": not args.no_per_line_threads,
            "pc_samples_per_pm_interval_per_sm": args.pc_samples,
            "warmup_frames": args.warmup_frames,
            "frames": args.frames,
            "executable": str(exe),
            "executable_sha256": sha256_file(exe),
            "args": args.arg,
            "env": env,
            "gpu": gpu_names,
            "trace_configuration": trace_configuration,
            "trace_sha256": sha256_file(trace_path),
            "trace_size_bytes": trace_path.stat().st_size,
            "collect_result": collect_result,
        }
        (run_dir / "metadata.json").write_text(json.dumps(metadata, indent=2), encoding="utf-8")
        print(f"Trace: {trace_path}")
        print(f"Summary: {summary_md} ({summary_json})")
        print(
            f"Frame count={summary.get('artifact', {}).get('trace_info', {}).get('frame_count')}; "
            f"PC samples={summary.get('shader_profiler', {}).get('sample_count')}; "
            f"occupancy metrics={len(summary.get('occupancy_metrics', []))}"
        )
        if args.baseline:
            baseline_path = pathlib.Path(args.baseline).resolve()
            if not baseline_path.exists():
                print(f"Baseline JSON not found: {baseline_path}", file=sys.stderr)
                return 2
            baseline = json.loads(baseline_path.read_text(encoding="utf-8"))
            current_map = {m.get("full_id"): m for m in summary.get("metric_values", []) if m.get("full_id")}
            baseline_map = {m.get("full_id"): m for m in baseline.get("metric_values", []) if m.get("full_id")}
            changes = []
            for key in sorted(set(current_map) & set(baseline_map)):
                old = baseline_map[key].get("value")
                new = current_map[key].get("value")
                if not isinstance(old, (int, float)) or not isinstance(new, (int, float)):
                    continue
                delta = new - old
                pct = (delta / abs(old) * 100.0) if old != 0 else None
                if pct is not None and abs(pct) < args.threshold_pct:
                    continue
                changes.append(
                    {
                        "full_id": key,
                        "name": current_map[key].get("name"),
                        "sub_metric_name": current_map[key].get("sub_metric_name"),
                        "baseline": old,
                        "current": new,
                        "delta": delta,
                        "delta_pct": pct,
                    }
                )
            changes.sort(key=lambda item: abs(item.get("delta_pct") or 0.0), reverse=True)
            diff = {"schema_version": 1, "threshold_pct": args.threshold_pct, "changes": changes}
            (run_dir / "native_diff.json").write_text(json.dumps(diff, indent=2), encoding="utf-8")
            print(f"Baseline metric changes (> {args.threshold_pct}%): {len(changes)}; wrote native_diff.json")
            for change in changes[:12]:
                percent_text = ""
                if change.get("delta_pct") is not None:
                    percent_text = f" ({change['delta_pct']:+.1f}%)"
                print(
                    f"  {change['name']} / {change['sub_metric_name']}: "
                    f"{_fmt(change['baseline'])} -> {_fmt(change['current'])}{percent_text}"
                )
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Native Nsight GPU Trace inspect/collect with PC sampling.")
    sub = parser.add_subparsers(dest="command", required=True)

    p_inspect = sub.add_parser("inspect", help="Query occupancy/shader-profile data from an existing trace.")
    p_inspect.add_argument("trace", help=".ngfx-gputrace path")
    p_inspect.add_argument("--exe", help="ngfx-mcp.exe path")
    p_inspect.add_argument("--url", help="Native HTTP endpoint (default: spawn stdio server)")
    p_inspect.add_argument("--timeout", type=float, default=180.0)
    p_inspect.add_argument("--limit", type=int, default=200)
    p_inspect.add_argument("--output", help="Summary JSON path")
    p_inspect.add_argument("--markdown", help="Summary Markdown path")
    p_inspect.add_argument("--print-markdown", action="store_true")
    p_inspect.set_defaults(func=_cmd_inspect)

    p_collect = sub.add_parser("collect", help="Collect a trace with Real-Time Shader Profiler (PC sampling).")
    p_collect.add_argument("--profile", choices=["Debug", "Editor", "Release"], default="Release")
    p_collect.add_argument("--exe", help="Target executable override")
    p_collect.add_argument("--cwd", help="Target working directory")
    p_collect.add_argument("--map", help="BF_MAP override")
    p_collect.add_argument("--map-path", help="BF_MAP_PATH override")
    p_collect.add_argument("--arg", action="append", default=[])
    p_collect.add_argument("--env", action="append", default=[])
    p_collect.add_argument("--label", help="Run label / output subdirectory")
    p_collect.add_argument("--out-dir", default="repro_out/nsight")
    p_collect.add_argument("--force", action="store_true")
    p_collect.add_argument("--architecture", help="Override Native architecture name (e.g. 'Ampere GA10x')")
    p_collect.add_argument("--metric-set", help="Override metric set (e.g. 'Throughput Metrics')")
    p_collect.add_argument("--warmup-frames", type=int, default=60, help="Frame trigger delay before collection")
    p_collect.add_argument("--frames", type=int, default=1, help="Frames to collect")
    p_collect.add_argument("--pc-samples", type=int, default=8, help="PC samples per PM interval per SM")
    p_collect.add_argument("--no-pc-sampling", action="store_true")
    p_collect.add_argument("--no-per-line-threads", action="store_true")
    p_collect.add_argument("--collect-timeout-ms", type=int, default=180000)
    p_collect.add_argument("--timeout", type=float, default=300.0, help="MCP request timeout")
    p_collect.add_argument("--native-exe", help="ngfx-mcp.exe path for stdio mode")
    p_collect.add_argument("--url", help="Elevated Native HTTP endpoint, e.g. http://127.0.0.1:7662/mcp")
    p_collect.add_argument("--limit", type=int, default=200)
    p_collect.add_argument("--baseline", help="Baseline native_summary.json")
    p_collect.add_argument("--threshold-pct", type=float, default=3.0)
    p_collect.set_defaults(func=_cmd_collect)

    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except (NativeError, RuntimeError) as exc:
        print(f"Native trace error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
