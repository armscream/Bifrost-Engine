"""Summarize Nsight GPU trace/capture artifacts and diff summaries.

Usage:
  python scripts/ngfx_mcp/trace_summary.py summarize <artifact> [--output out.json] [--markdown out.md]
  python scripts/ngfx_mcp/trace_summary.py diff <baseline.json> <current.json> [--threshold-pct 3]

Summary JSON is intentionally stable machine-readable input for baseline diffing;
Markdown is the compact human report.
"""

from __future__ import annotations

import argparse
import json
import pathlib
import re
import sys
from datetime import datetime, timezone
from typing import Any

from ngfx_client import NgfxClient, NgfxError

SUMMARY_SCHEMA_VERSION = 1

DESIRED_FIELDS: dict[str, list[str]] = {
    "frames": ["id", "index", "presentation_time_ms", "queue"],
    "markers": ["id", "frame.index", "label", "scope", "status"],
    "actions": ["id", "frame.index", "queue", "action.kind", "duration_us"],
    "metrics": [
        "id",
        "frame.index",
        "name",
        "value",
        "unit",
        "range",
        "shader",
        "shader_stage",
        "percent_of_frame",
        "shaderProfiler.dominant_stalls",
    ],
    "shader_profiler": [
        "id",
        "frame.index",
        "range",
        "shader",
        "shaderStage",
        "deviceIndex",
        "shaderIndex",
        "shaderHash",
        "samples",
        "samplePercent",
        "invocations",
        "activeLanesPerWarp",
        "occupancy",
        "warpDivergencePercent",
        "dominantStalls",
        "sourcePath",
        "sourceFocusLine",
    ],
    "queues": ["id", "frame.index", "name", "utilization"],
}


def _num(value: Any) -> float | None:
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, (int, float)):
        return float(value)
    return None


def _fmt_num(value: Any, digits: int = 4) -> str:
    v = _num(value)
    if v is None:
        return "-"
    if v == 0:
        return "0"
    if abs(v) >= 1000 or abs(v) < 0.001:
        return f"{v:.3g}"
    return f"{v:.{digits}f}".rstrip("0").rstrip(".")


def _fmt_pct(value: Any) -> str:
    v = _num(value)
    return "-" if v is None else f"{v:+.2f}%"


def _md_table(headers: list[str], rows: list[list[Any]]) -> list[str]:
    def cell(value: Any) -> str:
        if value is None:
            return "-"
        text = str(value).replace("|", "\\|").replace("\n", " ")
        return text

    lines = ["| " + " | ".join(cell(h) for h in headers) + " |"]
    lines.append("| " + " | ".join("---" for _ in headers) + " |")
    for row in rows:
        lines.append("| " + " | ".join(cell(c) for c in row) + " |")
    return lines


def query_entity(
    client: NgfxClient,
    artifact_id: str,
    entity: str,
    desired_fields: list[str],
    limit: int,
) -> dict[str, Any]:
    schema = client.call_tool("ngfx_get_schema", {"artifactId": artifact_id, "entity": entity})
    fields = [f.get("name", "") for f in schema.get("schema", {}).get("fields", [])]
    select = [name for name in desired_fields if name in fields]
    args: dict[str, Any] = {"artifactId": artifact_id, "from": entity, "limit": limit}
    if select:
        args["select"] = select
    response = client.call_tool("ngfx_query", args)
    columns = list(response.get("columns", []))
    rows: list[dict[str, Any]] = []
    for raw_row in response.get("rows", []):
        if isinstance(raw_row, dict):
            rows.append(raw_row)
        elif isinstance(raw_row, list):
            rows.append({columns[i]: raw_row[i] if i < len(raw_row) else None for i in range(len(columns))})
    row_count = int(response.get("rowCount", len(rows)))
    return {
        "availability": response.get("availability"),
        "row_count": row_count,
        "truncated": row_count > len(rows),
        "rows": rows,
        "notes": response.get("notes", []),
    }


def _marker_metric_map(metric_rows: list[dict[str, Any]]) -> tuple[dict[str, float], dict[str, list[float]]]:
    by_id: dict[str, float] = {}
    by_label: dict[str, list[float]] = {}
    for row in metric_rows:
        row_id = str(row.get("id") or "")
        name = row.get("name")
        is_marker = "/metrics/marker/" in row_id or name == "range.gpu_time_ms"
        if not is_marker:
            continue
        value = _num(row.get("value"))
        if value is None:
            continue
        marker_id = row_id.replace("/metrics/marker/", "/markers/")
        by_id[marker_id] = value
        label = row.get("range")
        if label:
            by_label.setdefault(str(label), []).append(value)
    return by_id, by_label


