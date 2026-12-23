#!/usr/bin/env node
/**
 * Verifies release web bundle size ceilings, deferred chunk isolation,
 * sourcemap mapping purity, and bundled OpenType font integrity (ADR-061).
 *
 * Usage:
 *   node tool/check_web_bundle.mjs [build/web]
 */

import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

export const DEFAULT_MAX_GZIP_BYTES = 1162000; // 1,162,000 bytes (~1.11 MB; measured 1,127,607 B + ~3% headroom)
export const DEFAULT_MIN_PART_COUNT = 6;
export const DEFAULT_MIN_FONT_BYTES = 20 * 1024; // 20 KB

export const DEFAULT_DEFERRED_MODULES = [
  'ui/admin/admin_page.dart',
  'data/admin_repository.dart',
  'ui/admin/admin_strings.dart',
  'ui/pages/about_page.dart',
  'ui/pages/activities_page.dart',
  'ui/pages/assistant_page.dart',
  'ui/pages/category_page.dart',
  'data/app_check_providers.dart',
  'ui/pages/contact_page.dart',
  'ui/pages/custom_page.dart',
  'ui/pages/donations_page.dart',
  'ui/pages/education_page.dart',
  'ui/pages/item_detail_page.dart',
  'ui/pages/mass_schedule_page.dart',
  'ui/pages/news_page.dart',
  'ui/pages/notifications_page.dart',
  'ui/pages/public_services_page.dart',
  'ui/pages/readings_page.dart',
  'ui/pages/search_page.dart',
  'ui/pages/notification_health_page.dart',
  'ui/widgets/apk_install_guide.dart',
  'ui/widgets/app_latest_release_section.dart',
  'ui/widgets/event_card_menu.dart',
  'ui/widgets/image_viewer_dialog.dart',
  'data/web_push_repository.dart',
  'ui/widgets/reminder_sheet.dart',
  'data/error_reporting_sentry.dart',
];

export const DEFAULT_FORBIDDEN_MAIN_SOURCES = [
  'data/latest_10y.dart',
  'ui/widgets/update_banner_io.dart',
  'data/url_image_cache_io.dart',
  'core/connectivity_env_io.dart',
  'core/share_io.dart',
  'connectivity_plus',
  'firebase_auth-',
  'firebase_app_check-',
  'generated_widgets_localizations.dart',
  'generated_date_localizations.dart',
  'generated_cupertino_localizations.dart',
  'firebase_ai',
  'domain/assistant_context.dart',
  'state/notify_providers.dart',
  'workmanager',
  'package_info_plus',
  'sentry_flutter',
  'sentry-',
  'data/synaxarium_source.dart',
  'state/readings_providers.dart',
  'domain/site_search.dart',
  'bottom_sheet.dart',
  'page_view.dart',
  'interactive_viewer.dart',
];

const ALLOWED_WEB_PLUGIN_REGISTRANTS = {
  connectivity_plus: [
    /(?:^|\/)connectivity_plus_platform_interface(?:[-/]|$)/,
    /(?:^|\/)connectivity_plus-[^/]+\/lib\/src\/(?:connectivity_plus_web\.dart|web\/)/,
    /(?:^|\/)connectivity_plus\/src\/(?:connectivity_plus_web\.dart|web\/)/,
  ],
  sentry_flutter: [
    /(?:^|\/)sentry_flutter(?:-[^/]+)?\/(?:lib\/)?sentry_flutter_web\.dart$/,
  ],
  package_info_plus: [
    /(?:^|\/)package_info_plus_platform_interface(?:[-/]|$)/,
    /(?:^|\/)package_info_plus-[^/]+\/lib\/src\/package_info_plus_web\.dart$/,
    /(?:^|\/)package_info_plus\/src\/package_info_plus_web\.dart$/,
  ],
  workmanager: [
    /(?:^|\/)workmanager_platform_interface(?:[-/]|$)/,
    /(?:^|\/)workmanager_web(?:[-/]|$)/,
  ],
};

