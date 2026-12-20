import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { fileURLToPath } from 'node:url';
import {
  checkWebBundle,
  DEFAULT_DEFERRED_MODULES,
  DEFAULT_FORBIDDEN_MAIN_SOURCES,
  DEFAULT_REQUIRED_FONT_FAMILIES,
  DEFAULT_REQUIRED_FONTS,
  resolveCliBuildDir,
} from './check_web_bundle.mjs';

function createSyntheticBuild(t) {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'bundle-test-'));
  if (t && typeof t.after === 'function') {
    t.after(() => {
      try {
        fs.rmSync(tmpDir, { recursive: true, force: true });
      } catch {
        // ignore cleanup error
      }
    });
  }

  // 1. main.dart.js
  fs.writeFileSync(path.join(tmpDir, 'main.dart.js'), 'console.log("synthetic main bundle");');

  // 2. main.dart.js.map (pure, no deferred modules)
  fs.writeFileSync(
    path.join(tmpDir, 'main.dart.js.map'),
    JSON.stringify({
      version: 3,
      sources: ['../../../lib/main.dart', '../../../lib/ui/pages/home_page.dart'],
      mappings: 'AAAA',
    })
  );

  // 3. 8 part chunks covering the 8 deferred modules
  for (let i = 1; i <= DEFAULT_DEFERRED_MODULES.length; i++) {
    const pf = `main.dart.js_${i}.part.js`;
    fs.writeFileSync(path.join(tmpDir, pf), `console.log("chunk ${i}");`);
    fs.writeFileSync(
      path.join(tmpDir, `${pf}.map`),
      JSON.stringify({
        version: 3,
        sources: [`../../../lib/${DEFAULT_DEFERRED_MODULES[i - 1]}`],
        mappings: 'BBBB',
      })
    );
  }

  // 4. fonts under assets/assets/fonts/
  const fontDir = path.join(tmpDir, 'assets', 'assets', 'fonts');
  fs.mkdirSync(fontDir, { recursive: true });
  const fontData = Buffer.alloc(25 * 1024, 0x5a); // 25 KB > 20 KB
  for (const font of DEFAULT_REQUIRED_FONTS) {
    fs.writeFileSync(path.join(fontDir, font), fontData);
  }

  // 5. assets/FontManifest.json with single deduplicated Roboto entry (ADR-128)
  fs.writeFileSync(
    path.join(tmpDir, 'assets', 'FontManifest.json'),
    JSON.stringify(
      DEFAULT_REQUIRED_FONT_FAMILIES.map((family) => ({
        family,
        fonts: [{ asset: 'assets/fonts/IBMPlexSansArabic-Regular.ttf' }],
      }))
    )
  );

  return tmpDir;
}

function assertForbiddenMainLeaks(t, cases) {
  for (const [source, expected] of cases) {
    const dir = createSyntheticBuild(t);
    const mainMapPath = path.join(dir, 'main.dart.js.map');
    const mainMap = JSON.parse(fs.readFileSync(mainMapPath, 'utf8'));
    mainMap.sources.push(source);
    fs.writeFileSync(mainMapPath, JSON.stringify(mainMap));

    const result = checkWebBundle(dir);
    assert.equal(result.success, false, `Expected failure for ${source}`);
    assert.equal(result.deferredIsolation.passed, false);
    assert.ok(result.errors.some((e) => e.includes(`Forbidden source LEAKED into main.dart.js.map: ${expected}`)));
  }
}

test('checkWebBundle passes for valid synthetic build', (t) => {
  const dir = createSyntheticBuild(t);
  const result = checkWebBundle(dir, {
    maxGzipBytes: 50000,
    minPartCount: 6,
    minFontBytes: 20480,
  });

  assert.equal(result.success, true);
  assert.equal(result.errors.length, 0);
  assert.equal(result.mainBundle.passed, true);
  assert.equal(result.partCountPassed, true);
  assert.equal(result.deferredIsolation.passed, true);
  assert.equal(result.fontIntegrity.passed, true);
  assert.equal(result.fontManifest.passed, true);
});

