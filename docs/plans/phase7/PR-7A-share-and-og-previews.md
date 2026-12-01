# PR 7A — Static `.html` OG Previews (`#108`) & Share/Copy (`#110`, `#118`, `#121`)

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give every public route its own `<title>`, `og:title`, `og:description`, `og:url`, `og:image`, and `<link rel="canonical">` for social crawlers (`#108`) via deploy-time static `.html` shells on Firebase Hosting ($0, `0 B` main bundle, no Cloudflare Worker), update verse sharing to include verse text and reference (`#110`), add native share sheets with copy fallback (`#118`), and make reading passages selectable with per-passage copy (`#121`).

**Architecture:** `firebase.json` already enables `cleanUrls: true` and `deploy.yml` already runs `tool/export_public_content.js` and `tool/fetch_readings.js`. A post-build script (`tool/gen_og_shells.mjs`) clones `build/web/index.html` (preserving `flutter_bootstrap.js` and `<base href="/">`) into extension-matched `.html` files, rewriting only `<head>` meta tags with HTML-escaped strings.

**Tech Stack:** Node.js (`tool/gen_og_shells.mjs`), GitHub Actions (`.github/workflows/deploy.yml`), `firebase.json`, Dart/Flutter (`readings_page.dart`, `item_detail_page.dart`, `notifications_page.dart`, `lib/domain/share.dart`).

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7A`, `#108`, `#110`, `#118`, `#121`, `Q1`), `origin/main` @ `4d2b350`.

## Global Constraints
- **HARD GATE:** Do **NOT** start until [STATUS.md §3 Part A Launch Exit Gate](STATUS.md#3-بوابة-الخروج-للإطلاق-part-a-launch-readiness-exit-gate--hard-gate-before-part-b) is completely ticked and approved by the owner.
- **Branch:** `feat/p7a-share-and-og-previews`.
- **No Cloudflare Worker for `#108`:** Static Firebase Hosting `.html` shells only; `**/*.html` stays `no-cache, no-store, must-revalidate`.
- **Bundle ceiling fixed:** `<= 1,399,000 B` gzip `-9`, `0` deferred leaks.

## Review Focus
1. **Crawler & human parity:** Every generated `.html` shell boots the exact same Flutter app (`flutter_bootstrap.js`) for visitors, with HTML-escaped `<head>` OG/canonical tags and HTTPS `og:image` fallback to `/og-image.jpg`.
2. **Verse & passage share:** Shared text includes `«{verse}»\n{ref}\n{url}` (`kCanonicalOrigin`) without tracking params; native share (`navigator.share` / Android `ACTION_SEND`) falls back cleanly to clipboard copy.
3. **Selectable passages:** Every reading passage in `readings_page.dart` is selectable and offers a per-passage «نسخ» button.

---

### Task 1: Build-Time Static Per-Route `.html` OG Shells (`#108`)

**Files:**
- Create: `tool/gen_og_shells.mjs`, `tool/gen_og_shells.test.mjs`
- Modify: `firebase.json` (ensure `**/*.html` header `Cache-Control: no-cache, no-store, must-revalidate`)
- Modify: `.github/workflows/deploy.yml` (invoke `gen_og_shells.mjs` after `flutter build web`, `export_public_content.js`, and `fetch_readings.js`, plus verify generated `og:url` & `canonical`)

- [ ] **Step 1: Write failing Node tests (`tool/gen_og_shells.test.mjs`)**

Test: clones `index.html` into `mass-schedule.html`, `about/priests/<id>.html`, `section/<slug>.html`, `page/<slug>.html`, `readings/<date>.html`; escapes HTML characters in Firestore titles/descriptions; falls back to `/og-image.jpg` when item has inline `media/{id}` or no HTTPS `image.url`; preserves `<base href="/">` and `flutter_bootstrap.js`.

- [ ] **Step 2: Run test to verify it fails**

Run: `node --test tool/gen_og_shells.test.mjs`
Expected: FAIL.

- [ ] **Step 3: Implement `tool/gen_og_shells.mjs`, update `firebase.json` and `deploy.yml`**

Run: `node --test tool/gen_og_shells.test.mjs`
Expected: PASS.

---

### Task 2: Verse/Passage Share (`#110`), Native Share Sheet (`#118`) & Selectable Readings (`#121`)

**Files:**
- Modify: `lib/domain/share.dart` (`kCanonicalOrigin`, `formatVerseShareText`, `formatPassageShareText`)
- Modify: `lib/ui/pages/readings_page.dart` (`_shareReading`, `_buildReadingCard` with `SelectionArea` / `SelectableText` + per-passage copy)
- Modify: `lib/ui/pages/item_detail_page.dart`, `lib/ui/pages/notifications_page.dart`, `lib/core/launch.dart` (or platform share helper using `navigator.share` / `ACTION_SEND` with clipboard fallback)
- Modify: `test/share_test.dart`, `test/readings_page_test.dart`

- [ ] **Step 1: Write failing tests in `test/share_test.dart` and `test/readings_page_test.dart`**

Assert `formatVerseShareText` and `formatPassageShareText` output expected Arabic format with `kCanonicalOrigin`, native share falls back to clipboard copy when unavailable, and reading passages are selectable with per-passage copy.

- [ ] **Step 2: Run tests to verify they fail**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/share_test.dart test/readings_page_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement share helpers, native share fallback, and selectable passages**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/share_test.dart test/readings_page_test.dart`
Expected: PASS.

---

### Task 3: Full Verification & Docs Sync

- [ ] **Step 1: Run full local gate, bundle check & sync docs**

Run:
`NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub && node --test web/*.test.mjs tool/*.test.mjs && flutter build web --release --source-maps && python3 tool/fingerprint_icon_fonts.py build/web && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web`
Update `docs/memory-bank/06-features.md`, `10-decisions-and-history.md` (`next available ADR`), `documentation/`, and [STATUS.md](STATUS.md).
Commit with explicit `git add` pathspecs.
