# Phase 17 — UX Foundations: WCAG 2.2 Accessibility, Arabic/RTL & Visual Tokens

> **Baseline:** After Phase 16 (`main.dart.js` headroom `~+67 KB` gzip)
> **Status:** Planned (2026-12-14 Replan)
> **Scope:** 5 Bundles (`P17-1`..`P17-5`, ALL Lane A). Establishes accessible contrast, 48dp targets, 200% text scaling, BiDi/RTL parity, and shared theme tokens before Phase 18 features & Phases 19–21 redesigns.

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

### `P17-1` — WCAG Contrast, Non-Text Borders, Focus Semantics & Landmarks
- **Insight IDs:** `edf704da` *(P1)*, `988185a3` *(P1)*, `1fa5ac19` *(P1)*, `0900b2c9`, `50b13eff`, `b948f163`
- **Topic / Goal:** Fix switch/chip state contrast (`activeTrackColor`, checkmarks), upgrade hairline borders to `>= 3:1` non-text contrast, add skip-to-main link & semantic landmarks (`AppShell`, `PageBody`, `Footer`), remove `excludeSemantics: true` from action buttons/links, add keyboard focus & selected states to desktop nav & `sealTabHome`, and fix banner/reminder accessible names.
- **Files Touched:** `lib/core/theme.dart`, `lib/domain/occasion_theme.dart`, `lib/ui/widgets/app_shell.dart`, `lib/ui/widgets/common.dart`, `lib/ui/widgets/cards.dart`, `lib/ui/widgets/today_widgets.dart`, `lib/ui/widgets/remind_me.dart`, `lib/ui/pages/home_page.dart`, `lib/ui/pages/notifications_page.dart`, `lib/ui/pages/mass_schedule_page.dart`, `lib/ui/widgets/landmarks.dart` *(new)*, `lib/ui/widgets/accessible_nav.dart` *(new)*, plus `test/accessibility_test.dart`
- **Estimated Non-Test Lines:** ~395L
- **Lane:** A
- **Dependencies:** `P16-1`
- **Test Plan:** Accessibility widget tests verifying 3:1 border contrast, 4.5:1 switch/chip contrast, keyboard tab traversal across header nav & skip link, and semantic labels/roles at 320/400/1400 px RTL & LTR.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+1.2 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P17-2` — Live Announcements, Motion Pause, Map Focus & Pointer Zoom
- **Insight IDs:** `e1e8b84c` *(P1)*, `61b578ed`, `fd78823a`, `d86b30c0`, `c15ba995`
- **Topic / Goal:** Add user pause controls & `@media (prefers-reduced-motion: reduce)` for `HeroStage`, `HeroAmbientLayer`, and `_PulseDot`; add `liveRegion: true` announcements and persistent `labelText` on Search, Assistant, and Contact; add `LocaleStringAttribute` / `lang` tags for bilingual shell & splash; add focus ring, button role, and localized title to map shield; add single-pointer zoom buttons to `showImageViewer` and fix `_LiveBadge` sizing.
- **Files Touched:** `lib/ui/widgets/golden.dart`, `lib/ui/widgets/hero_ambient_web.dart`, `lib/ui/widgets/today_widgets.dart`, `lib/ui/widgets/map_embed.dart`, `lib/ui/widgets/map_embed_web.dart`, `lib/ui/widgets/item_image.dart`, `lib/ui/pages/search_page.dart`, `lib/ui/pages/assistant_page.dart`, `lib/ui/pages/contact_page.dart`, `lib/core/l10n.dart`, `web/boot_splash.js`, plus tests
- **Estimated Non-Test Lines:** ~395L
- **Lane:** A
- **Dependencies:** `P17-1`
- **Test Plan:** Widget tests for reduced-motion pause state, live-region announcements on search/contact/assistant, map shield focus/semantics, and single-pointer zoom buttons.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+1.8 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P17-3` — 48dp Touch Targets, 200% Text Scaling & Dialog/Sheet/SnackBar Theme Parity
- **Insight IDs:** `6b27bf0b` *(P1)*, `0ae502ac`, `e6337ff6`, `1c52bcbc`, `1415a27e`, `02e49742`
- **Topic / Goal:** Fix public Arabic text overflow at 320px & 200% text scale; enforce `48x48 dp` minimum touch targets across `AppShell` home link, icon/text buttons, and remove `VisualDensity.compact` overrides; eliminate sub-12dp font sizes (`>= 12dp`); add unified `snackBarTheme`, `dialogTheme`, `bottomSheetTheme`, `datePickerTheme`, `timePickerTheme`, `disabledBorder`, and `errorMaxLines: 2` in `lib/core/theme.dart`.
- **Files Touched:** `lib/core/theme.dart`, `lib/domain/occasion_theme.dart`, `lib/ui/widgets/app_shell.dart`, `lib/ui/widgets/common.dart`, `lib/ui/pages/home_page.dart`, `lib/ui/pages/contact_page.dart`, `lib/ui/pages/notifications_page.dart`, `lib/ui/pages/notification_health_page.dart`, `lib/ui/admin/admin_page.dart`, `lib/ui/admin/collection_list.dart`, plus tests
- **Estimated Non-Test Lines:** ~395L
- **Lane:** A
- **Dependencies:** `P17-1`
- **Test Plan:** Widget tests at `320px` width + `textScaleFactor: 2.0` in Arabic RTL & English LTR verifying 0 `RenderFlex` overflows and `>= 48dp` hit boxes.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+1.0 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P17-4` — Arabic Copy, BiDi Isolation, Web Splash Locale & RTL Mirroring
- **Insight IDs:** `552073e2` *(P1)*, `5bd373e7`, `a37396f5`, `e4819b67`, `b4b7e7b4`, `32542bf9`, `74e50117`, `97298abb`
- **Topic / Goal:** Enforce `TextDirection.ltr` on all ~70 LTR fields in `DocEditor` & admin editors; fix directional `EdgeInsetsDirectional` and `matchTextDirection` mirroring; wrap URLs, verse refs, phones, and timestamps in Unicode BiDi isolates; update `#splash` `dir="ltr"` & English text in `web/boot_splash.js` on `?lang=en`; unify colloquial Arabic error copy to MSA; fix English verse share guillemets (`"..."` instead of `«...»`); fix Coptic season labels (`opt_fast` vs `opt_jonah_fast`) & Arabic pluralization.
- **Files Touched:** `lib/core/l10n.dart`, `lib/domain/share.dart`, `lib/domain/time_format.dart`, `lib/domain/site_search.dart`, `lib/ui/pages/custom_page.dart`, `lib/ui/pages/home_page.dart`, `lib/ui/pages/contact_page.dart`, `lib/ui/admin/doc_editor.dart`, `lib/ui/admin/media_picker_dialog.dart`, `lib/ui/admin/collection_list.dart`, `lib/ui/admin/admin_page.dart`, `web/boot_splash.js`, `web/index.html`, plus tests
- **Estimated Non-Test Lines:** ~385L
- **Lane:** A
- **Dependencies:** None
- **Test Plan:** Unit tests for `formatVerseShareText(english: true)`, BiDi isolate helper, Arabic pluralization, and `DocEditor` LTR field direction; JS test for `boot_splash.js` `?lang=en`.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.3 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P17-5` — Visual Polish: Mobile Cramming, Portrait Crop, Active Cues & Broken Image Recovery
- **Insight IDs:** `02949d24`, `c14ea1e6`, `8c3f53db`, `b1090da4`, `eddf2a3e`, `84fb1813`
- **Topic / Goal:** Stack cramped mobile rows (`_PatronsTeaserContent`, `_AnnouncementBanner`, `Footer`, `happeningNowBox`); add top-center portrait alignment and theme-aware `_sepia` handling in `StyledImage`/`ItemImage`; add clear press/active-state cues (`SegmentedButton` selected icon, `DetailTapArea` ink); align utility pages with shared `SectionTitle`/`EmptyState`/`ErrorState` hierarchy; unify status pill & error-border tokens; disable lightbox on broken images and show inline retry.
- **Files Touched:** `lib/core/theme.dart`, `lib/ui/widgets/styled_image.dart`, `lib/ui/widgets/item_image.dart`, `lib/ui/widgets/cards.dart`, `lib/ui/widgets/common.dart`, `lib/ui/pages/home_page.dart`, `lib/ui/pages/item_detail_page.dart`, `lib/ui/pages/mass_schedule_page.dart`, `lib/ui/pages/notifications_page.dart`, `lib/ui/pages/search_page.dart`, `lib/ui/pages/assistant_page.dart`, `lib/ui/pages/readings_page.dart`, plus tests
- **Estimated Non-Test Lines:** ~395L
- **Lane:** A
- **Dependencies:** `P17-3`
- **Test Plan:** Widget tests for mobile 320px stacking, broken image error state (no dead-end black lightbox), and `SegmentedButton` active state across RTL/LTR.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+1.1 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.