test('checkWebBundle fails when main.dart.js gzip exceeds budget', (t) => {
  const dir = createSyntheticBuild(t);
  const result = checkWebBundle(dir, {
    maxGzipBytes: 10, // unrealistically low budget
  });

  assert.equal(result.success, false);
  assert.equal(result.mainBundle.passed, false);
  assert.ok(result.errors.some((e) => e.includes('exceeds ceiling')));
});

test('checkWebBundle fails when a deferred module leaks into main.dart.js.map', (t) => {
  const dir = createSyntheticBuild(t);
  const mainMapPath = path.join(dir, 'main.dart.js.map');
  const mainMap = JSON.parse(fs.readFileSync(mainMapPath, 'utf8'));
  mainMap.sources.push('../../../lib/ui/admin/admin_page.dart');
  fs.writeFileSync(mainMapPath, JSON.stringify(mainMap));

  const result = checkWebBundle(dir);

  assert.equal(result.success, false);
  assert.equal(result.deferredIsolation.passed, false);
  assert.equal(result.deferredIsolation.leaks.length, 1);
  assert.equal(result.deferredIsolation.leaks[0].module, 'ui/admin/admin_page.dart');
  assert.ok(result.errors.some((e) => e.includes('LEAKED into main.dart.js.map: ui/admin/admin_page.dart')));
});

test('checkWebBundle fails when deferred part chunk count is below minimum', (t) => {
  const dir = createSyntheticBuild(t);
  // Remove enough part files to drop below minPartCount (leaving 4 < 6)
  for (let i = 5; i <= DEFAULT_DEFERRED_MODULES.length; i++) {
    fs.unlinkSync(path.join(dir, `main.dart.js_${i}.part.js`));
  }

  const result = checkWebBundle(dir, { minPartCount: 6 });

  assert.equal(result.success, false);
  assert.equal(result.partCountPassed, false);
  assert.ok(result.errors.some((e) => e.includes('expected at least 6')));
});

test('checkWebBundle fails when a deferred module is missing from all part chunks', (t) => {
  const dir = createSyntheticBuild(t);
  // Overwrite part map for readings_page so it is nowhere to be found
  const readingsIdx = DEFAULT_DEFERRED_MODULES.indexOf('ui/pages/readings_page.dart') + 1;
  const pMapPath = path.join(dir, `main.dart.js_${readingsIdx}.part.js.map`);
  fs.writeFileSync(pMapPath, JSON.stringify({ version: 3, sources: [], mappings: '' }));

  const result = checkWebBundle(dir);

  assert.equal(result.success, false);
  assert.equal(result.deferredIsolation.passed, false);
  assert.ok(result.deferredIsolation.missingInParts.includes('ui/pages/readings_page.dart'));
  assert.ok(result.errors.some((e) => e.includes('NOT FOUND in any part chunk sourcemap: ui/pages/readings_page.dart')));
});

test('checkWebBundle fails when main.dart.js.map is missing', (t) => {
  const dir = createSyntheticBuild(t);
  fs.unlinkSync(path.join(dir, 'main.dart.js.map'));

  const result = checkWebBundle(dir);

  assert.equal(result.success, false);
  assert.equal(result.deferredIsolation.passed, false);
  assert.ok(result.errors.some((e) => e.includes('main.dart.js.map not found')));
});

test('checkWebBundle fails when main.dart.js.map is malformed JSON', (t) => {
  const dir = createSyntheticBuild(t);
  fs.writeFileSync(path.join(dir, 'main.dart.js.map'), 'NOT_VALID_JSON{');

  const result = checkWebBundle(dir);

  assert.equal(result.success, false);
  assert.equal(result.deferredIsolation.passed, false);
  assert.ok(result.errors.some((e) => e.includes('Failed to parse main.dart.js.map')));
});

test('checkWebBundle fails when a required font file is missing', (t) => {
  const dir = createSyntheticBuild(t);
  const fontPath = path.join(dir, 'assets', 'assets', 'fonts', 'Lalezar-Regular.ttf');
  fs.unlinkSync(fontPath);

  const result = checkWebBundle(dir);

  assert.equal(result.success, false);
  assert.equal(result.fontIntegrity.passed, false);
  assert.ok(result.errors.some((e) => e.includes('Required font missing: Lalezar-Regular.ttf')));
});

