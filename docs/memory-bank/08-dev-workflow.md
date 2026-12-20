# 08 — Development workflow

## Local setup

```bash
flutter --version            # stable channel (README: built with Flutter 3.47 / Dart 3.13; pubspec sdk ^3.13.7)
flutter pub get
flutter analyze
flutter test
flutter run -d chrome        # or: flutter run -d web-server --web-port 8080 --web-hostname 0.0.0.0
flutter build web --release --wasm --no-web-resources-cdn --source-maps  # -> build/web (Skwasm + JS fallback, ADR-237)
python3 tool/fingerprint_web_bundle.py build/web  # content-hashed main.<hash>.dart.{js,wasm,mjs} + flutter_bootstrap.js (PR 6G, ADR-237)
python3 tool/fingerprint_icon_fonts.py build/web   # content-hashed icon font names (PR #23; immutable cache)
```

- **Codespaces / devcontainer** (`.devcontainer/`): Ubuntu 24.04 + Node 20 + gh; `post-create.sh` clones Flutter
  stable to `~/flutter`, enables web, installs `firebase-tools` and `flutterfire_cli`, runs `flutter pub get` and
  `npm install` in `tool/`. Ports 8080 (web-server), 4000 (Emulator UI), 8085, 9099.
- Without network/Firebase the app runs on `assets/seed/seed.json` (nothing to configure for UI work).
- Sentry (PR #24, ADR-034): debug runs report nothing unless you pass `--dart-define=SENTRY_DSN=<dsn>` (environment
  `debug`); release builds report to the project DSN unless `--dart-define=SENTRY_DSN=` (empty) switches it off.
  CI adds `SENTRY_ENVIRONMENT` (`production` / `preview` / `ci`), `GIT_SHA` and `APP_VERSION` (from `pubspec.yaml`).
- Useful `--dart-define`s: `RECAPTCHA_SITE_KEY=…`, `GEMINI_MODEL=…`, `APPCHECK_DEBUG=true`,
  `APPCHECK_DEBUG_TOKEN=<uuid>` (debug builds use the App Check debug provider automatically).
- Android: `flutter run -d <device>`. A published tag (`apk-v*`) must be signed with the release
  keystore (`ANDROID_REQUIRE_RELEASE_SIGNING=true`); Gradle refuses the debug key when that flag or a keystore
  path is set. Local and PR release builds with no keystore still use the debug key and must not be published.
  `applicationId` stays `com.asafrachurch.church_portal`. The stable certificate SHA-256 (since apk-v1.0.1) is
  `8e51051168246d44a66d11462d326824302a9015761613d993ee7dd2d0b97554`. apk-v1.0.0 was the Android Debug certificate
  and cannot be updated in place.

## Commands

