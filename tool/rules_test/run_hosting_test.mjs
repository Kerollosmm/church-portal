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
const createdFiles = [];
const createdDirs = [];

function ensureDir(dir) {
  if (fs.existsSync(dir)) return;
  ensureDir(path.dirname(dir));
  fs.mkdirSync(dir);
  createdDirs.push(dir);
}

function ensureFixture(relPath, contentOrCopyFrom) {
  const absPath = path.join(BUILD_WEB_DIR, relPath);
  if (fs.existsSync(absPath)) return;
  ensureDir(path.dirname(absPath));
  if (contentOrCopyFrom instanceof URL || (typeof contentOrCopyFrom === 'object' && contentOrCopyFrom.copyFrom)) {
    fs.copyFileSync(contentOrCopyFrom.copyFrom, absPath);
  } else {
    fs.writeFileSync(absPath, contentOrCopyFrom);
  }
  createdFiles.push(absPath);
}

ensureFixture('index.html', { copyFrom: SRC_INDEX });
ensureFixture('assets/assets/video/hero_clouds.mp4', Buffer.from([0x00, 0x00, 0x00, 0x18]));
ensureFixture('assets/assets/verses/daily_verses.json', '[]');
ensureFixture('assets/assets/seed/seed.json', '{}');
ensureFixture('assets/AssetManifest.bin', Buffer.from([0x00]));
ensureFixture('assets/AssetManifest.bin.json', '{}');
ensureFixture('assets/FontManifest.json', '[]');
ensureFixture('version.json', '{"version":"0.0.0"}');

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
  for (const file of createdFiles.reverse()) {
    fs.rmSync(file, { force: true });
  }
  for (const dir of createdDirs.reverse()) {
    try {
      fs.rmdirSync(dir);
    } catch {
      // Leave directory if non-empty
    }
  }
  if (createdBuildWeb && fs.existsSync(BUILD_WEB_DIR)) {
    try {
      fs.rmdirSync(BUILD_WEB_DIR);
    } catch {
      // Leave directory if non-empty
    }
  }
}
