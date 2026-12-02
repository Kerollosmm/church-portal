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

const ROUTE_SECTIONS = {
  '/mass-schedule': ['schedule'],
  '/church-education': ['meetings'],
  '/church-activities': ['activities'],
  '/public-services': ['services'],
  '/about': ['history', 'saints', 'priests', 'departedPriests', 'milestones'],
  '/contact': ['contactInfo', 'socials', 'contactForm'],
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
    path: '/contact',
    title: 'التواصل والخريطة',
    description: 'أرقام التليفون، العنوان بشارع 45 العصافرة قبلي، الخريطة، ونموذج التواصل.',
  },
  {
    path: '/readings',
    title: 'القطمارس وآية اليوم',
    description: 'القراءات الكنسية اليومية (القطمارس) وآية اليوم من الكنيسة.',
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

export function pickOgImage(image, origin = DEFAULT_ORIGIN, fallbackUrl) {
  const base = origin.replace(/\/+$/, '');
  const fallback = fallbackUrl || `${base}/og-image.jpg`;
  const raw =
    typeof image === 'string'
      ? image
      : image && typeof image === 'object'
        ? image.url
        : '';
  if (typeof raw !== 'string' || !raw.trim()) return fallback;
  try {
    const parsed = new URL(raw.trim());
    if (parsed.protocol === 'https:') return parsed.toString();
  } catch {
    return fallback;
  }
  return fallback;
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

export function rewriteHeadMeta(templateHtml, { title, description, url, image }) {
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
  const isCustomImage = Boolean(image) && !/\/og-image\.jpg(?:[?#].*)?$/i.test(image.trim());
  if (isCustomImage) {
    out = removeTagByAttr(out, 'meta', 'property', 'og:image:width');
    out = removeTagByAttr(out, 'meta', 'property', 'og:image:height');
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
  out = replaceTagByAttr(
    out,
    'link',
    'rel',
    'canonical',
    `<link rel="canonical" href="${safeUrl}">`
  );
  return out;
}

function buildRouteSpecs({ exportData, seedData, readingsDir, origin }) {
  const base = origin.replace(/\/+$/, '');
  const features = exportData?.features ?? seedData?.settings?.features ?? {};
  const church = seedData?.settings?.church ?? {};
  const siteName = str(church.nameAr) || DEFAULT_SITE_NAME;
  const fallbackImg = `${base}/og-image.jpg`;
  const nowMs = parseDateMs(exportData?.exportedAt) ?? Date.now();

  const specs = new Map();
  const add = (routePath, title, description, image) => {
    if (!routePath || routePath === '/' || specs.has(routePath)) return;
    specs.set(routePath, {
      routePath,
      url: `${base}${routePath}`,
      title: `${title} — ${siteName}`,
      description: description || DEFAULT_DESCRIPTION,
      image: pickOgImage(image, base, fallbackImg),
    });
  };

  for (const st of STATIC_ROUTE_META) {
    if (routeEnabled(features, st.path)) {
      add(st.path, st.title, st.description, null);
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

  if (readingsDir && fs.existsSync(readingsDir)) {
    for (const entry of fs.readdirSync(readingsDir, { withFileTypes: true })) {
      if (!entry.isFile() || !entry.name.endsWith('.json')) continue;
      const dateIso = entry.name.slice(0, -5);
      if (!ISO_DATE_RE.test(dateIso)) continue;
      try {
        const parsed = JSON.parse(
          fs.readFileSync(path.join(readingsDir, entry.name), 'utf8')
        );
        const feast = str(parsed.titleAr) || str(parsed.titleEn);
        const coptic = str(parsed.copticDateAr) || str(parsed.coptic);
        const titleParts = ['قراءات اليوم', coptic || dateIso, feast ? `(${feast})` : ''].filter(
          Boolean
        );
        const descParts = [
          'القراءات الكنسية اليومية (القطمارس)',
          feast,
          coptic,
          dateIso,
        ].filter(Boolean);
        add(`/readings/${dateIso}`, titleParts.join(' '), descParts.join(' — '), null);
      } catch {
        // Ignore unreadable/corrupt readings files so deploy never breaks.
      }
    }
  }

  return Array.from(specs.values());
}

export function verifyOgShellHtml(html, expectedUrl) {
  const escapedUrl = escapeHtml(expectedUrl);
  const ogUrl = `<meta property="og:url" content="${escapedUrl}">`;
  const canonical = `<link rel="canonical" href="${escapedUrl}">`;
  const withoutComments = html.replace(/<!--[\s\S]*?-->/g, '');
  if (!withoutComments.includes(ogUrl)) {
    throw new Error(`Missing expected og:url in shell: ${expectedUrl}`);
  }
  const canonicalTags = [...withoutComments.matchAll(/<link\b[^>]*\brel=(["'])canonical\1[^>]*>/gi)];
  if (canonicalTags.length !== 1 || canonicalTags[0][0] !== canonical) {
    throw new Error(`Missing or mismatched canonical link in shell: ${expectedUrl}`);
  }
  if (!withoutComments.includes('flutter_bootstrap.js')) {
    throw new Error(`Missing flutter_bootstrap.js in shell: ${expectedUrl}`);
  }
}

export function generateOgShells({
  buildDir = 'build/web',
  exportPath = '',
  seedPath = '',
  readingsDir = '',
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

  const specs = buildRouteSpecs({
    exportData,
    seedData,
    readingsDir: readingsDir || path.join(buildDir, 'data', 'readings'),
    origin,
  });

  const resolvedRoot = path.resolve(buildDir);
  const written = [];

  for (const spec of specs) {
    const rel = spec.routePath.replace(/^\/+/, '');
    if (!rel || rel.split('/').some((seg) => !isSafePathSegment(seg))) continue;
    const outFile = path.resolve(resolvedRoot, `${rel}.html`);
    if (!outFile.startsWith(resolvedRoot + path.sep)) continue;

    fs.mkdirSync(path.dirname(outFile), { recursive: true });
    const html = rewriteHeadMeta(templateHtml, spec);
    if (verify) {
      verifyOgShellHtml(html, spec.url);
    }
    fs.writeFileSync(outFile, html, 'utf8');
    written.push({ file: outFile, routePath: spec.routePath, url: spec.url });
  }

  return written;
}

function parseArgs(argv) {
  const opts = {
    buildDir: 'build/web',
    exportPath: '',
    seedPath: 'assets/seed/seed.json',
    readingsDir: '',
    origin: DEFAULT_ORIGIN,
    verify: false,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const a = argv[i];
    if (a === '--build-dir' && argv[i + 1]) opts.buildDir = argv[++i];
    else if (a === '--export' && argv[i + 1]) opts.exportPath = argv[++i];
    else if (a === '--seed' && argv[i + 1]) opts.seedPath = argv[++i];
    else if (a === '--readings-dir' && argv[i + 1]) opts.readingsDir = argv[++i];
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
