# دليل التنفيذ لنموذج أصغر (Small-Model Guide — Phase 11)

> Every PR packet in Phase 11 targets symbols by **file path and symbol name**, not fragile line numbers.

---

## 1. استهداف الرموز (Symbol-First Navigation)

Locate targets with `git grep -n "<symbol>" <file>` and read a focused window around the match. Read `docs/memory-bank/00-README.md`, this guide, the active `PR-*.md` packet, and only the named symbol blocks.

---

## 2. القواعد الأساسية (Core Guardrails)

1. **Web Bundle Ceiling (`<= 1,162,000 B` gzip `-9`) & Deferred Isolation:** Never raise `DEFAULT_MAX_GZIP_BYTES` in `tool/check_web_bundle.mjs`. Keep deferred routes/sheets isolated.
2. **CodeScene `10.0` on New Files & Zero Drops:** `tool/push_reminders.js` (`>= 6.77`), `lib/domain/season_preset.dart` (`>= 6.69`), and all `10.0` files must not drop. Extract flat top-level pure helpers (`<= 4` args).
3. **Zero `firestore.rules` Changes in Phase 11:** الحزم الخمس لا تمس `firestore.rules`. في `PR-11.3` مدِّد `MAX_SUBREQUESTS_PER_RUN` (36) ولا تفتح كرونًا بلا عدّاد.
4. **320px RTL & WCAG AA Contrast:** `PR-11.2` and `PR-11.4` require `320 px`, `400 px`, `1400 px` RTL/LTR screenshots before merge.
5. **PR Size (`~400` Non-Test Lines):** Keep each PR focused; split if approaching limit.
6. **Stop at Ready & Loop Breaker:** One PR at a time; stop at "ready for review"; stop after 2 consecutive failures on the same check.