def _shader_profiler_block(rows: list[dict[str, Any]], availability: Any, row_count: int, truncated: bool) -> dict[str, Any]:
    sampled = [r for r in rows if (_num(r.get("samples")) or 0) > 0]
    occupancy_reported = any(r.get("occupancy") is not None for r in rows)
    if row_count == 0:
        note = "No Shader Profiler rows (supported-empty or unavailable; see entity availability)."
    elif not sampled:
        note = (
            "Shader Profiler rows are present but every row has samples=0; occupancy, "
            "active lanes, divergence, and dominant stalls are omitted by GTAPI. "
            "Do not treat missing values as zero."
        )
    elif not occupancy_reported:
        note = "Shader Profiler rows have samples, but occupancy is omitted for all rows."
    else:
        note = "Shader Profiler rows include sampled performance data."
    return {
        "availability": availability,
        "row_count": row_count,
        "truncated": truncated,
        "sampled_row_count": len(sampled),
        "occupancy_reported": occupancy_reported,
        "note": note,
        "rows": rows,
    }


def build_summary(client: NgfxClient, artifact_path: pathlib.Path, limit: int = 20000) -> dict[str, Any]:
    resolved = artifact_path.resolve()
    open_result = client.call_tool("ngfx_open_artifact", {"path": str(resolved)})
    artifact_info = open_result.get("artifact", {}) if isinstance(open_result, dict) else {}
    artifact_id = artifact_info.get("artifactId")
    if not artifact_id:
        raise NgfxError(f"ngfx_open_artifact did not return an artifactId for {resolved}")

    describe = client.call_tool("ngfx_describe_artifact", {"artifactId": artifact_id})
    summary_meta = describe.get("summary", {})
    counts: dict[str, int] = {k: int(v) for k, v in describe.get("entityCounts", {}).items() if isinstance(v, (int, float))}

    entities: dict[str, dict[str, Any]] = {}
    query_errors: dict[str, str] = {}
    for entity, desired in DESIRED_FIELDS.items():
        if counts.get(entity, 0) <= 0:
            continue
        try:
            entities[entity] = query_entity(client, artifact_id, entity, desired, limit)
        except NgfxError as exc:
            query_errors[entity] = str(exc)

    frames = entities.get("frames", {}).get("rows", [])
    markers_raw = entities.get("markers", {}).get("rows", [])
    actions_raw = entities.get("actions", {}).get("rows", [])
    metrics_raw = entities.get("metrics", {}).get("rows", [])
    queues = entities.get("queues", {}).get("rows", [])

    # Metrics: split frame timing, marker range timings, and hardware counters.
    frame_gpu_ms: float | None = None
    frame_metrics: list[dict[str, Any]] = []
    hardware: dict[str, dict[str, Any]] = {}
    hardware_duplicates: list[str] = []
    marker_by_id, marker_by_label = _marker_metric_map(metrics_raw)

    for row in metrics_raw:
        name = str(row.get("name") or "")
        value = _num(row.get("value"))
        if name == "frame.gpu_time_ms":
            if frame_gpu_ms is None:
                frame_gpu_ms = value
            frame_metrics.append({"name": name, "value": value, "unit": row.get("unit"), "frame_index": row.get("frame.index")})
            continue
        if name.startswith("frame."):
            frame_metrics.append({"name": name, "value": value, "unit": row.get("unit"), "frame_index": row.get("frame.index")})
            continue
        row_id = str(row.get("id") or "")
        if "/metrics/marker/" in row_id or name == "range.gpu_time_ms":
            continue
        if not name:
            continue
        entry = {
            "value": value,
            "unit": row.get("unit"),
            "range": row.get("range"),
            "shader": row.get("shader"),
            "shader_stage": row.get("shader_stage"),
        }
        if name in hardware:
            hardware_duplicates.append(name)
            index = 2
            while f"{name}#{index}" in hardware:
                index += 1
            hardware[f"{name}#{index}"] = {**entry, "name": name}
        else:
            hardware[name] = {**entry, "name": name}

    if frame_gpu_ms is None:
        for frame in frames:
            value = _num(frame.get("presentation_time_ms"))
            if value is not None:
                frame_gpu_ms = value
                break

    markers: list[dict[str, Any]] = []
    for row in markers_raw:
        label = row.get("label")
        marker_id = str(row.get("id") or "")
        gpu_time = marker_by_id.get(marker_id)
        if gpu_time is None and label is not None:
            candidates = marker_by_label.get(str(label), [])
            if len(candidates) == 1:
                gpu_time = candidates[0]
        percent = None
        if gpu_time is not None and frame_gpu_ms and frame_gpu_ms > 0:
            percent = 100.0 * gpu_time / frame_gpu_ms
        markers.append(
            {
                "id": marker_id,
                "label": label,
                "scope": row.get("scope"),
                "frame_index": row.get("frame.index"),
                "gpu_time_ms": gpu_time,
                "percent_of_frame": percent,
            }
        )

    actions_by_kind: dict[str, dict[str, Any]] = {}
    actions_by_queue: dict[str, dict[str, Any]] = {}
    total_action_us = 0.0
    top_actions: list[dict[str, Any]] = []
    for row in actions_raw:
        duration = _num(row.get("duration_us"))
        kind = str(row.get("action.kind") or "unknown")
        queue = str(row.get("queue") or "unknown")
        total_action_us += duration or 0.0
        for mapping, key in ((actions_by_kind, kind), (actions_by_queue, queue)):
            entry = mapping.setdefault(key, {"count": 0, "total_duration_us": 0.0, "max_duration_us": 0.0})
            entry["count"] += 1
            if duration is not None:
                entry["total_duration_us"] += duration
                entry["max_duration_us"] = max(entry["max_duration_us"], duration)
        top_actions.append(
            {
                "id": row.get("id"),
                "queue": row.get("queue"),
                "action_kind": row.get("action.kind"),
                "duration_us": duration,
            }
        )
    top_actions.sort(key=lambda item: item.get("duration_us") or 0.0, reverse=True)

    def _flatten_actions(mapping: dict[str, dict[str, Any]], key_name: str) -> list[dict[str, Any]]:
        items = [{key_name: key, **value} for key, value in mapping.items()]
        items.sort(key=lambda item: item["total_duration_us"], reverse=True)
        return items

    shader_entity = entities.get("shader_profiler", {})
    shader_profiler = _shader_profiler_block(
        shader_entity.get("rows", []),
        shader_entity.get("availability"),
        shader_entity.get("row_count", 0),
        shader_entity.get("truncated", False),
    )

    return {
        "schema_version": SUMMARY_SCHEMA_VERSION,
        "generated_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "artifact": {
            "source_path": str(resolved),
            "artifact_id": artifact_id,
            "name": summary_meta.get("name") or artifact_info.get("name"),
            "artifact_kind": summary_meta.get("artifactKind") or artifact_info.get("artifactKind"),
            "availability": summary_meta.get("availability") or artifact_info.get("availability"),
            "lifecycle_state": summary_meta.get("lifecycleState") or artifact_info.get("lifecycleState"),
            "entity_counts": counts,
            "metadata": describe.get("metadata", {}),
            "notes": summary_meta.get("notes", []),
            "screenshots": len(describe.get("screenshots", [])),
        },
        "frames": frames,
        "frame_gpu_time_ms": frame_gpu_ms,
        "frame_presentation_time_ms": _num(frames[0].get("presentation_time_ms")) if frames else None,
        "frame_metrics": frame_metrics,
        "queues": queues,
        "markers": markers,
        "actions": {
            "row_count": entities.get("actions", {}).get("row_count", len(actions_raw)),
            "truncated": entities.get("actions", {}).get("truncated", False),
            "total_duration_us": total_action_us,
            "by_kind": _flatten_actions(actions_by_kind, "kind"),
            "by_queue": _flatten_actions(actions_by_queue, "queue"),
            "top": top_actions[:30],
        },
        "metrics": {
            "hardware": hardware,
            "hardware_duplicates": hardware_duplicates,
        },
        "shader_profiler": shader_profiler,
        "query_errors": query_errors,
        "sections_skipped_empty": [
            entity for entity in DESIRED_FIELDS if counts.get(entity, 0) == 0
        ],
    }


