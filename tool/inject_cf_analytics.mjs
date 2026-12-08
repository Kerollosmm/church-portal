#!/usr/bin/env node
/**
 * Injects the Cloudflare Web Analytics site token into built web/index.html
 * during production deploys without committing any token to git (ADR-130).
 */

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const PLACEHOLDER = '__CF_WEB_ANALYTICS_TOKEN__';
export const TOKEN_PATTERN = /^[a-f0-9]{16,64}$/i;

export function isValidCfToken(token) {
  if (typeof token !== 'string') return false;
  return TOKEN_PATTERN.test(token.trim());
}

export function injectCfAnalyticsToken(html, token) {
  const clean = typeof token === 'string' ? token.trim() : '';
  if (!isValidCfToken(clean)) {
    throw new Error('Invalid Cloudflare Web Analytics token format');
  }
  if (!html.includes(PLACEHOLDER)) {
    throw new Error(`Placeholder ${PLACEHOLDER} not found in HTML`);
  }
  return html.split(PLACEHOLDER).join(clean);
}

export function injectCfAnalyticsFile(htmlPath, token) {
  const clean = typeof token === 'string' ? token.trim() : '';
  if (!clean) {
    return { injected: false };
  }
  const html = fs.readFileSync(htmlPath, 'utf8');
  const updated = injectCfAnalyticsToken(html, clean);
  fs.writeFileSync(htmlPath, updated, 'utf8');
  return { injected: true };
}

function runCli() {
  const htmlPath = process.argv[2] || path.join('build', 'web', 'index.html');
  const token = process.argv[3] ?? process.env.CF_WEB_ANALYTICS_TOKEN ?? '';
  const result = injectCfAnalyticsFile(htmlPath, token);
  if (result.injected) {
    console.log(`Injected Cloudflare Web Analytics token into ${htmlPath}`);
  } else {
    console.log('CF_WEB_ANALYTICS_TOKEN empty; leaving placeholder dormant');
  }
}

const currentFile = fileURLToPath(import.meta.url);
const invokedFile = process.argv[1] ? path.resolve(process.argv[1]) : '';
if (invokedFile === currentFile) {
  try {
    runCli();
  } catch (err) {
    console.error(err.message);
    process.exitCode = 1;
  }
}
