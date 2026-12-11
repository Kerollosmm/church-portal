# المرحلة الرابعة عشرة — استقرار لوحة الإدارة، أمان الإجراءات، وتجربة RTL على الموبايل (Phase 14 — Admin Dashboard Stability, Safety & Mobile RTL)

> **Baseline:** After Phase 13 (ADR at that merge). Latest on `main` today: `ADR-142`.
> **Status:** **Proposed (Plan-Only — Execute after Phase 13).** جدول فقط، ست حزم منها `PR-14.6` للعربي/RTL.
> **Source:** Stitch Loops `atCnROsMlrc`, `5Y60Zn8kT5c`, `jOZPZAuKvRs`, `lX5UrfGy1MI`, `_-CnJ_WYaqs`, `kQPjUCLgHvY`, `nPSs9mgMSdM`, `cPeAFnFrr74`.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| Execution Lanes | `PR-14.1` → **Lane B**; `PR-14.2`–`14.6` → **Lane A** (`CREATE_ASSETS`) + Screenshots | الحراس في `PR-14.1` تبقى محلية. Lane A ينفذها Stitch |
| Inbox bookings | نُقلت إلى `PR-11.1` (`dfb18eb2`, `bef3cb5e`, `2d83be02`) | `PR-14.2` يبقي حراس الأمان `7c7edd7a` فقط |
| Override (`7a994cff`) | **Pick R2** (safe `replacesRegular` defaults + inline readiness checklist + contextual links) | Avoids heavy 4-step wizard rewrite while fixing all servant traps |
| Visual Choices | **R1** on `7c7edd7a`, `71666689`, `a3721b4c`, `ce38fc94`, `f39be9d4`, `18d32635` | Clean, reusable Arabic RTL admin primitives |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  P13["Phase 13 Merged"] --> PR1["PR-14.1 Lane B\nGuards and false conflict"]
  PR1 --> PR2["PR-14.2 Lane A\nSafety guards"]
  PR2 --> PR3["PR-14.3 Lane A\nValidation kit"]
  PR3 --> PR4["PR-14.4 Lane A\nVisibility"]
  PR4 --> PR5["PR-14.5 Lane A\n320px admin"]
  PR5 --> PR6["PR-14.6 Lane A\nArabic RTL"]