test('checkWebBundle fails when a required font file is truncated below minimum size', (t) => {
  const dir = createSyntheticBuild(t);
  const fontPath = path.join(dir, 'assets', 'assets', 'fonts', 'ArefRuqaa-Bold.ttf');
  fs.writeFileSync(fontPath, Buffer.alloc(1024, 0x00)); // 1 KB < 20 KB

  const result = checkWebBundle(dir);

  assert.equal(result.success, false);
  assert.equal(result.fontIntegrity.passed, false);
  assert.ok(result.errors.some((e) => e.includes('Font file truncated: ArefRuqaa-Bold.ttf')));
});

test('checkWebBundle handles null and non-string entries in sourcemap sources without throwing', (t) => {
  const dir = createSyntheticBuild(t);
  const mainMapPath = path.join(dir, 'main.dart.js.map');
  const mainMap = JSON.parse(fs.readFileSync(mainMapPath, 'utf8'));
  mainMap.sources.push(null, undefined, 12345, { bad: true });
  fs.writeFileSync(mainMapPath, JSON.stringify(mainMap));

  const pMapPath = path.join(dir, 'main.dart.js_1.part.js.map');
  const pMap = JSON.parse(fs.readFileSync(pMapPath, 'utf8'));
  pMap.sources.unshift(null, 42);
  fs.writeFileSync(pMapPath, JSON.stringify(pMap));

  const result = checkWebBundle(dir);
  assert.equal(result.success, true);
  assert.equal(result.deferredIsolation.passed, true);
});

test('checkWebBundle fails when a forbidden main source leaks into main.dart.js.map', (t) => {
  for (const forbidden of DEFAULT_FORBIDDEN_MAIN_SOURCES) {
    const dir = createSyntheticBuild(t);
    const mainMapPath = path.join(dir, 'main.dart.js.map');
    const mainMap = JSON.parse(fs.readFileSync(mainMapPath, 'utf8'));
    mainMap.sources.push(`../../../packages/${forbidden}/source.dart`);
    fs.writeFileSync(mainMapPath, JSON.stringify(mainMap));

    const result = checkWebBundle(dir);
    assert.equal(result.success, false, `Expected failure for ${forbidden}`);
    assert.equal(result.deferredIsolation.passed, false);
    assert.ok(result.errors.some((e) => e.includes(`Forbidden source LEAKED into main.dart.js.map: ${forbidden}`)));
  }
});

test('checkWebBundle ignores firebase_auth_web, firebase_app_check_web, connectivity_plus, and sentry_flutter web registrants in main.dart.js.map', (t) => {
  const dir = createSyntheticBuild(t);
  const mainMapPath = path.join(dir, 'main.dart.js.map');
  const mainMap = JSON.parse(fs.readFileSync(mainMapPath, 'utf8'));
  mainMap.sources.push(
    '../../../.pub-cache/hosted/pub.dev/firebase_auth_web-6.3.2/lib/firebase_auth_web.dart',
    '../../../.pub-cache/hosted/pub.dev/firebase_app_check_web-0.3.1+3/lib/firebase_app_check_web.dart',
    '../../../.pub-cache/hosted/pub.dev/connectivity_plus_platform_interface-2.1.0/lib/connectivity_plus_platform_interface.dart',
    '../../../.pub-cache/hosted/pub.dev/connectivity_plus-6.1.5/lib/src/connectivity_plus_web.dart',
    '../../../.pub-cache/hosted/pub.dev/connectivity_plus-6.1.5/lib/src/web/dart_html_connectivity_plugin.dart',
    '../../../.pub-cache/hosted/pub.dev/sentry_flutter-10.3.0/lib/sentry_flutter_web.dart',
  );
  fs.writeFileSync(mainMapPath, JSON.stringify(mainMap));

  const result = checkWebBundle(dir);
  assert.equal(result.success, true);
  assert.equal(result.deferredIsolation.passed, true);
});

