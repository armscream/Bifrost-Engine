"""Deterministic GPU Trace harness for Bifrost Engine.

Launches a Bifrost build under Nsight Graphics' elevated GPU Trace instrumentation,
waits a fixed warmup, takes one frame, copies the artifact into a stable directory,
summarizes it, and optionally diffs against a baseline summary.

Requires the Nsight Graphics MCP Workflow server to be running elevated:
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/ngfx_mcp/start-ngfx-mcp.ps1 -Elevate

Use manualTrigger (frameCount start-after is not accepted by the provider for this
Vulkan target). Warmup is wall-clock based, so pin the camera/scene in the build
under test or pass an explicit --map/--label when comparing across revisions.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import pathlib
import re
import shutil
import socket
import subprocess
import sys
import time
import uuid
from datetime import datetime, timezone
from typing import Any

from ngfx_client import NgfxClient, NgfxError
from trace_summary import (
    compare_summaries,
    render_diff_markdown,
    render_summary_markdown,
    summarize_artifact,
)

PROFILE_FOLDERS = {
    "Debug": ("Debug", " - Debug.exe"),
    "Editor": ("Editor", " - Editor.exe"),
    "Release": ("Release", ".exe"),
}


def repo_root() -> pathlib.Path:
    return pathlib.Path(__file__).resolve().parents[2]


def sha256_file(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_project_settings(root: pathlib.Path) -> dict[str, str]:
    path = root / "Project" / "config" / "project.toml"
    text = path.read_text(encoding="utf-8", errors="replace")
    values: dict[str, str] = {}
    for key in ("project_name", "startup_map"):
        match = re.search(rf'^\s*{key}\s*=\s*"([^"]*)"', text, re.MULTILINE)
        if match:
            values[key] = match.group(1)
    return values


def resolve_executable(root: pathlib.Path, profile: str, exe_override: str | None) -> pathlib.Path:
    if exe_override:
        return pathlib.Path(exe_override).resolve()
    settings = read_project_settings(root)
    project_name = settings.get("project_name")
    if not project_name:
        raise RuntimeError("Could not read project_name from Project/config/project.toml")
    if profile not in PROFILE_FOLDERS:
        raise RuntimeError(f"Unknown profile: {profile}")
    folder, suffix = PROFILE_FOLDERS[profile]
    return (root / "Project" / "bin" / folder / f"{project_name}{suffix}").resolve()


def run_text(command: list[str], cwd: pathlib.Path | None = None) -> str | None:
    try:
        result = subprocess.run(
            command,
            cwd=cwd,
            capture_output=True,
            text=True,
            timeout=20,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if result.returncode != 0:
        return None
    return result.stdout.strip() or result.stderr.strip() or None


def collect_metadata(
    root: pathlib.Path,
    exe: pathlib.Path,
    profile: str,
    label: str,
    args: list[str],
    env: dict[str, str],
    trace_scope: dict[str, Any],
    warmup_sec: float,
    artifact_path: pathlib.Path,
    trace_result: dict[str, Any],
) -> dict[str, Any]:
    project_toml = root / "Project" / "config" / "project.toml"
    gpu_text = run_text(
        [
            "nvidia-smi",
            "--query-gpu=name,driver_version,memory.total",
            "--format=csv,noheader",
        ]
    )
    gpu = [line.strip() for line in (gpu_text or "").splitlines() if line.strip()]
    commit = run_text(["git", "rev-parse", "HEAD"], cwd=root)
    status = run_text(["git", "status", "--porcelain"], cwd=root)
    dirty = bool(status)
    artifact = trace_result.get("artifact", {}) if isinstance(trace_result, dict) else {}
    return {
        "schema_version": 1,
        "timestamp_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "hostname": socket.gethostname(),
        "profile": profile,
        "label": label,
        "git_commit": commit,
        "git_dirty": dirty,
        "git_status_sha256": hashlib.sha256(status.encode("utf-8")).hexdigest() if status else None,
        "project_toml_sha256": sha256_file(project_toml) if project_toml.exists() else None,
        "executable": str(exe),
        "executable_sha256": sha256_file(exe) if exe.exists() else None,
        "executable_size_bytes": exe.stat().st_size if exe.exists() else None,
        "args": args,
        "env": env,
        "warmup_sec": warmup_sec,
        "trace_scope": trace_scope,
        "gpu": gpu,
        "artifact": {
            "path": str(artifact_path),
            "sha256": sha256_file(artifact_path) if artifact_path.exists() else None,
            "size_bytes": artifact_path.stat().st_size if artifact_path.exists() else None,
            "source_artifact_id": artifact.get("artifactId"),
            "source_path": artifact.get("sourcePath") or artifact.get("sourceDocument"),
            "notes": artifact.get("notes", []),
        },
    }


def parse_env_items(items: list[str]) -> dict[str, str]:
    env: dict[str, str] = {}
    for item in items:
        if "=" not in item:
            raise ValueError(f"--env expects KEY=VALUE, got {item!r}")
        key, value = item.split("=", 1)
        if not key:
            raise ValueError(f"--env key is empty in {item!r}")
        env[key] = value
    return env


def cmd_run(args: argparse.Namespace) -> int:
    root = repo_root()
    profile = args.profile
    settings = read_project_settings(root)
    exe = resolve_executable(root, profile, args.exe)
    if not exe.exists():
        print(f"Executable not found: {exe}. Build with: cd Project && ./rune.exe build {profile.upper()}", file=sys.stderr)
        return 2
    cwd = pathlib.Path(args.cwd).resolve() if args.cwd else exe.parent
    label = args.label or f"{profile.lower()}-{datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S')}"
    out_dir = pathlib.Path(args.out_dir).resolve() if args.out_dir else (root / "repro_out" / "nsight")
    run_dir = out_dir / label
    if run_dir.exists() and not args.force:
        print(f"Output directory exists: {run_dir} (pass --force to overwrite)", file=sys.stderr)
        return 2
    if run_dir.exists() and args.force:
        shutil.rmtree(run_dir)
    run_dir.mkdir(parents=True, exist_ok=True)

    env = parse_env_items(args.env)
    # Release/Editor builds do not compile labels in by default; opt in for traces.
    if profile != "Debug":
        env.setdefault("BF_GPU_DEBUG_LABELS", "1")
    if args.map:
        env["BF_MAP"] = args.map
    if args.map_path:
        env["BF_MAP_PATH"] = args.map_path

    trace_scope: dict[str, Any] = {
        "mode": "frameLimited",
        "startAfter": {"type": "manualTrigger"},
        "limitToFrames": args.frames,
        "maxDurationMs": args.max_duration_ms,
    }

    client = NgfxClient(timeout=args.timeout)
    try:
        client.connect()
    except NgfxError as exc:
        print(f"Nsight MCP unavailable: {exc}", file=sys.stderr)
        return 1

    session_id: str | None = None
    try:
        print(f"Launching {exe} ({profile}) for GPU Trace...")
        launch = client.call_tool(
            "ngfx_launch_session",
            {
                "mode": "launch",
                "activity": "trace",
                "attachPolicy": "auto",
                "exe": str(exe),
                "cwd": str(cwd),
                "args": args.arg,
                "env": env,
                "platform": "windows",
            },
        )
        session_id = launch.get("sessionId") or launch.get("session", {}).get("sessionId")
        if not session_id:
            raise NgfxError(f"launch did not return a sessionId: {launch}")
        print(f"Session {session_id} attached (pid {launch.get('pid')}). Warmup {args.warmup_sec:.1f}s...")
        time.sleep(args.warmup_sec)
        acquisition_id = f"bifrost-{label}"[:120]
        acquisition_id = re.sub(r"[^A-Za-z0-9_-]", "-", acquisition_id).strip("-") or f"bifrost-{uuid.uuid4().hex[:8]}"
        acquisition_id = f"{acquisition_id}-{uuid.uuid4().hex[:6]}"
        print("Taking trace...")
        trace_result = client.call_tool(
            "ngfx_take_gpu_trace",
            {
                "acquisitionId": acquisition_id,
                "sessionId": session_id,
                "traceScope": trace_scope,
                "completionAction": "terminate",
            },
        )
        artifact = trace_result.get("artifact", {}) if isinstance(trace_result, dict) else {}
        source_path = artifact.get("sourcePath") or artifact.get("sourceDocument")
        if not source_path or not pathlib.Path(source_path).exists():
            raise NgfxError(f"Trace result has no readable artifact path: {artifact}")
        destination = run_dir / "trace.ngfx-gputrace"
        shutil.copy2(source_path, destination)
        print(f"Trace copied to {destination} ({destination.stat().st_size} bytes)")

        summary = summarize_artifact(client, destination, limit=args.query_limit)
        summary_json = run_dir / "summary.json"
        summary_md = run_dir / "summary.md"
        summary_json.write_text(json.dumps(summary, indent=2), encoding="utf-8")
        summary_md.write_text(render_summary_markdown(summary), encoding="utf-8")

        metadata = collect_metadata(
            root=root,
            exe=exe,
            profile=profile,
            label=label,
            args=args.arg,
            env=env,
            trace_scope=trace_scope,
            warmup_sec=args.warmup_sec,
            artifact_path=destination,
            trace_result=trace_result,
        )
        metadata["project_startup_map"] = settings.get("startup_map")
        (run_dir / "metadata.json").write_text(json.dumps(metadata, indent=2), encoding="utf-8")

        print(f"Summary: {summary_md}")
        print(
            f"Frame GPU {summary.get('frame_gpu_time_ms')!s} ms; "
            f"markers={len(summary.get('markers', []))}, "
            f"actions={summary.get('actions', {}).get('row_count', 0)}, "
            f"shader_profiler={summary.get('shader_profiler', {}).get('row_count', 0)} "
            f"(sampled={summary.get('shader_profiler', {}).get('sampled_row_count', 0)})"
        )

        if args.baseline:
            baseline_path = pathlib.Path(args.baseline).resolve()
            if not baseline_path.exists():
                raise RuntimeError(f"Baseline summary not found: {baseline_path}")
            baseline = json.loads(baseline_path.read_text(encoding="utf-8"))
            diff = compare_summaries(
                baseline,
                summary,
                threshold_pct=args.threshold_pct,
                min_ms=args.min_ms,
            )
            (run_dir / "diff.json").write_text(json.dumps(diff, indent=2), encoding="utf-8")
            (run_dir / "diff.md").write_text(render_diff_markdown(diff), encoding="utf-8")
            overall = diff.get("overall", {})
            print(
                f"Baseline diff: frame GPU {overall.get('baseline_frame_gpu_time_ms')} -> "
                f"{overall.get('current_frame_gpu_time_ms')} ms "
                f"(delta {overall.get('delta_ms')} ms, {overall.get('delta_pct')}%), "
                f"regressions={len(diff.get('regressions', []))}, "
                f"hardware_changes={len(diff.get('hardware_changes', []))}"
            )
            print(f"Diff: {run_dir / 'diff.md'}")
            if args.fail_on_regression and (
                diff.get("regressions") or overall.get("status") == "regression"
            ):
                return 1
        return 0
    except NgfxError as exc:
        print(f"Nsight MCP error: {exc}", file=sys.stderr)
        print(
            "If this was a GPU Trace failure, confirm the server is elevated "
            "(scripts/ngfx_mcp/start-ngfx-mcp.ps1 -Elevate) and that no other capture is running.",
            file=sys.stderr,
        )
        if session_id:
            try:
                client.call_tool("ngfx_terminate_session", {"sessionId": session_id, "force": True})
            except NgfxError:
                pass
        return 1
    except Exception as exc:
        print(f"Trace harness failed: {exc}", file=sys.stderr)
        if session_id:
            try:
                client.call_tool("ngfx_terminate_session", {"sessionId": session_id, "force": True})
            except NgfxError:
                pass
        return 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run a deterministic Bifrost GPU Trace via Nsight MCP.")
    parser.add_argument("--profile", choices=sorted(PROFILE_FOLDERS), default="Debug")
    parser.add_argument("--exe", help="Override executable path")
    parser.add_argument("--cwd", help="Override working directory (default: executable directory)")
    parser.add_argument("--map", help="Set BF_MAP (e.g. Ccdemo)")
    parser.add_argument("--map-path", help="Set BF_MAP_PATH to a .bmap file")
    parser.add_argument("--arg", action="append", default=[], help="Extra target argument (repeatable)")
    parser.add_argument("--env", action="append", default=[], help="Extra target env KEY=VALUE (repeatable)")
    parser.add_argument("--label", help="Run label / subdirectory under --out-dir")
    parser.add_argument("--out-dir", default="repro_out/nsight", help="Base output directory")
    parser.add_argument("--force", action="store_true", help="Overwrite an existing run directory")
    parser.add_argument("--warmup-sec", type=float, default=5.0, help="Seconds to wait after launch before trace")
    parser.add_argument("--frames", type=int, default=1, help="Frames to capture (limitToFrames)")
    parser.add_argument("--max-duration-ms", type=int, default=1000, help="Trace maxDurationMs")
    parser.add_argument("--timeout", type=float, default=300.0, help="MCP request timeout (seconds)")
    parser.add_argument("--query-limit", type=int, default=20000, help="Per-entity summary query limit")
    parser.add_argument("--baseline", help="Baseline summary.json to diff against")
    parser.add_argument("--threshold-pct", type=float, default=3.0)
    parser.add_argument("--min-ms", type=float, default=0.01)
    parser.add_argument("--fail-on-regression", action="store_true")
    args = parser.parse_args(argv)
    return cmd_run(args)


if __name__ == "__main__":
    raise SystemExit(main())
