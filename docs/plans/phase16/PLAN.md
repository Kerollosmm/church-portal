# المرحلة السادسة عشرة — منشئ المحتوى المخصص وWCAG 2.2 واللمسات البصرية (Phase 16 — Custom Content Builder & Portal-Wide WCAG 2.2)

> **Baseline:** After Phase 15 (ADR assigned when Phase 15 merges). Latest on `main` today: `ADR-142`.
> **Status:** **Proposed (Plan-Only — Execute after Phase 15).**
> **Source:** Stitch Loops `Pku-KbhE_B4`, `G8gbndgHyYU`, `nPSs9mgMSdM`, `su8Orm7sTUY`.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| Execution Lanes | **All 5 PRs → Lane A** (Stitch Loop `CREATE_ASSETS` + Review) | Zero `firestore.rules` or Worker changes; pure Dart/UI/tests |
| Home Layout (`90657417`) | **Pick R2** (read-only layout anchors in `FeaturesEditor`) | Avoids `HomeBlocks` Firestore rules bloat |
| Touch Targets (`0ae502ac`) | **Pick R2** (theme 48dp minimums + `390x844` mobile regression tests) | Locks 48dp floor across all 11 routes & admin drawer |
| Protected Areas | In `e10ff6c8`, fix `DonationInfoCard` layout/RTL ONLY — do NOT seed `/donations` | Protected Area «التبرعات» |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  P15["Phase 15 Merged"] --> PR1["PR-16.1 (Lane A)\nCustom Pages: Categories, Direction, Reorder, Undo & Preview"]
  PR1 --> PR2["PR-16.2 (Lane A + UI)\nCustom Pages: showImages, Dead Links, 320px RTL & Conflict Notices"]
  PR2 --> PR3["PR-16.3 (Lane A + UI)\nWCAG 2.2: Skip Link, Landmarks, Live Regions, Focus & Motion"]
  PR3 --> PR4a["PR-16.4a (Lane A + UI)\nWCAG 2.2: controlBorder >= 3:1, Switches, Chips & Ripples"]
  PR4a --> PR4b["PR-16.4b (Lane A + UI)\n48dp Touch Targets, >= 12dp Micro Text & RTL Parity"]
