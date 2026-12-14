# Phase 22 — Admin UX Polish, Code Health & CI/CD Hardening

> **Baseline:** After Phase 21 (or Admin/Code-Health bundles `P22-1`..`P22-6a` can execute in parallel with Phases 19–21 where independent)
> **Status:** Planned (2026-12-14 Replan)
> **Scope:** 11 Bundles (`P22-1`..`P22-6b`: 10 Lane A, 1 Lane B). Completes admin UX polish, eliminates SonarCloud duplication across admin & public code, and hardens CI/CD workflows (NO Worker auto-deploy).

---

## Hard Constraints

- **Merge & CI Policy:** Squash merge only, exact head SHA, green CI (`flutter analyze`, `flutter test`, `tool/rules_test`, `gen_seed.py`, `check_web_bundle.mjs`), no bot approvals. Owner OK required for `firestore.rules`, Cloudflare Worker, backfills, major UI, and protected content («قداس الخميس», «التبرعات», «مبنى الكنيسة الجديد»).
- **Owner-Only Commands:** `firebase deploy`, `npx wrangler deploy`, `seed_firestore.js --force`. Never run by agents or CI.
- **Bundle & Quality Budgets:** `main.dart.js` gzip -9 `<= 1,162,000 B` (baseline `b23059a0`: `1,129,288 B`, headroom `+32,712 B`); `0` deferred leaks; CodeScene `code_health_review` & `pre_commit_code_health_safeguard` green; SonarCloud duplication `<= 3%`.
- **PR Size:** `~400` non-test lines max per PR (owner allows exceeding for redesign screens in Phases 19–21; explicitly stated per bundle).
- **Platform Quotas:** Cloudflare Workers Free `50` subrequests/invocation; KV `1,000` writes/day; Firebase Spark `50,000` reads/day; `firestore.rules` `1,000`-expression budget (ADR-099). Every PR states its net per-day Firestore read-cost impact.
- **Privacy (ADR-034):** Never send assistant questions, form text, user IDs, emails, IPs, or query strings to Sentry; `settings/features.errorReporting` kill-switch must remain intact.
- **Redesign Gate (Phases 19–21):** Mobile-first (NOT 1280px desktop canvases), deferred-loaded, 1 screen per PR, screenshots at `320 / 400 / 1400 px` in both `RTL` (Arabic) and `LTR` (English), held for owner visual approval.
- **Lane Purity:** Lane A = safe for Stitch/agents (NEVER contains a Lane B file — split if mixed). Lane B = owner-gated (`firestore.rules`, Worker `tool/*.js` / `wrangler.toml`, backfills, protected content, signing/`applicationId`, secrets, `APK_HOST`, release/deploy workflows).

---

## Bundles

