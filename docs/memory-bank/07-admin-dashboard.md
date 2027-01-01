# 07 — Admin dashboard (`/admin`)

Code: `lib/ui/admin/` — `admin_page.dart`, `admin_access.dart`, `admin_schema.dart`, `admin_section_card.dart`, `admin_stream_error.dart`, `doc_editor.dart`, `block_editors.dart`, `collection_list.dart`, `screen_header.dart`,
`features_doc_shell.dart`, `features_editor_shared.dart`, `features_editor.dart`, `banner_editor.dart`, `appearance_editor.dart`, `admin_screens.dart`, `admin_validators.dart`, `confirm_named.dart`, `unsaved_guard.dart`,
`pending_delete.dart`, `unsaved_bar.dart`; data access `lib/data/admin_repository.dart`.
Tests: `test/admin/`; server rules: `firestore.rules` + `tool/rules_test`.

## How to sign in

1. Open **`https://maximos-domadios-church.web.app/admin`** (not linked from the public site; `AppConfig.adminPath`).
2. Email + password (Firebase Auth). "Forgot password?" sends a reset email.
3. The account must have a document **`admins/{uid}`** (`{email, role}`). Otherwise `AdminAccessDeniedCard` (`lib/ui/admin/admin_access_denied_card.dart`) shows «هذا الحساب ليس لديه صلاحية التعديل» (`notAdmin`), displays **«معرّف الحساب»** (`adminAccountId`, wrapped in `ltrIsolate` when `uid` is non-empty) with a one-tap **«نسخ كود حسابي»** (`copyMyAccountCode`) button and `notAdminCodeHint` guidance so the servant can copy and send their account code to an owner (after the technical admin creates their Auth account), plus Sign out.
4. Arabic-first; `EN`/`ع` toggles the language. Desktop (≥ 1000 px): sidebar; phones: ☰ drawer.

Bootstrap the **first owner** (no owner can exist before): Firebase console → Firestore → `admins/<UID>` =
`{ "email": "...", "role": "owner" }`, or the **Seed Firestore** workflow input `admin_email` (finds/creates the Auth
user, makes it owner, emails a set-password link), or `admin` = `UID:email`, or locally
`node tool/seed_firestore.js --only none --admin <UID>:<email>`.

## Sign-in / permission flow (`admin_page.dart`)

```mermaid
flowchart TD
  A[AdminPage] -->|adminRepositoryProvider == null| U[adminUnavailable: Firebase not configured]
  A -->|authStateChanges: no user| L[_LoginForm]
  A -->|user| C[_AdminCheck]
  C -->|accessChanges uid: token + server snapshot, 15 s timeout| E{error?}
  E -- yes --> R[adminCheckFailed + Retry / Sign out]
  E -- no --> S[StreamBuilder accessChanges]
  S -->|isAllowed == false| N[notAdmin / stopped / expired + Sign out]
  S -->|isAllowed == true| D[AdminDashboard]
```

