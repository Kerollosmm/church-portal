import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

import {
  escapeHtml,
  generateOgShells,
  isAllowedOgImageUrl,
  pickOgImage,
  readImageDimensions,
  rewriteHeadMeta,
  verifyOgShellHtml,
} from './gen_og_shells.mjs';

const SAMPLE_INDEX_HTML = `<!DOCTYPE html>
<html lang="ar">
<head>
  <base href="/">
  <meta charset="UTF-8">
  <meta name="description" content="وصف الكنيسة الافتراضي">
  <meta property="og:site_name" content="كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود">
  <meta property="og:title" content="كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود">
  <meta property="og:description" content="مواعيد القداسات والاجتماعات وطرق التواصل — العصافرة قبلي، الإسكندرية">
  <meta property="og:type" content="website">
  <meta property="og:url" content="https://maximos-domadios-church.web.app/">
  <meta property="og:image" content="https://maximos-domadios-church.web.app/og-image.jpg">
  <meta property="og:image:width" content="1200">
  <meta property="og:image:height" content="630">
  <meta property="og:image:alt" content="ختم كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود">
  <meta name="twitter:card" content="summary_large_image">
  <meta name="twitter:title" content="كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود">
  <meta name="twitter:image" content="https://maximos-domadios-church.web.app/og-image.jpg">
  <link rel="canonical" href="https://maximos-domadios-church.web.app/">
  <title>كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود</title>
</head>
<body>
  <div id="splash"><h1>كنيسة القديسين</h1></div>
  <script src="flutter_bootstrap.js" async></script>
</body>
</html>
`;

test('escapeHtml escapes &, <, >, quotes, and collapses newlines', () => {
  assert.equal(
    escapeHtml('A & B "<script>alert(\'x\')</script>"\nline2'),
    'A &amp; B &quot;&lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt;&quot; line2'
  );
});

test('pickOgImage enforces HTTPS host allowlist and falls back for unapproved, inline, or unsafe URLs', () => {
  const origin = 'https://maximos-domadios-church.web.app';
  const fallback = `${origin}/og-image.jpg`;

  assert.equal(
    pickOgImage({ url: `${origin}/art/saint-moses-black.webp` }, origin),
    `${origin}/art/saint-moses-black.webp`
  );
  assert.equal(
    pickOgImage({ url: '/media/milestones/pope-visit-9703.webp' }, origin),
    `${origin}/media/milestones/pope-visit-9703.webp`
  );
  assert.equal(
    pickOgImage({ url: 'https://firebasestorage.googleapis.com/v0/b/app/o/pic.jpg' }, origin),
    'https://firebasestorage.googleapis.com/v0/b/app/o/pic.jpg'
  );
  assert.equal(pickOgImage({ url: 'https://st-takla.org/Gallery/moses.jpg' }, origin), fallback);
  assert.equal(pickOgImage({ url: 'https://media.elwatannews.com/pope.jpg' }, origin), fallback);
  assert.equal(pickOgImage({ url: 'https://cdn.example.org/pic.jpg' }, origin), fallback);
  assert.equal(pickOgImage({ url: '//evil.example/pic.jpg' }, origin), fallback);
  assert.equal(pickOgImage({ mode: 'inline', mediaId: 'media_1' }, origin), fallback);
  assert.equal(pickOgImage({ url: 'http://maximos-domadios-church.web.app/a.jpg' }, origin), fallback);
  assert.equal(pickOgImage({ url: 'javascript:alert(1)' }, origin), fallback);
  assert.equal(pickOgImage(null, origin), fallback);
  assert.equal(isAllowedOgImageUrl(`${origin}/og-image.jpg`, origin), true);
  assert.equal(isAllowedOgImageUrl('https://st-takla.org/a.jpg', origin), false);
});