test('checkWebBundle fails when connectivity_plus library entrypoint leaks into main.dart.js.map', (t) => {
  const dir = createSyntheticBuild(t);
  const mainMapPath = path.join(dir, 'main.dart.js.map');
  const mainMap = JSON.parse(fs.readFileSync(mainMapPath, 'utf8'));
  mainMap.sources.push(
    '../../../.pub-cache/hosted/pub.dev/connectivity_plus-6.1.5/lib/connectivity_plus.dart',
  );
  fs.writeFileSync(mainMapPath, JSON.stringify(mainMap));

  const result = checkWebBundle(dir);
  assert.equal(result.success, false);
  assert.equal(result.deferredIsolation.passed, false);
  assert.ok(result.errors.some((e) => e.includes('Forbidden source LEAKED into main.dart.js.map: connectivity_plus')));
});

test('checkWebBundle fails when sentry_flutter or sentry library entrypoint leaks into main.dart.js.map', (t) => {
  assertForbiddenMainLeaks(t, [
    ['../../../.pub-cache/hosted/pub.dev/sentry_flutter-10.3.0/lib/sentry_flutter.dart', 'sentry_flutter'],
    ['../../../.pub-cache/hosted/pub.dev/sentry-10.3.0/lib/sentry.dart', 'sentry-'],
  ]);
});

test('checkWebBundle accepts fingerprinted main.<hash>.dart.js and main.<hash>.dart.js.map while keeping .part.js pattern', (t) => {
  const dir = createSyntheticBuild(t);
  fs.renameSync(path.join(dir, 'main.dart.js'), path.join(dir, 'main.0123456789ab.dart.js'));
  fs.renameSync(path.join(dir, 'main.dart.js.map'), path.join(dir, 'main.0123456789ab.dart.js.map'));

  const result = checkWebBundle(dir, {
    maxGzipBytes: 50000,
    minPartCount: 6,
    minFontBytes: 20480,
  });
  assert.equal(result.success, true, result.errors.join('; '));
  assert.equal(result.mainBundle.name, 'main.0123456789ab.dart.js');
});

test('checkWebBundle fails when multiple main bundle files exist', (t) => {
  const dir = createSyntheticBuild(t);
  fs.writeFileSync(path.join(dir, 'main.0123456789ab.dart.js'), 'console.log("stale");');

  const result = checkWebBundle(dir, {
    maxGzipBytes: 50000,
    minPartCount: 6,
    minFontBytes: 20480,
  });
  assert.equal(result.success, false);
  assert.ok(result.errors.some((e) => e.includes('Multiple main bundle files found')));
});

test('checkWebBundle fails when FontManifest.json lacks a populated Roboto family entry', (t) => {
  const cases = [
    [{ family: 'IBMPlexSansArabic', fonts: [{ asset: 'assets/fonts/IBMPlexSansArabic-Regular.ttf' }] }],
    [{ family: 'Roboto', fonts: [] }],
  ];
  for (const entries of cases) {
    const dir = createSyntheticBuild(t);
    fs.writeFileSync(path.join(dir, 'assets', 'FontManifest.json'), JSON.stringify(entries));
    const result = checkWebBundle(dir, {
      maxGzipBytes: 50000,
      minPartCount: 6,
      minFontBytes: 20480,
    });
    assert.equal(result.success, false);
    assert.equal(result.fontManifest.passed, false);
    assert.ok(result.errors.some((e) => e.includes('missing required "Roboto" family entry')));
  }
});

test('checkWebBundle fails when FontManifest.json maps the same font asset to multiple families', (t) => {
  const dir = createSyntheticBuild(t);
  fs.writeFileSync(
    path.join(dir, 'assets', 'FontManifest.json'),
    JSON.stringify([
      {
        family: 'Plex',
        fonts: [{ asset: 'assets/fonts/IBMPlexSansArabic-Regular.ttf' }],
      },
      {
        family: 'Roboto',
        fonts: [{ asset: 'assets/fonts/IBMPlexSansArabic-Regular.ttf' }],
      },
    ])
  );
  const result = checkWebBundle(dir, {
    maxGzipBytes: 50000,
    minPartCount: 6,
    minFontBytes: 20480,
  });
  assert.equal(result.success, false);
  assert.equal(result.fontManifest.passed, false);
  assert.equal(result.fontManifest.duplicateAssets.length, 1);
  assert.ok(result.errors.some((e) => e.includes('causing duplicate downloads')));
});

