# 11 — Open tasks

Tick items off (or delete them) in the PR that completes them, and add new ones as you discover them.
Status as of 6 Nov 2026 (ADR-056 Phase 2 plan; ADR-055 / PR #49; ADR-054 / PR #48; ADR-053 / PR #47; PR #44 / ADR-051; PR #45 / ADR-050; PR #42 / ADR-049; PR #40 / ADR-047; PR #39 / ADR-046; PR #38 / ADR-045; PR #35 / ADR-044; PR #37 / ADR-043; PR #33 / ADR-042; PR #32 / ADR-041; PR #31 / ADR-039–040; PR #30 / ADR-038; PR #25 re-checked against `d60261d`; earlier: PR #7–#24).

## Top open items (owner's list, 4 Nov 2026 — details in the sections below)

- **Cloudflare Pages Phase 2 (ADR-234, ADR-235, ADR-236):** Secrets are configured and `deploy.yml` publishes `maximos-domadios-church` live to <https://maximos-domadios-church.pages.dev/> (confirmed HTTP `200` on `6ee3d24` while Firebase Hosting returns HTTP `509`). ADR-235 added `today.json` JSON validation, GitHub Releases fallback for `/app/android/version.json`, `app/404.html` + `data/404.html` markers, bounded Worker request-body streaming, `trash_purge` isolation, and Cairo midnight `h23` normalization. ADR-236 makes `/media/...` URLs domain-independent (`resolveMediaUrl`, `normalizeMediaUrlForStorage`, `firestore.rules`, and `tool/normalize_media_urls.mjs`). **Remaining owner actions:** (a) after merging PR `#452` and deploying `firestore.rules`, run `node tool/normalize_media_urls.mjs --dry-run` and then `--apply` (Lane B owner action) to convert legacy `.web.app` / `.firebaseapp.com` `/media/` URLs in live Firestore; (b) confirm whether `wrangler.toml` should re-enable `[observability]` logs/traces (currently absent in both `wrangler.toml` and live Worker settings, though `documentation/operations.md` mentions keeping it — review post-Dec-1-2026 Observability billing/sampling first); (c) decide whether to create a Web Analytics site/token for `maximos-domadios-church.pages.dev` (`web/cf_analytics.js` intentionally stays `.web.app`-only per ADR-130); (d) decide if/when canonical URLs and `android.yml` `publish-hosting` should shift from Firebase Hosting to Pages; (e) redeploy the Worker (`npx wrangler deploy`) from `main` after merge.

- **Live QA Item 8 — External image URLs cleanup (owner `/admin` action, no code change):** Live Firestore documents for `milestones/pope-visit`, `saints/maximus-domadius`, and `saints/moses-black` still reference external `st-takla.org` / `media.elwatannews.com` URLs that fail (`ERR_FAILED`) in browsers. Replace those image URLs in `/admin` (never run `seed_firestore.js --force`) with the existing local Hosting copies (`web/media/milestones/pope-visit-9703.webp`, `web/media/milestones/pope-visit-9712.webp`, `web/media/milestones/pope-visit-9744.webp`, `web/media/milestones/pope-visit-9780.webp`, `web/media/milestones/pope-visit-gallery5.webp`, `web/art/saints-maximus-domadius.webp`, `web/art/saint-moses-black.webp`) or upload inline images via `/admin`.

- **#143 owner gate (ADR-094 → ADR-102, Phase 7 `PR 7.1` → `PR 7.2` verified):** owner backfill finished on 29 Nov 2026 (94 docs backfilled, second `--dry-run`: `0 docs need backfill`), query switch (`#209`) and `1.0.7+8` prep (`4d2b350`) landed, `PR 7.1` (`#215` @ `a0b9515`) added `minSupportedBuild = 8` tests + `tool/patch_manifest_min_build.mjs` + **Owner Checklist A** verified live (`/app/android/version.json` serves `minSupportedBuild: 8`; `settings/features` sets `installApkBuild = 8`, `installApkVersion = "1.0.7"`, and Release APK URLs), and `PR 7.2` (`#216` @ `b5505d3`, `ADR-102`) tightened `firestore.rules` with **Owner Checklist B** verified live on 2 Dec 2026 (unauthenticated REST `GET` and unfiltered `runQuery` return HTTP `403`; filtered `runQuery` returns HTTP `200`). Pending only `#143` issue closeout once remaining Part A verification finishes.
- **#146 Recently Deleted 30-day trash & Worker purge (ADR-095):** implemented on branch `feat/146-recently-deleted-trash`. After merge to `main`, redeploy the Cloudflare Worker (`npx wrangler deploy`) so daily Cron 4 (`0 16 * * *`) runs `purgeExpiredTrash`. Note Firestore composite/single-field behavior for structured query `deletedAt <= cutoff` (`LESS_THAN_OR_EQUAL`) on the 13 collections and `watchDeleted` (`deletedAt > Timestamp(0)`, `orderBy('deletedAt', descending: true)`) on `contact_messages` (single-field auto-indexes cover single-field range queries).

0. ~~**Follow-up: `firestore.rules` cleanup (`clinics` collection)**~~ — `/clinics/{id}`, `validClinic`, `ownClinic`, and `rules.test.mjs` collection tests removed in PR 5A (`chore/p5a-pure-deletions`, ADR-082); legacy `settings/features` allow-list keys (`sections.clinics`, `pageHeaders.clinics`, `seasonPreset.previous.clinics`, `imageStyles.clinics`) intentionally kept (`D1`) until live `settings/features` is checked.

1. ~~Footer note «تعرض البيانات المحفوظة مع التطبيق» shows on the live site while Firestore works~~ — fixed in PR #30 (ADR-038) → *Live data follow-ups*.
2. Owner: add `SENTRY_AUTH_TOKEN` GitHub Secret to activate CI web source map + Android symbol uploads (CI wiring + Hosting `.map` stripping shipped in ADR-150) → *Error tracking — Sentry*.
3. Sentry project privacy: *Prevent Storing of IP Addresses* + server-side data scrubbers → *Error tracking — Sentry*.
4. Redeploy the assistant Worker so the 150k instruction cap is live (`npx wrangler deploy` on `main`). No APK rebuild for that cap → *Infrastructure & security*.
5. ~~Custom sections / pages are not in the sitemap~~ (PR #30: generated from Firestore at deploy, ADR-038); still not named in the assistant's allowed topics → *Custom sections*.
6. ~~320 px overflow reported on a real phone~~ — fixed in Phase 2 PR E (ADR-061): AppShell < 360 px space recovery (54 dp seal tab, drawer language toggle on subpages, >= 130 dp title width, >= 6 dp seal clearance), modal sheets keyboard insets padding, and real OpenType font loading in accessibility tests → *Infrastructure & security* (320 px item).
7. CI rebuild of the eBible verse asset (source-fidelity check) → *Verse of the day*.
8. Server-side assistant limit (the 3/day limit is client-side only) → *Assistant follow-ups*.
9. **Live check 4 Nov 2026 — owner items (not code):** (a) `settings/church.nameAr` reads «…الأنبا موسى **الابيض**»
   (saved via /admin 4 Nov 12:33): correct it to «الأسود» in /admin → church settings; (b) ~~decide whether
   `/main.dart.js.map` (public, ~4.3 MB, exposes the Dart sources, built with `--source-maps` for PageSpeed) should
   stay public or be deleted from `build/web` before deploy~~ — excluded from Hosting via `**/*.map` in `firebase.json`
   `hosting[0].ignore` and stripped by `deploy.yml` after Sentry sourcemap upload (ADR-150);
   (c) `/contact` logs Google Maps `InvalidKeyMapError` — check the Maps embed key / its allowed referrers
   (`maximos-domadios-church.web.app`); (d) `/ask` returned «تعذّر الحصول على إجابة الآن» in automated browsers
   (App Check reCAPTCHA Enterprise 403 "App attestation failed", then a 1-day `appCheck/initial-throttle`): test once
   on a real phone; if it fails there, check the "church-portal-web" key's allowed domains. Fixed in code in PR #30:
   footer «العيادات» link during load, the half-empty screen after the splash, slow "not available" on missing
   custom / detail pages, English image alts and Arabic digits in English times.

10. **Holy Week & revivals roadmap (`docs/holy-week-and-revivals-roadmap.md`)** — PR #31 shipped the Coptic calendar /
    liturgical day / date strip, the top event of the day and the live banner (ADR-039/040); PR #32 the programme
    details (speaker / topic / choir / venue / audience / Drive PDF link, ADR-041 — owner: review the venue / audience
    lists in /admin → «إعدادات المواسم» and fill the programme group on Holy Week / revival services); PR #33 the
    season presets, season verse sets, assistant season limit / topics and hero v2 (ADR-042 — owner: add the Holy
    Week verses in «إعدادات المواسم» → «آيات المواسم», check «المساعد الذكي» → season limit (default 6), and a few
    days before Holy Week open «تجهيز الموسم», pick the season and apply; after it, press «استرجاع الإعدادات السابقة»).
    Owner: after merge, run *Actions → Daily commemoration* once (or wait for
    16:10 UTC) and optionally cap kept Hosting versions (Firebase console → Hosting → release storage) since the
    workflow publishes twice a day.

11. **Seasons v2 fixes A (PR #45, ADR-050) — owner decisions on live data (nothing was written):** (a) placeholder
    text «في انتظار تأكيد الكنيسة» / «(لم يُؤكَّد …)» is now hidden on display; clear it in /admin if live still stores
    it: `facilities/nursery`, `employment`, `library` (`descAr/En`), `priests/bigol`, `saleeb`, `barnaba` (`bioAr/En`,
    if those docs exist live); `activities/davids-tones`, `hymns-school` (`descAr/En`): drop «شريك» / "partner" if
    live says it, the affiliation caveat stays; (b) seed samples `hw-palm`,
    `hw-thursday`, `hw-friday`, `hw-saturday`, `pascha-eve`, `pascha-day` and the templates `hw-day-*`, `hw-eve-*`,
    `rev-max-*`, `rev-moses-*` still show in a season with no real service — enter the real programme or hide them;
    (c) after deploy, set `milestones/pope-visit.gallery[3].url` to
    `https://maximos-domadios-church.web.app/media/milestones/pope-visit-gallery5.webp` (prepared in
    `work/fixall/live-gallery3.json`, 1 write); (d) tick «يحل محل قداسات اليوم المعتادة» on feast liturgies of additive
    seasons that should cancel the day's regular masses.
12. **Seasons v2 follow-ups (ADR-051, PR #44)** — done in code: season keys `apostles` / `nayrouz` (+ Cross) / `kiahk` /
    `great_lent`, admin exceptional-quota list, prompt «Church calendar», Arabic digits in the limit message, /ask
    greeting / chips skip hidden sections, tonight's live end, `replaceDates`, fast presets without weddings, Holy Week
    day names, EN live label. **Owner:** re-key the 2027 season docs that used `fast` / `pascha` as stand-ins (Great
    Lent, Apostles, Kiahk, Nayrouz) in /admin → المواسم **together with their services' «الموسم» (`seasonKey`) in
    القداسات والصلوات** (matching is by exact key: a season re-keyed alone loses its services; the season's «نوع الموسم» field now says so); review «المساعد الذكي» → «المواسم الاستثنائية»; set
    «أيام يحل فيها الموسم محل الجدول العادي» on revival / fast seasons that have a feast night; fill «نص الشريط
    (إنجليزي)» when streaming. Open: a separate `cross` key only if the church wants the Cross apart from Nayrouz;
    the admin's free-text welcome is not filtered by sections.

13. **Seasons v2 round 2 fixes (ADR-053)** — done in code: full-override seasons replace the regular schedule on every
    day of an exact window (r2 P1 N1), cross-season sample hidden from the season lists / prompt weekly list (r2 P3),
    later parallel service named with its time on the card (r2 P2 O-a), switch subtitle mentions fasts (r2 P7 O3).
    **Owner:** a Holy Week / Pascha / Nativity season doc must have exact `startsAt` / `endsAt` (it now cancels every
    regular service inside, also on days with no entered programme) — keep the 50 Days additive. **Next:** re-run the
    7 season phases on the new main; still open from r2: «ليلة عيد القيامة» name (owner choice, P2 O-b); the
    /mass-schedule list cards' parallel summary still uses the overlap wording.

14. **Seasons v2 round 3 fixes (ADR-054)** — done in code: listed sample states its exception day («لا يُقام ٢٣ يونيو»,
    prompt "(not on …: replaced by …)", r3 P3 item 9); past seasons leave /mass-schedule and the prompt (r3 O-2);
    «بعد يومين» / «بعد ١١ يومًا» (O-1); preset dialog warns when a season replaces the weekly schedule for more than 3
    days (O-3; **owner:** keep the 50 Days additive — untick replaceRegular); the next card no longer repeats the
    now-box service (r3 P7 12:30); balanced season chip (P5 O-d). **Next:** re-run the 7 season phases on the new
    main until 0 FAIL / PARTIAL.

15. **Seasonal list empty state (ADR-055)** — done in code: /mass-schedule seasonal view with no current season shows
    «لا توجد مواسم حالية» + «الموسم القادم: … — يبدأ …» (round-4 empty screen). **Owner:** visual approval of the PR
    preview before merge.

## Phase 2 — notifications & mobile apps (ADR-056, plan in `docs/plans/phase2/`)

Progress is tracked in [`docs/plans/phase2/STATUS.md`](../plans/phase2/STATUS.md); the chain is merged only after
the owner approves the whole chain.

- [x] PR A — install banner + notification preferences (ADR-057)
- [x] PR B — Android APK + local notifications (ADR-058)
- [x] PR C — admin notification manager + FCM sender + deep links (ADR-059)
- [x] PR D — web push + PWA + iPhone (ADR-060)
- [x] PR E — responsive + size audit (ADR-061; includes the 320 px app-bar item below)
- [ ] Owner: keystore + secrets, FCM API + `push-sender` service account, VAPID key, Android developer verification
      before 2027 (`docs/plans/phase2/LAUNCH-AND-OPERATIONS.md`)
- [x] Owner decisions 6 Nov 2026 19:57 (README §8): **#6** APKs on GitHub Releases of a separate public repo
      `Kerollosmm/church-portal-apk`, manifest on Hosting; **#17** Katameros = Arabic Van Dyck full text + English
      references only (no NKJV), daily file ≤ ~20–25 KB.
- [ ] At PR B time: create the public repo `Kerollosmm/church-portal-apk` (owner, or the agent with the owner's
      approval), fine-grained `RELEASES_REPO_TOKEN` (that repo only, Contents: Read and write) as a main-repo Actions
      secret, variables `APK_HOST=releases-repo` + `APK_BASE_URL`; retention = newest 5 releases (PR B §12 / §15)
- [ ] Owner decisions on the plan (README §8): launch types / default times (#9), web «ذكّرني» design
      (#12), web pushes = event pushes + seasons + reminders (#13), seasons via FCM on the APK (#14), repo visibility
      (#15), exact alarms for APK reminders (#16). (Resolved: reminders in quiet hours (#18) — visitor opt-in switch `remindersRespectQuietHours` defaulting to `false` in `/notifications` Quiet Hours card, ADR-101; the urgent instant-dispatch token was removed from the plan on 6 Nov 19:31.)
- [ ] After PR C: Sentry cron monitor `push-sender` + `keepalive.yml` first run (LAUNCH §14)

## Phase 3 — Admin panel simplification (plan in `docs/plans/phase3/`)

Progress tracked in [`docs/plans/phase3/STATUS.md`](../plans/phase3/STATUS.md). Code complete across Stages 1–3 (`PR 3A`–`3J` stacked, awaiting bot/CI sign-off, owner merge approval, trial sessions `G1`–`G3` / item 33, and office item 35).

- [x] PR 3A — Safe actions (`feat/p3a-safe-actions`, items 6, 7, 8, 11; ADR-070): `confirmNamedAction`, `UnsavedGuard` + `beforeunload`, `PendingDelete` (10s undo), `UnsavedBar`
- [x] PR 3B — Written state (`feat/p3b-written-state`, items 9, 10): `AdminStateSwitch` («ظاهر / مخفي», «مفعّل / مقفول») and preview before `replacesDay`
- [x] PR 3C — Admin status & session (`feat/p3c-admin-status-session`, items 12, 13): `active`/`expiresAt` on admins + rules, auto sign-out after 30 minutes
- [x] PR 3D — Custom pages flow (`feat/p3d-custom-pages`, items 14, 15, 16, 17, 18a): auto slug, donations template, unified sections screen, clearer hints, page placement & featured toggle
- [x] PR 3E — Menu grouping, screen help, owner advanced & new home (`feat/p3e-menu-home`, items 18/18R, 19, 21, 23): 7 editor groups + owner-only 8th group + owner-only rules (`settings/contact`, `settings/assistant`, `venues`/`audiences`/`seasonVerses`), `SeasonsHubScreen`, `AdminScreenHeader`, `AdvancedOwnerScreen`, `OverviewScreen` attention + T1–T6 quick tasks
- [x] PR 3F — Forms & priests merge (`feat/p3f-forms`, items 20, 22, 24, 26): merged priests screen with filter & isolated `reorderBase`, row-tap edit / separated delete / `openItem`, top-of-form cover & phone + `advanced` group, `looseDate` picker
- [x] PR 3G — Form error summary & English switch (`feat/p3g-english-switch`, items 27a, 27b): top `editor-error-summary` banner jumping to invalid fields, owner-only `englishEnabled` switch hiding `lang: 'en'` inputs while keeping stored values & hiding public toggle
- [x] PR 3H — Inbox WhatsApp & one-tap Done (`feat/p3h-inbox`, item 25): default «محتاجة رد» filter, mobile-only WhatsApp chip, one-tap «تمّت»
- [x] PR 3I — Assistant custom section/page topics (`feat/p3i-sitemap-assistant`, item 29; item 28 deferred): appends visible custom sections and pages to `Allowed topics:`
- [x] PR 3J — Remaining UI polish (`feat/p3j-remaining`, items 30, 31; ADR-071; item 32 left out, item 34 deferred): collapsible church-info groups + coord/priority hints, `msgMore` overflow menu for «إعادة كجديدة», `ContactCategoriesScreen` `UnsavedBar` + named delete confirm + dirty-gated FAB
- [x] PR #83 QA fixes — Preview QA hardening (`feat/p3j-remaining`, ADR-072): rules normalization for nullable `categoryId` & `contact_messages` soft-delete undo; persistent save-failure banner; web popstate dirty guard for browser back; inbox 10s soft-delete undo & lazy purge; notice priority un-collapsed; ChurchInfo/Features save echo guard; Overview multi-section unconfirmed breakdown; owner self-row active badge; notifications chip contrast; MapInteractionGuard scroll shield; ContactForm slot reset & autofill finish; and public route redirects (/activities, /priests, /notices, /donations).
- [x] PR #83 Custom Pages pass & Polish improvements — Custom pages UX, bugfixes & admin polish (`feat/p3j-remaining`, ADR-073): featured pages in home discovery zone with «صفحات مميزة» section title (centered in `ConstrainedBox(maxWidth: 560)` when single; `ResponsiveGrid` when multiple), `featuredPages` sorting (`order` asc, `updatedAt` desc, slug dedup), `SizeChangedLayoutNotification` async hydration reveal, and `_RevealState.viewportLead` tuned to `20` (preventing blank viewport gaps); `CardCover` on `CustomPageCard` (media-aware); 700px max-width centered reading layout with 26px headings; collapsible single-open block cards in `DocEditor` with snippets via `blockSnippetSummary` (`'· '` prefix, 40-char truncation, URL-only image suppression, «(فاضي)» empty label), error auto-expansion, and donation template auto-open; `categoryId` preservation across non-section placement saves; unified category emptiness via `isCategoryNonEmpty` (`publicNonEmptyCategories` / `CollectionListScreen`) with admin badge «فاضي، مش ظاهر للزوار», linked section page rows with «صفحة» tag, and «مفيش عناصر في القسم ده لسه» shown only when both entries and pages are empty; and admin login email field localization (`«البريد الإلكتروني»`). 1,526 passing tests, web bundle size `1,375,961 B` gzip (`+23,039 B` headroom under 1,399,000 ceiling).
- [x] PR #83 Follow-up fixes & test coverage — Admin error code formatting, SnackBar auto-dismiss & E2E verification (`feat/p3j-remaining`): pure `formatAdminError(Object)` in `admin_validators.dart` surfacing `FirebaseException.code` (e.g. `[permission-denied]`) across `DocEditor.save()`, `CollectionListScreen`, `MessagesScreen`, `AdminsScreen`, and `SeasonPresetScreen`; verified category creation from scratch (`order: null`, `nameEn: ''`, `introAr: ''`, `introEn: ''`, `icon: 'star'`, `showInNav: true`, `visible: true`) in Firestore rules emulator (`rules.test.mjs`, 183 suites) and widget tests under `englishEnabled: false` & `true`; Checklist 13 & 14 E2E verification (empty section hidden from menu + `/section/<slug>` `EmptyState` + admin «فاضي، مش ظاهر للزوار» chip, toggling properly when a `placement == 'section'` page is linked/unlinked); `persist: false` on `PendingDelete` undo SnackBar with dedicated 10-second `_undoSnackBarTimer` / `_undoSnackBarController` so both SnackBar and «تراجع» dismiss completely after 10s; heading block Arabic validation (`validateHeadingBlock`, `validateDocument`, `'blockHeadingRequired'`, auto-expand in `DocEditor`); and verified responsive `CardCover`/`FittedCover` rendering at 320px Home and `/section/<slug>` with zero overflow without legacy image fallback and with untouched fonts. 1,534 unit & widget tests passing (`flutter test --no-pub`), 0 analyze issues, 183 emulator suites, release web bundle `1,375,798 B` gzip (`+23,202 B` headroom under `1,399,000 B`).
- [x] **Admin UX polish (`fix/admin-ux-polish`, ADR-081):** inline row visibility spinner + `'${collection}:${id}'` lock + double-tap-through guard + rollback + `DocEditor.popMessenger`; `PendingDelete.extendAll()` preventing multi-delete timer drift + inner `ScaffoldMessenger` fixing 320 px / 200% SnackBar-vs-FAB overlap; pure `validateScheduledNotificationFields` routing draft validation errors beneath inputs, `ExpansibleController` auto-expand + scroll-to-first-error (`SingleChildScrollView` + `Column`), and `englishEnabled` parity in `NotificationsAdminSection` (preserving legacy stored `titleEn`/`bodyEn` with auto-reveal on validation error).
- [ ] **Post-servant-session admin naming & channel labels:** revisit notification channel labels («تنويه أعلى الصفحة» / «إشعار للموبايلات» / «بانر الصفحة الرئيسية» vs current labels) and any visual pill-merge for «ظاهر / مخفي» only after observing real servant usability sessions (`G1`–`G3`).
- [ ] **`/notifications` `DeferredLoadException` auto-reload & Sentry verification:** check production Sentry logs first for real chunk-load errors on `/notifications`; only if confirmed, implement once-per-session auto-reload + pre-reload Sentry capture in a dedicated follow-up PR.

## Infrastructure & security (owner: developer)

- [ ] **Re-save the service-account secret** `FIREBASE_SERVICE_ACCOUNT_ASAFRA_CHURCH_PORTAL` with only the JSON key
      (no trailing characters/second copy). The credentials action tolerates it but prints
      `::warning::Ignored N extra character(s)…`. Delete any local copy of the key afterwards.
- [x] **reCAPTCHA Enterprise site key** "church-portal-web" created, web app registered under App Check (reCAPTCHA
      Enterprise provider), repo variable `RECAPTCHA_SITE_KEY` set, AI Logic App Check **Enforced** (Nov 2026);
      the app uses `ReCaptchaEnterpriseProvider` since PR #19.
- [ ] Optional: set a Gemini **request quota** for Firebase AI Logic (console). On Spark the Developer API free tier
      is rate-limited and never billed. Do not enforce App Check on Firestore while Android release has no Play
      Integrity registration.
- [ ] **Android assistant Worker (owner, no paid plan):** the sideloaded APK does not use Play Integrity.
      (1) Create a free Gemini API key at <https://aistudio.google.com/apikey> (Gemini Developer API, not a
      Firebase key). (2) From the repo root, `npx wrangler secret put GEMINI_API_KEY` and paste that key.
      (3) `npx wrangler deploy` (Worker `church-portal-push-sender`, existing `PUSH_KV`). (4) GitHub → Settings →
      Variables → `ASSISTANT_WORKER_URL` = the printed URL plus `/assistant`
      (shape `https://church-portal-push-sender.<account>.workers.dev/assistant`). The next APK build passes it
      as `--dart-define=ASSISTANT_WORKER_URL`. Do not commit the key. Do not enforce App Check on Firestore.
      Do not turn on Workers Paid. The on-device limit (default 3 questions per Cairo day) stays in the app.
      After the instruction-cap fix, redeploy from an updated `main`: `npx wrangler deploy`. The installed
      1.0.4 APK already sends the full instruction; it does not need a rebuild for this cap.
- [ ] **`production` environment required reviewers** (recommended hygiene; no Phase 2 dependency since 6 Nov 19:31) (Settings → Environments) so live deploys, rules deploys
      (`deploy-rules` uses the environment since PR 1) and the Seed workflow (`force` can overwrite production data)
      need approval.
- [ ] **iOS**: register the iOS app (bundle `com.asafrachurch.churchPortal`), `flutterfire configure`, replace the
      placeholders in `lib/firebase_options.dart`; App Attest for App Check. (`Info.plist` already has
      `NSPhotoLibraryUsageDescription` for the admin image picker.)
- [ ] **Android release signing / Play**: the release keystore is already in GitHub secrets and signed apk-v1.0.1 and
      apk-v1.0.2 (certificate SHA-256 `8e51051168246d44a66d11462d326824302a9015761613d993ee7dd2d0b97554`, ADR-068).
      Keep that same keystore. Register its SHA-256 for Play Integrity; consider replacing the browser API key with
      the Android `current_key`; app label is «كنيسة مكسيموس ودوماديوس» with seal launcher icons (PR #6);
      Play Store listing ($25 account). apk-v1.0.0 was debug-signed and cannot update in place.
- [ ] Decide **Spark vs Blaze**: business case recommends Blaze + $5/month budget alert (Spark's 360 MB/day Hosting
      and 50K reads/day can be exhausted on busy summer days).
- [ ] Bootstrap at least **two owners** in `admins` (avoid single-person dependency); Firebase project ownership by a
      church Google account with 2-step verification.
- [ ] Firestore backups/exports schedule (needs Blaze) before any `--force` seeding.
- [ ] **Optional: move uploaded images to Cloud Storage** once on Blaze — add a Cloud Storage implementation of `MediaRepository` and deploy
      `storage.rules` (steps in ADR-017 / ADR-082). Until then images are inline in
      Firestore `media/` (fine at parish scale; watch the 50K reads/day).
- [ ] **Orphaned `media` docs:** deletes are best effort; add a small owner-only "clean up unused images" action or a
      script (list `media` ids not referenced by any `image.mediaId`) if they accumulate.

- [ ] **Browser-target test for `applyDocumentHead`** (`lib/core/document_lang_web.dart`): the Dart VM tests only
      check the `DocumentHeadSpec` passed to `debugOnRouteMeta`, not the `<link rel="canonical">` /
      `<meta name="robots">` written to `document.head`. Needs a `@TestOn('browser')` test and a
      `flutter test --platform chrome` CI job (CodeRabbit nitpick on PR #10, deferred).

- [ ] **Custom domain (optional)**: if the church buys a domain, add it to Hosting site `maximos-domadios-church`
      (console → Hosting → Add custom domain), add it to Auth authorized domains, and update OG/robots/
      sitemap URLs and the redirect destination in `firebase.json` (ADR-018).
- [x] **320 px overflow (reopened 4 Nov 2026, owner — fixed in PR E / ADR-061):** `test/accessibility_test.dart`
      now loads the real bundled OpenType fonts (`IBMPlexSansArabic`, `Lalezar`, `ArefRuqaa`) via `FontLoader` and
      verifies `< 360 px` `AppShell` geometry (54 dp seal tab, drawer language toggle on subpages, >= 130 dp title width,
      >= 6 dp seal clearance) alongside 320 px × 200 % route sweeps with 0 overflows. Full OpenType font retention
      preserves Arabic ligatures and tashkeel diacritics without subsetting.
- [x] English name settled (owner, 13 November 2026): `settings/church.nameEn` stays "Church of Saints Maximus & Domadius and the Strong Anba Moussa the Black" — the
      canonical English name; no change by the office or the seed.

## Customization plan (PRs #11–#13, ADR-020)

- [ ] **Run `node tool/seed_firestore.js --fill-missing`** (Seed workflow without `force`, needs approval) after PR #11
      deploys, so production `settings/features` gets `pageHeaders: {}` and the default `footer` map. Optional: missing
      = defaults, and the first save in /admin → Sections writes them too.
- [x] **PR #12 — admin studio** (grouped `DocEditor`, gallery editor, split saves, Page headers + Footer cards).
- [x] Media orphans: when a later write of a split save fails, images orphaned by the earlier writes (e.g. a replaced
      cover) are kept until the save completes — a retry deletes them (`_saveBaseline`, PR #12 review fix). Leftover orphans
      from abandoned failed saves, expired trash, or legacy docs are now handled by the Owner Orphan Sweep in
      `AdvancedOwnerScreen` (#165, ADR-100).
- [x] **PR #13 — public pages:** detail routes, `ItemDetailPage`, card integration, custom page headers/intros,
      footer upgrade (closes FR-G-04), memory-bank sync.
- [ ] Optional: a site-wide **"last updated"** line in the footer (FR-G-04 wording) — see *Footer* under product
      gaps below.
- [x] **PR #14 — detail pages on by default:** opt-out `detailsEnabled`, labelled key facts, add-to-calendar,
      directions, share, related items, admin hint (ADR-021).
- [x] Detail URLs in the sitemap — PR #30 (ADR-038): `deploy.yml` generates `sitemap.xml` from Firestore (read-only)
      with the app's own indexing rules; the static `web/sitemap.xml` is only the fallback.
- [ ] Optional: native share sheet (Web Share API) on mobile instead of copy-link (needs a web-only plugin/JS interop).

## "Golden hour" identity (PR #15, merged 3 Nov 2026; ADR-022 revised / ADR-023)

- [x] Team approval of the "Golden hour" identity (approved 3 Nov 2026; burgundy preset is `#6E1C1C`).
- [x] Hero video loop on by default (`heroMotion`), phones included (portrait crop, ~110 KB); save-data and reduced
      motion still turn it off.
- [ ] Confirm the image style defaults (priests & clinics avatar; saints portrait card; the rest card).
- [ ] The Gemini art is decorative AI-painted imagery; confirm the church is happy to publish it (it never replaces
      real photos).
- [ ] Masonry vs equal-height rows in the grid (now: each card keeps its own height, rows top-aligned).

## Verse of the day (PR #16, ADR-024)

- [x] 366 Van Dyck verses bundled (eBible.org, public domain, SHA-pinned), Cairo-day rotation, admin on/off + fixed verse.
- [ ] Optional: let the church office review / reorder the 366 references (`tool/daily_verse_refs.txt`, then
      `python3 tool/gen_daily_verses.py`), e.g. to follow the Coptic calendar or feasts.
- [ ] **CI eBible rebuild** (source-fidelity step: download the SHA-pinned eBible zip, run `tool/gen_daily_verses.py`,
      fail on a diff of `assets/verses/daily_verses.json`). Skipped in PR #16 to keep CI free of a network dependency; a test checks the asset's `sourceSha256`.
- [ ] Optional: an English verse alongside (a public-domain English translation such as KJV/WEB would need its own
      verified source); today the English UI shows the Arabic verse with an English reference.
- [ ] **Post-idle `HeroVerse` CTA shift on long narrow-screen verses (`lib/ui/pages/home_page.dart` `HeroVerse._loadingSlot`, `lib/state/providers.dart` `dailyVersesIdleGateProvider`):** Since `ADR-126` defers `daily_verses.json` behind `ContentReady.whenIdle`, `HeroVerse` shows the `88 px` `_loadingSlot` (`ADR-088`) for ~3 s after `app-content-ready`; long verses (e.g. Philippians 4:8 at `320 px`) exceed `88 px` and push the hero CTAs down once resolved. Keeping CTAs strictly fixed post-load requires an owner layout decision (moving CTAs above `HeroVerse`, fixing/scrolling the verse box, or caching today's single verse).

## Occasion themes & hero videos (PR #17, ADR-025/026)

- [x] Theme presets, Cairo-date schedule, Coptic Easter, admin colour edits with contrast auto-correction, verse of the
      day in the hero. (The YouTube hero video library shipped here was removed in PR #25, ADR-036.)
- [ ] Church office: confirm the Holy Week / Resurrection looks and the default Resurrection length (7 days), and
      add the Nativity / fasts / Marian ranges each year (or ask for fixed-date presets such as 7 Jan / 19 Jan /
      the Marian feasts to be computed like Easter).
- [ ] Optional: `settings/church.verseAr/En` are no longer shown publicly — retire them from the admin form or reuse
      them (e.g. a parish motto).
- [ ] Optional: remove the legacy `heroVideos` key + `validHeroVideos` from `firestore.rules` once no live
      `settings/features` stores it (check the live doc first; never delete live data from the app) — ADR-036.
- [ ] Optional: a dark theme for the admin dashboard (it keeps Golden hour).
- [x] Theme follows the active church season; Holy Week / fasts palettes without violet or gold; legacy `purple` hidden
      (PR #37, ADR-043).
- [x] Seed templates mixed into an owner's season (ADR-043 B4 per day; sims B5): since PR #38 (ADR-045) a `sample`
      template is hidden in any season that has a real service, additive revivals included.
- [ ] Owner (ADR-045, recommended tidy-up): on live, hide (visible off) the seed templates `rev-max-1…7`,
      `rev-moses-1…7`, `hw-day-1…3` / `hw-eve-1…3` once the real programme is entered — they no longer mix in, but
      they would show in a season with no real service yet (no badge since ADR-046). Never delete live data from the app.
- [ ] Owner (ADR-045): for each revival night add speaker / topic / PDF on the service itself — the Home top event
      and the assistant now read them from there (a church event in «اليوم والبث المباشر» still takes precedence).
- [ ] Optional (ADR-043 cost): if the app-wide `seasons` listener matters, derive the active season from
      `settings/features.seasonPreset` only (no listener) when no season list is needed on the page.
- [x] ADR number: PR #35 (splash / top bar) renumbered to ADR-044 after PR #37 took ADR-043.
- [x] Seasons simulation Phase 1 (5 Nov 2026, `work/seasons-sim/phase1`): D1 «يُقام الآن» without the parallel
      services and C1 the grey-on-grey seasonal switch on Holy Week — fixed in PR #42 (ADR-049), with overnight and
      day-to-night handover tests. Still open from that report: S1 Holy Week day names in the top bar («ليلة الجمعة
      العظيمة», new feature), S2 dated seed samples `hw-palm` / `hw-saturday` outside the owner's days, S3 gold in the
      seal / photos on dark themes (design decision).
- [ ] Owner (ADR-049, optional): an additive season's own `mass` hides every regular mass that day (ADR-045
      feast rule); say if it should hide only the overlapping ones.
- [x] Live test 5 Nov 2026 (ADR-046, PR #39): top-event cold-load flicker, EN `<title>` / `lang`, reCAPTCHA on every page
      after /ask, «تعرّف على عن الكنيسة», public sample badges / banner, empty Coptic date in `today.json`, CORS pope-visit images.
- [ ] After PR #39 is merged and deployed: rewrite only `milestones/pope-visit` `image.url` + `gallery[0..2].url` on live to
      `/media/milestones/pope-visit-*.webp` (owner-authorised, admin SDK; before / after in `work/live-fixes/status.md`).
- [ ] Owner (data): `topEvent` and `commemoration` are off on live — switch them back on in «اليوم والبث المباشر» for the
      card to show at all; confirm or hide the 47 sample liturgies / 4 priests / 4 facilities (no public mark now, but
      the times are still unconfirmed and the assistant still marks them `[UNCONFIRMED]` when `mentionUnconfirmed` is on).
- [ ] Optional (rca #5): cap or slow the hero Ken Burns clock — NOT without the owner (approved motion, standing rule).
- [x] English verse of the day (live test 5 Nov 2026, rca #2): PR #40 / ADR-047 (WEB British Edition, admin English fields).
- [ ] Owner (optional, ADR-047): add English text to the fixed verse / season verses in /admin when used — without it the
      English site shows that verse in Arabic.

## Custom sections, pages & contact types (PR #18, ADR-027/028)

- [x] Admin-defined categories with items and their own pages + menu entries; custom pages (blocks incl. donation
      info) linked from notices; contact types with hall booking, anonymous complaints / suggestions, inbox boxes,
      booking status and notes.
- [ ] Church office: create the donations page for the new building (account / InstaPay / wallet details) and
      confirm the contact types and booking occasions.
- [ ] Optional: let built-in sections and custom categories share one menu order (built-ins come first today).
- [ ] Optional: detail pages for custom items (cards show the full description today).
- [x] **Custom sections / pages in the sitemap** — PR #30 (ADR-038): `/section/<slug>` and `/page/<slug>` of every
      public category / page (nav-hidden pages included) while their section switch is on, generated at deploy.
      Note: the sitemap refreshes on each deploy only — content an admin adds later is listed at the next deploy.
- [ ] **Assistant topics for custom content:** the content of custom sections / pages is grounded (PR #19), but the
      allowed-topics list is static (`AssistantSettings.defaultTopics`: one generic line "The custom sections and
      pages of this website"); a section's own name is not a topic, and the default topics / refusal text still
      mention clinics while the clinics section is off. Option: build the topic lines from the enabled sections +
      visible custom categories in `buildAssistantInstruction`, or let the admin edit them (Allowed topics field).
- [x] Never reuse a deleted contact-type id (PR #19: stable random ids).

## Content (owner: church office — see `09-content-status.md`)

- [ ] Real liturgy/vespers/praise timetable (47 placeholders), meetings (11), clinics (live documents deleted and
      section off since 4 Nov 2026 — add real clinics in the admin only if the church runs them),
      facilities (4), priest roster confirmations, altars, photos (hero; priests/saints/activities can now be added
      in /admin — optional, only with the church's permission), founding year.
- [ ] Re-date seasons/alerts every year (2027 Nativity, revivals, Holy Week/Pascha seeded; 2028 not yet).
- [ ] Mirror confirmed content into `tool/gen_seed.py` + `docs/CONTENT_SOURCES.md`.

## Product gaps vs. requirements (see `02-business-case.md`)

- [ ] Retention clean-up of contact messages (12 months; TTL needs Blaze); legal check on PDPL / cross-border
      transfer and on the privacy-notice wording. (Notice + consent checkbox done in PR 3 of the review plan.)
- [ ] **Analytics** (Firebase Analytics or similar) with the KPI events (`answer_visible`, `clinic_call`,
      `clinic_whatsapp`, `call_church`, `open_maps`, `whatsapp_channel`, `contact_submit_success`, `lang_switch`).
- [ ] SEO/static shell: optional pre-rendered "today's masses" snapshot. (`Church` JSON-LD done in PR 3; keep it in
      sync with `settings/church`.) (`web/robots.txt` disallowing `/admin`, `web/sitemap.xml` and the Open Graph image
      `web/og-image.jpg` shipped in PR #6; per-route canonical + `noindex` on `/admin`, 404 and switched-off sections
      done in PR #10 — crawlers that do not run JS still see the static `/` canonical.) Since PR #30 the deployed
      sitemap follows `sections.clinics` by itself (generated from Firestore); the static fallback follows the seed.
- [ ] PageSpeed beyond ADR-037 (PR #29): TBT / Speed Index stay high because the CanvasKit Flutter app must
      download and start before the real page paints (the static hero splash covers first paint). Done in PR #30
      (ADR-038): the splash stays until the first settings / home data (9 s cap) and the hero video / ambient layer
      start at page idle. Done in `fix/psi-lcp-and-duplicate-fonts` (ADR-128): migrated `HeroAmbientLayer` haze and
      `HeroVideo` on web to `<canvas>` (`hero_ambient_web.dart`, `hero_video_web.dart` off-DOM `<video>`) so post-splash
      layers no longer hijack Desktop LCP, eliminated duplicate/triple `.ttf` downloads (`AppFonts.body = 'Roboto'` +
      single `Roboto` entry in `pubspec.yaml` + single-fetch `Lalezar-Regular.ttf` `FontFace`/`window.fetch` handoff in
      `web/index.html` + `duplicateAssets` guard in `tool/check_web_bundle.mjs`), evaluated `assets/branding/seal.png`
      (`384x384`, `27,287 B` — kept unchanged because lossless saves `12 B` and `208x208` saves `~14.5 KiB < 15 KiB`
      while degrading `3x` retina sharpness), and added `lcpElement`, `duplicateTransfers`, `scriptEvalMs`, and
      `consoleErrors` to `tool/perf/run_lighthouse.mjs`. Done in `perf/defer-boot-tickers` (`ADR-129`): added
      `ContentReady.whenSignalled`, `ContentReadyWaiter`, and `BootSafeSpinner` (`FeatureGate` / `DeferredLoader`) and
      gated `HeroStage`, `SkeletonBox`, `_PulseDot`, and boot spinners behind `ContentReady.whenSignalled` /
      `ContentReady.whenIdle` on web so zero continuous tickers run behind `#splash`. **Performance plan closed (`docs/perf-final`):** live 12x cold Lighthouse harness run on `6b8191a`, updated KPI summary table in `docs/perf/README.md`, and live `--disable-gpu` trace verification completed. **Remaining proposals (#1–#3 — owner decision, not started):** (1) optional pre-rendered HTML for public pages, (2) removing the `Intl.v8BreakIterator` shim in `web/index.html` once Flutter's engine stops calling it, and (3) further `canvaskit.wasm` / `main.dart.js` / scroll-frame optimizations.
- [ ] Performance budget (Lighthouse in CI), font subsetting (fonts are bundled since PR #15 — `assets/fonts/`, no
      runtime fetch — but not subset). (Deferred
      `/admin` and `/ask` chunks done in PR 3 of the review plan; verify lazy loading in the Network tab on the
      preview.)
- [ ] Footer: "last updated" (optional; needs a tracked timestamp — phones and socials done in PR #13).
- [ ] Persist the language choice on Android/iOS too (web uses `localStorage` key `church_portal_lang` since PR 3 of
      the review plan; native is still a no-op in `locale_storage_stub.dart`). `shared_preferences` is a dependency
      since PR #21 (assistant daily counter), so a native `LanguageStore` no longer needs a new package.
- [ ] Clinics/meetings freshness view in admin (FR-AD-06); "simulate now" next-mass preview for editors (FR-AD-03).
      (Meetings "today" badge FR-E-03 and admin "Open on site" via `CollectionDef.publicPath` done in PR 2 of the
      review plan.)
- [ ] Manual accessibility pass with TalkBack / VoiceOver on a real phone (automated checks live in
      `test/accessibility_test.dart`); the admin dashboard still uses fixed burgundy instead of the theme preset.
- [ ] PWA install prompt, floating *Live now* / *Doctors' times* buttons (v1.1).
- [ ] v2 ideas: FCM push alerts, daily synaxarium line, `.ics` export, live-stream embed.
- [ ] Consider an inbox "spam" status (business case) and owner-only settings (ADR-011) if the church asks.

## Docs

- [ ] Keep this memory bank **and** `/documentation/` (Arabic, one file per feature — PR #25, ADR-035) current with
      every PR (see `00-README.md`).
- [x] Arabic feature documentation (`documentation/`, PR #25).

## Assistant follow-ups (PR #21, ADR-031)
- [ ] Optional: on the Blaze plan, enable Grounding with Google Search restricted to `sourceDomains` (filter
      citations by `web.title`, show source links + the required Search-suggestions widget) instead of the search link.
- [ ] **Server-side assistant limit:** the 3-questions-per-device-per-day limit is client-side only (resets when site
      data is cleared; a modified client skips it). Set the Firebase AI Logic per-user rate limit / quota in the
      console, or later move the call behind a Cloud Function proxy (Blaze) that counts per App Check token.

## Error tracking — Sentry (PR #24, ADR-034)
- [x] **Web source maps & Hosting `.map` stripping (ADR-150)**: `deploy.yml` installs the pinned standalone `sentry-cli` binary (`tool/install_sentry_cli.sh`, SHA-256 verified) and runs `sourcemaps inject build/web` + `sourcemaps upload --release church-portal@$APP_VERSION+${GIT_SHA:0:7}` when `secrets.SENTRY_AUTH_TOKEN` is set (defaulting to `kerollos-0e` / `church-portal` / `https://de.sentry.io`), then unconditionally deletes `build/web/**/*.map` before artifact upload; `firebase.json` `hosting[0].ignore` also excludes `**/*.map`. **Owner action:** create a Sentry auth token (`project:releases`, `org:read`) and save it as GitHub Actions secret `SENTRY_AUTH_TOKEN`.
- [x] **Android symbols (ADR-150)**: `android.yml` builds with `--obfuscate --split-debug-info=build/symbols` and — when `secrets.SENTRY_AUTH_TOKEN` is set — installs `sentry-cli` via `tool/install_sentry_cli.sh`, registers/finalizes `church-portal@$APP_VERSION+${GITHUB_SHA:0:7}` (`releases new` / `finalize`), and uploads `build/symbols` via `debug-files upload --include-sources build/symbols`. **Owner action:** same `SENTRY_AUTH_TOKEN` GitHub secret.
- [ ] **DSN as a repo variable**: the agent's GitHub API has no Actions-variables endpoint, so release builds use the
      public DSN constant in `AppConfig.sentryDefaultDsn`. Optional: add the repository variable `SENTRY_DSN`
      (Settings → Secrets and variables → Actions → Variables); `ci.yml` / `deploy.yml` already pass it when set.
- [ ] **Sentry project settings** (sentry.io → church-portal → Settings → Security & Privacy): turn on *Prevent
      Storing of IP Addresses* and *Data Scrubber* + *Use Default Scrubbers* (server-side belt to the client
      scrubbing); if wanted, inbound filters for `preview` / `ci`.
- [x] Sentry alerts + monitoring (owner, 3–4 Nov 2026): alert e-mails to the developer, an uptime monitor on the live
      site, Seer / Autofix on; plan Education Sponsored Team until 2027-11-03 (see `05-firebase.md` → *Sentry*).
- [ ] Before **2027-11-03**: renew the Sentry education sponsorship or accept the free plan (errors-only usage fits).
- [ ] Optional (CodeRabbit nitpick): a `@TestOn('browser')` test of the JS glue in `sentry_js_gate_web.dart` (fake
      `window.Sentry` client, assert the registered `beforeSend` Promise) + a `flutter test --platform chrome` CI
      step. The scrubbing itself is pure Dart (`scrubEventJson`) and covered by `test/error_reporting_test.dart`.
- [ ] Verify a first event from production: an owner presses **Send test error** in `/admin` and checks the issue in
      Sentry (environment `production`, tags `section: admin`, `test: true`).

## Live data follow-ups (PR #23, ADR-033)
- [x] The footer note «تعرض البيانات المحفوظة مع التطبيق» showed on the live site while Firestore worked — **fixed in
      PR #30 (ADR-038)**. Proven root cause: the `settings/church` seeding check timed out / failed "client is
      offline" on a slow cold start, and a stream whose only snapshot cannot vouch for itself (missing optional doc
      such as `settings/contact`, or an empty collection) never re-checked, so it stayed on the seed. Now the
      `settings/church` listener proves seeding for every stream (`SeedGate.markSeeded` / `whenSeeded`).
- [ ] Follow-up (optional): the content streams still subscribe only after the one-shot seeding check answers (up to
      8 s on a slow start); subscribing at once and letting `whenSeeded` decide could make cold loads faster.
- [x] Clinics: the owner deleted the 11 seeded placeholders (3 Nov 2026) and switched the section **off** (4 Nov 2026,
      live `settings/features` updated 07:51 Cairo; one clinic added that morning stays hidden while off). The admin
      screen «العيادات» stays. Never run the Seed workflow for clinics: even create-only it re-creates the 11 deleted
      placeholders.

## Header / app bar & splash screen (4 Nov 2026)
- [x] Clinics shortcut removed from the public app bar (all widths, section on or off); clinics stay in the drawer /
      Services menu, Home directory and footer quick links when `sections.clinics` is on. Guarded by
      `test/feature_gate_test.dart` (PR #26). At ~07:30 Cairo on 4 Nov the live `sections.clinics` still read true; it
      was switched off at 07:51 (PR #25 live read).
- [x] **Liturgical web loading screen & top utility bar (PR #35, ADR-044)** — cream loading screen with the app's seal,
      Lalezar name and a composited gold progress track; `TopUtilityBar` above the app bar on the palette's title band
      with the Coptic date and a live badge; seal tab offset by the bar height.
- [ ] Owner (ADR-044): approve the visuals on the PR #35 preview before merging (Golden hour and Holy Week).
- [x] Owner (ADR-044, 5 Nov): while live, Home shows only the red `LiveStreamBanner`; every other page shows the
      tappable top-bar badge (admin switch «إخفاء شارة البث في الرئيسية عند ظهور الشريط», default on).
- [ ] Owner (ADR-044): the HTML loading screen is always cream; on a dark theme (Holy Week) it switches to charcoal when
      the app appears. Optional: remember the last theme's ground in `localStorage` and paint the screen with it.

## Mobile Performance, Native Splash & Navigation Chrome (ADR-062, 8 Nov 2026)
- [x] **Hero ambient loops on APK (`INV-PERF-01`)**: `heroAmbientLoopAllowed` halts 60 s canvas tickers and blurred ray repaints on Android APK. ADR-068 also stops the hero video on phones; the poster stays.
- [x] **Native Android splash cream (`INV-SPLASH-01`)**: `#FBF3E4` (`splash_cream`) applied across `launch_background.xml` (API 21+) and `styles.xml` (including `values-v31` Android 12+ Splash API) in light and dark mode, eliminating the cold start white flash.
- [x] **Single back arrow & unified shell (`INV-NAV-01`, `INV-NAV-02`)**: `AppShell.leading` provides single back arrow on mobile viewports; in-body `_BackLink` on `ItemDetailPage` shown only on desktop (`shellIsWide`); `NotificationHealthPage` unified to `PageBody` + `PageHeader` with parent routing back to `/notifications`.

## Mobile Performance Optimization, AppBar Cleanup & Notifications Streamlining (ADR-064, 12 Nov 2026)
- [x] **Mobile AppBar language toggle omission (`INV-APPBAR-01`)**: Omit `appBarLanguageToggle` on mobile viewports (< 600 px), reclaiming ~54 dp horizontal space so church short title (`appShort`) has >= 130 dp unobstructed width and >= 6 dp seal clearance across 320/360/390 px widths; language toggle accessible in drawer (`drawerLanguageToggle`). Desktop viewports (>= 600 px) retain the AppBar toggle.
- [x] **Expanded mobile performance tickers bypass (`INV-PERF-01`)**: Disable continuous 60s background tickers (`_clock.repeat()`), Ken Burns scaling transforms, haze drifts, and DOM-embedded CSS animation views (`HeroAmbientLayer`) on mobile platforms (Android, iOS) and mobile viewports (< 600 px). ADR-068 also drops the hero video and the blurred rays there; the home hero is the poster. Stop continuous tickers on `_PulseDot` (1100 ms) and `SkeletonBox` (900 ms) on mobile. Bypass scroll-triggered `Reveal` opacity layers on mobile to eliminate `saveLayer` raster overhead.
- [x] **Streamline `/notifications` page**: Remove persistent OEM battery optimization card («حالة الإشعارات وتحسين البطارية») from `notifications_page.dart` so preferences flow directly from status card to notification types. Trigger native permission requests reactively upon switch toggle. Standalone diagnostics remain available at `/notifications/battery`.

## Android APK 1.0.1 (released)

- [x] `pubspec.yaml` was `1.0.1+2` (version name `1.0.1`, build `2`) so an installed `1.0.0+1` offered the update. Gradle reads `flutter.versionName` / `flutter.versionCode`; `tool/make_apk_manifest.mjs` reads the same pubspec line.
- [x] Tag `apk-v1.0.1` pushed and GitHub release published. `apk-v1.0.2` is published too; the public download stays `apk-v1.0.2` until `apk-v1.0.3` is tagged.

## Explicit Web Push Permission Prompt, Topic Queuing & Mobile Browser Guidance (ADR-065, 12 Nov 2026)
- [x] **Web Push permission prompt card & zero page-load prompt**: Explicit primary action card rendered when `permission == 'default'` on web viewports with «السماح بإشعارات المتصفح» / "Allow browser notifications" button; zero automatic permission requests on initial page load (strict user-gesture compliance).
- [x] **Switch-level reactive permission handshake & topic synchronization**: Toggling any notification channel switch when unpermitted prompts for permission reactively in the tap handler before activating the switch; granting permission retrieves the FCM token via `WebPushRepository` and immediately flushes active topics into Firestore `push_queue` batch writes validated against `meta/push_rate`.
- [x] **In-app browser mitigation**: Comprehensive detection for restricted WebViews (Telegram, WhatsApp, Facebook, Instagram, TikTok, Android `; wv`) displaying an advisory banner with a one-tap «نسخ الرابط للمتصفح» (Copy link) button with clipboard confirmation.
- [x] **iOS 16.4+ standalone transition**: Visual 3-step "Add to Home Screen" guide on standard Safari tabs, transitioning seamlessly to expose permission card and interactive switches when launched from the Home Screen (`isStandalone == true`).
- [x] **Denied permission recovery**: Step-by-step browser site settings instructions (padlock icon in Chrome, Safari site settings) and a «التحقق من الإذن مجددًا» / "Check permission again" button to re-evaluate permissions without reloading.

## Cross-Platform Notification Recovery & End-to-End Parity (ADR-067, 13 Nov 2026)
- [x] **Native IO `PushEnv` (`push_env_io.dart`)**: Fixed Android APK regression showing «هذا المتصفح لا يدعم تلقي الإشعارات.» by wiring `dart.library.io` (`Android`, `iOS`, `macOS`; Linux excluded from scheduled notifications) to native OS permissions, app-settings deep links, local notifications (with iOS 64-slot cap & foreground resume replan), persistent permission prompt tracking, and native `notificationsUnsupportedApp` copy.
- [x] **Isolated Web Push SW & Mobile Browser Test Delivery**: Moved `web/push_client.js` registration to `FIREBASE_MESSAGING_SW_SCOPE = '/firebase-cloud-messaging-push-scope'` with `waitForSwActivation` (`skipWaiting()` + `clients.claim()`), retained `cachedMsgMod`, fell back to SW `showNotification` on Android Chrome (`TypeError` on `new Notification`), and honored `'reminders'` plural in `firebase-messaging-sw.js` quiet hours.
- [x] **Cold-Start Routing, iOS APNS & Worker Season Parity**: Added `notificationRouteFromPayload` + `_pendingNotificationRoute` cold-start queue, iOS/macOS `DarwinNotificationDetails` + APNS alert payload in `tool/push_sender.js`, `pushTypes` check for web reminders, `/mass-schedule` & `/church-education/<id>` links + active season filtering in `tool/push_reminders.js`, and reactive `AppShell` web sync + locale-to-prefs language sync.

## Android APK 1.0.2 (published)

- [x] `pubspec.yaml` was `1.0.2+3`. Tag `apk-v1.0.2` is on GitHub Releases (arm64 versionCode 2003, same certificate as apk-v1.0.1).

## Android APK 1.0.3 (published)

- [x] `pubspec.yaml` was `1.0.3+4`. Tag `apk-v1.0.3` is on GitHub Releases (arm64 versionCode 2004, arm32 versionCode 1004, same release certificate).

## Android APK 1.0.4 (prepared, not tagged)

- [x] `pubspec.yaml` is `1.0.4+5` (version name `1.0.4`, build `5`). An installed `1.0.3+4` offers the update. Gradle reads `flutter.versionName` / `flutter.versionCode`; split APKs store arm32 as `1000+build` (1005) and arm64 as `2000+build` (2005).
- [x] `android/RELEASE_NOTES.md` covers the main change since `apk-v1.0.3`: «المساعد (اسأل الكنيسة) بقى شغال جوه تطبيق الأندرويد» (PR #67), plus in-place update / ABI choice and the one reinstall for anyone still on `apk-v1.0.0`.
- [ ] Push tag `apk-v1.0.4` on the squash-merge commit of the bump PR, after it is on `main`. Do not tag from the PR branch. Use the same release keystore secrets. Phones that still have apk-v1.0.0 (debug certificate) must uninstall once before this release will install.

## Phase 3 — Admin-panel simplification (PR #74–#83, merged 17 Nov 2026)

Progress is tracked in [`docs/plans/phase3/STATUS.md`](../plans/phase3/STATUS.md).

- [x] **Stacked PR chain (PR 3A–3J) merged into `main`**: Merged via PR #83 (`d690f67440bf94d6ac1b76c71c984e064c64cba5`); PR #74 auto-merged; PRs #75–#82 closed via #83; deployed to Firebase Hosting + Firestore Rules (`Deploy to Firebase` run `44059123834`).
- [ ] **Owner / servant follow-ups**: Trial sessions (`G1`–`G3`, item 33) and owner/office item 35 (two owner accounts; local copy of Abouna Domadius photo if it depends on YouTube). Item 32 left out; item 34 deferred.

## Phase 4 — Custom pages & bundle headroom

- [x] **Phase 4 PR3 (`feat/p4-pr3-preview-duplicate`, ADR-076)**: Unsaved custom page preview (`PagePreviewScreen`) and safe page duplication («تكرار»).
- [x] **Bundle headroom & pinned Flutter 3.50.0 (`fix/web-bundle-headroom-pin-flutter`, ADR-077)**: Isolated `Africa/Cairo` tzdata (`tool/gen_cairo_tz.dart`), moved `firebase_auth` / `AdminRepository` + 418 admin strings to deferred `/admin` (with read-only `ReadOnlyMediaRepository` on public startup), moved `firebase_app_check` to deferred `app_check_providers.dart` (`/ask`), stubbed `UpdateBanner` on web, and pinned Flutter `3.50.0` in CI workflows (`main.dart.js` `gzip -9` reduced to `1,350,901 B`, `+48,099 B` headroom under `1,399,000 B`).
- [x] **Firestore multi-tab persistence fix (`fix/firestore-multi-tab-persistence`, ADR-078)**: Enabled `WebPersistentMultipleTabManager()` on web only (`firestoreSettings(isWeb: kIsWeb)`) while keeping Android/native settings unchanged and keeping Sentry reporting unfiltered; awaiting post-merge Sentry check (`0` new occurrences of `CHURCH-PORTAL-A/B/C/D/E/G/K` on the merged release).
- [ ] **Post-merge Sentry & Spark read verification (ADR-078)**: After merging the multi-tab persistence fix, confirm `0` new occurrences of `CHURCH-PORTAL-A/B/C/D/E/G/K` on `environment:production` for the new release SHA, and monitor Firebase Spark daily read usage (`50K/day`) for upstream `firebase/firebase-js-sdk#10410` idle multi-tab lease rotation (mitigate via SDK upgrade or visibility-gated listener pause only if read spikes appear).
- [x] **Phase 4 PR 4A (`feat/p4-pr4a-list-block`, ADR-079)**: Custom page `BlockTypes.list` (`ListStyles.bullet` / `numbered`, 1–20 items ≤ 200 chars, `\u001e` encoding), AI assistant grounding (`assistant_context.dart`), bounded `validListBlock` Firestore rule (`184` emulator checks), public `_ListBlockView` (`custom_page.dart`), and deferred `ListBlockEditor` (`lib/ui/admin/block_editors.dart`) + `validateListBlock` (`admin_validators.dart`).
- [x] **Stitch Security Hardening (ADR-138)**: Enforced Phase 2 `push_rate_tokens` on `push_queue`, `optHttpUrl` on `settings/church.{mapsUrl,heroImageUrl}`, `{https, http, tel, mailto}` allowlist in `openUrl` + `mapsSearchUrl` fallback, and `navigator.serviceWorker`-only origin-checked web push deep-link handling.
- [ ] **Optional follow-up (synthetic token rotation defense)**: Add a `POST /push/sync` route to the `church-portal-push-sender` Cloudflare Worker (checking the Workers Free 1,000 KV writes/day quota) before moving `push_queue` to Phase 3 locked Firestore writes.
- [x] **Phase 4 PR 4B (`feat/p4-pr4b-details-block`, ADR-080)**: Custom page `BlockTypes.details` (collapsible Q&A/details card: `summary` 1–200, `body` 1–3,500, `\u001e` encoding, block-level `resolveDetails`), AI assistant grounding (`assistant_context.dart`), bounded `validDetailsBlock` Firestore rule (`185` emulator checks incl. 20 worst-case full AR+EN `details`, `list`, and legacy blocks), lightweight public `_DetailsBlockView` (`WarmPanel` + `InkWell` + `Semantics` + `AnimatedSize`, no `ExpansionTile`, zero `l10n.dart` keys), and deferred `DetailsBlockEditor` / `DetailsDraft` + `validateDetailsBlock`.
- [x] **Phase 8 Wave 1 — `admin_validators.dart` split & liturgy time guard (`PR #228`–`#230`, `PR 8.1c`, `ADR-111`–`ADR-112`)**: Added 41 characterization tests (`admin_validators_characterization_test.dart`), rejected `start == end` on `liturgies` (`'endSameAsStart'`), extracted all 7 `lib/ui/admin/validators/*.dart` modules (`10.0` CodeScene on 6 modules, `9.68` on `admin_input_parsers.dart` after migrating `formatPickedDateTime(DateTime)`), converted `lib/ui/admin/admin_validators.dart` to an export-only barrel, and retired the final Red file in the repository.
- [x] **Phase 8 Wave 2 — `PR 8.2a`: Refactor `ContactQueueNotifier` & `ContactQueueState` (`refactor/p8-2a-providers-contact-queue`, `ADR-113`)**: Extracted `_PendingContactMarkerStore` (cached `Future<SharedPreferences>`), `ContactSubmissionRequest`, explicit `ContactQueueState` transitions (`asSent`, `asPending`, `asFailed`, `withUnverifiedPrevious`), and decomposed `_restoreAndVerifyMarker` / `submit`; added call-count & listener parity tests in `test/contact_offline_queue_test.dart` (`lib/state/providers.dart` CodeScene `7.47` → `9.68`, `main.d3ba632f6b12.dart.js` gzip `1,351,075 B`).
- [ ] **`FeaturesScreen` optimistic-echo rollback `updatedElsewhere` banner (`lib/ui/admin/features_editor.dart:200-219`)**: Discovered during PR #241 review (`test/admin/inbox_church_info_test.dart:1327`, `FailingRollbackSaveBackend` in `test/admin/admin_test_helpers.dart:375`): if an optimistic snapshot arrives while saving (`echo == true`, setting `_shown = latest` with `updatedAt: null`) and is rendered before the write fails and rolls back to the pre-save snapshot (`updatedAt` restored, pre-edit fields differing from `editor.collect()`), `stale = changed && (dirty || saving) && !echo` evaluates `true` and displays `MaterialBanner(updatedElsewhere)`. Keep an out-of-scope follow-up PR to ignore rollbacks during/immediately after failed saves and add a paused-rollback regression check in `FailingRollbackSaveBackend`.

## Phase 24 — Critical Hardening

Progress is tracked in [`docs/plans/phase24/STATUS.md`](../plans/phase24/STATUS.md).

- [x] **`PR-24.1` (`fix/p24-1-public-leaks-updater-assets`, ADR at merge):** Shared test/draft/placeholder filtering (`Alert.fromMap` pending-placeholder stripping; `isTestOrDraftPriest`/`isTestOrDraftSaint`/`isTestOrDraftAlert` applied in `providers.dart`, `newsArchivePage` Firestore+Seed, and `sitemap.dart`, with `AboutPage` retained as defense-in-depth), APK updater manifest/URL/size/`sha256` validation before cache checks (`parseAppReleaseManifestJson`, `resolveReleaseDownloadUri` with winning manifest `Uri`), and deletion of 3 unused `assets/art/church-{800,1000,1200}.webp` files (`-389,982 B` static) guarded by `test/art_assets_guard_test.dart`.

