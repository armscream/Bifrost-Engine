"""Open and summarize an Nsight Aftermath .nv-gpudmp through Workflow MCP.

Examples:
  python scripts/ngfx_mcp/aftermath_report.py Project/bin/Debug/aftermath_dumps/bf_crash_1.nv-gpudmp --print-markdown
  python scripts/ngfx_mcp/aftermath_report.py --latest
"""

from __future__ import annotations

import argparse
import json
import pathlib
import sys
from datetime import datetime, timezone
from typing import Any

from ngfx_client import NgfxClient, NgfxError
from trace_harness import repo_root

AFTERMATH_ENTITIES = [
    "crash_summary",
    "page_faults",
    "shader_faults",
    "crash_markers",
    "diagnostic_checkpoints",
    "shader_debug_info",
    "resource_accesses",
    "aftermath_open_results",
]


def find_latest_dump(root: pathlib.Path) -> pathlib.Path | None:
    candidates: list[pathlib.Path] = []
    for base in (root / "repro_out", root / "Project" / "bin"):
        if not base.exists():
            continue
        candidates.extend(p for p in base.rglob("*.nv-gpudmp") if p.is_file())
    if not candidates:
        return None
    return max(candidates, key=lambda p: p.stat().st_mtime).resolve()


def _query_entity(client: NgfxClient, artifact_id: str, entity: str, limit: int) -> dict[str, Any]:
    schema = client.call_tool("ngfx_get_schema", {"artifactId": artifact_id, "entity": entity})
    fields = [f.get("name", "") for f in schema.get("schema", {}).get("fields", []) if f.get("name")]
    if not fields:
        fields = None
    args: dict[str, Any] = {"artifactId": artifact_id, "from": entity, "limit": limit}
    if fields:
        args["select"] = fields
    response = client.call_tool("ngfx_query", args)
    columns = list(response.get("columns", []))
    rows: list[dict[str, Any]] = []
    for raw in response.get("rows", []):
        if isinstance(raw, dict):
            rows.append(raw)
        elif isinstance(raw, list):
            rows.append({columns[i]: raw[i] if i < len(raw) else None for i in range(len(columns))})
    return {
        "availability": response.get("availability"),
        "row_count": int(response.get("rowCount", len(rows))),
        "rows": rows,
        "columns": columns,
        "notes": response.get("notes", []),
    }


def _md_table(headers: list[str], rows: list[list[Any]]) -> list[str]:
    def cell(v: Any) -> str:
        if v is None:
            return "-"
        return str(v).replace("|", "\\|").replace("\n", " ")

    lines = ["| " + " | ".join(cell(h) for h in headers) + " |"]
    lines.append("| " + " | ".join("---" for _ in headers) + " |")
    for row in rows:
        lines.append("| " + " | ".join(cell(c) for c in row) + " |")
    return lines


def _render_markdown(summary: dict[str, Any]) -> str:
    artifact = summary.get("artifact", {})
    sections = summary.get("sections", {})
    lines = ["# Nsight Aftermath GPU crash report", ""]
    lines.append(f"- Dump: `{summary.get('dump_path')}`")
    lines.append(f"- Artifact: `{artifact.get('artifactId')}`")
    lines.append(f"- Open status: `{summary.get('open_status')}`")
    lines.append(f"- Search paths: shader debug info `{summary.get('shader_debug_info_search_paths')}`")
    lines.append("")

    crash = sections.get("crash_summary", {}).get("rows", [])
    lines.append("## Crash summary")
    if crash:
        row = crash[0]
        for key in (
            "graphicsApi",
            "exceptionType",
            "faultType",
            "deviceState",
            "lastMarker",
            "shader",
            "resource",
            "fingerprint.hash",
            "fingerprint.quality",
        ):
            if row.get(key) is not None:
                lines.append(f"- {key}: `{row.get(key)}`")
    else:
        lines.append("No crash summary rows.")
    lines.append("")

    for entity, title in (
        ("page_faults", "Page faults"),
        ("shader_faults", "Shader faults"),
        ("crash_markers", "Crash markers"),
        ("diagnostic_checkpoints", "Diagnostic checkpoints"),
        ("shader_debug_info", "Shader debug info"),
        ("resource_accesses", "Resource accesses"),
    ):
        section = sections.get(entity, {})
        rows = section.get("rows", [])
        if not rows and section.get("row_count", 0) == 0:
            continue
        lines.append(f"## {title}")
        columns = section.get("columns") or []
        if rows:
            # Prefer a readable subset, then append any remaining non-null fields.
            preferred = [
                c
                for c in columns
                if c not in ("id",)
            ]
            shown = [c for c in preferred if any(r.get(c) is not None for r in rows)]
            if not shown:
                shown = columns
            lines.extend(_md_table(shown, [[r.get(c) for c in shown] for r in rows]))
        lines.append("")

    open_rows = sections.get("aftermath_open_results", {}).get("rows", [])
    if open_rows:
        first = open_rows[0]
        available = first.get("availableSections")
        if available:
            lines.append("## Available sections")
            lines.append(f"- {available}")
            lines.append("")
    return "\n".join(lines)


