#!/usr/bin/env python3
"""Reads dart2js `--dump-info` (`main.dart.js.info.json`) and prints top 25 packages and libraries."""

from __future__ import annotations

import json
import pathlib
import re
import sys
from collections import defaultdict

_FILE_PREFIX_RE = re.compile(r"^file:///.*?/(?=(?:lib|\.dart_tool)/)")


def _strip_file_prefix(raw: str) -> str:
    return _FILE_PREFIX_RE.sub("app:", raw)


def _normalize_lib_label(entry: dict) -> str:
    canonical = str(entry.get("canonicalUri") or "").strip()
    if canonical:
        return _strip_file_prefix(canonical)
    name = str(entry.get("name") or "").strip()
    return name if name and name != "<unnamed>" else str(entry.get("id") or "<unknown>")


def _package_of(lib_name: str) -> str:
    if lib_name.startswith("dart:"):
        return lib_name
    if lib_name.startswith("app:"):
        return "app"
    return lib_name.partition("/")[0] or "<unknown>"


def _raw_library_items(elements: dict):
    raw = elements.get("library", {})
    if isinstance(raw, dict):
        return raw.values()
    return raw if isinstance(raw, list) else ()


def _iter_libraries(elements: dict) -> list[tuple[str, int]]:
    return [
        (_normalize_lib_label(entry), int(entry.get("size") or 0))
        for entry in _raw_library_items(elements)
        if isinstance(entry, dict) and int(entry.get("size") or 0) > 0
    ]


def aggregate_top_libs(info_path: pathlib.Path, limit: int = 25) -> dict:
    data = json.loads(info_path.read_text(encoding="utf-8"))
    elements = data.get("elements") or {}
    program = data.get("program") or {}
    total_program_bytes = int(program.get("size") or 0)

    libs = _iter_libraries(elements)
    pkg_totals: dict[str, int] = defaultdict(int)
    pkg_counts: dict[str, int] = defaultdict(int)
    for name, size in libs:
        pkg = _package_of(name)
        pkg_totals[pkg] += size
        pkg_counts[pkg] += 1

    sorted_packages = sorted(
        ((pkg, size, pkg_counts[pkg]) for pkg, size in pkg_totals.items()),
        key=lambda row: (-row[1], row[0]),
    )[:limit]
    sorted_libs = sorted(libs, key=lambda row: (-row[1], row[0]))[:limit]

    return {
        "total_program_bytes": total_program_bytes,
        "total_library_bytes": sum(s for _, s in libs),
        "packages": sorted_packages,
        "libraries": sorted_libs,
    }


def format_report(summary: dict, limit: int = 25) -> str:
    total = summary["total_program_bytes"] or summary["total_library_bytes"] or 1
    lines = [
        f"Program size: {summary['total_program_bytes']:,} B (libraries sum: {summary['total_library_bytes']:,} B)",
        "",
        f"Top {limit} packages:",
        "| # | Package | Size (B) | Share | Libs |",
        "|---:|---|---:|---:|---:|",
    ]
    for idx, (pkg, size, count) in enumerate(summary["packages"][:limit], 1):
        lines.append(f"| {idx} | `{pkg}` | {size:,} | {size / total * 100:.1f}% | {count} |")

    lines.extend([
        "",
        f"Top {limit} libraries:",
        "| # | Library | Size (B) | Share |",
        "|---:|---|---:|---:|",
    ])
    for idx, (lib, size) in enumerate(summary["libraries"][:limit], 1):
        lines.append(f"| {idx} | `{lib}` | {size:,} | {size / total * 100:.1f}% |")
    return "\n".join(lines)


def main(argv: list[str]) -> int:
    info_file = pathlib.Path(argv[1] if len(argv) > 1 else "build/web/main.dart.js.info.json")
    limit = int(argv[2]) if len(argv) > 2 else 25
    if not info_file.is_file():
        print(f"Info file not found: {info_file}", file=sys.stderr)
        return 1
    summary = aggregate_top_libs(info_file, limit=limit)
    print(format_report(summary, limit=limit))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