function isAllowedWebPluginRegistrant(normSource, normTarget) {
  // Flutter's generated web_plugin_registrant.dart registers federated web
  // plugin stubs even when app code defers or stubs out the package. Any app
  // import of the real package entrypoints or SDK sources still fails.
  const patterns = ALLOWED_WEB_PLUGIN_REGISTRANTS[normTarget];
  return Boolean(patterns && patterns.some((re) => re.test(normSource)));
}

const VLQ_TABLE = new Int8Array(128).fill(-1);
for (let i = 0; i < 64; i++) {
  const ch = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'.charCodeAt(i);
  VLQ_TABLE[ch] = i;
}

const MODAL_BOTTOM_SHEET_NAME_RE = /^(?:showModalBottomSheet|ModalBottomSheetRoute|_ModalBottomSheet)(?:\.|$)/;
const MATERIAL_UI_BOTTOM_SHEET_RE = /(?:^|\/)material_ui(?:-[^/]+)?\/lib\/src\/bottom_sheet\.dart$/;

function decodeVlqValue(mappings, state) {
  let val = 0;
  let shift = 0;
  while (state.i < mappings.length) {
    const digit = VLQ_TABLE[mappings.charCodeAt(state.i++)];
    if (digit < 0) return 0;
    val |= (digit & 31) << shift;
    shift += 5;
    if ((digit & 32) === 0) break;
  }
  return val & 1 ? -(val >> 1) : val >> 1;
}

function advanceSegmentNameDelta(mappings, state) {
  let field = 0;
  let nameDelta = null;
  while (state.i < mappings.length) {
    const code = mappings.charCodeAt(state.i);
    if (code === 59 || code === 44) break;
    const delta = decodeVlqValue(mappings, state);
    if (field === 4) nameDelta = delta;
    field++;
  }
  return nameDelta;
}

function collectModalBottomSheetNameIndices(names) {
  const indices = new Set();
  if (!Array.isArray(names)) return indices;
  for (let i = 0; i < names.length; i++) {
    if (typeof names[i] === 'string' && MODAL_BOTTOM_SHEET_NAME_RE.test(names[i])) {
      indices.add(i);
    }
  }
  return indices;
}

function hasMappedModalBottomSheet(mainMap) {
  const mappings = typeof mainMap?.mappings === 'string' ? mainMap.mappings : '';
  const modalIndices = collectModalBottomSheetNameIndices(mainMap?.names);
  if (!mappings || modalIndices.size === 0) return false;
  const state = { i: 0 };
  let nameIdx = 0;
  while (state.i < mappings.length) {
    const code = mappings.charCodeAt(state.i);
    if (code === 59 || code === 44) {
      state.i++;
      continue;
    }
    const delta = advanceSegmentNameDelta(mappings, state);
    if (delta === null) continue;
    nameIdx += delta;
    if (modalIndices.has(nameIdx)) return true;
  }
  return false;
}

function hasDeferredBottomSheetPart(partMaps) {
  return Object.values(partMaps).some((sources) =>
    normalizeSources(sources).some((s) => s.includes('bottom_sheet.dart'))
  );
}

function isAllowedScaffoldBottomSheet(normSource, normTarget, { mainMap, partMaps }) {
  // material_ui's Scaffold references BottomSheet in _maybeBuildPersistentBottomSheet,
  // so dart2js places the base BottomSheet class in main.dart.js whenever any
  // deferred chunk calls showModalBottomSheet. ModalBottomSheetRoute and
  // showModalBottomSheet must still remain isolated in a deferred part chunk
  // with zero VLQ mappings in main.dart.js.map.
  if (normTarget !== 'bottom_sheet.dart') return false;
  if (!MATERIAL_UI_BOTTOM_SHEET_RE.test(normSource)) return false;
  return hasDeferredBottomSheetPart(partMaps) && !hasMappedModalBottomSheet(mainMap);
}

