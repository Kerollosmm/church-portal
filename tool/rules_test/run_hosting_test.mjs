import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../..');
const BUILD_WEB_DIR = path.join(REPO_ROOT, 'build', 'web');
const SRC_INDEX = path.join(REPO_ROOT, 'web', 'index.html');
const SRC_ASSETLINKS = path.join(REPO_ROOT, 'web', '.well-known', 'assetlinks.json');

const createdBuildWeb = !fs.existsSync(BUILD_WEB_DIR);
const createdFiles = [];
const createdDirs = [];

function ensureDir(dir) {
  if (fs.existsSync(dir)) return;
  ensureDir(path.dirname(dir));
  fs.mkdirSync(dir);
  createdDirs.push(dir);
}

function writeMissingFixture(relPath, createFile) {
  const absPath = path.join(BUILD_WEB_DIR, relPath);
  if (fs.existsSync(absPath)) return;
  ensureDir(path.dirname(absPath));
  createFile(absPath);
  createdFiles.push(absPath);
}

function ensureFixture(relPath, content) {
  writeMissingFixture(relPath, (absPath) => fs.writeFileSync(absPath, content));
}

function ensurePatternFixture(relDir, pattern, fallbackRelPath, content) {
  const dirPath = relDir ? path.join(BUILD_WEB_DIR, relDir) : BUILD_WEB_DIR;
  if (fs.existsSync(dirPath) && fs.readdirSync(dirPath).some((entry) => pattern.test(entry))) {
    return;
  }
  ensureFixture(fallbackRelPath, content);
}

function ensureCopiedFixture(relPath, srcPath) {
  writeMissingFixture(relPath, (absPath) => fs.copyFileSync(srcPath, absPath));
}

const MINIMAL_WASM = Buffer.from([0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00]);

ensureCopiedFixture('index.html', SRC_INDEX);
ensureCopiedFixture('.well-known/assetlinks.json', SRC_ASSETLINKS);
ensureFixture('assets/assets/video/hero_clouds.mp4', Buffer.from([0x00, 0x00, 0x00, 0x18]));
ensureFixture('assets/assets/verses/daily_verses.json', '[]');
ensureFixture('assets/assets/seed/seed.json', '{}');
ensureFixture('assets/AssetManifest.bin', Buffer.from([0x00]));
ensureFixture('assets/AssetManifest.bin.json', '{}');
ensureFixture('assets/FontManifest.json', '[]');
ensureFixture('version.json', '{"version":"0.0.0"}');
ensurePatternFixture('', /^main\.[0-9a-f]{12}\.dart\.js$/, 'main.0123456789ab.dart.js', 'console.log("fixture");');
ensurePatternFixture('', /^main\.[0-9a-f]{12}\.dart\.mjs$/, 'main.0123456789ab.dart.mjs', 'export {};');
ensurePatternFixture('', /^main\.[0-9a-f]{12}\.dart\.wasm$/, 'main.0123456789ab.dart.wasm', MINIMAL_WASM);
ensurePatternFixture('', /^main\.dart\.js_\d+\.part\.js$/, 'main.dart.js_1.part.js', 'console.log("part");');
ensurePatternFixture(
  'assets/fonts',
  /^MaterialIcons-Regular\.[0-9a-f]{12}\.otf$/,
  'assets/fonts/MaterialIcons-Regular.0123456789ab.otf',
  Buffer.from([0x00, 0x01, 0x00, 0x00]),
);
ensureFixture('canvaskit/canvaskit.js', 'console.log("canvaskit");');
ensureFixture('canvaskit/canvaskit.wasm', MINIMAL_WASM);
ensureFixture('canvaskit/skwasm.js', 'console.log("skwasm");');
ensureFixture('canvaskit/skwasm.wasm', MINIMAL_WASM);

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
      env: { ...process.env, HOSTING_TEST_REQUIRE_DYNAMIC_ASSETS: '1' },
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
