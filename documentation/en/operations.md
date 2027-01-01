# Operations & Deployment Runbook

This runbook covers operational procedures for the Church Portal: CI/CD deployment pipelines, secrets management, administrator provisioning, safe database seeding practices, Sentry error monitoring, and troubleshooting common operational issues.

For deep-dive memory bank references, see:
- [`docs/memory-bank/08-dev-workflow.md`](../../docs/memory-bank/08-dev-workflow.md) — Developer workflow, local gates, and seed rules.
- [`docs/memory-bank/05-firebase.md`](../../docs/memory-bank/05-firebase.md) — Hosting, App Check, and security configurations.

---

## 1. Automated CI/CD & Deployments

Deployments are fully automated through GitHub Actions. Manual production deployments from developer laptops are strictly prohibited under normal operations.

### Release Workflow
```mermaid
sequenceDiagram
    participant Dev as Developer / Agent
    participant PR as Pull Request
    participant CI as GitHub CI (ci.yml)
    participant Preview as Preview Channel (deploy.yml)
    participant Main as Branch: main
    participant Live as Live Production Deploy

    Dev->>PR: Push feature branch
    PR->>CI: Trigger test, analyze, seed diff, security rules emulator
    PR->>Preview: Deploy ephemeral preview channel (pr-NNN)
    CI-->>PR: Green checkmark
    Preview-->>PR: Comment with live preview URL (expires in 7 days)
    Dev->>Main: Squash-merge PR
    Main->>Live: Run deploy.yml (Rules + Indexes + Hosting + Sitemap)
    Live-->>Main: Site live on maximos-domadios-church.web.app
```

1. **Feature Branch:** Create a branch from `main` (`feat/…`, `fix/…`, `docs/…`). Direct pushes to `main` are blocked.
2. **Automated PR Gate (`ci.yml`, pinned to Flutter `3.50.0`):**
   - Cairo tzdata sync check (`dart run tool/gen_cairo_tz.dart --check`).
   - Flutter analyze (0 warnings/errors required).
   - Full test suite execution (`flutter test`).
   - Tool and web JS unit tests (`node --test web/*.test.mjs tool/*.test.mjs`).
   - Release web build verification with source maps.
   - Main web bundle fingerprinting (`python3 tool/fingerprint_web_bundle.py build/web`, renaming ONLY `main.dart.js` → `main.<hash>.dart.js` and its `.map` and updating `flutter_bootstrap.js`).
   - Web bundle size & deferred isolation guard (`node tool/check_web_bundle.mjs build/web`): asserts `main(.<hash>)?.dart.js` `gzip -9 <= 1,162,000 B`, >= 6 part chunks, zero sourcemap leaks from 20 tracked deferred modules and 13 forbidden main sources (`latest_10y.dart`, `update_banner_io.dart`, `url_image_cache_io.dart`, `core/connectivity_env_io.dart`, `core/share_io.dart`, `connectivity_plus` except web registrant stubs, `firebase_auth-`, `firebase_app_check-`, `generated_widgets_localizations.dart`, `generated_date_localizations.dart`, `generated_cupertino_localizations.dart`, `firebase_ai`, `domain/assistant_context.dart`), OpenType font integrity, and a deduplicated `"Roboto"` family entry in `assets/FontManifest.json` with zero `duplicateAssets` across families (`ADR-126` / `ADR-128`).
   - Seed validation: verifies `assets/seed/seed.json` matches `tool/gen_seed.py` output byte-for-byte.
   - Firestore security rules testing in the local Firebase emulator (`tool/rules_test`).
3. **PR Preview Channel (`deploy.yml`):** Automatically builds and deploys an ephemeral preview channel at `https://maximos-domadios-church--pr-<number>-<hash>.web.app` (active for 7 days). When Cloudflare secrets are set, `cf-preview` also deploys `pr-<number>` to Pages (`https://pr-<number>.maximos-domadios-church.pages.dev`).
   - Runs informational non-blocking Lighthouse audit on the Cloudflare Pages preview URL when available, otherwise the Firebase preview URL, plus `/notifications` (`treosh/lighthouse-ci-action@v12`, 0 extra preview channels).