export const DEFAULT_REQUIRED_FONTS = [
  'IBMPlexSansArabic-Regular.ttf',
  'IBMPlexSansArabic-Bold.ttf',
  'Lalezar-Regular.ttf',
  'ArefRuqaa-Bold.ttf',
];

export const DEFAULT_REQUIRED_FONT_FAMILIES = ['Roboto'];

export function resolveCliBuildDir(repoRoot, requested) {
  const buildDir = path.resolve(repoRoot, requested || path.join('build', 'web'));
  const allowedRoot = path.resolve(repoRoot, 'build');
  const relative = path.relative(allowedRoot, buildDir);
  if (relative.startsWith('..') || path.isAbsolute(relative)) {
    throw new Error('CLI build directory must stay inside build/');
  }
  return buildDir;
}

function safeChildPath(baseDir, fileName) {
  if (typeof fileName !== 'string' || !fileName || path.basename(fileName) !== fileName) {
    throw new Error(`Invalid bundle filename: ${fileName}`);
  }
  const root = path.resolve(baseDir);
  const resolved = path.resolve(root, fileName);
  if (!resolved.startsWith(`${root}${path.sep}`)) {
    throw new Error(`Bundle path escapes build directory: ${fileName}`);
  }
  return resolved;
}

function formatBytes(bytes) {
  if (bytes >= 1024 * 1024) {
    return `${bytes.toLocaleString()} B (${(bytes / 1024 / 1024).toFixed(2)} MB)`;
  }
  return `${bytes.toLocaleString()} B (${(bytes / 1024).toFixed(2)} KB)`;
}

function findFontDir(buildDir) {
  const candidate1 = path.join(buildDir, 'assets', 'assets', 'fonts');
  if (fs.existsSync(candidate1)) return candidate1;
  const candidate2 = path.join(buildDir, 'assets', 'fonts');
  if (fs.existsSync(candidate2)) return candidate2;
  return candidate1;
}

function fontManifestFailure(manifestPath, requiredFamilies, reason, errorMessage) {
  return {
    result: { manifestPath, passed: false, families: [] },
    errors: [errorMessage],
    lines: [
      `FontManifest Families (${requiredFamilies.length} required): [FAIL]`,
      `  Manifest Path: ${manifestPath} (${reason})`,
      '',
    ],
  };
}

function isValidManifestFamily(entry) {
  return Boolean(
    entry && typeof entry.family === 'string' && Array.isArray(entry.fonts) && entry.fonts.length > 0
  );
}

function collectManifestFamilyChecks(validFamilies, requiredFamilies) {
  const families = [];
  const errors = [];
  for (const family of requiredFamilies) {
    const present = validFamilies.has(family);
    if (!present) {
      errors.push(
        `FontManifest.json is missing required "${family}" family entry (ADR-126/ADR-128: prevents fonts.gstatic.com ${family} fallback fetch)`
      );
    }
    families.push({ family, passed: present });
  }
  return { families, errors };
}

function mapAssetOwners(entries) {
  const assetOwners = new Map();
  const pairs = entries.flatMap((entry) =>
    entry.fonts
      .map((font) => (typeof font?.asset === 'string' ? font.asset : ''))
      .filter(Boolean)
      .map((asset) => [asset, entry.family])
  );
  for (const [asset, family] of pairs) {
    const owners = assetOwners.get(asset) ?? [];
    owners.push(family);
    assetOwners.set(asset, owners);
  }
  return assetOwners;
}

function findDuplicateFontAssets(entries) {
  const duplicates = [];
  const errors = [];
  for (const [asset, owners] of mapAssetOwners(entries).entries()) {
    if (owners.length <= 1) continue;
    duplicates.push({ asset, families: owners });
    errors.push(
      `FontManifest.json maps font asset "${asset}" across multiple entries (${owners.join(', ')}), causing duplicate downloads (ADR-128)`
    );
  }
  return { duplicates, errors };
}