def render_summary_markdown(summary: dict[str, Any]) -> str:
    artifact = summary.get("artifact", {})
    counts = artifact.get("entity_counts", {})
    lines: list[str] = ["# Nsight GPU artifact summary", ""]
    lines.append(f"- Artifact: `{artifact.get('name')}`")
    lines.append(f"- Kind: `{artifact.get('artifact_kind')}`")
    lines.append(f"- Source: `{artifact.get('source_path')}`")
    availability = artifact.get("availability") or {}
    lines.append(f"- Availability: `{availability.get('available')}` (source={availability.get('source')}, reason={availability.get('reason')})")
    if counts:
        count_text = ", ".join(f"{k}={v}" for k, v in sorted(counts.items()))
        lines.append(f"- Entity counts: {count_text}")
    lines.append(f"- Frame GPU time: {_fmt_num(summary.get('frame_gpu_time_ms'))} ms")
    if summary.get("frame_presentation_time_ms") is not None:
        lines.append(f"- Frame presentation time: {_fmt_num(summary.get('frame_presentation_time_ms'))} ms")
    lines.append("")

    markers = sorted(
        (m for m in summary.get("markers", []) if m.get("gpu_time_ms") is not None),
        key=lambda m: m.get("gpu_time_ms") or 0.0,
        reverse=True,
    )
    lines.append("## Marker GPU timings")
    if markers:
        rows = [
            [m.get("label"), _fmt_num(m.get("gpu_time_ms")), _fmt_num(m.get("percent_of_frame"), 2), m.get("scope")]
            for m in markers[:40]
        ]
        lines.extend(_md_table(["Marker", "GPU ms", "% frame", "Scope"], rows))
        if len(markers) > 40:
            lines.append(f"\nShowing top 40 of {len(markers)} timed markers; full list in JSON.")
    else:
        lines.append("No timed markers found in this artifact.")
    lines.append("")

    actions = summary.get("actions", {})
    lines.append("## Actions")
    lines.append(
        f"- Rows: {actions.get('row_count', 0)}"
        + (" (truncated by query limit)" if actions.get("truncated") else "")
        + f", total duration: {_fmt_num(actions.get('total_duration_us'), 2)} us"
    )
    by_kind = actions.get("by_kind", [])
    if by_kind:
        rows = [
            [k.get("kind"), k.get("count"), _fmt_num(k.get("total_duration_us"), 2), _fmt_num(k.get("max_duration_us"), 2)]
            for k in by_kind[:20]
        ]
        lines.extend(_md_table(["Kind", "Count", "Total us", "Max us"], rows))
    top = actions.get("top", [])
    if top:
        lines.append("")
        lines.append("Top actions:")
        rows = [
            [a.get("action_kind"), a.get("queue"), _fmt_num(a.get("duration_us"), 2)]
            for a in top[:15]
        ]
        lines.extend(_md_table(["Kind", "Queue", "Duration us"], rows))
    lines.append("")

    hardware = summary.get("metrics", {}).get("hardware", {})
    lines.append("## Hardware metrics (headline)")
    percent_rows = []
    notable_rows = []
    notable_re = re.compile(
        r"(warps_active|cta|occupancy|stall|diverg|register|shared|dramc__|lts__|pcie__|rtcore|sm__throughput|gr__cycles|engine_cycles)",
        re.IGNORECASE,
    )
    for name, entry in hardware.items():
        value = _num(entry.get("value"))
        if value is None:
            continue
        unit = entry.get("unit") or ""
        if unit == "percent":
            percent_rows.append((value, name, unit))
        if notable_re.search(name):
            notable_rows.append((value, name, unit))
    if percent_rows:
        percent_rows.sort(key=lambda item: item[0], reverse=True)
        lines.append("Top percent metrics:")
        rows = [[name, _fmt_num(value, 2), unit] for value, name, unit in percent_rows[:20]]
        lines.extend(_md_table(["Metric", "Value", "Unit"], rows))
    elif hardware:
        rows = []
        for name, entry in list(hardware.items())[:20]:
            rows.append([name, _fmt_num(entry.get("value")), entry.get("unit") or ""])
        lines.extend(_md_table(["Metric", "Value", "Unit"], rows))
    if notable_rows:
        notable_rows.sort(key=lambda item: item[0], reverse=True)
        lines.append("")
        lines.append("Notable occupancy/memory/stall-adjacent counters:")
        rows = [[name, _fmt_num(value, 2), unit] for value, name, unit in notable_rows[:20]]
        lines.extend(_md_table(["Metric", "Value", "Unit"], rows))
    if not hardware:
        lines.append("No hardware metric rows found.")
    lines.append("")

    shader = summary.get("shader_profiler", {})
    lines.append("## Shader Profiler")
    lines.append(
        f"- Rows: {shader.get('row_count', 0)}, sampled rows: {shader.get('sampled_row_count', 0)}, "
        f"occupancy reported: {shader.get('occupancy_reported')}"
    )
    lines.append(f"- {shader.get('note', '')}")
    sampled_rows = [r for r in shader.get("rows", []) if (_num(r.get("samples")) or 0) > 0]
    if sampled_rows:
        sampled_rows.sort(key=lambda r: _num(r.get("samples")) or 0.0, reverse=True)
        rows = []
        for r in sampled_rows[:20]:
            stalls = r.get("dominantStalls")
            stalls_text = json.dumps(stalls, separators=(",", ":")) if stalls else "-"
            rows.append(
                [
                    r.get("shader") or "-",
                    r.get("shaderStage") or "-",
                    _fmt_num(r.get("samples"), 2),
                    _fmt_num(r.get("samplePercent"), 2),
                    _fmt_num(r.get("occupancy"), 3),
                    _fmt_num(r.get("activeLanesPerWarp"), 3),
                    _fmt_num(r.get("warpDivergencePercent"), 2),
                    stalls_text,
                ]
            )
        lines.extend(
            _md_table(
                ["Shader", "Stage", "Samples", "Sample %", "Occupancy", "Active lanes", "Warp div %", "Dominant stalls"],
                rows,
            )
        )
    else:
        lines.append("- No sampled shader profiler rows; occupancy/divergence/stalls are unavailable in this trace.")
    lines.append("")

    notes = artifact.get("notes", [])
    if notes:
        lines.append("## Artifact notes")
        for note in notes:
            lines.append(f"- {note}")
        lines.append("")

    errors = summary.get("query_errors", {})
    if errors:
        lines.append("## Query errors")
        for entity, message in errors.items():
            lines.append(f"- `{entity}`: {message}")
        lines.append("")
    return "\n".join(lines)


