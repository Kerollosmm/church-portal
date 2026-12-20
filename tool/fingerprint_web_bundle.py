#!/usr/bin/env python3
"""Gives main.dart.js / main.dart.wasm / main.dart.mjs content-hashed names.

`flutter build web --release --wasm` writes `main.dart.js`, `main.dart.wasm`,
and `main.dart.mjs` under the same filenames every build. To allow Hosting and
Cloudflare Pages to serve `/main.<hash>.dart.(js|mjs|wasm)` with immutable
caching (`max-age=31536000, immutable`), this script:
- renames `main.dart.js` -> `main.<sha256[:12]>.dart.js` (+ `.map` and
  `//# sourceMappingURL=` update) and rewrites `mainJsPath` in
  `flutter_bootstrap.js`;
- when `main.dart.wasm` exists, renames it -> `main.<sha256[:12]>.dart.wasm`
  (+ `.map` if present, without mutating wasm bytes) and rewrites
  `mainWasmPath` in `flutter_bootstrap.js`;
- when `main.dart.mjs` exists, renames it -> `main.<sha256[:12]>.dart.mjs`
  (+ `.map` and `//# sourceMappingURL=` update if present) and rewrites
  `jsSupportRuntimePath` in `flutter_bootstrap.js`;
- injects or updates `<meta name="app-boot-assets" content='{"js":"...",...}'>`
  in built HTML shells referencing `flutter_bootstrap.js`, and removes any
  stale `<link rel="preload" href="main.*.dart.js" as="script">` tag.

Deferred `main.dart.js_<N>.part.js` chunks are intentionally NOT renamed because
dart2js compiles their exact filenames into `main.dart.js`.

Usage:
    python3 tool/fingerprint_web_bundle.py [build/web]

Idempotent: if the main bundle files were already fingerprinted and
`flutter_bootstrap.js` + HTML meta tags match, re-running is a no-op.
"""

from dataclasses import dataclass
import hashlib
import json
import os
import re
import sys
import tempfile


def _resolve_cli_build_dir(repo_root: str, requested: str | None) -> str:
    default_target = os.path.join(repo_root, 'build', 'web')
    resolved = os.path.realpath(
        os.path.join(repo_root, requested) if requested and not os.path.isabs(requested) else (requested or default_target)
    )
    build_root = os.path.realpath(os.path.join(repo_root, 'build'))
    tmp_root = os.path.realpath(tempfile.gettempdir())
    in_build = resolved == build_root or resolved.startswith(build_root + os.sep)
    in_tmp = resolved == tmp_root or resolved.startswith(tmp_root + os.sep)
    if not in_build and not in_tmp:
        sys.exit(f'CLI build directory must stay inside build/ or temp directory: {resolved}')
    return resolved


def _is_simple_filename(name: str) -> bool:
    if not name or name in ('.', '..'):
        return False
    return '/' not in name and '\\' not in name


def _safe_child(web_dir_real: str, name: str) -> str:
    if not _is_simple_filename(name):
        sys.exit(f'Invalid bundle filename: {name}')
    safe_name = os.path.basename(name)
    root = os.path.realpath(web_dir_real)
    candidate = os.path.realpath(os.path.join(root, safe_name))
    if not candidate.startswith(root + os.sep):
        sys.exit(f'Bundle path escapes build directory: {name}')
    return candidate

@dataclass(frozen=True)
class _AssetSpec:
    key: str
    unhashed: str
    bootstrap_key: str
    is_binary: bool
    required: bool
    hashed_re: re.Pattern[str]
    hashed_or_map_re: re.Pattern[str]
    bootstrap_re: re.Pattern[str]
    source_map_re: re.Pattern[bytes]


def _make_spec(
    key: str,
    unhashed: str,
    bootstrap_key: str,
    *,
    is_binary: bool,
    required: bool,
) -> _AssetSpec:
    escaped = re.escape(unhashed)
    return _AssetSpec(
        key=key,
        unhashed=unhashed,
        bootstrap_key=bootstrap_key,
        is_binary=is_binary,
        required=required,
        hashed_re=re.compile(rf'^main\.[0-9a-f]{{12}}\.dart\.{key}$'),
        hashed_or_map_re=re.compile(rf'^main\.[0-9a-f]{{12}}\.dart\.{key}(?:\.map)?$'),
        bootstrap_re=re.compile(
            rf'''(['"]){bootstrap_key}\1(\s*:\s*)(['"]){escaped}\3'''
        ),
        source_map_re=re.compile(
            rf'(?m)^//# sourceMappingURL={escaped}\.map[ \t\r]*$'.encode('utf-8')
        ),
    )


