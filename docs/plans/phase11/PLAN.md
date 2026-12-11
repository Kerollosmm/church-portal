# المرحلة الحادية عشرة — أعطال الإنتاج الحرجة، تباين الألوان، وموثوقية الإشعارات (Phase 11 — Critical Production Crashes, Contrast & Push Reliability)

> **Baseline:** `origin/main` @ `6bccfaf` (Latest ADR: `ADR-142`; Phase 10 `#283`–`#288` merged).
> **Status:** **Proposed (Plan-Only).** دمج `#282` وتنظيف Stitch اختياريان لـ `PR-11.1`–`PR-11.4`. `PR-11.5` وحده ينتظر دمج `#282`.
> **Source:** Stitch Loops `_-CnJ_WYaqs`, `su8Orm7sTUY`, `5Y60Zn8kT5c`, `cPeAFnFrr74`, `MABut_cnVZE`, `lX5UrfGy1MI`, `G8gbndgHyYU`, `nPSs9mgMSdM`, `jOZPZAuKvRs`, `atCnROsMlrc` (`stitch find insights --limit 1000 -w fe2eaa38-1637-4843-928d-1f3019465e99`)، زائد قضايا QA `#289` و`#290`.
> **ADR:** يُسنَد عند الدمج (next after `ADR-142`). لا رقم محجوز في عنوان الحزمة.

لا يوجد `docs/plans/phase10/` لنسخ قالب منه. حزم هذه المرحلة هي القالب. المراحل 12–18 جداول في `PLAN.md` فقط.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| `#282` | ليس شرطًا لـ `PR-11.1`–`PR-11.4`. شرط ترتيب لـ `PR-11.5` فقط | لا حزمة من 11.1–11.4 تلمس كود `#282`. `PR-11.5` يشارك `DocEditor` |
| Stitch cleanup | اختياري، وليس بوابة | أوامر [DISMISSED-AND-CLOSED.md](../stitch-roadmap/DISMISSED-AND-CLOSED.md). لا حذف لـ `cPeAFnFrr74` / `kQPjUCLgHvY` / `MABut_cnVZE` |
| Execution Lanes | `PR-11.1`, `11.2`, `11.4` → **Lane A** (`CREATE_ASSETS`); `PR-11.3`, `11.5` → **Lane B** | Workers وhotspots تبقى محلية. Lane A ينفذها Stitch |
| `PR-11.4` | عميل فقط. لا ينتظر `PR-11.3` ولا `npx wrangler deploy` | بعد `PR-11.2` |
| Inbox bookings | `dfb18eb2` (+ `bef3cb5e`, `2d83be02`) في `PR-11.1` لا `PR-14.2` | العطل ما زال على `main`: `messageIsOpen` يعتبر `new` فقط |
| Visual Choice (`PR-11.2`) | **R1** (`pal.primary`/`pal.ink` + `onAlert`) | يحفظ شريط الأدمن الشفاف |
| Visual Choice (`PR-11.4`) | **R1** (بوابة صلاحية + بطاقة موحّدة) | 320px RTL؛ `.ics` موجود |
| Visual Choice (`PR-11.5`) | **R1** (مسح عبر `DocEditor`) | حفظ بخطوة واحدة |
| Protected Areas | صفر تعديل على «قداس الخميس»، «التبرعات»، «مبنى الكنيسة الجديد»، حسابات الأدمن، App Check | `AGENTS.md` |

---

## 1. فهرس الملفات (Directory Index)

| File | Purpose |
|---|---|
| [PLAN.md](PLAN.md) | Overview, PR stack, insight mapping, gates |
| [STATUS.md](STATUS.md) | Prerequisites, serial tracker, CodeScene and gzip |
| [HANDOFF.md](HANDOFF.md) | Worktree, Worker deploy, verification |
| [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) | Symbol-first navigation |
| [PR-11.1-drawer-context-and-deferred-retry.md](PR-11.1-drawer-context-and-deferred-retry.md) | **PR-11.1 (Lane A):** الفجوة المتبقية في الدرج، مواقع `web_push.loadLibrary`، honeypot، وحالات حجز القاعة |
| [PR-11.2-admin-appbar-and-holyweek-contrast.md](PR-11.2-admin-appbar-and-holyweek-contrast.md) | **PR-11.2 (Lane A + Screenshots):** تباين شريط الأدمن و`holyWeek` وأزرار التحديث العامة |
| [PR-11.3-push-queue-livelock-and-conflicts.md](PR-11.3-push-queue-livelock-and-conflicts.md) | **PR-11.3 (Lane B Worker):** `patchDoc` 400، بوابة `isSeasonAnnounced` في التذكيرات، `nid` مميز، تنبيه رسائل التواصل |
| [PR-11.4-honest-reminders-permission-and-notifications.md](PR-11.4-honest-reminders-permission-and-notifications.md) | **PR-11.4 (Lane A + Screenshots):** بوابة صلاحية التذكير و`/notifications` |
| [PR-11.5-phase10-qa-and-today-staged-live.md](PR-11.5-phase10-qa-and-today-staged-live.md) | **PR-11.5 (Lane B Hotspots):** مسح البث، `#289`، `#290`، مسودات الموسم. ينتظر `#282` |

---

## 2. تسلسل الطلبات (PR Stack & Order)

`PR-11.4` لا يمر عبر Worker. `PR-11.3` فرع بعد `PR-11.2` ولا يحجز `PR-11.4`.