4. **Squash-Merge to `main`:** Squash-merging automatically triggers the production release in `deploy.yml`:
   - Deploys Firestore security rules and composite indexes.
   - Executes `tool/build_sitemap.sh` to generate `sitemap.xml` directly from Firestore (falls back to static sitemap if Firestore is unreachable).
   - Injects Sentry debug IDs (`sentry-cli sourcemaps inject build/web`, when `SENTRY_AUTH_TOKEN` is set, `ADR-163`), fingerprints main web bundle (`tool/fingerprint_web_bundle.py`) and icon fonts (`tool/fingerprint_icon_fonts.py`), uploads fingerprinted source maps to Sentry (`ADR-150`), and strips all `*.map` files from `build/web`.
   - Deploys static build artifacts to Firebase Hosting target `app` (`maximos-domadios-church`) and target `legacy-redirect` (`asafra-church-portal`).
   - Generates Cloudflare Pages `_headers`, strips non-public files, and writes `app/404.html` + `data/404.html` (returning HTTP `404` for missing `/app/*` and `/data/*` assets without disabling root SPA fallback; `tool/gen_cf_headers.mjs`, `ADR-235`). Fallback `today.json` downloads are validated as JSON containing `days`, and `/app/android/version.json` falls back from Pages → Firebase Hosting → the public GitHub Release (`releases/latest/download/version.json`, validated for `schema`/`build`/`apks`; `APK_HOST=firebase` APKs stay Hosting-only). When `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` are set, `deploy.yml` deploys the same `build/web` artifact to Pages project `maximos-domadios-church` (`ADR-234`). Missing secrets skip the Cloudflare jobs with a notice.
   - **Domain-independent media URLs (`ADR-236`):** First-party `/media/...` URLs are stored relative (`/media/...`) in Firestore (`validImage`, `image` page blocks, and `settings/church.heroImageUrl`), normalized automatically on save in `/admin`, and resolved against `Uri.base.origin` on web and `AppConfig.siteOrigin` (`https://maximos-domadios-church.pages.dev`) on native. After deploying updated `firestore.rules`, run the one-time idempotent migration `node tool/normalize_media_urls.mjs --dry-run` first, then `--apply` (with `FIREBASE_SERVICE_ACCOUNT` or `GOOGLE_APPLICATION_CREDENTIALS`) to rewrite legacy `.web.app` / `.firebaseapp.com` `/media/` URLs.

### Emergency Manual Deployment
In extreme emergencies where GitHub Actions is down, an authenticated administrator with Firebase CLI access can deploy manually:

```bash
# 1. Build web release with reCAPTCHA Enterprise site key
flutter build web --release --dart-define=RECAPTCHA_SITE_KEY=<YOUR_RECAPTCHA_KEY>

# 2. (Optional) Inject Cloudflare Web Analytics site token if enabled
node tool/inject_cf_analytics.mjs build/web/index.html "$CF_WEB_ANALYTICS_TOKEN"

# 3. Build sitemap from Firestore (requires GOOGLE_APPLICATION_CREDENTIALS) and OG shells
bash tool/build_sitemap.sh build/web/sitemap.xml
node tool/gen_og_shells.mjs --build-dir build/web --seed assets/seed/seed.json --verify

# 4. Fingerprint main web bundle and icon fonts to prevent stale browser cache
python3 tool/fingerprint_web_bundle.py build/web
python3 tool/fingerprint_icon_fonts.py build/web

# 5. Deploy to Firebase Hosting targets
npx firebase-tools deploy --only hosting:app,hosting:legacy-redirect --project asafra-church-portal
```

---

## 2. Secrets & Environment Variables

Configure these settings in **GitHub Repository → Settings → Secrets and variables → Actions**:

| Name | Type | Purpose & Scope |
|---|---|---|
| `FIREBASE_SERVICE_ACCOUNT_ASAFRA_CHURCH_PORTAL` | Secret | JSON private key for the Google Cloud service account (`github-deployer`). Required for deployment, PR previews, and sitemap generation. |
| `RECAPTCHA_SITE_KEY` | Variable | Public reCAPTCHA Enterprise site key ("church-portal-web") required for production builds to enable App Check and the AI Assistant. |
| `FIREBASE_WEB_API_KEY` | Secret / Variable | Optional. Extracted automatically from `lib/firebase_options.dart` if omitted. Used only for sending password reset emails to newly seeded admins. |
| `SENTRY_DSN` | Variable | Optional. A public fallback DSN is already embedded in `AppConfig.sentryDsn`. |
| `SENTRY_AUTH_TOKEN` | Secret | Required to activate CI symbol uploads (`project:releases`, `org:read` scopes). Used by `deploy.yml` (web source maps) and `android.yml` (`build/symbols`). When unset, both workflows log a `::notice::` and skip upload; upload failures or timeouts emit a `::warning::` without blocking deploys or APK releases, while `deploy.yml` still strips `build/web/**/*.map` (`ADR-164`). |
| `SENTRY_ORG` / `SENTRY_PROJECT` / `SENTRY_URL` | Variables | Optional overrides for `@sentry/cli` defaults (`kerollos-0e`, `church-portal`, `https://de.sentry.io`). |
| `CF_WEB_ANALYTICS_TOKEN` | Variable | Optional. Cloudflare Web Analytics site token for `maximos-domadios-church.web.app`, injected only on `main` production deploys (`ADR-130`). After setting it, merge a commit to `main` to rebuild and activate; filter `/admin*` in dashboard reports (proxy-only collection Rules are unavailable on Firebase Hosting). |
| `CLOUDFLARE_API_TOKEN` / `CLOUDFLARE_ACCOUNT_ID` | Secrets (Phase 2) | Deploy the Flutter web app to Cloudflare Pages project `maximos-domadios-church` and publish PR previews. The token needs **Cloudflare Pages: Edit**. When unset, `deploy.yml` skips those jobs with a `::notice::` (`ADR-234`). These secrets are separate from the push-sender Worker in `wrangler.toml`. |

