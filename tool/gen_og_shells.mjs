#!/usr/bin/env node
/**
 * Build-time static per-route `.html` OG shells (#108).
 *
 * Clones `build/web/index.html` (preserving `<base href="/">` and
 * `flutter_bootstrap.js`) into extensionless-compatible `.html` files for every
 * indexable route (static pages, `/section/<slug>`, `/page/<slug>`, detail
 * items, and `/readings/<date>`), rewriting `<head>` meta & canonical tags
 * with HTML-escaped metadata so social crawlers see route-specific previews.
 *
 * Usage:
 *   node tool/gen_og_shells.mjs [--build-dir build/web] [--export export.json]
 *     [--seed assets/seed/seed.json] [--readings-dir build/web/data/readings]
 *     [--origin https://maximos-domadios-church.web.app] [--verify]
 */

import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

export const DEFAULT_ORIGIN = 'https://maximos-domadios-church.web.app';
export const DEFAULT_SITE_NAME = 'كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود';
export const DEFAULT_DESCRIPTION =
  'مواعيد القداسات والاجتماعات وطرق التواصل — العصافرة قبلي، الإسكندرية';

const SLUG_RE = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const ISO_DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const MAX_DESC_LEN = 220;
const POSITIVE_INT_RE = /^[1-9]\d*$/;
export const DEFAULT_READINGS_DAYS = 30;
export const DEFAULT_OG_IMAGE_WIDTH = 1200;
export const DEFAULT_OG_IMAGE_HEIGHT = 630;

export const APPROVED_IMAGE_HOSTS = new Set([
  'maximos-domadios-church.web.app',
  'firebasestorage.googleapis.com',
  'storage.googleapis.com',
  'i.ytimg.com',
]);

const ROUTE_SECTIONS = {
  '/mass-schedule': ['schedule'],
  '/church-education': ['meetings'],
  '/church-activities': ['activities'],
  '/public-services': ['services'],
  '/about': ['history', 'saints', 'priests', 'departedPriests', 'milestones'],
  '/contact': ['contactInfo', 'socials', 'contactForm'],
  '/ask': ['assistant'],
  '/search': [
    'schedule',
    'meetings',
    'activities',
    'services',
    'priests',
    'departedPriests',
    'saints',
    'milestones',
    'alerts',
    'contactInfo',
    'history',
    'customSections',
    'customPages',
  ],
  '/section': ['customSections'],
  '/page': ['customPages'],
};

const STATIC_ROUTE_META = [
  {
    path: '/about',
    title: 'عن الكنيسة والآباء والشفعاء',
    description: 'تاريخ الكنيسة، شفعاء الكنيسة، الآباء الكهنة، ومحطات قصتنا في العصافرة قبلي.',
  },
  {
    path: '/mass-schedule',
    title: 'مواعيد القداسات والعشيات',
    description: 'مواعيد القداسات الإلهية الأسبوعية وصلوات العشية والتسبحة والمواسم الكنسية.',
  },
  {
    path: '/church-education',
    title: 'التربية الكنسية والاجتماعات',
    description: 'اجتماعات مدارس الأحد والشباب والأسرة ومواعيدها وأماكنها بالكنيسة.',
  },
  {
    path: '/church-activities',
    title: 'الأنشطة والكورالات',
    description: 'الكورالات، الكشافة، والأنشطة الكنسية والخدمية في كنيسة القديسين.',
  },
  {
    path: '/public-services',
    title: 'الخدمات العامة',
    description: 'الخدمات المجتمعية والعامة المقدمة من الكنيسة: الحضانة، القاعات، المكتبة، والخدمات الطبية.',
  },
  {
    path: '/donations',
    title: 'التبرعات والعشور',
    description: 'طرق ووسائل التبرع الرسمية لكنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود.',
  },
  {
    path: '/contact',
    title: 'التواصل والخريطة',
    description: 'أرقام التليفون، العنوان بشارع 45 العصافرة قبلي، الخريطة، ونموذج التواصل.',
  },
  {
    path: '/readings',
    title: 'القطمارس وآية اليوم',
    description: 'القراءات الكنسية اليومية (القطمارس) وآية اليوم من الكنيسة.',
  },
  {
    path: '/notifications',
    title: 'الإشعارات والتذكيرات',
    description: 'اشترك في إشعارات الكنيسة وتذكيرات القداسات والاجتماعات والمواسم الكنسية.',
    noIndex: true,
  },
  {
    path: '/ask',
    title: 'اسأل الكنيسة',
    description: 'اسأل عن مواعيد القداسات والاجتماعات والخدمات الكنسية ومعلومات الكنيسة.',
  },
  {
    path: '/search',
    title: 'بحث في موقع الكنيسة',
    description: 'ابحث في مواعيد القداسات والاجتماعات والأنشطة والخدمات ومحتوى الكنيسة.',
    noIndex: true,
  },
];

