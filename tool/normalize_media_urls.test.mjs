// Pure-function unit tests for tool/normalize_media_urls.mjs (Node 22+).
// Runs via: node --test tool/normalize_media_urls.test.mjs

import { describe, test } from 'node:test';
import assert from 'node:assert/strict';

import {
  LEGACY_MEDIA_PREFIXES,
  TARGET_COLLECTIONS,
  TARGET_SETTINGS_DOCS,
  normalizeDocFields,
  normalizeMediaUrlString,
  normalizePageBlockString,
  normalizeValue,
  parseCliArgs,
} from './normalize_media_urls.mjs';

describe('normalizeMediaUrlString', () => {
  test('converts all legacy site-host /media/ URLs to relative /media/ paths', () => {
    assert.deepEqual(LEGACY_MEDIA_PREFIXES, [
      'https://maximos-domadios-church.web.app/media/',
      'https://maximos-domadios-church.firebaseapp.com/media/',
      'https://asafra-church-portal.web.app/media/',
    ]);
    assert.equal(
      normalizeMediaUrlString('https://maximos-domadios-church.web.app/media/milestones/pope-visit-9703.webp'),
      '/media/milestones/pope-visit-9703.webp',
    );
    assert.equal(
      normalizeMediaUrlString('https://maximos-domadios-church.firebaseapp.com/media/priests/fr-mina.webp?v=2#top'),
      '/media/priests/fr-mina.webp?v=2#top',
    );
    assert.equal(
      normalizeMediaUrlString('https://asafra-church-portal.web.app/media/saints/moses.webp'),
      '/media/saints/moses.webp',
    );
  });

  test('leaves already-relative, Pages, external, and unsafe traversal URLs untouched', () => {
    const untouched = [
      '/media/milestones/pope-visit-9703.webp',
      'https://maximos-domadios-church.pages.dev/media/milestones/pope-visit-9703.webp',
      'https://firebasestorage.googleapis.com/v0/b/asafra/o/media%2Fa.jpg',
      'https://st-takla.org/Gallery/foo.jpg',
      'https://www.youtube.com/watch?v=123',
      'https://maximos-domadios-church.web.app/art/saint-moses-black.webp',
      'https://maximos-domadios-church.web.app/media/../secret.webp',
      'https://maximos-domadios-church.web.app/media//double.webp',
      'https://maximos-domadios-church.web.app.evil.example/media/x.webp',
      '',
    ];
    for (const url of untouched) {
      assert.equal(normalizeMediaUrlString(url), url, `should leave unchanged: ${url}`);
    }
  });
});

describe('normalizePageBlockString', () => {
  test('rewrites segment 3 only on image blocks and leaves other blocks untouched', () => {
    const sep = '\u001f';
    const imageBlock = [
      'image',
      'صورة الزيارة',
      'Visit photo',
      'https://maximos-domadios-church.web.app/media/milestones/pope-visit-9712.webp',
      '',
      '',
      '',
    ].join(sep);
    const expected = [
      'image',
      'صورة الزيارة',
      'Visit photo',
      '/media/milestones/pope-visit-9712.webp',
      '',
      '',
      '',
    ].join(sep);
    assert.equal(normalizePageBlockString(imageBlock), expected);
    assert.equal(normalizePageBlockString(expected), expected);

    const linkBlock = [
      'link',
      'رابط',
      'Link',
      'https://maximos-domadios-church.web.app/media/milestones/pope-visit-9712.webp',
      '',
      '',
      '',
    ].join(sep);
    assert.equal(normalizePageBlockString(linkBlock), linkBlock);
  });
});