test('rewriteHeadMeta updates head tags and preserves <base href="/"> and flutter_bootstrap.js', () => {
  const html = rewriteHeadMeta(SAMPLE_INDEX_HTML, {
    title: 'أبونا <مينا> & "الخدمة"',
    description: 'سيرة أبونا\n"العظيم"',
    url: 'https://maximos-domadios-church.web.app/about/priests/fr-mina',
    image: 'https://maximos-domadios-church.web.app/og-image.jpg',
  });

  assert.match(html, /<base href="\/">/);
  assert.match(html, /<script src="flutter_bootstrap\.js" async><\/script>/);
  assert.match(html, /<title>أبونا &lt;مينا&gt; &amp; &quot;الخدمة&quot;<\/title>/);
  assert.match(
    html,
    /<meta property="og:title" content="أبونا &lt;مينا&gt; &amp; &quot;الخدمة&quot;">/
  );
  assert.match(
    html,
    /<meta name="description" content="سيرة أبونا &quot;العظيم&quot;">/
  );
  assert.match(
    html,
    /<meta property="og:description" content="سيرة أبونا &quot;العظيم&quot;">/
  );
  assert.match(
    html,
    /<meta property="og:url" content="https:\/\/maximos-domadios-church\.web\.app\/about\/priests\/fr-mina">/
  );
  assert.match(
    html,
    /<link rel="canonical" href="https:\/\/maximos-domadios-church\.web\.app\/about\/priests\/fr-mina">/
  );
  assert.match(html, /<meta property="og:image:width" content="1200">/);
  assert.match(html, /<meta property="og:image:height" content="630">/);
  assert.doesNotMatch(html, /<script>alert/);

  const measuredImageHtml = rewriteHeadMeta(SAMPLE_INDEX_HTML, {
    title: 'أبونا <مينا>',
    description: 'سيرة أبونا',
    url: 'https://maximos-domadios-church.web.app/about/priests/fr-mina',
    image: 'https://maximos-domadios-church.web.app/art/saint-moses-black.webp',
    imageWidth: 800,
    imageHeight: 600,
  });
  assert.match(
    measuredImageHtml,
    /<meta property="og:image" content="https:\/\/maximos-domadios-church\.web\.app\/art\/saint-moses-black\.webp">/
  );
  assert.match(measuredImageHtml, /<meta property="og:image:width" content="800">/);
  assert.match(measuredImageHtml, /<meta property="og:image:height" content="600">/);
  assert.match(
    measuredImageHtml,
    /<meta property="og:image:alt" content="أبونا &lt;مينا&gt;">/
  );
});

