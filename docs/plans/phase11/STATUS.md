# حالة التنفيذ (Phase 11 Status Tracker)

> **Baseline:** `origin/main` @ `6bccfaf` (Latest ADR: `ADR-142`).
> **Status:** **Proposed (Plan-Only).** `PR-11.1`–`PR-11.4` لا تنتظر `#282`. `PR-11.5` ينتظره.

---

## 1. المتطلبات المسبقة وبوابات المالك (Prerequisites & Owner Gates)

- [ ] **اختياري:** تنظيف Stitch في [`DISMISSED-AND-CLOSED.md`](../stitch-roadmap/DISMISSED-AND-CLOSED.md). لا يحذف الحلقات الثلاث الجديدة.
- [ ] **Gate (`PR-11.2` Screenshots):** `320` / `400` / `1400` RTL/LTR فاتح و`holyWeek` قبل الدمج.
- [ ] **Gate (`PR-11.3` Worker):** المالك يشغّل `npx wrangler deploy` بعد دمج `PR-11.3`. هذا لا يحجز `PR-11.4`.
- [ ] **Gate (`PR-11.4` Screenshots):** `320` / `400` / `1400` لورقة التذكير و`/notifications`.
- [ ] **Gate (`PR-11.5` only):** [`PR #282`](https://github.com/Kerollosmm/church-portal/pull/282) مدموج قبل فتح `PR-11.5`.

---

## 2. حزم التنفيذ (Execution Table)

| Packet | Lane | Branch / PR | Status | ADR | CodeScene Target | Gzip (CI Linux) | Notes |
|---|---|---|---|---|---|---|---|
| `PR-11.1` Drawer gap, web push chunks, honeypot, booking statuses | Lane A | `fix/drawer-deferred-retry-honeypot` ([`#294`](https://github.com/Kerollosmm/church-portal/pull/294)) | Done (`ac45efb`) | ADR-143 | `>= baseline` | `<= 1,162,000 B` | `6beb8241`, `b86903ae`, `673da120`, `dfb18eb2` |
| `PR-11.2` Admin AppBar, Holy Week, public update contrast | Lane A + UI | `fix/admin-appbar-and-holyweek-contrast` ([`#295`](https://github.com/Kerollosmm/church-portal/pull/295)) | Done (`630dce7`) | ADR-144 | `>= baseline` | `<= 1,162,000 B` | `7935f75c` R1, `0d151274` R1, `b910d987` |
| `PR-11.3` Worker real gaps + contact alert | Lane B | `fix/worker-push-livelock-retries-seasons` | In Review | ADR-145 | `push_reminders.js = 4.96` | `0 B` Dart delta | `npx wrangler deploy`; subrequest cap |
| `PR-11.4` Honest Reminders (client only) | Lane A + UI | `feat/honest-reminders-and-notifications-ux` | Planned | at merge | `>= baseline` | `<= 1,162,000 B` | بعد `PR-11.2`، بلا Worker |
| `PR-11.5` Today staged live + `#289` + `#290` + drafts | Lane B | `fix/today-staged-live-and-phase10-qa` | Planned | at merge | `season_preset.dart >= 6.69` | `<= 1,162,000 B` | ينتظر `#282`؛ `5cdeea5b` |

---

## 3. قائمة التحقق الحرجة (Critical Verification Tracker)

- [x] `PR-11.1`: النقر في الدرج يستخدم `hostContext` بعد `pop` (الحقل موجود مسبقًا). honeypot خارج التركيز والـ autofill. حالات الحجز لا تُكتب `handled`. اختبارات `(new)` حيث لا ملف اليوم.
- [x] `PR-11.2`: تباين `>= 4.5:1` لشريط الأدمن و`holyWeek`، و`>= 3:1` لسبينر الإرسال وأزرار التحديث (`b910d987`).
- [x] `PR-11.3`: `patchDoc` يعامل HTTP 400 `FAILED_PRECONDITION` كتعارض. `push_reminders.js` يطابق `isSeasonAnnounced`. `nid` مختلف لـ upcoming وstart-day. لا إعادة بناء لـ `listCollectionPage` ولا `MAX_SEASON_RETRY_TICKS` ولا بوابة `announceUpcoming` في `push_daily.js`.
- [ ] `PR-11.4`: ورقة التذكير تقرأ `pushPermissionProvider` و`pushPrefsProvider`. لا اعتماد على نشر Worker.
- [ ] `PR-11.5`: مسح `stagedLiveUrl` لا يُحييه الحفظ التالي. `#289` و`#290`. مسودة الموسم لا تُمسح بتبديل التبويب (`5cdeea5b`).
