# دليل التنفيذ لنموذج أصغر (Small-Model Guide — Phase 7)

> Every PR packet in Phase 7 identifies targets by **file path and symbol name**, not fragile line numbers.

---

## 1. استهداف الرموز بدل أرقام الأسطر (Symbol-First Navigation)

Line numbers shift as earlier PRs merge. Always locate targets with `git grep -n "<symbol>" <file>` and read a focused window around the match instead of reading whole files.

Read [`docs/memory-bank/00-README.md`](../../memory-bank/00-README.md) first (per `AGENTS.md`), then read **only**:
1. This guide (`SMALL-MODEL-GUIDE.md`)
2. The active `PR-7*` file
3. The exact symbol blocks named in that file.

---

## 2. القواعد الست الأساسية (6 Core Guardrails)

1. **Web Bundle Ceiling (`<= 1,399,000 B` gzip `-9`), Eager Sentry & `0` Deferred Leaks:**
   - Never raise `DEFAULT_MAX_GZIP_BYTES` in `tool/check_web_bundle.mjs`.
   - Keep `sentry_flutter` initialized from line 1 of `main()`; keep `firebase-firestore-pipelines.js` `modulepreload`; never add new deferred public routes.
2. **PR 7.1 / 7.2 Gate & Firestore Rules 1,000-Expression Budget:**
   - Never merge `PR 7.2` before the owner confirms `HANDOFF.md` Checklist A (`PR 7.1` live gate) is complete.
   - In `firestore.rules`, `seasons` uses `active == true && deletedAt == null`, `alerts` uses `visible == true && deletedAt == null` (never `active`), literal field accesses only for the static `list` planner, and `col in contentCollections()` stays before `isAdmin()`.
3. **Stream Safety (ADR-038):**
   - `_col` in `content_repository.dart` must use generalized `guardTimeSensitive`, never wrapped inside `_guard` (`guardSeeded`), and never emitting `seed` as confirmed live data.
4. **Single Choke Point for Service Detail Fallback (`PR 7.4`):**
   - Put `facilityHasDetailContent(Facility)` in `lib/domain/item_detail.dart` and wire it through `detailItemOpens` and `cardDetailPath` so cards, direct route, related items, and `sitemap.dart` stay aligned with zero new Firestore fields.
5. **Protected Areas, ADR Numbers & Owner Ops:**
   - Never hardcode future ADR numbers in PR specs (write `next available ADR`); never run owner live checklists; never touch «المشرفون», «التبرعات», «مبنى الكنيسة الجديد», App Check enforcement, `APK_HOST`, `applicationId`, or Android signing.
6. **Stop & Escalate After 2 Failures:**
   - If the same check fails twice in a row, stop and report exact output instead of guessing.
