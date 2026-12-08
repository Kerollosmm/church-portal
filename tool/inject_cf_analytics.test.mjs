import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test, { describe } from 'node:test';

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
});
