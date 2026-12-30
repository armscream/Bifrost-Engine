"""Summarize per-shader PC-sampling performance from a Native GPU trace.

Usage:
  python scripts/ngfx_mcp/native_hotspots.py <trace.ngfx-gputrace> [more traces...]
"""

from __future__ import annotations

import argparse
import json
import pathlib
import sys
from collections import defaultdict

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from ngfx_native_client import NgfxNativeClient, NativeError


def summarize(client: NgfxNativeClient, trace_path: pathlib.Path) -> tuple[int, list[dict]]:
    trace_path = trace_path.resolve()
    opened = client.call_native("gpu_trace.open_trace", {"path": str(trace_path)})
    trace_id = opened.get("trace_id")
    if not trace_id:
        raise NativeError(f"open_trace returned no trace_id: {opened}")
    trace_info = opened.get("trace_info", {})
    device = int(trace_info.get("main_device_index") or 0)
    time_range = trace_info.get("trace_time_range") or {}
    duration_ns = int(time_range.get("duration_ns") or 0)
    range_selector = {"type": "time_range", "start_ns": 0, "end_ns": duration_ns}

    stall_names: dict[int, str] = {}
    resp = client.call_native(
        "gpu_trace.get_shader_catalog",
        {"trace_id": trace_id, "device_index": device, "query": "stall_reason_types", "limit": 200},
    )
    for rec in resp.get("records", []) or []:
        stall_names[int(rec.get("type_index", -1))] = str(
            rec.get("short_name") or rec.get("name") or rec.get("type_index")
        )

    shader_to_pipeline: dict[int, str] = {}
    resp = client.call_native(
        "gpu_trace.get_shader_catalog",
        {"trace_id": trace_id, "device_index": device, "query": "pipelines", "limit": 500},
    )
    for rec in resp.get("records", []) or []:
        name = str(rec.get("name") or "")
        for shader_index in rec.get("shader_indices", []) or []:
            if name:
                shader_to_pipeline.setdefault(int(shader_index), name)

    resp = client.call_native(
        "gpu_trace.get_shader_catalog",
        {"trace_id": trace_id, "device_index": device, "query": "shaders", "limit": 500},
    )
    shaders = resp.get("records", []) or []

    rows = []
    total_summary = {}
    for shader in shaders:
        shader_index = int(shader.get("shader_index", -1))
        try:
            perf = client.call_native(
                "gpu_trace.get_shader_profile",
                {
                    "trace_id": trace_id,
                    "device_index": device,
                    "kind": "shader",
                    "query": "performance",
                    "shader_index": shader_index,
                    "range_selector": range_selector,
                },
            )
        except NativeError as exc:
            print(f"shader {shader_index}: {exc}", file=sys.stderr)
            continue
        if perf.get("sample_summary"):
            total_summary = perf["sample_summary"]
        data = perf.get("performance") or {}
        stalls = []
        for stall in data.get("stall_reasons", []) or []:
            idx = int(stall.get("type_index", -1))
            stalls.append((stall_names.get(idx, f"type_{idx}"), float(stall.get("percent_of_scope") or 0.0)))
        stalls.sort(key=lambda item: item[1], reverse=True)
        rows.append(
            {
                "shader_index": shader_index,
                "type": shader.get("type"),
                "pipeline": shader_to_pipeline.get(shader_index) or shader.get("main_filename") or shader.get("name"),
                "percent": float(data.get("percent_of_total") or 0.0),
                "samples": int(data.get("sample_count") or 0),
                "stalls": stalls,
            }
        )
    rows.sort(key=lambda row: row["samples"], reverse=True)
    return int(total_summary.get("total_sample_count") or 0), rows


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("traces", nargs="+", type=pathlib.Path)
    parser.add_argument("--url", default="http://127.0.0.1:7662/mcp")
    parser.add_argument("--limit", type=int, default=30)
    parser.add_argument("--json-out", type=pathlib.Path)
    args = parser.parse_args()

    out = {}
    with NgfxNativeClient(url=args.url, timeout=600) as client:
        for trace_path in args.traces:
            total, rows = summarize(client, trace_path)
            out[str(trace_path)] = {"total_samples": total, "rows": rows}
            print(f"\n===== {trace_path.parent.name} total {total} =====")
            for row in rows[: args.limit]:
                stalls = " ".join(f"{name}={pct:.1f}" for name, pct in row["stalls"][:5])
                print(
                    f"{row['samples']:7d} {row['percent']:6.2f}% "
                    f"{str(row['type']):<8} {str(row['pipeline']):<52} {stalls}"
                )
    if args.json_out:
        args.json_out.write_text(json.dumps(out, indent=1))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
