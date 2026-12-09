// Unit tests for Firebase Messaging Service Worker (web/firebase-messaging-sw.js)
import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const {
  sanitizeLink,
  isForbiddenWebType,
  isWithinQuietHours,
  handlePushEvent,
  handleNotificationClick,
} = require('./firebase-messaging-sw.js');

test('sanitizeLink rejects non-relative or dangerous paths', () => {
  assert.equal(sanitizeLink(''), '/');
  assert.equal(sanitizeLink(null), '/');
  assert.equal(sanitizeLink('https://evil.com'), '/');
  assert.equal(sanitizeLink('//evil.com'), '/');
  assert.equal(sanitizeLink('//example.org'), '/');
  assert.equal(sanitizeLink('/\\example.org/canary'), '/');
  assert.equal(sanitizeLink('/foo\\bar'), '/');
  assert.equal(sanitizeLink('javascript:alert(1)'), '/');
  assert.equal(sanitizeLink('/'), '/');
  assert.equal(sanitizeLink('/valid/path'), '/valid/path');
  assert.equal(sanitizeLink('/valid/path?ref=1#hash'), '/valid/path?ref=1#hash');
  assert.equal(sanitizeLink('/church-education/id?ref=1&q=%20%2F%5C#hash'), '/church-education/id?ref=1&q=%20%2F%5C#hash');
  assert.equal(sanitizeLink('/with<tag>'), '/');
  assert.equal(sanitizeLink('/with\x00null'), '/');
  assert.equal(sanitizeLink('/with space'), '/');
});

test('isForbiddenWebType detects forbidden high-frequency types', () => {
  assert.equal(isForbiddenWebType('verse_daily'), true);
  assert.equal(isForbiddenWebType('katameros_daily'), true);
  assert.equal(isForbiddenWebType('feasts'), true);
  assert.equal(isForbiddenWebType('announcements'), false);
  assert.equal(isForbiddenWebType('seasons'), false);
  assert.equal(isForbiddenWebType('reminders'), false);
});

test('isWithinQuietHours correctly detects day vs overnight windows', () => {
  const quietOff = { enabled: false, start: '23:00', end: '07:00' };
  assert.equal(isWithinQuietHours(new Date('2026-11-09T23:30:00+02:00'), quietOff), false);

  const quietOvernight = { enabled: true, start: '23:00', end: '07:00' };
  // 23:30 Cairo -> in quiet hours
  assert.equal(isWithinQuietHours(new Date('2026-11-09T23:30:00+02:00'), quietOvernight), true);
  // 03:00 Cairo -> in quiet hours
  assert.equal(isWithinQuietHours(new Date('2026-11-09T03:00:00+02:00'), quietOvernight), true);
  // 06:59 Cairo -> in quiet hours
  assert.equal(isWithinQuietHours(new Date('2026-11-09T06:59:00+02:00'), quietOvernight), true);
  // 07:00 Cairo -> outside quiet hours
  assert.equal(isWithinQuietHours(new Date('2026-11-09T07:00:00+02:00'), quietOvernight), false);
  // 12:00 Cairo -> outside quiet hours
  assert.equal(isWithinQuietHours(new Date('2026-11-09T12:00:00+02:00'), quietOvernight), false);

  const quietDaytime = { enabled: true, start: '13:00', end: '15:00' };
  assert.equal(isWithinQuietHours(new Date('2026-11-09T14:00:00+02:00'), quietDaytime), true);
  assert.equal(isWithinQuietHours(new Date('2026-11-09T16:00:00+02:00'), quietDaytime), false);

  // Default start '22:00' and end '07:00' when omitted
  const quietDefaults = { enabled: true };
  assert.equal(isWithinQuietHours(new Date('2026-11-09T22:30:00+02:00'), quietDefaults), true);
  assert.equal(isWithinQuietHours(new Date('2026-11-09T21:59:00+02:00'), quietDefaults), false);
});

test('isWithinQuietHours evaluates Africa/Cairo wall clock regardless of process TZ', () => {
  const quietDefaults = { enabled: true };
  // 2026-11-29T20:30:00Z => Cairo 22:30 (inside 22:00-07:00), while UTC wall clock is 20:30 (outside)
  assert.equal(isWithinQuietHours(new Date('2026-11-29T20:30:00Z'), quietDefaults), true);

  // 2026-11-30T05:30:00Z => Cairo 07:30 (outside 22:00-07:00), while UTC wall clock is 05:30 (inside)
  assert.equal(isWithinQuietHours(new Date('2026-11-30T05:30:00Z'), quietDefaults), false);

  // 2026-11-30T04:30:00Z => Cairo 06:30 (inside 05:00-07:00), while UTC wall clock is 04:30 (outside)
  assert.equal(
    isWithinQuietHours(new Date('2026-11-30T04:30:00Z'), { enabled: true, start: '05:00', end: '07:00' }),
    true,
  );

  // Egypt DST (July, UTC+3): 2026-07-15T19:30:00Z => Cairo 22:30 (inside 22:00-07:00), UTC 19:30 (outside)
  assert.equal(isWithinQuietHours(new Date('2026-07-15T19:30:00Z'), quietDefaults), true);
});