### Firebase API Key Security
The Firebase Web API key in `lib/firebase_options.dart` is a **public client identifier**, not a secret. It is embedded in compiled client JavaScript and transmitted openly in browser network headers. Data protection is enforced entirely by `firestore.rules`.
- Any GitHub Secret Scanning alert for this key is closed as a **`false_positive`**.
- To enforce defense-in-depth, API key restrictions in Google Cloud Console should restrict this key to: **Identity Toolkit API**, **Cloud Firestore API**, **App Check API**, and **Token Service API**.

---

## 3. Administrator Provisioning

The portal uses a hidden administrative dashboard at `/admin`. Admins authenticate using email and password.

### Recommended Admin Onboarding Procedure
1. First, have the technical administrator create the servant's email and temporary strong password account in **Firebase Console → Authentication → Users → Add User**.
2. Have the servant sign in at **`/admin`**. Because `admins/{uid}` is not added yet, the denied-access gate (`AdminAccessDeniedCard`) displays their **Account ID («معرّف الحساب»)** and a **Copy my account code («نسخ كود حسابي»)** button; they tap it and send the code to an existing **Owner** (copying the **User UID** directly from Firebase Console also remains supported).
3. The owner signs in to **`/admin`**, navigates to **Admins («المشرفون»)** → **Add Admin («إضافة مشرف»)**, pastes the account code into **Account ID («معرّف الحساب *»)** (hidden BiDi marks and surrounding whitespace are stripped automatically), enters the email, and chooses the role:
   - **`editor` («محرر»):** Can edit all content, schedule details, custom sections, announcement banners, and view contact inbox messages.
   - **`owner` («مالك»):** Has all editor permissions plus the ability to add, modify, or remove administrator accounts.
4. The new admin can change their temporary password at any time via the **Forgot Password? («نسيت كلمة المرور؟»)** flow.

> [!IMPORTANT]
> An administrator cannot change their own role or delete their own account. This structural rule ensures at least one owner account permanently exists. Maintain at least two distinct owner accounts for redundancy.

### Bootstrapping the Initial Owner
If no admin accounts exist yet (e.g. fresh database setup), create the initial owner document directly in Firestore:
- Collection: `admins`
- Document ID: `<AUTHENTICATED_USER_UID>`
- Document Body: `{"email": "admin@example.com", "role": "owner"}`

---

## 4. Safe Database Seeding

The seed content in `assets/seed/seed.json` is generated deterministically by `tool/gen_seed.py`. Seeding writes baseline documents to Firestore via `tool/seed_firestore.js` or the manual **Seed Firestore** GitHub Action.

### Seeding Modes & Safety Matrix

| Command / Flag | Behavior | Operational Risk | Recommended Use |
|---|---|---|---|
| `node seed_firestore.js --dry-run` | Simulates writes without modifying Firestore. | **Zero Risk** | Always run first before real writes. |
| `node seed_firestore.js --only <col>` | Writes only specified collections (e.g. `meetings,activities`). | **Low Risk** | Standard updates when adding new baseline categories. |
| `node seed_firestore.js --only settings --fill-missing` | Adds absent top-level fields to existing settings without overwriting. | **Low Risk** | Use after deploying new feature settings schemas. |
| Default (No flags) | Creates missing documents; skips existing ones. | **Medium Risk** | **Recreates deleted documents!** |
| **`--force`** | **Overwrites all documents** and removes retired IDs. | **CRITICAL RISK** | **FORBIDDEN ON PRODUCTION.** Completely wipes non-developer admin edits. |

### Visibility backfill (`tool/backfill_visibility.js`, #143 / ADR-094)
Public reads are moving to filtered queries (`visible == true && deletedAt == null`; `active` on `seasons`). Firestore equality filters never match a document that lacks the field, so legacy documents need the keys added once. The script writes **only absent keys** (`deletedAt: null`, `visible: true`, `active: true` on seasons) and never changes an existing value, `updatedAt`, or `updatedBy`. It is idempotent.

Run it on production **only with the owner's explicit OK**, in this order:
```bash
cd tool && npm install
node backfill_visibility.js --dry-run   # counts per collection, writes nothing
node backfill_visibility.js --apply     # writes the missing keys
node backfill_visibility.js --dry-run   # must print "0 docs need backfill"
```
Auth is the same as the seeder (`GOOGLE_APPLICATION_CREDENTIALS` or `gcloud auth application-default login`). Following `0 docs need backfill`, the public query switch (`#209`), `1.0.7+8` (`PR 7.1` / `a0b9515` + Owner Checklist A), `PR 7.2` (`ADR-102`) tightens `firestore.rules` public reads (`visible == true && deletedAt == null`; `active == true && deletedAt == null` for `seasons`), after which Owner Checklist B verifies HTTP `403` on unauthenticated REST reads of hidden/soft-deleted docs.