```

| PR | Lane | Branch | ADR | Stitch Insights | Canvas Links |
|---|---|---|---|---|---|
| `PR-16.1` | Lane A | `fix/custom-pages-editor-and-preview` | `at merge` | `168a03dd-c5c9-4a72-905d-4ca25d9afbd1`, `1d348a32-e014-4ca2-95bd-aa90737bbb79`, `26b1e15c-78b6-42cd-a2f5-1d4d7cbd3996`, `8942ec3b-5b28-450f-b514-22deb5c39cf4`, `f980746e-e5bd-4b33-863a-6787586dbe43`, `65fc7233-bf23-4330-8160-6b791a5a5782` | — |
| `PR-16.2` | Lane A + UI | `feat/custom-pages-links-rtl-and-conflicts` | `at merge` | `2b0ef45b-15c4-49ca-84b6-ecc6c3f00a28`, `b7916515-f4bf-4cdf-9839-67f136f2ea3c`, `e10ff6c8-cd9d-4300-82a2-eccb66c85cfa`, `b74df386-182b-41bf-b81f-318b50c6681e`, `90657417-7d73-4efe-a288-4b38f42c1a46` (**R2**) | [Features R1](https://stitch.google.com/projects/16031215898632888437?node-id=3fecaa5b313144c89bdcdca77588ae84) |
| `PR-16.3` | Lane A + UI | `feat/wcag-landmarks-focus-and-motion` | at merge | `1fa5ac19-e4e9-416c-b9a4-026c1c69cff3`, `50b13eff-ad6a-4e56-96df-c598d8992572`, `61b578ed-f2aa-48e3-81cf-b95676197bac`, `d86b30c0-effe-43ee-a24e-a6063f4f6e77`, `e1e8b84c-0536-4bfc-aecb-aa9b1a2df524`, `fd78823a-c770-4641-bf4e-ca1e91645ad0` (**R2**), `b1090da4-c64b-4fec-8914-f43221e6794b` | [Skip/Landmarks R1](https://stitch.google.com/projects/6444629017457432936?node-id=58aa6e64ff2c4b8ea1613ec763083a13) |
| `PR-16.4a` | Lane A + UI | `feat/wcag-control-border-and-states` | at merge | `988185a3-9b73-460a-914d-69419d5bf437`, `edf704da-2ab6-4d39-be1c-a1e24ba96c1e`, `8c3f53db-f00d-49a7-8404-51b8d3dd6045`, `eddf2a3e-94ad-466d-bfc3-f7d51a9eae6a` (**R2**), `02e49742-5ba0-4a40-93c5-1e2dc0a43324` | [Border R1](https://stitch.google.com/projects/6925235844968389901?node-id=8327baa7c3424446b810814116c9a13a) |
| `PR-16.4b` | Lane A + UI | `feat/wcag-48dp-targets-and-12dp-text` | `at merge` | `0ae502ac-4a5f-478c-b063-6cdf91336d27` (**R2**), `596e2213-7d28-4cb8-8f52-05b4e163182b`, `c15ba995-494c-4471-a562-00a896832707`, `26e1e2dc-5c74-459c-829e-036642b2d6f1`, `e6337ff6-6f34-4abf-b7e8-a7b2dcbd44ea` | [48dp R2](https://stitch.google.com/projects/10216189821433936256?node-id=1f4d2f067abc46cd9c8de0dc2c32315a) · [Badge/Zoom R1](https://stitch.google.com/projects/10619565945356515551?node-id=3e1be71dc56f42ff9eaae86c3f92ddab) |

---

<a id="stitch-start"></a>

## Stitch Start (Lane A)

Workspace: `fe2eaa38-1637-4843-928d-1f3019465e99`. أعداد الـ loops من خريطة insight→loop في 11 ديسمبر 2026. `--insight` يقبل معرّفات مفصولة بفاصلة. أمر `generate solutions` هو البدء. أوامر `edit loop` تُشغَّل بعد فتح PR الحزمة فقط. ثم [ابدأ Stitch ثم راجع](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review).

### `PR-16.1`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `Pku-KbhE_B4` (6) — all six insights are on this loop.
- **Insights:** `168a03dd-c5c9-4a72-905d-4ca25d9afbd1`, `1d348a32-e014-4ca2-95bd-aa90737bbb79`, `26b1e15c-78b6-42cd-a2f5-1d4d7cbd3996`, `8942ec3b-5b28-450f-b514-22deb5c39cf4`, `f980746e-e5bd-4b33-863a-6787586dbe43`, `65fc7233-bf23-4330-8160-6b791a5a5782`

```bash
stitch generate solutions --insight 168a03dd-c5c9-4a72-905d-4ca25d9afbd1,1d348a32-e014-4ca2-95bd-aa90737bbb79,26b1e15c-78b6-42cd-a2f5-1d4d7cbd3996,8942ec3b-5b28-450f-b514-22deb5c39cf4,f980746e-e5bd-4b33-863a-6787586dbe43,65fc7233-bf23-4330-8160-6b791a5a5782 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop Pku-KbhE_B4 -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-16.2`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `Pku-KbhE_B4` (5) — all five insights are on this loop.
- **Insights:** `2b0ef45b-15c4-49ca-84b6-ecc6c3f00a28`, `b7916515-f4bf-4cdf-9839-67f136f2ea3c`, `e10ff6c8-cd9d-4300-82a2-eccb66c85cfa`, `b74df386-182b-41bf-b81f-318b50c6681e`, `90657417-7d73-4efe-a288-4b38f42c1a46`

```bash
stitch generate solutions --insight 2b0ef45b-15c4-49ca-84b6-ecc6c3f00a28,b7916515-f4bf-4cdf-9839-67f136f2ea3c,e10ff6c8-cd9d-4300-82a2-eccb66c85cfa,b74df386-182b-41bf-b81f-318b50c6681e,90657417-7d73-4efe-a288-4b38f42c1a46 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop Pku-KbhE_B4 -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-16.3`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `G8gbndgHyYU` (6), `nPSs9mgMSdM` (1)
- **Insights:** `1fa5ac19-e4e9-416c-b9a4-026c1c69cff3`, `50b13eff-ad6a-4e56-96df-c598d8992572`, `61b578ed-f2aa-48e3-81cf-b95676197bac`, `d86b30c0-effe-43ee-a24e-a6063f4f6e77`, `e1e8b84c-0536-4bfc-aecb-aa9b1a2df524`, `fd78823a-c770-4641-bf4e-ca1e91645ad0` (these six are `G8gbndgHyYU`), `b1090da4-c64b-4fec-8914-f43221e6794b` (`nPSs9mgMSdM`)

```bash
stitch generate solutions --insight 1fa5ac19-e4e9-416c-b9a4-026c1c69cff3,50b13eff-ad6a-4e56-96df-c598d8992572,61b578ed-f2aa-48e3-81cf-b95676197bac,d86b30c0-effe-43ee-a24e-a6063f4f6e77,e1e8b84c-0536-4bfc-aecb-aa9b1a2df524,fd78823a-c770-4641-bf4e-ca1e91645ad0,b1090da4-c64b-4fec-8914-f43221e6794b -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop G8gbndgHyYU -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop nPSs9mgMSdM -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-16.4a`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `G8gbndgHyYU` (2), `nPSs9mgMSdM` (3)
- **Insights:** `988185a3-9b73-460a-914d-69419d5bf437`, `edf704da-2ab6-4d39-be1c-a1e24ba96c1e`, `8c3f53db-f00d-49a7-8404-51b8d3dd6045`, `eddf2a3e-94ad-466d-bfc3-f7d51a9eae6a`, `02e49742-5ba0-4a40-93c5-1e2dc0a43324` (`nPSs9mgMSdM`)

```bash
stitch generate solutions --insight 988185a3-9b73-460a-914d-69419d5bf437,edf704da-2ab6-4d39-be1c-a1e24ba96c1e,8c3f53db-f00d-49a7-8404-51b8d3dd6045,eddf2a3e-94ad-466d-bfc3-f7d51a9eae6a,02e49742-5ba0-4a40-93c5-1e2dc0a43324 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop G8gbndgHyYU -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop nPSs9mgMSdM -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-16.4b`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `nPSs9mgMSdM` (3), `su8Orm7sTUY` (1), `G8gbndgHyYU` (1)
- **Insights:** `0ae502ac-4a5f-478c-b063-6cdf91336d27`, `596e2213-7d28-4cb8-8f52-05b4e163182b`, `c15ba995-494c-4471-a562-00a896832707`, `26e1e2dc-5c74-459c-829e-036642b2d6f1`, `e6337ff6-6f34-4abf-b7e8-a7b2dcbd44ea`

```bash
stitch generate solutions --insight 0ae502ac-4a5f-478c-b063-6cdf91336d27,596e2213-7d28-4cb8-8f52-05b4e163182b,c15ba995-494c-4471-a562-00a896832707,26e1e2dc-5c74-459c-829e-036642b2d6f1,e6337ff6-6f34-4abf-b7e8-a7b2dcbd44ea -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop nPSs9mgMSdM -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop su8Orm7sTUY -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop G8gbndgHyYU -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **Screenshot Gate:** `PR-16.2`, `16.3`, `16.4a`, `16.4b` require `320 px` (at `200%` text scale), `400 px`, `1400 px` RTL/LTR screenshots before merge.
- **Bundle & CodeScene:** `<= 1,162,000 B` gzip `-9`, `0` deferred leaks, `<= ~400` non-test lines/PR, CodeScene `pre_commit_code_health_safeguard` green.
