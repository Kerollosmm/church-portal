# Small-Model Execution Guide (2026-12-14 Roadmap — Phases 15–22)

> **Audience:** Flash / lightweight coding agents & Stitch Lane A workers executing pre-planned bundles from [`ROADMAP.md`](ROADMAP.md) and `docs/plans/phase15..22/PLAN.md`.
> **Baseline:** `origin/main` @ `b23059a0` (`ADR-195`).

---

## 1. Quick Start & Symbol-First Navigation

1. Read `AGENTS.md`, `docs/memory-bank/00-README.md`, this guide, and **only** the target bundle in `docs/plans/phaseNN/PLAN.md`.
2. **Never guess line numbers or read entire multi-thousand-line files** (`doc_editor.dart`, `collection_list.dart`, `notifications_admin.dart`, `admin_screens.dart`). Locate symbols first:
   ```powershell
   git grep -n "<symbol>" <file>
   ```
   Then read a focused window around the match.
3. Work on an isolated feature branch (`feat/…`, `fix/…`, `docs/…`, `chore/…`) or git worktree. **Never commit or push to `main`.**

---

## 2. Strict Lane A vs Lane B Boundaries

Check your bundle's `Lane` field before touching any file:

- **Lane A (Safe for Stitch / Agents):** Pure Dart/Flutter UI, domain logic, tests, web JS/HTML (`web/pwa_update.js`, `web/boot_splash.js`), and `tool/check_web_bundle.mjs` / `tool/gen_og_shells.mjs`.
  - **STOP IMMEDIATELY** if a Lane A task appears to require editing any **Lane B** file:
    - `firestore.rules`
    - Cloudflare Worker files: `wrangler.toml`, `tool/cf_push_worker.js`, `tool/assistant_worker.js`, `tool/assistant_grounding.js`, `tool/push_*.js`, `tool/readings_syncer.js`, `tool/firestore_rest.js`, `tool/worker_sentry.js`
    - `tool/gen_seed.py` / `tool/seed_firestore.js` / backfills
    - Protected content: «قداس الخميس», «التبرعات», «مبنى الكنيسة الجديد»
    - Release/deploy workflows & signing: `.github/workflows/deploy.yml`, `android.yml`, `seed.yml`, `android/app/build.gradle*`, secrets, `APK_HOST`
- **Lane B (Owner-Gated):** Requires explicit owner review & approval before merge.
  - **Phase 15 `P15-1` Rule:** Write a **failing test per security issue BEFORE applying the fix**.
  - **Owner-only commands (NEVER run):** `firebase deploy`, `npx wrangler deploy`, `seed_firestore.js --force`.

---

## 3. Hard Constraints Checklist

- **PR Size:** `<= ~400` non-test lines per PR (only Phases 19–21 redesign screens have an explicit owner exception).
- **Bundle Size:** `main.dart.js` gzip `-9 <= 1,162,000 B` (baseline `b23059a0`: `1,129,288 B`), **0 deferred leaks**. Never import `lib/ui/admin/**` or deferred pages eagerly into `main.dart.js`.
- **Firestore Rules Budget (ADR-099):** `1,000` expressions max per request. Keep new keys out of large legacy allow-lists; use `'key' in changed`; always add worst-case whole-doc emulator tests in `tool/rules_test/rules.test.mjs`.
- **4-Places Rule:** Adding/changing a persisted field touches:
  1. Model (`lib/domain/*.dart`)
  2. Admin schema (`lib/ui/admin/admin_schema.dart`)
  3. `firestore.rules` (+ `tool/rules_test/rules.test.mjs`)
  4. `tool/gen_seed.py` (unless explicitly unseeded, e.g. `P18-10` «التبرعات») — plus unit/widget tests.
- **Time & Localization:** All time logic uses `CairoTime` (`Africa/Cairo`). Public strings go in `lib/core/l10n.dart` (`[ar, en]`); admin strings go in `lib/ui/admin/admin_strings.dart`. Wrap time ranges, URLs, phones, and verse refs in Unicode BiDi isolates / `TextDirection.ltr`.
- **Privacy (ADR-034):** Never send assistant questions, form text, user IDs, emails, IPs, or query strings to Sentry; preserve `settings/features.errorReporting`.
- **Never Invent Content:** Unverified church data stays `sample: true`. **Never** seed or hardcode bank/IBAN/InstaPay/Vodafone Cash numbers on `/donations` (`P18-10`).
- **Docs in Same PR:** Update `docs/memory-bank/` and Arabic `documentation/` in the same PR when behaviour, admin screens, switches, or workflows change.

---

## 4. Redesign Protocol (Phases 19–21 Only)

1. **Mobile-First:** Design for `320 px` and `400 px` mobile viewports first, scaling cleanly to `1400 px` desktop — **never** build 1280px desktop-only canvases.
2. **Deferred Loading:** Every redesigned screen (and `home_scrubber.dart` in `P19-1`) MUST be `deferred as` loaded and listed in `DEFAULT_DEFERRED_MODULES` in `tool/check_web_bundle.mjs`.
3. **One Screen Per PR:** Do not combine multiple redesign screens into one PR.
4. **6 Screenshots Required:** Capture and attach screenshots at `320 px`, `400 px`, and `1400 px` in both `RTL` (Arabic) and `LTR` (English), and hold the PR for owner visual approval.

---

## 5. Verification Commands & Loop Breaker

Run the checks relevant to your bundle before pushing:

```powershell
flutter analyze
flutter test                                # sandbox: $env:NO_PROXY="127.0.0.1,localhost"; flutter test
node --test tool/*.test.mjs                 # when touching tool/*.js
node --test web/*.test.mjs                  # when touching web/*.js
cd tool/rules_test; npm ci; npm test        # when touching firestore.rules
python3 tool/gen_seed.py                    # when touching tool/gen_seed.py
flutter build web --release --source-maps
node tool/check_web_bundle.mjs build/web
```

- **CodeScene:** Run `code_health_review` on changed files and `pre_commit_code_health_safeguard` before finishing (SonarCloud duplication `<= 3%`).
- **Loop Breaker:** If the same check, test, or build fails **twice in a row** for the same reason, **STOP** and report what you tried and saw instead of making a third blind attempt.
