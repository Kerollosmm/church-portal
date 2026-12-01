#!/usr/bin/env node
/**
 * Patches `minSupportedBuild` in an existing Android `version.json` manifest
 * without rebuilding APKs or altering `version`, `build`, `certSha256`, or `apks`.
 *
 * Usage:
 *   node tool/patch_manifest_min_build.mjs <in.json> <minSupportedBuild> [out.json]
 */
import fs from 'node:fs';
import { pathToFileURL } from 'node:url';

function validateApkAsset(abi, asset) {
  if (!asset || typeof asset !== 'object' || Array.isArray(asset)) {
    throw new Error(`Invalid apks['${abi}'] entry: expected an object`);
  }
  if (typeof asset.url !== 'string' || asset.url.trim().length === 0) {
    throw new Error(`Invalid apks['${abi}'].url: non-empty string required`);
  }
  if (typeof asset.sha256 !== 'string' || asset.sha256.trim().length === 0) {
    throw new Error(`Invalid apks['${abi}'].sha256: non-empty string required`);
  }
  if (!Number.isInteger(asset.size) || asset.size <= 0) {
    throw new Error(`Invalid apks['${abi}'].size: positive integer required`);
  }
}

/**
 * Returns a cloned manifest object with `minSupportedBuild` updated.
 *
 * Validates that `1 <= minSupportedBuild <= manifest.build` and that
 * `version`, `build`, `certSha256`, and `apks` are valid and non-empty.
 */
export function patchManifestMinBuild(manifestJson, minSupportedBuild) {
  if (!manifestJson || typeof manifestJson !== 'object' || Array.isArray(manifestJson)) {
    throw new Error('Manifest must be a JSON object');
  }
  if (typeof manifestJson.version !== 'string' || manifestJson.version.trim().length === 0) {
    throw new Error('Manifest version must be a non-empty string');
  }
  if (!Number.isInteger(manifestJson.build) || manifestJson.build < 1) {
    throw new Error('Manifest build must be a positive integer');
  }
  if (
    !Number.isInteger(minSupportedBuild) ||
    minSupportedBuild < 1 ||
    minSupportedBuild > manifestJson.build
  ) {
    throw new Error(
      `minSupportedBuild must be an integer between 1 and manifest.build (${manifestJson.build})`,
    );
  }
  if (typeof manifestJson.certSha256 !== 'string' || manifestJson.certSha256.trim().length === 0) {
    throw new Error('Manifest certSha256 must be a non-empty string');
  }
  if (!manifestJson.apks || typeof manifestJson.apks !== 'object' || Array.isArray(manifestJson.apks)) {
    throw new Error('Manifest apks must be a non-empty map');
  }
  const entries = Object.entries(manifestJson.apks);
  if (entries.length === 0) {
    throw new Error('Manifest apks must contain at least one ABI entry');
  }
  for (const [abi, asset] of entries) {
    validateApkAsset(abi, asset);
  }

  const next = structuredClone(manifestJson);
  next.minSupportedBuild = minSupportedBuild;
  return next;
}

function main() {
  const args = process.argv.slice(2);
  if (args.length < 2 || args.length > 3) {
    console.error('Usage: node tool/patch_manifest_min_build.mjs <in.json> <minSupportedBuild> [out.json]');
    process.exit(2);
  }

  const [inPath, rawMinBuild, outPath] = args;
  if (!/^\d+$/.test(rawMinBuild)) {
    throw new Error(`Invalid minSupportedBuild '${rawMinBuild}': positive integer required`);
  }
  const minSupportedBuild = Number.parseInt(rawMinBuild, 10);
  const manifest = JSON.parse(fs.readFileSync(inPath, 'utf8'));
  const patched = patchManifestMinBuild(manifest, minSupportedBuild);
  const output = `${JSON.stringify(patched, null, 2)}\n`;

  if (outPath) {
    fs.writeFileSync(outPath, output, 'utf8');
  } else {
    process.stdout.write(output);
  }
}

const isEntrypoint = (() => {
  if (!process.argv[1]) return false;
  try {
    return import.meta.url === pathToFileURL(fs.realpathSync(process.argv[1])).href;
  } catch {
    return false;
  }
})();

if (isEntrypoint) {
  try {
    main();
  } catch (err) {
    console.error(`ERROR: ${err.message}`);
    process.exit(1);
  }
}