def build_report(client: NgfxClient, dump_path: pathlib.Path, limit: int = 500) -> dict[str, Any]:
    dump_path = dump_path.resolve()
    status = client.call_tool("ngfx_get_aftermath_status", {})
    opened = client.call_tool(
        "ngfx_open_aftermath_dump",
        {
            "dumpPath": str(dump_path),
            "openInNsightGraphics": False,
            "shaderDebugInfoSearchPaths": [str(dump_path.parent)],
            "shaderBinarySearchPaths": [str(dump_path.parent)],
            "shaderSourceSearchPaths": [],
        },
    )
    artifact = opened.get("artifact", {}) if isinstance(opened, dict) else {}
    artifact_id = artifact.get("artifactId")
    if not artifact_id:
        raise NgfxError(f"ngfx_open_aftermath_dump returned no artifactId: {opened}")

    describe = client.call_tool("ngfx_describe_artifact", {"artifactId": artifact_id})
    counts = describe.get("entityCounts", {})
    sections: dict[str, Any] = {}
    query_errors: dict[str, str] = {}
    for entity in AFTERMATH_ENTITIES:
        if entity != "aftermath_open_results" and counts.get(entity, 0) <= 0:
            continue
        try:
            sections[entity] = _query_entity(client, artifact_id, entity, limit)
        except NgfxError as exc:
            query_errors[entity] = str(exc)

    return {
        "schema_version": 1,
        "generated_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "dump_path": str(dump_path),
        "open_status": opened.get("inspectionState") if isinstance(opened, dict) else None,
        "open_notes": opened.get("notes", []) if isinstance(opened, dict) else [],
        "shader_debug_info_search_paths": (
            opened.get("searchPaths", {}).get("shaderDebugInfo", []) if isinstance(opened, dict) else []
        ),
        "aftermath_status": status,
        "artifact": {
            "artifactId": artifact_id,
            "name": artifact.get("name"),
            "artifactKind": artifact.get("artifactKind"),
            "availability": artifact.get("availability"),
            "notes": artifact.get("notes", []),
        },
        "entity_counts": counts,
        "sections": sections,
        "query_errors": query_errors,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Summarize an Nsight Aftermath GPU crash dump via Workflow MCP.")
    parser.add_argument("dump", nargs="?", help=".nv-gpudmp path")
    parser.add_argument("--latest", action="store_true", help="Use newest .nv-gpudmp under repro_out/Project bin")
    parser.add_argument("--output", help="Report JSON path")
    parser.add_argument("--markdown", help="Report Markdown path")
    parser.add_argument("--limit", type=int, default=500)
    parser.add_argument("--timeout", type=float, default=180.0)
    parser.add_argument("--print-markdown", action="store_true")
    args = parser.parse_args(argv)

    root = repo_root()
    if args.latest or not args.dump:
        dump = find_latest_dump(root)
        if dump is None:
            print("No .nv-gpudmp found under repro_out or Project/bin", file=sys.stderr)
            return 2
    else:
        dump = pathlib.Path(args.dump).resolve()
    if not dump.exists():
        print(f"Dump not found: {dump}", file=sys.stderr)
        return 2

    client = NgfxClient(timeout=args.timeout)
    try:
        client.connect()
        report = build_report(client, dump, limit=args.limit)
    except NgfxError as exc:
        print(f"Aftermath report failed: {exc}", file=sys.stderr)
        return 1

    markdown = _render_markdown(report)
    out_json = pathlib.Path(args.output).resolve() if args.output else dump.with_name(dump.name + ".aftermath.json")
    out_md = pathlib.Path(args.markdown).resolve() if args.markdown else dump.with_name(dump.name + ".aftermath.md")
    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_md.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(json.dumps(report, indent=2), encoding="utf-8")
    out_md.write_text(markdown, encoding="utf-8")
    if args.print_markdown:
        print(markdown)
    else:
        crash = report.get("sections", {}).get("crash_summary", {}).get("rows", [])
        print(f"Dump: {dump}")
        print(f"Report JSON: {out_json}")
        print(f"Report Markdown: {out_md}")
        if crash:
            row = crash[0]
            print(
                f"Crash: api={row.get('graphicsApi')} exception={row.get('exceptionType')} "
                f"fault={row.get('faultType')}"
            )
        print(
            "Sections: "
            + ", ".join(f"{name}={info.get('row_count', 0)}" for name, info in report.get("sections", {}).items())
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
