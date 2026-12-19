#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const DEFAULT_MAX_FILES = 20000;
export const DEFAULT_MAX_FILE_BYTES = 25 * 1024 * 1024;

function walkFiles(dir, files = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const abs = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      walkFiles(abs, files);
    } else if (entry.isFile()) {
      files.push(abs);
    }
  }
  return files;
}

export function checkCloudflareAssetBudget(
  buildDir,
  { maxFiles = DEFAULT_MAX_FILES, maxFileBytes = DEFAULT_MAX_FILE_BYTES } = {},
) {
  if (!fs.existsSync(buildDir)) {
    throw new Error(`Build directory does not exist: ${buildDir}`);
  }
  const files = walkFiles(buildDir);
  let largestBytes = 0;
  let largestPath = '';
  for (const file of files) {
    const size = fs.statSync(file).size;
    if (size > largestBytes) {
      largestBytes = size;
      largestPath = file;
    }
  }
  const result = {
    fileCount: files.length,
    largestBytes,
    largestPath,
    maxFiles,
    maxFileBytes,
    ok: files.length <= maxFiles && largestBytes <= maxFileBytes,
  };
  return result;
}

function isDirectRun() {
  const entry = process.argv[1] && path.resolve(process.argv[1]);
  return entry === fileURLToPath(import.meta.url);
}

if (isDirectRun()) {
  const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  const requested = process.argv[2] || path.join('build', 'web');
  const buildDir = path.resolve(repoRoot, requested);
  const allowedRoot = path.resolve(repoRoot, 'build');
  const relative = path.relative(allowedRoot, buildDir);
  if (relative.startsWith('..') || path.isAbsolute(relative)) {
    throw new Error('CLI build directory must stay inside build/');
  }
  const result = checkCloudflareAssetBudget(buildDir);
  process.stdout.write(
    `Cloudflare asset budget: ${result.fileCount} files (limit ${result.maxFiles}); largest ${result.largestPath} = ${result.largestBytes} B (limit ${result.maxFileBytes} B)\n`,
  );
  if (!result.ok) {
    if (result.fileCount > result.maxFiles) {
      process.stderr.write(`File count ${result.fileCount} exceeds ${result.maxFiles}\n`);
    }
    if (result.largestBytes > result.maxFileBytes) {
      process.stderr.write(
        `Largest file ${result.largestPath} is ${result.largestBytes} B, exceeding ${result.maxFileBytes} B\n`,
      );
    }
    process.exit(1);
  }
}