test('handlePushEvent always shows visible notification (iOS WebKit requirement)', async () => {
  const shown = [];
  const postedMessages = [];

  const mockSelf = {
    registration: {
      showNotification: async (title, options) => {
        shown.push({ title, options });
      },
    },
    clients: {
      matchAll: async () => [
        {
          postMessage: (msg) => postedMessages.push(msg),
        },
      ],
    },
  };

  const pushEvent = {
    data: {
      json: () => ({
        data: {
          nid: 'msg_101',
          title: 'قداس باكر',
          body: 'يبدأ القداس بعد قليل',
          link: '/schedule',
          lang: 'ar',
          type: 'announcements',
        },
      }),
    },
  };

  await handlePushEvent(pushEvent, mockSelf);

  assert.equal(shown.length, 1);
  assert.equal(shown[0].title, 'قداس باكر');
  assert.equal(shown[0].options.body, 'يبدأ القداس بعد قليل');
  assert.equal(shown[0].options.tag, 'msg_101');
  assert.equal(shown[0].options.renotify, true);
  assert.equal(shown[0].options.data.link, '/schedule');
  assert.equal(postedMessages.length, 1);
  assert.equal(postedMessages[0].nid, 'msg_101');
});

test('handlePushEvent falls back to generic update on forbidden web type', async () => {
  const shown = [];
  const mockSelf = {
    registration: {
      showNotification: async (title, options) => {
        shown.push({ title, options });
      },
    },
    clients: {
      matchAll: async () => [],
    },
  };

  const pushEvent = {
    data: {
      json: () => ({
        data: {
          nid: 'msg_forbidden',
          title: 'آية اليوم',
          body: 'سريّة',
          link: '/verse',
          lang: 'ar',
          type: 'verse_daily', // Forbidden on web push!
        },
      }),
    },
  };

  await handlePushEvent(pushEvent, mockSelf);

  assert.equal(shown.length, 1);
  assert.equal(shown[0].title, 'تحديث من الكنيسة');
  assert.equal(shown[0].options.body, 'اضغط للاطلاع على التحديثات');
});

test('handleNotificationClick closes notification and focuses/opens window', async () => {
  let closed = false;
  let focused = false;
  const posted = [];

  const mockEvent = {
    notification: {
      close: () => {
        closed = true;
      },
      data: {
        link: '/schedule',
      },
    },
  };

  const mockSelf = {
    clients: {
      matchAll: async () => [
        {
          focus: async () => {
            focused = true;
          },
          postMessage: (msg) => {
            posted.push(msg);
          },
        },
      ],
      openWindow: async () => {},
    },
  };

  await handleNotificationClick(mockEvent, mockSelf);

  assert.equal(closed, true);
  assert.equal(focused, true);
  assert.equal(posted.length, 1);
  assert.equal(posted[0].type, 'open');
  assert.equal(posted[0].link, '/schedule');
});

test('handlePushEvent treats plural type "reminders" as reminder for quiet-hours bypass', async () => {
  // Mock indexedDB minimal read-only quietHours store so handlePushEvent reads remindersRespectQuietHours=false
  const prevIndexedDb = globalThis.indexedDB;
  globalThis.indexedDB = {
    open: () => {
      const req = { onupgradeneeded: null, onsuccess: null, onerror: null };
      setTimeout(() => {
        req.onsuccess?.({
          target: {},
        });
      }, 0);
      req.result = {
        transaction: () => ({
          objectStore: () => ({
            get: () => {
              const gReq = { onsuccess: null, onerror: null, result: { value: { enabled: true, start: '00:00', end: '23:59', remindersRespectQuietHours: false } } };
              setTimeout(() => gReq.onsuccess?.(), 0);
              return gReq;
            },
            put: () => {},
            index: () => ({ count: () => ({ onsuccess: null }) }),
          }),
          oncomplete: null,
          onerror: null,
        }),
      };
      return req;
    },
  };

  try {
    const shown = [];
    const mockSelf = {
      registration: {
        showNotification: async (title, options) => shown.push({ title, options }),
      },
      clients: { matchAll: async () => [] },
    };

    const pushEvent = {
      data: {
        json: () => ({
          data: {
            nid: 'rem_plural_1',
            title: 'تذكير بالقداس',
            body: 'يبدأ بعد ساعة',
            link: '/mass-schedule',
            lang: 'ar',
            type: 'reminders',
          },
        }),
      },
    };

    await handlePushEvent(pushEvent, mockSelf);

    assert.equal(shown.length, 1);
    assert.equal(shown[0].options.silent, false);
  } finally {
    globalThis.indexedDB = prevIndexedDb;
  }
});

test('handlePushEvent defaults remindersRespectQuietHours to false when omitted in quietHours', async () => {
  const prevIndexedDb = globalThis.indexedDB;
  globalThis.indexedDB = {
    open: () => {
      const req = { onupgradeneeded: null, onsuccess: null, onerror: null };
      setTimeout(() => req.onsuccess?.({ target: {} }), 0);
      req.result = {
        transaction: () => ({
          objectStore: () => ({
            get: () => {
              const gReq = {
                onsuccess: null,
                onerror: null,
                result: { value: { enabled: true, start: '00:00', end: '23:59' } },
              };
              setTimeout(() => gReq.onsuccess?.(), 0);
              return gReq;
            },
            put: () => {},
            index: () => ({ count: () => ({ onsuccess: null }) }),
          }),
          oncomplete: null,
          onerror: null,
        }),
      };
      return req;
    },
  };

  try {
    const shown = [];
    const mockSelf = {
      registration: { showNotification: async (title, options) => shown.push({ title, options }) },
      clients: { matchAll: async () => [] },
    };

    await handlePushEvent(
      {
        data: {
          json: () => ({
            data: {
              nid: 'rem_default_false',
              title: 'تذكير بالقداس',
              body: 'يبدأ بعد ساعة',
              link: '/mass-schedule',
              lang: 'ar',
              type: 'reminders',
            },
          }),
        },
      },
      mockSelf,
    );

    assert.equal(shown.length, 1);
    assert.equal(shown[0].options.silent, false);
  } finally {
    globalThis.indexedDB = prevIndexedDb;
  }
});