- `accessChanges(uid, forceRefreshToken: ...)` (`lib/ui/admin/admin_access.dart`) is the single authoritative access stream for `AdminCheckGate` (eliminating the duplicate `Source.server` `.get()` read): it awaits the Firebase Auth ID token first, retries initial errors 2× with short backoff (force-refreshing `getIdToken(true)` after `permission-denied`/`unauthenticated` or on manual Retry), and skips cached snapshots (`isFromCache == true`) until the first server-confirmed snapshot arrives so a cold or stale cache never grants access or flashes "not admin". A demoted owner loses the Admins screen, and a paused, expired, or removed admin loses the dashboard immediately. When `accessChanges` errors with `permission-denied` or `unauthenticated`, `AdminCheckGate` drops any retained allowed `_lastLiveAccess` instead of leaving `AdminDashboard` open, and tapping **Retry** resets `StreamBuilder` state, force-refreshes the ID token, and opens a fresh `accessChanges(uid, forceRefreshToken: true)` stream. `AdminCheckGate._errorScreen` renders the real `live.error` / `adm.error` via `formatAdminError` (which passes unmapped `FirebaseException.message` and fallback strings through `scrubText`) inside `Semantics(liveRegion: true)` and emits deduplicated PII-free `ErrorReporting.capture(..., section: 'admin_auth', source: ...)` events. The login form `AdminLoginForm` localizes the email field label via `context.tr('emailLabel')` («البريد الإلكتروني» / "Email"), always starts with "Remember me" («افتكرني») unchecked (`initialRememberMe: false`) regardless of prior `SharedPreferences` (ADR-131), validates empty email/password and email format (`isValidAdminEmail` in `lib/ui/admin/admin_auth_errors.dart`) client-side before invoking `onSignIn` / Firebase Auth, stores `AdminAuthErrorKind?` instead of a frozen translated string so AR/EN toggles re-translate active errors live inside `Semantics(liveRegion: true)`, clears stale errors on sign-in/reset, handles `FirebaseAuthMultiFactorException` / `multi-factor-auth-required` with Spark-scoped owner guidance (no MFA enrollment UI, no `firestore.rules` MFA checks), collapses `user-disabled` into the generic `signInFailed` message (preventing account enumeration), and uses `AdminRepository.sendPasswordResetEmail` on `/admin` so `user-not-found` stays silent success while `network-request-failed`, `too-many-requests`, and `invalid-email` surface actionable errors.
- **Proactive silent ID token refresh & post-snapshot recovery:** While an admin is signed in on `/admin`, `AdminPage` runs `AdminTokenRefresher` (`lib/ui/admin/admin_access.dart`), which silently calls `getIdToken(true)` every 45 minutes (before Firebase's 60-minute expiry) and on browser `visibilitychange`/`focus` or `AppLifecycleState.resumed` (throttled by a 5-minute cooldown and 60-second error backoff so rapid tab switching or offline periods never spam requests or throw unhandled errors, and disposed cleanly on sign-out). In addition, `_AdminAccessWatcher` performs one silent force-refresh + re-subscribe recovery if a post-snapshot `permission-denied`/`unauthenticated` error races tab resume, before propagating persistent auth failures to `AdminCheckGate`.
- **Sign-out listener teardown & fail-closed lock:** `_AdminPageState._handleSignOut` invokes `runBeforeForceSignOut()` unconditionally (draft-wipe hook for PR-23.6), clears the session-scoped `(uid, authTimeMs)` persistence marker, unmounts `AdminCheckGate` / `AdminDashboard` (waiting for `endOfFrame`) before calling `repo.signOut().timeout(15s)`. On error or timeout, it logs via `ErrorReporting.capture(..., section: 'admin_auth', source: 'sign_out')`; if `repo.auth.currentUser != null`, it stays locked on the scrollable sign-out-failed retry screen (`AdminSignOutReason.signOutFailed`) instead of remounting `AdminDashboard`.
- **Session lifetime bounds, clock-skew-safe age & cross-tab isolation (PR-23.5):** `AdminSessionGuard` (`lib/ui/admin/session_policy.dart`) runs in both modes (`enabled: true` in `AdminDashboard`): shared PC (`!rememberMe`, `SessionPolicy.shared()`) enforces a 30-minute idle limit (`kSharedIdleLimit`) **and** an 8-hour absolute ceiling (`kSharedAbsoluteCeiling`); personal device (`rememberMe`, `SessionPolicy.personal()`) enforces no idle limit and a 14-day absolute ceiling (`kPersonalAbsoluteCeiling`, matching `firestore.rules` `sessionFresh()`). Session age is computed clock-skew-safely (`SessionAgeAnchor` / `computeSessionAge`) from `(issuedAtTime - authTime) + max(stopwatch.elapsed, localWallDelta)`, never comparing server `authTime` directly against local wall clock; JS timers are chunked at `kMaxTimerChunk` (24 days) and re-checked on `visibilitychange` (`visible`), `focus`, and `resumed`. Expiry (idle or ceiling, including waking from OS sleep with dirty edits) skips `confirmDiscardChanges`, calls `onBeforeForceSignOut` + `runBeforeForceSignOut()`, pops pushed routes above `/admin`, signs out, and renders the `AdminSignOutReason` notice (`idleExpired`, `ceilingExpired`, `signOutFailed`) in `AdminLoginForm` inside `Semantics(liveRegion: true)`. Personal-device opt-in is stored per session `(uid, authTimeMs)` in `localStorage` (`admin_remember_v2:<uid>:<authTimeMs>`) so 14-day sessions survive restarts while a per-tab `sessionStorage` marker (`admin_shared_tab`) stops Tab B from upgrading Tab A's shared session. `setSafeAuthPersistence` (`lib/ui/admin/admin_access.dart`) enforces `SESSION -> NONE` for shared PCs (never silently falling back to `LOCAL`) and `LOCAL -> SESSION` for personal devices, reporting failures via `ErrorReporting.capture`.
- **Session guard & pushed-route cleanup (ADR-161):** `CollectionListScreen._openEditor` and `DocEditor._openPagePreview` push via `pushAdminRoute` (`lib/ui/admin/unsaved_guard.dart`), bridging `AdminDashboard`'s `UnsavedGuardScope` for manual navigation/sign-out discard prompts. `AdminSessionGuard` renders its 60-second idle warning banner (`ValueKey('session-idle-warning')`, `ValueKey('session-stay-btn')`) in the root `Overlay` above pushed editors, previews, and modal dialogs, and `AdminPage` / `AdminCheckGate` / `AdminDashboard` call `popRoutesAboveAdmin` on sign-out or live access revocation so no editor, preview, dialog, or dirty browser listener stays mounted above `AdminLoginForm` or the locked screen.
- **Scoped `DocEditor` draft autosave (PR-23.6, updated PR-24.3, Season Workspace payload):** `AdminDraftStore` (`lib/ui/admin/admin_draft_store.dart`, `_web.dart`, `_stub.dart`) persists unsaved edits to `window.sessionStorage` under `admin_draft_v1:<uid>:<collection>:<docIdOrNew>` with a 45-minute TTL and 128 KB UTF-8 cap, strictly allow-listed to the 11 non-donation public content collections (`alerts`, `seasons`, `liturgies`, `meetings`, `facilities`, `activities`, `priests`, `saints`, `milestones`, `categories`, `entries`) plus non-donation `pages` (excluding `settings/church`, `settings/assistant`, `donations`, `admins`, `contact_messages`, and any `pages` doc with `id`/`slug == 'donations'` or a `BlockTypes.donation` block — purging existing drafts immediately if transitioned to a donation page). `AdminDraftRecord` and `AdminDraftStore.saveDraft` also support a backward-compatible optional `workspace` map (encoded/decoded via `admin_draft_codec.dart` within the shared 128 KB cap, with omitted keys in legacy entries treated as `null`) so `seasons` drafts persist and restore Season Workspace state (`_wsProgramDrafts` via `SeasonPrayerDraft.toDraftMap`/`fromDraftMap`, `_wsOptions`, `_wsCustomized`, `_wsProgramManualEdit`, and `_wsLiveUrl`) across `_flushDraftNow`, `_rekeyDraftToCreatedId`, and `_restorePendingDraft` while keeping `_wsProgramInitial`, `_wsInitialOptions`, and `_wsInitialLiveUrl` anchored to the clean loaded baseline. In `admin_draft_codec.dart`, `_pending*` keys and raw bytes are stripped, map keys holding `{'pending': true}` upload placeholders are omitted (while `List` item handling stays intact) so `{...baseline, ...draft.values}` preserves `baseline['image']` on restore while intentional `'image': null` deletion still clears it, and `DateTime` values round-trip as tagged ISO-8601 maps. `DocEditor._restorePendingDraft` also preserves baseline `_rawInitialTimeText` and re-attaches `_setupAutoSlug()` when `isNew && !_persisted` (keeping custom non-auto slugs). `QuotaExceededError` and corrupt JSON fail silently with zero Sentry PII. Edits debounce for 1500 ms and flush synchronously on `beforeunload`, `pagehide`, and `visibilitychange` (`hidden`) via `unsaved_guard_web.dart`. Reopening with a valid draft shows an explicit Restore / Discard banner (`Semantics(liveRegion: true)`) without silently overwriting newer server docs; drafts clear on save, discard, revert, and synchronously via `clearAllDrafts()` across all 7 sign-out, expiry, UID-switch, and revocation paths.

## Roles

| Capability | Editor | Owner |
|---|---|---|
| All content collections (CRUD, hide/show, reorder) | ✔ | ✔ |
| Sections & home page (`settings/features`), Today & live stream | ✔ | ✔ |
| Church info (`settings/church`) | ✔ | ✔ |
| Contact messages: read, mark handled/new, delete | ✔ | ✔ |
| AI assistant copy, suggestions, inline FAQs, style & topics (`settings/assistant`, ADR-198/199) | ✔ (technical card hidden) | ✔ |
| Owner-only settings: **Admins**, **Contact form types** (`settings/contact`), **AI assistant technical fields** (`model`, `sourceDomains`, quotas & `exceptionalSeasons` in `settings/assistant`), **Season settings** (`venues`, `audiences`, `seasonVerses` in `settings/features`), **English version switch** (`englishEnabled` in `settings/features`), and **Advanced** (Sentry switch/test, App Check status, VAPID key/queues, APK install settings) | ✘ («ownerOnly» + blocked in `firestore.rules`) | ✔ |
| Change or remove **themselves** | ✘ | ✘ (UI + rules) → an owner always remains |

The same matrix is enforced server-side by `firestore.rules` (`isAdmin()` vs `isOwner()`, P2-18R, P2-27b).

## Navigation (`adminDestinations(role)`, PR 3E / P2-18)

Grouped under `AdminGroup` headers (`nav-group-<name>`): **7 editor groups** (`20` entries) plus an **8th owner-only group** (`ownerSettings`, `5` entries, `25` unique entries total):
1. **Home (`home`)**: `overview` («الرئيسية»)
2. **Schedule (`schedule`)**: `liturgies`, `meetings`, `today`, `seasons` (unified `SeasonsHubScreen` single list opening the Season Workspace with inline `SeasonBehaviorPanel`, theme color swatch preview, direct schedule/visitor-preview entry points, concurrency-guarded `saveDocsFresh` writes checking `expectedUpdatedAt` via `isStaleDoc` for both `commitSeasonWorkspaceSave` and `onSaveWithMovedServices`, folding `liturgies/*` atomically into the same transaction when total ops `<= 400` or chunking with best-effort compensating rollback when `> 400`, setting `_persisted = true` only after liturgy writes succeed, and refreshing `_loadedUpdatedAt` via `readFreshUpdatedAt` before post-save `saveRevision`; season cards display active/staged/expired preset badges; deep links to `'seasonPreset'` route to `SeasonsHubScreen`)
3. **Announcements (`announcements`)**: `alerts`, `banner` («شريط الإعلان العلوي», `BannerScreen`), `app` (`AppAndNotificationsScreen` — announcements & notification types; technical VAPID/queues/APK moved to owner `advanced`)
4. **Church (`church`)**: `priests` (unified serving + departed priests with «الكل / يخدم / متنيح» filter, P2-20), `saints`, `milestones`, `church`
5. **Services & activities (`services`)**: `facilities`, `activities`
6. **Pages (`pages`)**: `features` («الأقسام والرئيسية», `FeaturesScreen`), `appearance` («المظهر والثيمات», `AppearanceScreen`), `pages` («الصفحات المخصصة», with owner-only «صفحة تبرعات جاهزة» template and owner-only `BlockTypes.donation`), `categories` («الأقسام المخصصة» — unified sections & nested items since PR 3D)
7. **Messages (`messages`)**: `messages` (shows unread inbox count badge `nav-messages-badge` when > 0), `assistant` («المساعد الذكي», `AssistantAdminScreen`, ADR-199)
8. **Settings (owner only, `ownerSettings`)**: `donations` («التبرعات», `donationsCollectionDef` outside `adminCollections` with 3 empty starter templates and up to 12 `U+001F`-packed `methods`; `DocEditor` normalizes Arabic-Indic digits on `methods` subfields before save, highlights invalid Egyptian mobile wallets / 29-char mod-97 `EG` IBANs / InstaPay handles / non-`https://` links inline per row, and skips `admin_revisions` writes), `admins`, `contactCats`, `seasonSettings`, `advanced` (`AdvancedOwnerScreen` with tabs `System & queues` and `App install & APK`).

Deep links to `'entries'` redirect to `'categories'`, `'departedPriests'` redirect to `'priests'`, and `'seasonPreset'` routes to `SeasonsHubScreen(initialTab: 1)`. All destination IDs are typed via `AdminSection` (`AdminSection.parse`, `sidebarSection` mapping `seasonPreset` → `seasons`), and `_AdminDashboardState` hardens sidebar navigation against `flutter/flutter#197428` and async races (`ADR-227`): the desktop sidebar `ListView` uses a persistent `_sidebarScrollController`, `PageStorageKey<String>('admin-sidebar-scroll')`, and `primary: false`; `initState()` installs `installWebSemanticsScrollGuard()` (`lib/core/semantics_scroll_guard*.dart`) to restore DOM `flt-semantics` scroll offsets if root overlay reconciliation resets `scrollTop`/`scrollLeft` to `0`; `_navigateTo`, `_handleSignOut`, `_handleOpenSite`, and `PopScope` serialize `confirmDiscardChanges` with `_navEpoch` and `_confirmingDiscard` so stale/overlapping dialogs cannot overwrite `_current`; and offstage `OverviewScreen` is wrapped in `ExcludeFocus(excluding: !isOverview)`.
Every entry has its own icon (`adminIcon`), and every screen displays an `AdminScreenHeader` (`Key('screen-title')` + `Key('screen-help')`, P2-19) wrapping cleanly at 320 px / 200% text. The nav is a `Material` (not a coloured `Container`, which hid the tiles'
ink), so the selected entry shows the gold highlight; icons are burgundy, labels ink, and the selected entry's icon
and label are both burgundy (`ListTile.iconColor/textColor/selectedColor`, PR #23).
The app bar shows "Admin — <screen>", a 🌐 button to the public site and the language toggle; the nav shows the
signed-in email + role and Sign out.

## Screens

### Overview (`OverviewScreen`, `admin_screens.dart`, PR 3E / P2-23)
Starts with `AdminScreenHeader`, then **«محتاج انتباهك» (`attention-section` / `attention-all-clear`)** powered by pure Dart `attentionItems(...)` + `withCappedNewMessages(...)` (`lib/domain/attention.dart`) from existing already-watched streams (zero extra Firestore reads; `contact_messages` shares the bounded `MessagesFeed` open-messages stream via `MessagesFeedScope` with `AdminDashboard`'s `nav-messages-badge` and `MessagesScreen`, showing `100+` when the open-messages query reaches its limit, ADR-160): open visitor messages → alerts expiring within 48 hours → unconfirmed (`sample: true`) docs → live stream switched on without a link → missing English translations (counted across `adminCollections` via `englishFieldPairs` + `docMissingEnglish` only when `englishEnabled` is true). When unconfirmed items span multiple sections, a subtitle breakdown is displayed (`att_unconfirmedBreakdown`: «منها {c} في {sec}»). In `admin_strings.dart`, sample switches use «غير مؤكد (تجريبي)» (`switch_sample`) versus «مؤكد» (`switch_confirmed`). Each attention row navigates to its target screen on tap. Below it sit the **quick task buttons (`quick-tasks`)** for tasks (`task-schedules`, `task-announcement`, `task-inbox`, `task-service`, `task-priest`, plus owner-only `task-donations` → `'donations'`), the compact **Sections summary** card («ملخص الأقسام» + «افتح في الموقع»), and the **8 latest edits** (title, `updatedAt`, `updatedBy`). If the screen is rebuilt with a different backend (`widget.repo`), `didUpdateWidget` cancels and re-subscribes every stream (BUG-18).
- **Per-stream stall timeouts & partial failure recovery (PR 6D, ADR-089):** `_OverviewScreenState` tracks a 10-second `Timer` per watched stream (`_streamTimers`) and a `_timedOut` key set cleared when data or an error arrives (and cancelled in `_cancel()` / `dispose()`). When `settings/features` times out or fails, «ملخص الأقسام» (`sections-summary`) renders `'—'` (never stuck on `'…'`) alongside an inline `sections-retry` button while loaded attention cards remain visible; when any collection stream fails or times out, `attention-error` (`attention-retry`, wrapping cleanly at `320 px`) appears below any loaded attention items and tapping Retry re-subscribes all streams.

### Split `settings/features` domain screens (`FeaturesDocShell`, `features_doc_shell.dart`)
`settings/features` is edited through three focused screens sharing `FeaturesDocShell` (`watchDoc('settings/features')`, `isEchoOfEditor`, `updatedElsewhere` banner, scoped `featuresSaveWrites(..., allowedKeys: ...)`, `confirmSaveDiff`, and scoped `admin_revisions` revert via `isRevisionApplicableToKeys`):
- **No idle save FAB**: none of the three screens renders an idle floating save button (`features-save-idle` removed). Save/Discard appear exclusively in `UnsavedBar` when the form is dirty.
- **Baseline-compared dirty tracking**: each editor recomputes `_dirty` against its saved baseline (`_savedBaseline`, plus `_savedHeroImageUrl` on `FeaturesEditor`) on every edit, toggle, or reset; reverting an edit back to its saved value clears `_dirty`, hides `UnsavedBar`, and releases `UnsavedGuard`.

#### 1. Top banner (`BannerScreen` / `BannerEditor`, `banner_editor.dart`) → `settings/features` (`bannerFeatureRevisionKeys`)
- Under **Announcements (`announcements`)** between `alerts` and `app`.
- Scoped exclusively to `bannerEnabled`, `bannerAr`, `bannerEn`, and `bannerLink` (validated by `isValidUrl(allowPath: true)`). Saving writes only changed banner keys.

#### 2. Appearance & themes (`AppearanceScreen` / `AppearanceEditor`, `appearance_editor.dart`) → `settings/features` (`appearanceFeatureRevisionKeys`)
- Under **Pages (`pages`)** immediately after `features`.
- Hosts **Site theme & occasions** (`OccasionThemeEditor`, `occasion_editor.dart`) with `#RRGGBB` custom color inputs collapsed by default, **Season tint on hero image** (`heroSeasonTint`), and **Image display** (`imageStyles`). Saving writes only changed appearance keys (chunked into `{theme, heroSeasonTint, imageStyles}`, `{occasions}`, and `{themeColors}` as needed).

#### 3. Sections & home page (`FeaturesScreen` / `FeaturesEditor`, `features_editor.dart`) → `settings/features` (`sectionsAndHomeRevisionKeys`) + `settings/church.heroImageUrl`
- Switch each of the 19 sections in `Sections.all` on/off (PR #16 added «آية اليوم» / Verse of the day, PR #18 «الأقسام المخصصة» / Custom sections and «الصفحات المخصصة» / Custom pages, ADR-243 «آخر إصدار التطبيق وتحميله» / Latest app release & download; `firestore.rules` `sectionKeys()` retains legacy `clinics` for 20 total) (+ "enable all"); labels from `Sections.labels`. **«الصور» /
  Images**, hides every optional item image site-wide (default on). For owners (`isOwner`), a separate **«النسخة الإنجليزية»** switch (`ValueKey('features-englishEnabled')`, `settings/features.englishEnabled`, default on) controls the public EN button and hides all `lang: 'en'` fields/subfields across `DocEditor`, `FeaturesEditor`, `BannerEditor`, `NotificationsAdminSection` (scheduled announcements and `_typeEditor` templates, revealing only on English placeholder errors), `ContactCategoriesScreen` (`catLabelEn` and `subEn`), and `SeasonPresetScreen` (`_pdfLabelEn`) while preserving stored English values across Arabic-only edits (`featuresSaveWrites` omits `englishEnabled` when unchanged so editors never trigger the owner-only rule). Additionally, `MessagesScreen` formats `preferredDate` via `formatLooseDate`, formats `createdAt`/`deletedAt` via `formatDateTime` (`lib/domain/time_format.dart`, Cairo time), and renders `m['lang']` as localized chips (`msgLangAr`/`msgLangEn`), while `AdminsScreen` labels admin identifiers with `adminAccountId` («معرّف الحساب» / `Account ID`).
- **Save echo guard:** `FeaturesDocShell` (`BannerScreen`, `AppearanceScreen`, `FeaturesScreen`) and `ChurchInfoScreen` track `saving` on the active editor; when saving is in progress, incoming Firestore pending-write local echoes or failed-save rollbacks never trip `stale` (`updatedElsewhere` banner) or overwrite form edits.
- **High-impact save diff confirmation (`save_diff.dart`, `confirm_named.dart`):** Saving dirty changes on `banner`, `appearance`, `features` (including `heroImageUrl` changes when edited), `today` (`todaySettingsDoc`), or `church` (`churchInfoDoc`) opens `confirmSaveDiff` listing up to 12 human-readable changed-field rows (`old → new` for short scalars/booleans/choices, `"Changed"` for long/complex fields, plus `"and N more"`); cancelling writes nothing.
- **Unified Hero card:** combines `heroTitleAr/En` (≤ 200), `heroSubtitleAr/En` (≤ 300), `heroShowAddress`, `heroMotion`, and **`heroImageUrl`** (backed by `settings/church.heroImageUrl` with an inline thumbnail preview `ValueKey('features-heroImagePreview')`). `FeaturesScreen` watches `settings/church` alongside `settings/features` and saves changed `heroImageUrl` via `saveDocFresh` + `admin_revisions` in the same coordinated save flow without changing Firestore schema or rules.
- Does **not** render the announcement banner, theme/occasion editor, `heroSeasonTint`, or `imageStyles` cards (moved to `BannerScreen` and `AppearanceScreen`).
- **Form error summary & persistent save error banner (`admin_validation_feedback.dart`, `DocEditor`, `FeaturesEditor`, `BannerEditor`, `AppearanceEditor` + `OccasionThemeEditor`, `ContactCategoriesScreen`, `NotificationsAdminSection` — PR 3G / P2-27a, PR #83, PR #90):**
  - Shared validation feedback kit in `lib/ui/admin/admin_validation_feedback.dart` (`AdminErrorSummaryBanner` with `Semantics(liveRegion: true)`, `AdminFormErrorItem`, `AdminPanelErrorBadge` showing `panelNeedsFix` «محتاج تصحيح» / "Needs fixing", `scrollAdminFormToTop`, and `jumpToAdminFormError`) is reused across all seven admin editors so no editor fails Save silently:
    - `DocEditor`: renders `AdminErrorSummaryBanner` (`Key('editor-error-summary')`, Arabic dual/pluralized count e.g. «فيه حقلين محتاجين تصحيح») listing every invalid shown field—including fields inside collapsed `ExpansionTile` groups, `advanced` cards, or `collapsibleRows` cards; tapping any entry (`ValueKey('error-summary-<id>')`) expands its card if closed, scrolls it into view, and focuses the field; collapsed `collapsibleRows` cards (`blocks`, `methods`) with validation errors display `AdminPanelErrorBadge` (`ValueKey('collapsed-row-error-<field>-<i>')`) and an alert border; fixing errors clears the summary automatically. Duplicate slugs append `context.tr('slugTaken')` («هذا الرابط مستخدم بالفعل» / «This address is already used») to the `slug` summary entry label. Empty heading blocks (`BlockTypes.heading`) enforce required Arabic heading text (`blockHeadingRequired` / «عنوان الفقرة (عربي) مطلوب.» via `validateHeadingBlock` and `validateDocument`); tapping the error expands the block and focuses `textAr`. Active `alerts` with a blank `endsAt` display a non-blocking warning banner (`alert-no-endsAt-warning`).
    - `FeaturesEditor`, `BannerEditor`, `AppearanceEditor`, and `ContactCategoriesScreen`: each attaches a `ScrollController` and renders `AdminErrorSummaryBanner` on failed Save, scrolling smoothly to the top and jumping/focusing the invalid input on row tap (expanding invalid collapsed `page-*` tiles in `FeaturesEditor` with `AdminPanelErrorBadge` `page-error-badge-<page>`).
    - `OccasionThemeEditor` inside `AppearanceEditor`: sets `maintainState: true` and attaches an `ExpansibleController` to `occasions-colors` so invalid hex inputs remain mounted and validated while collapsed, displays `AdminPanelErrorBadge` (`occasions-colors-error-badge`), auto-expands on failed Save, and jumps/focuses the invalid hex field when tapped in the banner.
    - `NotificationsAdminSection`: attaches `ExpansibleController` + `maintainState: true` to every `customize-<type>` tile and `_advancedSection`, displays `AdminPanelErrorBadge` (`notify-error-badge-<type>` / `notify-error-badge-advanced`) on invalid tiles, renders `AdminErrorSummaryBanner` at the top on failed `_saveSettings`, and auto-expands/jumps to the broken input (including revealing hidden English template inputs if needed).
  - When `save()` fails due to document validation, server rules, or network error/timeout, a persistent inline error banner (`Key('editor-save-error')`) with `Icons.error_outline` and dismiss button appears at the very top of the form, smoothly scrolling into view (never failing silently), surfacing structured Firebase error codes via `formatAdminError(Object, {bool isAr = true})` (e.g. `[permission-denied]`, `[unavailable]`, `[unauthenticated]` with plain Arabic-first guidance, or `[timeout]` / `adminTimeoutError` on `TimeoutException`). Any form edit or re-save attempt clears the banner. For failed Firestore streams, all admin screens (`CollectionListScreen` including `categories`'s `entries`/`pages`, `ChurchInfoScreen`, `MessagesScreen` active feed + deleted stream, `AdminsScreen`, `SeasonPresetScreen`, `FeaturesDocShell` (`FeaturesScreen`, `BannerScreen`, `AppearanceScreen`), `ContactCategoriesScreen`, `NotificationsAdminSection`, `AdvancedOwnerScreen`, and compact `AssistantSwitches`) render the shared `AdminStreamErrorView` (`lib/ui/admin/admin_stream_error.dart`, ADR-137) with formatted guidance, one-tap retry resubscription (`ObjectKey` or `MessagesFeed.retry()`), and deduplicated PII-free `ErrorReporting.capture` (and `NotificationsAdminSection` checks `featSnap.hasError` / `notifSnap.hasError` before populating defaults). `OfflineBanner` in web-only `AdminDashboard` acts purely as a connectivity hint — no client-side write lock; server-ack timeouts are the guard.
- **Home layout**: drag to reorder the 7 blocks — or tap **Move up / Move down** (`ValueKey('home-<block>-up|down')`,
  WCAG 2.5.7 single-pointer alternative) — show/hide each; a block whose section is off is flagged
  («blockSectionOff»). Below 600 px the move buttons sit in the tile's subtitle row and only the switch stays
  trailing (PR #10).
- Hero title/subtitle AR/EN (≤ 200/300), announcement banner (on/off, AR/EN text ≤ 500, link validated by
  `isValidUrl(allowPath: true)`).
- **Site theme & occasions** card (PR #17, ADR-025; `OccasionThemeEditor`, `occasion_editor.dart`): theme chips with
  swatches (`ValueKey('theme-<key>')`, white label when selected); a line "In force today: … — manual / schedule /
  Easter / fallback"; switch **Switch the theme automatically by date** (`occasions-auto`; off = the selected theme
  always applies — the manual override); with it on: **Holy Week & Resurrection from the Coptic Easter date**
  (shows this year's computed dates) + Resurrection length (1/3/7/14/40/50 days), and the **occasion schedule** (up to
  12 ranges: theme, From/To date pickers — To never before From — remove). **Edit a theme's colours** (collapsible):
  pick a preset, one `#RRGGBB` field per palette colour with swatch, a live preview, a status line ("All text is
  readable" or "Will be saved corrected for readability: key old→new"), and "Reset to the preset colours". Saves
  store the corrected colours (`OccasionConfig.withReadableCustom`).
  **ADR-043:** switch «الثيم يتبع الموسم الكنسي الجاري» (`occasions-followSeason`, default on) and, under it, «ثيم كل
  موسم» (`occasions-seasonMap`): one dropdown per season key (`occasions-season-<key>-theme`) with «بدون ثيم» + the
  pickable presets (only differences from the defaults are saved). The "in force today" line can say «حسب الموسم
  الكنسي الجاري». The `purple` chip is gone (`ThemePresets.pickable`); a document that still holds it shows it.
- ~~Hero video library (YouTube) card~~ (PR #17, ADR-026) — **removed in PR #25 (ADR-036)**: no `HeroVideoEditor`, no
  YouTube links; the hero always plays the bundled clip, switched by *Hero motion & video*. The dashboard itself
  always uses the Golden hour palette.
- **Page titles, subtitles & intro notes** (PR #12): one collapsible row per customizable page (`about, schedule,
  education, activities, services, contact, ask` — `ValueKey('page-<key>')`, `maintainState: true`) with
  title AR/EN ≤ 200, subtitle AR/EN ≤ 300, intro AR/EN ≤ 1500 (`ValueKey('features-page-<key>-<field>')`); a
  **«مخصّص / Customized»** badge while any field is filled and **«إعادة للافتراضي / Reset»** to clear the page
  (empty = the page's built-in text). A too-long field opens its row on Save.
- **Site footer (FR-G-04)** (PR #12): switches *Show phone numbers / social links / quick links*
  (`ValueKey('footer-<key>')`) and footer notes AR/EN ≤ 500 (`ValueKey('footer-noteAr|noteEn')`). Rendered by the public `Footer` since PR #13.
- "Save changes" writes `FeatureSettings.toMap()` with `saveDoc` (mergeFields + stamp) — since PR #12 in two writes
  when the page headers changed: everything else, then `{pageHeaders}` (PR #17 adds `{occasions}` and `{themeColors}`
  writes, each only when changed / non-default; `heroVideos` is never written since PR #25) (`featuresSaveWrites`; the whole doc plus
  8 page headers in one write exceeds the rules' expression cap). `collect()` round-trips `pageHeaders`/`footer`, so
  the echo of your own save keeps the form (BUG-12). If the doc does not exist yet, a
  note says everything is on by default. If someone else saves while you have unsaved edits, a banner offers a reload
  instead of wiping your edits. The snapshot of **your own save** no longer remounts the form (BUG-12):
  `isEchoOfEditor(shown, latest, editorValues)` (`admin_validators.dart`) — if only metadata changed or every changed
  field already equals what the form holds, the editor key is kept, so the scroll position stays.

- **Sections** card (ADR-052): under «محطات تاريخية (قصتنا)» an indented switch **«إظهارها أيضًا في «عن الكنيسة»» /
  "Also on the About page"** (`ValueKey('features-aboutMilestones')`, `settings/features.aboutMilestones`, default on;
  disabled while the milestones section is off). The Home «قصتنا» block keeps its own home-layout switch.

- **Hero texts** card (PR #22, ADR-032): besides title / subtitle AR/EN and *Hero motion & video*, a
  **"Show address in hero"** switch (`ValueKey('features-heroShowAddress')`, `heroShowAddress`, default off): the
  address ribbon under the hero title when no subtitle is set.

- **Error reports (`settings/features.errorReporting`):** Moved in PR 3E (P2-21) to the owner-only **«متقدم» (`AdvancedOwnerScreen`, `lib/ui/admin/advanced_owner_screen.dart`)** screen (alongside App Check status, Web Push VAPID key + live-subscribed queue health via shared `WebPushHealthRows` in `lib/ui/admin/web_push_health.dart`, the **«تنظيف الصور غير المستخدمة»** Owner Orphan Sweep card `MediaSweepCard` in `lib/ui/admin/media_sweep_card.dart` backed by `lib/domain/media_audit.dart`, and the **App install & APK** tab `appInstallDoc`, topped by the read-only **«آخر إصدار التطبيق»** card `_AdminLatestReleaseCard` / `AppLatestReleaseCard` reading live `/app/android/version.json` even if Firestore is loading or errors; `TabBarView` children stay alive via `_KeepAliveTab` so switching tabs preserves unsaved APK edits). `FeaturesEditor` no longer shows Sentry controls or the duplicated assistant switch. Each `AdminScreenHeader` renders `Key('screen-title')` + `Key('screen-help')` (`lib/ui/admin/screen_header.dart`) across all 12 `adminCollections`, owner-only `donationsCollectionDef`, single docs, and custom admin screens.

- **Verse of the day** card (PR #16, ADR-024; since PR #17 it controls the **hero** verse): "Show the verse of the day" switch (same flag as the
  `dailyVerse` section toggle), mode chips "A different verse
  every day" / "A fixed verse I choose"; fixed mode shows the Arabic text (required, ≤500) and reference (≤60) fields, plus optional English text (≤500) and
  English reference (≤60) since ADR-047 →
  `settings/features.dailyVerse`. Saving in daily mode clears the (hidden, unvalidated) fixed-verse fields.
- **Image display** card (PR #15, ADR-023): one dropdown per image collection (avatar / card / banner) →
  `settings/features.imageStyles`; the dropdown shows the built-in default until changed.
- Item forms on image collections have **"Image display (— = section default)"** under the image (`imageStyle`,
  nullable choice); a new document does not write it while unset.

### Season settings («إعدادات المواسم», `ChurchInfoScreen(doc: seasonSettingsDoc)`) → `settings/features` (PR #32, ADR-041)

Top-level keys `venues` and `audiences` (encoded-row lists, ≤ 12 rows each: key, Arabic name, English name; empty =
the defaults). They feed the run-time dropdowns «المكان / القاعة» and «الفئة» of the programme group; removing an in-use key prompts confirmation (`programOptionInUseDialog`) with the count of referencing liturgies (via `AdminLiturgiesScope` / `linkedServices`). The generic form
writes only the keys it changed. Since PR #33 (ADR-042) it also holds «آيات المواسم» `seasonVerses` (≤ 40 rows:
season choice, verse text, reference; since ADR-047 optional English text and English reference, stored as a
`␟textEn␟refEn` tail only when filled — `FieldDef.encodedOptionalTail: 2`).

Since PR #36 (Sentry CHURCH-PORTAL-9) the dashboard keys each `ChurchInfoScreen` by section (`ValueKey('today')`,
`ValueKey('seasonSettings')`, `ValueKey('church')`) and `ChurchInfoScreen.didUpdateWidget` rebuilds the form when the
`DocDef` itself changes, not only its path: «اليوم والبث المباشر» and «إعدادات المواسم» share `settings/features`
with different fields, and a reused `DocEditor` kept Today's per-field state, so opening Season settings next threw
`Null check operator` on `_rows['venues']!`. Guarded by the dashboard Today → Season → Today test in
`test/accessibility_test.dart`.

### Season preparation («تجهيز الموسم», `SeasonPresetScreen`, `lib/ui/admin/season_preset_admin.dart`) (PR #33, ADR-042)

Season dropdown (upcoming first, excluding soft-deleted seasons `!isSoftDeleted(d.data)`; names carry the year — ADR-043, sim B5) → checklist of 7 options (8 with «ثيم الموسم
(ألوان الموقع)», ADR-043: offered only for a season key that brings a theme, ticked by default only while the theme
does not already follow the season) with per-season defaults (`PresetRequest.defaultsFor`), a
live-link field and a Drive-link + button-text fields when ticked → «تطبيق تجهيز الموسم» → confirmation dialog listing
every change → one transaction (`saveDocsFresh`: re-reads `settings/features` + the season and re-plans, so another admin's change meanwhile is kept and a preset applied meanwhile is never overwritten) writing `settings/features` + the season. While a preset is applied the screen shows
it (season, applied / end dates, options) in one of three states (ADR-141): **staged** (`presetStaged` — «التجهيز
مُجهَّز ومُعلَّق», activates automatically at `startsAt`, nothing changes for visitors before then), **running**
(`presetActive`) or **expired** (`presetExpired`, visitors already back to normal) — from `expiredAt(now)` /
`seasonRunningAt(now)`. `_SeasonPresetScreenState` preserves drafts and phase timers across `SeasonsHubScreen` tab switches via `AutomaticKeepAliveClientMixin` and guards unapplied drafts via embedded `UnsavedGuard(handlePop: false)`. When the season's `startsAt` or `endsAt` moved after the apply, «نقل التجهيز إلى التواريخ
الجديدة» (`presetSyncEnd`/`presetDatesChanged`) re-windows the preset via `planSyncDates` (a shortened end only
pulls a staged `liveEndsAt` still equal to the old end in). An expired preset can be replaced directly: the
checklist shows under the applied card, a staged/running preset or the same season still blocks, and
`planApplyOverExpired` restores the old season in the same batch. «استرجاع الإعدادات السابقة» is confirmed and
never recreates a deleted season. Bad links are refused before the dialog. **Night-2 (ADR-141, updated ADR-148):** editing `liveUrl`/`liveEndsAt` in «اليوم والبث المباشر» (`todaySettingsDoc` via `ChurchInfoScreen`) routes `todaySaveWithStagedLiveCleared` through `DocEditor.transformSaveData` before diff confirmation, transform-aware echo detection (`DocEditorState.collectForEcho`, with `sameValue` comparing `DateTime` by instant so `TZDateTime` matches UTC snapshots), and revision capture; appends a localized side-effect diff row via `DocEditor.extraSaveDiffRows` (`todayStagedLiveClearDiffRows`) before `confirmSaveDiff`; prunes `PresetOption.live` in `planClearStagedLive` when both staged live fields are cleared; advances `_shown` on save so consecutive saves never resurrect cleared staged values; and renders a phase-aware `Key('today-staged-live-banner')` banner showing the staged URL and end time in both upcoming and running phases (omitted when expired). In the unified Season Workspace, `ws-restore-preset` uses staged-aware clearing copy (`wsClearStagedPreset`) for staged presets and reserves `presetRestore` for legacy presets. Revert restores both live fields and `seasonPreset`. The assistant form gains «أقصى عدد أسئلة في اليوم أثناء المواسم الاستثنائية» (`perDaySeason`).
**ADR-051:** fasting keys (`fast`, `great_lent`, `apostles`, `kiahk`) tick «إخفاء حجز الأفراح» by default. The live
option shows «ينتهي شريط البث: …» = tonight's last service of the season + 30 min (23:59 when none; the season's first
evening when applied ahead; read from one `liturgies` read when a season is picked) with an edit button (date + time
pickers); `liveEndsAt` gets that value, the auto-revert stays the season end. An additive season shows
«أيام يحل فيها الموسم محل الجدول العادي (الصوم المنقول)» (`replaceWeekdays`, `FieldType.weekdays`: one chip per ISO
weekday `1..7`) and «أيام يحل فيها الموسم محل الجدول العادي (ليلة العيد)» (`replaceDates`, chips «يحل محل الجدول العادي
في:»); both fields appear only while «يستبدل الجدول العادي» is off (`showWhen: MapEntry('replacesRegular', [false])`,
ADR-140). Their long Arabic headings render as a wrapping `Text` above the chip box (with the schema hint under it)
instead of a floating `InputDecorator.labelText`, so they do not clip at 320 px RTL. The assistant form adds
«المواسم الاستثنائية» (`exceptionalSeasons`, `FieldType.choices`: one chip per season key, missing = the defaults ticked).
The season form adds «أيام يحل فيها الموسم محل الجدول العادي (ليلة العيد)» (`replaceDates`, `FieldType.dateList`: date
chips, × to remove, «إضافة تاريخ» opens the date picker, ≤ 10). Season validation (`validateDocument`) rejects
`replaceDates` outside `[startsAt, endsAt]` (`seasonReplaceDateOutsideWindow`) and duplicate active non-deleted keys
(`seasonDuplicateActiveKey`); `overlappingActiveSeasons` displays a non-blocking warning banner in `DocEditor` when
active windows overlap, and changing an existing season's `key` confirms with the count of affected `liturgies` and
offers to move them in one `batchWrite`. The season-key dropdown lists 14 keys (adds صوم الآباء الرسل، النيروز وعيد
الصليب، شهر كيهك، الصوم الكبير المقدس، صوم يونان). For preparing future seasons without publishing them early (ADR-097, #142), the season form adds «إظهار في المواسم القادمة» (`announceUpcoming`, `missingBool: true`, `newBool: false`) and conditional «تاريخ الإعلان المبكر (اختياري)» (`announceFrom`, `showWhen: MapEntry('announceUpcoming', [true])`); `validateDocument` rejects `announceFrom > startsAt` (`announceAfterStart`), duplicating a season forces `announceUpcoming: false` and shifts `announceFrom` +1 year via `shiftCairoYear`, `CollectionListScreen` tags active future unannounced seasons with «مسودة قادمة» / "Draft upcoming", and `ScheduleDatePreviewSheet` still previews them on their target date with a «غير مُعلَن للزوار بعد» / "Not yet announced to visitors" chip. (`validateDocument` skips `replaceDates` validation when `replacesRegular == true` since the field is hidden by `showWhen`). Since ADR-142 the sheet is a full visitor simulator: a 12-hour «الوقت» time button (`Key('preview-pick-time')`) plus quick 06:00/08:00/18:00/23:30 chips drive `simInstant`, and the body renders effective `FeatureSettings` pills, «يُقام الآن»/«التالي» (displaying `formatDate(next.start, arabic: context.isAr)` when `!CairoTime.isSameDay(next.start, data.snapshot.dayStart)`) with `nowParallel`/`nextParallelSameTime`/`nextParallelThen`, seasons in effect with the badge judged at `simInstant`, the day's services (overnight `ongoingFromPreviousDay` tiles marked «بدأ أمس»), and superseded regular services in a collapsed `ExpansionTile` (`Key('preview-suppressed-regular')`). It loads `settings/features` via `watchDoc('settings/features')` (falls back to `const FeatureSettings()`), and every tile is keyed `preview-hit-<id>-<epochMs>`. «اليوم والبث المباشر» → `liveLabelEn` hint: English pages only, blank = "Live now from the
church".

### Programme group on liturgies, meetings and seasons (PR #32, ADR-041)

Collapsible card «البرنامج: المتكلم والمكان والفئة وملف PDF» (`FieldGroup.program`, between basic and details):
speaker, topic, choir (ar/en), venue and audience (dropdowns read from `settings/features` when the editor opens,
defaults otherwise), PDF link (https only; hint explains sharing a Google Drive file as "Anyone with the link"), and
the button text. `collection_list.dart` passes `dynamicChoices` `venues` / `audiences`.

### Today & live stream («اليوم والبث المباشر», `ChurchInfoScreen(doc: todaySettingsDoc)`) → `settings/features` (PR #31, ADR-039/040)

Generic form over the today keys of `settings/features` (writes only changed keys, so it never clobbers the
Sections & home page editor and vice versa): Coptic date strip (every page / Home only / off), start of the
liturgical day (fixed time — default 18:00 — or sunset at the church), the fixed time, Home "Today's event" card,
automatic feast / commemoration (Katameros), church events by date (≤ 20 rows: date, until, from / to, titles,
speaker, topic, note, link), live-stream banner switch, stream link, banner texts, automatic switch-off, and (PR #35,
ADR-044) «إخفاء شارة البث في الرئيسية عند ظهور الشريط» / "Hide the live badge on Home while the banner shows"
(`liveBadgeHideOnHome`, `missingBool`/`newBool` true). PR #38 (ADR-045): «عند عدم وجود حدث: اعرض خدمة اليوم / الليلة من
برنامج الموسم» (`topEventServices`, default on), and three more event columns: «رابط ملف PDF (Google Drive، اختياري)»
(https), «نص زر الملف (عربي / إنجليزي)». The assistant's «أقصى عدد أسئلة في الدقيقة» hint explains it applies with
the daily / season limit. Since PR #35 a non-empty `dayEvents` list is saved in its own
write after the other keys (`separatelySavedKeys`; 20 events plus another Today key exceed the rules' 1,000-expression
budget in one write).

### App & notifications («التطبيق والإشعارات», `AppAndNotificationsScreen`, `lib/ui/admin/notifications_admin.dart`) → `settings/features` & `settings/notifications` (ADR-057, ADR-059; UX rework PR #55)

Two tabs: «الإشعارات» (`NotificationsAdminSection`, kept alive across tab switches) and «تثبيت التطبيق». Outside production (`isProdAdminEnvironment()` in `lib/ui/admin/admin_env_guard.dart`), `/admin` renders a persistent red `NonProdAdminBanner` warning that other screens still write live `asafra-church-portal`, and `NotificationsAdminSection` plus `AdvancedOwnerScreen._saveVapid` show a scoped blocked banner and hard-block `settings/notifications` and all 7 push keys on `settings/features`.
(`ChurchInfoScreen` over `appInstallDoc`). The notifications tab is one list of cards, Arabic first:
1. **Status** — master switch (`push`) with on/off explanation and a «متوقفة» banner; while `_notificationsStream` is in `ConnectionState.waiting` with `!notifSnap.hasData`, `_statusCard` renders a neutral loading indicator (`sender-health-loading`, `nm_senderLoading`, ADR-132) instead of flashing stopped/never-run status; once loaded, sender health from
   `health.lastRunAt` in plain words: ok (≤ 1 h, «آخر فحص منذ …» in Cairo time), late (> 1 h), stopped (> 3 h or
   `status: error`, with `health.lastError` scrubbed via `scrubText`), never run (no stamp — neutral, not red). Since ADR-060: web push subscriber stats from
   `meta/push_topics` (`activeSubscribers`), web reminder planner status from `meta/push_plan` (upcoming reminder topics
   count and next service time in Cairo), and queue rate throttle cap warning banner when meta/push_topics.cronQueue.capReached is true (1,000 web opt-in batch writes/day limit reached). Both `AdvancedOwnerScreen` and `NotificationsAdminSection` (`showTechnical: true`) render these rows via `WebPushHealthRows` (`lib/ui/admin/web_push_health.dart`), which subscribes live to `watchDoc('meta/push_topics')` and `watchDoc('meta/push_plan')` (with 1-minute age recomputation) rather than one-shot `.first` so stale IndexedDB cache emissions are replaced immediately when server snapshots arrive.
2. **Scheduled announcements** (`schedule`, ≤ 20) — numbered 5-step editor: Arabic title + body (both required, as
   the rules and `parseScheduleRow` require), English optional (`draft-english`, collapsed by default — hidden
   alongside the English phone preview option when `settings/features.englishEnabled` is false while preserving
   stored `titleEn`/`bodyEn` values, and auto-revealed + expanded via `ExpansibleController` only if legacy stored
   English text fails validation); «في أقرب وقت» or Cairo date + time
   (default tomorrow 09:00; past times refused; switching to «في أقرب وقت» auto-clears past-time errors); timing and target chips use `context.pal.bar` background for high-contrast visibility; targets «الجميع / تطبيق أندرويد فقط / المتصفح و iPhone فقط»;
   «ماذا يفتح» picker (built-in pages, custom pages/categories, liturgies `lit-`, meetings `meeting-`, today's
   events `day-`, seasons `season-` — one-off reads when the dialog opens; ids the rules reject open the page without
   an `eventKey`) or a custom `/path`; phone preview ar/en; «جرّب على هذا الجهاز». Pure field validation routes
   through `validateScheduledNotificationFields` (`admin_validators.dart`) directly beneath each input
   (`titleAr`, `bodyAr`, `titleEn`, `bodyEn`, `targets`, `link`), while `_saveDraft` handles scheduled-time checks
   (setting the `when` error for past times and checking again after confirmation), auto-expanding `draft-english` if
   needed and scrolling the first error into view (`SingleChildScrollView` + `Column` keeps off-screen keys mounted at
   320 px / 200 %);
   editing clears that field's error while server concurrency/cap conflicts (`nm_errRowGone`, `nm_errAlreadySending`,
   `nm_errFull`) stay in the form-level `draft-error` banner.
   Rows grouped «القادمة» / «السابقة» with icon status chips and a one-line explanation per state; «تعديل» while
   the row has no `status` entry, «أعد الإرسال» (copy, targets narrowed) for partial / error / unconfirmed /
   expired, «حذف» with a confirmation dialog. Saving an announcement that targets everyone (`_draft.targets == 'all'`)
   or is sent soon (`_draft.soon == true`) triggers a named confirmation dialog (`confirmNamedAction`, `confirm_named.dart`)
   matching recipients and timing: send-all soon («هيتبعت لكل المشتركين دلوقتي: {t}», `nm_confirmSendAllSummary`, `nm_sendToAllBtn`),
   targeted soon («هيتبعت ({target}) دلوقتي: {t}», `nm_confirmSendTargetSoonSummary`, `nm_sendNowBtn`), scheduled all
   («هيتبعت لكل المشتركين {when}: {t}», `nm_confirmScheduleAllSummary`, `nm_confirmScheduleBtn`), or scheduled targeted
   («هيتبعت ({target}) {when}: {t}», `nm_confirmScheduleTargetSummary`, `nm_confirmScheduleBtn`), followed by a post-await
   past-time recheck.
   Closing an open draft with unsaved text (`_closeDraft`, `ValueKey('draft-cancel')` / `ValueKey('editor-close')`) prompts
   `confirmDiscardChanges`. Saves go through `saveDocsFresh` (fresh read: an edit is refused once
   the sender has claimed the row; the 20-row cap is checked on the fresh list).
3. **Types offered** — one card per type with a switch (`pushTypes`), icon, description and the delivery channel in
   words; «تعديل الوقت والنص»: time picker (no typed HH:mm), seasons «قبل بدايته بـ» 0–7, templates with
   «أدرج» chips named in Arabic (`placeholderLabel`), live sample (`placeholderSamplesAr/En`), reset with
   confirmation. Announcements have no template (their text is written per announcement). Only modified types are
   stored in `notifyTypes`.
4. **«ذكّرني»** — source switches (`reminderSources`, stored in the fixed order `lit,mtg,day`), 1–4 lead chips
   (inline note on the limit, not a snack bar that would cover the save bar), default lead. Since ADR-060:
   informational notice on web reminder delivery delay («تنبيهات المتصفح تعتمد على جدول الخادم كل ربع ساعة...»)
   recommending 15–30 min lead times.
5. **Sent log** — last 30 entries with Cairo time, kind (announcement / automatic season alert) and a result chip;
   owner-only clear with confirmation.
6. **Technical settings** (collapsed) — VAPID key with where to find it and format validation.
Cards 1, 3, 4, 6 share the bottom bar «لديك تعديلات لم تُحفظ — حفظ الإعدادات / تراجع» (writes only changed push keys to `settings/features` via `saveDocsFresh` with `updatedAt` guard);
loading a snapshot never marks the form dirty, and remote `settings/features` changes while dirty surface the `updatedElsewhere` + `reload` banner.

### Church info (`ChurchInfoScreen`) → `settings/church`
(`ChurchInfoScreen` takes a `DocDef doc` — default `churchInfoDoc` — and an optional `header`; PR #19 reuses it for
`settings/assistant`.)
`DocEditor` over `churchInfoDoc` fields (saving identical flat keys on `settings/church`): basic identity (`nameAr`/`nameEn`, `bishopAr`/`bishopEn`, `addressAr`/`addressEn`, `sample`) stays open at the top (`FieldGroup.basic`), while secondary sections sit in four collapsible `ExpansionTile` cards (`maintainState: true`, PR 3J / P3-30):
- **Location & map (`FieldGroup.location`)**: `transportAr`/`transportEn`, `lat`/`lng` (with degree hints and ranges), `mapsQuery` (with search hint), `mapsUrl`.
- **Contact & links (`FieldGroup.contacts`)**: `phones` (`objectList` ≤ 20 rows), `whatsapp`, `whatsappChannel`, `facebook`, `youtube`, `instagram`.
- **Front banner & verse (`FieldGroup.hero`)**: `verseAr`/`verseEn`, `verseRefAr`/`verseRef`, `heroImageUrl`.
- **History & altars (`FieldGroup.history`)**: `historyAr`/`historyEn` (≤ 8000), `altars` (`objectList`).

Live pills under each group count both non-empty text controllers and non-empty `objectList` rows (`phones`, `altars`). Same "updated elsewhere → reload" banner, and the same own-save rule (no scroll jump to the top after Save, BUG-12). In `alerts`, `priority` (`0–1000`, default `0`) explains in plain words that larger numbers appear first.

### Content lists (`CollectionListScreen`, `collection_list.dart`)
For each `CollectionDef`:
- Live list (`repo.watch(collection)`) filtered by the screen filter (`def.matches`), sorted by `sortAdminDocs`
  (orderable: by `order`; others by `order`/weekday, then start, then id).
- **Search** (all string values + id) and filter chips **all / visible / hidden / unconfirmed**; "showing N of M". On **Priests (`priests`)**, an extra status filter row **«الكل / يخدم / متنيح»** (`priestFilter-all/serving/departed`) lets editors filter serving vs departed fathers; tapping **Add** while filtered to «متنيح» defaults `status: 'departed'`.
- **Open on site** (`Key('admin-openOnSite')`, «عرض بالموقع»): opens `CollectionDef.publicPath` (e.g. `/public-services`,
  `+ ?lang=en` when the dashboard is in English — `publicPathFor`) in a new tab on web (`Uri.base.resolve`), or
  navigates there on mobile.
- Tile: title (`titleKeys`), subtitle (weekday, date, time range, season/stage/category/type/specialty labels,
  ⛔ inactive, start/end), tags *Hidden* / *Unconfirmed* / *Departed*, "updated by … at …". Tapping the row opens `DocEditor`; bottom action bar holds **«عرض بالموقع»** (`ValueKey('openItem-<id>')`, external-link icon `Icons.open_in_new_rounded`) when visible with an available detail page (`itemPublicPathFor` omits empty `facilities` via `facilityHasDetailContent` — PR 7.4), **«تكرار» / «Duplicate»** (`ValueKey('duplicate-<id>')` on `pages`, `liturgies`, `meetings`, `alerts`, `seasons`, `entries`, plus `duplicateEntry-<id>` in `_entryRow`, opening an unsaved hidden/inactive draft via `buildDuplicateDocDefaults` in `admin_validators.dart` with ` (نسخة)` / ` (copy)` and +1 Cairo year date shifting on `seasons`), and a clearly named **«حذف» / «Delete»** button (`ValueKey('delete-<id>')` / `deleteEntry-<id>`) separated vertically from the top-right 👁 visibility toggle across `_tile`, `_categoryTile`, and `_entryRow`. Inside `DocEditor` for `facilities`, when no real content remains after `stripPendingPlaceholders`, an inline live hint (`Key('facility-empty-detail-hint')`) warns that the detail page is hidden from visitors until description, hours, phone, or details are added (`detailsEnabled` also documents this).
- The list `StreamBuilder` is keyed by `ObjectKey(_stream)` (also on Messages and Admins, PR #12): after a backend
  switch the old list is never shown while the new one loads.
- 👁 **hide/show** (`update(visible)`) — only when the collection has a `visible` field (not seasons). All four row
  builders (`_tile`, `_categoryTile`, `_sectionPageRow`, `_entryRow`) share `_visibilityButton` alongside the static
  «ظاهر / مخفي» `_Tag`: all four row builders isolate `_visibilityButton` (and trailing row controls) outside `ListTile`'s
  `InkWell` via `_splitActionRow` anchored at the top-end corner (`CrossAxisAlignment.start`), and tapping replaces the eye
  icon with an inline spinner (`savingVisibility` «جارٍ الحفظ…») inside a fixed `48×48` padded hit target
  (`MaterialTapTargetSize.padded`), disables only that row's visibility toggle button under a composite `'${collection}:${id}'`
  in-flight write lock while an always-active opaque `GestureDetector` absorbs rapid repeat taps during the write (even if a write settles mid-tap or titles wrap
  on narrow viewports) so they cannot fall through to `ListTile.onTap` (tapping the row body still opens `DocEditor`). Because the lock tracks the in-flight Firestore write rather than a fixed cooldown, rapid bursts during a save toggle once while deliberate taps after the write settles (e.g. ~0.6 s later on desktop) count as separate toggles without ever opening `DocEditor`. On failure it
  reverts visual state + shows `saveFailed`, and keeps tooltip/semantics clear («إظهار في الموقع» / «إخفاء من الموقع»).
  List scrollables also apply text-scale- and safe-area-aware bottom padding (`_listBottomPadding`) so the last card's actions stay
  clear of the `+` FAB at 320 px / 342 px / 200 %. `CollectionListScreen` also passes its own inner `ScaffoldMessenger` (`popMessenger`) to
  `DocEditor` so `savedMsg` and `noChanges` queue cleanly when `popOnSave` pops back.
- **Drag to reorder** — or tap **Move up / Move down** on each tile (`ValueKey('moveUp-<id>')`, WCAG 2.5.7) —
  (`reorder(collection, ids, base:)` → `order` = base + 10, 20, 30… in one batch) for orderable collections — facilities,
  activities, priests, saints, milestones — and only when search is empty, filter = all
  and > 1 item. Serving and departed priests never cross-reorder; **departed fathers use base 1000** (`reorderBase(def, status: 'departed')`: 1010, 1020…) and `_reorder` sends only that status group's IDs, so the two groups keep non-colliding `order` ranges inside `priests` (BUG-13, P2-20).
  Liturgies and meetings use the numeric **Order** field instead.
- `DocEditor.save`: when `onSave` fails with a **`TimeoutException`** the images uploaded for the document are
  **kept** — Firestore may still commit the queued write pointing at them; any other error deletes them (BUG-13).
  Note: `AdminRepository.save`/`saveDoc` set no timeout of their own today (the only 15 s timeout is the initial server snapshot read
  in `accessChanges`), so this path applies to a timeout raised by a caller/backend wrapper.
- **Add** (FAB) / tap to **edit** → full-screen `DocEditor`; **delete** in `collection_list.dart` prompts `confirmNamedAction` naming the item (`deleteItemConfirm`: «حذف «{n}»؟ يمكنك التراجع خلال ١٠ ثوانٍ.») across both `_tile` and `_entryRow` (cancelling leaves the item untouched with zero writes) before passing to the shared 10-second reversible soft-delete coordinator (`SoftDeleteUndo` + `PendingDelete`, `pending_delete.dart`). Non-category items register synchronously into
  `SoftDeleteUndo` and immediately write Firestore
  `deletedAt: DateTime.now().toUtc()` (allowed by `meta()` and `optTimestamp(d, 'deletedAt')` in `firestore.rules`,
  serialized per doc via `_inFlightWrites` with monotonic `_gen` guards so rapid consecutive deletes never
  race or fall back to a single-item bar),
  hide immediately from the visible list (`SoftDeleteUndo.isVisible` / `isSoftDeleted`), and show a 10-second `SnackBar`
  right away (`persist: true` driven by `_barTimer`, updating multi-delete text in place via `_barState`
  across 2 → 3+ deletes without `ScaffoldMessenger` queue churn, while leaving any external queued SnackBars untouched)
  on `CollectionListScreen`'s inner `ScaffoldMessenger`.
  While the Undo bar is active, `_UndoClearFabLocation` elevates the `+` FAB with a **48 px** vertical gap above the
  SnackBar and holds that elevated clearance across SnackBar swaps and for a **650 ms** post-close cooldown
  (`_fabCooldownTimer` driven via `onBarChanged(bool)`, paired with a transparent `undo-vacated-tap-shield` over the vacated SnackBar strip) so follow-up taps aimed at the vacated Undo button never hit the FAB or underlying rows to open `DocEditor`
  (verified across desktop, 342 px, and 320 px / 200 %). Both lists and inbox use neutral «تم مسح «{n}»» (`deletedItemUndo`) and
  action «تراجع» (`undo`) or «تراجع عن الكل» (`undoAll`), and renew `deletedAt` + extend local timers via
  `PendingDelete.holdAll` / `releaseHold` (monotonic `_PendingHold.seq`, newest extending hold wins, cancelled anchor timers cleaned up) for earlier pending items whose renewal succeeds (preserving
  remaining original deadlines on failed renewals and updating the active Undo bar if an un-renewed item expires early).
  The soft-deleted document immediately vanishes from
  public collection views (`_docs` and `_col` in `FirestoreRepository`) and sitemap exports (`sitemapContentFromExport`).
  Tapping «تراجع» / «تراجع عن الكل» (`_undoAll`) atomically cancels all pending timers, restores all rows in the UI immediately via optimistic `_restoringIds`, and clears `deletedAt: null` concurrently across the batch after each item's serialized write chain settles (`checkLazyPurge` skips pending, `_restoringIds`, and `_inFlightWrites` docs via `isProtectedFromPurge` so an expired snapshot during restore can never hard-delete an item being undone). When the 10 seconds elapse without undo (or on refresh / navigation away), the deletion does **not** hard-delete: the document stays in the 30-day **«المحذوفات مؤخرًا»** trash (`ListFilter.deleted`) with inline media intact until manual permanent delete (`confirmNamedAction` + `removeOrphanedDocMedia`), restore (`restoreFromTrash`), or automated Cloudflare Worker daily purge (`purgeExpiredTrash`, `deletedAt <= cutoff`, i.e., >= 30 days).
  Pending-deletion items stay in `_lastDocs` until commit so their slugs remain reserved in `takenSlugs`, and scheduling
  deletion captures `repo`, `collection`, `media` and document data in closure. **Page refresh / navigation away (`dispose()`):**
  local timers are cancelled **without** forwarding hard deletes (`repo.delete()`); `beforeunload` is strictly NOT used
  in `PendingDelete` (exclusive to `UnsavedGuard`). Because `deletedAt` was already written at delete time and in-memory
  Undo state resets on reload, refreshing the browser ~2 s after deleting intentionally keeps the item in «المحذوفات مؤخرًا»,
  and expired items (`deletedAt <= cutoff`, >= 30 days) are cleaned up via Worker Cron 4 or `SoftDeleteUndo.checkLazyPurge` (`purgeExpiredSoftDeletes`) when the list is opened. Custom
  categories (`categories`) have no 10 s Undo SnackBar: they require dialog confirmation (`_deleteCategory` / `_bulkDeleteCategories`) and atomically soft-delete the category (`deletedAt`, `visible: false`), hide member entries, and detach section pages, with recovery via «المحذوفات مؤخرًا» (restoring `deletedAt: null, visible: true` on the category while leaving hidden entries and detached pages untouched for safety). A new item saved in several writes keeps the id the first write created (the editor's
  `onSave` remembers it).

| Screen id | Collection | Orderable | Has visible | Has sample | Notes |
|---|---|---|---|---|---|
| alerts | alerts | – | ✔ | – | title, body, active (`newBool: false`), starts/ends (Cairo), priority 0–1000 (open in basic form, not collapsed), link (path or URL) |
| seasons | seasons | – | – | – | key choice, names, starts/ends, active (`newBool: false`) |
| liturgies | liturgies | – (order field) | ✔ | ✔ | needs weekday **or** one-off date; end may be before start (midnight); checkbox «يحل محل قداسات اليوم المعتادة (قداس العيد)» = `replacesDay` (ADR-050); optional `validFrom` («ساري من تاريخ») / `validUntil` («ساري حتى تاريخ») for regular weekly liturgies, hidden & cleared when `seasonKey` or `date` is set; `isExpiredAdminDoc` shows «منتهي» when `validUntil < today` Cairo (ADR-098) |
| meetings | meetings | – (order field) | ✔ | ✔ | stage choice; optional `validFrom` / `validUntil` (`FieldType.date`, validated `validUntil >= validFrom` → `endDateBeforeStart`) with «منتهي» tag when `validUntil < today` Cairo (ADR-098) |
| facilities | facilities | ✔ | ✔ | ✔ | "Public services" |
| activities | activities | ✔ | ✔ | ✔ | category choice |
| priests | priests | ✔ | ✔ | ✔ | unified serving & departed (`status`: `serving`/`departed`, missing = serving; filter chips; separate `0+` / `1000+` order ranges) |
| saints | saints | ✔ | ✔ | – | |
| milestones | milestones | ✔ | ✔ | – | icon choice |
| pages / entries | pages / entries | ✔ | ✔ | ✔ (`entries`) | optional `startsAt` («يظهر من» + helper distinguishing scheduled publish from `visible: false`) / `endsAt` («يختفي بعد», validated `endsAt > startsAt` → `endBeforeStart`); `CollectionListScreen` renders «مجدول» / `Scheduled` (`isScheduledAdminDoc`) and «منتهي» / `Expired` (`isExpiredAdminDoc`) pills across `pages` (`_tile`) and inline `categories` rows (`_entryRow`, `_sectionPageRow`), and checks `emptyCatIds` against `CairoTime.now()` (ADR-099) |

`CollectionDef.publicPath` drives the **Open on site** button.
- **Bulk selection mode (`BulkSelectionBar` / `BulkRowCheckbox`, `AdminSelectionController`, `screen_header.dart`)**: `CollectionListScreen` enters selection mode via the toolbar «تحديد» (`admin-selectMode`) button or row long-press (exits on `Cancel`, `Escape` when idle, or after a successful action; switching to `Deleted` calls `leaveSelection()` while preserving `busy` so `admin-selectMode` and long-press remain blocked until pending batch writes settle), showing 48×48 semantic checkboxes and a pinned selection bar with Select-all (filtered list only), **Show / Hide** (`visible` collections), **Confirm** (`sample: false` where `def.hasSample`), and **Delete** (confirm + `SoftDeleteUndo.deleteBatch` with 10s Undo, or cascade batch on `categories`) — each executing via `batchWriteChunked` (400 ops/WriteBatch).

### Generic form (`DocEditor`, `doc_editor.dart`)
- Field widgets by `FieldType`: text, multiline, integer, decimal, boolean, time (stored 24h `"HH:mm"`, UI labels free of `HH:mm`), weekday, weekdays (chips),
  dateTime / date (Cairo), looseDate, choice (labels via `choiceLabel`/`opt_*`), url, phone, objectList, **image**.
- **Pickers & direct typing (ADR-049, P2-26, PR 6C):** time / date / dateTime fields (top-level and inside rows) allow **direct typing** (`readOnly: false`, `onTap: null`) alongside the clock / calendar suffix (`pick-<key>`; optional fields also `clear-<key>`). `validateFieldValue` and `parseFieldValue` normalize Arabic-Indic digits (`٠٦:٣٠`, `٢٠٢٧-٠١-٠٦ ٢٠:٠٠`) and unpadded hours (`9:00`) via `normalizeDigits` + `parseFieldTime`, reject invalid calendar dates/times (`2027-02-30`, `25:00`), and store canonical 24-hour ASCII `"HH:mm"`, `"YYYY-MM-DD"`, or Cairo-wall-time UTC `DateTime` (`_Row.collect` also canonicalizes encoded row dates/times). `time` = `showTimePicker` in 12-hour AM/PM mode (ص/م in Arabic, `alwaysUse24HourFormat: false`); the field's helper shows the live 12-hour reading (`formatTimeArabic/Latin`, «06:30 م» / "06:30 PM"; date-times also the date); `date` = `showDatePicker` (2000–2100); `dateTime` = date then time. **`looseDate`** (priests' `ordinationDate`, `hegumenDate`, `departedDate`) remains directly editable (`1995`, `YYYY-MM`, `YYYY-MM-DD`) AND provides `_LooseDatePickerDialog`. `DocEditor` hides raw `ID: <docId>` text and shows `'جارٍ الحفظ…'` / `'Saving…'` (`saving`) on `saveButton`, `editor-save-top`, and `UnsavedBar` while a save is pending. Formatters `formatPickedTime/Date/DateTime`, prefill `parseFieldTime/DateTime` in `admin_validators.dart`.
- Validation (`admin_validators.dart` `validateFieldValue`): required, max length (`effectiveMaxLength`), 24h time validation,
  real calendar dates (rejects 2027-02-30), loose dates, numeric ranges (Arabic digits accepted), URLs (`https://…`
  or in-app path where `allowPath`), phones (`^\+?[0-9]{5,15}$` after normalising). Cross-field
  `validateDocument`: `requireAnyOf` (weekday or date → «needWeekdayOrDate»), end after start (except liturgies),
  `endsAt` after `startsAt`.
- New docs write all collected values (+ `newDefaults`); **existing docs write only changed fields**
  (`changedFields`, deep compare) via `saveFresh` (`saveDocsFresh` transaction checking `updatedAt`, throwing `StaleDocumentException` -> `staleDocError` if another admin modified or deleted the doc) while watching the live doc (`watchDoc`) to show the `updatedElsewhere` + `reload` banner when dirty — never overwriting another admin's concurrent edits.
- **Hidden EN drafts exclusion (PR 3G, P2-27b):** When `englishEnabled` is false, `DocEditor.collect` preserves `_initialValues[f.key]` for top-level English fields (`f.lang == 'en'`) and `_Row.collect` preserves `initial[f.key]` for object-list rows, so typed or pre-existing English drafts in hidden fields are excluded from the collected payload and never overwrite stored data or trigger validation errors.
- **Top-of-form layout, Field groups & Advanced options (PR #12, PR 3F / P2-24):** `FieldDef.group` — `basic` fields stay open at the top, and on item/service collections (`priests`, `meetings`, `facilities`, `activities`, `categories`) cover `image` and primary phone (`contactPhone` / `phone`) sit open at the top of `basic` (`saints` and `milestones` keep `_plainContactsGroup`). Secondary fields (English names/descriptions, `order`, `slug`, secondary links, `imageStyle`) carry `advanced: true` and sit in the collapsed **«خيارات متقدمة» (`advancedGroup`)** card (`maintainState: true`); on Save, `_openInvalidGroups()` expands any closed `FieldGroup` or `advancedGroup` containing an invalid field before `_formKey.currentState!.validate()`. On the 6 detail collections
  `details` (**«صفحة التفاصيل والحقول الإضافية»**: «إظهار صفحة التفاصيل / Show the detail page» switch — **on by default** since PR #14 (missing field = on, new items saved with `true`; hint explains that tapping the card opens the full page and that switching it off hides the page and the «التفاصيل» link), details AR/EN ≤ 10,000, up to
  15 *extra fields* rows title AR / title EN ≤ 150 — a title in **either** language is required, checked per row
  by `FieldDef.rowRequireAnyOf` + `validateRowAnyOf` («أدخل عنوانًا بالعربية أو بالإنجليزية», like rules'
  `validExtraField`) — / value AR/EN ≤ 2000), `media` (**«معرض الصور الإضافية»**: `showDetailImages`, `gallery`) and `contacts` (**«التواصل والروابط»**: `showContacts`,
  `showSocials`, WhatsApp, WhatsApp group/channel, Facebook, YouTube, Instagram, external link `externalUrl`/`link`, button text AR/EN ≤ 80 and how-to-contact notes AR/EN ≤ 500) are `ExpansionTile` cards (`ValueKey('group-<g>')`,
  `maintainState: true` so collapsed fields still validate and save) with live pills («مفعّل / Enabled», «3 حقول /
  3 fields», «4 صور / 4 photos», «2 مُعبّأ / 2 filled»). Save with an invalid field in a closed card opens that card.
  Liturgies, seasons and alerts keep their basic layout (with English/`order`/secondary fields under «خيارات متقدمة», and a clear helper on `alerts.priority`), while `churchInfoDoc` splits its secondary fields across four collapsible cards (`location`, `contacts`, `hero`, `history`).
- **Split saves (PR #12, `splitSavePayload`):** the editor writes everything else first (it creates a new doc), then
  a non-empty `gallery`, then non-empty `extraFields` — one write with both full lists exceeds the rules' 1,000-
  expression cap. If a later write fails, the earlier ones stay saved, the form stays dirty and a retry sends only
  the rest; uploads that no saved write references are deleted (not on a timeout, BUG-13).
  Orphaned inline images (a replaced/removed cover or gallery photo) are measured from the values before the
  save's **first** attempt (`_saveBaseline`, cleared on success), so a cover replaced by a partly failed attempt
  is still deleted after the retry completes.
- Choice / weekday dropdowns are `isExpanded` (long labels ellipsize at 320 px / 200 %); object-list row actions
  (move up/down, remove) are a `Wrap`.
- **Collapsible object-list rows (`FieldDef.collapsibleRows`, PR #83 ADR-073):** On fields with `collapsibleRows: true`
  (used on `pages.blocks` «محتوى الصفحة (حتى 20 فقرة)»), rows render as compact single-open collapsible cards with
  snippet previews formatted via `blockSnippetSummary` (prefixed with `'· '`, reads first non-empty among `textAr`, `textEn`, `account`, `instapay`, `wallet`, `url`; for `BlockTypes.list`, displays the first non-empty Arabic item plus `(+N)` with localized digits when more items exist; for `BlockTypes.details`, displays first non-empty among AR summary, EN summary, AR body, EN body; suppresses snippet when an image has a URL but no caption, or displays `context.tr('emptyBlockSnippet')` / `(فاضي)` when empty, truncated to 40 characters). Tapping expand/collapse («توسيع الفقرة» / «طي الفقرة», `expandBlock` /
  `collapseBlock`) toggles `_expandedRow[f.key]`. Adding a row (`+ إضافة`) automatically expands the new block. The ready
  donation template automatically opens on the empty donation details row. When validation fails, clicking an error entry in
  `editor-error-summary` (`_jumpToError`) detects if the invalid field is within a collapsed row, expands that row automatically,
  scrolls it into view, and sets focus.
- **Featured pages hint & category preservation across placements (`admin_schema.dart`, `DocEditor.collect`, PR #83 ADR-073):**
  The `featured` switch hint is explicitly «هتظهر في «صفحات مميزة» في الرئيسية مهما كان مكانها» (`hintEn`: 'Appears in "Featured pages" on Home regardless of its placement'). When saving a custom page
  whose `placement` is `'link'` or `'nav'` (where `categoryId` is hidden by `showWhen`), `DocEditor.collect` preserves
  `_values['categoryId']` rather than blanking it. Switching `placement` back to `'section'` restores the previously
  chosen section without re-selection, while public filtering (`sectionPages`) still strictly requires `placement == 'section'`.
- **Unsaved custom page preview (`DocEditor`, `PagePreviewScreen`, `page_preview.dart`, Phase 4 PR3 / ADR-076):**
  When editing a custom page (`def.name == 'pages'` and `popOnSave`), `DocEditor` exposes **«معاينة»** / **Preview** (`Key('editor-preview-top')` in the `AppBar` — collapsing to an `IconButton` below `480 px` — and `Key('editor-preview')` beside `Key('editor-save')` in a `Wrap`). Tapping it collects live form state (`collect()`) plus `_pending['image']?.bytes` and pushes fullscreen `PagePreviewScreen` with **0 Firestore saves and 0 media uploads**, preserving `_dirty` and all unsaved edits:
  - Admin chrome stays in the admin UI language: sticky banner `Key('preview-unsaved-banner')` showing **«معاينة، مش محفوظة»** / `Preview — not saved`, plus **«مخفية عن الزوار»** (`Key('preview-hidden-badge')`) when `visible == false`.
  - When `englishEnabled` is true, an `AppBar` toggle (`Key('preview-lang-toggle')`) switches the preview header & article (`Directionality` + `Localizations.override`) between Arabic RTL and English LTR; when `englishEnabled` is false, the toggle is hidden and preview renders Arabic RTL.
  - Renders the golden-hour header (`HeroStage(motion: false, tint: false, rays: 1)` + `TextScrim` + `PosterHeading` + `TitleRibbon`, falling back to `previewUntitled` «صفحة بدون عنوان» when both titles are empty), pending cover bytes (`Key('pagePreviewPendingHero')`, cleared when switching to URL or removing cover) or saved `inline`/`url` covers via `FittedCover` (`Key('pageHero')` wrapped in `ProviderScope`), and visible `PageBlockView`s (or `Key('preview-empty-content')` «مفيش فقرات في الصفحة دي لسه» when `visibleBlocks.isEmpty`).
  - Tapping any `button` or `link` block invokes `PageBlockView.onLinkTap` to show a non-navigating SnackBar (`previewLinkDisabled`: «الرابط في المعاينة معطّل: {url}») on a preview-local `ScaffoldMessenger` so active soft-delete Undo SnackBars on `CollectionListScreen` remain undisturbed.
- **In-editor initial notice banner (`DocEditor.initialNotice`, Phase 4 PR3 / ADR-076):**
  Optional dismissible info banner (`Key('editor-initial-notice')`, close `Key('editor-initial-notice-dismiss')`) at the top of `DocEditor`, used by page duplication when an uploaded cover image was omitted so active soft-delete Undo SnackBars on `CollectionListScreen` are never clobbered.
- **Cover-image link validation & placement hints (Phase 4 PR1, ADR-074):** a stored cover image whose link is not a usable https image link is never dropped silently: `DocEditor` keeps the raw map (`_initValue` / `_collectImage`), `validateDocument` returns `invalidCoverImage` («لينك الصورة مش صالح — صلّح اللينك أو امسح الصورة.»), the save is blocked, and the error-summary entry scrolls to the image field, where the bad link is offered back for editing and «إزالة الصورة» is available. Uploading a replacement image from the device also unblocks the save (the staged upload in `_pending` replaces the stored link; CodeRabbit + Sentry review on PR #86). No migration: an old doc keeps its data until the admin fixes or removes the image. The `placement` dropdown shows a one-line hint under each option (`opt_placement_<option>_hint` in `admin_strings.dart`): «لينك بس» / «الصفحة ليها لينك، ومش ظاهرة في القوايم.»، «في القايمة» / «تظهر في قايمة الموقع.»، «جوه قسم» / «تظهر جوه قسم تختاره.».
- Every save stamps `updatedAt` (server time) and `updatedBy` (email) via `AdminRepository._stamp`.
- Boolean defaults: `missingBool` (value assumed when an existing doc lacks the field, e.g. `visible` = true,
  departed `active` = true) vs `newBool` (value for new docs, e.g. `sample` = false).

### Optional image field (`FieldType.image`, PR #5)
On priests, departed fathers, saints, milestones, activities, alerts and seasons — and since PR #12 meetings, facilities
and facilities (in the *Photos & gallery* card on the 7 detail collections) — the form has **«الصورة (اختياري) /
Image (optional)»** with a 96 px preview and:
- **Upload image** (رفع صورة): opens the device gallery/file picker (`image_picker`). The file is resized and
  compressed **in the browser/app before anything is stored** (`prepareUpload`, `lib/data/image_processing.dart`):
  long edge ≤ **800 px** (640 px second pass), quality 0.8 → 0.5 until ≤ **~250 KB**; web encodes WebP via canvas
  (JPEG where WebP is unsupported), Android uses the Dart `image` package (JPEG). Files > 25 MB are refused before
  decoding; results still > **700 KB** are refused («الصورة كبيرة جدًا…»). The preview says "uploaded when you
  save" — the `media/{id}` doc is written **only when you press Save**, then the item gets
  `image = {source: inline, mediaId, alt, w, h}`. If the save fails, the uploaded media doc is deleted again (except
  on a `TimeoutException`, see above) and the picked image stays so you can retry.
- **Choose existing** («من المكتبة», `Key('imageLibraryBtn')`, ADR-100): opens `MediaPickerDialog` (`lib/ui/admin/media_picker_dialog.dart`), paginated at 12 photos (`listPage(limit: 12)` ordered by `createdAt` desc + «تحميل المزيد»), hydrating `MediaCache`, displaying dimensions (`w × h`), KB size, upload date, and usage pill («مستخدمة في N عنصر» or «صورة قديمة»). Selecting a photo reuses the existing `mediaId` without re-uploading and calls `addRef(mediaId, '<col>/<docId>')` on save.
- **Image link** (رابط صورة): paste an **https://** image URL (validated: https, host, no spaces, ≤ 500) →
  `{source: url, url}`.
- **Remove image** (إزالة الصورة): saves `image: null`; the card goes back to its icon.
- **Image description** (alt, ≤ 300) for screen readers (defaults to the item's name on the site).
- Replacing or removing an inline image, or permanently deleting an item from trash (`pending_delete.dart`), calls
  `releaseDocMediaRef(mid, '<col>/<docId>')` (ADR-100): if `media/{mid}` has an explicit `refs` list, removes the doc ref and deletes `media/{mid}` **only** if `refs` becomes empty and `admin_revisions/{col}__{docId}` does not reference it; legacy `media/{mid}` docs without `refs` are never auto-deleted on single-doc edits/deletes.
- **Owner Orphan Sweep** («تنظيف الصور غير المستخدمة» in `AdvancedOwnerScreen` / `MediaSweepCard`, ADR-100): «فحص الصور» scans all 11 `allMediaContentCollections` (including `donations` and 30-day trash) + `admin_revisions` + `media/` in pages of 20, skips uploads < 15 minutes old («حماية الصور المرفوعة حديثًا»), and displays total/referenced/orphan counts, reclaimable KB/MB, and orphan thumbnails. After a scan completes, selection (`_selectedIds`) starts empty so «حذف الصور غير المستخدمة» (`adv-media-delete` / `adv_sweepDeleteSelected`) stays disabled until the owner opts in via per-item checkboxes (`adv-orphan-check-<id>`), «تحديد الكل» (`adv-media-select-all`), or tapping an orphan thumbnail/preview button (`adv-orphan-preview-<id>`) to open `MediaOrphanPreviewDialog` (`1.0x–4.0x` zoom with `adv_sweepPreviewSelect` / `adv_sweepPreviewKeep`). Deletion (`confirmNamedAction` + chunk-20 delete passing explicit `committedRefsComplete: true` on `FirestoreMediaRepository`) operates strictly on the selected orphans (`_selectedOrphans`); scan failures still fail closed (clearing stale results and disabling destructive buttons), and «تحديث روابط الصور» backfills `refs` on legacy live `media/` docs without emitting `'admin_revisions/...'` entries.
- Upload is disabled when the backend has no `MediaRepository` (URL still works). Switch all images off/on in
  **Sections & home page → «الصور» / Images**.
- **BR-11 / FR-E-04:** on meetings (Sunday school, `/church-education`) the cover image and the gallery show a red
  warning «خصوصية الأطفال: يُحظر رفع صور واضحة للأطفال أو القُصَّر في مدارس الأحد» / "Children's privacy: never
  upload identifiable photos of minors in Sunday School" (`ValueKey('fieldHint-<key>')`).

### Gallery (`FieldType.imageList`, PR #12)
`gallery` on the 7 detail collections: up to **8** photos, each with a preview, alt text (≤ 300), **Move earlier /
Move later** and **Remove**; **Upload photo** (same resize/compress pipeline, stored only on Save), **Choose existing** («من المكتبة», `Key('galleryLibraryBtn')`), and **Add image
link** (https). "n of 8" counter; add buttons disable at 8. On Save pending photos are uploaded, reused photos call `addRef`, the list is
written in its own update, and removed or replaced inline photos call `releaseDocMediaRef` (so a photo moved
between the cover and the gallery, shared by another document, or kept by `admin_revisions` is preserved). Photos show on the item's detail page (since PR #13) when `showDetailImages`
and the Images section are on.

### Contact messages (`MessagesScreen`) → `contact_messages`
(PR #12: the name/time header and the action row wrap at 320 px / 200 %.)
Bounded live feeds (`MessagesFeed`, ADR-160): a dedicated `watchOpenMessages(limit: 100)` stream (`deletedAt == null`, `status in ['new', 'contacted']`, `createdAt desc`, expanding by 100 via `loadMoreOpen()`) drives `nav-messages-badge` (showing `100+` when capped), `OverviewScreen`, per-category open counters, and the default `Needs reply` tab; a separate non-deleted `watchLatest('contact_messages', limit: 50)` stream (`deletedAt == null`, `createdAt desc`, expanding by 50 via «تحميل المزيد» / `messages-load-more`) drives the `Handled` and `All` tabs so 30-day soft-deleted items never displace active messages; both are shared via `MessagesFeedScope`. Client-side search box (`messages-search`, `messageMatchesQuery`) filters loaded messages by name, `normalizeDigits`-normalized phone, message text, notes, type/subtype, and dates (`preferredDate` / Cairo `createdAt`). PR #18 (ADR-028): **box chips** (`box-<id>`) — All, one per contact type of
`settings/contact` (code defaults when missing; open count in brackets), **Anonymous box** (`inboxBoxOf`:
`anonymous: true`), and "Other / deleted type" when a message's slot no longer exists; messages without a category
are general inquiries (c1). Status chips **«محتاجة رد» / Needs reply** (default, `status == new`) / **«تمت متابعتها» / Handled** / **«الكل» / All**. Each card: name (or
«مُرسِل مجهول»), time, type / occasion / 📅 date chips, message, phone call (`msgCall-<id>`), WhatsApp (`msgWhatsApp-<id>`, shown only when `usableWhatsappLink(phone)` returns a valid `wa.me` mobile link — never for missing, malformed, or landline numbers; opens `wa.me/.../?text=...` via `openInboxWhatsAppReply` in `lib/ui/admin/inbox_whatsapp_launcher.dart` prefilled by `buildInboxWhatsAppReplyText` in `lib/domain/inbox_whatsapp_reply.dart` with a context-aware Arabic reply, falling back to clipboard copy on blocked/failed launch via `waLaunchBlockedCopied`/`waReplyLaunchCopyFailed` and also copying the reply on `kIsWeb` when `launchUrl` returns `true` so popup-blocked tabs keep the message via `waReplyWebCopied`/`waReplyWebCopyFailed`), email (`mailto:`), internal notes.
Bookings get a **status dropdown** new → contacted → confirmed / declined (`bookingStatus-<id>`); other open messages
get one-tap **«تمّت» / Done** (`msgToggleStatus-<id>`, immediately removing the message from the default «محتاجة رد» filter). For handled non-booking messages, **«إعادة كجديدة» / Mark new** (`msgMarkNew-<id>`) sits inside an overflow dialog (`IconButton` `ValueKey('msgMore-<id>')` → `SimpleDialogOption` `ValueKey('msgMarkNew-<id>')`, label wrapped in `Flexible`) away from «تمّت» and the red Delete icon (`delete`). **Notes** (`notes-<id>`, `_NotesDialog`, ≤ 2000 → `adminNotes`), copy, and **delete** with `confirmNamedAction` confirmation and 10-second batched soft-delete undo (`SoftDeleteUndo` in `pending_delete.dart` with `removeMedia: false`, SnackBar «تم مسح «{n}» · تراجع» (`deletedItemUndo`) for single item or «تم مسح {n} عناصر (آخرهم «{last}») · تراجع عن الكل» (`deletedItemMultiUndo` / `undoAll`) for consecutive deletes, preserving queued non-undo SnackBars on the enclosing messenger, and automatic lazy purge via `checkLazyPurge` on screen open).
The overview's "new messages" counts `status == new`. **Bulk selection mode** (`messages-selectMode` or card long-press; exits on `Cancel`, `Escape` when idle, or success, and calls `leaveSelection()` when switching to `Deleted` while keeping `busy` and `isBlocked` active so `messages-selectMode` and long-press stay blocked until pending writes settle) adds 48×48 checkboxes, filtered-list Select-all, **Done** (`bulk-mark-handled` → `status: 'handled'`), and **Delete** (`SoftDeleteUndo.deleteBatch` with 10s Undo) via `batchWriteChunked` (400 ops/WriteBatch).

### Contact form types (`ContactCategoriesScreen`, `contact_admin.dart`) → `settings/contact` (PR #18, PR 3J / P3-31)
Cards per type (code defaults until saved): Arabic / English name, behaviour (general / booking / complaint /
suggestion), shown on the form, allow anonymous (complaint / suggestion only), booking occasions (Arabic /
English rows, ≤ 8, keys kept stable — `newSubtypeKey`), move up / down, remove (at least one stays, confirmed via
`confirmNamedAction` naming the category or «نوع بدون اسم» / "Unnamed type", explicitly warning that existing messages move to «أخرى / نوع محذوف» / "Other / deleted type" and are not deleted; deletion removes safely by stable slot identifier to prevent RangeError during concurrent updates, PR 3J / P3-31), **Add a
message type** (≤ 12; since PR #19 a fresh stable id from `ContactSettings.newId`, never an id removed in the
editor — `_retired` — so old messages of a deleted type are never re-labelled). Any edit sets dirty state, reveals the
sticky `UnsavedBar` (`unsaved-bar-save` / `unsaved-bar-cancel`), and shows the `saveContactCats` primary-highlighted FAB.
**Save** writes the `categories` map via `saveDocsFresh` checking `updatedAt` (`StaleDocumentException` if modified elsewhere), one string per id, `order` renumbered 10, 20…; remote edits while dirty show the `updatedElsewhere` + `reload` banner.

### AI assistant (`AssistantAdminScreen`, `assistant_admin.dart`) → `settings/assistant` (PR #19, ADR-029)
Top card `AssistantSwitches`: **"Ask the church" section shown** (`assistantSectionSwitch`, a field-path `update` of
`settings/features` `sections.assistant` only — a stale map never reverts another admin's section change; `saveDoc`
only when the doc does not exist) and **Enable the AI assistant**
(`assistantEnabledSwitch`, writes `settings/church.assistantEnabled` alone); on stream error it renders `assistantSwitchesError` with `formatAdminError` and `assistantSwitchesRetry` instead of default switch states. Visitors see the assistant only when
both are on (and App Check is active); a note names the default model. Below it the generic settings form
(`ChurchInfoScreen` with `doc: assistantSettingsDoc`, same reload banner / own-save rules): Model (text,
`FieldDef.pattern` = the rules' model regex → `invalid`), Persona & style instructions, Allowed topics (one per
line), Refusal message ar/en, Welcome text ar/en, **Show suggested questions** switch (default off) + Suggested
questions ar/en (one per line, up to 3), **Sources for faith questions** (domains, default st-takla.org), **Reply for
faith questions not in the data** ar/en, **Mention unconfirmed flags** switch (default off; switches use
`newBool: false`) (PR #21, ADR-030/031), Max question length (50–1000), Max questions per minute (1–20), **Max
questions per device per day** (1–100, default 3; replaced "per visit"). Blank = default (hints say which).

### Custom sections, items and pages (PR #18, ADR-027)
Generic `CollectionListScreen`s for `categories` (note above the list: built-ins are switched in Sections & home
page and renamed in Page headers), `entries` and `pages`. In `categories`, `CollectionListScreen` streams both `entries` and
`pages` (`_entriesStream`, `_pagesStream`). Emptiness logic is unified via `isCategoryNonEmpty` (`custom_content.dart`) shared
by both visitor nav (`publicNonEmptyCategories`) and Admin `CollectionListScreen` (`categories`), displaying a badge tag
**«فاضي، مش ظاهر للزوار»** (`context.tr('emptyHiddenFromVisitors')`) on categories with 0 visible entries and 0 visible section pages,
clarifying why it is omitted from visitor navigation. Admin `CollectionListScreen` (`categories`) now lists linked section pages
(`placement == 'section'`, `_sectionPageRow` with `pageTag` «صفحة» / `'Page'`, visibility badge/toggle, and tap-to-edit)
alongside entries within the category card, and only shows `'sectionEmptyItems'` («مفيش عناصر في القسم ده لسه») when BOTH
entries and section pages are empty. Creating a new category from scratch (`CollectionListScreen(categories)` -> Add FAB -> fill Arabic name -> Save) sets default values (`order: null`, `nameEn: ''`, `introAr: ''`, `introEn: ''`, `icon: 'star'`, `showInNav: true`, `visible: true`, `slug`, `updatedAt`, `updatedBy`), verified in Firestore rules emulator (`tool/rules_test`) and Flutter widget tests across both `englishEnabled: false` and `true`. Full empty vs. linked lifecycle is verified end-to-end: newly created empty categories are hidden from visitor navigation, render `EmptyState` at `/section/<slug>`, and show the «فاضي، مش ظاهر للزوار» badge in admin; linking a visible section page (`placement == 'section'`) immediately exposes the category in visitor menus, renders `CustomPageCard` with `CardCover`, and removes the admin badge; unlinking or hiding the page reverts back to the empty state. Editor helpers (`DocEditor`): `FieldDef.slug`
(`invalidSlug`, and `slugTaken` checked via `collectTakenSlugs` against the other non-soft-deleted or locally pending-delete docs of the list — including hidden docs and trimmed slugs; in `categories`, `_CollectionListScreenState` caches the live `pages` snapshot in `_lastPages` and clears `_lastDocs`/`_lastPages` in `didUpdateWidget`, so `_openEditor` reuses `_lastPages` for `takenSlugs` and `linkTargets` without a redundant `pages` read that could fail or miss hidden slugs), `FieldDef.dynamicOptions: 'categories'` (the
entry's section dropdown, loaded when the editor opens — on `pages` only, `BuiltInSections.all` is prepended before
custom categories so custom pages can link to built-in sections `builtin_<key>` without touching `entries` or fetching
`categories/builtin_*` docs, ADR-075; a deleted category shows «قسم محذوف أو غير محدد»). In `CollectionListScreen` (`categories`),
built-in sections with linked `placement == 'section'` pages render a tile (`ValueKey('builtin_<key>')`) with badge
**«قسم أساسي»** (`builtInSectionTag`), listing the linked page rows (`_sectionPageRow` with «صفحة» badge, visibility
toggle, **«تكرار»** `ValueKey('duplicateSectionPage-<id>')` `48x48` icon button, and tap-to-edit) and «عرض بالموقع» (`openItem-builtin_<key>`), with no delete or add-item button. Custom category tiles list the same `_sectionPageRow` controls, and the `pages` list tile footer includes **«تكرار»** (`ValueKey('duplicate-<id>')`).
- **Duplicate custom page (`_duplicatePage`, `buildDuplicatePageDefaults` in `admin_validators.dart`, Phase 4 PR3 / ADR-076):**
  Tapping «تكرار» opens a **new unsaved draft** in `DocEditor` (`data: null`, `titleOverride: 'تكرار — ...'`) with zero immediate Firestore writes (cancelling creates nothing; saving immediately with zero further edits creates a new `pages` doc). `buildDuplicatePageDefaults` forces `visible: false` and `featured: false`, prefixes «نسخة من » / `Copy of ` without double-prefixing (leaving blank `titleEn` empty and clamping at 200 chars), preserves `placement`/`categoryId`/`order` and deep-copied `blocks`, strips `updatedAt`/`updatedBy`/`deletedAt`, generates a unique valid `<= 60`-char slug (`-copy`, `-copy-2`, … without `-copy-copy`, trimming trailing hyphens, reserving active, hidden, and locally pending-delete slugs via `collectTakenSlugs`), copies external `url` cover images safely, and drops owned `inline`/`storage` covers (`droppedOwnedImage: true`) surfacing `duplicateDroppedImage` («اتنسخت الصفحة من غير صورة الغلاف المرفوعة، ارفع صورة جديدة لو عايز.») via `DocEditor(initialNotice: ...)` so active soft-delete Undo SnackBars remain intact. `_openingEditor` guards `_duplicatePage` and `_openEditor` against async double-tap route stacking.
`FieldDef.linkPicker` («اختيار صفحة…» on alert / entry / block links: custom pages, custom categories, built-in
routes — excluding soft-deleted docs, hidden ones tagged), page `blocks` as an `objectList` with `encodedRows` (one string per row) and
`showWhen` (only the fields of the row's block type). For `BlockTypes.list` («قائمة», `opt_list`, Phase 4 PR 4A / ADR-079), `DocEditor` delegates to `ListBlockEditor` / `ListItemDraft` in `lib/ui/admin/block_editors.dart` (isolated in the deferred `/admin` bundle): renders style chips «شكل القائمة» (`listStyleLabel`: «نقاط» `opt_listStyle_bullet` / «مرقّمة» `opt_listStyle_numbered`), «عناصر القائمة» (`listItemsLabel`) counter up to 20 (`listBlockMaxItems`), «إضافة عنصر» (`addListItem`, auto-focusing the new Arabic item; seeding 1 item when switching an empty block to `list`), per-item «العنصر (عربي)» (`listItemArLabel`) and «العنصر (إنجليزي)» (`listItemEnLabel`, ≤ 200 chars), and «لأعلى» (`moveUp`) / «لأسفل» (`moveDown`) / «إزالة» (`remove`) controls. When `englishEnabled` is `false`, `ListItemDraft.initialEn` stays paired with its Arabic item across edits, reorders, and removals. Shared `validateListBlock` in `admin_validators.dart` (`blockListEmpty`, `blockListItemRequired`, `blockListTooMany`, `blockListItemTooLong`) feeds both `validateDocument` and `DocEditor._collectErrors` + `_focusErrorEntry` auto-expansion, and `BlockTypes.list` integrates with live unsaved `PagePreviewScreen` and `Duplicate` (`buildDuplicatePageDefaults`). For `BlockTypes.details` («تفاصيل قابلة للفتح», `opt_details`, Phase 4 PR 4B / ADR-080), `DocEditor` delegates to `DetailsBlockEditor` / `DetailsDraft` in `lib/ui/admin/block_editors.dart`: renders `detailsHint`, required «العنوان الظاهر (عربي)» (`detailsSummaryArLabel`, ≤ 200 chars), optional «العنوان الظاهر (إنجليزي)» (`detailsSummaryEnLabel`, ≤ 200 chars), required «التفاصيل (عربي)» (`detailsBodyArLabel`, ≤ 3,500 chars), and optional «التفاصيل (إنجليزي)» (`detailsBodyEnLabel`, ≤ 3,500 chars), preserving stored `initialSummaryEn`/`initialBodyEn` when `englishEnabled: false`; shared `validateDetailsBlock` (`blockDetailsSummaryRequired`, `blockDetailsSummaryTooLong`, `blockDetailsBodyRequired`, `blockDetailsBodyTooLong`) feeds `validateDocument` and `DocEditor._collectErrors` (banner entries formatted via `detailsErrorSummaryLabel`: «بلوك {n} (تفاصيل) — {field}»); both `save()` failure and tapping a banner entry auto-expand the broken collapsed row via `_focusErrorEntry`, scroll to it, and focus the offending field, and `details` integrates with live `PagePreviewScreen` and `Duplicate`. `validateDocument` also rejects an image block without an https
link, and rejects empty heading blocks (`BlockTypes.heading`) without Arabic text via `validateHeadingBlock`. **Deleting a category** (`_deleteCategory`): counts entries and section-placed custom pages (`placement == 'section'`, `categoryId`), lists the linked pages in the confirmation dialog, then atomically hides visible entries (`visible: false`), detaches those pages (`placement: 'link'`, `categoryId: ''`), and deletes the category in one `AdminBackend.batchWrite` (`WriteBatch`). "Open on site" for a category / page row opens its slug route.

### Admins (`AdminsScreen`, owners only) → `admins`
List with role dropdown (owner/editor, confirmed via `confirmNamedAction` naming the admin and target role) and remove button — disabled for yourself ("(you)"). Removing an admin
prompts with named confirmation (`confirmNamedAction`, displaying the admin's email and alert-styled «إزالة المشرف»).
Since PR #12 they wrap
under the UID (the role menu ellipsizes) so nothing overflows at 320 px / 200 %. **Add admin** dialog: UID
(validated after `stripBidiMarks` by `isValidAdminUid`: 1–128 chars, no `/`), email, role. The Firebase Auth user must still be created first in Firebase Console → Authentication → Users (or via the Seed workflow); once created, the servant can sign in at `/admin` and tap «نسخ كود حسابي» (`copyMyAccountCode` in `AdminAccessDeniedCard`) to send their account code (`adminAccountId`) to an owner (or the owner can copy the UID directly from Firebase Console → Authentication → Users, matching `adminsHelp` / `uidHelp`). Since PR #10
`setAdmin` stamps `admins/{uid}` with `updatedAt`/`updatedBy` (`_stamp`), like every other admin write.

## Safe actions & unsaved edits architecture (PR 3A)

Implemented in Stage 1 of the admin panel simplification (PR 3A, items 6, 7, 8, 11):

### Named confirmation dialog (`confirmNamedAction`, `confirm_named.dart`)
Standard modal dialog replacing vague confirmation prompts by explicitly naming the target action or item in its summary text:
- **Collection items & custom-category sub-entries:** deleting any non-category item in `CollectionListScreen` (`_tile` and `_entryRow`) names the item via `deleteItemConfirm` («حذف «{n}»؟ يمكنك التراجع خلال ٣٠ يومًا من «المحذوفات مؤخرًا» (أو فورًا خلال ١٠ ثوانٍ).») with alert-styled «حذف» button (`destructive: true`) before triggering the 10-second `SoftDeleteUndo` flow; cancelling performs 0 writes.
- **Push broadcast:** sending a draft announcement to «الجميع» (`_draft.targets == 'all'`) or «في أقرب وقت» (`_draft.soon == true`) in `notifications_admin.dart` prompts with summary «هيتبعت لكل المشتركين دلوقتي: {t}» (`nm_confirmSendAllSummary`) and confirm action «ابعت للكل» (`nm_sendToAllBtn`).
- **Messages delete:** deleting a visitor message in `MessagesScreen` names the sender (or «مُرسِل مجهول») with alert-styled «حذف» button (`destructive: true`).
- **Admins remove:** removing an administrator in `AdminsScreen` names the admin's email with alert-styled «إزالة المشرف».

### Unsaved changes protection (`UnsavedGuard`, `unsaved_guard.dart`)
Guards uncommitted edits across all administrative exit vectors:
- **Dialog:** `confirmDiscardChanges` prompts «لديك تعديلات غير محفوظة. هل تريد تجاهلها؟» (`discardChanges`) with primary `FilledButton` «متابعة التعديل» (`discard-keep`, returns false) and `TextButton` «تجاهل» (`discard-confirm`, returns true).
- **In-app navigation:** `UnsavedGuard` wraps forms in a `PopScope(canPop: !handlePop || !dirty)`. Embedded tabs (`_open`, `_handleNavTap` in `AdminDashboard`) check `UnsavedGuardRegistry.isDirty` and prompt before switching destinations or logging out (`_handleSignOut`).
- **Web tab close, reload & browser back (PR #83):** on web platforms (`unsaved_guard_web.dart`), `addDirtyToken()` registers a browser `beforeunload` event handler (preventing accidental tab close/refresh) AND pushes a history sentinel (`_pushSentinel()`) with a capture-phase `popstate` event listener. When Browser Back is clicked while a form is dirty, `popstate` stops immediate propagation and triggers `confirmDiscardChanges`. Choosing «متابعة التعديل» repushes the sentinel; confirming discard safely pops the route. When the form is cleaned, the sentinel is cleanly popped via `history.back()`.
- **Announcement draft:** closing or cancelling an open announcement editor (`_closeDraft`) checks dirty draft state and asks confirmation.

### 10-second quick undo & 30-day «المحذوفات مؤخرًا» trash (`PendingDelete` & `SoftDeleteUndo`, `pending_delete.dart`, ADR-095)
Shared reversible soft-delete workflow for collection items (`collection_list.dart`), custom categories + nested entries (`categories`), and the inbox (`MessagesScreen` in `admin_screens.dart`):
- After `confirmNamedAction` confirms deleting a collection item, custom-category sub-entry, or contact message, it is registered immediately in `PendingDelete`, writes `deletedAt: Timestamp` to Firestore (renewed across consecutive deletes in the same batch with serialized per-ID write guards and `holdAll` / `releaseHold` alignment), and hides immediately from normal admin filters (`SoftDeleteUndo.isVisible`) and public views (`isSoftDeleted` / `deletedAt == null`).
- A 10-second `SnackBar` appears: «تم مسح «{n}»» (`deletedItemUndo`) with action «تراجع» (`undo`), upgrading in-place to «تم مسح {n} عناصر (آخرهم «{last}»)» (`deletedItemMultiUndo`) with «تراجع عن الكل» (`undoAll`) when multiple deletions overlap (preserving any queued non-undo SnackBars).
- The SnackBar (`persist: true`, managed by `_controller` and `_barTimer` in `SoftDeleteUndo`) stays open across rapid deletes through the normal 10-second undo window (or until any in-flight `PendingDelete` write hold finishes), after which deferred non-undo error SnackBars flush once the Undo bar closes. FAB elevation (`_UndoClearFabLocation`), 48 px clearance, and 650 ms post-close cooldown (`_fabCooldownTimer`, `undo-vacated-tap-shield`) remain local to `CollectionListScreen`.
- Tapping «تراجع» / «تراجع عن الكل» cancels the batch atomically, restores all rows in UI immediately, awaits in-flight writes, and writes `deletedAt: null` cleanly (`_restoringIds` + `_inFlightWrites`).
- When the 10 seconds expire (or when navigating away / refreshing), the document is **not** hard-deleted: it stays in the 30-day **«المحذوفات مؤخرًا»** (`softDeleteRetention = Duration(days: 30)`) trash (`ListFilter.deleted` in `CollectionListScreen`, `'deleted'` filter in `MessagesScreen`) with its inline media (`image` / `gallery`) preserved until permanent delete or automated Cloudflare Worker purge (`purgeExpiredTrash`, Cron 4 `0 16 * * *`).
- Inside «المحذوفات مؤخرًا», admins see remaining days (`trashDaysRemaining`, ceiling from `inMicroseconds`: «باقي {n} يوم» / «يُحذف نهائيًا قريبًا») and can **«استرجاع»** (`restoreFromTrash` -> `deletedAt: null`, plus `visible: true` on `categories`, and `resolveRestoreSlug` collision check/dialog for `pages` and `categories` that re-checks live docs after confirmation) or **«حذف نهائي»** (`confirmNamedAction` + `permanentDeleteFromTrash` calling `repo.delete` and `removeOrphanedDocMedia` when `removeMedia: true`; `MessagesScreen` passes `removeMedia: false`). On the `categories` screen, `ListFilter.deleted` lists both trashed categories and trashed `entries` with type badges. In `MessagesScreen`, the `'deleted'` chip is always shown and lazily binds a bounded `watchDeleted('contact_messages', limit: 50)` query when selected so trashed messages beyond the 50-item feed limit stay recoverable.
- **No startup 12-collection listeners:** `AdminDashboard.initState` does **not** subscribe to all 12 `adminCollections` on load; expired trash cleanup (`deletedAt <= cutoff`, i.e., `>= 30 days`) runs in the Worker daily Cron (`tool/push_daily.js`) and manually from «المحذوفات مؤخرًا». Browser `beforeunload` is strictly NOT used in `PendingDelete`.
- **Category soft-delete & restore:** custom categories (`categories`, both `_deleteCategory` and `_bulkDeleteCategories`) use `SoftDeleteUndo.deleteBatch` with a 10 s Undo SnackBar after explicit confirmation explaining cascading effects; they atomically soft-delete the category (`{'deletedAt': now, 'visible': false}`), hide its visible `entries`, and detach section-placed `pages` (`placement: 'link'`, `categoryId: ''`) into «المحذوفات مؤخرًا», while persisting a client-side cascade manifest (`CategoryTrashManifestStore` via `SharedPreferences`, pruned at `softDeleteRetention` and bound to the deletion's `deletedAtMs`) with all hidden entry IDs and detached page IDs without modifying Firestore schemas or rules. Immediate Undo restores the category (preserving original `visible`), its hidden entries, and its detached section pages, and clears the local manifest. Recovery from «المحذوفات مؤخرًا» (even after a full reload in the same browser/device) awaits the persisted client-side manifest (`CategoryTrashManifestStore.load`) verified against the category's `deletedAt`, restores `deletedAt: null` and `visible: true`, unhides only the manifest's hidden entries (`entryIdsToRestore`), atomically re-attaches only still-detached non-deleted pages via `saveDocsFresh` (`placement == 'link'` and empty `categoryId`, `pageIdsToRestore`), and removes the local manifest — leaving pre-hidden entries and concurrently reassigned pages untouched. If child recovery fails after the parent is restored, the remaining IDs are persisted with `pendingRecovery: true` and stay reachable via a Retry SnackBar action and a persistent Retry recovery button on the active category card (and are merged if the category is deleted again). Legacy trashed categories or restores from another browser/deletion without a matching local manifest fall back gracefully to the ±5 s `updatedAt` entry heuristic and show the legacy manual-reattach notice.
- **Permanent delete revision cleanup:** `permanentDeleteFromTrash` and `purgeExpiredSoftDeletes` (excluding `contact_messages`) also delete `admin_revisions/{col}__{id}` best-effort and clean up any inline `media/{id}` referenced solely by that revision.

### Revert Last Save («رجّع آخر حفظ», `lib/domain/revisions.dart`, #160, ADR-096)
Bounded 1-previous-snapshot undo for edits made in `DocEditor`, `ChurchInfoScreen` (`settings/church`, `todaySettingsDoc`, `seasonSettingsDoc`, `assistantSettingsDoc`, `appInstallDoc`), and `FeaturesScreen` (`FeaturesEditor` over `settings/features`):
- **Capture on save:** Edit saves (`wasPersisted == true` and non-empty diff) write `admin_revisions/{col}__{docId}` best-effort after the main save (`AdminBackend.saveRevision`, guarded by `expectedDocUpdatedAt` transactionally in `AdminRepository`), storing only changed fields (`previous`) and keys added in the save (`removedKeys`), capped at 80 keys and 800 KB. `_hasDonationBlock` (`lib/domain/revisions.dart`) decodes blocks via `PageBlock.fromStored(block)?.isDonation == true` so both map and `U+001F`-encoded donation blocks mark revisions `ownerOnly: true`.
- **Shared `settings/features` isolation & `ownerOnly` gating:** `isRevisionApplicableToKeys` ensures «رجّع آخر حفظ» (`Key('editor-revert-last-save')`) only appears on the editor screen owning the modified keys (`todaySettingsDoc` vs `seasonSettingsDoc` vs `appInstallDoc` vs `FeaturesScreen`). Owner-only revisions (derived in `firestore.rules` from `ownerOnly`, protected paths `settings/contact` and `admins/*`, and protected `settings/features` or `settings/assistant` keys in `previous`, `removedKeys`, or `pendingPreRevert`) are hidden from non-owner editors (`isOwner == false`) and blocked by `firestore.rules`.
- **Confirmation, per-chunk transactions & retry-safe swap:** Fetching `admin_revisions/{revId}` happens once lazily when opening an existing doc (0 reads on collection lists). Clicking «رجّع آخر حفظ» captures `_loadedUpdatedAt` alongside `currentDoc` before opening `confirmSaveDiff` (`confirm_named.dart`) showing `current → previous` rows plus «آخر حفظ بواسطة {u} في {t}» (`revert-meta-line`), warning via `revertConfirmSummaryDiscardUnsaved` if the form has unsaved edits (`dirty`). Confirming re-runs `validateDocument`, live `pages`/`categories` slug checks, and blocks `seasons` key reverts (`revertSeasonKeyBlocked`) while active `liturgies` still reference the current key. `AdminRepository.revertWithRevision` executes each `splitSavePayload` / `featuresSaveWrites` chunk in **its own Firestore transaction** (non-final chunks leave `updatedAt` untouched so `curDocUpdatedAt` carries forward without a post-commit read-back, rejecting concurrent saves) and swaps `admin_revisions/{revId}` **only inside the final chunk's transaction**. For multi-chunk reverts, chunk 0 atomically latches `pendingPreRevert` (pre-attempt-1 affected fields) onto `admin_revisions/{revId}` without changing `savedAt`/`savedBy`; if a later chunk fails, the document remains partly reverted and `admin_revisions/{revId}` stays unswapped until the admin retries «رجّع آخر حفظ» (which reuses `pendingPreRevert` via `reconstructPreRevertDoc` so the final swap captures the full pre-attempt-1 state) or edits manually. `DocEditorState.reverting` and `FeaturesScreen._reverting` keep the editor mounted without triggering the `updatedElsewhere` banner if the stream emits mid-revert.
- **Accepted residuals:** Under the 1-previous-snapshot-per-doc design, a non-owner editor save cannot overwrite an existing `ownerOnly` revision (preserving the owner's rollback), so the editor's later save is not captured as a new undo snapshot; and a failed multi-chunk revert leaves the document partly reverted until the admin retries or manually edits.
- **Media retention:** `DocEditor._save` keeps inline `media/{id}` referenced by `admin_revisions/{revId}.previous` alive until overwritten by a later save or permanently deleted.

### Sticky unsaved changes bar (`UnsavedBar`, `unsaved_bar.dart`)
Bottom bar anchored to the bottom of the viewport whenever an editor is dirty (or in `DocEditor` when an untouched prefilled/duplicated draft has `isNew && widget.newDefaults.isNotEmpty` before `_initialSaveCompleted` turns `true`):
- Shows message (`unsavedBarText`: «فيه تعديلات مش محفوظة» or custom label such as `nm_unsaved`: «لديك تعديلات لم تُحفظ») and action buttons «حفظ» / `save` (switching to spinner + `'جارٍ الحفظ…'` / `'Saving…'` via `saving` while in flight) and «تراجع» / `cancel`.
- When a chunked first save partially commits (for example, main doc commits and sets `_persisted = true`, then a `blocks` chunk fails), `_initialSaveCompleted` stays `false` and uncommitted keys stay in `_unpersistedInitialKeys` so `UnsavedBar`/`UnsavedGuard` stay visible and a Save retry still persists those remaining chunks. Restoring a saved local draft on a dirty editor prompts via `confirmDraftRestoreOverwrite` (`AdminFormDraftHelper`).
- Responsive layout via `Wrap` prevents overflow at 320 px viewport width and 200% text scaling.
- **Elevated-Undo bottom clearance & priest reorder guard (`collection_list.dart`, ADR-110):** `_listBottomPadding` adds `_fabHeightTracker.lastUndoSnackHeight + _UndoClearFabLocation.undoGap` while `_undo.hasActiveBar || _fabCooldownTimer != null` (with `_cancelFabCooldown` and `_FabSnackHeightTracker.onChanged` scheduling rebuilds so `_categoriesBody` and regular lists keep last-card footers clear above the elevated FAB). `sortAdminDocs` groups serving priests before departed priests even when `order` is `null`, and `_reorder` blocks cross-status drags in `priests`.
- **No duplicate Save FABs & `dateTime` time-cancel (`features_editor.dart`, `contact_admin.dart`, `doc_editor.dart`, ADR-110):** `ContactCategoriesScreen` uses only `UnsavedBar`, and `FeaturesEditor` hides its idle `features-save-idle` FAB when `_dirty` so only `UnsavedBar` (`Key('features-save')`) shows; `featuresSaveWrites` omits `errorReporting` when `next.errorReporting == storedF.errorReporting`. `DocEditor._pick` for `FieldType.dateTime` preserves existing time on the newly picked date when `cur != null` or shows `dateTimeTimeCancelled` when `cur == null`. `churchInfoDoc` omits dead `verse*` fields, and `alerts` `active` clarifies both `active` and `visible` must be on.
- Integrated across `DocEditor` (standalone bottom navigation bar), `FeaturesEditor`, `ContactCategoriesScreen`, and `NotificationsAdminSection`.

## Gotchas for agents

- Adding a field = schema `FieldDef` + model + rules allow-list + seed (+ tests). The admin test cross-checks the
  rules allow-lists against `adminCollections` and seed keys.
- Max lengths in `FieldDef` must not exceed the rules limits (e.g. alert body form 1000 vs rule 2000 is fine; the
  reverse would make saves fail with permission-denied).
- `AdminBackend` is an interface so widget tests use an in-memory fake; keep new admin I/O behind it.
  `AdminBackend.media` (default null) exposes the `MediaRepository`; `DocEditor` takes `media`, `pickImage` and
  `prepareImage` so tests inject bytes and a fake store (`test/media_test.dart`).
- PR #10 a11y details: selected weekday `FilterChip`s and the theme `ChoiceChip`s use a white label/checkmark on the
  dark fill (`chipTheme` also sets `checkmarkColor` / `secondaryLabelStyle` white); the image field stacks preview
  above its buttons below 420 px or at ≥ 1.5× text; the search clear button («مسح البحث» / Clear search) and the
  admin Home button (`backHome`) have tooltips.

### Season schedule & hero tint (PR #45, ADR-050)
- Liturgy form: **«يحل محل قداسات اليوم المعتادة (قداس العيد)»** (`replacesDay`, default off, hint under it). Off: in a
  season that does not replace the regular schedule, a seasonal mass hides only the regular mass at the same time;
  on: a feast liturgy hides every regular mass of that day.
- **Override live preview (PR 3B, Packet P1-10):** When editing a liturgy with `replacesDay: true`, `DocEditor` renders
  an inline card showing the date/weekday heading and every regular mass overridden by it via `liturgiesHiddenBy`
  (matching `occurrencesForDay` semantics exactly), formatted with 12-hour Cairo time (e.g. «07:00 ص – 09:00 ص»).
- «الأقسام والصفحة الرئيسية» → theme card: switch **«لون الموسم على صورة الواجهة»** (`heroSeasonTint`, default on).
- **New-season draft detachment & soft-delete (`PR-24.2`):** When creating a new season in `DocEditor`, `_wsProgramInitial` is always `const []` even when `rebaseSeasonDraftsToWindow` returns `rebased: false` (undated weekday-only or same-year drafts); `detachSeasonDrafts` clears `docId` (prefixing `uid` with `tpl_` if absent) while preserving in-memory `sample` provenance on `SeasonPrayerDraft` so editing or deleting auto-loaded drafts never mutates another season's liturgies and sample-only replacing seasons stay blocked from activation; `_wsProgramAutoUnrebased` keeps `_seasonProgramDirty == false` until `_wsProgramManualEdit` so untouched new-season saves emit zero duplicate liturgy writes. Removing an existing liturgy from the season program panel emits a soft-delete update (`deletedAt` only, matching `pending_delete.dart` so Trash restore preserves prior `visible` without schema/rules changes) via `buildSeasonProgramBatch` with `deletes: const []` (30-day Trash retention).

### Written-state switches & row status badges (PR 3B, Packet P1-09)
- **`AdminStateSwitch` (`lib/ui/admin/state_switch.dart`):** Standard switch across all `/admin` screens replacing raw
  `Switch` / `SwitchListTile`. Renders an explicit written state badge pill (`onLabel` / `offLabel`) alongside the toggle
  (e.g. «ظاهر / مخفي», «مفعّل / مقفول», «نشط / موقوف», «بيانات تجريبية / مؤكد») so sighted users and screen readers see the
  state without relying on colour alone. Uses responsive `Wrap` layouts to eliminate `RenderFlex` overflow at 320 px viewport
  width and 200% text scaling.
- **Explicit row status tags (`collection_list.dart`):** List item titles display explicit tags:
  - «ظاهر» / «مخفي» for collections with visibility.
  - «موقوف» when `active == false`.
  - «منتهي» when an announcement, event, notice or dated item's date/endDate/endsAt is in the past in Cairo time.
  - «بيانات تجريبية» when `sample == true`.

### Admin active/expiry status & 30-minute idle session policy (PR 3C, Packets P1-12 & P1-13)
- **Temporary pause & optional end date (`AdminsScreen`, `AdminCheckGate`, `AdminAccess`):**
  - For other admins, each row renders an `AdminStateSwitch` («نشط / موقوف») toggled with `confirmNamedAction` confirmation. For the signed-in owner's own account (`self`), it displays an explicit active badge `'حسابك (نشط)'` (`selfActiveTag` with `Icons.verified_user_outlined`) instead of a greyed-out disabled switch. Other rows also provide an optional end-date picker (`adminNoExpiry` / `adminExpiresOn` / `adminExpiredOn` expiry chip) and «إزالة تاريخ الانتهاء» (`clearEndDate`) clear button. `admins/{uid}` stores `active` (missing = true) and `expiresAt` (timestamp, nullable).
  - `evaluateAdminAccess(data, now)` in `lib/data/admin_repository.dart` classifies access as `active`, `stopped`, `expired`, or `none`.
  - `AdminCheckGate` (`lib/ui/admin/admin_page.dart`) streams live `accessChanges` and schedules an exact expiry `Timer` for `expiresAt` so an open dashboard immediately locks out on pause, expiry, or removal, showing «تم إيقاف هذا الحساب مؤقتًا» or «انتهت صلاحية هذا الحساب المؤقت» with Sign out (never deleting `admins/{uid}`). `didUpdateWidget` resets `_future` and the timer when `uid` or `loadAccess` changes.
- **Remember me & 30-minute idle sign-out (`SessionPolicy`, `AdminSessionGuard`, `lib/ui/admin/session_policy.dart`):**
  - `AdminLoginForm` includes «افتكرني (جهاز شخصي)» (`login-remember-me`, persisted via `SharedPreferences` `admin_remember_me`, cleared on sign-out).
  - When unticked (shared office device), `AdminSessionGuard` wraps `AdminDashboard`, resetting the idle timer (`SessionPolicy`: 30 minutes limit, 60-second warning) on both pointer events (`PointerDownEvent`/`PointerMoveEvent`/`PointerSignalEvent`/`PointerPanZoomStartEvent`) and keyboard input (`HardwareKeyboard` + `Focus`).
  - At 29 minutes idle, an alert banner (`session-idle-warning`) counts down with «خليك مسجّل» (`session-stay-btn`). At 30 minutes, if `unsaved.isDirty` is true, `confirmDiscardChanges` runs before signing out; choosing «متابعة التعديل» resets the idle clock instead of losing unsaved work, while leaving the dialog unanswered for 60 seconds (`SessionPolicy.confirmTimeout`) dismisses it and signs out. `AdminSessionGuard` also checks wall-clock elapsed time on app resume and web window focus/visibility so OS sleep cannot defeat the timer.
- **Deferred admin copy (`admin_strings.dart`):** Admin-only strings live in `lib/ui/admin/admin_strings.dart` (composing focused sibling tables such as `admin_gate_strings.dart`, `admin_bulk_strings.dart`, `admin_visibility_strings.dart`, `admin_sweep_strings.dart`, and `admin_whatsapp_strings.dart`) and register lazily via `registerAdminStrings()` so `main.dart.js` stays within the public bundle ceiling.
- **Secondary admin freshness, owner lockout & trash restore hardening (`PR-24.4`):**
  - `_clearSentLog` (`notifications_admin.dart`) uses `saveDocsFresh(['settings/notifications'], ...)` checking `isStaleDoc` against the captured `_shownNotifications` doc; `AdvancedOwnerScreen` (`_toggleErrorReporting`, `_saveVapid`) and `AssistantSwitches` (`assistant_admin.dart`, preserving sibling `sections` keys instead of writing dotted `'sections.assistant'`) track `_shownFeatures` / `_shownChurch` and call `saveDocFresh(..., allowCreate: shown == null)`; `CollectionListScreen._setVisible` uses `repo.updateFresh(..., expectedUpdatedAt: d.updatedAt)`.
  - `AdminsScreen` disables `admin-clear-expiry-${a.id}` when `rowBusy || dialogBusy`, rejects `selfUid` (`adminUidSelfError`) and duplicate UIDs (`adminUidExistsError`) in `_addDialog`, and routes add/demote/pause/expire/remove through `AdminBackendStatusExt` (`addAdminGuarded`, `setAdminRole`, `setAdminStatus`, `removeAdminGuarded`) backed by transactional `admins/{uid}` reads in `AdminRepository` (zero new methods on `AdminBackend`), aborting with `LastOwnerException` (`adminLastOwnerError`) if `< 1` active non-expired owner would remain or `AdminUidExistsException` on concurrent duplicate add.
  - `CollectionListScreen._restoreFromTrash` restores parent `categories` docs **first** and updates child `entries` visibility only after parent restore succeeds (`_restoreCategoryEntries`), keeping uncommitted IDs in `_hiddenEntriesByCategory` and reporting `catRestoredEntriesFailed` on failure; per-row `_restoringTrashKeys` disables both `restore-*` and `permDelete-*` during restore; `_reorderingCollections` locks `_reorder`; `AdminRepository.reorder` chunks batches at `<= 400` using global index `base + (i + 1) * 10` and `_stamp`; `batchWriteChunked`, `AdminRepository.batchWrite`, and `AdminRepository.reorder` throw `PartialBatchException` formatted via `partialBatchError` (`{done}` of `{total}`) on mid-way failure.
- **Defensive `/donations` numerals & single-doc Trash restore guard (`PR-24.5`):**
  - The 4 donation validation messages in `admin_strings.dart` (`donationMethodsTooMany`, `donationMethodTooLong`, `donationMethodInvalidMobile`, `donationMethodInvalidIban`) use Western digits `0-9` (digits only, surrounding Arabic copy unchanged), and `test/western_numerals_polish_test.dart` enforces zero donation exemptions.
  - `CollectionListScreen._restoreFromTrash` checks `_hasOtherActiveDonation(activeDef, d.id)` right after acquiring `_restoringTrashKeys` (before `pages`/`categories` branching): if another active (published or hidden) `donations` doc exists (`_lastDonationDocs` when loaded, else `_lastDocs`), it shows `restoreDonationsConflict` via `_undo.showSnack(..., deferWhileUndo: true)` and returns without calling `_undo.restoreFromTrash`. `SoftDeleteUndo._undoAll` runs the optional `undoConflict` callback (`_undoConflict`) so tapping Undo on a pending-delete donation after restoring or adding another donation leaves the pending doc soft-deleted and displays `restoreDonationsConflict` instead of breaking the single-doc invariant. `_lastDonationDocs` caches the latest `donations` stream docs so `_undo.onChanged` keeps `_hasDonationDoc.value` (`+ Add` visibility) accurate immediately on delete, Undo, and restore.
- **Post-commit transactional server readbacks (`lib/data/admin_repository.dart`):** `_commitFreshAndReadUpdatedAt` (`saveFresh` / `saveDocFresh`), `saveRevision`, and `revertWithRevision` read back committed state via `_getServerDoc(ref)` (`db.runTransaction((tx) => tx.get(ref)).timeout(const Duration(seconds: 15))`), which sends a direct `BatchGetDocuments` RPC to Firestore's backend. If the write transaction commits and only the post-commit readback times out (`TimeoutException`), `_commitFreshAndReadUpdatedAt` returns `null` so the editor clears `_saving` and shows success instead of leaving `"جارٍ الحفظ…"` spinning, and `DocEditor.save()` also preserves newly uploaded media on `StaleDocumentException` (since the write may have landed).
- **Auth reload stability, accurate dirty tracking & LTR switch knobs (`admin_page.dart`, `admin_access.dart`, `doc_editor.dart`, `notifications_admin.dart`, `state_switch.dart`):** `AdminPage` passes `initialData: repo.auth.currentUser` and ignores transient `null` stream events while `currentUser` remains non-null; `accessChanges(uid)` awaits `auth.currentUser?.getIdToken()` first and retries transient failures 2x with short backoff (400 ms, 800 ms) before showing `adminCheckFailed`; `DocEditor._markDirty()` and `NotificationsAdminSection._markDirty()` compute dirty state from `changedFields(...)` so reverting edits clears `UnsavedBar` and expanding `ExpansionTile` or re-selecting the same dropdown option never marks dirty; `AdminStateSwitch` wraps only `Switch` in `Directionality(textDirection: TextDirection.ltr)` so knob-right = ON in RTL while keeping the Arabic written badge intact.
- **Flexible Arabic `showDatePicker` input (`lib/domain/date_input.dart`, `lib/core/date_localizations.dart`, `lib/core/app_date_symbols.dart`, `lib/app.dart`):** `appLocalizationsDelegates` provides 2-locale (`ar`/`en`) Material/Widgets/Cupertino/`intl` delegates (`ArabicFlexibleDateLocalizationsDelegate` extending `MaterialLocalizationAr`, `MaterialLocalizationEn`, `AppWidgetsLocalizationsDelegate`, and `AppCupertinoLocalizationsDelegate` via `ensureAppDateIntlDataLoaded()`, ADR-123) using `parseArabicFlexibleDate` so every `showDatePicker` dialog (admin forms, `ScheduleDatePreviewSheet`, and `/contact`) accepts Latin (`0-9`), Arabic-Indic (`٠-٩`), and Persian (`۰-۹`) digits in `d/M/yyyy`, `d-M/yyyy`, `yyyy/M/d`, and `yyyy-M-d` (stripping invisible RTL/LTR bidi marks, day-first on ambiguous dates, rejecting 2-digit years and mixed separators, returning local `DateTime`), while `Locale('en')` retains US `M/d/y`.

### WhatsApp Copy (`?src=wa`) & 30-Day Stale Stamp (PR D, ADR-134)
- **Copy as WhatsApp message (`lib/domain/admin_whatsapp.dart`, `lib/ui/admin/freshness_stamp.dart`):** `CollectionListScreen`, `DocEditor`, and `NotificationsAdminSection` (`_rowCard`) offer `CopyWhatsAppButton` («نسخ كرسالة واتساب») backed by `copyTextWithFeedback`. Formats Arabic/English announcements, schedule items (`liturgies`, `meetings`), and `ScheduledNotification` rows with a canonical `?src=wa` link (`appendWhatsAppAttribution`, `adminSectionShareUrl`), respecting `FeatureSettings.routeEnabled` / `Sections` toggles (links are omitted and buttons hidden when the target section is off).
- **"Last updated" & 30-day stale nudge (`lib/domain/admin_freshness.dart`, `lib/ui/admin/freshness_stamp.dart`):** `AdminFreshnessStamp` reads existing `updatedAt`/`updatedBy` metadata (zero `firestore.rules` changes) across `CollectionListScreen` (per-item and per-section header via `sectionFreshnessOf`), `DocEditor`, and `ChurchInfoScreen`. `updatedAt == null` renders «غير مؤرخ» (never stale); `> 30` Cairo calendar days renders the «منذ أكثر من ٣٠ يوماً — راجعه» badge.
