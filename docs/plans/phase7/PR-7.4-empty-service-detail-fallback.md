# PR 7.4 — Empty Service Detail Fallback & Admin Hint

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep `nursery`, `employment`, and `library` cards listed on `/public-services`, auto-disable detail pages for any `Facility` that has no real content after `stripPendingPlaceholders` (card non-tappable, direct URL `/public-services/<id>` shows `ContentUnavailable`, excluded from `sitemap.dart` and related items), and show an admin hint explaining why the detail page is hidden until description, hours, phone, or detail fields are filled. Zero new Firestore collections or fields.

**Architecture:** Live `nursery`, `employment`, and `library` docs store `'… — التفاصيل في انتظار تأكيد الكنيسة.'` in `descAr`, which `stripPendingPlaceholders` strips to `''`. One pure `facilityHasDetailContent(Facility)` predicate in `lib/domain/item_detail.dart` wired into `detailItemOpens` and `cardDetailPath` (`lib/ui/widgets/cards.dart`) keeps cards, direct routes, related items, and `sitemap.xml` synchronized.

**Tech Stack:** Dart (`lib/domain/item_detail.dart`, `lib/domain/models.dart`), Flutter (`PublicServicesPage`, `ItemDetailPage`, `DocEditor`), `admin_schema.dart`.

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7.4`, `Q8`), `origin/main` @ `4d2b350`.

## Global Constraints
- **Prerequisite:** `PR 7.3` merged.
- **Branch:** `fix/p7-4-empty-service-fallback`.
- **No new Firestore fields or collections:** Pure derived predicate over existing fields only (`firestore.rules` and `tool/gen_seed.py` untouched).
- **Do not hide non-empty detail facilities:** If an admin fills `detailsAr`, `extraFields`, `gallery`, `image`, `whatsapp`, socials, `externalUrl`, or `contactNoteAr`, the detail page stays active even if card `desc`/`hours`/`phone` are blank.

## Review Focus
1. **Single choke point:** `facilityHasDetailContent` gates `cardDetailPath`, `ItemDetailPage` (`DetailState.unavailable`, `noindex`), `pickRelated`, and `sitemapXml`.
2. **Placeholder stripping parity:** `Facility.hoursAr`/`hoursEn` also pass through `stripPendingPlaceholders` in `Facility.fromMap` (matching `descAr`/`descEn`).
3. **Auto-recovery:** Filling any qualifying field in `/admin` re-enables the detail page automatically with zero extra toggle.

---

### Task 1: Pure `facilityHasDetailContent` Predicate & Wiring (`lib/domain/item_detail.dart`)

**Files:**
- Modify: `lib/domain/models.dart` (`Facility.fromMap`)
- Modify: `lib/domain/item_detail.dart` (`detailStateFor`, `detailItemOpens`, add `facilityHasDetailContent`)
- Modify: `lib/ui/widgets/cards.dart` (`cardDetailPath` or `PublicServicesPage` call site)
- Modify: `test/item_detail_test.dart`

- [ ] **Step 1: Write failing unit tests in `test/item_detail_test.dart`**

Test:
1. Live-style placeholder `Facility` (`descAr: 'حضانة للأطفال — التفاصيل في انتظار تأكيد الكنيسة.'`, empty `hours`, `phone`, `image`, `ItemDetails`) → `facilityHasDetailContent == false`, `detailItemOpens == false`, `cardDetailPath == null`, and `sitemapXml` omits `/public-services/<id>`.
2. `Facility` with real `descAr` OR `hoursAr` OR `phone` OR `image` OR `detailsAr` OR `extraFields` OR `gallery` OR `whatsapp` OR `externalUrl` → `facilityHasDetailContent == true` and `detailItemOpens == true`.

- [ ] **Step 2: Run test to verify it fails**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/item_detail_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `facilityHasDetailContent` & wire into `detailItemOpens` / `detailStateFor` / `cardDetailPath`**

Also strip pending placeholders on `hoursAr`/`hoursEn` in `Facility.fromMap`.
Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/item_detail_test.dart`
Expected: PASS.

---

### Task 2: Public Card/Page Verification & `/admin` Hint (`admin_schema.dart`, `DocEditor`)

**Files:**
- Modify: `lib/ui/pages/public_services_page.dart` (`_FacilityCard`), `lib/ui/pages/item_detail_page.dart` (`ItemDetailPage`)
- Modify: `lib/ui/admin/admin_schema.dart` (`facilities` `detailsEnabled` hint), `lib/ui/admin/doc_editor.dart`, `lib/ui/admin/admin_strings.dart`
- Create/Modify: `test/public_services_detail_fallback_test.dart`

- [ ] **Step 1: Write failing widget tests (`test/public_services_detail_fallback_test.dart`)**

Verify at `320 px`, `400 px`, and `1400 px` (Arabic RTL & English LTR):
1. Empty-placeholder `nursery` card renders on `/public-services` without `DetailsLink` and is non-tappable.
2. Direct route `/public-services/nursery` shows `ContentUnavailable` (`noindex`).
3. Admin `DocEditor` on an empty `facilities` doc displays the inline hint («صفحة التفاصيل مخفية عن الزوار حتى يتم إضافة وصف أو مواعيد أو تليفون أو تفاصيل.»).

- [ ] **Step 2: Run test to verify it fails**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/public_services_detail_fallback_test.dart`
Expected: FAIL.

- [ ] **Step 3: Wire `facilities`-specific `detailsEnabled` hint + inline `DocEditor` banner**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/public_services_detail_fallback_test.dart`
Expected: PASS.

---

### Task 3: Full Verification & Docs Sync

- [ ] **Step 1: Run full local gate & bundle check**

Run:
`NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub && flutter build web --release --source-maps && python3 tool/fingerprint_icon_fonts.py build/web && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web`
Update `docs/memory-bank/06-features.md`, `07-admin-dashboard.md`, `10-decisions-and-history.md` (`next available ADR`), `documentation/`, and [STATUS.md](STATUS.md).
Commit with explicit `git add` pathspecs.