describe('normalizeValue & normalizeDocFields', () => {
  test('recursively normalizes nested image/gallery maps without mutating input and is idempotent', () => {
    const original = {
      titleAr: 'زيارة البابا',
      image: {
        source: 'url',
        url: 'https://maximos-domadios-church.web.app/media/milestones/pope-visit-9703.webp',
        alt: 'cover',
      },
      gallery: [
        {
          source: 'url',
          url: 'https://maximos-domadios-church.firebaseapp.com/media/milestones/pope-visit-9712.webp',
        },
        {
          source: 'url',
          url: 'https://st-takla.org/external.jpg',
        },
        {
          source: 'inline',
          mediaId: 'abc123',
        },
      ],
      externalUrl: 'https://youtube.com/watch?v=abc',
      updatedAt: new Date('2026-12-01T00:00:00Z'),
    };
    const snapshot = structuredClone(original);

    const first = normalizeDocFields(original, { collection: 'milestones' });
    assert.equal(first.changed, true);
    assert.deepEqual(original, snapshot, 'must not mutate input doc');
    assert.deepEqual(Object.keys(first.updates).sort(), ['gallery', 'image']);
    assert.equal(first.updates.image.url, '/media/milestones/pope-visit-9703.webp');
    assert.equal(first.updates.gallery[0].url, '/media/milestones/pope-visit-9712.webp');
    assert.equal(first.updates.gallery[1].url, 'https://st-takla.org/external.jpg');
    assert.equal(first.updates.gallery[2].mediaId, 'abc123');
    assert.equal(first.diffs.length, 2);

    const second = normalizeDocFields({ ...original, ...first.updates }, { collection: 'milestones' });
    assert.equal(second.changed, false);
    assert.deepEqual(second.updates, {});
    assert.deepEqual(second.diffs, []);
  });

  test('normalizes pages.blocks image blocks, photoUrl, and heroImageUrl cleanly', () => {
    const sep = '\u001f';
    const pageDoc = {
      blocks: [
        ['heading', 'عنوان', 'Heading', '', '', '', ''].join(sep),
        [
          'image',
          'وصف',
          'Caption',
          'https://asafra-church-portal.web.app/media/pages/hall.webp',
          '',
          '',
          '',
        ].join(sep),
      ],
    };
    const pageRes = normalizeDocFields(pageDoc, { collection: 'pages' });
    assert.equal(pageRes.changed, true);
    assert.equal(pageRes.updates.blocks[1].split(sep)[3], '/media/pages/hall.webp');

    const priestRes = normalizeDocFields({
      photoUrl: 'https://maximos-domadios-church.web.app/media/priests/abouna.webp',
    }, { collection: 'priests' });
    assert.equal(priestRes.changed, true);
    assert.equal(priestRes.updates.photoUrl, '/media/priests/abouna.webp');

    const churchRes = normalizeDocFields({
      heroImageUrl: 'https://maximos-domadios-church.web.app/media/hero.webp',
      mapsUrl: 'https://maps.google.com/?q=alex',
    }, { collection: 'settings' });
    assert.equal(churchRes.changed, true);
    assert.equal(churchRes.updates.heroImageUrl, '/media/hero.webp');
    assert.equal('mapsUrl' in churchRes.updates, false);
  });

  test('normalizeValue returns unchanged=false for primitives and clean maps', () => {
    assert.deepEqual(normalizeValue(42), { changed: false, value: 42, diffs: [] });
    assert.deepEqual(normalizeValue(null), { changed: false, value: null, diffs: [] });
    assert.deepEqual(
      normalizeValue({ url: '/media/ok.webp' }),
      { changed: false, value: { url: '/media/ok.webp' }, diffs: [] },
    );
  });
});

describe('CLI & collection discovery', () => {
  test('defaults to dry-run, enables apply explicitly, rejects conflicting flags', () => {
    assert.deepEqual(parseCliArgs([]), { apply: false });
    assert.deepEqual(parseCliArgs(['--dry-run']), { apply: false });
    assert.deepEqual(parseCliArgs(['--apply']), { apply: true });
    assert.throws(() => parseCliArgs(['--dry-run', '--apply']), /not both/);
  });

  test('scans all real content collections (excluding news alias) and settings/church', () => {
    for (const col of ['alerts', 'priests', 'milestones', 'saints', 'activities', 'facilities', 'meetings', 'seasons', 'categories', 'entries', 'pages', 'donations']) {
      assert.ok(TARGET_COLLECTIONS.includes(col), `missing collection ${col}`);
    }
    assert.equal(TARGET_COLLECTIONS.includes('news'), false);
    assert.deepEqual(TARGET_SETTINGS_DOCS, ['settings/church']);
  });
});