function readFontManifestArray(manifestPath, requiredFamilies) {
  if (!fs.existsSync(manifestPath)) {
    return {
      failure: fontManifestFailure(
        manifestPath,
        requiredFamilies,
        'missing',
        `FontManifest.json not found: ${manifestPath}`
      ),
    };
  }
  try {
    const parsed = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
    if (!Array.isArray(parsed)) {
      return {
        failure: fontManifestFailure(
          manifestPath,
          requiredFamilies,
          'not an array',
          'FontManifest.json must be a JSON array'
        ),
      };
    }
    return { entries: parsed };
  } catch (e) {
    return {
      failure: fontManifestFailure(
        manifestPath,
        requiredFamilies,
        'invalid JSON',
        `Failed to parse FontManifest.json: ${e.message}`
      ),
    };
  }
}

function verifyFontManifest(buildDir, requiredFamilies) {
  const manifestPath = path.join(buildDir, 'assets', 'FontManifest.json');
  const read = readFontManifestArray(manifestPath, requiredFamilies);
  if (read.failure) return read.failure;

  const entries = read.entries.filter(isValidManifestFamily);
  const validFamilies = new Set(entries.map((e) => e.family));
  const familyCheck = collectManifestFamilyChecks(validFamilies, requiredFamilies);
  const dupeCheck = findDuplicateFontAssets(entries);
  const errors = [...familyCheck.errors, ...dupeCheck.errors];
  const passed = errors.length === 0;
  const result = {
    manifestPath,
    passed,
    families: familyCheck.families,
    duplicateAssets: dupeCheck.duplicates,
  };
  const lines = [
    `FontManifest Families (${requiredFamilies.length} required): [${passed ? 'PASS' : 'FAIL'}]`,
    `  Manifest Path: ${manifestPath}`,
    ...result.families.map((f) => `  - ${f.family.padEnd(32)} [${f.passed ? 'PASS' : 'FAIL'}]`),
    ...result.duplicateAssets.map((d) => `  [DUPE] ${d.asset} -> [${d.families.join(', ')}]`),
    '',
  ];
  return { result, errors, lines };
}

function verifyOpenTypeFonts(buildDir, requiredFonts, minFontBytes) {
  const fontDir = findFontDir(buildDir);
  const fontIntegrity = { fontDir, passed: true, fonts: [] };
  const errors = [];

  if (!fs.existsSync(fontDir)) {
    errors.push(`Font directory not found: ${fontDir}`);
    fontIntegrity.passed = false;
  } else {
    for (const fontName of requiredFonts) {
      const fontPath = path.join(fontDir, fontName);
      if (!fs.existsSync(fontPath)) {
        errors.push(`Required font missing: ${fontName} (searched at ${fontPath})`);
        fontIntegrity.fonts.push({ name: fontName, path: fontPath, size: 0, passed: false, error: 'missing' });
        fontIntegrity.passed = false;
        continue;
      }
      const { size } = fs.statSync(fontPath);
      const passed = size >= minFontBytes;
      if (!passed) {
        errors.push(`Font file truncated: ${fontName} has size ${size} B (< ${minFontBytes} B min)`);
        fontIntegrity.passed = false;
      }
      fontIntegrity.fonts.push({ name: fontName, path: fontPath, size, passed });
    }
  }

  const lines = [
    `OpenType Font Integrity (${requiredFonts.length} fonts checked, minimum ${formatBytes(minFontBytes)}): [${fontIntegrity.passed ? 'PASS' : 'FAIL'}]`,
    `  Font Directory: ${fontDir}`,
    ...fontIntegrity.fonts.map(
      (f) => `  - ${f.name.padEnd(32)} ${formatBytes(f.size).padEnd(20)} [${f.passed ? 'PASS' : 'FAIL'}]`
    ),
    '',
  ];
  return { fontIntegrity, errors, lines };
}