def summarize_artifact(client: NgfxClient, artifact_path: pathlib.Path, limit: int = 20000) -> dict[str, Any]:
    summary = build_summary(client, artifact_path, limit=limit)
    return summary


def _marker_totals(summary: dict[str, Any]) -> dict[str, dict[str, Any]]:
    totals: dict[str, dict[str, Any]] = {}
    for marker in summary.get("markers", []):
        label = str(marker.get("label") or "(unnamed)")
        entry = totals.setdefault(label, {"count": 0, "gpu_time_ms": 0.0, "max_gpu_time_ms": 0.0, "timed": 0})
        entry["count"] += 1
        value = _num(marker.get("gpu_time_ms"))
        if value is not None:
            entry["gpu_time_ms"] += value
            entry["max_gpu_time_ms"] = max(entry["max_gpu_time_ms"], value)
            entry["timed"] += 1
    return totals


def _actions_by_kind(summary: dict[str, Any]) -> dict[str, dict[str, Any]]:
    result: dict[str, dict[str, Any]] = {}
    for entry in summary.get("actions", {}).get("by_kind", []):
        kind = str(entry.get("kind") or "unknown")
        result[kind] = {
            "count": int(entry.get("count") or 0),
            "total_duration_us": _num(entry.get("total_duration_us")) or 0.0,
            "max_duration_us": _num(entry.get("max_duration_us")) or 0.0,
        }
    return result


