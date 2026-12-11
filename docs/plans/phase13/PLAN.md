# المرحلة الثالثة عشرة — تجربة الزائر العام: القراءات، الجداول، الرئيسية، التربية، والموبايل (Phase 13 — Public Visitor UX & Mobile)

> **Baseline:** After Phase 12 (ADR at that merge). Latest on `main` today: `ADR-142`. جدول فقط.
> **Status:** **Proposed (Plan-Only — Execute after Phase 12).**
> **Source:** Stitch Loops `_-CnJ_WYaqs`, `2XEOJeEhyw8`, `5Y60Zn8kT5c`, `jOZPZAuKvRs`, `lX5UrfGy1MI`, `mViKaBUU1Uo`, `su8Orm7sTUY`, `G8gbndgHyYU`.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| Rules Split (`PR-13.4a`) | Separate rules-only PR for `preferredTime` & `deceasedName` on `contact_messages` | Requires Owner OK + `@coderabbitai full review` + `deploy-rules` green before `PR-13.4b` |
| Visual Choices | **R1** on Readings (`83823af2`), Home/Schedule (`666b5296`, `b2e5278a`), Freshness (`8c5b73b1`), Hall Booking (`2e7b0825`) | Mobile-first 320px RTL, zero extra Firestore reads, single `/contact` form |
| Protected Areas | Zero changes to «قداس الخميس», «التبرعات», «مبنى الكنيسة الجديد», `APK_HOST`, Android signing | Standing rules in `AGENTS.md` |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  P12["Phase 12 Merged"] --> PR1["PR-13.1 Lane B\nReadings pipeline"]
  PR1 --> PR2["PR-13.2 Lane A\nReadings header"]
  PR2 --> PR3["PR-13.3 Lane A\nHome and error states"]
  PR3 --> PR4a["PR-13.4a Lane B Rules"]
  PR4a --> PR4b["PR-13.4b Lane A\nContact and hall"]
  PR4b --> PR5["PR-13.5 Lane A\nLinks and hollow details"]
  PR5 --> PR6["PR-13.6 Lane B Android"]
