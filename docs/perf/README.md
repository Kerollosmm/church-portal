# Web Performance Measurement Harness & Baseline (`docs/perf/README.md`)

Reproducible performance harness introduced in **P0 (`ADR-121`)** before changing runtime performance behavior.

## Commands

```bash
# 1. Install Lighthouse harness dependencies locally (tool/node_modules is git-ignored)
cd tool && npm install && cd ..

# 2. Run 3x mobile + 3x desktop Lighthouse audits across /, /mass-schedule, /about
node tool/perf/run_lighthouse.mjs --url=https://maximos-domadios-church.web.app --runs=3

# 3. Inspect dart2js bundle composition (--dump-info)
flutter build web --release --dump-info --source-maps
python3 tool/perf/top_libs.py build/web/main.dart.js.info.json
```

Notes:
- Raw per-run Lighthouse JSON output is saved under `.work/perf/lighthouse-<timestamp>.json` (git-ignored).
- `tool/perf/run_lighthouse.mjs` uses an isolated temporary user profile (`lh-church-*`) per run and passes `--disable-site-isolation-trials --disable-features=IsolateOrigins,site-per-process,RenderDocument` so Chrome/Edge 143+ keeps the Firebase Auth iframe / COOP navigation in the traced renderer and avoids false `NO_NAVSTART` trace failures.
- `web/index.html` records two `User Timing` marks (`performance.mark`):
  - `flutter-first-frame`: fired on `flutter-first-frame`.
  - `app-content-ready`: fired on `app-content-ready` (emitted by `ContentReady.signal()`).

## P0 Live Production Baseline (`https://maximos-domadios-church.web.app`)

Measured before any optimization changes (commit `45ae476` deployed on Hosting; 3 mobile + 3 desktop iterations per route, median values; raw artifact `.work/perf/lighthouse-2026-12-05T19-11-35-866Z.json`):

| Route | Preset | Perf | A11y/BP/SEO | FCP | LCP | TBT | First Frame | Content Ready | Total | main.js | bfcache |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `/` | mobile | 60 | 100/100/100 | 1.02s | 1.02s | 45018ms | n/a | n/a | 3.84 MB | 1022 KB | fail |
| `/` | desktop | 60 | 100/100/100 | 0.33s | 0.33s | 6150ms | n/a | n/a | 3.88 MB | 1022 KB | fail |
| `/mass-schedule` | mobile | 60 | 100/100/100 | 0.97s | 0.97s | 49512ms | n/a | n/a | 3.46 MB | 1022 KB | fail |
| `/mass-schedule` | desktop | 60 | 100/100/100 | 0.35s | 0.35s | 4058ms | n/a | n/a | 3.48 MB | 1022 KB | fail |
| `/about` | mobile | 60 | 100/100/100 | 1.03s | 1.03s | 49883ms | n/a | n/a | 4.45 MB | 1022 KB | fail |
| `/about` | desktop | 60 | 100/100/100 | 0.31s | 0.31s | 3444ms | n/a | n/a | 4.46 MB | 1022 KB | fail |

> **Live P0 User Timing verification (commit `a52434f`, `/`, 3 runs each, raw artifact `.work/perf/lighthouse-2026-12-05T20-37-10-558Z.json`):**
> - `/` mobile: Perf `60`, FCP `1.03s`, LCP `1.03s`, TBT `43386ms`, **`First Frame` `14.23s`**, **`Content Ready` `24.44s`**, Total `3.84 MB`, `bfcache: fail`
> - `/` desktop: Perf `63`, FCP `0.49s`, LCP `0.49s`, TBT `5076ms`, **`First Frame` `21.79s` (unreliable — recorded after `Content Ready`)**, **`Content Ready` `11.18s`**, Total `3.40 MB`, `bfcache: fail`

## P1 Optimization Changes (`perf/boot-critical-path`, `ADR-122`)

- **Non-blocking Sentry startup (`lib/data/error_reporting.dart`):** `ErrorReporting.run` launches `appRunner()` immediately without awaiting `SentryFlutter.init`, deferring SDK initialization until after the first frame (`+500ms`), buffering up to 16 pre-init captures, and skipping init if `settings/features.errorReporting` disables it first.
- **Boot resource priority (`web/index.html`, `tool/fingerprint_web_bundle.py`):** Firebase SDK `<link rel="modulepreload">` tags are marked `fetchpriority="low"`, and `fingerprint_web_bundle.py` idempotently injects `<link rel="preload" href="main.<hash>.dart.js" as="script" fetchpriority="high">` across `index.html` and route HTML shells.
- **Browser `bfcache` enabled (`firebase.json`):** HTML routes and bootstrap scripts switch from `no-cache, no-store, must-revalidate` to `no-cache, max-age=0, must-revalidate` (allowing back/forward cache restores—which resume without an HTTP request—while network requests revalidate via ETag).