```

| PR | Lane | Branch | ADR | Stitch Insights | Canvas Links |
|---|---|---|---|---|---|
| `PR-14.1` | Lane B | `fix/admin-guards-echo-and-double-submit` | at merge | `eb63798a-45ec-4ac0-8d92-d89930da8132` *(+ grouped `456e8a13`)*, `5e1ca1cd-50a5-4584-b43a-0abfda755991`, `e0fb6a16-574e-406b-b1fa-f2ba03984e83`, `bd9a68f8-3cda-4d44-8d3d-d7047dec081e` | — |
| `PR-14.2` | Lane A + UI | `fix/admin-safety-guards` | at merge | `7c7edd7a-929d-4d3e-ada4-307528179b99` | [Safety R1](https://stitch.google.com/projects/8498657575036884085?node-id=6726fb8bb20f41adb48a0886044e3c11) |
| `PR-14.3` | Lane A + UI | `feat/admin-validation-kit-and-arabic-errors` | at merge | `71666689-8896-46b7-900a-97db2c61f2c4`, `7163948d-c3b1-4265-a3ae-0bb4a8ee5302`, `a3721b4c-3f49-495b-a325-6a31ff39da55` | [Validation R1](https://stitch.google.com/projects/12266646869415098869?node-id=b9484895221c4248ac8d183c81bdbd17) · [Errors R1](https://stitch.google.com/projects/11232199933208105472?node-id=9f2d6cb0cbe240058a3743a8e9bb0b6e) |
| `PR-14.4` | Lane A + UI | `feat/admin-visibility-schedule-and-season-checklist` | at merge | `ce38fc94-4df1-4f46-9e3f-d0d0c3258570`, `b312f34d-6a46-4d32-812f-ca3ef91d6eab`, `7a994cff-0e86-4914-9e9c-4b73cdb258f6` (**R2**) | [Visibility R1](https://stitch.google.com/projects/10218470538821175569?node-id=1404fd35965b42cc9df88ec6c62636c4) · [Season R2](https://stitch.google.com/projects/17967711653661715301?node-id=f321d0a5e48c43039f57f6a20ee9ebb1) |
| `PR-14.5` | Lane A + UI | `feat/admin-320px-responsive-and-tabbed-notifs` | at merge | `f39be9d4-169f-4e7b-bd1c-316632b421c5`, `18d32635-b3db-4d4c-bd7d-8876b3ea9e4f`, `9e0f85c9-3797-4c5e-9473-704cee45d180` | [Responsive R1](https://stitch.google.com/projects/3669969923341366110?node-id=84646a6983194da0805bba4395e1350d) · [Notifs R1](https://stitch.google.com/projects/6982807554284829976?node-id=e3e613110ba7471fac0781e2940a5bda) |
| `PR-14.6` | Lane A + UI | `fix/arabic-rtl-typography-and-direction` | at merge | `f90d7a71-cea3-4a9a-8ff6-89544ad49f19`, `6b27bf0b-fa7d-4301-8dcb-6dfeddbdbcfe` *(+ grouped `24a90a82`)*, `552073e2-6240-4a73-bc70-d22547bae547`, `1001964e-16f8-4d35-a4ce-efab030fca70`, `e4819b67-2d12-4c59-aaa8-2ac69d199234`, `97298abb-9208-425a-bc37-4dfbabda9fbb`, `165d93b0-6fa7-4560-aa82-15fa83abf773`, `a37396f5-872a-4752-9009-46bd98a2ebeb`, `5bd373e7-9274-41db-bbdd-97b91efa5aec`, `b4b7e7b4-7edb-45ee-9b30-c3ef426af4b7` | — |

---

<a id="stitch-start"></a>

## Stitch Start (Lane A)

Workspace: `fe2eaa38-1637-4843-928d-1f3019465e99`. أعداد الـ loops من خريطة insight→loop في 11 ديسمبر 2026. `--insight` يقبل معرّفات مفصولة بفاصلة. أمر `generate solutions` هو البدء. أوامر `edit loop` تُشغَّل بعد فتح PR الحزمة فقط. ثم [ابدأ Stitch ثم راجع](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review). `PR-14.1` مسار ب وليس هنا.

### `PR-14.2`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `atCnROsMlrc` (1)
- **Insights:** `7c7edd7a-929d-4d3e-ada4-307528179b99` (`atCnROsMlrc`)

```bash
stitch generate solutions --insight 7c7edd7a-929d-4d3e-ada4-307528179b99 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop atCnROsMlrc -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-14.3`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `atCnROsMlrc` (3) — all three insights are on this loop.
- **Insights:** `71666689-8896-46b7-900a-97db2c61f2c4`, `7163948d-c3b1-4265-a3ae-0bb4a8ee5302`, `a3721b4c-3f49-495b-a325-6a31ff39da55`

```bash
stitch generate solutions --insight 71666689-8896-46b7-900a-97db2c61f2c4,7163948d-c3b1-4265-a3ae-0bb4a8ee5302,a3721b4c-3f49-495b-a325-6a31ff39da55 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop atCnROsMlrc -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-14.4`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `atCnROsMlrc` (1), `5Y60Zn8kT5c` (1), `jOZPZAuKvRs` (1)
- **Insights:** `ce38fc94-4df1-4f46-9e3f-d0d0c3258570`, `b312f34d-6a46-4d32-812f-ca3ef91d6eab`, `7a994cff-0e86-4914-9e9c-4b73cdb258f6`

```bash
stitch generate solutions --insight ce38fc94-4df1-4f46-9e3f-d0d0c3258570,b312f34d-6a46-4d32-812f-ca3ef91d6eab,7a994cff-0e86-4914-9e9c-4b73cdb258f6 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop atCnROsMlrc -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop 5Y60Zn8kT5c -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop jOZPZAuKvRs -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-14.5`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `atCnROsMlrc` (1), `lX5UrfGy1MI` (1), `nPSs9mgMSdM` (1)
- **Insights:** `f39be9d4-169f-4e7b-bd1c-316632b421c5`, `18d32635-b3db-4d4c-bd7d-8876b3ea9e4f`, `9e0f85c9-3797-4c5e-9473-704cee45d180` (`nPSs9mgMSdM`)

```bash
stitch generate solutions --insight f39be9d4-169f-4e7b-bd1c-316632b421c5,18d32635-b3db-4d4c-bd7d-8876b3ea9e4f,9e0f85c9-3797-4c5e-9473-704cee45d180 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop atCnROsMlrc -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop lX5UrfGy1MI -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop nPSs9mgMSdM -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-14.6`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `kQPjUCLgHvY` (10), `nPSs9mgMSdM` (1)
- **Insights:** the ten `kQPjUCLgHvY` ids plus `24a90a82-ff30-4651-877b-3460e86daaf2` (`nPSs9mgMSdM`, grouped with `6b27bf0b`): `f90d7a71-cea3-4a9a-8ff6-89544ad49f19`, `6b27bf0b-fa7d-4301-8dcb-6dfeddbdbcfe`, `24a90a82-ff30-4651-877b-3460e86daaf2`, `552073e2-6240-4a73-bc70-d22547bae547`, `1001964e-16f8-4d35-a4ce-efab030fca70`, `e4819b67-2d12-4c59-aaa8-2ac69d199234`, `97298abb-9208-425a-bc37-4dfbabda9fbb`, `165d93b0-6fa7-4560-aa82-15fa83abf773`, `a37396f5-872a-4752-9009-46bd98a2ebeb`, `5bd373e7-9274-41db-bbdd-97b91efa5aec`, `b4b7e7b4-7edb-45ee-9b30-c3ef426af4b7`

```bash
stitch generate solutions --insight f90d7a71-cea3-4a9a-8ff6-89544ad49f19,6b27bf0b-fa7d-4301-8dcb-6dfeddbdbcfe,24a90a82-ff30-4651-877b-3460e86daaf2,552073e2-6240-4a73-bc70-d22547bae547,1001964e-16f8-4d35-a4ce-efab030fca70,e4819b67-2d12-4c59-aaa8-2ac69d199234,97298abb-9208-425a-bc37-4dfbabda9fbb,165d93b0-6fa7-4560-aa82-15fa83abf773,a37396f5-872a-4752-9009-46bd98a2ebeb,5bd373e7-9274-41db-bbdd-97b91efa5aec,b4b7e7b4-7edb-45ee-9b30-c3ef426af4b7 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop kQPjUCLgHvY -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop nPSs9mgMSdM -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **Screenshot Gate:** `PR-14.2`–`PR-14.6` تتطلب `320` (وعند `PR-14.6` أيضًا مقياس نص 200%) / `400` / `1400` RTL/LTR.
- **`PR-14.6` scope:** `letterSpacing` في `lib/core/theme.dart` يكسر وصل العربي (`f90d7a71`). حقول LTR في الأدمن ترث RTL (`552073e2`). فيض 320px عند 200% (`6b27bf0b`، ومعه قص `24a90a82`). عزل BiDi (`a37396f5`, `e4819b67`). مرآة RTL (`5bd373e7`). شاشة البداية في `web/index.html` تبقى عربية مع `?lang=en` (`b4b7e7b4`). تصادم `searchHint` في `_chunkStrings` (`165d93b0`). تسميات المواسم والجمع (`97298abb`). إن تجاوزت ~400 سطرًا غير اختبار، اقسم إلى `14.6a` (theme/l10n) و`14.6b` (overflow) على نفس المرحلة.
- **`PR-14.2`:** لا حالات حجز. تلك في `PR-11.1`.
- **`456e8a13`:** مُجمَّع مع echo في `PR-14.1` (لافتة تعارض كاذبة بعد فشل الحفظ).
- **Zero Public Widgets in `/admin`:** Never import `lib/ui/pages/` or `cards.dart` into `lib/ui/admin/`.
- **Test-Protected String:** Keep `seasons.active.hintAr` containing `'فعّله'`.
- **Bundle & CodeScene:** `<= 1,162,000 B` gzip `-9`, `0` deferred leaks, `10.0` on new files (`admin_visibility.dart`, `responsive_layout.dart`), `<= ~400` non-test lines/PR.