```mermaid
flowchart LR
  PR1["PR-11.1 Lane A\nDrawer, honeypot, bookings"] --> PR2["PR-11.2 Lane A\nContrast"]
  PR2 --> PR4["PR-11.4 Lane A\nReminders client-only"]
  PR2 --> PR3["PR-11.3 Lane B\nWorker gaps"]
  PR3 --> W3["Owner: npx wrangler deploy"]
  PR4 --> PR5["PR-11.5 Lane B\nAfter PR #282"]
```

| PR | Lane | Branch | Stitch Insights & GitHub Issues | Canvas Links |
|---|---|---|---|---|
| `PR-11.1` | Lane A | `fix/drawer-deferred-retry-honeypot` | `6beb8241-5773-461d-a1f0-7dbeb6d1b0cc` *(+ `91acb3c1`, `55439060`, `a3c5aa0b`, `e1c73f2e`)*, `b86903ae-b037-49ca-bfbe-528735e6f959`, `673da120-dc89-40cc-874b-a43ae6aeb861` *(+ `b8c9b660`, `838fad33`)*, `dfb18eb2-bf8c-4796-8d3a-593c8d1f7b47` *(+ `bef3cb5e`, `2d83be02`)* | — |
| `PR-11.2` | Lane A + UI | `fix/admin-appbar-and-holyweek-contrast` | `7935f75c-7c0a-4dba-8808-c63dadea3033` *(+ `61d21d3a`, `52e78c4b`)*, `0d151274-d1cf-43a0-93e5-b8a8a1b1e3b1`, `b910d987-55f6-4d20-b8fd-b9a5d1699da2` | [AppBar R1](https://stitch.google.com/projects/5666297120158196176?node-id=38e9946d96a34d37a6f7e668807d95bb) · [HolyWeek R1](https://stitch.google.com/projects/12566944978289676219?node-id=4cad8083b87a495c86b27922dcce382a) |
| `PR-11.3` | Lane B | `fix/worker-push-livelock-retries-seasons` | `519b09c1-6e29-4e4d-a480-8c713ea863a3`, `5bf03607-f432-4e80-bbb1-7e96126cbf9c`, `845167cc-381d-4ce6-92a0-d59fa988d17b`, `df89814a-c599-42d0-bc1e-2367a25ae475`, `9586af91-c7f2-493f-8161-6a18398ce7e8`, `0c6bbc15-9d0d-48f0-83c7-d3bd2f5d0720` | — |
| `PR-11.4` | Lane A + UI | `feat/honest-reminders-and-notifications-ux` | `b63c9a2d-42b0-4901-8914-6e7a83815942` *(+ `eb839112`, `f0460c2f`)*, `f3274eb1-1322-4bed-a6a7-92db87d5530f` *(+ `7146ca05`)* | [Reminders R1](https://stitch.google.com/projects/14764097273897559868?node-id=17259b8558d74cb2b9e78305498dad17) · [Notifs R1](https://stitch.google.com/projects/5790941145819810104?node-id=b41da335cb3c4ae8ae3d0ff82dc0986b) |
| `PR-11.5` | Lane B | `fix/today-staged-live-and-phase10-qa` | `d1448f26-976e-437c-b373-86d0d1887b5c`, `c879a923-3b10-4ce8-9a85-d43ec52a6ad1`, `5cdeea5b-149f-4341-bba4-e74d8ac72cd2`, GitHub [`#289`](https://github.com/Kerollosmm/church-portal/issues/289), GitHub [`#290`](https://github.com/Kerollosmm/church-portal/issues/290) | [Today R1](https://stitch.google.com/projects/2001901771449505778?node-id=0f4332df2d874e908eb8d5ab538d841d) |

`cbbfdbd2` (ترقيم الصفحات و409) مغطى جزئيًا على `main`: `listCollectionPage` موجود و`deleteDocument` يعالج 400. المتبقي في `patchDoc` مذكور في حزمة `PR-11.3`.

أوامر **Stitch Start** لمسار أ (workspace، Loop IDs، Insight IDs كاملة، CLI) في [PR-11.1](PR-11.1-drawer-context-and-deferred-retry.md#stitch-start) و[PR-11.2](PR-11.2-admin-appbar-and-holyweek-contrast.md#stitch-start) و[PR-11.4](PR-11.4-honest-reminders-permission-and-notifications.md#stitch-start). التسلسل: [ابدأ Stitch ثم راجع](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review).

---

## 3. الثوابت والضوابط العالمية (Global Gates)

- **Web Bundle Ceiling:** `node tool/check_web_bundle.mjs build/web` `<= 1,162,000 B` gzip `-9`, `0` deferred leaks.
- **Workers Free (`PR-11.3`):** لا تتجاوز العدادات القائمة: `MAX_SUBREQUESTS_PER_RUN = 36` في `tool/push_sender.js` (هامش تحت سقف 50 subrequest)، و`DEFAULT_TRASH_MAX_SUBREQUESTS = 35` في `tool/push_daily.js`. كتابات KV تشارك سقف Workers Free (1,000 كتابة/يوم). تنبيه رسائل التواصل (`0c6bbc15`) يُحسب داخل نفس الميزانية.
- **CodeScene:** ملفات جديدة `10.0`؛ بلا هبوط. `push_reminders.js >= 6.77`, `season_preset.dart >= 6.69`.
- **PR Size:** `<= ~400` سطر غير اختبار وغير مولَّد.
- **Docs & ADR:** حدّث `docs/memory-bank/` (الـ ADR التالي عند الدمج)، `documentation/` عند تغيّر سلوك، و`docs/plans/phase11/STATUS.md` في نفس الـ PR.
- **Screenshot Gate:** `PR-11.2` و`PR-11.4` (`320` / `400` / `1400`، RTL وLTR).