test('checkWebBundle fails when FontManifest.json is missing or malformed', (t) => {
  const dir = createSyntheticBuild(t);
  const manifestPath = path.join(dir, 'assets', 'FontManifest.json');
  fs.unlinkSync(manifestPath);

  const missingResult = checkWebBundle(dir, {
    maxGzipBytes: 50000,
    minPartCount: 6,
    minFontBytes: 20480,
  });
  assert.equal(missingResult.success, false);
  assert.equal(missingResult.fontManifest.passed, false);
  assert.ok(missingResult.errors.some((e) => e.includes('FontManifest.json not found')));

  fs.writeFileSync(manifestPath, '{broken json');
  const badJsonResult = checkWebBundle(dir, {
    maxGzipBytes: 50000,
    minPartCount: 6,
    minFontBytes: 20480,
  });
  assert.equal(badJsonResult.success, false);
  assert.equal(badJsonResult.fontManifest.passed, false);
  assert.ok(badJsonResult.errors.some((e) => e.includes('Failed to parse FontManifest.json')));
});

test('checkWebBundle allows sentry_flutter, workmanager, and package_info_plus web registrants but catches real leaks', (t) => {
  const dir = createSyntheticBuild(t);
  const mainMapPath = path.join(dir, 'main.dart.js.map');
  const mainMap = JSON.parse(fs.readFileSync(mainMapPath, 'utf8'));
  mainMap.sources.push(
    '/pub-cache/sentry_flutter-10.3.0/lib/sentry_flutter_web.dart',
    '/pub-cache/workmanager_web-0.2.0/lib/workmanager_web.dart',
    '/pub-cache/workmanager_platform_interface-0.10.5/lib/src/workmanager_platform_interface.dart',
    '/pub-cache/package_info_plus-10.2.2/lib/src/package_info_plus_web.dart',
    '/pub-cache/package_info_plus_platform_interface-4.1.0/lib/package_info_platform_interface.dart'
  );
  fs.writeFileSync(mainMapPath, JSON.stringify(mainMap));

  const ok = checkWebBundle(dir, { maxGzipBytes: 50000, minPartCount: 6, minFontBytes: 20480 });
  assert.equal(ok.success, true, ok.errors.join('; '));

  mainMap.sources.push(
    '../../../lib/ui/pages/category_page.dart',
    '/pub-cache/sentry_flutter-10.3.0/lib/sentry_flutter.dart',
    '../../../lib/state/notify_providers.dart',
    '/pub-cache/workmanager-0.9.0/lib/workmanager.dart',
    '/pub-cache/package_info_plus-10.2.2/lib/package_info_plus.dart'
  );
  fs.writeFileSync(mainMapPath, JSON.stringify(mainMap));

  const fail = checkWebBundle(dir, { maxGzipBytes: 50000, minPartCount: 6, minFontBytes: 20480 });
  assert.equal(fail.success, false);
  assert.ok(fail.errors.some((e) => e.includes('LEAKED into main.dart.js.map: ui/pages/category_page.dart')));
  assert.ok(fail.errors.some((e) => e.includes('LEAKED into main.dart.js.map: sentry_flutter')));
  assert.ok(fail.errors.some((e) => e.includes('Forbidden source LEAKED into main.dart.js.map: state/notify_providers.dart')));
  assert.ok(fail.errors.some((e) => e.includes('Forbidden source LEAKED into main.dart.js.map: workmanager')));
  assert.ok(fail.errors.some((e) => e.includes('Forbidden source LEAKED into main.dart.js.map: package_info_plus')));
});