_ASSET_SPECS = (
    _make_spec('js', 'main.dart.js', 'mainJsPath', is_binary=False, required=True),
    _make_spec('wasm', 'main.dart.wasm', 'mainWasmPath', is_binary=True, required=False),
    _make_spec('mjs', 'main.dart.mjs', 'jsSupportRuntimePath', is_binary=False, required=False),
)

_MAIN_PRELOAD_RE = re.compile(
    r'<link\s+rel="preload"\s+href="main(?:\.[0-9a-f]{12})?\.dart\.js"\s+as="script"[^>]*>\s*\r?\n?'
)
_BOOT_ASSETS_META_RE = re.compile(
    r'<meta\s+name="app-boot-assets"\s+content=(?:"[^"]*"|\'[^\']*\')\s*/?>\s*\r?\n?'
)
_BOOT_PRELOAD_SCRIPT_RE = re.compile(
    r'<script\b[^>]*\bsrc=(?:"boot_preload\.js"|\'boot_preload\.js\')[^>]*>',
    re.IGNORECASE,
)
_HEAD_CLOSE_RE = re.compile(r'</head>', re.IGNORECASE)
_SKIP_HTML_DIRS = {'assets', 'canvaskit'}


def _has_current_boot_assets_meta(html_text: str, tag: str) -> bool:
    if tag not in html_text:
        return False
    if _MAIN_PRELOAD_RE.search(html_text):
        return False
    if len(_BOOT_ASSETS_META_RE.findall(html_text)) != 1:
        return False
    preload_match = _BOOT_PRELOAD_SCRIPT_RE.search(html_text)
    if preload_match is None:
        return True
    return html_text.index(tag) < preload_match.start()


def _upsert_boot_assets_meta(html_text: str, boot_assets: dict[str, str]) -> str:
    """Injects or replaces <meta name="app-boot-assets"> and drops legacy main preload."""
    if 'flutter_bootstrap.js' not in html_text:
        return html_text
    payload = json.dumps(boot_assets, separators=(',', ':'))
    tag = f'<meta name="app-boot-assets" content=\'{payload}\'>'
    if _has_current_boot_assets_meta(html_text, tag):
        return html_text
    cleaned = _MAIN_PRELOAD_RE.sub('', html_text)
    cleaned = _BOOT_ASSETS_META_RE.sub('', cleaned)
    if _BOOT_PRELOAD_SCRIPT_RE.search(cleaned):
        return _BOOT_PRELOAD_SCRIPT_RE.sub(lambda m: f'{tag}\n  {m.group(0)}', cleaned, count=1)
    if _HEAD_CLOSE_RE.search(cleaned):
        return _HEAD_CLOSE_RE.sub(lambda _: f'{tag}</head>', cleaned, count=1)
    return html_text


def _prepare_html_meta(web_dir: str, boot_assets: dict[str, str]) -> None:
    """Updates all built HTML shells referencing flutter_bootstrap.js with boot asset metadata."""
    for root, dirs, files in os.walk(web_dir):
        dirs[:] = [d for d in dirs if d not in _SKIP_HTML_DIRS]
        for fname in files:
            if not fname.endswith('.html'):
                continue
            html_path = os.path.join(root, fname)
            with open(html_path, 'r', encoding='utf-8') as fh:
                content = fh.read()
            updated = _upsert_boot_assets_meta(content, boot_assets)
            if updated != content:
                with open(html_path, 'w', encoding='utf-8', newline='') as fh:
                    fh.write(updated)


def _rewrite_bootstrap(content: str, bootstrap_path: str, spec: _AssetSpec, hashed_name: str) -> str:
    updated, count = spec.bootstrap_re.subn(
        rf'\g<1>{spec.bootstrap_key}\g<1>\g<2>\g<3>{hashed_name}\g<3>',
        content,
    )
    if count == 0:
        if hashed_name in content:
            return content
        sys.exit(f'Could not locate {spec.bootstrap_key}="{spec.unhashed}" in {bootstrap_path}')
    return updated