```

| PR | Lane | Branch | ADR | Stitch Insights | Canvas Links |
|---|---|---|---|---|---|
| `PR-13.1` | Lane B | `fix/readings-coptic-eve-and-pipeline` | at merge | `1ab11904-ecf8-456d-8113-df26e5e382fe`, `38758c62-f00c-4eea-91e6-db5fc571dc8f`, `439065ca-d977-425b-8b4c-de61343d406b` *(+ `25cd53ca`)* | — |
| `PR-13.2` | Lane A + UI | `feat/readings-header-bidi-and-semantics` | at merge | `83823af2-3dcb-4bd0-83a1-62bcc73be814`, `2b44cfcc-826c-4aa1-9cc1-18004e891a8d`, `afc2457a-d926-435f-91f5-3b2833139651` | [Readings R1](https://stitch.google.com/projects/1169394937752740915?node-id=173a211030d6457bafc28d5bcae09920) |
| `PR-13.3` | Lane A + UI | `feat/home-schedule-season-banner-freshness` | at merge | `666b5296-a39f-4870-a06f-042a0d7d756f` *(+ `3d723e00`)*, `b2e5278a-4b22-4ebf-b4c9-bde53999f7e0`, `bfa1e306-d597-489e-a064-371ba9415dc1`, `8c5b73b1-0631-4dfd-8fe5-52bcf9322214`, `44f2b997-000e-4a54-adf5-37ec65ba7408` | [Home/Sched R1](https://stitch.google.com/projects/13722953458104721591?node-id=20afaa4bf41548928d58ee0b0df4deb6) · [Season R1](https://stitch.google.com/projects/3870372979504419695?node-id=e6c6dc7eaf79490dadaeac8be7022bc0) · [Freshness R1](https://stitch.google.com/projects/9556553051603800698?node-id=d7478c279560461cbbb579259e9888f7) |
| `PR-13.4a` | Lane B Rules | `chore/hall-booking-contact-rules` | — | `2e7b0825-2e20-4770-a711-09f4ed707f81` (rules part) | — |
| `PR-13.4b` | Lane A + UI | `feat/education-filters-contact-hall-booking` | at merge | `f9607bf2-a26d-4455-aae9-a83aa8b22553`, `2e7feee6-007d-4914-b8e0-f9d1dd819b69`, `2e7b0825-2e20-4770-a711-09f4ed707f81`, `10c3cf25-baae-4a2d-8fe9-058638b074d8`, `e1fae7a4-88fc-4dda-bc1f-04665c6a5440`, `c261845e-f9bf-40dd-9d94-9bd01dd50c19`, `b5977649-bb8d-45a7-86b0-99bf256c2330` | [Hall Booking R1](https://stitch.google.com/projects/877178464069959489?node-id=00825729647949759a4f7f9d5fb452b0) |
| `PR-13.5` | Lane A | `feat/bilingual-links-seo-og-and-titles` | at merge | `57c648c9-f09a-497d-a1dd-1a87dbfdaef4`, `e85150ce-89b9-451a-8962-70150e05adfd`, `99a3b682-fa44-458d-978a-ebe2115e032d`, `14315e5f-b339-46fc-adeb-627e3be286e2`, `75475a82-f3b9-4fc4-adab-d2f6a30d260c`, `22c373b8-e584-48c5-a248-cfd001e6676c` | — |
| `PR-13.6` | Lane B Android | `feat/android-applinks-and-forced-update` | at merge | `86a3ec16-d15f-4595-8fc4-50108da879c7`, `aa7cfdf5-fc03-45d7-a0d4-2fa1e7b074e3` | — |

---

<a id="stitch-start"></a>

## Stitch Start (Lane A)

Workspace: `fe2eaa38-1637-4843-928d-1f3019465e99`. أعداد الـ loops من خريطة insight→loop في 11 ديسمبر 2026. `--insight` يقبل معرّفات مفصولة بفاصلة. أمر `generate solutions` هو البدء. أوامر `edit loop` تُشغَّل بعد فتح PR الحزمة فقط. ثم [ابدأ Stitch ثم راجع](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review). جزء القواعد من `2e7b0825` يبقى `PR-13.4a`؛ أغلق أي PR يمس `firestore.rules`.

### `PR-13.2`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `lX5UrfGy1MI` (1), `5Y60Zn8kT5c` (1), `G8gbndgHyYU` (1)
- **Insights:** `83823af2-3dcb-4bd0-83a1-62bcc73be814`, `2b44cfcc-826c-4aa1-9cc1-18004e891a8d`, `afc2457a-d926-435f-91f5-3b2833139651`

```bash
stitch generate solutions --insight 83823af2-3dcb-4bd0-83a1-62bcc73be814,2b44cfcc-826c-4aa1-9cc1-18004e891a8d,afc2457a-d926-435f-91f5-3b2833139651 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop lX5UrfGy1MI -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop 5Y60Zn8kT5c -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop G8gbndgHyYU -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-13.3`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `lX5UrfGy1MI` (1), `su8Orm7sTUY` (1), `jOZPZAuKvRs` (2), `mViKaBUU1Uo` (1), `cPeAFnFrr74` (1)
- **Insights:**
  - `666b5296-a39f-4870-a06f-042a0d7d756f`
  - `3d723e00-0437-47fc-83f1-bbfb35920eb8` (`su8Orm7sTUY`, duplicate of `666b5296`)
  - `b2e5278a-4b22-4ebf-b4c9-bde53999f7e0`
  - `bfa1e306-d597-489e-a064-371ba9415dc1`
  - `8c5b73b1-0631-4dfd-8fe5-52bcf9322214`
  - `44f2b997-000e-4a54-adf5-37ec65ba7408` (`cPeAFnFrr74`)

```bash
stitch generate solutions --insight 666b5296-a39f-4870-a06f-042a0d7d756f,3d723e00-0437-47fc-83f1-bbfb35920eb8,b2e5278a-4b22-4ebf-b4c9-bde53999f7e0,bfa1e306-d597-489e-a064-371ba9415dc1,8c5b73b1-0631-4dfd-8fe5-52bcf9322214,44f2b997-000e-4a54-adf5-37ec65ba7408 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop lX5UrfGy1MI -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop su8Orm7sTUY -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop jOZPZAuKvRs -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop mViKaBUU1Uo -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop cPeAFnFrr74 -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-13.4b`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `5Y60Zn8kT5c` (2), `mViKaBUU1Uo` (1), `MABut_cnVZE` (2), `cPeAFnFrr74` (1), `lX5UrfGy1MI` (1)
- **Insights:** `f9607bf2-a26d-4455-aae9-a83aa8b22553`, `2e7feee6-007d-4914-b8e0-f9d1dd819b69`, `2e7b0825-2e20-4770-a711-09f4ed707f81` (UI half only; rules stay `PR-13.4a`), `10c3cf25-baae-4a2d-8fe9-058638b074d8`, `e1fae7a4-88fc-4dda-bc1f-04665c6a5440`, `c261845e-f9bf-40dd-9d94-9bd01dd50c19`, `b5977649-bb8d-45a7-86b0-99bf256c2330`

```bash
stitch generate solutions --insight f9607bf2-a26d-4455-aae9-a83aa8b22553,2e7feee6-007d-4914-b8e0-f9d1dd819b69,2e7b0825-2e20-4770-a711-09f4ed707f81,10c3cf25-baae-4a2d-8fe9-058638b074d8,e1fae7a4-88fc-4dda-bc1f-04665c6a5440,c261845e-f9bf-40dd-9d94-9bd01dd50c19,b5977649-bb8d-45a7-86b0-99bf256c2330 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop 5Y60Zn8kT5c -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop mViKaBUU1Uo -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop MABut_cnVZE -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop cPeAFnFrr74 -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop lX5UrfGy1MI -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-13.5`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `su8Orm7sTUY` (2), `5Y60Zn8kT5c` (1), `_-CnJ_WYaqs` (1), `G8gbndgHyYU` (1), `lX5UrfGy1MI` (1)
- **Insights:** `57c648c9-f09a-497d-a1dd-1a87dbfdaef4`, `e85150ce-89b9-451a-8962-70150e05adfd`, `99a3b682-fa44-458d-978a-ebe2115e032d`, `14315e5f-b339-46fc-adeb-627e3be286e2`, `75475a82-f3b9-4fc4-adab-d2f6a30d260c`, `22c373b8-e584-48c5-a248-cfd001e6676c` (`lX5UrfGy1MI`)

```bash
stitch generate solutions --insight 57c648c9-f09a-497d-a1dd-1a87dbfdaef4,e85150ce-89b9-451a-8962-70150e05adfd,99a3b682-fa44-458d-978a-ebe2115e032d,14315e5f-b339-46fc-adeb-627e3be286e2,75475a82-f3b9-4fc4-adab-d2f6a30d260c,22c373b8-e584-48c5-a248-cfd001e6676c -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop su8Orm7sTUY -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop 5Y60Zn8kT5c -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop _-CnJ_WYaqs -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop G8gbndgHyYU -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop lX5UrfGy1MI -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **Screenshot Gate:** `PR-13.2`, `PR-13.3`, `PR-13.4b` require `320 px`, `400 px`, `1400 px` RTL/LTR screenshots before merge.
- **Rules Gate (`PR-13.4a`):** Owner OK + `@coderabbitai full review` + `deploy-rules` green on `main` before merging `PR-13.4b`.
- **Worker Deploy:** المالك يشغّل `npx wrangler deploy` بعد `PR-13.1`. أخطاء `readings_syncer.js` التي يبتلعها `aa91636b` تُعالَج مع `PR-15.3` إن لم تُمس هنا، وتبقى تحت سقف subrequests.
- **`PR-13.4b` إضافات:** `10c3cf25` أرقام مصرية (علامات اتجاه وصفر بعد `+20`). `e1fae7a4` رسالة ما بعد الإرسال لا تعد برد على المجهول. `c261845e` مهلة 15 ثانية لا تُيتّم كتابة Firestore المحلية. `b5977649` زر الاتجاهات والخريطة لا تُغطّي النموذج تحت 900px.
- **`44f2b997`:** افحص `hasError` قبل `isLoading` على `/search` وصفحات مخصصة و`adminAuthLoadedProvider`.
- **Bundle & CodeScene:** `<= 1,162,000 B` gzip `-9`, `0` deferred leaks, `10.0` on new files, `<= ~400` non-test lines/PR.