function readJsonSafely(filePath) {
  try {
    return { data: JSON.parse(fs.readFileSync(filePath, 'utf8')), error: null };
  } catch (e) {
    return { data: null, error: e };
  }
}

function verifyMainBundle(buildDir, entries, maxGzipBytes) {
  const mainFiles = entries.filter((f) => /^main(?:\.[0-9a-f]{12})?\.dart\.js$/.test(f)).sort();
  const mainFileName = mainFiles.length === 1 ? mainFiles[0] : 'main.dart.js';
  if (mainFiles.length === 0) {
    return {
      mainFileName,
      mainBundle: null,
      errors: [`main.dart.js (or main.<hash>.dart.js) not found in ${buildDir}`],
      lines: [],
    };
  }
  if (mainFiles.length > 1) {
    return {
      mainFileName,
      mainBundle: null,
      errors: [`Multiple main bundle files found in ${buildDir}: ${mainFiles.join(', ')}`],
      lines: [],
    };
  }

  const mainJsPath = safeChildPath(buildDir, mainFileName);
  const mainBuf = fs.readFileSync(mainJsPath);
  const rawBytes = mainBuf.length;
  const gzipBytes = zlib.gzipSync(mainBuf, { level: 9 }).length;
  const headroomBytes = maxGzipBytes - gzipBytes;
  const passed = gzipBytes <= maxGzipBytes;
  const errors = passed
    ? []
    : [`${mainFileName} gzip -9 size ${gzipBytes.toLocaleString()} B exceeds ceiling of ${maxGzipBytes.toLocaleString()} B by ${(gzipBytes - maxGzipBytes).toLocaleString()} B`];

  const mainBundle = { name: mainFileName, path: mainJsPath, rawBytes, gzipBytes, maxGzipBytes, headroomBytes, passed };
  const lines = [
    'Main Bundle:',
    `  Path:           ${mainJsPath}`,
    `  Raw Size:       ${formatBytes(rawBytes)}`,
    `  Gzip (-9) Size: ${formatBytes(gzipBytes)}`,
    `  Ceiling Budget: ${formatBytes(maxGzipBytes)}`,
    `  Headroom:       ${headroomBytes >= 0 ? '+' : ''}${formatBytes(headroomBytes)} [${passed ? 'PASS' : 'FAIL'}]`,
    '',
  ];
  return { mainFileName, mainBundle, errors, lines };
}

function measureOptionalAsset(buildDir, entries, pattern, label) {
  const matches = entries.filter((f) => pattern.test(f)).sort();
  if (matches.length === 0) return { asset: null, error: null, line: null };
  if (matches.length > 1) {
    return {
      asset: null,
      error: `Multiple ${label} bundle files found in ${buildDir}: ${matches.join(', ')}`,
      line: null,
    };
  }
  const fileName = matches[0];
  const filePath = safeChildPath(buildDir, fileName);
  const buf = fs.readFileSync(filePath);
  const rawBytes = buf.length;
  const gzipBytes = zlib.gzipSync(buf, { level: 9 }).length;
  return {
    asset: { name: fileName, path: filePath, rawBytes, gzipBytes },
    error: null,
    line: `  - ${fileName.padEnd(32)} raw: ${formatBytes(rawBytes).padEnd(20)} gzip: ${formatBytes(gzipBytes)}`,
  };
}

function verifyOptionalWasmBundle(buildDir, entries) {
  const wasm = measureOptionalAsset(buildDir, entries, /^main(?:\.[0-9a-f]{12})?\.dart\.wasm$/, 'Wasm');
  const mjs = measureOptionalAsset(buildDir, entries, /^main(?:\.[0-9a-f]{12})?\.dart\.mjs$/, 'MJS runtime');
  const errors = [wasm.error, mjs.error].filter(Boolean);
  if (!wasm.asset && !mjs.asset && errors.length === 0) {
    return { wasmBundle: null, errors, lines: [] };
  }
  const lines = [
    'Wasm Bundle (optional):',
    ...(wasm.line ? [wasm.line] : []),
    ...(mjs.line ? [mjs.line] : []),
    '',
  ];
  return {
    wasmBundle: {
      wasm: wasm.asset,
      mjs: mjs.asset,
    },
    errors,
    lines,
  };
}