test('generateOgShells emits expected route shells, escapes Firestore text, and enforces visibility gates', () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'og-shells-'));
  try {
    const buildDir = path.join(tmp, 'web');
    const readingsDir = path.join(buildDir, 'data', 'readings');
    fs.mkdirSync(readingsDir, { recursive: true });
    fs.writeFileSync(path.join(buildDir, 'index.html'), SAMPLE_INDEX_HTML, 'utf8');

    fs.writeFileSync(
      path.join(readingsDir, '2026-12-03.json'),
      JSON.stringify({
        date: '2026-12-03',
        coptic: '٢٤ هاتور ١٧٤٣',
        titleAr: 'تذكار الأربعة والعشرين قسيسًا',
      }),
      'utf8'
    );

    const exportPath = path.join(tmp, 'export.json');
    fs.writeFileSync(
      exportPath,
      JSON.stringify({
        exportedAt: '2026-12-02T12:00:00.000Z',
        features: {
          sections: {
            schedule: true,
            meetings: true,
            activities: true,
            services: true,
            priests: true,
            departedPriests: false,
            saints: true,
            milestones: true,
            customSections: true,
            customPages: true,
            history: true,
            contactInfo: false,
            socials: false,
            contactForm: false,
          },
        },
        meetings: [
          { id: 'youth', data: { nameAr: 'اجتماع الشباب', descAr: 'أسبوعي كل جمعة', visible: true } },
        ],
        activities: [
          { id: 'choir', data: { titleAr: 'كورال "القديسين"', descAr: 'بروفة أسبوعية', visible: true } },
        ],
        facilities: [
          { id: 'nursery', data: { nameAr: 'الحضانة', descAr: 'رعاية يومية', visible: true } },
          { id: 'empty-fac', data: { nameAr: 'خدمة فارغة', visible: true } },
        ],
        priests: [
          {
            id: 'fr-mina',
            data: {
              name: 'القمص مينا <تجربة>',
              bioAr: 'كاهن بالكنيسة & راعي',
              status: 'serving',
              visible: true,
              image: { mode: 'inline', mediaId: 'm1' },
            },
          },
          {
            id: 'fr-departed',
            data: { name: 'متنيح', status: 'departed', visible: true },
          },
          {
            id: 'fr-hidden',
            data: { name: 'مخفي', status: 'serving', visible: false },
          },
          {
            id: '../evil',
            data: { name: 'Traversal', status: 'serving', visible: true },
          },
        ],
        saints: [
          {
            id: 'st-moses',
            data: {
              nameAr: 'الأنبا موسى الأسود',
              visible: true,
              image: { url: 'https://st-takla.org/moses.jpg' },
            },
          },
        ],
        milestones: [],
        categories: [
          { id: 'cat-1', data: { slug: 'youth-trips', nameAr: 'رحلات الشباب', introAr: 'رحلات الصيف', visible: true } },
          { id: 'cat-empty', data: { slug: 'empty-sec', nameAr: 'قسم فارغ', visible: true } },
        ],
        entries: [
          { id: 'e1', data: { categoryId: 'cat-1', titleAr: 'رحلة وادي النطرون', visible: true } },
        ],
        pages: [
          {
            id: 'p-later',
            data: {
              slug: 'guide',
              order: 10,
              titleAr: 'دليل متأخر',
              blocks: ['paragraph\u001fوصف متأخر\u001f\u001f\u001f\u001f\u001f'],
              visible: true,
            },
          },
          {
            id: 'p-first',
            data: {
              slug: 'guide',
              order: 1,
              titleAr: 'دليل أول',
              blocks: ['paragraph\u001fفقرة مخزنة بالفاصل\u001fStored text\u001f\u001f\u001f\u001f'],
              visible: true,
            },
          },
          {
            id: 'p1',
            data: {
              slug: 'donations',
              titleAr: 'التبرعات',
              subtitleAr: 'طرق المساهمة في مبنى الكنيسة',
              visible: true,
              image: { url: 'https://firebasestorage.googleapis.com/v0/b/asafra/o/donate.jpg' },
            },
          },
        ],
      }),
      'utf8'
    );

    const written = generateOgShells({
      buildDir,
      exportPath,
      readingsDir,
    });

    assert.ok(fs.existsSync(path.join(buildDir, 'mass-schedule.html')));
    assert.ok(fs.existsSync(path.join(buildDir, 'about', 'priests', 'fr-mina.html')));
    assert.ok(fs.existsSync(path.join(buildDir, 'public-services', 'nursery.html')));
    assert.ok(fs.existsSync(path.join(buildDir, 'section', 'youth-trips.html')));
    assert.ok(fs.existsSync(path.join(buildDir, 'page', 'donations.html')));
    assert.ok(fs.existsSync(path.join(buildDir, 'readings', '2026-12-03.html')));

    // Excluded by gates / visibility / emptiness / traversal guard
    assert.equal(fs.existsSync(path.join(buildDir, 'contact.html')), false);
    assert.equal(fs.existsSync(path.join(buildDir, 'public-services', 'empty-fac.html')), false);
    assert.equal(fs.existsSync(path.join(buildDir, 'about', 'priests', 'fr-departed.html')), false);
    assert.equal(fs.existsSync(path.join(buildDir, 'about', 'priests', 'fr-hidden.html')), false);
    assert.equal(fs.existsSync(path.join(buildDir, 'section', 'empty-sec.html')), false);
    assert.equal(fs.existsSync(path.join(buildDir, 'about', 'evil.html')), false);

    const priestHtml = fs.readFileSync(path.join(buildDir, 'about', 'priests', 'fr-mina.html'), 'utf8');
    assert.match(priestHtml, /القمص مينا &lt;تجربة&gt;/);
    assert.match(priestHtml, /كاهن بالكنيسة &amp; راعي/);
    assert.match(priestHtml, /<meta property="og:image" content="https:\/\/maximos-domadios-church\.web\.app\/og-image\.jpg">/);
    assert.match(priestHtml, /<meta property="og:url" content="https:\/\/maximos-domadios-church\.web\.app\/about\/priests\/fr-mina">/);
    assert.match(priestHtml, /<link rel="canonical" href="https:\/\/maximos-domadios-church\.web\.app\/about\/priests\/fr-mina">/);
    assert.match(priestHtml, /<base href="\/">/);
    assert.match(priestHtml, /flutter_bootstrap\.js/);

    const pageHtml = fs.readFileSync(path.join(buildDir, 'page', 'donations.html'), 'utf8');
    assert.match(
      pageHtml,
      /<meta property="og:image" content="https:\/\/firebasestorage\.googleapis\.com\/v0\/b\/asafra\/o\/donate\.jpg">/
    );

    const saintHtml = fs.readFileSync(path.join(buildDir, 'about', 'saints', 'st-moses.html'), 'utf8');
    assert.match(
      saintHtml,
      /<meta property="og:image" content="https:\/\/maximos-domadios-church\.web\.app\/og-image\.jpg">/
    );
    assert.match(saintHtml, /<meta property="og:image:width" content="1200">/);
    assert.match(saintHtml, /<meta property="og:image:height" content="630">/);

    assert.ok(fs.existsSync(path.join(buildDir, 'notifications.html')));
    assert.ok(fs.existsSync(path.join(buildDir, 'ask.html')));
    assert.ok(fs.existsSync(path.join(buildDir, 'search.html')));

    // 30-day rolling window anchored at exportedAt (2026-12-02) generates 2026-12-01..2027-01-01
    assert.ok(fs.existsSync(path.join(buildDir, 'readings', '2027-01-01.html')));

    const guideHtml = fs.readFileSync(path.join(buildDir, 'page', 'guide.html'), 'utf8');
    assert.match(guideHtml, /دليل أول/);
    assert.doesNotMatch(guideHtml, /دليل متأخر/);
    assert.match(guideHtml, /<meta property="og:description" content="فقرة مخزنة بالفاصل">/);

    const readingHtml = fs.readFileSync(path.join(buildDir, 'readings', '2026-12-03.html'), 'utf8');
    assert.match(readingHtml, /تذكار الأربعة والعشرين قسيسًا/);
    assert.match(readingHtml, /<meta property="og:url" content="https:\/\/maximos-domadios-church\.web\.app\/readings\/2026-12-03">/);

    assert.ok(written.length >= 10);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('replaceTagByAttr ignores HTML comments and every real-template shell has one canonical equal to og:url', () => {
  const commentedHtml = `<!DOCTYPE html>
<html lang="ar">
<head>
  <!-- Comment mentioning <link rel="canonical"> and <meta property="og:url" content="old"> -->
  <meta property="og:title" content="Old">
  <meta property="og:description" content="Old">
  <meta property="og:url" content="https://maximos-domadios-church.web.app/">
  <meta property="og:image" content="https://maximos-domadios-church.web.app/og-image.jpg">
  <meta name="twitter:title" content="Old">
  <meta name="twitter:image" content="https://maximos-domadios-church.web.app/og-image.jpg">
  <link rel="canonical" href="https://maximos-domadios-church.web.app/">
  <title>Old</title>
</head>
<body><script src="flutter_bootstrap.js" async></script></body>
</html>`;

  const routeUrl = 'https://maximos-domadios-church.web.app/mass-schedule';
  const rewritten = rewriteHeadMeta(commentedHtml, {
    title: 'مواعيد القداسات',
    description: 'القداسات',
    url: routeUrl,
    image: 'https://maximos-domadios-church.web.app/og-image.jpg',
  });
  const withoutComments = rewritten.replace(/<!--[\s\S]*?-->/g, '');
  const canonicals = [...withoutComments.matchAll(/<link\b[^>]*\brel=(["'])canonical\1[^>]*>/gi)];
  assert.equal(canonicals.length, 1);
  assert.match(canonicals[0][0], /href="https:\/\/maximos-domadios-church\.web\.app\/mass-schedule"/);
  assert.match(rewritten, /<!-- Comment mentioning <link rel="canonical"> and <meta property="og:url" content="old"> -->/);

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'og-shells-real-'));
  try {
    const buildDir = path.join(tmp, 'web');
    const readingsDir = path.join(buildDir, 'data', 'readings');
    fs.mkdirSync(readingsDir, { recursive: true });
    fs.copyFileSync(path.resolve('web/index.html'), path.join(buildDir, 'index.html'));
    fs.writeFileSync(
      path.join(readingsDir, '2026-12-02.json'),
      JSON.stringify({ date: '2026-12-02', coptic: '23/3/1743', titleAr: '' }),
      'utf8'
    );

    const written = generateOgShells({
      buildDir,
      seedPath: path.resolve('assets/seed/seed.json'),
      readingsDir,
      verify: true,
    });
    assert.ok(written.length >= 40);

    const noIndexFiles = new Set([
      path.join(buildDir, 'search.html'),
      path.join(buildDir, 'notifications.html'),
    ]);
    for (const entry of written) {
      const shell = fs.readFileSync(entry.file, 'utf8').replace(/<!--[\s\S]*?-->/g, '');
      const canonicalTags = [...shell.matchAll(/<link\b[^>]*\brel=(["'])canonical\1[^>]*\bhref=(["'])([^"']+)\2[^>]*>/gi)];
      const ogUrlTags = [...shell.matchAll(/<meta\b[^>]*\bproperty=(["'])og:url\1[^>]*\bcontent=(["'])([^"']+)\2[^>]*>/gi)];
      const robotsTags = [...shell.matchAll(/<meta\b[^>]*\bname=(["'])robots\1[^>]*\bcontent=(["'])([^"']+)\2[^>]*>/gi)];
      assert.equal(ogUrlTags.length, 1, `Expected 1 og:url tag in ${entry.file}`);
      if (noIndexFiles.has(entry.file)) {
        assert.equal(canonicalTags.length, 0, `Expected 0 canonical tags in noIndex shell ${entry.file}`);
        assert.equal(robotsTags.length, 1, `Expected 1 robots tag in noIndex shell ${entry.file}`);
        assert.equal(robotsTags[0][3], 'noindex');
      } else {
        assert.equal(canonicalTags.length, 1, `Expected 1 canonical tag in ${entry.file}`);
        assert.equal(canonicalTags[0][3], ogUrlTags[0][3], `Canonical href mismatch in ${entry.file}`);
        assert.equal(robotsTags.length, 0, `Unexpected robots tag in indexable shell ${entry.file}`);
      }
    }
    assert.ok(fs.existsSync(path.join(buildDir, 'notifications.html')));
    assert.ok(fs.existsSync(path.join(buildDir, 'ask.html')));
    assert.ok(fs.existsSync(path.join(buildDir, 'search.html')));
    const readingsFiles = fs.readdirSync(path.join(buildDir, 'readings')).filter((f) => f.endsWith('.html'));
    assert.ok(readingsFiles.length >= 30, `Expected >= 30 readings shells, got ${readingsFiles.length}`);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('local Hosting images include measured width and height and honor feature gates for /notifications and /ask', () => {
  const ogDims = readImageDimensions(path.resolve('web/og-image.jpg'));
  assert.deepEqual(ogDims, { width: 1200, height: 630 });

  const saintDims = readImageDimensions(path.resolve('web/art/saint-moses-black.webp'));
  assert.ok(saintDims && saintDims.width > 0 && saintDims.height > 0);

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'og-shells-local-img-'));
  try {
    const buildDir = path.join(tmp, 'web');
    fs.mkdirSync(path.join(buildDir, 'art'), { recursive: true });
    fs.copyFileSync(path.resolve('web/index.html'), path.join(buildDir, 'index.html'));
    fs.copyFileSync(
      path.resolve('web/art/saint-moses-black.webp'),
      path.join(buildDir, 'art', 'saint-moses-black.webp')
    );

    const exportPath = path.join(tmp, 'export.json');
    fs.writeFileSync(
      exportPath,
      JSON.stringify({
        exportedAt: '2026-12-02T12:00:00.000Z',
        features: { pushSettings: { enabled: false }, sections: { assistant: false, saints: true } },
        saints: [
          {
            id: 'moses-black',
            data: {
              nameAr: 'الأنبا موسى الأسود',
              visible: true,
              image: { url: 'https://maximos-domadios-church.web.app/art/saint-moses-black.webp' },
            },
          },
        ],
      }),
      'utf8'
    );

    generateOgShells({ buildDir, exportPath, readingsDays: 0, verify: true });

    assert.equal(fs.existsSync(path.join(buildDir, 'notifications.html')), false);
    assert.equal(fs.existsSync(path.join(buildDir, 'ask.html')), false);
    assert.ok(fs.existsSync(path.join(buildDir, 'search.html')));

    const mosesHtml = fs.readFileSync(path.join(buildDir, 'about', 'saints', 'moses-black.html'), 'utf8');
    assert.match(mosesHtml, new RegExp(`<meta property="og:image:width" content="${saintDims.width}">`));
    assert.match(mosesHtml, new RegExp(`<meta property="og:image:height" content="${saintDims.height}">`));
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('verifyOgShellHtml rejects unapproved og:image hosts and missing og:image dimensions', () => {
  const badHostHtml = SAMPLE_INDEX_HTML.replace(
    'https://maximos-domadios-church.web.app/og-image.jpg',
    'https://st-takla.org/broken.jpg'
  );
  assert.throws(
    () => verifyOgShellHtml(badHostHtml, 'https://maximos-domadios-church.web.app/'),
    /unapproved og:image/i
  );

  const missingDimsHtml = SAMPLE_INDEX_HTML.replace(/<meta property="og:image:width"[^>]*>\n/, '');
  assert.throws(
    () => verifyOgShellHtml(missingDimsHtml, 'https://maximos-domadios-church.web.app/'),
    /og:image dimensions/i
  );
});

test('noIndex shells emit robots noindex, omit canonical, and pass verification', () => {
  const html = rewriteHeadMeta(SAMPLE_INDEX_HTML, {
    title: 'البحث — كنيسة القديسين',
    description: 'ابحث في محتوى الكنيسة.',
    url: 'https://maximos-domadios-church.web.app/search',
    image: 'https://maximos-domadios-church.web.app/og-image.jpg',
    noIndex: true,
  });
  assert.doesNotMatch(html, /rel="canonical"/i);
  assert.match(html, /<meta name="robots" content="noindex">/i);
  verifyOgShellHtml(html, 'https://maximos-domadios-church.web.app/search', { noIndex: true });

  assert.throws(
    () => verifyOgShellHtml(SAMPLE_INDEX_HTML, 'https://maximos-domadios-church.web.app/', { noIndex: true }),
    /canonical|noindex/i
  );
});