export function escapeHtml(value) {
  return String(value ?? '')
    .replace(/\r?\n+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

export function cleanText(value, maxLength = MAX_DESC_LEN) {
  const s = String(value ?? '').replace(/\s+/g, ' ').trim();
  if (!s || maxLength <= 0 || s.length <= maxLength) return s;
  return `${s.slice(0, maxLength - 1).trimEnd()}…`;
}

function originHostname(origin = DEFAULT_ORIGIN) {
  try {
    return new URL(origin).hostname.toLowerCase();
  } catch {
    return new URL(DEFAULT_ORIGIN).hostname.toLowerCase();
  }
}

function isSafeHttpsUrl(parsed) {
  return parsed.protocol === 'https:' && !parsed.username && !parsed.password;
}

export function isAllowedOgImageUrl(rawUrl, origin = DEFAULT_ORIGIN, allowedHosts = APPROVED_IMAGE_HOSTS) {
  if (typeof rawUrl !== 'string' || !rawUrl.trim()) return false;
  try {
    const parsed = new URL(rawUrl.trim());
    if (!isSafeHttpsUrl(parsed)) return false;
    const host = parsed.hostname.toLowerCase();
    return host === originHostname(origin) || allowedHosts.has(host);
  } catch {
    return false;
  }
}

function rawImageUrl(image) {
  if (typeof image === 'string') return image.trim();
  if (image && typeof image === 'object' && typeof image.url === 'string') return image.url.trim();
  return '';
}

export function pickOgImage(image, origin = DEFAULT_ORIGIN, fallbackUrl) {
  const base = origin.replace(/\/+$/, '');
  const fallback = fallbackUrl || `${base}/og-image.jpg`;
  const trimmed = rawImageUrl(image);
  if (!trimmed) return fallback;
  try {
    const isRel = trimmed.startsWith('/') && !trimmed.startsWith('//');
    const candidate = isRel ? new URL(trimmed, `${base}/`) : new URL(trimmed);
    return isAllowedOgImageUrl(candidate.toString(), base) ? candidate.toString() : fallback;
  } catch {
    return fallback;
  }
}

function readPngDimensions(buf) {
  if (buf.length < 24 || buf.readUInt32BE(0) !== 0x89504e47) return null;
  const width = buf.readUInt32BE(16);
  const height = buf.readUInt32BE(20);
  return width > 0 && height > 0 ? { width, height } : null;
}

function readWebpChunkDimensions(buf, chunk) {
  if (chunk === 'VP8X') {
    return { width: 1 + buf.readUIntLE(24, 3), height: 1 + buf.readUIntLE(27, 3) };
  }
  if (chunk === 'VP8 ') {
    const hasStartCode = buf[23] === 0x9d && buf[24] === 0x01 && buf[25] === 0x2a;
    return hasStartCode
      ? { width: buf.readUInt16LE(26) & 0x3fff, height: buf.readUInt16LE(28) & 0x3fff }
      : null;
  }
  if (chunk === 'VP8L' && buf[20] === 0x2f) {
    const bits = buf.readUInt32LE(21);
    return { width: (bits & 0x3fff) + 1, height: ((bits >> 14) & 0x3fff) + 1 };
  }
  return null;
}

function readWebpDimensions(buf) {
  const isWebp =
    buf.length >= 30 &&
    buf.toString('ascii', 0, 4) === 'RIFF' &&
    buf.toString('ascii', 8, 12) === 'WEBP';
  return isWebp ? readWebpChunkDimensions(buf, buf.toString('ascii', 12, 16)) : null;
}

const JPEG_SOF_MARKERS = new Set([
  0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf,
]);

function nextJpegMarker(buf, start) {
  if (buf[start] !== 0xff) return null;
  let offset = start;
  while (offset < buf.length && buf[offset] === 0xff) offset += 1;
  if (offset >= buf.length) return null;
  return { marker: buf[offset], bodyOffset: offset + 1 };
}

function readJpegDimensions(buf) {
  if (buf.length < 4 || buf[0] !== 0xff || buf[1] !== 0xd8) return null;
  let offset = 2;
  while (offset + 9 <= buf.length) {
    const next = nextJpegMarker(buf, offset);
    if (!next || next.marker === 0xd9 || next.marker === 0xda) return null;
    const segLen = buf.readUInt16BE(next.bodyOffset);
    if (segLen < 2 || next.bodyOffset + segLen > buf.length) return null;
    if (JPEG_SOF_MARKERS.has(next.marker)) {
      const height = buf.readUInt16BE(next.bodyOffset + 3);
      const width = buf.readUInt16BE(next.bodyOffset + 5);
      return width > 0 && height > 0 ? { width, height } : null;
    }
    offset = next.bodyOffset + segLen;
  }
  return null;
}

export function readImageDimensions(filePath) {
  if (!filePath || !fs.existsSync(filePath)) return null;
  try {
    const buf = fs.readFileSync(filePath);
    return readPngDimensions(buf) || readWebpDimensions(buf) || readJpegDimensions(buf);
  } catch {
    return null;
  }
}

function resolveLocalAssetPath(imageUrl, buildDir, origin) {
  if (!buildDir || !imageUrl) return null;
  try {
    const parsed = new URL(imageUrl);
    if (parsed.hostname.toLowerCase() !== originHostname(origin)) return null;
    const rel = decodeURIComponent(parsed.pathname).replace(/^\/+/, '');
    if (!rel || rel.split('/').some((seg) => !isSafePathSegment(seg))) return null;
    const root = path.resolve(buildDir);
    const full = path.resolve(root, rel);
    return full.startsWith(root + path.sep) ? full : null;
  } catch {
    return null;
  }
}

function isDefaultOgImage(imageUrl) {
  return Boolean(imageUrl) && /\/og-image\.jpg(?:[?#].*)?$/i.test(imageUrl.trim());
}

function resolveSpecImage(specImage, { buildDir, origin, fallbackImg }) {
  const safeImage = pickOgImage(specImage, origin, fallbackImg);
  if (isDefaultOgImage(safeImage)) {
    const localDefault = resolveLocalAssetPath(safeImage, buildDir, origin);
    const dims = readImageDimensions(localDefault);
    return {
      image: safeImage,
      imageWidth: dims?.width ?? DEFAULT_OG_IMAGE_WIDTH,
      imageHeight: dims?.height ?? DEFAULT_OG_IMAGE_HEIGHT,
      requireImageDimensions: true,
    };
  }
  const localPath = resolveLocalAssetPath(safeImage, buildDir, origin);
  if (localPath) {
    const dims = readImageDimensions(localPath);
    if (dims) {
      return {
        image: safeImage,
        imageWidth: dims.width,
        imageHeight: dims.height,
        requireImageDimensions: true,
      };
    }
    return {
      image: fallbackImg,
      imageWidth: DEFAULT_OG_IMAGE_WIDTH,
      imageHeight: DEFAULT_OG_IMAGE_HEIGHT,
      requireImageDimensions: true,
    };
  }
  return {
    image: safeImage,
    imageWidth: null,
    imageHeight: null,
    requireImageDimensions: false,
  };
}

function isSafePathSegment(seg) {
  if (typeof seg !== 'string' || !seg.trim()) return false;
  if (seg === '.' || seg === '..' || seg.includes('..')) return false;
  if (seg.includes('/') || seg.includes('\\') || seg.includes('\0')) return false;
  return true;
}

function str(v) {
  return typeof v === 'string' ? v.trim() : '';
}

function boolVal(v, def = true) {
  return typeof v === 'boolean' ? v : def;
}

function parseDateMs(v) {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (typeof v === 'string' && v.trim()) {
    const t = Date.parse(v.trim());
    return Number.isFinite(t) ? t : null;
  }
  return null;
}

function isWithinSchedule(data, nowMs) {
  if (nowMs == null) return true;
  const startsMs = parseDateMs(data?.startsAt);
  const endsMs = parseDateMs(data?.endsAt);
  if (startsMs != null && nowMs < startsMs) return false;
  if (endsMs != null && nowMs > endsMs) return false;
  return true;
}

function normalizeCollection(raw) {
  if (!raw) return [];
  if (Array.isArray(raw)) {
    return raw
      .filter((d) => d && typeof d.id === 'string')
      .map((d) => ({ id: d.id, data: d.data && typeof d.data === 'object' ? d.data : {} }))
      .filter((d) => d.data.deletedAt == null);
  }
  if (typeof raw === 'object') {
    return Object.entries(raw)
      .filter(([, v]) => v && typeof v === 'object' && v.deletedAt == null)
      .map(([id, data]) => ({ id, data }));
  }
  return [];
}

function sectionEnabled(features, sectionKey) {
  const sections = features?.sections;
  if (!sections || typeof sections !== 'object') return true;
  return sections[sectionKey] !== false;
}

function routeEnabled(features, routePath) {
  if (routePath === '/notifications' || routePath.startsWith('/notifications/')) {
    return features?.pushSettings?.enabled !== false;
  }
  if (routePath === '/about') {
    const showAboutMilestones =
      sectionEnabled(features, 'milestones') && features?.aboutMilestones !== false;
    return (
      sectionEnabled(features, 'history') ||
      sectionEnabled(features, 'saints') ||
      sectionEnabled(features, 'priests') ||
      sectionEnabled(features, 'departedPriests') ||
      showAboutMilestones
    );
  }
  if (routePath === '/readings' || routePath.startsWith('/readings/')) return true;
  const exact = ROUTE_SECTIONS[routePath];
  if (exact) return exact.some((k) => sectionEnabled(features, k));
  const parts = routePath.split('/');
  if (parts.length >= 3 && parts[1] === 'about') {
    if (parts[2] === 'priests') {
      return sectionEnabled(features, 'priests') || sectionEnabled(features, 'departedPriests');
    }
    if (parts[2] === 'saints') return sectionEnabled(features, 'saints');
    if (parts[2] === 'milestones') return sectionEnabled(features, 'milestones');
  }
  const top = ROUTE_SECTIONS[`/${parts[1] || ''}`];
  return top ? top.some((k) => sectionEnabled(features, k)) : true;
}

function facilityHasDetailContent(d) {
  if (!d || typeof d !== 'object') return false;
  const textKeys = [
    'descAr',
    'descEn',
    'hoursAr',
    'hoursEn',
    'phone',
    'detailsAr',
    'detailsEn',
    'contactPhone',
    'whatsapp',
    'whatsappUrl',
    'facebookUrl',
    'youtubeUrl',
    'instagramUrl',
    'externalUrl',
    'contactNoteAr',
    'contactNoteEn',
  ];
  if (textKeys.some((k) => str(d[k]).length > 0)) return true;
  if (d.image && typeof d.image === 'object' && (str(d.image.url) || str(d.image.mediaId))) {
    return true;
  }
  if (Array.isArray(d.extraFields) && d.extraFields.length > 0) return true;
  if (Array.isArray(d.gallery) && d.gallery.length > 0) return true;
  return false;
}

function detailOpens(kind, data, features) {
  if (!boolVal(data?.visible, true)) return false;
  if (data?.detailsEnabled === false) return false;
  if (kind === 'priests') {
    const departed = str(data?.status) === 'departed';
    return departed
      ? sectionEnabled(features, 'departedPriests')
      : sectionEnabled(features, 'priests');
  }
  if (kind === 'facilities' && !facilityHasDetailContent(data)) return false;
  return true;
}

const BLOCK_FIELD_ORDER = ['type', 'textAr', 'textEn', 'url', 'account', 'instapay', 'wallet'];
const BLOCK_SEPARATOR = '\u001f';
const BLOCK_LIST_SEPARATOR = '\u001e';

function decodeStoredBlock(raw) {
  if (typeof raw === 'string') {
    const parts = raw.split(BLOCK_SEPARATOR);
    if (parts.length !== BLOCK_FIELD_ORDER.length) return null;
    const obj = {};
    for (let i = 0; i < BLOCK_FIELD_ORDER.length; i += 1) {
      obj[BLOCK_FIELD_ORDER[i]] = parts[i];
    }
    return obj;
  }
  return raw && typeof raw === 'object' ? raw : null;
}

function extractBlockText(b) {
  const type = str(b.type);
  if (type === 'image') return '';
  if (type === 'list') {
    const arItems = str(b.textAr)
      .split(BLOCK_LIST_SEPARATOR)
      .map((s) => s.trim())
      .filter(Boolean);
    if (arItems.length) return arItems.join('، ');
    const enItems = str(b.textEn)
      .split(BLOCK_LIST_SEPARATOR)
      .map((s) => s.trim())
      .filter(Boolean);
    return enItems.join(', ');
  }
  if (type === 'details') {
    const splitPair = (rawVal) =>
      String(rawVal ?? '')
        .split(BLOCK_LIST_SEPARATOR)
        .map((s) => s.trim())
        .filter(Boolean)
        .join(' — ');
    return splitPair(b.textAr) || splitPair(b.textEn);
  }
  return (
    str(b.textAr) ||
    str(b.headingAr) ||
    str(b.summaryAr) ||
    str(b.textEn) ||
    str(b.headingEn) ||
    str(b.summaryEn)
  );
}

function firstTextBlock(blocks) {
  if (!Array.isArray(blocks)) return '';
  for (const raw of blocks) {
    const b = decodeStoredBlock(raw);
    if (!b) continue;
    const text = extractBlockText(b);
    if (text) return text;
  }
  return '';
}

function orderVal(data) {
  const n = Number(data?.order);
  return Number.isFinite(n) ? Math.trunc(n) : 0;
}

function sortStableByOrder(items) {
  return items
    .map((item, idx) => ({ item, idx }))
    .sort((a, b) => {
      const o = orderVal(a.item.data) - orderVal(b.item.data);
      return o !== 0 ? o : a.idx - b.idx;
    })
    .map((entry) => entry.item);
}

function replaceTagByAttr(html, tagName, attrName, attrVal, newTag) {
  const attrRe = attrVal.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const re = new RegExp(
    `(<!--[\\s\\S]*?-->)|(<${tagName}\\b[^>]*\\b${attrName}=(["'])${attrRe}\\3[^>]*>)`,
    'gi'
  );
  let replaced = false;
  const out = html.replace(re, (full, comment) => {
    if (comment) return comment;
    if (!replaced) {
      replaced = true;
      return newTag;
    }
    return '';
  });
  if (replaced) return out;
  return html.replace(/<\/head>/i, () => `  ${newTag}\n</head>`);
}

function removeTagByAttr(html, tagName, attrName, attrVal) {
  const attrRe = attrVal.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const re = new RegExp(
    `(<!--[\\s\\S]*?-->)|^[ \\t]*<${tagName}\\b[^>]*\\b${attrName}=(["'])${attrRe}\\2[^>]*>\\r?\\n?`,
    'gim'
  );
  return html.replace(re, (full, comment) => (comment ? comment : ''));
}

function applyRobotsAndCanonical(html, safeUrl, noIndex) {
  if (noIndex) {
    const withoutCanonical = removeTagByAttr(html, 'link', 'rel', 'canonical');
    return replaceTagByAttr(
      withoutCanonical,
      'meta',
      'name',
      'robots',
      '<meta name="robots" content="noindex">'
    );
  }
  const withoutRobots = removeTagByAttr(html, 'meta', 'name', 'robots');
  return replaceTagByAttr(
    withoutRobots,
    'link',
    'rel',
    'canonical',
    `<link rel="canonical" href="${safeUrl}">`
  );
}

export function rewriteHeadMeta(
  templateHtml,
  { title, description, url, image, imageWidth = null, imageHeight = null, noIndex = false }
) {
  const safeTitle = escapeHtml(cleanText(title || DEFAULT_SITE_NAME, 120));
  const safeDesc = escapeHtml(cleanText(description || DEFAULT_DESCRIPTION, MAX_DESC_LEN));
  const safeUrl = escapeHtml(url);
  const safeImage = escapeHtml(image);

  let out = templateHtml;
  if (/<title>[\s\S]*?<\/title>/i.test(out)) {
    out = out.replace(/<title>[\s\S]*?<\/title>/i, () => `<title>${safeTitle}</title>`);
  } else {
    out = out.replace(/<\/head>/i, () => `  <title>${safeTitle}</title>\n</head>`);
  }

  out = replaceTagByAttr(
    out,
    'meta',
    'name',
    'description',
    `<meta name="description" content="${safeDesc}">`
  );
  out = replaceTagByAttr(
    out,
    'meta',
    'property',
    'og:title',
    `<meta property="og:title" content="${safeTitle}">`
  );
  out = replaceTagByAttr(
    out,
    'meta',
    'property',
    'og:description',
    `<meta property="og:description" content="${safeDesc}">`
  );
  out = replaceTagByAttr(
    out,
    'meta',
    'property',
    'og:url',
    `<meta property="og:url" content="${safeUrl}">`
  );
  out = replaceTagByAttr(
    out,
    'meta',
    'property',
    'og:image',
    `<meta property="og:image" content="${safeImage}">`
  );
  const hasMeasuredDims =
    Number.isInteger(imageWidth) &&
    imageWidth > 0 &&
    Number.isInteger(imageHeight) &&
    imageHeight > 0;
  const isCustomImage = Boolean(image) && !isDefaultOgImage(image);
  if (hasMeasuredDims) {
    out = replaceTagByAttr(
      out,
      'meta',
      'property',
      'og:image:width',
      `<meta property="og:image:width" content="${imageWidth}">`
    );
    out = replaceTagByAttr(
      out,
      'meta',
      'property',
      'og:image:height',
      `<meta property="og:image:height" content="${imageHeight}">`
    );
  } else if (isCustomImage) {
    out = removeTagByAttr(out, 'meta', 'property', 'og:image:width');
    out = removeTagByAttr(out, 'meta', 'property', 'og:image:height');
  }
  if (isCustomImage) {
    out = replaceTagByAttr(
      out,
      'meta',
      'property',
      'og:image:alt',
      `<meta property="og:image:alt" content="${safeTitle}">`
    );
  }
  out = replaceTagByAttr(
    out,
    'meta',
    'name',
    'twitter:title',
    `<meta name="twitter:title" content="${safeTitle}">`
  );
  out = replaceTagByAttr(
    out,
    'meta',
    'name',
    'twitter:image',
    `<meta name="twitter:image" content="${safeImage}">`
  );
  out = applyRobotsAndCanonical(out, safeUrl, noIndex);
  return out;
}

function cairoAnchorDate(nowMs) {
  const dateStr = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Africa/Cairo',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date(nowMs));
  return new Date(`${dateStr}T00:00:00Z`);
}

function copticDateOf(date) {
  const y = date.getUTCFullYear();
  const m = date.getUTCMonth() + 1;
  const d = date.getUTCDate();
  const a = Math.floor((14 - m) / 12);
  const yy = y + 4800 - a;
  const mm = m + 12 * a - 3;
  const jdn =
    d +
    Math.floor((153 * mm + 2) / 5) +
    365 * yy +
    Math.floor(yy / 4) -
    Math.floor(yy / 100) +
    Math.floor(yy / 400) -
    32045;
  const EPOCH = 1825030;
  const year = Math.floor((4 * (jdn - EPOCH) + 1463) / 1461);
  const start = EPOCH - 1 + 365 * (year - 1) + Math.floor(year / 4) + 1;
  const month = Math.floor((jdn - start) / 30) + 1;
  const day = jdn - start - 30 * (month - 1) + 1;
  return `${day}/${month}/${year}`;
}

function addReadingFileSpec(readingsDir, entry, add) {
  if (!entry.isFile() || !entry.name.endsWith('.json')) return;
  const dateIso = entry.name.slice(0, -5);
  if (!ISO_DATE_RE.test(dateIso)) return;
  try {
    const parsed = JSON.parse(fs.readFileSync(path.join(readingsDir, entry.name), 'utf8'));
    const feast = str(parsed.titleAr) || str(parsed.titleEn);
    const coptic = str(parsed.copticDateAr) || str(parsed.coptic);
    const titleParts = ['قراءات اليوم', coptic || dateIso, feast ? `(${feast})` : ''].filter(Boolean);
    const descParts = ['القراءات الكنسية اليومية (القطمارس)', feast, coptic, dateIso].filter(Boolean);
    add(`/readings/${dateIso}`, titleParts.join(' '), descParts.join(' — '), null);
  } catch {
    // Ignore unreadable/corrupt readings files so deploy never breaks.
  }
}

function addReadingsSpecs({ readingsDir, readingsDays, nowMs, add }) {
  if (readingsDir && fs.existsSync(readingsDir)) {
    for (const entry of fs.readdirSync(readingsDir, { withFileTypes: true })) {
      addReadingFileSpec(readingsDir, entry, add);
    }
  }
  if (!Number.isInteger(readingsDays) || readingsDays <= 0) return;

  const anchor = cairoAnchorDate(nowMs);
  for (let offset = -1; offset <= readingsDays; offset += 1) {
    const d = new Date(anchor);
    d.setUTCDate(anchor.getUTCDate() + offset);
    const dateIso = d.toISOString().slice(0, 10);
    const coptic = copticDateOf(d);
    add(
      `/readings/${dateIso}`,
      `قراءات اليوم ${coptic}`,
      `القراءات الكنسية اليومية (القطمارس) — ${coptic} — ${dateIso}`,
      null
    );
  }
}

function buildRouteSpecs({
  exportData,
  seedData,
  readingsDir,
  readingsDays = DEFAULT_READINGS_DAYS,
  origin,
}) {
  const base = origin.replace(/\/+$/, '');
  const features = exportData?.features ?? seedData?.settings?.features ?? {};
  const church = seedData?.settings?.church ?? {};
  const siteName = str(church.nameAr) || DEFAULT_SITE_NAME;
  const fallbackImg = `${base}/og-image.jpg`;
  const nowMs = parseDateMs(exportData?.exportedAt) ?? Date.now();

  const specs = new Map();
  const add = (routePath, title, description, image, noIndex = false) => {
    if (!routePath || routePath === '/' || specs.has(routePath)) return;
    specs.set(routePath, {
      routePath,
      url: `${base}${routePath}`,
      title: `${title} — ${siteName}`,
      description: description || DEFAULT_DESCRIPTION,
      image: pickOgImage(image, base, fallbackImg),
      noIndex: Boolean(noIndex),
    });
  };

  for (const st of STATIC_ROUTE_META) {
    if (routeEnabled(features, st.path)) {
      add(st.path, st.title, st.description, null, Boolean(st.noIndex));
    }
  }

  const getCol = (name) =>
    normalizeCollection(exportData != null ? exportData[name] : seedData?.[name]);

  const customPagesEnabled = sectionEnabled(features, 'customPages');
  const rawPages = sortStableByOrder(getCol('pages'));
  const publicPages = [];
  if (customPagesEnabled) {
    const seenPageSlugs = new Set();
    for (const item of rawPages) {
      const { data } = item;
      const slug = str(data.slug);
      if (
        !boolVal(data.visible, true) ||
        !SLUG_RE.test(slug) ||
        !(str(data.titleAr) || str(data.titleEn)) ||
        !isWithinSchedule(data, nowMs)
      ) {
        continue;
      }
      if (seenPageSlugs.has(slug)) continue;
      seenPageSlugs.add(slug);
      publicPages.push(item);
    }
  }

  if (sectionEnabled(features, 'customSections')) {
    const categories = sortStableByOrder(getCol('categories'));
    const entries = getCol('entries').filter(
      ({ data }) => boolVal(data.visible, true) && isWithinSchedule(data, nowMs)
    );
    const seenSlugs = new Set();
    for (const { id, data } of categories) {
      const slug = str(data.slug);
      const name = str(data.nameAr) || str(data.nameEn);
      if (!boolVal(data.visible, true) || !SLUG_RE.test(slug) || !name) continue;
      if (seenSlugs.has(slug)) continue;
      seenSlugs.add(slug);
      const hasEntry = entries.some((e) => str(e.data.categoryId) === id);
      const hasPage = publicPages.some(
        (p) => str(p.data.placement) === 'section' && str(p.data.categoryId) === id
      );
      if (!hasEntry && !hasPage) continue;
      const routePath = `/section/${slug}`;
      if (routeEnabled(features, routePath)) {
        add(routePath, name, str(data.introAr) || str(data.introEn) || name, data.image);
      }
    }
  }

  for (const { data } of publicPages) {
    const slug = str(data.slug);
    const routePath = `/page/${slug}`;
    if (routeEnabled(features, routePath)) {
      const title = str(data.titleAr) || str(data.titleEn);
      const desc =
        str(data.subtitleAr) ||
        str(data.subtitleEn) ||
        firstTextBlock(data.blocks) ||
        title;
      add(routePath, title, desc, data.image);
    }
  }

  const detailSpecs = [
    {
      col: 'meetings',
      prefix: '/church-education',
      title: (d) => str(d.nameAr) || str(d.nameEn),
      desc: (d) =>
        str(d.detailsAr) || str(d.notes) || str(d.hallAr) || str(d.nameAr),
    },
    {
      col: 'activities',
      prefix: '/church-activities',
      title: (d) => str(d.titleAr) || str(d.titleEn),
      desc: (d) => str(d.descAr) || str(d.detailsAr) || str(d.scheduleAr),
    },
    {
      col: 'facilities',
      prefix: '/public-services',
      title: (d) => str(d.nameAr) || str(d.nameEn),
      desc: (d) => str(d.descAr) || str(d.detailsAr) || str(d.hoursAr),
    },
    {
      col: 'priests',
      prefix: '/about/priests',
      title: (d) => str(d.name) || str(d.nameAr) || str(d.nameEn),
      desc: (d) => str(d.bioAr) || str(d.detailsAr) || str(d.bioEn),
    },
    {
      col: 'saints',
      prefix: '/about/saints',
      title: (d) => str(d.nameAr) || str(d.nameEn),
      desc: (d) => str(d.bioAr) || str(d.detailsAr) || str(d.bioEn),
    },
    {
      col: 'milestones',
      prefix: '/about/milestones',
      title: (d) => str(d.titleAr) || str(d.titleEn),
      desc: (d) => str(d.descAr) || str(d.detailsAr) || str(d.descEn),
    },
  ];

  for (const kind of detailSpecs) {
    for (const { id, data } of getCol(kind.col)) {
      if (!isSafePathSegment(id)) continue;
      if (!detailOpens(kind.col, data, features)) continue;
      const routePath = `${kind.prefix}/${encodeURIComponent(id)}`;
      if (!routeEnabled(features, routePath)) continue;
      const title = kind.title(data) || id;
      const desc = kind.desc(data) || title;
      const fileRel = `${kind.prefix}/${id}`;
      specs.set(fileRel, {
        routePath: fileRel,
        url: `${base}${routePath}`,
        title: `${title} — ${siteName}`,
        description: desc,
        image: pickOgImage(data.image ?? data.photoUrl, base, fallbackImg),
      });
    }
  }

  addReadingsSpecs({ readingsDir, readingsDays, nowMs, add });

  return Array.from(specs.values());
}

function extractMetaContent(htmlWithoutComments, attrName, attrVal) {
  const attrRe = attrVal.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const re = new RegExp(
    `<meta\\b[^>]*\\b${attrName}=(["'])${attrRe}\\1[^>]*\\bcontent=(["'])([^"']*)\\2[^>]*>`,
    'i'
  );
  const match = htmlWithoutComments.match(re);
  return match ? match[3] : '';
}

function verifyRobotsAndCanonical(withoutComments, expectedUrl, noIndex) {
  const escapedUrl = escapeHtml(expectedUrl);
  const canonicalTags = [...withoutComments.matchAll(/<link\b[^>]*\brel=(["'])canonical\1[^>]*>/gi)];
  const robots = extractMetaContent(withoutComments, 'name', 'robots');
  if (noIndex) {
    if (canonicalTags.length !== 0) {
      throw new Error(`Unexpected canonical link in noindex shell: ${expectedUrl}`);
    }
    if (robots !== 'noindex') throw new Error(`Missing noindex robots meta in shell: ${expectedUrl}`);
    return;
  }
  if (canonicalTags.length !== 1 || canonicalTags[0][0] !== `<link rel="canonical" href="${escapedUrl}">`) {
    throw new Error(`Missing or mismatched canonical link in shell: ${expectedUrl}`);
  }
  if (robots === 'noindex') throw new Error(`Unexpected noindex robots meta in indexable shell: ${expectedUrl}`);
}

export function verifyOgShellHtml(
  html,
  expectedUrl,
  {
    origin = DEFAULT_ORIGIN,
    allowedHosts = APPROVED_IMAGE_HOSTS,
    requireImageDimensions = true,
    noIndex = false,
  } = {}
) {
  const escapedUrl = escapeHtml(expectedUrl);
  const ogUrl = `<meta property="og:url" content="${escapedUrl}">`;
  const withoutComments = html.replace(/<!--[\s\S]*?-->/g, '');
  if (!withoutComments.includes(ogUrl)) {
    throw new Error(`Missing expected og:url in shell: ${expectedUrl}`);
  }
  verifyRobotsAndCanonical(withoutComments, expectedUrl, noIndex);
  if (!withoutComments.includes('flutter_bootstrap.js')) {
    throw new Error(`Missing flutter_bootstrap.js in shell: ${expectedUrl}`);
  }
  const ogImage = extractMetaContent(withoutComments, 'property', 'og:image');
  if (!isAllowedOgImageUrl(ogImage, origin, allowedHosts)) {
    throw new Error(`Missing or unapproved og:image in shell (${ogImage}): ${expectedUrl}`);
  }
  if (requireImageDimensions) {
    const width = extractMetaContent(withoutComments, 'property', 'og:image:width');
    const height = extractMetaContent(withoutComments, 'property', 'og:image:height');
    if (!POSITIVE_INT_RE.test(width) || !POSITIVE_INT_RE.test(height)) {
      throw new Error(`Missing or invalid og:image dimensions in shell: ${expectedUrl}`);
    }
  }
}

export function generateOgShells({
  buildDir = 'build/web',
  exportPath = '',
  seedPath = '',
  readingsDir = '',
  readingsDays = DEFAULT_READINGS_DAYS,
  origin = DEFAULT_ORIGIN,
  verify = false,
} = {}) {
  const indexPath = path.join(buildDir, 'index.html');
  if (!fs.existsSync(indexPath)) {
    throw new Error(`Template index.html not found: ${indexPath}`);
  }
  const templateHtml = fs.readFileSync(indexPath, 'utf8');

  let exportData = null;
  if (exportPath && fs.existsSync(exportPath)) {
    exportData = JSON.parse(fs.readFileSync(exportPath, 'utf8'));
  }
  let seedData = null;
  if (seedPath && fs.existsSync(seedPath)) {
    seedData = JSON.parse(fs.readFileSync(seedPath, 'utf8'));
  }

  const base = origin.replace(/\/+$/, '');
  const fallbackImg = `${base}/og-image.jpg`;
  const features = exportData?.features ?? seedData?.settings?.features ?? {};
  const specs = buildRouteSpecs({
    exportData,
    seedData,
    readingsDir: readingsDir || path.join(buildDir, 'data', 'readings'),
    readingsDays,
    origin: base,
  });

  const resolvedRoot = path.resolve(buildDir);
  const written = [];
  const writtenRoutes = new Set();

  for (const spec of specs) {
    const rel = spec.routePath.replace(/^\/+/, '');
    if (!rel || rel.split('/').some((seg) => !isSafePathSegment(seg))) continue;
    const outFile = path.resolve(resolvedRoot, `${rel}.html`);
    if (!outFile.startsWith(resolvedRoot + path.sep)) continue;

    fs.mkdirSync(path.dirname(outFile), { recursive: true });
    const imgMeta = resolveSpecImage(spec.image, { buildDir, origin: base, fallbackImg });
    const html = rewriteHeadMeta(templateHtml, {
      ...spec,
      image: imgMeta.image,
      imageWidth: imgMeta.imageWidth,
      imageHeight: imgMeta.imageHeight,
    });
    if (verify) {
      verifyOgShellHtml(html, spec.url, {
        origin: base,
        requireImageDimensions: imgMeta.requireImageDimensions,
        noIndex: Boolean(spec.noIndex),
      });
    }
    fs.writeFileSync(outFile, html, 'utf8');
    writtenRoutes.add(spec.routePath);
    written.push({ file: outFile, routePath: spec.routePath, url: spec.url });
  }

  if (verify) {
    for (const st of STATIC_ROUTE_META) {
      if (routeEnabled(features, st.path) && !writtenRoutes.has(st.path)) {
        throw new Error(`Missing required static OG shell for enabled route: ${st.path}`);
      }
    }
  }

  return written;
}

function parseReadingsDays(raw) {
  const n = Number.parseInt(raw, 10);
  return Number.isFinite(n) && n >= 0 ? n : DEFAULT_READINGS_DAYS;
}

function parseArgs(argv) {
  const opts = {
    buildDir: 'build/web',
    exportPath: '',
    seedPath: 'assets/seed/seed.json',
    readingsDir: '',
    readingsDays: DEFAULT_READINGS_DAYS,
    origin: DEFAULT_ORIGIN,
    verify: false,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const a = argv[i];
    if (a === '--build-dir' && argv[i + 1]) opts.buildDir = argv[++i];
    else if (a === '--export' && argv[i + 1]) opts.exportPath = argv[++i];
    else if (a === '--seed' && argv[i + 1]) opts.seedPath = argv[++i];
    else if (a === '--readings-dir' && argv[i + 1]) opts.readingsDir = argv[++i];
    else if (a === '--readings-days' && argv[i + 1]) opts.readingsDays = parseReadingsDays(argv[++i]);
    else if (a.startsWith('--readings-days=')) opts.readingsDays = parseReadingsDays(a.slice(16));
    else if (a === '--origin' && argv[i + 1]) opts.origin = argv[++i];
    else if (a === '--verify') opts.verify = true;
  }
  return opts;
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  const opts = parseArgs(process.argv.slice(2));
  const written = generateOgShells(opts);
  console.log(`Generated ${written.length} static OG HTML shells in ${opts.buildDir}`);
}