### `P22-1` — Admin Validation, Destructive Safety, Arabic Inputs & Save Diff Formatting
- **Insight IDs:** `71666689`, `7c7edd7a`, `7163948d`, `a3721b4c`, `0ee99cf0`, `43d96bca`
- **Topic / Goal:** Surface silent validation errors on admin forms; add confirmation guards on destructive one-tap deletes (cover/gallery/block/subtype/admin expiry); normalize Arabic numerals/separators & bare hostnames in validators; localize raw English errors in Arabic admin screens; fix `save_diff.dart` BiDi arrows & weekday/time types; clear stale `DocEditor` banners on all field edits including `liturgies`.
- **Files Touched:** `lib/ui/admin/features_editor.dart`, `lib/ui/admin/banner_editor.dart`, `lib/ui/admin/appearance_editor.dart`, `lib/ui/admin/contact_admin.dart`, `lib/ui/admin/doc_editor.dart`, `lib/ui/admin/occasion_editor.dart`, `lib/ui/admin/save_diff.dart`, `lib/ui/admin/validators/admin_editor_helpers.dart`, `lib/ui/admin/validators/admin_input_parsers.dart`, plus tests
- **Estimated Non-Test Lines:** ~380L
- **Lane:** A
- **Dependencies:** `P15-6`, `P17-4`
- **Test Plan:** Admin validator & widget tests for Arabic numeral parsing, destructive confirmation dialogs, BiDi save diffs, and `liturgies` dirty banner refresh.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P22-2` — Admin Mobile Dialogs, l10n Collisions, Visibility Badges & Missing-English Workflow
- **Insight IDs:** `f39be9d4`, `1001964e`, `165d93b0`, `ce38fc94`, `7a8ce7da`, `b312f34d`, `df89814a` *(admin Sent Log UI)*
- **Topic / Goal:** Make admin dialogs/bilingual inputs responsive at 320–360px; resolve `searchHint` l10n collision & missing `isAr` checks; compute visibility badges factoring parent section/category/schedule/seasonPreset; add missing-English filter chip & per-collection breakdown; add season/stage filter chips & Arabic times in `CollectionListScreen`; fix Sent Log rendering successful season pushes as errors (`df89814a` UI).
- **Files Touched:** `lib/ui/admin/notifications_admin.dart`, `lib/ui/admin/admin_screens.dart`, `lib/ui/admin/contact_admin.dart`, `lib/ui/admin/collection_list.dart`, `lib/ui/admin/admin_strings.dart`, `lib/ui/admin/doc_editor.dart`, `lib/ui/admin/pending_delete.dart`, plus tests
- **Estimated Non-Test Lines:** ~395L
- **Lane:** A
- **Dependencies:** `P15-4b`, `P17-3`
- **Test Plan:** Admin widget tests at 320px width, visibility badge truth table, missing-English filter, and Sent Log season-push status pill.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P22-3` — Admin Staged Season Presets, Preview Parity & Season Undo Safety
- **Insight IDs:** `5c3a8ae2`, `d1448f26`, `a55ff23d`, `9e0f85c9`, `a16e395a`, `5e1ca1cd`, `5cdeea5b`
- **Topic / Goal:** Make `OverviewScreen`, `ChurchInfoScreen`, and `OccasionThemeEditor` honor staged `SeasonPreset` (`effectiveAt`/`phaseAt`/`expiredAt`) & fix Today echo clearing; render `TopEventCard` & occasion themes in `ScheduleDatePreviewSheet` and stop pinned header from crushing list on mobile; reject soft-deleted seasons inside `_apply`/`_syncDates` transactions; fix `SeasonPresetScreen` sticky dirty/error state & undo timer cancellation on tab switch.
- **Files Touched:** `lib/ui/admin/admin_screens.dart`, `lib/ui/admin/occasion_editor.dart`, `lib/ui/admin/schedule_date_preview.dart`, `lib/ui/admin/season_preset_admin.dart`, `lib/ui/admin/features_doc_shell.dart`, plus tests
- **Estimated Non-Test Lines:** ~395L
- **Lane:** A
- **Dependencies:** `P15-6`
- **Test Plan:** Admin widget tests for `SeasonPreset` staged echo, soft-deleted season rejection in `_apply`, and `ScheduleDatePreviewSheet` mobile 200% scale.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P22-4a` — Unified Admin Season Setup Workflow
- **Insight IDs:** `7a994cff`
- **Topic / Goal:** Streamline fragmented season setup across `admin_page`, `season_preset_admin`, `doc_editor`, and `collection_list` with guided checklist, safer `replacesRegular` default, and dated-liturgy duplication support.
- **Files Touched:** `lib/ui/admin/admin_page.dart`, `lib/ui/admin/season_preset_admin.dart`, `lib/ui/admin/doc_editor.dart`, `lib/ui/admin/collection_list.dart`, `lib/ui/admin/admin_schema.dart`, plus tests
- **Estimated Non-Test Lines:** ~320L
- **Lane:** A
- **Dependencies:** `P22-3`
- **Test Plan:** Admin widget tests for unified season checklist and liturgy duplication.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P22-4b` — Admin Notifications Workflow Split & Single Save
- **Insight IDs:** `18d32635`
- **Topic / Goal:** Split `NotificationsAdminSection`'s 5 mixed workflows into clear tabs/sections with one unambiguous save path and plain-language labels (removing cron jargon).
- **Files Touched:** `lib/ui/admin/admin_page.dart`, `lib/ui/admin/notifications_admin.dart`, plus tests
- **Estimated Non-Test Lines:** ~280L
- **Lane:** A
- **Dependencies:** `P15-5`, `P22-2`
- **Test Plan:** Admin widget tests for tabbed notifications workflows and single-save state.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P22-4c` — Mobile Navigation State & Draft Persistence
- **Insight IDs:** `432497c4`
- **Topic / Goal:** Move `ActivitiesPage`, `MassSchedulePage`, and `ContactPage` filter/draft state into Riverpod providers so route navigation or 900px rotation never drops user selections or in-progress drafts.
- **Files Touched:** `lib/state/providers.dart`, `lib/ui/pages/activities_page.dart`, `lib/ui/pages/mass_schedule_page.dart`, `lib/ui/pages/contact_page.dart`, plus tests
- **Estimated Non-Test Lines:** ~260L
- **Lane:** A
- **Dependencies:** `P18-1`, `P18-8b`
- **Test Plan:** Widget tests verifying filter & contact draft persistence across route push/pop and viewport resize across 900px breakpoint.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.6 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P22-5a` — Code Health: Shared Admin Sync Shell, Feature Editor Chrome & Bulk Selection
- **Insight IDs:** `71bc1d3b`, `d011e566`, `92028615`
- **Topic / Goal:** Extract shared live-doc sync/revert shell across `FeaturesDocShell`, `ChurchInfoScreen`, `ContactCategoriesScreen`, and `NotificationsAdminSection`; extract shared feature-editor chrome (`AppearanceScreen`, `BannerScreen`, `FeaturesScreen`); extract `BulkSelection` helper shared by `admin_screens.dart` and `collection_list.dart` to drive SonarCloud duplication `<= 3%`.
- **Files Touched:** `lib/ui/admin/features_doc_shell.dart`, `lib/ui/admin/appearance_editor.dart`, `lib/ui/admin/banner_editor.dart`, `lib/ui/admin/features_editor.dart`, `lib/ui/admin/admin_screens.dart`, `lib/ui/admin/contact_admin.dart`, `lib/ui/admin/collection_list.dart`, `lib/ui/admin/bulk_selection.dart` *(new)*, plus tests
- **Estimated Non-Test Lines:** ~360L
- **Lane:** A
- **Dependencies:** `P22-1`, `P22-3`
- **Test Plan:** Existing & new admin tests (`test/admin_bulk_select_test.dart`, `test/admin/features_editor_test.dart`), CodeScene `code_health_review`.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` chunk; net reduction).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P22-5b` — Code Health: `DocEditor` & `PendingDelete` Deduplication
- **Insight IDs:** `909bab26`, `3d746f5c`
- **Topic / Goal:** Extract `doc_editor_chrome.dart` to eliminate duplicated controller lifecycle & card/banner trees in `doc_editor.dart`; unify single-item & `deleteBatch` state machine in `pending_delete.dart` with direct `deleteBatch` unit tests.
- **Files Touched:** `lib/ui/admin/doc_editor.dart`, `lib/ui/admin/doc_editor_chrome.dart` *(new)*, `lib/ui/admin/pending_delete.dart`, plus `test/admin/pending_delete_test.dart`
- **Estimated Non-Test Lines:** ~265L
- **Lane:** A
- **Dependencies:** `P22-1`
- **Test Plan:** `test/admin/pending_delete_test.dart` (including `deleteBatch`), `flutter analyze`, `flutter test`, CodeScene `code_health_review`.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P22-5c` — Code Health: Public Readings Dedup, Dead Notification APIs, RadioListTile & Web Auth Cleanups
- **Insight IDs:** `157cc533`, `f1b7f867`, `5f8c2ea2`, `54bf856d`
- **Topic / Goal:** Deduplicate share payload & error sliver trees in `readings_page.dart`; remove dead `unsubscribeAll` & `reconcileReminders` APIs; migrate deprecated `RadioListTile` `groupValue`/`onChanged` in `reminder_sheet.dart`; remove `@visibleForTesting` FlutterFire getter calls in web auth loaders.
- **Files Touched:** `lib/ui/pages/readings_page.dart`, `lib/data/web_push_repository.dart`, `lib/domain/reminders.dart`, `lib/ui/widgets/reminder_sheet.dart`, `lib/data/auth_loader_web.dart`, `lib/data/firebase_bootstrap_auth_web.dart`, plus tests
- **Estimated Non-Test Lines:** ~245L
- **Lane:** A
- **Dependencies:** `P19-3`
- **Test Plan:** `flutter analyze`, `flutter test`, `check_web_bundle.mjs`.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~-0.5 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P22-6a` — CI Python Milestone Recompression Tests
- **Insight IDs:** `218d64d5`
- **Topic / Goal:** Add `python3 -m unittest tool/recompress_milestones_test.py` to `.github/workflows/ci.yml` (test step only — touches no secrets, permissions, or deploy jobs).
- **Files Touched:** `.github/workflows/ci.yml` *(test step only)*
- **Estimated Non-Test Lines:** ~15L
- **Lane:** A
- **Dependencies:** None
- **Test Plan:** CI run executes `tool/recompress_milestones_test.py` and passes.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P22-6b` — Release, Deploy, Rules & Android CI/CD Security Hardening
- **Insight IDs:** `3337836d`, `1a5695bc`, `b5b36f63`, `4cff806e`, `9d05d318`, `8a3bc0f9`, `9b4eef4d`, `71c3894e`, `40c34b79`, `2291a209`
- **Topic / Goal:** Use shared `./.github/actions/firebase-credentials` in `android.yml`; add `concurrency` to `deploy-rules` and PR runs; add `flutter analyze` & `flutter test` gates and Gradle caching to `android.yml`; run `test:hosting` & `check_web_bundle.mjs` in `deploy.yml`; pin `firebase-tools` & `npm ci` versions; restrict token `permissions`; add `timeout-minutes`; pass `${{ vars.* }}` via `env:` instead of direct shell interpolation. **Guardrail:** NEVER add `CLOUDFLARE_API_TOKEN` or Worker auto-deploy.
- **Files Touched:** `.github/workflows/deploy.yml`, `.github/workflows/android.yml`, `.github/workflows/seed.yml`, `.github/workflows/ci.yml` *(permissions only)*
- **Estimated Non-Test Lines:** ~205L
- **Lane:** B (Owner-gated: release/deploy/signing workflows)
- **Dependencies:** `P22-6a`
- **Test Plan:** YAML syntax validation + PR CI dry-run verifying `concurrency`, `permissions`, `flutter analyze`/`test`, and `check_web_bundle.mjs` pass.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B`.
- **Rollback Plan:** `git revert <merge-sha>`.