def _timing_status(delta: float, delta_pct: float | None, threshold_pct: float, min_abs: float) -> str:
    if abs(delta) <= min_abs:
        return "unchanged"
    if delta_pct is not None and abs(delta_pct) < threshold_pct:
        return "unchanged"
    return "regression" if delta > 0 else "improvement"


def compare_summaries(
    baseline: dict[str, Any],
    current: dict[str, Any],
    threshold_pct: float = 3.0,
    min_ms: float = 0.01,
) -> dict[str, Any]:
    timings: list[dict[str, Any]] = []

    base_frame = _num(baseline.get("frame_gpu_time_ms"))
    cur_frame = _num(current.get("frame_gpu_time_ms"))
    overall: dict[str, Any] = {
        "baseline_frame_gpu_time_ms": base_frame,
        "current_frame_gpu_time_ms": cur_frame,
        "delta_ms": None,
        "delta_pct": None,
        "status": "unavailable",
    }
    if base_frame is not None and cur_frame is not None:
        delta = cur_frame - base_frame
        pct = (delta / base_frame * 100.0) if base_frame > 0 else None
        overall.update({"delta_ms": delta, "delta_pct": pct, "status": _timing_status(delta, pct, threshold_pct, min_ms)})
        timings.append(
            {
                "key": "frame.gpu_time_ms",
                "kind": "frame",
                "baseline_ms": base_frame,
                "current_ms": cur_frame,
                "delta_ms": delta,
                "delta_pct": pct,
                "status": overall["status"],
            }
        )

    base_markers = _marker_totals(baseline)
    cur_markers = _marker_totals(current)
    for label in sorted(set(base_markers) | set(cur_markers)):
        base = base_markers.get(label)
        cur = cur_markers.get(label)
        if base is None or cur is None:
            timings.append(
                {
                    "key": label,
                    "kind": "marker",
                    "baseline_ms": None if base is None else base["gpu_time_ms"],
                    "current_ms": None if cur is None else cur["gpu_time_ms"],
                    "delta_ms": None,
                    "delta_pct": None,
                    "status": "added" if base is None else "removed",
                }
            )
            continue
        if not base["timed"] and not cur["timed"]:
            continue
        delta = cur["gpu_time_ms"] - base["gpu_time_ms"]
        pct = (delta / base["gpu_time_ms"] * 100.0) if base["gpu_time_ms"] > 0 else None
        status = _timing_status(delta, pct, threshold_pct, min_ms)
        if status != "unchanged":
            timings.append(
                {
                    "key": label,
                    "kind": "marker",
                    "baseline_ms": base["gpu_time_ms"],
                    "current_ms": cur["gpu_time_ms"],
                    "delta_ms": delta,
                    "delta_pct": pct,
                    "status": status,
                    "baseline_count": base["count"],
                    "current_count": cur["count"],
                }
            )

    base_actions = _actions_by_kind(baseline)
    cur_actions = _actions_by_kind(current)
    for kind in sorted(set(base_actions) | set(cur_actions)):
        base = base_actions.get(kind)
        cur = cur_actions.get(kind)
        if base is None or cur is None:
            timings.append(
                {
                    "key": kind,
                    "kind": "action_kind",
                    "baseline_us": None if base is None else base["total_duration_us"],
                    "current_us": None if cur is None else cur["total_duration_us"],
                    "delta_us": None,
                    "delta_pct": None,
                    "status": "added" if base is None else "removed",
                }
            )
            continue
        delta = cur["total_duration_us"] - base["total_duration_us"]
        pct = (delta / base["total_duration_us"] * 100.0) if base["total_duration_us"] > 0 else None
        status = _timing_status(delta, pct, threshold_pct, min_ms * 1000.0)
        if status != "unchanged":
            timings.append(
                {
                    "key": kind,
                    "kind": "action_kind",
                    "baseline_us": base["total_duration_us"],
                    "current_us": cur["total_duration_us"],
                    "delta_us": delta,
                    "delta_pct": pct,
                    "status": status,
                    "baseline_count": base["count"],
                    "current_count": cur["count"],
                }
            )

    base_hw = baseline.get("metrics", {}).get("hardware", {})
    cur_hw = current.get("metrics", {}).get("hardware", {})
    hardware_changes: list[dict[str, Any]] = []
    for name in sorted(set(base_hw) | set(cur_hw)):
        base = base_hw.get(name)
        cur = cur_hw.get(name)
        if base is None or cur is None:
            hardware_changes.append(
                {
                    "name": name,
                    "unit": (cur or base or {}).get("unit"),
                    "baseline": None if base is None else _num(base.get("value")),
                    "current": None if cur is None else _num(cur.get("value")),
                    "delta": None,
                    "delta_pct": None,
                    "direction": "added" if base is None else "removed",
                }
            )
            continue
        base_value = _num(base.get("value"))
        cur_value = _num(cur.get("value"))
        if base_value is None or cur_value is None:
            continue
        delta = cur_value - base_value
        pct = (delta / abs(base_value) * 100.0) if base_value != 0 else None
        if abs(delta) == 0:
            continue
        if pct is not None and abs(pct) < threshold_pct:
            continue
        hardware_changes.append(
            {
                "name": name,
                "unit": cur.get("unit") or base.get("unit"),
                "baseline": base_value,
                "current": cur_value,
                "delta": delta,
                "delta_pct": pct,
                "direction": "increased" if delta > 0 else "decreased",
                "baseline_range": base.get("range"),
                "current_range": cur.get("range"),
            }
        )
    hardware_changes.sort(key=lambda item: abs(item.get("delta_pct") or 0.0), reverse=True)

    base_shader = baseline.get("shader_profiler", {})
    cur_shader = current.get("shader_profiler", {})
    shader_diff: dict[str, Any] = {"comparable": False, "note": "", "changes": []}
    if not base_shader.get("sampled_row_count") or not cur_shader.get("sampled_row_count"):
        shader_diff["note"] = (
            "Not comparable: at least one artifact has no sampled Shader Profiler rows "
            "(samples=0 or unavailable)."
        )
    else:
        shader_diff["comparable"] = True

        def _shader_key(row: dict[str, Any]) -> tuple[Any, ...]:
            return (row.get("deviceIndex"), row.get("shaderIndex"), row.get("shader"), row.get("shaderStage"))

        base_rows = {_shader_key(r): r for r in base_shader.get("rows", [])}
        cur_rows = {_shader_key(r): r for r in cur_shader.get("rows", [])}
        for key in sorted(set(base_rows) & set(cur_rows), key=str):
            b = base_rows[key]
            c = cur_rows[key]
            entry: dict[str, Any] = {"key": list(key), "changes": {}}
            for field in ("samples", "samplePercent", "occupancy", "activeLanesPerWarp", "warpDivergencePercent"):
                bv = _num(b.get(field))
                cv = _num(c.get(field))
                if bv is None and cv is None:
                    continue
                if bv != cv:
                    entry["changes"][field] = {"baseline": bv, "current": cv}
            if entry["changes"]:
                shader_diff["changes"].append(entry)

    regressions = [item for item in timings if item.get("status") == "regression"]
    improvements = [item for item in timings if item.get("status") == "improvement"]
    return {
        "schema_version": SUMMARY_SCHEMA_VERSION,
        "threshold_pct": threshold_pct,
        "min_ms": min_ms,
        "baseline": {
            "source_path": baseline.get("artifact", {}).get("source_path"),
            "name": baseline.get("artifact", {}).get("name"),
            "frame_gpu_time_ms": base_frame,
        },
        "current": {
            "source_path": current.get("artifact", {}).get("source_path"),
            "name": current.get("artifact", {}).get("name"),
            "frame_gpu_time_ms": cur_frame,
        },
        "overall": overall,
        "timings": sorted(
            timings,
            key=lambda item: abs(
                item.get("delta_ms")
                if item.get("delta_ms") is not None
                else (item.get("delta_us") or 0.0) / 1000.0
            ),
            reverse=True,
        ),
        "regressions": regressions,
        "improvements": improvements,
        "hardware_changes": hardware_changes,
        "shader_profiler": shader_diff,
    }