### Permanent Deletion of Seeded Items
Because default seeding recreates missing documents, deleting a seeded item in `/admin` is only temporary if someone runs the seeder later. To permanently retire a seeded item:
1. Open `tool/gen_seed.py`.
2. Remove the document definition from the generator.
3. Add its document ID to the `retired` dictionary under the appropriate collection key.
4. Run `python3 tool/gen_seed.py` (which validates `tool/known_seed_ids.json` and updates `tool/retired_seed_ids.json`).
5. Commit the generated files.

---

## 5. Sentry Observability & Monitoring

The portal integrates Sentry for privacy-first technical error reporting on Web and Android.

- **Dashboard:** <https://sentry.io> → Organization: `kerollos-0e` → Project: `church-portal`.
- **Environment Filtering:**
  - `production`: Live traffic on `maximos-domadios-church.web.app`.
  - `preview`: Automated PR preview channels.
  - `ci`: Build-time test runs.
- **Strict Privacy Scrubbing (PDPL Compliance):**
  - All form submission fields (names, phone numbers, emails, message text) are completely redacted before leaving the browser.
  - AI Assistant prompt questions and conversation history are never sent to Sentry.
  - IP address collection is disabled in client SDK configurations.
- **Diagnostic Verification:** Owners can trigger a benign test error in `/admin` → **Sections & Home Page** → **Error Reporting** → **Send test error («إرسال خطأ تجريبي»)**. Verify that `Test error from /admin (ignore)` appears in Sentry with tag `test: true`.

---

## 6. Troubleshooting Common Issues

