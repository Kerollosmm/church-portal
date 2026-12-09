import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../..');
const BUILD_WEB_DIR = path.join(REPO_ROOT, 'build', 'web');
const BUILD_INDEX = path.join(BUILD_WEB_DIR, 'index.html');
const SRC_INDEX = path.join(REPO_ROOT, 'web', 'index.html');

const createdBuildWeb = !fs.existsSync(BUILD_WEB_DIR);
const createdIndex = !fs.existsSync(BUILD_INDEX);

if (createdIndex) {
  fs.mkdirSync(BUILD_WEB_DIR, { recursive: true });
  fs.copyFileSync(SRC_INDEX, BUILD_INDEX);
}

const firebaseBin = path.join(
  __dirname,
  'node_modules',
  '.bin',
  process.platform === 'win32' ? 'firebase.cmd' : 'firebase',
);

const testFile = path.join(__dirname, 'hosting_headers.test.mjs');

try {
  const res = spawnSync(
    firebaseBin,
    [
      'emulators:exec',
      '--only',
      'hosting:app',
      '--project',
      'asafra-church-portal',
      '--config',
      path.join(REPO_ROOT, 'firebase.json'),
      `node --test ${JSON.stringify(testFile)}`,
    ],
    {
      cwd: REPO_ROOT,
      stdio: 'inherit',
      env: process.env,
    },
  );
  process.exitCode = res.status ?? 1;
} finally {
  if (createdIndex) {
    fs.rmSync(BUILD_INDEX, { force: true });
  }
  if (createdBuildWeb) {
    try {
      fs.rmdirSync(BUILD_WEB_DIR);
    } catch {
      // Leave directory if non-empty
    }
  }
}
