# المرحلة الثانية عشرة — أداء الويب الأساسي، ميزانية الـ Bundle، وسرعة البحث (Phase 12 — Core Web Performance, Bundle Budget & Search Speed)

> **Baseline:** After Phase 11 (`ADR-147`).
> **Status:** **Proposed (Plan-Only — Execute after Phase 11).**
> **Source:** Stitch Loops `2XEOJeEhyw8`, `5Y60Zn8kT5c`, `su8Orm7sTUY`, `_-CnJ_WYaqs`, `nPSs9mgMSdM`.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| Execution Lanes | `PR-12.1`, `12.2`, `12.5` → **Lane B**; `PR-12.3`, `12.4` → **Lane A** | Sentry ADR-034, HTML boot/shim, and Worker/Firestore scans stay human-gated |
| Home Boot (`543d86a1`) | **R3/R1 Hybrid** (lazy slivers + bounded streams, NO denormalized manifest) | Avoids sync drift and extra Firestore rules |
| Sentry Budget (`2a75dde2`) | Defer `sentry_flutter` + disable tracing bundle (`b64617e6` dupe) | Reclaims ~40+ KB Brotli / keeps `<= 1,162,000 B` gzip `-9` with `beforeSend` intact (ADR-034) |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  P11["Phase 11 Merged"] --> PR1["PR-12.1 (Lane B | ADR-148)\nDefer Sentry & Fix Bundle Leaks"]
  PR1 --> PR2["PR-12.2 (Lane B | ADR-149)\nLine-Break Scanner, Boot & Lazy Home"]
  PR2 --> PR3["PR-12.3 (Lane A | ADR-150)\nScoped 30s Clock & ScheduleIndex"]
  PR3 --> PR4["PR-12.4 (Lane A | ADR-151)\nFeature-Gated SearchIndex & Back History"]
  PR4 --> PR5["PR-12.5 (Lane B | ADR-152)\nMedia Sweep, Isolate Resize & Trash Mask"]
```

| PR | Lane | Branch | Reserved ADR | Stitch Insights | Primary Goal |
|---|---|---|---|---|---|
| `PR-12.1` | Lane B | `perf/defer-sentry-and-bundle-leaks` | `ADR-148` | `2a75dde2-91f7-401d-89de-e1cbff9ab12f` *(+ dupes `b64617e6`, `63e79402`)* | Defer `sentry_flutter` behind `ContentReady.whenIdle`, skip unused tracing bundle, fix eager web import leaks |
| `PR-12.2` | Lane B | `perf/line-break-scanner-and-boot` | `ADR-149` | `1ee68829-19e6-48f2-a007-ecbe22f9124c`, `83687dee-6fb1-4e1a-95f7-c98b3f024e1f`, `543d86a1-df51-4dfe-b137-8ff510e3e5a8` | Replace `Intl.v8BreakIterator` JS shim with code-unit scanner; unblock boot preloads & lazy sliver Home |
| `PR-12.3` | Lane A | `perf/scoped-clock-and-schedule-index` | `ADR-150` | `2b3b4fff-238b-4e9d-8267-559c31c48fed`, `3097baae-b6c1-41db-a947-69b40046c4e6` | Scoped `nowProvider` selectors + `TopEvent` equality + `ScheduleIndex` / linear scan optimization |
| `PR-12.4` | Lane A | `perf/search-index-quota-and-history` | `ADR-151` | `dd0211db-df0f-439d-b83f-0b700a17d72e`, `22712d90-8628-4567-a1f1-ce5578969323`, `a9b5a96c-ee60-4845-8d14-4267d8872bdb` *(+ `9a813370` weekday sort)* | Feature-gated search watching, pre-normalized `SearchIndex`, hamza normalization, weekday sort, `replace` history on search/tabs |
| `PR-12.5` | Lane B | `perf/media-sweep-isolate-and-trash` | `ADR-152` | `bb55c37d-be22-4bc5-ab93-6e1fd70a3e72`, `766ca013-fb12-460c-847c-efbc02837b44`, `45ce5b36-7d2e-43b7-bc84-7deb83f6119f` | Batch media reference snapshots, offload image resize/encode to background isolate, Firestore field masks in daily trash purge |

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **Web Bundle Ceiling:** `<= 1,162,000 B` gzip `-9`, `0` deferred leaks (should drop significantly after `PR-12.1`).
- **ADR-034:** `ErrorReporting.capture` privacy scrubbing and `settings/features.errorReporting` kill-switch must pass unit tests.
- **Worker Deploy:** Owner runs `npx wrangler deploy` after `PR-12.5` (trash purge field masks).
- **CodeScene & PR Cap:** `<= ~400` non-test lines/PR, `10.0` on new files, zero drops.