def render_diff_markdown(diff: dict[str, Any]) -> str:
    base = diff.get("baseline", {})
    cur = diff.get("current", {})
    overall = diff.get("overall", {})
    lines = ["# Nsight GPU trace baseline diff", ""]
    lines.append(f"- Baseline: `{base.get('source_path')}`")
    lines.append(f"- Current: `{cur.get('source_path')}`")
    lines.append(f"- Threshold: {diff.get('threshold_pct')}% / {diff.get('min_ms')} ms")
    lines.append(
        f"- Frame GPU time: {_fmt_num(overall.get('baseline_frame_gpu_time_ms'))} -> "
        f"{_fmt_num(overall.get('current_frame_gpu_time_ms'))} ms "
        f"({_fmt_num(overall.get('delta_ms'))} ms, {_fmt_pct(overall.get('delta_pct'))}) "
        f"[{overall.get('status')}]"
    )
    lines.append("")

    def _timing_rows(items: list[dict[str, Any]]) -> list[list[Any]]:
        rows = []
        for item in items:
            if "baseline_ms" in item or "current_ms" in item:
                rows.append(
                    [
                        item.get("kind"),
                        item.get("key"),
                        _fmt_num(item.get("baseline_ms")),
                        _fmt_num(item.get("current_ms")),
                        _fmt_num(item.get("delta_ms")),
                        _fmt_pct(item.get("delta_pct")),
                        item.get("status"),
                    ]
                )
            else:
                rows.append(
                    [
                        item.get("kind"),
                        item.get("key"),
                        _fmt_num(item.get("baseline_us"), 2),
                        _fmt_num(item.get("current_us"), 2),
                        _fmt_num(item.get("delta_us"), 2),
                        _fmt_pct(item.get("delta_pct")),
                        item.get("status"),
                    ]
                )
        return rows

    regressions = diff.get("regressions", [])
    lines.append("## Regressions")
    if regressions:
        lines.extend(
            _md_table(
                ["Kind", "Key", "Baseline", "Current", "Delta", "Delta %", "Status"],
                _timing_rows(regressions[:30]),
            )
        )
    else:
        lines.append("No timing regressions above threshold.")
    lines.append("")

    improvements = diff.get("improvements", [])
    lines.append("## Improvements")
    if improvements:
        lines.extend(
            _md_table(
                ["Kind", "Key", "Baseline", "Current", "Delta", "Delta %", "Status"],
                _timing_rows(improvements[:30]),
            )
        )
    else:
        lines.append("No timing improvements above threshold.")
    lines.append("")

    lines.append("## Hardware metric drift")
    hw = diff.get("hardware_changes", [])
    if hw:
        rows = [
            [
                item.get("name"),
                _fmt_num(item.get("baseline"), 3),
                _fmt_num(item.get("current"), 3),
                _fmt_num(item.get("delta"), 3),
                _fmt_pct(item.get("delta_pct")),
                item.get("unit") or "",
                item.get("direction"),
            ]
            for item in hw[:40]
        ]
        lines.extend(_md_table(["Metric", "Baseline", "Current", "Delta", "Delta %", "Unit", "Direction"], rows))
        if len(hw) > 40:
            lines.append(f"\nShowing top 40 of {len(hw)} changed hardware metrics; full list in JSON.")
    else:
        lines.append("No hardware metric changes above threshold.")
    lines.append("")

    shader = diff.get("shader_profiler", {})
    lines.append("## Shader Profiler")
    lines.append(f"- Comparable: {shader.get('comparable')}")
    if shader.get("note"):
        lines.append(f"- {shader.get('note')}")
    for change in shader.get("changes", [])[:20]:
        key = change.get("key")
        fields = ", ".join(
            f"{name}: {vals.get('baseline')} -> {vals.get('current')}"
            for name, vals in change.get("changes", {}).items()
        )
        lines.append(f"- `{key}`: {fields}")
    lines.append("")

    added_removed = [t for t in diff.get("timings", []) if t.get("status") in ("added", "removed")]
    if added_removed:
        lines.append("## Added / removed timings")
        rows = [[t.get("kind"), t.get("key"), t.get("status")] for t in added_removed]
        lines.extend(_md_table(["Kind", "Key", "Status"], rows))
        lines.append("")
    return "\n".join(lines)


