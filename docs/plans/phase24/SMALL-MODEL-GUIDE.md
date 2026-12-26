# Phase 24 — Small-Model Execution Guide

> **Audience:** Fast coding agents executing single pre-planned specs under `docs/plans/phase24/`.
> **Baseline:** `origin/main` @ `e4e2f603` (`ADR-243`). Read [PLAN.md](PLAN.md), [HANDOFF.md](HANDOFF.md), and **only** your assigned `PR-24.*.md`.

---

## 1. Symbol-First Navigation

Never read whole multi-thousand-line files (`doc_editor.dart`, `collection_list.dart`, `admin_screens.dart`, `firestore.rules`, `rules.test.mjs`, `assistant_worker.js`, `assistant_grounding.js`, `firestore_rest.js`, `push_daily.js`). Locate exact symbols first, then read small line windows:

```powershell
git grep -n "isTestOrDraftPriest\|alertsProvider\|priestsProvider\|saintsProvider" lib/
git grep -n "buildSeasonProgramBatch\|rebaseSeasonDraftsToWindow\|isWeddingBookingEffectivelyOff\|_readActiveSeasons" lib/
git grep -n "_hasDonationBlock\|_restorePendingDraft\|commitSeasonWorkspaceSave\|_clearSentLog" lib/
git grep -n "admin-clear-expiry\|_addDialog\|_restoreFromTrash\|reorder(" lib/
git grep -n "validContactMessage\|validPageUpdate\|mediaHasDonationRef\|validNotifyRow\|ownPriest\|validDateOrder" firestore.rules
git grep -n "checkAssistantQuota\|evaluateQuota\|startPrefetchWave\|checkRefreshCooldown\|callGemini" tool/
git grep -n "listCollectionPage\|purgeExpiredTrash\|runDailyMaintenance\|buildContactFormLines\|reportWorkerSentryEvent" tool/
```

---

## 2. Top 10 Phase 24 Traps (Verified Against `origin/main` `e4e2f603`)

1. **Never add any method (abstract or concrete) to `AdminBackend` (`lib/data/admin_repository.dart`):** 4 test classes use `implements AdminBackend` (`test/contact_inbox_test.dart:10`, `test/hall_booking_deeplink_test.dart:49`, `test/admin/admin_repository_test.dart:145`, `test/notifications_admin_test.dart:15`). Reuse existing `saveDocFresh`, `saveDocsFresh`, `updateFresh`, and `batchWriteChunked`.
2. **Keep `AboutPage`'s `!isTestOrDraftPriest` filter (`PR-24.1`):** `test/ui_design_audit_cleanup_test.dart:182-209` overrides `priestsProvider` directly with a test priest. Removing the `AboutPage` check breaks that test.
3. **Omit `{'pending': true}` map keys in `admin_draft_codec.dart` (`PR-24.3`):** `test/admin/admin_draft_store_test.dart:134` asserts `loaded!.values['image']` is `isNull`. Omitting the key satisfies `isNull` while keeping `containsKey('image') == false`, so `{...baseline, ...draft.values}` preserves `baseline['image']` and still clears on intentional `'image': null` deletion.
4. **Gate untouched new-season drafts with `_wsProgramAutoUnrebased` (`PR-24.2`):** `test/admin/season_workspace_test.dart:369-463` expects zero duplicate liturgy writes when saving an untouched new season with an undated liturgy. Return `false` from `_seasonProgramDirty` when `_wsProgramAutoUnrebased && !_wsProgramManualEdit`.
5. **Allow `'updatedBy'` in `6c43f2c1` (`PR-24.6`):** `AdminRepository.reorder` (`lib/data/admin_repository.dart:1095-1106`) calls `_stamp` (`L561-565`), which writes `['order', 'updatedAt', 'updatedBy']`. Use `changed.hasOnly(['order', 'updatedAt', 'updatedBy'])`.
6. **Keep `:batchWrite` in `purgeExpiredTrash` (`PR-24.7b`):** `tool/push_daily.js:555-652` already uses `:batchWrite` (non-atomic per-write status so `FAILED_PRECONDITION` skips conflicts cleanly). Do not switch to `:commit`.
7. **Golden Rule 3 & `let` caching in `firestore.rules` (`PR-24.6`):** Use `'startsAt' in changed || 'endsAt' in changed` (not `changed.hasAny`). Cache `getAfter(meta/contact_rate)`, `settings/features`, and `settings/contact` in `let` bindings so the 2-doc `contact_messages` batch uses `7` accesses (`< 10`).
8. **Expected existing test updates:**
   - `test/domain/season_schedule_templates_test.dart:262-300` (`PR-24.2`: soft-delete `updates` instead of `deletes`).
   - `tool/rules_test/rules.test.mjs:40-52,2422-2423` (`PR-24.6`: legacy category-less contact payload if dropped), `:375-391` (`m1` ref-less media delete by `ed`), `:5509-5523` (`ed` editing `titleAr` on donation-block page).
   - `tool/assistant_worker.test.mjs:645-675,893-899` (`PR-24.7a`: cold-isolate 2 KV waves vs warm-isolate 1 wave), `:1404-1446` (`PR-24.7a`/`7b`: quota accounting on `safety_blocked`/overload and retry count).
   - `tool/cf_push_worker.test.mjs:320-393` (`PR-24.7b`: Cron 4 skipping grounding when trash ran).