| Symptom | Probable Cause | Corrective Action |
|---|---|---|
| **Footer displays "Showing bundled data saved with app" on live site** | The app is running on offline fallback because Firestore could not be read. | Check user internet connection, inspect Sentry for `content:<collection>` read errors, and verify that `firestore.rules` allows public reads. |
| **Admin save fails with `permission-denied`** | Document contains an unexpected key, exceeded length limit, or caller is not authenticated. | Check Firestore security rules key allow-list. Ensure all changed fields match the schema in `lib/domain/models.dart`. |
| **AI Assistant `/ask` is not visible** | Either the section toggle is disabled, or App Check failed to initialize. | Verify that `/admin` → **AI Assistant** has both switches enabled, and verify that `RECAPTCHA_SITE_KEY` is configured in CI/CD variables. |
| **Firestore `exclusive access` or `b815` assertion in browser / Sentry (`CHURCH-PORTAL-A/B/C/D/E/G/K`)** | Resolved by **ADR-078**: web bootstrap now configures `WebPersistentMultipleTabManager` (`kIsWeb` only; Sentry errors remain unfiltered). | During rollout, close or reload **all** pre-deploy tabs first, then reload the affected tab before escalating; investigate in Sentry if any occurrence persists with all tabs on the new release. |
| **AI Assistant says "Unable to get an answer"** | Gemini free-tier quota exhausted, invalid model specified, or App Check token rejected. | Check Sentry for `AssistantFailure` logs. In `/admin` → **AI Assistant**, clear the **Model** field to revert to the default `gemini-3.1-flash-lite`. |
| **Android `/ask` shows "The assistant is not configured in this build" (`[firebase_auth/admin-restricted-operation]` or `operation-not-allowed`)** | Firebase **Anonymous** sign-in provider is disabled in Firebase Console, so `WorkerAssistantModel` cannot mint an ID token for non-admin Android visitors (Sentry `CHURCH-PORTAL-18` / `CHURCH-PORTAL-19`). The client latches a session circuit breaker, hides Retry, and shows direct church contact actions. | Follow the **Android AI Assistant: Enabling Firebase Anonymous Sign-In** runbook below. No Worker deploy, `firestore.rules` edit, or APK rebuild is required. |
| **Visitor reaches 3 questions limit** | Per-device daily question cap reached (resets at Cairo midnight). | The visitor must wait until midnight Africa/Cairo time, or an admin can raise the limit in `/admin` → **AI Assistant** → **Max questions per device per day**. |
| **Custom section or page displays "Section Unavailable"** | Document `visible` flag is `false` or the custom slug does not match. | Verify in `/admin` that the custom section/page has visibility set to true and that the URL slug matches the link. |
| **Icons appear blank or corrupted after a new deployment** | User browser cached an outdated web font version. | The CI pipeline's `tool/fingerprint_icon_fonts.py` step fingerprints font assets. Perform a hard refresh (Ctrl+F5) in the browser. |
| **CI build fails at "Check web bundle size & deferred chunk isolation"** | `main(.<hash>)?.dart.js` exceeded gzip ceiling (1,162,000 B), a deferred/forbidden source (`latest_10y.dart`, `update_banner_io.dart`, `firebase_auth-`, `firebase_app_check-`, `generated_*_localizations.dart`, `firebase_ai`, etc.) leaked into `main(.<hash>)?.dart.js.map`, or `FontManifest.json` lacks `"Roboto"` or maps a font asset across multiple families (`duplicateAssets`, `ADR-128`). | Ensure all 20 tracked deferred modules remain isolated (`router_pages_web.dart` on web), all 13 forbidden sources stay out of the main bundle, and `pubspec.yaml` declares `"Roboto"` without duplicating `.ttf` assets across families. Run `python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web` locally with Flutter `3.50.0` (and `dart run tool/gen_cairo_tz.dart` if `Africa/Cairo` tzdb updated). |
| **"Another admin modified this document" warning** | Concurrent edit detected via optimistic concurrency control (`updatedAt` check). | Click **Reload** to fetch the latest server version, then re-apply changes. |
| **Hero video does not play** | Visitor enabled reduced-motion or data-saver, or `heroMotion` is turned off. | This is expected accessibility behavior; the hero displays a static high-resolution poster or painting instead. (YouTube hero video was removed in PR #25). |
| **Top utility bar live badge does not appear on Home page** | Intentional default behavior (`liveBadgeHideOnHome: true`). | The Home page displays the prominent red live stream banner instead. Other sub-pages display the compact live badge. To display both on Home, toggle off **Hide live badge on Home when banner is showing** in `/admin` → **Today & Live Stream**. |
| **Android notifications delayed or missed** | OEM aggressive battery managers (MIUI/ColorOS/OneUI) killing background tasks. | Direct user to the in-app Battery Guidance screen (`/notifications/battery`) to whitelist the app from battery optimization and enable autostart. |

### Android AI Assistant: Enabling Firebase Anonymous Sign-In (Owner Runbook)

On sideloaded Android APKs, `/ask` calls the Cloudflare Worker (`POST /assistant`) with a Firebase Auth RS256 ID token. Signed-in administrators reuse their existing Firebase Auth session; non-admin visitors rely on `FirebaseAuth.instance.signInAnonymously()`. If Anonymous sign-in is disabled in Firebase Console, the Android client detects `[firebase_auth/admin-restricted-operation]` / `[firebase_auth/operation-not-allowed]` during warm-up or first send, latches an in-memory circuit breaker (zero automatic retries and at most one redacted Sentry alert per session), hides the **Retry** button, and displays direct **Contact**, **Call**, and **WhatsApp** actions.

**Manual Firebase Console steps (owner only):**
1. Open **Firebase Console** → select project **`asafra-church-portal`**.
2. Go to **Build** → **Authentication** → **Sign-in method**.
3. Select **Anonymous** (or click **Add new provider** → **Anonymous** if it is not yet listed).
4. Toggle **Enable** to **ON** and click **Save**.
5. Confirm **Anonymous** is listed as **Enabled** alongside **Email/Password** (keep **Email/Password** enabled for `/admin`).
   - *Security note:* No `firestore.rules` change, Cloudflare Worker deployment, or APK rebuild is needed. Admin privileges in `firestore.rules` are gated on `admins/{uid}` documents, so anonymous accounts gain no admin or write privileges—only a valid Firebase Auth ID token for Worker rate-limiting.

**Android APK recovery verification:**
1. Open the sideloaded Android APK on a device where `/admin` is signed out (or after clearing app data).
2. Navigate to **`/ask`** and verify the unconfigured notice does **not** appear.
3. Submit a real church question (for example, Friday liturgy times) and verify a live answer returns from the Worker.
4. Check Sentry (`kerollos-0e` / `church-portal`, `environment:production`) and confirm no new `[firebase_auth/admin-restricted-operation]` or `[firebase_auth/operation-not-allowed]` events are recorded.
5. Confirm **`/admin`** still requires an administrator Email/Password account registered in `admins/{uid}`.

---

## 7. Android APK Packaging, Releases, and In-App Updates (ADR-058)

The native Android app is packaged as lightweight, split release APKs for maximum download efficiency and zero server-side push overhead (+0 Firestore reads/writes on Spark).

### Automated CI/CD Workflow (`.github/workflows/android.yml`)
- **Triggers:**
  - Automated release: Triggered whenever a tag matching `apk-v*` is pushed (e.g., `apk-v1.0.1`).
  - Prepared version: `pubspec.yaml` is `1.0.4+5` (version name `1.0.4`, build `5`). The latest published tag is `apk-v1.0.3` (build `4`). Tag `apk-v1.0.4` is not pushed here; push it on the squash-merge commit of the bump PR. Split APKs store versionCode as `2005` (arm64) and `1005` (arm32).
  - Manual testing: Triggered via `workflow_dispatch` on any branch.
  - Pull requests modifying Android assets or native code (`lib/**`, `android/**`, `pubspec.*`, `assets/**`, `.github/workflows/android.yml`).
- **Split APK Generation:** Produces two architecture-specific APK binaries:
  - `church-portal-arm64.apk` (`app-arm64-v8a-release.apk`) for modern 64-bit devices.
  - `church-portal-arm32.apk` (`app-armeabi-v7a-release.apk`) for older 32-bit devices.
- **Strict Size Budget Enforcement:** Build steps strictly assert binary limits prior to upload:
  - ARM64: `< 20 MB` (`20,971,520` bytes limit).
  - ARM32: `< 18 MB` (`18,874,368` bytes limit).
  Any size regression fails the CI pipeline before artifacts are released.
- **R8 Shrinking & Java 17 Desugaring:**
  - Uses full code minification (`isMinifyEnabled = true`) and resource stripping (`isShrinkResources = true`).
  - Implements core library desugaring via `com.android.tools:desugar_jdk_libs:2.1.5` on Java 17 target compatibility to support modern `java.time` APIs on older Android OS levels (minSdk 21).

### Keystore & Release Signing
- **Production Secrets:** Configured in GitHub Repository Secrets:
  - `ANDROID_KEYSTORE_BASE64`: Base64-encoded `release.jks` keystore.
  - `ANDROID_KEYSTORE_PASSWORD` / `KEYSTORE_PASSWORD`: Keystore password.
  - `ANDROID_KEY_ALIAS` / `KEY_ALIAS`: Key alias.
  - `ANDROID_KEY_PASSWORD` / `KEY_PASSWORD`: Key private password.
- **No debug fallback on a release tag:** `apk-v*` sets `ANDROID_REQUIRE_RELEASE_SIGNING=true`. If the keystore file, passwords, or alias are missing, Gradle fails instead of signing with the debug key. After the build, the workflow rejects an Android Debug certificate and any certificate other than SHA-256 `8e51051168246d44a66d11462d326824302a9015761613d993ee7dd2d0b97554` (the key that signed apk-v1.0.1 and apk-v1.0.2). Pull-request and local builds with no keystore still use the debug key; those APKs are not published.
- **In-place updates:** apk-v1.0.0 was signed with the Android Debug certificate, so a later release cannot install over it. Anyone who installed 1.0.0 uninstalls once, then installs a release-signed APK. Anyone on 1.0.1 can update to 1.0.2 and later without uninstalling, as long as the same keystore stays in GitHub secrets. Do not generate a new keystore. `applicationId` stays `com.asafrachurch.church_portal`.

### Release & Update Manifest (`version.json`)
- Post-build step executes `tool/make_apk_manifest.mjs` against generated APKs:
  - Computes byte sizes and cryptographic SHA-256 hashes.
  - Ingests version code, version name, minSupportedBuild, and release notes in Arabic and English.
  - Publishes `version.json` to Firebase Hosting under `/app/android/version.json`; every code deploy (`deploy.yml`) carries the live copy over so a release never disappears. `minSupportedBuild` comes from the `APK_MIN_SUPPORTED_BUILD` repository variable (default 1); `certSha256` from `apksigner`.
  - Configured with strict edge cache headers in `firebase.json` (`no-cache, no-store, must-revalidate`) ensuring devices immediately discover new releases.

### Katameros Daily Readings & Daily Trash Purge (ADR-063, ADR-095)
- Migrated from GitHub Actions (`synaxarium.yml`) into the Cloudflare Worker via Cron 4:
  - `0 16 * * *` (Cron 4): Runs daily at 18:00 Cairo time (16:00 UTC) corresponding to the liturgical day rollover at eve.
  - First invokes `syncDailyReadingsAndSynaxarium` (`tool/readings_syncer.js`) using pure Web-standard APIs (`fetch` and Web Crypto) with zero native Node.js dependencies, then runs `purgeExpiredTrash` (`tool/push_daily.js`, ADR-095, ADR-100) to permanently purge expired soft-deleted documents (`deletedAt <= cutoff`, 30 days or older) across all 12 content/page collections and `contact_messages` (plus ref-safe cleanup of inline `media/{id}` docs—removing `<col>/<docId>` from `refs` and deleting only when `refs` is present and empty with no `admin_revisions` reference, while leaving legacy ref-less media for the Owner Orphan Sweep and reserving subrequest budget for revision reads, `batchGetDocs`, and per-media writes/deletes before deleting the parent) within Cloudflare's subrequest cap (`maxSubrequests: 35`).
  - Dual persistence: writes normalized Coptic lectionary readings and Synaxarium commemorations to Firestore REST path `readings/<YYYY-MM-DD>` authenticated via Google OAuth2 service account bearer token, and caches in Cloudflare KV under `reading:<YYYY-MM-DD>` with a 7-day TTL.
  - Idempotent: Skips duplicate API fetches and writes when data is already fresh in KV unless force-synced.

### In-App Update Verification & Installation Flow
1. On Android, the app fetches `/app/android/version.json` directly as the single source of truth (bounded by `PlatformAppUpdater.manifestTimeout = 8 s` connection and response timeout with silent fallback when offline), without gating on `settings/features.installApkBuild` (ADR-192).
2. When `manifest.build > currentBuild` and `currentBuild >= manifest.minSupportedBuild`, a dismissible update banner prompts the user.
3. Resumable downloading leverages HTTP `Range` headers (`8 s` connection/headers timeout via `manifestTimeout` and `30 s` per-chunk idle timeout via `downloadIdleTimeout`) to survive flaky or stalled network connections.
4. The downloaded APK's SHA-256 checksum is validated against the manifest.
5. The package signature is verified against the installed app's signing certificate using `PackageManager` before invoking the installer.
6. The app requests `REQUEST_INSTALL_PACKAGES` permission if not already granted, and launches the Android Package Installer session via secure `FileProvider` (`${applicationId}.updates`).
7. When `currentBuild < minSupportedBuild`, `UpdateBanner` automatically opens the non-dismissible `UpdateSheet` (`isDismissible: false`, `enableDrag: false`, `PopScope(canPop: false)`) on launch — independently of `focusMode` — with deduplication so rebuilds never stack duplicate modal routes.

### Mobile Performance, Native Cream Splash & Single Back Arrow (ADR-062)
- **Native Launch Splash (`INV-SPLASH-01`):** Window launch background set to `#FBF3E4` (`@color/splash_cream`) across all Android versions (including Android 12+ Splash API via `values-v31` `windowSplashScreenBackground` and dark mode `values-night`), eliminating white or black flashes on cold start.
- **Hero Ambient Animation Gating (`INV-PERF-01`):** Continuous ambient canvas tickers (Ken Burns, haze drift, blurred light rays) are disabled on Android native APK (`heroAmbientLoopAllowed() == false`) to eliminate scroll frame drops and preserve battery, while hardware-decoded hero video remains active. Web retains full CSS DOM animations (ADR-037).
- **Navigation Chrome & Single Back Arrow (`INV-NAV-01`, `INV-NAV-02`):** Battery health guidance (`/notifications/battery`) renders standard `PageBody` + `PageHeader` chrome (no nested `Scaffold`), routing back to `/notifications`. Item detail pages (`ItemDetailPage`) omit the in-body back link on mobile viewports so that only `AppShell.leading` renders the single back arrow.

### OEM Battery Optimization Troubleshooting
- Aggressive OEM battery killers (Xiaomi MIUI/HyperOS, Oppo ColorOS, Realme UI, Huawei EMUI, Samsung OneUI, Vivo Funtouch) frequently suppress background tasks and delay exact alarms.
- Users reporting delayed or missed service reminders or daily readings notifications should be guided to the built-in diagnostic and guidance screen:
  - Route: `/notifications/battery` (accessible from `/notifications` preferences).
  - Diagnostic checks: Notification permission (`POST_NOTIFICATIONS`), Exact alarm permission (`SCHEDULE_EXACT_ALARM`), Battery optimization ignore status (`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`), and WorkManager periodic replenishment freshness.
  - Provides vendor-specific quick-launch intent actions for OEM autostart and background power management settings.

---

## 8. Scheduled Notification Sender & Cloudflare Worker (ADR-059, ADR-060, ADR-063)

The remote scheduled push delivery and readings synchronization infrastructure runs as a pure Web-API Cloudflare Worker with four scheduled crons defined in `wrangler.toml`:
1. `*/15 * * * *` (Cron 1): Scheduled notification sender, daily seasons alert, and due reminder dispatch using FCM boolean conditions (`'web_rem_...' in topics && !('app_...' in topics)`).
2. `7,22,37,52 * * * *` (Cron 2): Web push subscription queue drain (`push_queue`) via Google IID REST with subscriber health metrics written to `meta/push_topics`. Phase 2 per-token rate limiting (`push_rate_tokens`, ADR-138) is enforced on `push_queue` creates, so cached pre-Phase-1 web clients must reload to sync push topics. When idle (`[]`), it patches `cronQueue.lastDrainAt` and `cronQueue.lastIdleAt` via `patchDoc` (`updateMask`) with `0` `batchGet` reads (preserving existing `topics` and `retryCounts`) and rethrows write failures.
3. `3 2,8,14,20 * * *` (Cron 3): Web reminder planner compiling active liturgies, meetings, and special day events into `meta/push_plan` (rethrowing `meta/push_plan` write errors to Worker Sentry reporting).
4. `0 16 * * *` (Cron 4): Daily Katameros lectionary & Synaxarium synchronization at 18:00 Cairo liturgical rollover (Firestore REST + KV), followed by `purgeExpiredTrash` (purging soft-deleted docs with `deletedAt <= cutoff`, i.e., 30 days or older, across all 12 content/page collections + `contact_messages` and their inline `media/{id}` docs).

### Cloudflare Worker Configuration & KV Caching
- **Cron Triggers:** scheduled crons. There is no public `POST /trigger`. `POST /assistant` is the Android assistant only (Workers Free, `GEMINI_API_KEY` via `npx wrangler secret put GEMINI_API_KEY`, URL in GitHub variable `ASSISTANT_WORKER_URL`).
- **KV Token Cache (`PUSH_KV`):** Uses Cloudflare KV storage to cache Google OAuth2 access tokens (L2 cache after L1 memory), reducing token minting to ~1 per hour. Created via `npx wrangler kv namespace create PUSH_KV` and bound in `wrangler.toml`.
- **Worker Deployment:** Deployed manually via `npx wrangler deploy` after merging Worker changes in `tool/*.js` to `main` (not auto-deployed by Firebase CI/Deploy).
- **Worker Secrets (`wrangler secret put <KEY>`):**
  - `FIREBASE_PROJECT_ID`: Firebase project ID (`asafra-church-portal`).
  - `FIREBASE_CLIENT_EMAIL`: Service Account email with FCM and Firestore read/write permissions.
  - `FIREBASE_PRIVATE_KEY`: Service Account private key in PEM format (starting with `-----BEGIN PRIVATE KEY-----`).
  - `SENTRY_DSN`: Sentry DSN formatted by `buildSentryStoreRequest` to `/api/<projectId>/store/` with `X-Sentry-Auth` and scrubbed error messages (Bearer/PEM/JWT/userinfo stripped).
  - `SENTRY_CRON_MONITOR_ID`: Sentry Cron monitor ID for heartbeat health alerts.

### Spark Quota & Subrequest Budgets
- **Firestore Reads:** Uses REST `:batchGet` across all 3 crons (Cron 1 ~197 reads/day for settings + midnight seasons; Cron 2 up to 4 reads/run for meta and queue batch; Cron 3 ~5 reads 4x/day for planner) = ~500–600 reads/day total (well within the 50,000 daily Spark free tier).
- **Subrequest Limits:** Capped at 16 FCM topic dispatches and ≤ 25 total subrequests per run to strictly adhere to Cloudflare Worker free tier constraints.
- **Lease & Claims:** 120-second lease timeout with optimistic locking and exponential backoff on transient errors.

### Fallback GitHub Actions Workflow (`.github/workflows/push-sender.yml`)
- Provides manual dispatch (`workflow_dispatch`) fallback running `node tool/push_sender.js` using Node.js 22 LTS if Cloudflare Worker execution requires maintenance or debugging.
- Paired with `.github/workflows/keepalive.yml` running monthly to prevent automated GitHub Actions schedule deactivation.

### Local Offline Integration Tests (`integration_test/offline_test.dart`)
- Runs against the local Firestore emulator (`disableNetwork()` / `enableNetwork()`) and is excluded from headless CI `flutter test` runs (requires Java 21+ for `firebase-tools ^15`, plus a desktop or Android emulator target):
```bash
npm install --prefix tool && npm ci --prefix tool/rules_test
npx firebase-tools emulators:exec --only firestore --project demo-church-portal --config firebase.json \
  "node tool/seed_firestore.js --project demo-church-portal && flutter test integration_test/offline_test.dart -d windows"   # or -d macos / an Android emulator
```
- Or invoke the locally installed CLI directly via `./tool/rules_test/node_modules/.bin/firebase` (`tool\rules_test\node_modules\.bin\firebase` on Windows). Because `firebase emulators:exec` exports `FIRESTORE_EMULATOR_HOST` automatically, no POSIX `VAR=val` prefix is needed and the command runs cross-platform (including Windows).
- For Android emulators, add `--dart-define=FIRESTORE_EMULATOR_HOST=10.0.2.2` (see [`integration_test/README.md`](../../integration_test/README.md)).

---

## 9. Open Operational Tasks (Summary)

- Add `SENTRY_AUTH_TOKEN` to GitHub Actions Secrets to activate CI web source map and Android debug symbol uploads (CI wiring and Hosting `.map` stripping shipped in `ADR-150`).
- In Sentry: disable client IP collection and activate server-side scrubbers.
- Android assistant: set `GEMINI_API_KEY` (`npx wrangler secret put`), `npx wrangler deploy`, and GitHub variable `ASSISTANT_WORKER_URL`. Web stays on Firebase AI Logic. Do not enforce App Check on Firestore.
- The on-device assistant limit stays in the app (default 3 questions per Cairo day). The Worker adds a free-plan ceiling on top. The grounding instruction cap is 150,000 characters (the seed prompt alone is about 29,000). After that change lands on `main`, run `npx wrangler deploy`. The installed 1.0.4 APK does not need a rebuild for the cap.
- Configure required reviewers for GitHub `production` environment.
- Complete task tracker: [`docs/memory-bank/11-open-tasks.md`](../../docs/memory-bank/11-open-tasks.md).