function partNumber(name) {
  return parseInt(name.match(/main\.dart\.js_(\d+)\.part\.js/)?.[1] || '0', 10);
}

function verifyPartFiles(buildDir, entries, minPartCount) {
  const partFileNames = entries
    .filter((f) => /^main\.dart\.js_\d+\.part\.js$/.test(f))
    .sort((a, b) => partNumber(a) - partNumber(b));

  const partFiles = partFileNames.map((pf) => {
    const pBuf = fs.readFileSync(safeChildPath(buildDir, pf));
    return {
      name: pf,
      rawBytes: pBuf.length,
      gzipBytes: zlib.gzipSync(pBuf, { level: 9 }).length,
      hasMap: fs.existsSync(safeChildPath(buildDir, `${pf}.map`)),
    };
  });

  const partCountPassed = partFiles.length >= minPartCount;
  const errors = partCountPassed ? [] : [`Found ${partFiles.length} deferred part chunks, expected at least ${minPartCount}`];
  const lines = [
    `Deferred Part Chunks (${partFiles.length} found, minimum ${minPartCount} required): [${partCountPassed ? 'PASS' : 'FAIL'}]`,
    ...partFiles.map(
      (pf) => `  - ${pf.name.padEnd(24)} raw: ${formatBytes(pf.rawBytes).padEnd(20)} gzip: ${formatBytes(pf.gzipBytes).padEnd(20)} map: ${pf.hasMap ? 'YES' : 'NO'}`
    ),
    '',
  ];
  return { partFiles, partCountPassed, errors, lines };
}

function readPartMaps(buildDir, partFiles) {
  const partMaps = {};
  for (const pf of partFiles) {
    const pMapPath = path.join(buildDir, `${pf.name}.map`);
    if (!fs.existsSync(pMapPath)) continue;
    const { data } = readJsonSafely(pMapPath);
    partMaps[`${pf.name}.map`] = Array.isArray(data?.sources) ? data.sources : [];
  }
  return partMaps;
}

function normalizeSources(sources) {
  return sources.filter((s) => typeof s === 'string').map((s) => s.replace(/\\/g, '/'));
}

function formatModuleReport(deferredIsolation, mainMapName) {
  const lines = [];
  for (const m of deferredIsolation.modules) {
    if (m.passed) {
      lines.push(`  [OK]   ${m.module.padEnd(38)} -> chunk(s): [${m.partChunks.join(', ')}]`);
      continue;
    }
    if (m.leakedInMain) lines.push(`  [LEAK] ${m.module.padEnd(38)} -> FOUND IN ${mainMapName}: ${m.matchesInMain.join(', ')}`);
    if (m.partChunks.length === 0) lines.push(`  [MISS] ${m.module.padEnd(38)} -> NOT FOUND IN ANY PART MAP`);
  }
  return lines;
}

function checkDeferredModules(mainSources, partMaps, deferredModules, mainMapName) {
  const modules = [];
  const leaks = [];
  const missingInParts = [];
  const errors = [];

  for (const mod of deferredModules) {
    const normMod = mod.replace(/\\/g, '/');
    const matchesInMain = mainSources.filter(
      (s) => s.includes(normMod) && !isAllowedWebPluginRegistrant(s, normMod)
    );
    const partChunks = Object.entries(partMaps)
      .filter(([, sources]) => normalizeSources(sources).some((s) => s.includes(normMod)))
      .map(([pMapFile]) => pMapFile);

    if (matchesInMain.length > 0) {
      leaks.push({ module: mod, matches: matchesInMain });
      errors.push(`Deferred module LEAKED into ${mainMapName}: ${mod} (${matchesInMain.join(', ')})`);
    }
    if (partChunks.length === 0) {
      missingInParts.push(mod);
      errors.push(`Deferred module NOT FOUND in any part chunk sourcemap: ${mod}`);
    }
    modules.push({
      module: mod,
      leakedInMain: matchesInMain.length > 0,
      matchesInMain,
      partChunks,
      passed: matchesInMain.length === 0 && partChunks.length > 0,
    });
  }

  return { modules, leaks, missingInParts, errors };
}