9. **Client Firestore `Transaction` cannot query collections (`PR-24.4`):** For concurrent zero-owner lockout protection (`033bbdc9`), read known owner `admins/{uid}` doc refs inside `saveDocsFresh` / `_txWrite`.
10. **Never edit `tool/assistant_grounding.js` in Lane A `PR-24.2`:** Its wedding-lockout parity fix lives in Lane B `PR-24.7b`.

---

## 3. Lane Boundaries & Per-Wave Verification Matrix

- **Lane A (`PR-24.1`–`PR-24.4`):** Never touch `firestore.rules`, `tool/*.js`, `wrangler.toml`, `assets/seed/`, or `tool/gen_seed.py` (deleting unused `assets/art/church-*.webp` in `PR-24.1` is explicitly approved).
- **Lane B (`PR-24.5`, `PR-24.6`, `PR-24.7a`, `PR-24.7b`):** Follow exact spec scope; never run `npx wrangler deploy` or `seed_firestore.js --force`.

| PR | Targeted Tests | Full Gate Before Push |
| :--- | :--- | :--- |
| `PR-24.1` | `flutter test test/ui_design_audit_cleanup_test.dart test/providers_test.dart test/site_search_test.dart test/app_update_test.dart test/app_updater_service_test.dart test/art_assets_guard_test.dart` | `flutter analyze`, full `flutter test`, web build + `check_web_bundle.mjs`, CodeScene |
| `PR-24.2` | `flutter test test/domain/season_schedule_templates_test.dart test/admin/season_workspace_test.dart test/domain/booking_policy_test.dart test/liturgical_booking_policy_widget_test.dart test/assistant_context_test.dart test/assistant_session_test.dart test/hall_booking_deeplink_test.dart` | `flutter analyze`, full `flutter test`, web build + `check_web_bundle.mjs`, CodeScene |
| `PR-24.3` | `flutter test test/revisions_test.dart test/admin/admin_draft_store_test.dart test/admin/doc_editor_test.dart test/admin/season_workspace_test.dart test/admin/doc_editor_season_replace_test.dart` | `flutter analyze`, full `flutter test`, web build + `check_web_bundle.mjs`, CodeScene |
| `PR-24.4` | `flutter test test/notifications_admin_widget_test.dart test/notifications_admin_test.dart test/admin_ux_polish_test.dart test/admin/admin_action_guard_workflows_test.dart test/admin/collection_list_helpers_test.dart test/admin_bulk_select_test.dart test/admin/admin_repository_test.dart test/admin/admins_screen_test.dart` | `flutter analyze`, full `flutter test`, web build + `check_web_bundle.mjs`, CodeScene |
| `PR-24.5` | `flutter test test/western_numerals_polish_test.dart test/donations_page_test.dart test/admin/donations_admin_test.dart` | `flutter analyze`, full `flutter test`, web build + `check_web_bundle.mjs`, CodeScene |
| `PR-24.6` | `(cd tool/rules_test && npm test)` | `rules_test`, `flutter analyze`, full `flutter test`, CodeScene |
| `PR-24.7a` | `node --test tool/assistant_worker.test.mjs tool/push_queue_http.test.mjs tool/worker_sentry.test.mjs` | Full `node --test`, `flutter analyze` (if Dart touched), CodeScene |
| `PR-24.7b` | `node --test tool/firestore_rest.test.mjs tool/cf_push_worker.test.mjs tool/assistant_grounding.test.mjs tool/assistant_worker.test.mjs` + `flutter test test/assistant_conversation_test.dart` | Full `node --test`, `flutter analyze`, full `flutter test`, web build + `check_web_bundle.mjs`, CodeScene |

---

## 4. Loop Breaker

If the same test, build, emulator failure, or CI job fails **twice in a row** for the same reason, **stop**, record what you tried and saw in `.work/<branch>/status.md`, and report to the owner instead of guessing a third time.
