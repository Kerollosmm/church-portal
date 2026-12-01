import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { patchManifestMinBuild } from './patch_manifest_min_build.mjs';

function makeValidManifest(overrides = {}) {
  return {
    schema: 1,
    version: '1.0.7',
    build: 8,
    minSupportedBuild: 1,
    publishedAt: '2026-12-01T10:00:00.000Z',
    notesAr: 'تحديث إطلاق الكنيسة',
    notesEn: 'Launch release',
    certSha256: '8e51051168246d44a66d11462d326824302a9015761613d993ee7dd2d0b97554',
    apks: {
      'arm64-v8a': {
        url: 'https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.0.7/church-portal-arm64.apk',
        sha256: 'a'.repeat(64),
        size: 18500000,
      },
      'armeabi-v7a': {
        url: 'https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.0.7/church-portal-arm32.apk',
        sha256: 'b'.repeat(64),
        size: 16500000,
      },
    },
    ...overrides,
  };
}

test('patchManifestMinBuild patches 1.0.7+8 from 1 to 8 and preserves manifest fields untouched', () => {
  const input = makeValidManifest();
  const snapshot = structuredClone(input);

  const patched = patchManifestMinBuild(input, 8);

  assert.equal(patched.minSupportedBuild, 8);
  assert.equal(patched.schema, input.schema);
  assert.equal(patched.version, '1.0.7');
  assert.equal(patched.build, 8);
  assert.equal(patched.publishedAt, input.publishedAt);
  assert.equal(patched.notesAr, input.notesAr);
  assert.equal(patched.notesEn, input.notesEn);
  assert.equal(patched.certSha256, input.certSha256);
  assert.deepEqual(patched.apks, input.apks);
  // Does not mutate caller object.
  assert.deepEqual(input, snapshot);
});

test('patchManifestMinBuild rejects out-of-range or non-integer minSupportedBuild', () => {
  const manifest = makeValidManifest();
  for (const bad of [0, -1, 9, 1.5, NaN, '8', null, undefined]) {
    assert.throws(
      () => patchManifestMinBuild(manifest, bad),
      /minSupportedBuild/i,
    );
  }
});

test('patchManifestMinBuild rejects missing or invalid certSha256 and apks', () => {
  assert.throws(
    () => patchManifestMinBuild(makeValidManifest({ certSha256: '' }), 8),
    /certSha256/i,
  );
  assert.throws(
    () => patchManifestMinBuild(makeValidManifest({ certSha256: undefined }), 8),
    /certSha256/i,
  );
  assert.throws(
    () => patchManifestMinBuild(makeValidManifest({ apks: {} }), 8),
    /apks/i,
  );
  assert.throws(
    () => patchManifestMinBuild(makeValidManifest({ apks: null }), 8),
    /apks/i,
  );
  assert.throws(
    () =>
      patchManifestMinBuild(
        makeValidManifest({
          apks: {
            'arm64-v8a': { url: 'https://example.com/app.apk', sha256: '', size: 10 },
          },
        }),
        8,
      ),
    /apks/i,
  );
});

test('CLI patches input file to output file and stdout without mutating other fields', () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'patch-manifest-'));
  try {
    const inPath = path.join(tmpDir, 'version.in.json');
    const outPath = path.join(tmpDir, 'version.out.json');
    const input = makeValidManifest();
    fs.writeFileSync(inPath, JSON.stringify(input, null, 2));

    execFileSync(
      process.execPath,
      ['tool/patch_manifest_min_build.mjs', inPath, '8', outPath],
      { encoding: 'utf8' },
    );

    const written = JSON.parse(fs.readFileSync(outPath, 'utf8'));
    assert.equal(written.minSupportedBuild, 8);
    assert.equal(written.version, input.version);
    assert.equal(written.build, input.build);
    assert.equal(written.certSha256, input.certSha256);
    assert.deepEqual(written.apks, input.apks);

    const stdoutRaw = execFileSync(
      process.execPath,
      ['tool/patch_manifest_min_build.mjs', inPath, '8'],
      { encoding: 'utf8' },
    );
    const printed = JSON.parse(stdoutRaw);
    assert.equal(printed.minSupportedBuild, 8);
    assert.deepEqual(printed.apks, input.apks);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});
