#!/usr/bin/env python3
"""Recompresses web/media/milestones/*.webp in-place to <=960px wide and <=90 KB.

Keeps identical filenames because Firestore milestone documents store their URLs.

Usage:
  python tool/recompress_milestones.py
  python tool/recompress_milestones.py --check
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from io import BytesIO
from pathlib import Path
import sys
from PIL import Image

DEFAULT_DIR = Path(__file__).resolve().parent.parent / "web" / "media" / "milestones"
DEFAULT_MAX_WIDTH = 960
DEFAULT_QUALITY = 72
DEFAULT_TARGET_BYTES = 90 * 1024


@dataclass(frozen=True)
class RecompressConfig:
    max_width: int = DEFAULT_MAX_WIDTH
    quality: int = DEFAULT_QUALITY
    target_bytes: int = DEFAULT_TARGET_BYTES


def _encode_under_budget(work: Image.Image, quality: int, target_bytes: int) -> bytes:
    best = b""
    for q in (quality, max(50, quality - 8), max(45, quality - 16), 48, 42):
        buf = BytesIO()
        work.save(buf, format="WEBP", quality=q, method=6)
        best = buf.getvalue()
        if len(best) <= target_bytes:
            return best
    return best


def recompress_image(
    path: Path,
    config: RecompressConfig | None = None,
    *,
    dry_run: bool = False,
) -> tuple[int, int, tuple[int, int], tuple[int, int], bool]:
    """Recompress a single WebP file if it exceeds max_width or target_bytes."""
    return _recompress_with_config(path, config or RecompressConfig(), dry_run=dry_run)


def _recompress_with_config(
    path: Path,
    cfg: RecompressConfig,
    *,
    dry_run: bool = False,
) -> tuple[int, int, tuple[int, int], tuple[int, int], bool]:
    before_bytes = path.stat().st_size
    with Image.open(path) as img:
        before_size = img.size
        needs_resize = img.width > cfg.max_width
        if not needs_resize and before_bytes <= cfg.target_bytes:
            return before_bytes, before_bytes, before_size, before_size, False

        work = img.convert("RGB") if img.mode not in ("RGB", "RGBA") else img.copy()
        if needs_resize:
            new_height = max(1, round(work.height * (cfg.max_width / work.width)))
            work = work.resize((cfg.max_width, new_height), Image.Resampling.LANCZOS)
        after_size = work.size
        best_bytes = _encode_under_budget(work, cfg.quality, cfg.target_bytes)

    if not needs_resize and len(best_bytes) >= before_bytes:
        return before_bytes, before_bytes, before_size, before_size, False
    if not dry_run:
        path.write_bytes(best_bytes)
    return before_bytes, len(best_bytes), before_size, after_size, True


def check_directory(
    directory: Path,
    *,
    max_width: int = DEFAULT_MAX_WIDTH,
    target_bytes: int = DEFAULT_TARGET_BYTES,
) -> list[str]:
    """Return human-readable violations for any WebP exceeding bounds."""
    violations: list[str] = []
    for path in sorted(directory.glob("*.webp")):
        size_bytes = path.stat().st_size
        with Image.open(path) as img:
            width = img.width
        if width > max_width or size_bytes > target_bytes:
            violations.append(f"{path.name}: {width}px, {size_bytes} bytes")
    return violations


def _run_check(args: argparse.Namespace) -> int:
    violations = check_directory(args.dir, max_width=args.max_width, target_bytes=args.target_bytes)
    if violations:
        for v in violations:
            print(f"FAIL: {v}", file=sys.stderr)
        return 1
    print(f"OK: all *.webp in {args.dir} are <= {args.max_width}px and <= {args.target_bytes} B")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dir", type=Path, default=DEFAULT_DIR)
    parser.add_argument("--max-width", type=int, default=DEFAULT_MAX_WIDTH)
    parser.add_argument("--quality", type=int, default=DEFAULT_QUALITY)
    parser.add_argument("--target-bytes", type=int, default=DEFAULT_TARGET_BYTES)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    if args.check:
        return _run_check(args)

    cfg = RecompressConfig(max_width=args.max_width, quality=args.quality, target_bytes=args.target_bytes)
    for path in sorted(args.dir.glob("*.webp")):
        before, after, b_size, a_size, changed = _recompress_with_config(path, cfg, dry_run=args.dry_run)
        status = "recompressed" if changed else "kept"
        print(f"{path.name}: {status} {b_size}->{a_size}, {before} -> {after} bytes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