> **Live P1 `/` verification (commit `a05c334`, 3 runs each, raw artifact `.work/perf/lighthouse-2026-12-05T23-09-19-045Z.json`):**
> - `/` mobile: Perf `60`, A11y/BP/SEO `100/100/100`, FCP `0.97s`, LCP `0.97s`, TBT `42145ms`, **`First Frame` `7.55s`** (down from `14.23s`), **`Content Ready` `17.33s`** (down from `24.44s`), Total `3.84 MB`, `main.js` `1023 KB`, **`bfcache: pass`**
> - `/` desktop: Perf `60`, A11y/BP/SEO `100/100/100`, FCP `0.32s`, LCP `0.32s`, TBT `5374ms`, **`First Frame` `6.60s`** (P0 `21.79s` baseline unreliable — comparison inconclusive), **`Content Ready` `10.77s`** (down from `11.18s`), Total `3.88 MB`, `main.js` `1022 KB`, **`bfcache: pass`**

## P2 Optimization Changes (`perf/l10n-font-icons-and-main-bundle`, `ADR-123`)

- **2-locale (`ar`/`en`) localization delegates (`lib/core/date_localizations.dart`, `lib/core/app_date_symbols.dart`):** Replaced `GlobalMaterialLocalizations.delegates` (all ~80 Flutter SDK locales + full `intl` date symbol tables) with `appLocalizationsDelegates`: `ArabicFlexibleDateLocalizationsDelegate` (`MaterialLocalizationAr` / `MaterialLocalizationEn` + custom `ar`/`en` `intl` date symbols), `AppWidgetsLocalizationsDelegate` (`ArabicWidgetsLocalizations` extending `DefaultWidgetsLocalizations`), and `AppCupertinoLocalizationsDelegate` (`ArabicCupertinoLocalizations` extending `cupertino_ui`'s `DefaultCupertinoLocalizations`). Excludes `generated_widgets_localizations.dart`, `generated_cupertino_localizations.dart`, and `generated_date_localizations.dart` from `main.dart.js`.
- **Defer secondary public pages (`lib/router.dart`, `lib/router_pages_web.dart`, `lib/router_pages_stub.dart`, `lib/ui/widgets/deferred_loader.dart`):** Deferred `about_page`, `activities_page`, `contact_page`, `custom_page`, `education_page`, `item_detail_page`, `mass_schedule_page`, and `public_services_page` on web (`dart.library.js_interop`) via `router_pages_web.dart`, keeping `main.dart.js` focused on `HomePage`. Non-web (`router_pages_stub.dart`) uses `DeferredLoader(..., immediate: true)` so VM/widget tests and mobile builds render synchronously without `FakeAsync` `loadLibrary()` stalls.
- **Tightened bundle budgets (`tool/check_web_bundle.mjs`):** `DEFAULT_MAX_GZIP_BYTES` lowered from `1,399,000 B` to `1,162,000 B`; `main.dart.js` reduced from `4,792,592 B` raw (`1,354,543 B` gzip-9) to **`3,836,799 B` raw (`1,127,607 B` gzip-9)** — `-955,793 B` raw / **`-226,936 B` gzip-9 (`-16.8%`)**. Program size (`--dump-info`) dropped from `6,280,407 B` to `5,740,640 B`.

> **Live P2 verification (commit `22892c0`, 3 runs each, raw artifact `.work/perf/lighthouse-2026-12-06T01-13-42-491Z.json`):**
> - `/` mobile: Perf `60`, A11y/BP/SEO `100/100/100`, FCP `1.01s`, LCP `1.01s`, TBT `52413ms`, `First Frame` `7.19s`, `Content Ready` `17.89s`, Total `3.69 MB`, **`main.js` `866 KB`**, `bfcache: pass`
> - `/` desktop: Perf `60`, A11y/BP/SEO `100/100/100`, FCP `0.32s`, LCP `0.32s`, TBT `6144ms`, `First Frame` `7.02s`, `Content Ready` `12.44s`, Total `3.73 MB`, **`main.js` `866 KB`**, `bfcache: pass`
> - `/mass-schedule`: mobile `Content Ready` `17.55s` (`3.35 MB`), desktop `21.76s` (`3.37 MB`), `100/100/100`, `bfcache: pass`
> - `/about`: mobile `Content Ready` `15.96s` (`4.30 MB`), desktop `8.61s` (`4.31 MB`), `100/100/100`, `bfcache: pass`

## P3 Optimization Changes (`perf/first-frame`, `ADR-124`)

- **Milestone WebP recompression (`tool/recompress_milestones.py`):** Recompressed `web/media/milestones/*.webp` in place (`<= 960px` wide, `<= 90 KB` each, preserving exact filenames for Firestore URLs), reducing total milestone asset weight from `921 KB` to `408 KB` (`-513 KB`).
- **Display-size image decoding (`lib/ui/widgets/item_image.dart`, `lib/ui/widgets/styled_image.dart`):** Added optional `cacheWidth`, `cacheHeight`, and `coverCacheSize` (`CoverResizeImage`) to `MediaImageView`, set `coverCacheSize` from `size * devicePixelRatio` in `ItemImage` (so square `BoxFit.cover` thumbnails size the shorter edge without upscaling landscape/portrait photos) and `cacheWidth` from `viewportWidth * devicePixelRatio` in `FittedCover`, and capped `FittedCover`'s blurred backdrop decode to `96px`.
- **Stop double saint pictures (`lib/ui/pages/home_page.dart`):** In `_PatronsTeaser`, when a patron saint has an uploaded `saint.image` (and `showImages` is true), skip rendering the bundled `saintMoses` / `saintMaximusDomadius` artwork both in the halo placeholder and in the wide side gutters; cards without uploaded images keep the exact existing appearance (Golden Rule 9).
- **Memoisation & post-ready deferral (`lib/domain/coptic_feasts.dart`, `lib/domain/sun.dart`, `lib/ui/widgets/golden.dart`, `lib/ui/widgets/today_widgets.dart`):** Memoised `copticFeastsOn` and `sunsetUtc` per calendar day; deferred `HeroStage._scheduleDesktopLayers()` (`hero_clip` / `hero_dom` chunk loads) until `ContentReady.whenIdle` on web so deferred hero chunks no longer compete before `app-content-ready`; wrapped `_PulseDot` in `RepaintBoundary`.
- **Always-on semantics & scroll framing (`lib/main.dart`):** P3's initial headless scroll check was invalid because headless Chrome rAF was capped at 40 Hz (`25 ms` tick). Re-measured on `flutter build web --profile` in **headed Chrome DevTools Performance** (`Tracing` `FireAnimationFrame` + Flutter `Frame` timeline phases at `400 px` and `1400 px`): Flutter `SEMANTICS (root)` took `p50 = 2.2 ms / p95 = 9.7 ms` (`400 px`) and `p50 = 2.5 ms / p95 = 10.3 ms` (`1400 px`), while total `FireAnimationFrame` work hit `p95 = 32.0 ms` (`400 px`) and `p95 = 44.8 ms` (`1400 px`), dominated by `COMPOSITING` + DevTools canvas flush (`Semantics` was absent from top 15 CPU hotspots), so `ensureWebSemantics()` stays enabled.

> **Live P3 verification (commit `b1c06e7`, 3 runs each, raw artifact `.work/perf/lighthouse-2026-12-06T12-06-41-349Z.json`):**
> - `/` mobile: Perf `60`, A11y/BP/SEO `100/100/100`, FCP `1.03s`, LCP `1.03s`, TBT `55213ms`, `First Frame` `7.81s`, `Content Ready` `19.01s`, Total `3.52 MB` (down from `3.69 MB`), `main.js` `867 KB`, `bfcache: pass`
> - `/` desktop: Perf `60`, A11y/BP/SEO `100/100/100`, FCP `0.50s`, LCP `0.50s`, TBT `7171ms`, `First Frame` `10.18s`, `Content Ready` `16.16s`, Total `3.57 MB` (down from `3.73 MB`), `main.js` `867 KB`, `bfcache: pass`
> - `/mass-schedule`: mobile `Content Ready` `22.97s` (`3.35 MB`), desktop `14.69s` (`3.37 MB`), `100/100/100`, `bfcache: pass`
> - `/about`: mobile `Content Ready` `18.26s` (`4.19 MB`, down from `4.30 MB`), desktop `11.08s` (`4.21 MB`), `100/100/100`, `bfcache: pass`
> - **Live `/` network profile:** `canvaskit.wasm` (`1.57 MB` transfer), `main.<hash>.dart.js` (`888 KB`), `firebase-firestore-pipelines.js` (`198 KB`), plus Firebase Auth on public `/` (`firebase-auth.js` `42 KB` + `__/auth/iframe.js` `95 KB` + `gapi_iframes` `36 KB` = `173 KB` transfer / `556 KB` parsed before `runApp()`).

## P4 Wasm Spike Evaluation (`perf/wasm-spike` — Not Adopted)

- **Build check:** `flutter build web --wasm --release` compiled cleanly with zero plugin blockers, producing `main.dart.wasm` (`4,956,552 B` raw / `1,848,693 B` gzip transfer) and `skwasm.wasm` (`3,593,715 B` raw / `1,227,197 B` gzip transfer).
- **Local Chrome comparison (`/` x3, `application/wasm` MIME, no `Cross-Origin-Embedder-Policy`):**
  - P3 JS local (`127.0.0.1:5053`): mobile `First Frame` `5.34s`, `Content Ready` `17.19s`, Total `4.37 MB`, BP `96`; desktop `First Frame` `10.44s`, `Content Ready` `22.71s`, Total `4.24 MB`, BP `96`.
  - P4 Wasm local (`127.0.0.1:5054`): desktop `First Frame` `4.55s`, `Content Ready` `9.20s`, `TBT` `3046ms` (`-59.5%` vs local JS), Total `4.79 MB`, **BP `77`**; mobile `First Frame` `4.55s`, `TBT` `16172ms`, **`Content Ready` `n/a`** (did not fire before trace end across all 3 runs), Total `4.42 MB`, **BP `77`**.
- **Decision:** **Not adopted (spike closed without merging).** While desktop `Content Ready` improved, mobile `Content Ready` failed to complete within the trace window, `skwasm.js` emitted a `SharedArrayBuffer` deprecation warning without COEP (dropping Lighthouse Best Practices to `77`), Wasm + Skwasm (`3.08 MB` gzip alone) pushed cold `/` transfer to `4.79 MB` (missing both the `<= 0.85 MB` main bundle and `<= 3.0 MB` cold transfer KPIs), and Sentry Wasm stack-trace degradation would also require owner sign-off.

## P5 Optimization Changes (`perf/lazy-firebase-js`, `ADR-125`)

- **Why Step B was needed over Step A:** Public Dart code already avoided `FirebaseAuth` (isolated inside deferred `/admin`, and App Check is already lazy for `/ask` via `ensureAppCheckActivated`). However, Flutter's generated `web_plugin_registrant.dart` registers `firebase_auth_web` at startup, causing `Firebase.initializeApp()` in `bootstrapFirebase()` to eagerly fetch `firebase-auth.js` (`42 KB`), `__/auth/iframe.js` (`95 KB`), and `gapi_iframes` (`36 KB`) (`173 KB` transfer / `556 KB` parsed) on public `/`.
- **Skip `auth` JS at initial boot (`web/index.html`):** Updated `window.flutterfire_ignore_scripts = ['messaging', 'auth'];` so `firebase_core_web` skips injecting `firebase-auth.js` during `Firebase.initializeApp()`.
- **Bootstrap guard (`lib/data/firebase_bootstrap.dart`, `firebase_bootstrap_auth_stub.dart`, `firebase_bootstrap_auth_web.dart`):** Added `isDeferredAuthInitFailure(...)` so `bootstrapFirebase()` remains live-ready (`FirebaseStatus(available: true, ...)`) on web only when the `[DEFAULT]` app succeeded and the failure matches deferred `FirebaseAuthWeb` JS interop initialization while `firebase-auth.js` was intentionally deferred (preserving the unavailable fallback for App Check/other errors).
- **Single-flight Auth JS loader (`lib/data/auth_loader.dart`, `auth_loader_stub.dart`, `auth_loader_web.dart`):** Added `ensureFirebaseAuthLoaded()` caching the in-flight `Future<void>` (bounded by 10 s `kAuthScriptLoadTimeout`, clearing on failure/timeout, and appending `?retry=N` on retries via `authScriptUrlForAttempt` so retries bypass any still-pending fetch or cached failure in the browser ES module map) and loading `firebase-auth.js` (`firebase_auth`, `??=` guarded) via `dart:js_interop` `importModule` on web only so import rejections surface immediately (no-op off web).
- **Admin gate & tests (`lib/ui/admin/admin_page.dart`, `test/perf_p5_test.dart`, `web/auth_loader.test.mjs`):** Added `adminAuthLoadedProvider` (`FutureProvider.autoDispose<bool>`, `retry: (_, _) => null`) inside deferred `/admin` to await `ensureFirebaseAuthLoaded()` before `adminRepositoryProvider` (`Provider.autoDispose`) constructs `FirebaseAuth.instance` (rendering a loading spinner while pending, `ErrorState` with Retry + Sentry telemetry on load error, and `adminUnavailable` only when Firebase is unconfigured), covered by `test/perf_p5_test.dart` and real Chromium CDP recovery tests in `web/auth_loader.test.mjs`.

> **Live P5 verification (commit `05c78d8`, 3 runs each, raw artifact `.work/perf/lighthouse-2026-12-06T15-59-34-060Z.json`):**
> - `/` mobile: Perf `60`, A11y/BP/SEO `100/100/100`, FCP `0.98s`, LCP `0.98s`, TBT `41772ms`, **`First Frame` `5.26s`** (approx. `-63.0%` from P0 `14.23s`), **`Content Ready` `14.62s`** (down from `24.44s` P0, **`-40.2%`**), Total `3.35 MB` (down from `3.84 MB` P0 / `3.52 MB` P3), `main.js` `868 KB`, `bfcache: pass`
> - `/` desktop: Perf `60`, A11y/BP/SEO `100/100/100`, FCP `0.32s`, LCP `0.32s`, TBT `4770ms`, **`First Frame` `5.80s`** (P0 `21.79s` baseline unreliable — comparison inconclusive), **`Content Ready` `9.30s`** (down from `11.18s` P0, `-16.8%`), Total `3.40 MB` (down from `3.88 MB` P0 / `3.57 MB` P3), `main.js` `869 KB`, `bfcache: pass`
> - `/mass-schedule`: mobile `Content Ready` `19.14s` (`3.18 MB`), desktop `11.00s` (`3.19 MB`), `100/100/100`, `bfcache: pass`
> - `/about`: mobile `Content Ready` `16.16s` (`4.02 MB`), desktop `13.55s` (`4.03 MB`), `100/100/100`, `bfcache: pass`
> - **Live `/` network check:** `0` requests to `firebase-auth.js`, `__/auth/iframe.js`, or `gapi_iframes` (saved `~173 KB` transfer / `556 KB` JS on public routes).

## Post-P5 Leftover-Bytes Pass (`perf/leftover-bytes`, `ADR-126`)

- **Eliminate `fonts.gstatic.com` fetches (`ActionChipButton` + `pubspec.yaml`):** Added `fontFamily: AppFonts.body` (`'Plex'`) to `ActionChipButton`'s `FilledButton.styleFrom(textStyle: ...)` (`lib/ui/widgets/cards.dart:725`) so Arabic chip labels never fall back to `NotoSansArabic`, and aliased `family: Roboto` in `pubspec.yaml` to the already-bundled `assets/fonts/IBMPlexSansArabic-Regular.ttf` and `assets/fonts/IBMPlexSansArabic-Bold.ttf` (`weight: 700`) so CanvasKit's `SkiaFontCollection.loadAssetFonts` skips fetching `Roboto` from `fonts.gstatic.com` with zero duplicate transfer. Kept all existing `.ttf` assets intact; verified `0` `fonts.gstatic.com` requests across `/`, `/mass-schedule`, `/about`, and `/contact` in AR & EN and intact RTL/LTR ligatures and diacritics across `320/400/1400 px`.
- **Defer `daily_verses.json` behind `ContentReady.whenIdle` (`lib/state/providers.dart`, `lib/ui/pages/readings_page.dart`):** Gated `dailyVersesProvider` on `dailyVersesIdleGateProvider` (`ContentReady.whenIdle` on web `kIsWeb`, immediate off-web; bounded by `ContentReady.maxWait` = `12 s` which triggers `ContentReady.signal()` + `afterIdle` if `contentReadyProvider` has not fired), moving the `162.6 KB` (`162,610 B` raw) JSON load ~3 s after `app-content-ready` in normal flow while `HeroVerse` holds `HeroVerse._loadingSlot` (`Key('heroVerseLoading')`, height `88` while pending, matching ~2-line verses) and `ReadingsPage` preserves fixed-verse priority while showing a `CircularProgressIndicator` (`versesLoading`) when seasonal (`seasonsProvider`) or daily verse resolution is pending.
- **`Icon-192.png` kept uncompressed (`web/icons/Icon-192.png`, `57,431 B`):** Loaded by `web/manifest.json` for PWA installability/Lighthouse checks. Pure lossless compression (`Pillow optimize=True, compress_level=9`) saves only `952 B` (below the `20 KB` threshold), and 256-palette quantization is lossy and was rejected.
- **Live post-deploy verification:** Verified in the final `6b8191a` suite (`0` `fonts.gstatic.com` requests, `0` duplicate `.ttf` transfers).

## Semantics Trim Pass (`perf/semantics-trim`, `ADR-127`)

- Kept `ensureWebSemantics()` always-on; wrapped purely decorative artwork, ornaments, icons, timeline rails, dividers, skeletons, and fallback placeholders in `ExcludeSemantics`; preserved loaded `MediaImageView` `semanticLabel` (`Semantics(container: true, image: true, excludeSemantics: true)`); and applied `MergeSemantics` only to `DirectoryCard` (single action) and static non-interactive text sub-blocks (`NextMassCard` summary, `PhoneRow` label/number, `_PatronsTeaser` name/bio, `CustomPageCard` title/subtitle, `Footer` identity/signature) — never across multi-action cards (`NextMassCard`, `LiturgyCard`, `PhoneRow`, `_QuickContacts`, `_ActivityCard`, `_FacilityCard`, `ChurchMap`, `AlertBanner`, `TopEventCard`).
- **Same-machine headed `--profile` scroll comparison (`flutter build web --profile`, Chrome `400x900` & `1400x900`, `40 Hz` virtual display vsync):**
  - `400 px` BEFORE (`c7979ff`): Flutter `Frame` `p50 = 13.27 ms` / `p95 = 25.15 ms` (`1` frame `> 50 ms`), `SEMANTICS (root)` `p50 = 2.14 ms` / `p95 = 10.29 ms` (`max = 26.32 ms`), `FireAnimationFrame` active `p50 = 18.21 ms` / `p95 = 35.10 ms` (`6` frames `> 50 ms`).
  - `400 px` AFTER (`perf/semantics-trim`): Flutter `Frame` `p50 = 11.91 ms` / **`p95 = 20.46 ms` (`-18.6%`, `0` frames `> 50 ms`)**, `SEMANTICS (root)` `p50 = 1.93 ms` / **`p95 = 7.68 ms` (`-25.4%`)**, `FireAnimationFrame` active `p50 = 15.96 ms` / `p95 = 28.98 ms` (`3` frames `> 50 ms`).
  - `1400 px` BEFORE (`c7979ff`): Flutter `Frame` `p50 = 15.83 ms` / `p95 = 28.86 ms` (`0` frames `> 50 ms`), `SEMANTICS (root)` `p50 = 3.30 ms` / `p95 = 12.67 ms`, `FireAnimationFrame` active `p50 = 23.16 ms` / `p95 = 45.07 ms` (`11` frames `> 50 ms`).
  - `1400 px` AFTER (`perf/semantics-trim`): Flutter `Frame` `p50 = 15.26 ms` / **`p95 = 27.23 ms` (`-5.6%`, `0` frames `> 50 ms`)**, `SEMANTICS (root)` `p50 = 2.60 ms` (`-21.2%`) / **`p95 = 11.98 ms` (`-5.4%`)**, `FireAnimationFrame` active `p50 = 22.50 ms` / `p95 = 41.53 ms` (`11` frames `> 50 ms`).
- **Status:** Merged in PR #253; final live harness & closeout completed in `docs/perf-final`.

## PSI LCP & Duplicate-Fonts Fix Pass (`fix/psi-lcp-and-duplicate-fonts`, `ADR-128`)

- **Desktop LCP hijack fix (`HeroStage` `<canvas>` migration):**
  - `HeroAmbientLayer` (`lib/ui/widgets/hero_ambient_web.dart`) now draws the 3-tile normal/mirrored/normal `clouds.webp` haze strip onto a single `<canvas class="hk-haze">` (`_buildHaze` / `_loadHazeImage` / `_drawHazeStrip`) instead of CSS `background-image` `<div class="hk-tile">` elements, preventing late HTML image LCP candidates while preserving bottom feather, `HeroAmbientSpec.hazeVeil`, RTL/LTR behavior, and `hk-paused` offscreen pause.
  - `HeroVideo` (`lib/ui/widgets/hero_video_web.dart`) now renders `assets/video/hero_clouds.mp4` frames onto `<canvas class="hk-video">` (`HtmlElementView.fromTagName(tagName: 'canvas')`) fed by an off-DOM `HTMLVideoElement` (`_createOffDomVideo`, throttled ~30 fps via `_minFrameIntervalMs = 32`), preventing `<video>`'s post-splash first frame (`#flt-pv-1 > video`) from hijacking Desktop LCP (~3.9s–21s) after `#splash` hides.
  - **Local `--release` verification on `/`:** Lighthouse verified Desktop LCP = **`0.24s`** (`<= 1.0s`), A11y = `100`, SEO = `100`, and CDP checks confirmed `0` `.hk-tile` divs, `0` attached `<video>` elements, and only `div#splash > h1` in LCP entries.
- **Eliminated duplicate/triple `.ttf` downloads:**
  - Removed the duplicate `Plex` family entry in `pubspec.yaml` and updated `AppFonts.body = 'Roboto'` in `lib/core/theme.dart` (aliased to `assets/fonts/IBMPlexSansArabic-Regular.ttf` and `assets/fonts/IBMPlexSansArabic-Bold.ttf` weight `700`), stopping CanvasKit's `SkiaFontCollection.loadAssetFonts` from fetching the same `.ttf` twice in parallel.
  - Replaced `<link rel="preload" as="font" crossorigin>` and `@font-face` rules in `web/index.html` with a single-fetch `Lalezar-Regular.ttf` `FontFace` registration (for `#splash h1`; `#splash` body uses `system-ui`) plus a one-shot `window.fetch` cache handoff (30s safety restore) so CanvasKit reuses the exact in-flight bytes (`0` duplicate wire `.ttf` transfers, `0` `fonts.gstatic.com` requests).
  - Updated `verifyFontManifest` (`findDuplicateFontAssets`, `duplicateAssets`) in `tool/check_web_bundle.mjs` (plus tests in `tool/check_web_bundle.test.mjs`) to fail if any font asset maps across multiple `FontManifest.json` family entries.
- **Splash `seal.png` evaluation (skipped):** Evaluated `assets/branding/seal.png` (`384x384`, `27,287 B` / `26.6 KiB`, shared with Flutter `ChurchSeal`/`SealTab`): lossless optimization saved `12 B` and downsizing to `208x208` saved `~14.5 KiB` (below the `15 KiB` net savings threshold) while degrading `3x` retina sharpness; left unchanged.
- **Lighthouse harness upgrade (`tool/perf/run_lighthouse.mjs` + `tool/perf/run_lighthouse.test.mjs`):** Now extracts and prints `lcpElement` (`LCP Element`), `duplicateTransfers` (`Dupes`: count + wasted bytes for wire transfers with `transferSize > 0`), `scriptEvalMs` (`Script Eval`), and `consoleErrors` (`Console Err`) across runs.
- **Status:** Merged in PR #254 (`ADR-128`) and verified live in the final `6b8191a` suite (`0` duplicate `.ttf` transfers, `0` console errors, Desktop LCP `0.34s`).

## Boot Ticker Deferral Pass (`perf/defer-boot-tickers`, `ADR-129`, PR #255)

- **Step B profiling root cause:** Live Chrome DevTools Performance profiling (`--disable-gpu`, Desktop `1350x940`) showed why Desktop `main.dart.js` burned more CPU than Mobile: continuous Flutter `AnimationController.repeat()` tickers (`HeroStage` Ken Burns, `SkeletonBox`, `_PulseDot`) and `CircularProgressIndicator` spinners (`FeatureGate`, `DeferredLoader`) pumped ~200 invisible `65ms` `createImageBitmap` frames behind `#splash` between `flutter-first-frame` and `app-content-ready`, burning `11.3s` CPU and starving Firestore `Listen/channel` for `+9.07s`.
- **Fix (`ADR-129`):** Added `ContentReady.whenSignalled` (bounded by `9s` `maxWait` matching `web/index.html`) and gated `SkeletonBox`, `BootSafeSpinner` (`FeatureGate` / `DeferredLoader`), `_PulseDot` (`whenIdle`), and `HeroStage` Ken Burns (`whenIdle`) on web (`kIsWeb`).
- **Live `--disable-gpu` Desktop `1350x940` trace comparison (`/`):**
  - `flutter-first-frame -> app-content-ready` gap: `11.72s` (before) -> **`1.94s` (`1,944 ms`)** (`8,288 ms -> 10,232 ms`).
  - `Listen/channel` start delay after `flutter-first-frame`: `+9.07s` (before) -> **`+0.80s` (`800 ms`)** (`9,088 ms` vs `8,288 ms`).
  - `FireAnimationFrame` between marks: `54` total (`7` `>= 1ms`), `tbtMs` `3,863 ms` (live trace).

## Final Live Lighthouse Verification (Commit `6b8191a`, 12 cold runs per route/preset)

| Route | Preset | Perf (med [min-max]) | A11y/BP/SEO | FCP (med) | LCP (med) | TBT (med [min-max]) | First Frame (med) | Content Ready (med) | Dupes | Errs |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `/` | mobile | `61` `[60-62]` | `100/100/92` | `1005ms` | `1005ms` | `15730ms` `[13797-25751]` | `7030ms` | `8951ms` | `0` | `0` |
| `/` | desktop | `60` `[60-60]` | `100/100/100` | `336ms` | `336ms` | `4215ms` `[2904-6000]` | `6381ms` | `8679ms` | `0` | `0` |
| `/mass-schedule` | mobile | `60` `[60-62]` | `100/100/100` | `1022ms` | `1022ms` | `15365ms` `[12711-23233]` | `6429ms` | `7836ms` | `0` | `0` |
| `/mass-schedule` | desktop | `60` `[60-60]` | `100/100/100` | `396ms` | `396ms` | `3171ms` `[2489-4645]` | `6722ms` | `8048ms` | `0` | `0` |
| `/about` | mobile | `60` `[60-62]` | `100/100/100` | `933ms` | `933ms` | `18196ms` `[15586-25199]` | `6184ms` | `7597ms` | `0` | `0` |
| `/about` | desktop | `60` `[60-62]` | `100/100/100` | `344ms` | `344ms` | `3476ms` `[2648-5665]` | `6338ms` | `8007ms` | `0` | `0` |

## Final KPI Summary (P0 Baseline -> Final `6b8191a`)

| KPI | P0 Baseline | Final (`6b8191a`) | Target | Status |
|---|---:|---:|---:|---|
| `/` mobile `app-content-ready` | `24.44s` | `8.95s` (`-63.4%`) | `-35%` (`<= 15.89s`) | **Met** |
| `/` desktop `app-content-ready` | `11.18s` | `8.68s` (`-22.4%`) | `-50%` (`<= 5.59s`) | **Missed** (CanvasKit + JS parse/init + live Firestore read before `ContentReady`; ADR-037) |
| `/` mobile `flutter-first-frame` | `14.23s` (see reliability note) | `7.03s` (`~-50.6%`, approx.) | — | Improved (approx.) |
| `/` desktop `flutter-first-frame` | `21.79s` (unreliable — after `Content Ready` `11.18s`) | `6.38s` (comparison inconclusive) | — | **Inconclusive** (unreliable P0 baseline) |
| `main.<hash>.dart.js` transfer (Lighthouse) | `1.05 MB` | `0.89 MB` (`870 KB` binary) | `<= 0.85 MB` | **Missed** (`+0.04 MB` over `0.85 MB` decimal transfer) |
| Cold `/` transfer (mobile / desktop) | `3.84 MB` / `3.88 MB` | `3.23 MB` / `3.28 MB` | `<= 3.0 MB` | **Missed** (`canvaskit.wasm` `1.57 MB` + `main.js` `0.89 MB`) |
| `bfcache` | `fail` | `pass` | `pass` | **Met** |
| Lighthouse A11y / BP / SEO | `100/100/100` | `100/100/100` (desktop), `100/100/92` (mobile `/`) | `100/100/100` | **Met** (desktop & `/mass-schedule`, `/about`); **Missed** (`92` mobile `/` SEO) |
| P3 scroll frame budget (headless) | — | Not measured (headless rAF capped at 40 Hz) | `p95 <= 16 ms`, no frame `> 50 ms` | **Not measured** |
| Home scroll (`400 px`, headed `--profile`, PR `#253`) | — | `p50 = 15.96 ms`, `p95 = 28.98 ms` (`FireAnimationFrame`, `3` frames `> 50 ms`; Flutter `Frame` `p50 = 11.91 ms`, `p95 = 20.46 ms`, `0` `> 50 ms`) | `p95 <= 16 ms`, no frame `> 50 ms` | **Missed** |
| Home scroll (`1400 px`, headed `--profile`, PR `#253`) | — | `p50 = 22.50 ms`, `p95 = 41.53 ms` (`FireAnimationFrame`, `11` frames `> 50 ms`; Flutter `Frame` `p50 = 15.26 ms`, `p95 = 27.23 ms`, `0` `> 50 ms`) | `p95 <= 16 ms`, no frame `> 50 ms` | **Missed** |

Measurement notes:
- **P0 `flutter-first-frame` reliability:** On P0 desktop (`lighthouse-2026-12-05T20-37-10-558Z.json`), `flutter-first-frame` (`21.79s`) was recorded *after* `app-content-ready` (`11.18s`), making the P0 desktop first-frame baseline unreliable and desktop first-frame comparisons inconclusive until a reliable baseline is available. On P0 mobile (`14.23s`), the mark preceded `app-content-ready` (`24.44s`), but because it comes from that same P0 instrumentation run, the mobile reduction (`~-63%`) is treated as approximate (`~`).
- **`main.js <= 0.85 MB` metric definition:** This target uses **Lighthouse HTTP wire transfer size** on Firebase Hosting (Brotli-compressed decimal `MB`, `1 MB = 1,000,000 B`: `1.05 MB` at P0 -> `0.89 MB` / `889,267 B` mobile & `889,496 B` desktop at P5; note that `tool/perf/run_lighthouse.mjs` prints binary KiB as `KB` in per-phase summaries: `1022 KB` -> `868–869 KB`). The separate `tool/check_web_bundle.mjs` on-disk `gzip -9` budget (`1,130,338 B` vs `1,162,000 B` ceiling) is a local CI guard and is intentionally excluded from this KPI row.
- **Headed `--profile` scroll measurement (`flutter build web --profile`):** Measured on `/` in headed Chrome (`400x900` and `1400x900`, wheel scroll down and back after `app-content-ready`) via CDP DevTools Performance tracing (`FireAnimationFrame` main-thread callback work and Flutter `--profile` `Frame` timeline phases). Note that the test host's virtual display vsync ticked at `40 Hz` (`idle rAF p50 = 25.0 ms`), so per-frame CPU duration (`FireAnimationFrame` / Flutter `Frame`) is reported instead of rAF tick interval. Breakdown at `400 px` (`345` Flutter frames): `BUILD p50=0.7ms/p95=1.1ms`, `LAYOUT p50=0.2ms/p95=0.9ms`, `PAINT p50=0.5ms/p95=3.0ms`, `COMPOSITING p50=6.0ms/p95=12.0ms`, `SEMANTICS p50=2.2ms/p95=9.7ms`. Breakdown at `1400 px` (`283` Flutter frames): `BUILD p50=0.3ms/p95=1.4ms`, `LAYOUT p50=0.2ms/p95=0.8ms`, `PAINT p50=1.1ms/p95=5.9ms`, `COMPOSITING p50=7.3ms/p95=13.2ms`, `SEMANTICS p50=2.5ms/p95=10.3ms`.

## P0 `--dump-info` Composition (`main.dart.js.info.json`)

Program size: `6,280,407 B` (libraries sum: `5,088,449 B`).

Top 15 packages:

| # | Package | Size (B) | Share | Libs |
|---:|---|---:|---:|---:|
| 1 | `package:church_portal` | 1,230,628 | 19.6% | 165 |
| 2 | `package:flutter` | 1,169,266 | 18.6% | 293 |
| 3 | `package:material_ui` | 921,740 | 14.7% | 137 |
| 4 | `dart:_engine` | 579,582 | 9.2% | 1 |
| 5 | `dart:core` | 114,767 | 1.8% | 1 |
| 6 | `package:sentry` | 100,119 | 1.6% | 122 |
| 7 | `package:cupertino_ui` | 89,906 | 1.4% | 21 |
| 8 | `package:flutter_localizations` | 74,822 | 1.2% | 4 |
| 9 | `package:sentry_flutter` | 65,532 | 1.0% | 70 |
| 10 | `dart:async` | 51,662 | 0.8% | 1 |
| 11 | `package:riverpod` | 51,545 | 0.8% | 9 |
| 12 | `dart:_js_helper` | 50,926 | 0.8% | 1 |
| 13 | `dart:ui` | 42,374 | 0.7% | 1 |
| 14 | `package:intl` | 38,897 | 0.6% | 17 |
| 15 | `package:cloud_firestore_platform_interface` | 38,616 | 0.6% | 35 |

Key findings from the P0 baseline:
1. **Main-thread TBT dominates mobile (`45.0s–49.9s`) and desktop (`3.4s–6.2s`):** Initial HTML splash paints quickly (`FCP 0.97s–1.03s` mobile, `0.31s–0.35s` desktop), while Flutter + CanvasKit + Sentry + localization initialization block the main thread.
2. **`bfcache` fails across every route** (`firebase.json` still sends `Cache-Control: no-cache, no-store, must-revalidate` on HTML documents).
3. **Full Flutter localization tables (~419 KB combined across Material/Widgets/Cupertino) and `sentry`/`sentry_flutter` (`165,651 B`)** stand out as concrete P1–P2 optimization targets.