function checkForbiddenSources({ mainSources, forbiddenMainSources, mainMapName, mainMap, partMaps }) {
  const forbiddenLeaks = [];
  const errors = [];

  for (const forbidden of forbiddenMainSources) {
    const normForbidden = forbidden.replace(/\\/g, '/');
    const matches = mainSources.filter(
      (s) =>
        s.includes(normForbidden) &&
        !isAllowedWebPluginRegistrant(s, normForbidden) &&
        !isAllowedScaffoldBottomSheet(s, normForbidden, { mainMap, partMaps })
    );
    if (matches.length > 0) {
      forbiddenLeaks.push({ source: forbidden, matches });
      errors.push(`Forbidden source LEAKED into ${mainMapName}: ${forbidden} (${matches.join(', ')})`);
    }
  }

  return { forbiddenLeaks, errors };
}

function readMainMapSources(mainMapPath, mainMapName, buildDir) {
  if (!fs.existsSync(mainMapPath)) {
    return { mainSources: null, mainMap: null, error: `${mainMapName} not found in ${buildDir}` };
  }
  const { data: mainMap, error } = readJsonSafely(mainMapPath);
  if (error) {
    return { mainSources: null, mainMap: null, error: `Failed to parse ${mainMapName}: ${error.message}` };
  }
  const mainSources = Array.isArray(mainMap?.sources) ? normalizeSources(mainMap.sources) : [];
  return { mainSources, mainMap, error: null };
}

function verifyDeferredIsolation({ buildDir, mainFileName, partFiles, deferredModules, forbiddenMainSources }) {
  const mainMapName = `${mainFileName}.map`;
  const mainMapPath = path.join(buildDir, mainMapName);
  const { mainSources, mainMap, error } = readMainMapSources(mainMapPath, mainMapName, buildDir);

  let deferredIsolation = { passed: false, modules: [], leaks: [], missingInParts: [], forbiddenLeaks: [] };
  const errors = error ? [error] : [];

  if (mainSources) {
    const partMaps = readPartMaps(buildDir, partFiles);
    const modRes = checkDeferredModules(mainSources, partMaps, deferredModules, mainMapName);
    const forbidRes = checkForbiddenSources({ mainSources, forbiddenMainSources, mainMapName, mainMap, partMaps });
    errors.push(...modRes.errors, ...forbidRes.errors);
    deferredIsolation = {
      passed: modRes.leaks.length === 0 && modRes.missingInParts.length === 0 && forbidRes.forbiddenLeaks.length === 0,
      modules: modRes.modules,
      leaks: modRes.leaks,
      missingInParts: modRes.missingInParts,
      forbiddenLeaks: forbidRes.forbiddenLeaks,
    };
  }

  const lines = [
    `Deferred Module Isolation (${deferredModules.length} modules tracked): [${deferredIsolation.passed ? 'PASS' : 'FAIL'}]`,
    ...formatModuleReport(deferredIsolation, mainMapName),
    `Forbidden Main-Bundle Sources (${forbiddenMainSources.length} guarded): [${deferredIsolation.forbiddenLeaks.length === 0 ? 'PASS' : 'FAIL'}]`,
    ...deferredIsolation.forbiddenLeaks.map((f) => `  [LEAK] ${f.source.padEnd(38)} -> FOUND IN ${mainMapName}: ${f.matches.join(', ')}`),
    '',
  ];
  return { deferredIsolation, errors, lines };
}