def _default_output_paths(artifact: pathlib.Path) -> tuple[pathlib.Path, pathlib.Path]:
    return artifact.with_name(artifact.name + ".summary.json"), artifact.with_name(artifact.name + ".summary.md")


def _summarize_path(artifact: pathlib.Path, args: argparse.Namespace) -> int:
    if not artifact.exists():
        print(f"Artifact not found: {artifact}", file=sys.stderr)
        return 2
    client = NgfxClient(timeout=args.timeout)
    try:
        summary = summarize_artifact(client, artifact, limit=args.limit)
    except NgfxError as exc:
        print(f"Nsight MCP error: {exc}", file=sys.stderr)
        return 1
    json_path = pathlib.Path(args.output).resolve() if args.output else _default_output_paths(artifact)[0]
    md_path = pathlib.Path(args.markdown).resolve() if args.markdown else _default_output_paths(artifact)[1]
    json_path.parent.mkdir(parents=True, exist_ok=True)
    md_path.parent.mkdir(parents=True, exist_ok=True)
    markdown = render_summary_markdown(summary)
    if not args.no_write:
        json_path.write_text(json.dumps(summary, indent=2), encoding="utf-8")
        md_path.write_text(markdown, encoding="utf-8")
    if args.print_markdown:
        print(markdown)
    else:
        print(f"Summary JSON: {json_path}")
        print(f"Summary Markdown: {md_path}")
        print(
            f"Frame GPU { _fmt_num(summary.get('frame_gpu_time_ms')) } ms; "
            f"markers={len(summary.get('markers', []))}, "
            f"actions={summary.get('actions', {}).get('row_count', 0)}, "
            f"hardware_metrics={len(summary.get('metrics', {}).get('hardware', {}))}, "
            f"shader_profiler_rows={summary.get('shader_profiler', {}).get('row_count', 0)} "
            f"(sampled={summary.get('shader_profiler', {}).get('sampled_row_count', 0)})"
        )
    return 0


def cmd_summarize(args: argparse.Namespace) -> int:
    return _summarize_path(pathlib.Path(args.artifact).resolve(), args)


