import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';

import {
  PLACEHOLDER,
  injectCfAnalyticsFile,
  injectCfAnalyticsToken,
  isValidCfToken,
} from './inject_cf_analytics.mjs';

const SAMPLE_HTML = `<!doctype html><html><body><script>var t='${PLACEHOLDER}';</script></body></html>`;
const VALID_TOKEN = '0123456789abcdef0123456789abcdef';

describe('inject_cf_analytics', () => {
  test('validates hex tokens strictly', () => {
    assert.equal(isValidCfToken(VALID_TOKEN), true);
    assert.equal(isValidCfToken(`  ${VALID_TOKEN}  `), true);
    assert.equal(isValidCfToken(''), false);
    assert.equal(isValidCfToken('short'), false);
    assert.equal(isValidCfToken('0123456789abcdef"onclick="1'), false);
    assert.equal(isValidCfToken(PLACEHOLDER), false);
  });

  test('injectCfAnalyticsToken replaces placeholder cleanly', () => {
    const out = injectCfAnalyticsToken(SAMPLE_HTML, ` ${VALID_TOKEN} `);
    assert.equal(out.includes(PLACEHOLDER), false);
    assert.equal(out.includes(VALID_TOKEN), true);
  });

  test('injectCfAnalyticsToken rejects invalid tokens and missing placeholders', () => {
    assert.throws(() => injectCfAnalyticsToken(SAMPLE_HTML, 'invalid!token'), /Invalid Cloudflare Web Analytics token/);
    assert.throws(() => injectCfAnalyticsToken('<html></html>', VALID_TOKEN), /Placeholder/);
  });

  test('injectCfAnalyticsFile skips empty token and injects non-empty token on disk', () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'cf-analytics-test-'));
    try {
      const htmlPath = path.join(tmpDir, 'index.html');
      fs.writeFileSync(htmlPath, SAMPLE_HTML, 'utf8');

      const skipped = injectCfAnalyticsFile(htmlPath, '   ');
      assert.deepEqual(skipped, { injected: false });
      assert.equal(fs.readFileSync(htmlPath, 'utf8'), SAMPLE_HTML);

      const applied = injectCfAnalyticsFile(htmlPath, VALID_TOKEN);
      assert.deepEqual(applied, { injected: true });
      assert.equal(fs.readFileSync(htmlPath, 'utf8').includes(VALID_TOKEN), true);
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  test('deploy.yml injects CF token only on push/workflow_dispatch to live branch and before gen_og_shells', () => {
    const deployYmlPath = path.resolve(
      path.dirname(fileURLToPath(import.meta.url)),
      '../.github/workflows/deploy.yml',
    );
    const yml = fs.readFileSync(deployYmlPath, 'utf8').replace(/\r\n/g, '\n');
    const injectIdx = yml.indexOf('node tool/inject_cf_analytics.mjs');
    const ogShellsIdx = yml.indexOf('node tool/gen_og_shells.mjs');
    assert.ok(injectIdx !== -1, 'deploy.yml should invoke tool/inject_cf_analytics.mjs');
    assert.ok(ogShellsIdx !== -1, 'deploy.yml should invoke tool/gen_og_shells.mjs');
    assert.ok(injectIdx < ogShellsIdx, 'CF token injection must run before gen_og_shells');

    const branchMatch = /^on:\n\s+push:\n\s+branches:\s*\[(main|dev)\]/m.exec(yml);
    assert.ok(branchMatch, 'deploy.yml should declare a single push branch (main or dev)');
    const liveBranch = branchMatch[1];

    const stepStart = yml.lastIndexOf('\n      - name:', injectIdx);
    const nextStep = yml.indexOf('\n      - ', injectIdx);
    assert.ok(stepStart !== -1, 'expected a workflow step header before CF token injection');
    const stepBlock = yml.slice(stepStart, nextStep === -1 ? yml.length : nextStep);
    const guardMatch =
      /^\s*if:\s*\(github\.event_name\s*==\s*'push'\s*\|\|\s*github\.event_name\s*==\s*'workflow_dispatch'\)\s*&&\s*github\.ref\s*==\s*'refs\/heads\/(main|dev)'/m.exec(
        stepBlock,
      );
    assert.ok(
      guardMatch,
      'CF token injection step must run only on push or workflow_dispatch to the live deploy branch',
    );
    assert.equal(
      guardMatch[1],
      liveBranch,
      `CF token injection branch (${guardMatch[1]}) must match deploy.yml push branch (${liveBranch})`,
    );
  });
});