/**
 * Pure verification function.
 * @param {string} buildDir Path to web build directory (e.g. 'build/web')
 * @param {object} [options]
 * @returns {object} verification result
 */
export function checkWebBundle(buildDir, options = {}) {
  const maxGzipBytes = Number(options.maxGzipBytes ?? process.env.MAIN_JS_GZ_MAX ?? DEFAULT_MAX_GZIP_BYTES);
  const minPartCount = Number(options.minPartCount ?? DEFAULT_MIN_PART_COUNT);
  const minFontBytes = Number(options.minFontBytes ?? DEFAULT_MIN_FONT_BYTES);
  const deferredModules = options.deferredModules ?? DEFAULT_DEFERRED_MODULES;
  const forbiddenMainSources = options.forbiddenMainSources ?? DEFAULT_FORBIDDEN_MAIN_SOURCES;
  const requiredFonts = options.requiredFonts ?? DEFAULT_REQUIRED_FONTS;
  const requiredFontFamilies = options.requiredFontFamilies ?? DEFAULT_REQUIRED_FONT_FAMILIES;

  if (!fs.existsSync(buildDir)) {
    const msg = `Build directory does not exist: ${buildDir}`;
    return { success: false, errors: [msg], report: `${msg}\n` };
  }

  const entries = fs.readdirSync(buildDir);
  const mainCheck = verifyMainBundle(buildDir, entries, maxGzipBytes);
  const wasmCheck = verifyOptionalWasmBundle(buildDir, entries);
  const partCheck = verifyPartFiles(buildDir, entries, minPartCount);
  const isolationCheck = verifyDeferredIsolation({
    buildDir,
    mainFileName: mainCheck.mainFileName,
    partFiles: partCheck.partFiles,
    deferredModules,
    forbiddenMainSources,
  });
  const fontCheck = verifyOpenTypeFonts(buildDir, requiredFonts, minFontBytes);
  const manifestCheck = verifyFontManifest(buildDir, requiredFontFamilies);

  const errors = [
    ...mainCheck.errors,
    ...wasmCheck.errors,
    ...partCheck.errors,
    ...isolationCheck.errors,
    ...fontCheck.errors,
    ...manifestCheck.errors,
  ];
  const success = errors.length === 0;
  const lines = [
    '================================================================================',
    '                    WEB BUNDLE & DEFERRED ISOLATION REPORT',
    '================================================================================',
    ...mainCheck.lines,
    ...wasmCheck.lines,
    ...partCheck.lines,
    ...isolationCheck.lines,
    ...fontCheck.lines,
    ...manifestCheck.lines,
    '================================================================================',
    `OVERALL RESULT: ${success ? 'PASS (All bundle checks passed)' : 'FAIL (Issues detected)'}`,
    '================================================================================',
    ...(errors.length > 0 ? ['Failures:', ...errors.map((err) => `  - ❌ ${err}`)] : []),
  ];

  return {
    success,
    mainBundle: mainCheck.mainBundle,
    wasmBundle: wasmCheck.wasmBundle,
    partFiles: partCheck.partFiles,
    partCountPassed: partCheck.partCountPassed,
    minPartCount,
    deferredIsolation: isolationCheck.deferredIsolation,
    fontIntegrity: fontCheck.fontIntegrity,
    fontManifest: manifestCheck.result,
    errors,
    report: lines.join('\n'),
  };
}

// CLI execution
const currentFile = fileURLToPath(import.meta.url);
const invokedFile = process.argv[1] ? path.resolve(process.argv[1]) : '';

if (invokedFile === currentFile) {
  const repoRoot = path.resolve(path.dirname(currentFile), '..');
  const targetDir = resolveCliBuildDir(repoRoot, process.argv[2]);
  const result = checkWebBundle(targetDir);
  console.log(result.report);
  if (!result.success) {
    process.exitCode = 1;
  }
}