| Task | Command |
|---|---|
| Static analysis | `flutter analyze` (lints: `package:flutter_lints/flutter.yaml`; excludes build/android/ios/web) |
| Unit + widget tests | `flutter test` (`test/domain_test.dart`, `features_test.dart`, `feature_gate_test.dart`, `test/admin/`, `seed_test.dart`, `media_test.dart`, `occasion_theme_test.dart` — every preset's contrast on panels / cards / scene / hero scrim / bars incl. the dark Holy Week scene and the hero verse, random admin palettes auto-corrected, legacy `burgundy`, Coptic Easter 1900–2099 + known years, Cairo-midnight switching, a stored legacy `heroVideos` map being ignored (ADR-036), and a rendered-text contrast walk of the public pages per preset; `occasion_admin_test.dart` — theme / video editors and save writes; `accessibility_test.dart` — WCAG contrast maths, 320 px × 200 % overflow sweep of every public route (ar + en), theme-preset propagation, semantics, `?lang=` sync, admin fixes; `phase3_test.dart` — PDPL consent, canonical + JSON-LD vs seed, `DeferredLoader` (load, retry) + deferred `/admin`/`/ask` and `AssistantGate` (no chunk while the assistant is off), saved-language precedence/persistence via a fake `LanguageStore`; `assistant_test.dart` (PR #19) — prompt scope / guardrails / new grounding, refusal swap, limits, history and model fallback with a fake `AssistantModel`, App Check provider selection, assistant settings, stable contact category ids, `/ask` with a fake model; `error_reporting_test.dart` (PR #24) — Sentry off without a DSN, DSN / environment / release resolution, `beforeSend` scrubbing (no user / IP / cookies / query strings / form or question text), the admin switch (off → nothing reaches a recording transport; events wait for the switch), assistant / content capture hooks, the Error reports card and owner-only test button). In a proxied sandbox set `NO_PROXY=127.0.0.1,localhost` or the test runner cannot reach its local websocket. |
| Regenerate seed | `python3 tool/gen_seed.py` → writes `assets/seed/seed.json`, `tool/known_seed_ids.json`, `tool/retired_seed_ids.json` (commit all three) |
| Bundle & deferred guard | `python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web` (hashes `main.dart.{js,wasm,mjs}`, writes `<meta name="app-boot-assets">`, verifies `main(.<hash>)?.dart.js` gzip `-9 <= 1,162,000 B`, optionally reports `.wasm`/`.mjs` sizes, `>= 6` part chunks (observed: 150), 26 deferred modules isolated with zero sourcemap leaks, 24 forbidden main sources, OpenType font integrity, and deduplicated `"Roboto"` family entry in `assets/FontManifest.json` with zero `duplicateAssets` across families — ADR-061 / ADR-077 / ADR-088 / ADR-123 / ADR-126 / ADR-128 / ADR-232 / ADR-237) |
| Web perf harness (ADR-121 / ADR-128) | `node tool/perf/run_lighthouse.mjs --url=https://maximos-domadios-church.web.app --runs=3` (3x mobile + 3x desktop median table across `/`, `/mass-schedule`, `/about` including `flutter-first-frame`/`app-content-ready` marks plus `lcpElement`, `duplicateTransfers`, `scriptEvalMs`, and `consoleErrors`; requires `npm install` in `tool/`) and `flutter build web --release --dump-info --source-maps && python3 tool/perf/top_libs.py build/web/main.dart.js.info.json` (`docs/perf/README.md`) |
| Rules tests (emulator, Java 11+) | `cd tool/rules_test && npm ci && npm test` (runs `firebase emulators:exec --only firestore --project demo-church-portal`) |
| Push sender tests (Node 22) | `node --test tool/push_sender.test.mjs` (RS256 minting, batchGet claim/retry, FCM limits, Spark budget) |
| Auth loader Chromium tests | `node --test web/auth_loader.test.mjs` (real headless Chrome via CDP; startup waits 60 s for the DevTools websocket and relaunches once on a fresh profile — `--no-sandbox` and `--disable-dev-shm-usage` are already on the launch) |
| Seed preview | `cd tool && npm install && node seed_firestore.js --dry-run` |
| Deploy (manual) | `flutter build web --release --wasm --no-web-resources-cdn --source-maps [--dart-define=RECAPTCHA_SITE_KEY=…] && bash tool/build_sitemap.sh build/web/sitemap.xml && python3 tool/fingerprint_web_bundle.py build/web && python3 tool/fingerprint_icon_fonts.py build/web && firebase deploy` (the sitemap step keeps the static `web/sitemap.xml` with a warning when `GOOGLE_APPLICATION_CREDENTIALS` is not set) (or `--only hosting`, `--only firestore:rules,firestore:indexes`) |

Admin tests live in `test/admin/<feature>_test.dart`; shared helpers in `admin_test_helpers.dart`.

## Seeding Firestore (`tool/seed_firestore.js`)

Auth: `GOOGLE_APPLICATION_CREDENTIALS=/path/key.json` or `gcloud auth application-default login`.

| Flag | Effect | Danger |
|---|---|---|
| *(none)* | `create()` each doc; **existing docs are skipped** (admin edits are safe). `settings` written last. | Safe |
| `--dry-run` | Print what would happen (checks existence) | Safe |
| `--only a,b` | Restrict to collections (`settings`, `meetings,activities`…; `none` = no content, e.g. with `--admin`) | — |
| `--fill-missing` | For existing docs, add only absent **top-level** fields, in a transaction (never changes existing values) | Low — but adds seed values (e.g. a new section key) to live docs |
| `--force` | **Overwrites whole documents** (batched `set`) **and deletes retired ids** (`retired_seed_ids.json`) unless edited in /admin (`updatedAt`/`updatedBy` present) | **HIGH — replaces everything edited in /admin for the seeded ids.** Never use on production without explicit approval and a backup/export |
| `--force` + `--fill-missing` | Refused (exit 2) | — |
| `--admin <uid>[:email]` | Create/merge `admins/{uid}` as **owner** | Grants full rights |
| `--admin-email <email>` | Find or create the Auth user, make it owner | Grants full rights |
| `--project <id>` | Default `asafra-church-portal` or `$GCLOUD_PROJECT` | — |

All dates are validated before the first write; `startsAt/endsAt/date/createdAt` strings → Timestamps.

> **Create-only is not harmless (verified in `tool/seed_firestore.js`, 4 Nov 2026):** without `--force` the seeder
> skips documents that **exist**, so any seeded document an admin has **deleted** is **re-created** from
> `assets/seed/seed.json`. Never run the Seed
> workflow (or `seed_firestore.js`) on production without explicit owner approval. Only `--only` (fewer
> collections) and `--dry-run` (no writes) reduce the blast radius; `--fill-missing` does **not** — it still
> creates every missing seeded document like the default run and, in addition, adds absent fields to existing
> ones (never changing a stored value). `--force` is never used on production.

### Seed workflow (`.github/workflows/seed.yml`, manual "Run workflow")
Runs in the **`production` environment** with the service-account secret. Inputs (passed via env, validated —
`only` must match `[a-z_,]`, email `[A-Za-z0-9@._+-]`):
- `admin` — `UID:email` → `--admin`.
- `admin_email` — `--admin-email`, then a step calls the Identity Toolkit `accounts:sendOobCode`
  (`PASSWORD_RESET`) with the public web API key so Firebase emails a set-password link.
- `only` — `--only`. `fill_missing` (bool) — `--fill-missing`. `force` (bool) — `--force` (**DANGER**, see above).
- Safe recipe after a release that adds new **top-level** settings fields (or to create `settings/features` if it is
  missing): `only=settings`, `fill_missing=true`. Nested keys (e.g. a new entry inside `sections`) are not added.

## CI/CD (`.github/workflows/`)

### `ci.yml` — `push` to `main`, every `pull_request`, and manual `workflow_dispatch`; concurrency `ci-<ref>` (`cancel-in-progress` enabled except on `refs/heads/main`)
Job **analyze-test-build** (ubuntu, 30 min): checkout → `subosito/flutter-action@v2` (pinned `flutter-version: '3.50.0'`, `channel: 'stable'`, cached) →
`flutter --version` → `flutter pub get` → `dart run tool/gen_cairo_tz.dart --check` (verifies `lib/domain/cairo_tzdata.dart` matches `package:timezone` `latest_10y.dart`) → check pinned `firebasejs/<ver>` preloads in `web/index.html` match `firebase_core_web` → `flutter analyze` → `flutter test` → `flutter build web --release`
(Sentry defines: `SENTRY_ENVIRONMENT=ci`, `GIT_SHA`, `APP_VERSION`, `SENTRY_DSN` when the variable is set) →
`python3 tool/fingerprint_web_bundle.py build/web` (hashes `main.dart.js` + `.map` and updates `flutter_bootstrap.js`, leaving `.part.js` untouched — ADR-088) → `node tool/check_web_bundle.mjs build/web` (ADR-061 / ADR-077 / ADR-123 / ADR-126 / ADR-128: asserts `main(.<hash>)?.dart.js` `gzip -9 <= 1,162,000 B`, `>= 6` part chunks, zero sourcemap leaks across 20 tracked deferred modules or 13 forbidden public-bundle sources, OpenType font integrity, and deduplicated `"Roboto"` with zero `duplicateAssets` in `assets/FontManifest.json`) → `python3 tool/fingerprint_icon_fonts.py build/web` → `node tool/gen_cf_headers.mjs build/web` (writes `build/web/_headers`, strips non-public files, ADR-234) → validate `seed.json` parses (node) → **`python3 tool/gen_seed.py` and `git diff --exit-code`** on `seed.json`,
`retired_seed_ids.json`, `known_seed_ids.json` (fails if you hand-edited the JSON or forgot to regenerate).
Job **firestore-rules** (15 min): Java Temurin 21 + Node 22 → `npm ci` in `tool/rules_test` → `npm test` (emulator) → `npm run test:hosting` → `node --test tool/gen_cf_headers.test.mjs web/csp_headers.test.mjs`.

### `deploy.yml` — push to `main` and PRs (`FIREBASE_PROJECT_ID=asafra-church-portal`)
1. **build** (skipped for fork PRs): Flutter **`3.50.0`** (`channel: 'stable'`, same pin in `android.yml`; remember to pin `deploy-dev.yml` when updating `dev`) → `pub get` → `flutter test` → `flutter build web --release`
   with the Sentry defines (PR #24: `SENTRY_ENVIRONMENT` = `production` on push / `preview` on PRs, `GIT_SHA` = the
   PR head or pushed SHA, `APP_VERSION` from `pubspec.yaml`, `SENTRY_DSN` only when the repo variable is set),
   with `--dart-define=RECAPTCHA_SITE_KEY` only on push builds when the repo variable is set →
   **sitemap from Firestore (PR #30, ADR-038):** Node 22 → `firebase-credentials` (`continue-on-error`) →
   `tool/build_sitemap.sh build/web/sitemap.xml` (read-only export + `dart run tool/gen_sitemap.dart` + XML check;
   any failure = `::warning::` and the static `web/sitemap.xml`) → remove key →
   **Sentry debug ID injection (ADR-163 / ADR-164)** (`continue-on-error: true`, `timeout-minutes: 5`: when `secrets.SENTRY_AUTH_TOKEN` is set, installs pinned standalone `sentry-cli` via `tool/install_sentry_cli.sh` with `curl` timeouts and SHA-256 verification and runs `sentry-cli sourcemaps inject build/web` before hashing; logs a `::notice::` when unset or a `::warning::` on failure without blocking deploy) → `tool/fingerprint_web_bundle.py` (hashes post-injection bytes) → `tool/fingerprint_icon_fonts.py` → **Sentry web source map upload** (`continue-on-error: true`, `timeout-minutes: 5`, ADR-164: reuses `"$RUNNER_TEMP/sentry-cli"` when `secrets.SENTRY_AUTH_TOKEN` is set and runs `sentry-cli sourcemaps upload --release church-portal@$APP_VERSION+${GIT_SHA:0:7} build/web`, defaulting to `kerollos-0e` / `church-portal` / `https://de.sentry.io`, logging a `::notice::` when unset or a `::warning::` on failure without blocking deploy) → **guarded `build/web/**/*.map` deletion** (`if: "!cancelled()"` + `[ -d build/web ]`, zero `.map` files in the artifact or Hosting, reinforced by `**/*.map` in `firebase.json` `hosting[0].ignore`) → `node tool/gen_cf_headers.mjs build/web` + `node tool/check_cf_asset_budget.mjs build/web` (20,000 files / 25 MiB, ADR-234) → artifact `web-build` (3 days) → **preview** job (deploys PR channel) → **cf-preview** (`wrangler pages deploy build/web --project-name=maximos-domadios-church --branch=pr-<n>`, skipped with a notice when Cloudflare secrets are unset) → informational **lighthouse** audit (`treosh/lighthouse-ci-action@v12`, preferring the Cloudflare Pages preview URL when present, otherwise the Firebase preview, and `/notifications`).
2. **deploy-live** (push to main, needs build **and deploy-rules** since PR #24 — a new app may write fields the
   old rules reject, so the rules go live first; environment `production`, URL the live site): download artifact →
   Node 22 → `./.github/actions/firebase-credentials` → `npx firebase-tools@latest deploy --only hosting:app,hosting:legacy-redirect`
   (app → `maximos-domadios-church`, 301 redirect config → old site `asafra-church-portal`) → remove key.
3. **deploy-rules** (push to main, `needs: [build, rules-test]` since PR #10 so rules/indexes deploy only after
   `flutter test` + release build **and** the Firestore rules emulator tests (`rules-test`, a copy of ci.yml's
   `firestore-rules` job that runs on pushes to main) pass; references `environment: production` since PR 1 — rules
   deploys need approval only once required reviewers are configured on that environment, an open task in
   `11-open-tasks.md`): credentials → `deploy --only firestore:rules,firestore:indexes`.
4. **preview** (same-repo PRs, needs build): `hosting:channel:deploy pr-<n> --only app --expires 7d --json` → parse URL → upsert
   one PR comment "Firebase Hosting preview" (github-script).
5. **deploy-cloudflare** (push to main, needs build): `npx wrangler pages deploy build/web --project-name=maximos-domadios-church --branch=main` when `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` are set; otherwise a `::notice::` skip. Does not replace Firebase `deploy-live`. Production URL: <https://maximos-domadios-church.pages.dev/>.
6. **cf-preview** (same-repo PRs, needs build): `wrangler pages deploy ... --branch=pr-<n>` and a plain-text PR comment with `https://pr-<n>.maximos-domadios-church.pages.dev`; skipped with a notice when the Cloudflare secrets are unset.

### `android.yml` — split APK builds & Sentry debug symbols
Builds signed (`apk-v*` tags) or debug-signed (PR / manual) split APKs with `--obfuscate --split-debug-info=build/symbols`, enforces APK size budgets, deletes the decoded keystore, and — when `secrets.SENTRY_AUTH_TOKEN` is set — runs a non-blocking Sentry upload step (`continue-on-error: true`, `timeout-minutes: 5`, ADR-164) that installs the pinned standalone `sentry-cli` binary via `tool/install_sentry_cli.sh` (with `curl` timeouts and SHA-256 verification), registers/finalizes release `church-portal@$APP_VERSION+${GITHUB_SHA:0:7}` (`releases new` / `releases finalize`), and uploads `build/symbols` via `debug-files upload --include-sources build/symbols` (ELF debug files match `libapp.so` frames by embedded GNU Build ID). When `SENTRY_AUTH_TOKEN` is unset, logs a `::notice::` and exits cleanly; on upload failure or timeout, emits a `::warning::` without blocking APK artifact upload or GitHub Release creation.

### `synaxarium.yml` — daily commemoration (PR #31, ADR-040)

Cron `10 16 * * *` and `10 22 * * *` (UTC) + manual. `node tool/fetch_synaxarium.js $RUNNER_TEMP/today.json`
(Katameros API, yesterday … +7; a null `copticDate` is computed locally by `copticDateOf`, ADR-046) → firebase-credentials → `node tool/publish_hosting_file.js … /data/today.json`
(clone the live Hosting version without that file, add it, finalize, release — no rebuild, no Firestore).
Concurrency group `hosting-live`, shared with `deploy.yml` → `deploy-live`. `deploy.yml`'s build also writes
`build/web/data/today.json` (fetch, else the live copy, else none). Re-run it from Actions if the file is stale.

### `.github/actions/firebase-credentials` (composite)
Normalises the service-account secret (first JSON object only, validates, `$RUNNER_TEMP/sa.json` 0600, exports
`GOOGLE_APPLICATION_CREDENTIALS`, never echoes) and primes firebase-tools' API-enablement cache (see `05-firebase.md`).

### Secrets & variables
| Name | Kind | Used by |
|---|---|---|
| `FIREBASE_SERVICE_ACCOUNT_ASAFRA_CHURCH_PORTAL` | secret | build (read-only sitemap export), deploy-live, deploy-rules, preview, seed |
| `RECAPTCHA_SITE_KEY` | repository **variable** (optional, not set yet) | live web build |
| `SENTRY_DSN` | repository **variable** (optional, not set — PR #24) | web builds in `ci.yml` / `deploy.yml` pass it as `--dart-define=SENTRY_DSN` when set; otherwise release builds use the public DSN constant `AppConfig.sentryDefaultDsn` (ADR-034) |
| `SENTRY_AUTH_TOKEN` | repository **secret** (required to enable symbol uploads) | Sentry auth token (`project:releases`, `org:read` scopes) used by `deploy.yml` (web source maps) and `android.yml` (Android `build/symbols`); when unset, both workflows log a `::notice::` and skip upload cleanly; on failure/timeout, emit `::warning::` without blocking deploys/releases (ADR-164) |
| `SENTRY_ORG` / `SENTRY_PROJECT` / `SENTRY_URL` | repository **variables** (optional) | Override defaults `kerollos-0e`, `church-portal`, and `https://de.sentry.io` (EU region) for `@sentry/cli` in `deploy.yml` and `android.yml` |
| `CF_WEB_ANALYTICS_TOKEN` | repository **variable** (optional — `ADR-130`) | `deploy.yml` production `main` builds inject it into `build/web/index.html` via `tool/inject_cf_analytics.mjs` before generating OG shells; omitted on PR previews |
| `CLOUDFLARE_API_TOKEN` / `CLOUDFLARE_ACCOUNT_ID` | repository **secrets** (Phase 2; unset in Phase 1) | `deploy.yml` jobs `deploy-cloudflare` and `cf-preview` for Pages project `maximos-domadios-church`. Token needs **Cloudflare Pages: Edit**. When unset, both jobs log a `::notice::` and skip without failing the workflow (ADR-234) |
| Environment `production` | GitHub environment | deploy-live, deploy-cloudflare, seed — add **required reviewers** (open task) |

## PR process

1. `git checkout main && git pull`, then a branch: `feat/…`, `fix/…`, `content/…`, `docs/…`.
2. Make the change **with tests**, **memory-bank updates** (see `00-README.md` update rules) **and
   `documentation/` updates** (PR #25): a PR that adds, removes or changes a feature, an admin screen / switch, a
   workflow or an operational step also updates the matching Arabic file in [`/documentation/`](../../documentation/README.md)
   (one file per feature + `operations.md`). Reviewers treat stale documentation like a stale memory bank: a bug.
3. Run `flutter analyze`, `flutter test`; if you touched rules or seed: `python3 tool/gen_seed.py` and the rules tests.
4. For code changes, run CodeScene `code_health_review` on changed files, confirm fixes with `code_health_score`, and pass `pre_commit_code_health_safeguard` before finishing (if CodeScene tools are unavailable, report the missing tools as a blocker instead of treating the safeguard as passed).
5. Push, open a PR to `main` (squash-merge is the norm; history so far: PR #1–#3 squashed).
6. Comment **`@coderabbitai review`** to trigger CodeRabbit. Address valid findings in follow-up commits (previous PRs
   ended with "Address CodeRabbit/Codex review" commits). CodeRabbit can be rate limited — don't block on it forever.
7. Wait for **CI** (`analyze-test-build`, `firestore-rules`) and **Deploy/build + preview** to be green; check the
   preview URL comment.
8. Squash-merge. The push to `main` deploys Hosting + rules automatically.
9. If the change needs data (new seeded docs or new top-level fields), run the Seed workflow with
   `only=<collection>` (+ `fill_missing=true` for existing docs) — never `force` on production without approval.

## Conventions

- Business logic in `lib/domain/` (pure Dart, no Flutter/Firebase imports) with unit tests; UI in `lib/ui/`.
- Import widgets from `package:material_ui/material_ui.dart`.
- All user-visible public strings in `lib/core/l10n.dart` `_strings` (`[ar, en]`), Arabic first; deferred / admin-only UI strings go in their chunk tables (`admin_strings.dart` via `registerAdminStrings()`, or per-chunk `registerStrings(...)`); content fields as `…Ar/…En`
  pairs rendered with `context.pick`. Times always via `TimeRangeText` / `time_format.dart`.
- Times `HH:mm`, weekdays ISO 1–7, all schedule math through `CairoTime` (never `DateTime.now().weekday` directly). If Egypt changes DST rules or `package:timezone` updates, regenerate `lib/domain/cairo_tzdata.dart` with `dart run tool/gen_cairo_tz.dart` (verified in CI by `--check` and `test/bundle_isolation_test.dart`).
- Models' `fromMap` must be tolerant (wrong types → defaults; never throw on bad data).
- Never invent church content; unknown facts stay `sample: true` and are documented in `docs/CONTENT_SOURCES.md`.
- Seed changes only in `tool/gen_seed.py`; removing a seeded id ⇒ add it to `retired`.
- Line length ~120 (devcontainer ruler). Keep `flutter analyze` clean.
- Never commit credentials (`.gitignore` blocks service-account JSON files).
- **Adding an image to another collection:** add `'image'` to its rules allow-list (the `common()` check validates
  it), `_imageField` to its `CollectionDef`, `final MediaImage? image` + `MediaImage.fromMap(m['image'])` to the
  model, and wrap its card's icon in `ItemImage(placeholder: <current icon>)`; add it to `imageCollections`.
- **Admin field groups (PR #12):** a `FieldDef` with `group: FieldGroup.details | media | contacts` renders in that
  collapsible card of `DocEditor` (default `basic`, always open). A list field that is heavy to validate in the
  rules (like `gallery` / `extraFields`) must be saved in its own write — add its key to `separatelySavedKeys`.

## Checklist — add a new section / collection end-to-end

Example: a new public collection `announcements` shown on `/news`.

1. **Model** — `lib/domain/models.dart`: class implementing `Hideable` (`visible` default true, `order`), tolerant
   `fromMap(id, map)`, optional `sample`.
2. **Section key** — `lib/domain/features.dart`: add to `Sections` (+ `all`, `labels`), to `routeSections` for the new
   route, optionally a `HomeBlocks` entry (+ `defaultOrder`, `labels`, `requires`).
3. **Repository** — `ContentRepository` method, `SeedRepository` (`seed.<name>`), `FirestoreRepository` (`_col`);
   `SeedData` getter in `seed_data.dart`.
4. **Provider** — `lib/state/providers.dart`: `StreamProvider` wrapped with `_public(...)`.
5. **Page & routing** — `lib/ui/pages/<name>_page.dart`; `GoRoute` in `router.dart` inside the `ShellRoute` (via
   `_page`); nav entry in `app_shell.dart` `navItems` (and Services menu indices if needed); directory card in
   `home_page.dart` `_directory`; footer links if relevant; `l10n` strings.
6. **Assistant** — add a block in `buildAssistantInstruction` guarded by `f.enabled(Sections.<key>)` (prefix
   `[UNCONFIRMED]` for sample items) and await the provider in `AssistantPage._awaitContent` (only while its section
   is on). Consider adding it to `AssistantSettings.defaultTopics` (the allowed-topics list) too.
7. **Admin** — `CollectionDef` in `admin_schema.dart` (fields, `titleKeys`, `orderable`, `icon`, `publicPath`); icon
   in `adminIcon`; choice labels `opt_*` in l10n if needed.
8. **Rules** — `firestore.rules`: add the collection to the public-read list, `validContent` list and dispatch,
   delete list; write `valid<Name>(d)` with `keysAllowed([...].concat(meta()))` + type/size checks; add the section key
   to `sectionKeys()` (and block key to `homeOrder`/`homeHidden` lists) in `validFeatures`.
9. **Seed** — `tool/gen_seed.py`: data dict + include in `seed` + section key in `settings.features.sections`;
   run `python3 tool/gen_seed.py`; commit `seed.json` + `known_seed_ids.json`.
10. **Tests** — domain tests for logic; `features_test.dart` (route guard); `feature_gate_test.dart` (page hidden when
    off); `test/admin/schema_test.dart` passes the rules/schema cross-check; `tool/rules_test` cases (valid/invalid writes).
11. **Docs** — update `04-data-model.md`, `05-firebase.md`, `06-features.md`, `07-admin-dashboard.md`, README tables,
    `docs/CONTENT_SOURCES.md` (sources/status), `10-decisions-and-history.md` timeline.
12. **Deploy data** — after merge, Seed workflow `only=<name>` (creates the new docs). No migration is needed for the
    new section key: a missing key means "on", and `--fill-missing` only adds absent **top-level** fields (it will not
    add a key inside the existing `sections` map anyway).

## Branding assets

All logos/icons come from the parish seal (new seal since PR #15). The master `assets/branding/seal_source.webp` is
the **round seal on a transparent background**, square, ≥ 1024 px, lossless. To change the logo, crop the artwork to
its outer ring (transparent outside), then `tool/gen_branding.sh [round-seal.(webp|png)]` (ImageMagick 7) rewrites
`assets/branding/seal.png` (384 px, quantised to a 256-colour palette with Pillow, ~27 KB — ADR-037; in-app
`ChurchSeal`, seal tab, drawer, footer, admin — the web splash shows the hero poster since ADR-037), `web/favicon.{ico,png}`, `web/favicon-16.png` (light unsharp, no blur),
`web/icons/Icon-{192,512}.png` (round, transparent), `Icon-maskable-{192,512}.png` (seal at 78% on `#470812`),
`apple-touch-icon.png` (on white), `web/og-image.jpg` (1200×630, seal on maroon; also the JSON-LD `image`) and
`android/.../mipmap-*/ic_launcher{,_foreground}.png` (+ adaptive icon XML, background
`@color/ic_launcher_background`) and `mipmap-*/launch_image.png` (Android launch screen, 128 dp). Commit the regenerated files. `test/branding_test.dart` checks the web
title/manifest/share tags, the files and the Hosting redirect config.