def _plan_asset(web_dir: str, entries: list[str], spec: _AssetSpec) -> dict | None:
    unhashed_path = _safe_child(web_dir, spec.unhashed)
    if os.path.isfile(unhashed_path):
        with open(unhashed_path, 'rb') as fh:
            raw = fh.read()
        digest = hashlib.sha256(raw).hexdigest()[:12]
        hashed_name = f'main.{digest}.dart.{spec.key}'
        return {
            'spec': spec,
            'action': 'rename',
            'raw': raw,
            'hashed_name': hashed_name,
            'hashed_map': f'{hashed_name}.map',
        }

    hashed = sorted(f for f in entries if spec.hashed_re.match(f))
    if len(hashed) == 1:
        hashed_name = hashed[0]
        expected_map = f'{hashed_name}.map'
        orphan_map = _safe_child(web_dir, f'{spec.unhashed}.map')
        if os.path.isfile(orphan_map):
            sys.exit(f'Found unhashed {spec.unhashed}.map alongside {hashed_name}')
        other_maps = [
            f for f in entries
            if f.endswith('.map') and spec.hashed_or_map_re.match(f) and f != expected_map
        ]
        if other_maps:
            sys.exit(f'Found mismatched {spec.key} map files alongside {hashed_name}: {other_maps}')
        return {
            'spec': spec,
            'action': 'already',
            'hashed_name': hashed_name,
            'hashed_map': expected_map,
        }
    if len(hashed) > 1:
        sys.exit(f'Multiple fingerprinted main.{spec.key} bundles found in {web_dir}: {hashed}')
    if spec.required:
        sys.exit(f'{spec.unhashed} not found in {web_dir}')
    return None


def _drop_stale_hashed(web_dir: str, spec: _AssetSpec, keep: set[str]) -> None:
    for entry in os.listdir(web_dir):
        if spec.hashed_or_map_re.match(entry) and entry not in keep:
            os.remove(_safe_child(web_dir, entry))


def _rewrite_source_map_url(unhashed_path: str, spec: _AssetSpec, raw: bytes, hashed_map: str) -> None:
    rewritten = spec.source_map_re.sub(
        f'//# sourceMappingURL={hashed_map}'.encode('utf-8'),
        raw,
    )
    if rewritten != raw:
        with open(unhashed_path, 'wb') as fh:
            fh.write(rewritten)


def _apply_rename(web_dir: str, plan: dict) -> tuple[str, str]:
    spec: _AssetSpec = plan['spec']
    hashed_name: str = plan['hashed_name']
    hashed_map: str = plan['hashed_map']
    raw: bytes = plan['raw']

    _drop_stale_hashed(web_dir, spec, {hashed_name, hashed_map})

    map_path = _safe_child(web_dir, f'{spec.unhashed}.map')
    has_map = os.path.isfile(map_path)
    if has_map:
        os.replace(map_path, _safe_child(web_dir, hashed_map))

    unhashed_path = _safe_child(web_dir, spec.unhashed)
    if has_map and not spec.is_binary:
        _rewrite_source_map_url(unhashed_path, spec, raw, hashed_map)

    os.replace(unhashed_path, _safe_child(web_dir, hashed_name))
    return (spec.unhashed, hashed_name)


def fingerprint(web_dir: str) -> tuple[str, str] | None:
    """Fingerprints main.dart.js (and optional wasm/mjs), returns JS rename pair or None."""
    web_dir = os.path.realpath(web_dir)
    if not os.path.isdir(web_dir):
        sys.exit(f'Build directory does not exist: {web_dir}')

    entries = os.listdir(web_dir)
    plans = [p for spec in _ASSET_SPECS if (p := _plan_asset(web_dir, entries, spec)) is not None]

    # Validate and prepare flutter_bootstrap.js before mutating any file on disk.
    bootstrap_path = _safe_child(web_dir, 'flutter_bootstrap.js')
    if not os.path.isfile(bootstrap_path):
        sys.exit(f'flutter_bootstrap.js not found in {web_dir}')
    with open(bootstrap_path, 'r', encoding='utf-8') as fh:
        bootstrap_original = fh.read()
    bootstrap_updated = bootstrap_original
    for plan in plans:
        bootstrap_updated = _rewrite_bootstrap(
            bootstrap_updated,
            bootstrap_path,
            plan['spec'],
            plan['hashed_name'],
        )

    renamed: list[tuple[str, str]] = []
    for plan in plans:
        if plan['action'] == 'rename':
            renamed.append(_apply_rename(web_dir, plan))

    if bootstrap_updated != bootstrap_original:
        with open(bootstrap_path, 'w', encoding='utf-8', newline='') as fh:
            fh.write(bootstrap_updated)

    boot_assets = {plan['spec'].key: plan['hashed_name'] for plan in plans}
    _prepare_html_meta(web_dir, boot_assets)
    return renamed[0] if renamed else None


if __name__ == '__main__':
    repo_root = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
    requested = sys.argv[1] if len(sys.argv) > 1 else None
    target = _resolve_cli_build_dir(repo_root, requested)
    res = fingerprint(target)
    if res:
        print(f'{res[0]} -> {res[1]}')
    else:
        print('main web bundle already fingerprinted')