def cmd_latest(args: argparse.Namespace) -> int:
    root = pathlib.Path(args.root).resolve()
    patterns: list[str] = []
    if args.kind in ("trace", "any"):
        patterns.append("*.ngfx-gputrace")
    if args.kind in ("capture", "any"):
        patterns.append("*.ngfx-capture")
    candidates = [p for pat in patterns for p in root.rglob(pat) if p.is_file()] if root.exists() else []
    if not candidates:
        print(f"No matching Nsight artifacts found under {root}", file=sys.stderr)
        return 2
    artifact = max(candidates, key=lambda p: p.stat().st_mtime)
    print(f"Latest artifact: {artifact}")
    return _summarize_path(artifact, args)


def cmd_diff(args: argparse.Namespace) -> int:
    def load(path: str) -> dict[str, Any]:
        return json.loads(pathlib.Path(path).read_text(encoding="utf-8"))

    try:
        baseline = load(args.baseline)
        current = load(args.current)
    except (OSError, json.JSONDecodeError) as exc:
        print(f"Could not read summaries: {exc}", file=sys.stderr)
        return 2
    diff = compare_summaries(baseline, current, threshold_pct=args.threshold_pct, min_ms=args.min_ms)
    markdown = render_diff_markdown(diff)
    if args.output:
        out = pathlib.Path(args.output).resolve()
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps(diff, indent=2), encoding="utf-8")
    if args.markdown:
        md = pathlib.Path(args.markdown).resolve()
        md.parent.mkdir(parents=True, exist_ok=True)
        md.write_text(markdown, encoding="utf-8")
    if args.print_markdown:
        print(markdown)
    else:
        overall = diff.get("overall", {})
        print(
            f"Frame GPU: {_fmt_num(overall.get('baseline_frame_gpu_time_ms'))} -> "
            f"{_fmt_num(overall.get('current_frame_gpu_time_ms'))} ms "
            f"({_fmt_num(overall.get('delta_ms'))} ms, {_fmt_pct(overall.get('delta_pct'))}) "
            f"[{overall.get('status')}]"
        )
        print(
            f"regressions={len(diff.get('regressions', []))}, "
            f"improvements={len(diff.get('improvements', []))}, "
            f"hardware_changes={len(diff.get('hardware_changes', []))}"
        )
        if args.output:
            print(f"Diff JSON: {pathlib.Path(args.output).resolve()}")
        if args.markdown:
            print(f"Diff Markdown: {pathlib.Path(args.markdown).resolve()}")
    if args.fail_on_regression and (diff.get("regressions") or diff.get("overall", {}).get("status") == "regression"):
        return 1
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Summarize Nsight artifacts and diff trace baselines.")
    sub = parser.add_subparsers(dest="command", required=True)

    p_sum = sub.add_parser("summarize", help="Open an artifact and write summary JSON/Markdown.")
    p_sum.add_argument("artifact", help=".ngfx-gputrace or .ngfx-capture path")
    p_sum.add_argument("--output", help="Summary JSON output path")
    p_sum.add_argument("--markdown", help="Summary Markdown output path")
    p_sum.add_argument("--limit", type=int, default=20000, help="Per-entity query row limit")
    p_sum.add_argument("--timeout", type=float, default=300.0, help="MCP request timeout in seconds")
    p_sum.add_argument("--no-write", action="store_true", help="Do not write files")
    p_sum.add_argument("--print-markdown", action="store_true", help="Print Markdown instead of paths")
    p_sum.set_defaults(func=cmd_summarize)

    p_latest = sub.add_parser("latest", help="Summarize the newest artifact under repro_out.")
    p_latest.add_argument("--root", default="repro_out", help="Directory to search recursively")
    p_latest.add_argument("--kind", choices=["trace", "capture", "any"], default="trace")
    p_latest.add_argument("--output", help="Summary JSON output path")
    p_latest.add_argument("--markdown", help="Summary Markdown output path")
    p_latest.add_argument("--limit", type=int, default=20000, help="Per-entity query row limit")
    p_latest.add_argument("--timeout", type=float, default=300.0, help="MCP request timeout in seconds")
    p_latest.add_argument("--no-write", action="store_true", help="Do not write files")
    p_latest.add_argument("--print-markdown", action="store_true", help="Print Markdown instead of paths")
    p_latest.set_defaults(func=cmd_latest)

    p_diff = sub.add_parser("diff", help="Diff two summary JSON files.")
    p_diff.add_argument("baseline", help="Baseline summary JSON")
    p_diff.add_argument("current", help="Current summary JSON")
    p_diff.add_argument("--threshold-pct", type=float, default=3.0, help="Percent threshold")
    p_diff.add_argument("--min-ms", type=float, default=0.01, help="Minimum absolute timing delta (ms)")
    p_diff.add_argument("--output", help="Diff JSON output path")
    p_diff.add_argument("--markdown", help="Diff Markdown output path")
    p_diff.add_argument("--print-markdown", action="store_true", help="Print Markdown instead of summary")
    p_diff.add_argument("--fail-on-regression", action="store_true", help="Exit 1 on timing regression")
    p_diff.set_defaults(func=cmd_diff)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