test('checkWebBundle tracks deferred overlay widgets and rejects bottom_sheet, page_view, and interactive_viewer leaks', (t) => {
  assert.ok(DEFAULT_DEFERRED_MODULES.includes('ui/widgets/image_viewer_dialog.dart'));
  assert.ok(DEFAULT_DEFERRED_MODULES.includes('ui/widgets/event_card_menu.dart'));

  assertForbiddenMainLeaks(t, [
    ['../../../flutter/packages/flutter/lib/src/material/bottom_sheet.dart', 'bottom_sheet.dart'],
    ['../../../flutter/packages/flutter/lib/src/widgets/page_view.dart', 'page_view.dart'],
    ['../../../flutter/packages/flutter/lib/src/widgets/interactive_viewer.dart', 'interactive_viewer.dart'],
  ]);
});

test('checkWebBundle allows material_ui Scaffold BottomSheet only when modal bottom sheet stays in part chunks', (t) => {
  const dir = createSyntheticBuild(t);
  const mainMapPath = path.join(dir, 'main.dart.js.map');
  const partMapPath = path.join(dir, 'main.dart.js_1.part.js.map');
  const bottomSheetSrc = '/pub-cache/material_ui-1.9.0/lib/src/bottom_sheet.dart';

  const mainMap = JSON.parse(fs.readFileSync(mainMapPath, 'utf8'));
  mainMap.sources.push(bottomSheetSrc);
  mainMap.names = ['BottomSheet', 'ModalBottomSheetRoute'];
  mainMap.mappings = 'AAAAA'; // maps name index 0 (BottomSheet only)
  fs.writeFileSync(mainMapPath, JSON.stringify(mainMap));

  const partMap = JSON.parse(fs.readFileSync(partMapPath, 'utf8'));
  partMap.sources.push(bottomSheetSrc);
  fs.writeFileSync(partMapPath, JSON.stringify(partMap));

  const ok = checkWebBundle(dir);
  assert.equal(ok.success, true, ok.errors.join('; '));

  mainMap.mappings = 'AAAAC'; // maps name index 1 (ModalBottomSheetRoute) in main.dart.js.map
  fs.writeFileSync(mainMapPath, JSON.stringify(mainMap));
  const leaked = checkWebBundle(dir);
  assert.equal(leaked.success, false);
  assert.ok(leaked.errors.some((e) => e.includes('Forbidden source LEAKED into main.dart.js.map: bottom_sheet.dart')));
});

test('checkWebBundle optionally reports fingerprinted Wasm and MJS sizes without failing JS-only builds', (t) => {
  const jsOnlyDir = createSyntheticBuild(t);
  const jsOnly = checkWebBundle(jsOnlyDir);
  assert.equal(jsOnly.success, true, jsOnly.errors.join('; '));
  assert.equal(jsOnly.wasmBundle, null);

  const wasmDir = createSyntheticBuild(t);
  fs.writeFileSync(path.join(wasmDir, 'main.0123456789ab.dart.wasm'), Buffer.alloc(1200, 0x01));
  fs.writeFileSync(path.join(wasmDir, 'main.fedcba987654.dart.mjs'), 'export default function() {}\n');
  const withWasm = checkWebBundle(wasmDir);
  assert.equal(withWasm.success, true, withWasm.errors.join('; '));
  assert.equal(withWasm.wasmBundle.wasm.name, 'main.0123456789ab.dart.wasm');
  assert.equal(withWasm.wasmBundle.wasm.rawBytes, 1200);
  assert.ok(withWasm.wasmBundle.wasm.gzipBytes > 0);
  assert.equal(withWasm.wasmBundle.mjs.name, 'main.fedcba987654.dart.mjs');
  assert.ok(withWasm.report.includes('Wasm Bundle (optional):'));
  assert.ok(withWasm.report.includes('main.0123456789ab.dart.wasm'));
  assert.ok(withWasm.report.includes('main.fedcba987654.dart.mjs'));
});

test('resolveCliBuildDir keeps CLI path inside build/', () => {
  const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  assert.equal(resolveCliBuildDir(repoRoot, 'build/web'), path.join(repoRoot, 'build', 'web'));
  assert.equal(resolveCliBuildDir(repoRoot, undefined), path.join(repoRoot, 'build', 'web'));
  assert.throws(() => resolveCliBuildDir(repoRoot, '../etc'), /inside build/);
  assert.throws(() => resolveCliBuildDir(repoRoot, '/tmp/outside'), /inside build/);
});
