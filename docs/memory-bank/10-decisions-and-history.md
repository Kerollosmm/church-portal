# 10 — Decisions (ADR-style) & history

Format: context → decision → consequences. Add a new ADR for every non-obvious choice; never rewrite old ones —
supersede them.

## ADR-001 — Public directory, not a church management system
- **Context:** the PRD's core insight — earlier efforts built heavy ERP/CSMS systems nobody needed.
- **Decision:** read-only public portal; only admins authenticate; no member data.
- **Consequences:** tiny data model, public-read rules, near-zero cost; any member/attendance feature is out of scope
  unless re-approved (privacy/PDPL).

## ADR-002 — Flutter (web + Android) + Firebase
- **Decision:** one Flutter codebase; Firebase Hosting, Firestore, Auth, App Check, AI Logic.
- **Consequences:** fast to build and host for free; trade-offs are web first-load size and weak SEO (canvas). Mitigated
  partly by `web/index.html` meta tags + splash; static HTML shell/JSON-LD not done (open task).

## ADR-003 — Arabic-first RTL with English toggle; shareable `?lang=en`
- **Decision:** default locale `ar`; English via toggle; `?lang=en` read at startup and kept in sync by the router
  redirect; `<html lang>` synced; no `dir="rtl"` in `index.html` (breaks the map iframe platform view).
- **Consequences:** language is not stored on the device (only in the URL).
  *Superseded for web language storage by ADR-019 (`localStorage`); still true for the native apps.*

## ADR-004 — All schedule logic in Africa/Cairo via the IANA database
- **Decision:** `CairoTime` (package `timezone`) for every "now"/weekday/date; seed instants generated with
  `ZoneInfo("Africa/Cairo")`.
- **Consequences:** visitors with phones on other zones see correct times; DST (Egypt EEST) handled; never use
  `DateTime.now().weekday` directly.

## ADR-005 — Pure-Dart domain layer
- **Decision:** `lib/domain/` has no Flutter/Firebase imports; all rules (next mass, seasons, alerts, clinics, phones,
  contact validation, toggles, assistant prompt) are unit-tested there.

## ADR-006 — Seasons replace regular services per occurrence window
- **Context:** naive "season active today ⇒ replace the whole day" broke days where a season starts mid-day.
- **Decision (PR #1 review):** a seasonal service counts only if it starts inside its season's `[startsAt, endsAt]`, and
  it replaces only regular services that start inside that window; replacement is decided on all seasonal services
  (Holy Week hours suspend weekday masses) before filtering by type.

## ADR-007 — Offline/unconfigured fallback to bundled seed
- **Decision:** `assets/seed/seed.json` == the Firestore seed; app never crashes when Firebase fails; if
  `settings/church` is missing the whole app uses the seed; per-stream fallback on errors; footer notice when on seed.
- **Consequences:** `gen_seed.py` is the single source of the seed; CI enforces the generated file is committed;
  `seed_firestore.js` writes `settings` last.

## ADR-008 — Seed safety: create-only by default, retired ids, known ids
- **Decision:** default seeding skips existing docs; `--force` overwrites but deletes retired ids only if not edited in
  /admin; `--fill-missing` adds absent top-level fields in a transaction; `--force` + `--fill-missing` refused;
  `known_seed_ids.json` (grow-only) + `retired` list asserted by `gen_seed.py` and tests.
- **Consequences:** admin edits are never clobbered accidentally; removing a seeded id requires retiring it.
  **Caveat (noted in PR #25):** create-only means a seeded document an admin **deleted** comes back on the next
  seed run (it no longer exists, so it is created again) — e.g. the 11 placeholder clinics the owner deleted on 3 Nov 2026.
  Deleting in /admin is therefore only durable while nobody seeds that collection. To make a deletion survive
  seeding, remove the doc from `tool/gen_seed.py` **and** list its id under the collection's key in the `retired`
  dict there (the generator asserts every known id is either still seeded or retired, and writes
  `tool/retired_seed_ids.json`), then regenerate the seed.

## ADR-009 — No invented content; `sample` flag
- **Decision (PR #2):** replace sample data with verified data; anything unverified stays as clearly labelled
  placeholders (`sample: true`, badge, page notice, assistant `[UNCONFIRMED]`); sources in `docs/CONTENT_SOURCES.md`.

## ADR-010 — Contact form abuse control without auth
- **Decision:** client validation + honeypot + client limiter (60 s, 3/h) + **server global throttle** via
  `meta/contact_rate` written in the same batch (rules: `lastAt == request.time`, ≥ 20 s apart) + strict field
  validation; create-only for the public.
- **Consequences:** two visitors submitting within 20 s → the second is rejected (acceptable at parish scale).
- **Update (PR 1, SEC-01):** the throttle doc also stores `lastMsgId` = the id of the message created in the same
  batch; the rules require that message to be new (`!exists` before, `existsAfter`), so the throttle can no longer be
  pinged on its own to block the form. Cooldown lowered to **10 s**. A client timeout no longer clears the form or
  promises delivery (BUG-06).

## ADR-011 — Two admin roles; editors manage settings too
- **Context:** business case wanted settings, flags and message deletion owner-only.
- **Decision (PR #3):** `owner` manages admins (never themselves, so an owner always remains); `editor` can edit all
  content, `settings/church`, `settings/features` and the inbox. Missing role = editor.
- **Consequences:** simpler rules; trust editors more. Revisit if the church wants stricter separation (would need
  `isOwner()` on `settings/*` and message delete, plus UI gating).

## ADR-012 — Validated writes with key allow-lists that tolerate legacy fields
- **Decision:** per-collection allow-lists; creates use only allowed keys, updates may only *change* allowed keys
  (`diff().affectedKeys()`); admin edits write only changed fields (`changedFields`). `str()` helper on big settings docs
  to stay under the rules' 1000-expression budget.

## ADR-013 — Feature toggles in one streamed doc
- **Decision (PR #3):** `settings/features` holds section on/off, home layout, hero texts, banner, theme; missing key =
  on; a switched-off section disappears everywhere including the assistant prompt; routes show "not available";
  gated pages wait for the doc to avoid flashes.

## ADR-014 — Assistant gated by App Check and grounded on live content
- **Decision:** Gemini (`gemini-2.5-flash`, Developer API) via Firebase AI Logic; system prompt built from the live
  content of enabled sections; App Check enforced, so the assistant is hidden when App Check is not active (no
  reCAPTCHA key, preview channels).
- **Consequences:** the assistant is currently hidden on the live site until `RECAPTCHA_SITE_KEY` is set.
- **Amended by ADR-029 (PR #19):** reCAPTCHA **Enterprise** provider (key set Nov 2026), default model
  `gemini-3.1-flash-lite` (admin-editable), fixed church-only scope.

## ADR-015 — Deploy with firebase-tools CLI and a tolerant credentials action
- **Context:** `FirebaseExtended/action-hosting-deploy` and a secret with stray trailing characters broke PR deploys;
  the deploy SA lacks `serviceusage.services.get`.
- **Decision (PR #1):** composite action `.github/actions/firebase-credentials` (first JSON object only, 0600 file,
  primes the API-enablement cache); `npx firebase-tools@latest` for live/rules/preview; preview builds without the
  reCAPTCHA key.

## ADR-016 — Path URL strategy + Hosting SPA rewrite
- **Decision:** `usePathUrlStrategy()` for clean URLs; Hosting rewrites `**` → `/index.html`; `no-cache` on HTML/JS
  because Flutter bundles are not content-hashed.

## ADR-017 — Optional images stored inline in Firestore (Spark), Cloud Storage later
- **Context (PR #5):** the church wanted photos on priests, saints, milestones, activities, alerts and seasons, but
  **as an optional extra, not a core feature**. The project is on **Spark**; Cloud Storage for Firebase needs
  **Blaze** (Spark projects cannot provision or access a bucket —
  <https://firebase.google.com/docs/storage/faqs-storage-changes-announced-sept-2024>).
- **Decision:** an optional `image` map on each supported content doc (`source: url | inline | storage`). Admins
  either paste an https URL, or upload from the device: the client resizes (≤ 800 px) and compresses (~250 KB target,
  700 KB hard cap) and stores base64 in a **separate** `media/{id}` doc so list queries stay light and each card
  fetches its own bytes lazily (memory-cached). Access goes through `MediaRepository`
  (`FirestoreMediaRepository` now; `StorageMediaRepository` stub chosen by `--dart-define=MEDIA_BACKEND=storage`).
  A `media` section toggle hides every image. Rules validate the map in the shared `common()` and cap
  `dataBase64` at 950,000 chars (Firestore's doc limit is 1 MiB). Web uses canvas (WebP) to avoid shipping a Dart
  image codec in the web bundle; Android/tests use the `image` package.
- **Consequences:** works on the free plan; each inline image costs one read per visitor session (counts toward 50K
  reads/day) and ≤ ~950 KB of Firestore storage (1 GiB free); orphan `media` docs are deleted best effort.
  Priests' old `photoUrl` stays readable as a fallback.
- **Switching to Cloud Storage after a Blaze upgrade:** (1) upgrade + budget alert, enable Storage in the console;
  (2) `flutter pub add firebase_storage` and implement `StorageMediaRepository.upload/delete`
  (`ref('media/<id>.<ext>').putData(...)` → `getDownloadURL()` → `MediaImage(source: 'storage', url, mediaId)`);
  (3) add `"storage": {"rules": "storage.rules"}` to `firebase.json`, review the draft `storage.rules`, deploy
  (`firebase deploy --only storage`; give the deploy SA *Firebase Rules Admin* for Storage too); (4) build with
  `--dart-define=MEDIA_BACKEND=storage` (CI: add it to `deploy.yml`). Existing inline images keep rendering; migrate
  them later by re-uploading if wanted, then delete the `media` docs.

## ADR-018 — Rebrand: full church title, parish seal, new Hosting domain with 301 from the old one
- **Context (PR #6):** the church asked for its own name instead of «كنيسة العصافرة», its official seal as the logo,
  and a domain that carries the church's name. A Firebase project's default Hosting site id (`asafra-church-portal`)
  cannot be renamed.
- **Decision:** display title «كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود» / "St. Maximus & Domadius
  and St. Moses the Black Church" (`appName`), short «كنيسة مكسيموس ودوماديوس» (`appShort`, manifest `short_name`,
  Android label). Headers use the seal + short name on phones (max two lines, ellipsis) and add the admin-editable
  full name on wide screens. A **second Hosting site `maximos-domadios-church`** serves the app (https://maximos-domadios-church.web.app); the old default
  site gets a tiny config that **301-redirects every path** (regex `^/(.*)$` → `/:1`) so old links/bookmarks/QR codes
  keep working. Hosting targets `app` / `legacy-redirect`; previews only for `app`. Icons are generated from the seal
  by `tool/gen_branding.sh` (maroon `#470812` sampled from the seal for maskable/adaptive backgrounds and the PWA
  `theme_color`; manifest `background_color` stays cream `#FBF6EC` to match the HTML splash). No static
  `<link rel=canonical>` in the SPA shell (it would point every route at `/`); `og:url` is the home page.
  *Superseded for the canonical by ADR-019 (PR 3 of the review plan).*
- **Consequences:** Auth authorized domains include the new domains (needed for admin sign-in); a future reCAPTCHA
  key must list the new domain; `authDomain` stays on `asafra-church-portal.firebaseapp.com` (email/password only).
  Firestore `settings/church.nameAr/nameEn` remain the admin-editable source for the full name once loaded.

## ADR-019 — Review plan PR 3: PDPL consent, static canonical + JSON-LD, deferred routes, saved language
- **Context:** the review plan's PR 3 (`feat/phase3-compliance-seo-perf`), followed exactly at the owner's request.
- **Decision:** (1) the contact form shows a PDPL privacy notice and requires an unticked consent checkbox
  (`ContactField.consent`); consent is validated client-side only and not stored, so `firestore.rules` and the
  message shape are unchanged. (2) `web/index.html` gets a static `<link rel="canonical"
  href="https://maximos-domadios-church.web.app/">` and a verified `Church` JSON-LD block. This reverses ADR-018's
  "no static canonical": the owner chose the plan's static tag knowing it points every SPA route at `/`
  (per-route canonical stays an open task). (3) `/admin` and `/ask` are `deferred as` imports wrapped in
  `DeferredLoader`, so the public bundle no longer carries the dashboard or the AI SDK; `/ask` downloads its chunk
  only once settings say the assistant is on (`AssistantGate`). (4) The language choice is
  saved in `localStorage` (`church_portal_lang`) through a conditional import on the existing `package:web` (no new
  dependency); startup precedence `?lang=` → saved → Arabic; only `toggle()`/`set()` save, URL-driven changes do not.
- **Consequences:** JSON-LD duplicates `settings/church` facts and must be edited by hand when they change (a test
  pins it to the seed). Deferred chunks add one extra request on the first `/admin` / `/ask` visit. Native apps
  don't remember the language yet.
- **Amended by PR #10:** the static `/` canonical stays in `web/index.html` as the starting value, but Flutter now
  rewrites `<link rel="canonical">` per route (`setDocumentRouteMeta`) and swaps it for
  `<meta name="robots" content="noindex">` on `/admin`, the 404 page and switched-off sections (Google advises against
  combining `noindex` with a canonical elsewhere). `web/sitemap.xml` comments out `/clinics` while the clinics
  section is off.

## ADR-020 — Item detail pages & site-wide header/footer customization (PR #11 data/rules/grounding, PR #12 admin, PR #13 public UI)
- **Context:** the customization plan (PRs #11–#13) gives admins optional rich detail pages on 7 collections (long
  text, up to 15 custom fields, up to 8 gallery photos, contacts and social links) plus per-page header/intro overrides
  and footer options (FR-G-04), with zero change for existing documents. PR #11 lands the domain models
  (`ItemDetails`, `CustomField`, `PageCustom`, `FooterConfig`, prefix-aware `sectionsForPath`), the rules, the seed
  maps and the assistant grounding; PR #12 the admin editor, PR #13 the public pages.
- **Decision:** every new toggle defaults to today's behaviour (`detailsEnabled: false`, images/contacts/socials on);
  no duplicate inputs (clinics keep `bookingPhone`, facilities `phone`, activities `link`, meetings their
  Facebook/WhatsApp URLs); the seed adds only `pageHeaders: {}` and the default `footer` map.
  **Rules within the 1,000-expression cap:** the plan's per-field / per-item checks were measured far over the cap
  (two gallery images or four page headers already failed), so writes now validate **only the keys they create or
  change** (a stored value was validated when it was written), and text fields / list items are checked on one
  U+001F-joined string with regexes. Trade-offs: gallery items' `w`/`h` are not range-checked; extraFields rows must
  carry their 4 keys (extra keys not rejected) and need a title starting with a non-space (the form trims); page
  headers carry exactly 6 keys; new detail text keys reject `null` (the form writes `''`). Optional text fields are
  read inline as `(d.get(k, null) == null ? '' : d.k)` so non-strings are still rejected (review fix; a helper
  function was measured too expensive). A single write cannot carry both full lists — PR #12 saves the gallery
  and the custom fields in their own updates.
  The assistant grounds detail text, custom fields, contacts and links only for `detailsEnabled` items (an unpublished
  draft never reaches it), respects `showContacts` / `showSocials` (+ the socials section) also for the items' existing
  phones and links, and never sees image data.
- **Consequences:** production `settings/features` needs `seed_firestore.js --fill-missing` (or one admin save) to
  carry the new maps — missing means defaults, so nothing breaks meanwhile. Rules measurements and the margins are in
  `05-firebase.md`.
- **PR #12 (admin studio):** fields carry a `FieldGroup` (`basic` open; `details`, `media`, `contacts` collapsible
  cards with `maintainState: true`, auto-opened on a validation error); each collection's own phone / link field moves
  into *Contacts* (no duplicate keys). The editor saves in up to three writes (`splitSavePayload`: other fields →
  `gallery` → `extraFields`); a failed later write keeps the earlier ones (a retry sends only the rest) and deletes
  only the uploads nothing saved references. `FeaturesScreen` likewise writes `pageHeaders` on its own
  (`featuresSaveWrites`) — the whole doc plus 8 page headers in one write was measured over the cap. Writes merge with
  `mergeFields` (map fields replaced, so a reset page header is removed). Not atomic by design: an interrupted save
  leaves a valid document with part of the edit, shown as still unsaved in the form.
- **PR #13 (public pages):** 7 flat detail routes inside the shell (`DetailKind` in `domain/item_detail.dart`);
  `ItemDetailPage` resolves the item from the list stream (no extra read) and gates it purely (`detailStateFor`:
  unavailable unless visible + `detailsEnabled`, clinics also active; priests also need their status section),
  with `setDocumentRouteMeta` (indexable only when available). Cards stay unchanged while `detailsEnabled` is off;
  when on, a labelled Details link + a pointer-only card tap (`DetailTapArea`, no nested screen-reader button) and
  no zoom on the small avatar. `showContacts` / `showSocials` (+ socials section) gate the card buttons too, so an
  item's contact/link switches hide them everywhere (the activity link is now hidden while socials are off).
  The phone Back arrow is parent-aware (`parentRouteOf`); milestones go back to Home, where their cards are.
  Page header overrides replace the built-in title/subtitle **only in the language they are written in**; intro
  notes use `context.pick`. The footer renders the FR-G-04 options (phones need `contactInfo`, socials `socials`);
  no site-wide "last updated" date (nothing tracks one).

## ADR-021 — Detail pages are opt-out; the detail page always shows the item's own info (PR #14)
- **Context:** after PR #13 an admin filled the family meeting's details, extra field, gallery and WhatsApp, but
  tapping its card did nothing: `detailsEnabled` defaulted to `false` and the editor saves only changed fields, so
  the switch was never written (live read, 2 Nov 2026). Every card on the site was inert until an admin found a
  switch in a collapsed group.
- **Research:** NN/g — a card is a short entry point to further details on a separate page, and the whole card is
  usually the click target (nngroup.com/articles/cards-component); Material 3 — on compact screens selecting a
  list item opens a page with the details (m3.material.io/components/lists/guidelines, list-detail canonical
  layout: one pane below 600 dp); accessible-card patterns — big hit area, chevron/visible link affordance, single
  labelled link for screen readers, inner buttons stay operable (dap.berkeley.edu accessible card patterns,
  developer.chrome.com card guidance); Google Calendar template links take `ctz` + `recur=RRULE:…`
  (interactiondesignfoundation.github.io/add-event-to-calendar-docs).
- **Decision:** missing `detailsEnabled` = **on** (model, admin `missingBool`/`newBool` true, admin badge/link);
  only an explicit `false` hides the page and the card link. Firestore rules unchanged (type check only). The page
  always carries the item's own info as labelled key facts, then summary, long text, custom fields, gallery,
  contacts, links; quick actions add to calendar (weekly items), directions (on-site items, `contactInfo` on) and
  share (copy canonical link); "More in this section" from the same list (no extra reads). Cards stay uncluttered —
  details live on the page.
- **Consequences:** every visible item is a shareable, indexable page; the assistant grounds detail text for every
  item that has some unless switched off; existing explicit `false` values keep hiding pages. Admins who saved
  `showDetailImages: false` keep photos hidden on that page (their choice).

## ADR-022 (revised 3 Nov 2026; accepted, merged with PR #15) — "Golden hour" visual identity (branch `design/coptic-identity`)

- **Context:** the team found the UI generic ("AI-slop") and not business-ready. A first draft ("Iconostasis": flat
  plaster wall, Naskh/Marcellus, 4 px radii, oxblood `#7B2216`) was reviewed and **replaced**: the team wanted the site
  to look like the parish's own posters (`work/design/poster_refs/`).
- **Decision (proposed):** poster identity — church in golden-hour clouds (Gemini-painted art, decorative only),
  heavy maroon **Lalezar** titles with a small red **Aref Ruqaa** accent word, subtitle ribbons, translucent warm
  panels (20 px radius, soft shadow), saints in gold halos over the Nile, IBM Plex Sans Arabic body; default primary
  preset `burgundy` = poster maroon `#6E1C1C`; grouped nav (Home · About · Church services ▾ · Ask · Contact + "Mass
  times" CTA). Hero motion (drift, light rays) and a muted clouds video loop (`video_player`) behind the admin switch
  **`settings/features.heroMotion`** (bool, default on; rules accept only a bool); visitors' reduced-motion and
  save-data settings always win. Fonts and art are bundled assets (no runtime fetch).
- **Layout pass (3 Nov 2026):** `ResponsiveGrid` is 1/2/3 columns (phone/tablet/desktop) on its own width, full width
  and start-aligned in RTL; content max width 1200; `Space` tokens; cards size to their content and optional fields
  collapse with their gaps (`TimeRangeText` renders nothing without a time). Tests at 320/390/1440 px × 1×/2× text.
- **Status:** approved by the team on 3 Nov 2026 ("The UI looks amazing") and squash-merged as PR #15; direction
  doc `docs/design/direction.md`.
- **Seamless hero (PR #15 final round):** phone screenshots showed hard rectangular edges in the hero (a vertical
  line on the right, a horizontal line near the buttons, a lighter box behind the title, a line where the hero ends).
  Causes: the gold haze was two non-tileable texture tiles side by side at 70 % height (moving vertical seam +
  horizontal bottom edge); `TextScrim` was a circular `RadialGradient` clipped to its rectangular text box (still
  ~45 % alpha at the box's top/bottom edge); the bottom fade ended at 95 % cream on a textured backdrop. Fix: every
  stage layer is `StackFit.expand` over the whole hero (outside the 1200 px cap); the haze is a mirrored strip
  (A · mirror(A) · A, drift 2 widths per minute — seamless and loop-exact) under a vertical alpha ramp; rays have a
  blur mask; `TextScrim` paints an elliptical radial glow that bleeds 56/40 px past the text and reaches 0 alpha
  inside its own bounds; the stage dissolves to **transparent** at the bottom (`BottomFeather`, `ShaderMask` dstIn: a
  smoothstep ramp from 62 % to 100 % of the height — a linear ramp's slope break reads as a line — and the last 2 px
  trimmed, because on the web the partially covered last device row escaped the mask as a thin dark line) so the
  page backdrop shows through. The haze strip is aligned to the physical left (`Alignment.topLeft`): start-aligned in
  RTL it hung off the right edge and left an empty band (a moving vertical edge). Same widgets serve inner page headers
  and the patrons band (band title padding raised so its glow ends before the band edge).
- **Hero video (PR #15 final round):** source `A_clouds_church_loop.mp4` trimmed to seconds 3–10 (the first 3 s
  morph the church) with ffmpeg, then a 1 s frame-matched crossfade folded into the end so the loop restarts on the
  next frame of the clip (6 s, muted, no audio track): `assets/video/hero_clouds.mp4` 1280×720 (~310 KB) for
  tablets/desktops and `hero_clouds_tall.mp4` 404×720 centre crop on the church (~110 KB) for phones; posters are
  their first frames (`assets/art/hero_poster{,_tall}.webp`), precached and shown until the video plays. On the web
  the loop is a native `<video muted playsinline loop>` (`HtmlElementView.fromTagName`, `hero_video_web.dart`) so
  phones autoplay it and its bottom can take the same feather as a CSS mask (a platform view cannot be masked by a
  `ShaderMask`); it fades in (CSS transition) on the `playing` event, so there is no black frame or jump. Android/iOS
  use `video_player` (`hero_video_io.dart`). Ken Burns runs only on the still painting (the video keeps registered
  with its poster). Still gated by `heroMotion` (default on), reduced motion and save-data; paused off-screen.

## ADR-018 amendment (3 Nov 2026, PR #15) — new parish seal

- The church supplied a new seal (white disc, gold double ring, Coptic lettering, the church with two towers,
  «بطريركية الأقباط الأرثوذكس بالإسكندرية», the church name, «العصافرة قبلي ش ٤٥»). The master
  `assets/branding/seal_source.webp` is now the **round seal on transparency** (1024 px, lossless; cropped to the
  outer ring from the 1792×2400 original). `tool/gen_branding.sh` was rewritten for a transparent round master:
  in-app `seal.png` 384 px, favicons with a light unsharp (crisp, small lettering not legible at 16–48 px by nature),
  PWA "any" icons round on transparency, Apple touch icon on white, maskable 192/512 at 78 % on maroon `#470812`,
  OG card 1200×630 (seal on maroon; also the JSON-LD `image`), Android legacy + adaptive foreground (59 %), and a new
  Android launch-screen seal (`mipmap-*/launch_image.png`, 128 dp, wired in `launch_background.xml`). On the maroon
  seal tab and drawer header the white seal sits in a thin gold ring with a soft shadow.

## ADR-023 (draft, PR #15) — Image display styles: avatar / card / banner

- **Context:** one small thumbnail for every picture made people's photos, event pictures and saint icons look the
  same and cropped them; admins asked to show a whole picture or a portrait.
- **Decision:** three styles (`lib/domain/image_style.dart`, `ImageStyles`): `avatar` (round, gold halo ring, leads the
  title row), `card` (large cover on top of the card, whole picture visible — `BoxFit.contain` over a blurred sepia
  copy; portrait 4:5 for saints, 4:3 otherwise, height capped), `banner` (full card width, 16:7, edge to edge).
  Resolution: the item's own **`imageStyle`** → the admin's section default **`settings/features.imageStyles[collection]`**
  → built-in default (priests & departed, clinics → `avatar`; saints → portrait `card`; activities, milestones,
  meetings, alerts, seasons, facilities → `card`). Missing/invalid value = the next level. Shared widgets
  `lib/ui/widgets/styled_image.dart` (`CardCover`, `CardLead`, `HaloAvatar`, `FittedCover`, `DetailCover`) on every
  card and detail page (saint detail keeps its header halo unless the style is `banner`).
- **Data/rules:** `imageStyle` allowed on the 9 image collections (`null`/absent, `avatar`, `card`, `banner`);
  `imageStyles` on `settings/features` (map, known collections only, known styles only); new documents do not write
  an unset style and the features save omits an empty map, so saves keep working against rules that predate them.
  Emulator tests in `tool/rules_test/rules.test.mjs` (ADR-023 group). Not seeded (missing = default).
- **Admin:** item form "Image display (— = section default)" next to the image; Settings → "Image display" card with
  one default per section.
- **Invariant:** no image or images switched off → the card is exactly as before (golden rule #9).

## ADR-024 (PR #16) — Verse of the day on the home page

- **Context:** the church wanted a short daily scripture on the home page. Golden rule #1 forbids invented content, so
  verse text must never be typed from memory.
- **Decision:** bundle `assets/verses/daily_verses.json`: **366** verses of the public-domain Arabic **Van Dyck
  (Smith-Van Dyke, 1865)** Bible, copied byte-for-byte by `tool/gen_daily_verses.py` from eBible.org's
  `https://ebible.org/Scriptures/arb-vd_vpl.zip` ("Public Domain", Syrian Mission / American Bible Society), zip
  pinned by SHA-256 `070404da…cd68a`. References are picked in `tool/daily_verse_refs.txt` (well-known verses; texts
  over 420 characters skipped; first 366 kept, then a fixed shuffle so books mix through the year). Each entry has
  `textAr`, `refAr` (Arabic book name + Arabic-Indic digits, «يوحنا ٣: ١٦»), `refEn` ("John 3:16") and `ref` (source code).
- **Rotation:** `cairoDayOfYear(now)` (pure Dart, `lib/domain/daily_verse.dart`) = day of the year of the
  **Africa/Cairo** calendar date (via `CairoTime`), so the verse changes at Cairo midnight (22:00 UTC in winter,
  21:00 UTC in summer), never at UTC or device midnight. Day N shows entry N−1 (wraps if the list is shorter; day 366
  only in leap years).
- **Admin:** on/off is a public section, **`sections.dailyVerse`** (golden rule #6; Codex review on PR #16 — a
  separate `enabled` flag would not follow the section toggles), missing = on, seeded `true`. Mode and fixed verse:
  `settings/features.dailyVerse` map `{mode: 'daily'|'fixed', textAr ≤500, refAr ≤60}`; missing map/keys = daily. A fixed verse with empty text falls back to the rotation (the admin form also
  requires text in fixed mode). Written only once it differs from the default or is already stored (saves keep
  working against older rules, like `heroMotion`). The map is not seeded (missing = default).
- **Rules:** `sectionKeys()` gains `dailyVerse`; `validFeatures` allows `dailyVerse`, validated by `validDailyVerse` only when it changes (known keys only,
  bool, mode in the two values, strings joined + regex for lengths). Emulator group "Verse of the day".
- **UI:** `DailyVerseCard` right under the hero (not an orderable home block: that would change `homeOrder` rules);
  WarmPanel, Ruqaa accent «كلمة الله», Lalezar title in the theme primary, verse in Plex bold on ink, reference in
  `goldText` inside «». All text ≥ 4.5:1 on the panel even over the gold backdrop (test). The English UI shows the
  English reference; the verse stays Arabic.

### ADR-024 amendment (PR #17) — the verse of the day lives in the hero

- The hero's fixed verse (`settings/church.verseAr/En/verseRef*`) is replaced by the verse of the day (daily rotation
  or the admin's fixed verse) in the same panel and typography (`HeroVerse`); the separate `DailyVerseCard` under the
  hero is removed so the verse appears once. `sections.dailyVerse` shows / hides the hero verse. The church verse
  fields stay in the model and admin form (and the assistant grounding) but are no longer rendered publicly.

## ADR-025 (PR #17) — Occasion themes

- **Context:** the church wanted the site to follow the church year — sombre black for Holy Week (أسبوع الآلام),
  festive for the Resurrection (القيامة), and presets for the Nativity, fasts and Marian feasts — with the Golden hour
  maroon `#6E1C1C` staying the default, and everything editable from /admin. Text had to stay readable everywhere.
- **Decision:** a theme is a full **palette** (`ThemePalette`, 10 colours: primary, onPrimary, onPrimaryAccent,
  background, surface, surfaceAlt, ink, muted, goldText, script), not just an accent. Presets: `goldenHour`
  (default), `holyWeek` (dark), `resurrection`, `nativity`, `epiphany`, `fasting`, `marian`, plus the accent-only
  `navy/green/brown/purple` kept from before. `burgundy` (stored in live data and the seed) reads as `goldenHour`.
  Golden hour's `goldText` was deepened `#7A5410 → #6F4C0E` to reach 4.5:1 on the darkest cloud-texture pixel.
- **Readability model:** `ThemePalette.checks` lists every text role on every ground the widgets paint: panels and
  cards (surface at 92 % over black and over white, surfaceAlt), the scene (background + the cloud texture's darkest /
  lightest pixel at 28 %, 12 % on dark scenes), the hero / header scrim (background at 80 % over black and white — any
  picture or YouTube frame), and the primary bars (primary and its deep end). Body text needs 4.5:1, large headings
  on the scrim 3:1 (primary is held to 4.5 there too because a text button sits on it). `normalized()` pushes
  surfaces out of the mid-grey band and nudges each text colour toward black or white just enough; it runs on admin
  save and again at render, so even a hand-edited document stays readable. Tests: every preset passes untouched; 400
  random palettes pass after normalisation; a widget walk measures every rendered paragraph against its painted
  ground on the public pages for every preset (all routes for Holy Week and the Resurrection).
- **Scheduling:** `occasions.auto` off = the selected theme always applies (manual override). On: first admin range
  covering the **Cairo** date, then (with `easter`) Holy Week = Palm Sunday → Holy Saturday and the Resurrection =
  Easter Sunday + `resurrectionDays` − 1 (default 7, up to the 50 days), else the selected theme. Coptic Easter =
  Meeus' Julian computus + the Julian–Gregorian gap (`orthodoxEaster`), tested against 2001–2030 and for 1900–2099
  (always a Sunday, 4 Apr–8 May). The switch happens at Cairo midnight (tested in EET and EEST).
- **Rules budget:** ranges and colours are stored as strings (one regex each) in slot maps; colours in their own
  field `themeColors`. A first save with maps-of-maps exceeded the 1,000-expression cap in the emulator.
- **Admin dashboard** keeps the Golden hour palette (wrapped in its own `Theme`).

## ADR-026 (PR #17) — Hero video library from YouTube links — **superseded by ADR-036 (removed in PR #25)**

- **Context:** the church wanted to choose hero videos without uploads (Spark plan: no Storage, no video bytes in
  Firestore).
- **Decision:** `settings/features.heroVideos` holds up to 12 named YouTube links (slots `v1…v12`), the active slot
  (`''` = the bundled `hero_clouds*.mp4`, kept as default and fallback, ~110 KB phone loop) and an optional slot per
  theme. Links are validated in the app (`youtubeVideoId`: youtube.com watch/embed/shorts/live, youtu.be,
  youtube-nocookie embed; 11-char id) and stored canonical; rules accept only the canonical shapes.
- **Playback:** web = a youtube-nocookie IFrame-player `<iframe>` (autoplay, mute, loop + playlist, controls 0,
  playsinline) in a CSS-masked platform view, events via the IFrame API postMessage channel ("listening" handshake;
  `onStateChange`/`infoDelivery` playing → fade in; `onError`/`onAutoplayBlocked`/12 s timeout → fallback); mobile =
  `youtube_player_iframe` ^6.0.2 (maintained; WebView). Same gating as the clip (reduced motion, data saver,
  `heroMotion`). Dark themes dim it with a CSS filter. Playback cannot be verified in headless tests (MotionEnv.isTest
  disables video); parsing, library logic, provider choice and rules are tested.

## ADR-027 (PR #18) — Admin-defined categories and custom pages coexist with the built-in sections

- **Context:** the church must be able to add, rename, reorder, hide or delete public categories (e.g. drop
  "Clinics", add "Youth trips"), assign items to them, and build generic pages (e.g. donations for the new church
  building) — everything from `/admin`, nothing locked. The built-in sections (liturgies, meetings, activities,
  clinics, facilities, priests, saints, milestones) each have specialised fields, schedule logic, detail routes
  (ADR-020/021), assistant grounding and seed ids.
- **Options:** (a) migrate the built-ins into one generic "category + item" model; (b) let them coexist with a new
  generic model. (a) would rewrite every list/detail page, the next-mass logic, the assistant grounding, the seed
  and the rules, and needs a live data migration (risk of data loss, Spark plan: no Functions to run it).
- **Decision: (b) coexist, no migration, no data touched.**
  - Built-in sections stay as they are: hidden / "removed" with their `settings/features.sections` switch,
    renamed with `pageHeaders` (both already existed), item order with `order`. The Custom sections admin list
    says so in a note (`CollectionDef.noteAr/noteEn`).
  - New collections: `categories/{auto-id}` (slug, names, intros, icon, default image style, `showInNav`,
    `visible`, `order`), `entries/{auto-id}` (an item with `categoryId`, title, description, optional image +
    `imageStyle`, phone, link + label, `visible`/`order`/`sample`) and `pages/{auto-id}` (slug, title, subtitle,
    hero `image`, up to 20 `blocks`, `showInNav` off by default, `visible`/`order`). Public routes
    `/section/<slug>` (`CategoryPage`, same `Card` / `ResponsiveGrid` / `CardCover` / `CardLead` image styles as
    ADR-023, item style else the category's) and `/page/<slug>` (`CustomPageView`); hidden / unknown slugs show
    "not available" with `noindex`. Categories with `showInNav` join the "Church services" menu and drawer group;
    pages with `showInNav` join the desktop bar and the "The church" drawer group, after the built-ins.
  - Deleting a category asks for confirmation and first sets `visible: false` on each of its visible items, then
    deletes the category doc; items are never deleted. An item whose category no longer exists is never shown
    publicly (its page is gone) and can be reassigned (the editor shows «قسم محذوف أو غير محدد»).
  - Two section switches (Codex review): `Sections.customSections` gates `/section/*` and the category menu
    entries, `Sections.customPages` gates `/page/*` and the page menu entries (`routeSections['/section' | '/page']`,
    prefix-aware), so all custom content can be switched off at once (rule 6 of `AGENTS.md`). Seed and rules
    `sectionKeys()` list them (on).
  - Missing collections = empty (not in the seed; the seed is not run): the public site looks exactly as before
    until an admin creates something.
- **Page blocks:** heading, paragraph, image (https link + caption), button and text link (in-app path or URL,
  with the admin's link picker), donation info (bank account, InstaPay, wallet, notes; display only, copy buttons,
  "no payment is made on this site"). Each block is stored as **one string** (7 fields joined by U+001F,
  `PageBlock.encode`): one regex per block keeps a full first save of 20 blocks within Firestore's 1,000 rule
  expressions per write (maps cost ~2× and failed in the emulator); blocks are saved in their own write
  (`separatelySavedKeys`). The admin edits them as rows (`FieldDef.encodedRows`, fields per type via `showWhen`).
- **Notices → pages:** the alert `link` (and items' links) keep their format (`optUrlOrPath`); the admin field gets
  a "Pick a page…" list (`FieldDef.linkPicker`): custom pages first, then custom categories, then the built-in
  routes (`linkTargets`), or a typed external URL. The banner "Learn more" (`AlertBanner`) already opens in-app
  paths with `context.go`.
- **Not done:** built-ins are not reorderable among custom categories in the menu (built-ins first); custom items
  have no detail page of their own (the card shows the full description); `sitemap.xml` is static and does not
  list custom sections/pages.

## ADR-028 (PR #18) — Contact categories, bookings and anonymous complaints / suggestions

- **Decision:** `settings/contact.categories` holds up to 12 slots `c1…c12`, each **one string**
  `kind␟on␟anon␟order␟labelAr␟labelEn␟subtypes` (`ContactCategory.encode`; maps with 8 subtypes each exceeded the
  rules budget for a 12-slot save). Kinds: `general`, `booking` (subtypes such as فرح / عزاء, a preferred date
  and a phone are required), `complaint`, `suggestion`. Missing doc = code defaults (`ContactSettings.defaults`,
  mirrored by `defaultContactCats()` in the rules): general inquiry, hall booking (wedding / condolence),
  complaint and suggestion (both anonymous-capable). Nothing is seeded.
- **Messages:** `category` (slot) + `kind`; bookings add `bookingType` + `preferredDate` (YYYY-MM-DD, client
  checks today or later on the Cairo calendar). The rules require the slot to exist and be on, and `kind` to match
  it. Messages without a category (the pre-PR shape) stay valid.
- **Anonymous:** only for a category whose kind is complaint / suggestion and whose admin switch allows it. The
  form hides name / phone / email, says "your name, phone and email are not stored at all, so we cannot reply",
  and swaps the PDPL notice and consent for anonymous wording (only the message text is stored). The payload and
  the rules carry **no** `name`/`phone`/`email`/booking key at all (`anonymous: true`).
- **Spam:** unchanged server throttle (one message per 10 s globally via `meta/contact_rate`, ADR-010) + client
  limiter + honeypot; size limits unchanged (message 5–1000).
- **Inbox:** a box per category (+ "Other / deleted type" and a separate anonymous box), open / done / all
  filters, booking status new → contacted → confirmed / declined, internal `adminNotes` (≤ 2000). Admins may only
  change `status` and `adminNotes`.
- **Caveat (fixed in PR #19):** deleting a type used to free its slot for the next new type, re-labelling the old
  messages. Since PR #19 categories have **stable ids that are never reused**: the defaults keep `c1…c4`, every new
  type gets `newContactCategoryId` = `c` + 10 random lower-case letters / digits (never digits only, never an id
  removed in the editor). Messages of a deleted type stay under "Other / deleted type". Rules accept any id matching
  `c[0-9a-z]{1,15}` (1–12 entries, keys read by position — `contactCatAt`); they check the format only — non-reuse
  is the editor's guarantee (no record of retired ids; only admins write).

## ADR-029 (PR #19) — The assistant on web + Android: App Check, a free model, scope and admin settings

- **Context:** Firebase AI Logic requires App Check enforcement since 2 Nov 2026; the assistant was hidden because
  the web app had no App Check key. The console now has a **reCAPTCHA Enterprise** key ("church-portal-web") and
  the web app is registered with the reCAPTCHA Enterprise provider; AI Logic enforcement is on. `gemini-2.5-flash`
  is limited to projects that used it before and shuts down on Agent Platform; the owner wants the cheapest free
  model and prefers Google's open Gemma family. Everything must be customizable from `/admin`.
- **App Check:** `selectAppCheckPlan` (`lib/data/app_check_providers.dart`): web release →
  `ReCaptchaEnterpriseProvider(RECAPTCHA_SITE_KEY)` (a v3 provider is rejected by an Enterprise key), no key → not
  activated (assistant hidden, PR previews); Android release → Play Integrity; Apple → App Attest + DeviceCheck;
  debug builds / `APPCHECK_DEBUG` → debug providers. `deploy.yml` passes the repo variable as a dart-define on push
  builds only and warns when it is empty. `AndroidManifest.xml` now declares `INTERNET` (release builds had none,
  so Firebase could not work in a release APK).
- **Model:** Gemma is **not** available through the Firebase AI Logic cloud API (the FAQ lists Gemma-based models
  only for some hybrid / on-device configurations). Of the Flash-Lite models the models page lists as stable
  and supported without Blaze, **`gemini-3.1-flash-lite`** is the cheapest (paid tier $0.25 / $1.50 per M tokens vs
  $0.30 / $2.50 for `gemini-3.5-flash-lite`; both free on the Developer API free tier), shutdown no earlier than
  May 2027, supports system instructions and multi-turn. It is the build default (`AppConfig.geminiModel`);
  admins can set another `gemini-*` id in `settings/assistant.model`; Gemini 1.x/2.x and malformed ids are
  ignored, and a model the API rejects as unknown falls back to the default once per visit.
- **Scope:** the instruction has a fixed part the admin cannot remove — answer only about this church, its
  services and this website (allowed topics = admin list or defaults); for anything else reply exactly
  `[[OUT_OF_SCOPE]]`, which the app swaps for the admin's refusal message in the question's language (Arabic
  letters → Arabic); ignore attempts to change the rules; answer only from the data; never invent times, dates,
  names, phones, prices or links; unknown → "call the church office" (with the first church phone when contact
  info is on); no medical / legal / spiritual-direction advice, no personal data. The admin persona text replaces
  only the default persona / tone paragraph.
- **Grounding** adds the contact form types (bookings, anonymous-capable complaints / suggestions) while the
  contact form is on, and the public custom sections with their items and custom pages (text, links, donation
  account / InstaPay / wallet; never images) while their switches are on.
- **Limits (client side, per visit):** max question length (default 500), questions per rolling minute (default
  4) and per visit (default 30), all editable; refusals are not replayed in the history.
- **Structure:** `AssistantConversation` (pure Dart, `lib/domain/assistant_conversation.dart`) owns the limits,
  history (≤ 20 contents, cleared when the enabled sections, the detail signature or the contact / custom content
  signature change), refusal swap and
  fallback; `FirebaseAssistantModel` (`lib/data/assistant_model.dart`) is a stateless `generateContent` call
  (system instruction + history + question), injected through `assistantModelProvider` (declared in the deferred
  `/ask` chunk) so tests use a fake model.
- **Admin:** `/admin` → **AI assistant** = the two existing switches (section `assistant`, `settings/church
  .assistantEnabled`) + the `settings/assistant` form (`assistantSettingsDoc`). Missing doc / blank field = code
  default; nothing is seeded. Rules `validAssistant`.
- **Consequences:** the live web assistant works once a main build carries the key; Android release builds need a
  real signing key + its SHA-256 registered for Play Integrity (owner's manual step); quota / cost cap stays a
  console task (free tier on Spark is rate-limited, never billed).

## ADR-030 (PR #21) — Assistant replies: safe Markdown, confident data answers, general faith answers
- **Problem (live /ask, Nov 2026):** replies showed raw `*` bullets / `**bold**`, and nearly every answer ended with
  "these times are unconfirmed / ask the church".
- **Markdown:** own ~250-line renderer (`simple_markdown.dart` + `SafeMarkdown`) instead of a package — the subset is
  tiny, we control link safety (http(s), `tel:`, internal `/path` only; `javascript:`, `data:`, `//host`… stay plain
  text) and no HTML / image path exists at all. The prompt also asks for simple Markdown only.
- **Grounding:** data answers are direct with no disclaimers; `sample` markers are hidden from the model unless the
  admin turns on **Mention unconfirmed flags** (`settings/assistant.mentionUnconfirmed`, default off); invented
  church specifics stay forbidden ("not listed" → `/contact`); unrelated topics still refused. (An interim
  "answer faith questions from general knowledge" rule was replaced by ADR-031 before merge.)

## ADR-031 (PR #21) — Faith questions only from St-Takla.org; 3 questions per device per day; no default chips
- **Source:** the only source for faith / church questions outside the site data is St-Takla.org (admin
  `sourceDomains`). Checked Firebase AI Logic: Grounding with Google Search supports `gemini-3.1-flash-lite`
  (<https://firebase.google.com/docs/ai-logic/grounding-google-search>) but the Gemini Developer API **free tier
  marks it "Not available"** (paid: 5,000 free search requests / month shared across Gemini 3+, then $14 / 1,000,
  1,500 / day cap — <https://ai.google.dev/gemini-api/docs/pricing>), and a grounded result must also render
  Google's Search-suggestions HTML. The URL context tool is free but only reads URLs we pass in — it cannot search a
  site. **Chosen: the fallback** — the model answers only from the site data and replies `[[SOURCE_SEARCH]]` for
  other faith questions; the app shows `faithReplyAr/En` + `https://www.google.com/search?q=site:st-takla.org <q>` +
  `/contact`. Upgrading to Blaze could enable grounding later (filter citations by `web.title` domain — on the
  Developer API `uri` is a vertexaisearch redirect — and show the suggestions widget).
- **Daily limit:** `perDay` (default 3) per device per Africa/Cairo day replaces the per-visit default of 30
  (`perSession` ignored; the rules keep the key as legacy); per-minute limit unchanged. Counter + random 128-bit device
  id in shared_preferences (localStorage on web). **Not a security boundary:** clearing site / app data resets it.
  **No server enforcement:** AI Logic is called directly from the client, so a Firestore `assistantUsage` counter
  could not gate the model call (a modified client skips it, and new device ids are free to mint) — it would only add
  public writes. Real server-side protection = App Check (enforced) + the AI Logic per-user rate limit in the console,
  or a Cloud Function proxy later.
- **Chips:** no suggested questions by default; admin `showSuggestions` (default off) shows only the admin's list.

## ADR-032 (PR #22) — Hero: no address ribbon by default, the verse without a panel

- **Context:** the church asked to remove the brown address pill from the home hero and to show the verse of the day
  without the cream card. Git history: the address was a plain gold line under the title from PR #1 (as the
  fallback of an empty hero subtitle) and became the `TitleRibbon` pill in PR #15 (`a97987c`); the hero verse sat in a
  translucent 8 % white box on the dark maroon hero up to PR #14 and in the cream `WarmPanel` from PR #15 through PR #17
  (`55e2a92`). The typography kept is the fixed verse's from before PR #17 (Ruqaa 20/24 px, height 1.8, centred
  `« »`, reference in `goldText` 13 px bold).
- **Decision:** the hero ribbon shows only the admin's subtitle, or the address when the new
  `settings/features.heroShowAddress` switch is on (default off; rules accept only a bool; saved only once on or
  already stored, like `heroMotion`). The address stays on `/contact`, in the footer and on the map. `HeroVerse` drops
  the `WarmPanel` and sits on a radial `TextScrim` at `verseScrimAlpha = 0.88`; `ThemePalette.verseGrounds` (that scrim
  over black and white frames) joins the palette checks for `ink` and `goldText` at 4.5:1, so every preset (incl. dark
  Holy Week) passes and admin colours are auto-corrected. Because a radial glow fades towards the ends of a wide line
  (Codex review), each verse line is a `HaloText`: a 2.5 px outline of the scene colour under the glyphs plus soft
  shadows, so the ground beside every stroke is the scene colour itself; a pixel test renders it over black and white
  frames for every preset. A blurred solid core under the glow was tried and rejected: it reads as a pale band, i.e.
  the panel the church asked to remove. Daily rotation and the fixed-verse mode are unchanged.

## ADR-033 (PR #23) — Pages trust only loaded data; settings docs prove themselves; fingerprinted icon fonts

- **Context (live admin test, 3 Nov 2026):** (1) a custom category's items stayed on 3 skeleton cards; (2) a cold
  link to `/section/<slug>` or `/page/<slug>` first said «هذه الصفحة غير متاحة حاليًا» and only a reload showed it;
  (3) contact types added in the admin never reached the `/contact` picker (4 defaults only); (4) the PR #18 admin
  menu entries had no icons and the selected entry showed only a tinted label. A diagnostics build on the PR preview
  showed every Firestore listener answering from the local cache first (`fromCache: true`, the custom collections
  empty) and from the server ~1.3 s later; in the test browser the live site also showed the "bundled content" mark,
  i.e. the `settings/church` seeding check had failed there.
- **Root causes:** (1)+(2) `categories`/`entries`/`pages` went through the generic `_col`: every snapshot was
  emitted, so the first, cache-only reading (empty or stale) was taken as the answer, and an unanswered seeding
  check emitted the empty fallback at once → "not available"; nothing bounded the wait for a first reading of a
  query with no cached results, so a stalled server sync left the items list loading forever (the exact stall was
  not reproducible after the test data was deleted). (3) `settings/contact` had no `confirms`: while the seeding
  check could not answer, the guard kept `ContactSettings.defaults` and dropped the live stored list (the rules were
  fine; the emulator tests already cover random ids). (4) Hosting caches fonts 7 days and `flutter build web` writes
  the tree-shaken `MaterialIcons-Regular.otf` under the same name every build, so phones kept an older subset
  without the new glyphs (the live font has them); the nav's coloured `Container` hid the `ListTile` highlight.
- **Decision:** `settleFirst` (hold cache-only readings until the server answers, at most 8 s, then the held reading
  or a cache read; afterwards forward real changes only) + `guardSeeded(fallbackDelay: 13 s)` (deferred while a re-check is in flight) for the three custom
  collections; `confirms: !identical(v, default)` for `settings/features`, `settings/contact`, `settings/assistant`;
  the contact dropdown is re-keyed by its ids; `tool/fingerprint_icon_fonts.py` in CI and deploy; the admin nav is a
  `Material` with one colour scheme (burgundy icons, ink labels, burgundy + gold highlight when selected) and a
  distinct icon per entry. No rules, model or seed change.
- **Not changed:** the built-in sections keep emitting cache readings at once (they have a bundled copy and the
  seed fallback); App Check activation is unchanged (it is not enforced on Firestore).
## ADR-034 (PR #24) — Error tracking with Sentry, privacy first and switchable in /admin

- **Context:** crashes and failed loads on the live site / Android app were invisible (only `debugPrint`). The owner
  created a Sentry project (org `kerollos-0e`, project `church-portal`, **EU** region) and asked for error tracking
  that respects the PDPL on a public church site and, like everything else, can be switched off in `/admin`.
- **Decision:** `sentry_flutter` **10.3.0** (latest on pub.dev, needs Flutter ≥ 3.44 / Dart ≥ 3.12; repo on 3.47.9 /
  3.13.7). `main()` = `ErrorReporting.run(_start)` → `SentryFlutter.init` wrapping the whole start-up.
  - **DSN:** `--dart-define=SENTRY_DSN` wins (empty = off); release builds otherwise use the public project DSN
    constant (`AppConfig.sentryDefaultDsn`) — the agent's GitHub API has **no Actions-variables endpoint**, so a repo
    variable could not be created; a DSN is public by design. Debug / profile builds and tests without the define:
    **off**. CI passes `SENTRY_DSN` only when the repo variable exists.
  - **environment:** `production` (main deploy), `preview` (PR preview builds — kept on so previews are testable),
    `ci` (the CI build, never served), `debug` (local). **release:** `church-portal@<pubspec version>+<sha7>`.
  - **Privacy:** `sendDefaultPii: false`; `beforeSend` removes the user, server name, cookies, request body, headers
    but User-Agent, `extra`, custom contexts, query strings (request URL, `route` tag, http / navigation
    breadcrumbs) and scrubs e-mails / 7+ digit runs from messages, exception values and log breadcrumbs; tap
    (`ui.*`) breadcrumbs dropped; tags limited to `route`, `section`, `source`, `test`. Assistant errors are reported
    as `AssistantFailure` with the question redacted; quota / rate-limit / billing / safety rejections are not
    reported. Contact submit errors are reported as type + scrubbed message, never the form; `permission-denied`
    (usually the server throttle, but also any rules rejection) is tagged `source: permission-denied` (review). **No** Session Replay, screenshots, view hierarchy, release-health
    sessions, client reports, tracing (`tracesSampleRate` null — errors only, keeps us inside the free quota) or
    profiling.
  - **Admin switch:** `settings/features.errorReporting` (bool, default on; rules: bool only; seeded `true`; written
    only once off or stored; never taken from the bundled seed copy on Firestore). `deploy-live` now waits for
    `deploy-rules`, so the rules accept the new field before the app can write it (CodeRabbit). `beforeSend` awaits the switch (≤ 10 s, then the default) and drops everything while
    it is off; switching off also closes the SDK; switching back on applies from the next visit / app start. The
    web Sentry **JS** SDK (loaded by `sentry_flutter` from `browser.sentry-cdn.com`, reports window errors itself)
    gets the same switch + scrubbing via its client `beforeSend` (`sentry_js_gate_web.dart`): a Promise that awaits
    the switch and returns the event rebuilt from its JSON by `scrubEventJson`, fail closed (review: Codex / Seer).
  - Owner-only **Send test error** button in `/admin` (Sections & home page → Error reports).
- **Not done (open tasks):** web source maps and Android obfuscation symbols need a Sentry auth token; Sentry
  project privacy settings (IP storage off, server-side scrubbers) are set in the Sentry UI. No CSP exists in
  `firebase.json`; one added later must allow the Sentry CDN and `*.ingest.de.sentry.io`.
- **Consequence:** native Android crashes go through the Sentry Android SDK (its own handlers, `sendDefaultPii`
  false); a native crash cached on disk may be sent at the next start before the switch is known — acceptable,
  documented.

## ADR-035 (PR #25) — An Arabic `documentation/` folder beside the memory bank, kept current in the same PR

- **Context (4 Nov 2026):** the owner asked (in Arabic) for the memory bank to be brought up to date and for
  documentation "for me or anyone who needs to know how the app works": one explanation per feature.
- **Decision:** a top-level `documentation/` folder written in **Arabic** (simple wording; code identifiers, paths,
  collection / field names stay in English): `README.md` (index), `architecture.md`, **one file per feature**
  (what visitors see, how to control it from `/admin` with the exact labels from the code, how it works, limits) and
  `operations.md` (deploy, add an admin, seed safely, Sentry, common problems). The memory bank stays the English,
  agent-oriented long-term memory with ADRs and history; `documentation/` is the human manual and links back to it.
- **Rule:** every PR that adds / removes / changes a feature, an admin screen or switch, a workflow or an
  operational step updates the matching `documentation/` file in the same PR (AGENTS.md golden rule, `00-README.md`
  update rules, `08-dev-workflow.md` PR process).
- **Alternatives rejected:** translating the memory bank (too long and too technical for the church office, and two
  copies of the same text drift); an English manual (the owner and the church office read Arabic first).

## ADR-036 (PR #25) — Remove the YouTube hero video library; the hero plays only the bundled clip

- **Context (owner request, 4 Nov 2026 07:56 Cairo):** remove the «مكتبة فيديو الواجهة (يوتيوب)» admin card (YouTube
  links, add to the library, active / per-theme selection) and the feature behind it.
- **Decision:** the hero keeps the bundled clip (`hero_clouds.mp4` / `hero_clouds_tall.mp4`), its poster / painting
  fallback and the `heroMotion` switch. Removed: `HeroVideoEditor` and its card, `lib/domain/hero_video.dart`
  (`HeroVideoLibrary`, YouTube parsing), `lib/ui/widgets/hero_youtube*.dart`, `HeroStage.youtubeId`,
  `ActiveTheme.video`, `FeatureSettings.heroVideos`, the `heroVideos` save write, the `heroVideo*` strings and the
  `youtube_player_iframe` dependency.
- **Data and rules:** nothing is deleted from live data. A `heroVideos` map already stored in `settings/features` is
  ignored when read and never written (saves use `mergeFields`, so it stays untouched). `firestore.rules` keeps the key
  allowed and `validHeroVideos` (marked LEGACY) so such documents keep saving; the ADR-026 emulator tests stay as rule
  coverage. Removing the rule is an optional later clean-up once no live document stores the key.
- **Tests:** the hero uses the bundled clip even with a stored library (`test/golden_hour_test.dart`); the Sections &
  home page editor has no video library card and saves never write `heroVideos` (`test/occasion_admin_test.dart`); a
  stored library does not affect the theme in force (`test/occasion_theme_test.dart`).

## ADR-037 (PR #29) — PageSpeed: same hero, less main-thread work, App Check on demand, crawler files

- **Context (4 Nov 2026):** live PageSpeed Insights (Lighthouse 13.6, `main` `b7e5ed2`) scored Performance 56 mobile /
  60 desktop, Best Practices 77, Agentic browsing 2/4. Causes: the hero haze drift + 14 blurred light rays were
  repainted by CanvasKit every frame for as long as the hero was visible (desktop TBT ~22 s, long tasks over the whole
  trace); App Check activated at start-up loaded reCAPTCHA Enterprise (~700 KiB, an iframe, a token exchange that
  logged 403 / `requestStorageAccess` errors) on every public page; a 178 KB seal in the splash; Flutter's line
  breaker calls the deprecated `Intl.v8BreakIterator`; the `**` SPA rewrite answered `/llms.txt`,
  `/.well-known/ard.json` and `*.map` with `index.html`. A first attempt (PR #28, draft ADR-037) froze the ray shimmer
  and dropped the haze drift; the owner closed it unmerged — **the hero must keep its look**.
- **Decision:**
  - **Hero ambient layer on web = DOM + CSS** (`lib/ui/widgets/hero_ambient*.dart`, shared geometry in
    `HeroAmbientSpec`): the haze strip slides with a CSS transform animation; the rays are drawn once per size on a
    few canvases at evenly spaced shimmer phases and crossfaded with CSS opacity animations (`plus-lighter`); where `CanvasRenderingContext2D.filter` is missing (Safari) the static canvases get a CSS
    `blur()` with the same sigma instead (Sentry review). Same
    geometry, colours, cycles (60 s clock, shimmer x8) and theme `cssFilter`; paused off-screen. The animation runs on
    the compositor, so Flutter no longer repaints per frame. Android / tests keep the Flutter painters
    (`heroAmbientInDom == false`).
  - **App Check is lazy:** `bootstrapFirebase` no longer activates it; `ensureAppCheckActivated()` (one shared
    Future) runs on the assistant's `warmUp()` / `generate()`. `FirebaseStatus.appCheckActive` now means "App Check is
    configured for this build" (`selectAppCheckPlan(...).activate`), which still gates the assistant. If activation
    fails later, the assistant shows its normal error instead of being hidden. App Check only guards Firebase AI
    Logic (Firestore is not enforced), so nothing else changes.
  - **Static first paint** in `web/index.html`: the hero poster (`hero_poster(.tall).webp`, preloaded,
    `fetchpriority=high`) + the church name in Lalezar + a small spinner, fading out on `flutter-first-frame`; the
    failure path is unchanged. The splash no longer loads the seal; `seal.png` quantised 178 → 27 KB.
  - **`Intl.v8BreakIterator` shim** (inline script before `flutter_bootstrap.js`) on top of `Intl.Segmenter`
    (UAX #14 subset: spaces, dashes / slashes / ZWSP, CJK, mandatory newlines, never inside a grapheme). Checked
    against the native iterator on 2,157 app / doc strings: 3 differences, all in Markdown / code strings.
  - **Hosting:** rewrite only extension-less paths (`"regex": "^/[^.]*$"`) plus `/section|page/<slug>` and the 7
    item-detail prefixes with any id (dots allowed), so missing files (`/.well-known/*`, `*.map`, probes) are real
    404s; `Cross-Origin-Opener-Policy: same-origin-allow-popups` (the hero `mp4` keeps the default cache: fixed path,
    not fingerprinted).
    `web/llms.txt` (H1, page links from the sitemap). Manifest background `#FBF3E4` (= splash). Web builds in
    `ci.yml` / `deploy.yml` pass `--source-maps`.
- **Ceiling:** the site is a CanvasKit Flutter app: `main.dart.js` (~3 MB) + CanvasKit wasm must download, compile
  and run before the real page paints, so Total Blocking Time and Speed Index stay well above Lighthouse's "green"
  thresholds on the mobile profile (4x CPU throttle) whatever the page does. A green 90+ would need a different
  first-paint architecture (pre-rendered HTML for the public pages, or a non-Flutter landing page) — out of scope.
- **Tests:** `test/pagespeed_test.dart` (ray geometry = old painter formula, phase weights, DOM layer web-only,
  splash poster / name / fade, shim before bootstrap, seal size, llms.txt links ⊂ sitemap, rewrite regex + COOP).
- **Alternatives rejected:** freezing / removing hero motion (PR #28, owner said no); HTML renderer (removed from
  Flutter); dropping App Check (AI Logic enforces it).

## ADR-038 (PR #30) — Seeding proof shared by every stream; sitemap from Firestore at deploy; loading screen until real content

- **Context (4 Nov 2026):** (1) the footer said «تعرض البيانات المحفوظة مع التطبيق» ("Showing bundled content") on
  normal loads while Firestore was working. Reproduced on the live site in headless Chrome (412 × 5000, `/contact`,
  35 s): note present. A diagnostics release build (temporary `print`s in `SeedGate` / `_markFallback`, not
  committed) served locally against production showed the one-shot `settings/church` check (`get()`, 8 s timeout)
  time out at ~9.7 s and later fail with `[cloud_firestore/unavailable] Failed to get document because the client is
  offline`, while the listeners went on to deliver server data (`settings` / `features` switched to live at ~41 s
  in the slow sandbox) — but `contact` stayed on the bundled defaults for good. (2) `sitemap.xml` was static: 7 fixed
  pages, no item detail pages, custom sections or custom pages. (3) The HTML loading screen (ADR-037) faded out on
  Flutter's first frame, before `settings/church` / `settings/features` arrived, so the default layout flashed
  before the real one.
- **Root cause (1):** `guardSeeded` re-checked the seeding marker only when its stream received a *new* value. A
  stream whose live value cannot vouch for itself — a missing optional doc (`settings/contact`,
  `settings/assistant` → identical code defaults) or a legitimately empty collection — gets **exactly one** snapshot
  from Firestore (an unchanged empty result or a "fromCache → synced" change is not re-emitted without metadata
  changes). When the gate could not answer at that moment (cold start: 8 s timeout, or the SDK's transient "client is
  offline"), the stream stayed on the fallback forever, and `servingSeed` (any stream on the seed) kept the note on.
  Meanwhile the `settings/church` listener itself had already proven the marker exists, but that proof was never
  shared with the gate. (The suspected `settleFirst` / `customFallbackDelay` path of ADR-033 is one instance of the
  same class: a held empty custom list could be stranded the same way.)
- **Decision (1):** `SeedGate.markSeeded()` + `whenSeeded`: the `settings/church` live snapshot (when the document
  exists) and any successful check mark the database seeded; every `guardSeeded` stream still unconfirmed then emits
  the live value it holds back (or, with none yet, lets the next one through) and cancels a pending delayed custom
  fallback. A negative / failed read that lands after the proof cannot undo it (`check()` returns the latest state).
  Unchanged: a stream error still falls back with the note (truly bundled), one stream's non-empty data still never
  vouches for another collection, and a known-unseeded database keeps the seed until the marker appears (now picked
  up from the listener too, without waiting for another value).
- **Decision (2):** the Spark plan has no Cloud Functions, so the sitemap is generated in `deploy.yml` → `build`
  (push and same-repo PRs) after `flutter build web`: the existing `firebase-credentials` action (step
  `continue-on-error`), then `tool/build_sitemap.sh` = `tool/export_public_content.js` (firebase-admin, **`get()`
  only — never writes**) + `dart run tool/gen_sitemap.dart` (pure rules in `lib/domain/sitemap.dart`) + an XML
  check (urlset namespace, home present, same origin, no duplicates, ≤ 50,000) → `build/web/sitemap.xml`; the key is
  removed right after. Any failure prints a `::warning::` and keeps the static `web/sitemap.xml` (now marked as the
  fallback; a test keeps it equal to the fixed pages the seed leaves on). Rules = the app's own indexing: fixed
  pages by `routeEnabled` (like `FeatureGate`); `/section/<slug>` = `publicCategories` and `/page/<slug>` =
  `publicPages` while `customSections` / `customPages` are on — a page with `showInNav: false` is still listed
  because `CustomPageView` is indexable whenever the page exists (there is no separate noindex field; hidden /
  unusable / duplicate slugs are not listed); item pages for the 7 `DetailKind` prefixes when
  `routeEnabled(path)` and `detailItemOpens` (listed — clinics also active —, `detailsEnabled` not false, priests by
  the section matching their status). `entries` have no page of their own. `detailItemId` / `detailItemDetails` /
  `detailItemListed` / `detailItemOpens` moved from `item_detail_page.dart` to `lib/domain/item_detail.dart` so the
  page and the sitemap share one rule. `robots.txt` unchanged (points to `/sitemap.xml`).
- **Decision (3):** `web/index.html` keeps the loading screen (now `z-index` above the Flutter view) until the app
  dispatches `app-content-ready` (`lib/core/content_ready.dart`), sent two frames after `contentReadyProvider` =
  `firstContentArrived`: settings/church, settings/features (`featuresReadyProvider`) and the hero's verse list have
  a value or failed (live or fallback). Cap: 9 s after `flutter-first-frame`; the 30 s failure path is unchanged.
  The hero `<video>` gets its `src` and the CSS ambient layer (haze strip + ray canvases) is built only at
  `ContentReady.whenIdle` (after the signal + the 0.5 s fade + `requestIdleCallback`, ≤ 2 s; Safari 600 ms; hard cap
  12 s); the haze fades in (0.8 s) like the rays and the video already did. The poster under them stays the LCP
  element; final hero look unchanged.
- **Live-check follow-ups (same PR, second commit; live check of 4 Nov 2026 after PR #29):**
  - **(a) Footer quick link «العيادات» during load:** the footer filtered its links with `routeEnabled` only, and
    until `settings/features` arrives the defaults are "everything on", so «العيادات» (switched off live) showed and
    a click landed on the section-off page. The footer now hides `/clinics` until `featuresReadyProvider`, the
    same rule as the Services menu (`app_shell.dart`).
  - **(b) Half-empty screen after the splash** (app bar, empty logo circle, `FeatureGate` spinner, footer for
    3–5 s): that is exactly the "waiting for `settings/features`" state, and `contentReadyProvider` requires
    settings/church **and** `featuresReadyProvider`, so the loading screen now covers it (the 9 s cap only applies if
    even the seed fallback has not arrived, which the 8 s seeding check bounds).
  - **(c) Missing `/section/x`, `/page/x`, `/about/priests/<bad-id>` on skeletons for 15–24 s:** `guardSeeded`
    subscribed to the live query only *after* the seeding check (≤ 8 s), and the custom fallback delay (13 s)
    started only after that check failed. Now the live query starts at once (its values wait in `onData` for the
    gate's answer), `SeedGate.check()` also answers as soon as `whenSeeded` fires, and the 13 s custom delay counts
    from the subscription. Worst case for a missing custom page: ~13 s on a stalled connection (was 21 s+), and
    `max(query, check)` (usually 1–2 s) on a normal one; a detail page in a built-in collection: ≤ 8 s. ADR-033
    cache-first holds: the delay is still longer than `customPatience` + `customCacheRead` (+1 s) measured from the
    same moment the `settleFirst` query starts, the fallback still never fires before the gate has answered "not
    seeded / could not tell", and on a seeded database custom content never falls back to the empty list.
  - **(d) English leftovers:** images have one admin `alt` (usually Arabic); on the English site an Arabic-only alt
    now gives way to the item's English name (`imageAltFor`, `lib/domain/media.dart`; used by `ItemImage`,
    `HaloAvatar`, `FittedCover`). `TimeRangeText` shows Latin digits only in English; Arabic keeps both digit
    systems (Arabic first, Latin underneath, LTR) — the "both digit systems" rule is for Arabic readers.
  - **Not changed (owner's data / decisions):** the church name in `settings/church.nameAr` («الابيض» instead of
    «الأسود», saved via /admin) is for the owner to correct in /admin. `/main.dart.js.map` is public (built with
    `--source-maps` for PageSpeed diagnostics; exposes the Dart sources, no secrets) — owner to decide. `/contact`
    logs Google Maps `InvalidKeyMapError` (the Maps embed key / referrer setup), not fixed here.
  - **Review follow-ups (CodeRabbit):** `tool/build_sitemap.sh` export timeout 330 s (10 sequential reads × 30 s),
    sitemap copied to `$OUT.tmp` then renamed (a failed copy never leaves a truncated file); the manual deploy
    command runs the sitemap step; the service-account secret is listed as used by `build`.
- **Tests:** `test/content_guard_test.dart` (group "footer bundled content note": empty collection, missing optional
  doc, proof during an in-flight re-check, late negative read, known-unseeded → seeded, delayed custom fallback
  cancelled, working check never marks bundled), `test/sitemap_test.dart` (switches, 7 prefixes, priests by status,
  custom sections / pages incl. nav-hidden, export parsing with seed features, XML escaping, static fallback = seed,
  robots), `test/content_ready_test.dart`, `test/pagespeed_test.dart` (loading screen waits for the event, cap,
  z-index).
- **Alternatives rejected:** a longer gate timeout (only moves the race); treating any non-empty collection as proof
  (rejected in ADR-033: it vouches for nothing else); `includeMetadataChanges` on every built-in collection (more
  events and re-checks for every page, still no proof for a missing doc); a scheduled sitemap job (needs Blaze /
  Functions or another secret-bearing workflow); hiding the loading screen on a fixed delay.

## ADR-039 (PR #31) — Coptic calendar engine, liturgical day at 18:00, Coptic date strip

- **Context (owner plan «التقرير المعماري وخارطة تطوير بوابة الكنيسة للمناسبات الاستثنائية», `docs/holy-week-and-revivals-roadmap.md`,
  4 Nov 2026):** the portal changed day at civil midnight, but the Church's day starts the evening before («بصخة
  ليلة الثلاثاء» is prayed on Monday evening). No Coptic date was shown anywhere.
- **Decision:** `lib/domain/coptic_calendar.dart` (pure Dart, offline): Gregorian ↔ Coptic through the Julian Day
  Number (1 Tout 1 AM = JDN 1825030; Coptic leap year when `year % 4 == 3`, so 1 Tout 1744 = 12 Sep 2027), Arabic /
  English month names, «الأربعاء ٢٥ بابه ١٧٤٣ ش». `liturgicalDayAt(instant, mode:, fixedAt:)`: **default a fixed
  18:00** (owner, 4 Nov 2026: "keep the plan exactly"), admin-editable (`settings/features.dayStartsAt`, `00:00` =
  civil midnight); optional mode `sunset` = the actual sunset at the **church in Alexandria** (`lib/domain/sun.dart`,
  NOAA general solar position equations, church coordinates 31.260138 N, 30.01129 E, or `settings/church.lat/lng`;
  checked within 2 min of timeanddate.com). Africa/Cairo (Egypt's single time zone) is only the clock; **no time-zone
  label is shown anywhere in the UI** (owner) — the existing «توقيت القاهرة» / "Cairo time" admin labels and hints were
  removed.
- Uses: `CopticDateStrip` (top of every page by default; `copticStrip` = all / home / off) shows the liturgical day
  («ليلة الخميس …» after the start); the **verse of the day** rotates on the liturgical day
  (`resolveDailyVerse(..., day:)`); the next-service card labels a service after the start «الليلة • ليلة الخميس»
  (`TodaySettings.isEveService`). `computeNextMass` itself is unchanged (real instants). Movable feasts reuse
  `orthodoxEaster` (the Holy Week theme's computus).
- **Footer note (PR #30 left-over):** `SteadySeedNote` shows «تعرض البيانات المحفوظة مع التطبيق» only once
  `servingSeed` has stayed true for 4 s on live Firestore (at once in seed mode), so a stream briefly on the seed
  during a cold start (`/page/<slug>`) no longer flashes it.
- Tests: `test/coptic_calendar_test.dart` (known dates from api.katameros.app: 1 Tout 1743 = 11 Sep 2026, 29 Kiahk
  1743 = 7 Jan 2027, 28 Kiahk 1744 = 7 Jan 2028, 1 Tout 1744 = 12 Sep 2027; 1900–2100 round trip; cut-over incl.
  EEST; sunsets), `test/today_widgets_test.dart`.

## ADR-040 (PR #31) — Top event of the day (church event > Katameros > computed feasts) and the live banner, at no Firestore cost

- **Owner constraints (4 Nov 2026):** Spark plan (no Cloud Functions, no paid proxy); keep Firebase free quotas: no new
  always-on listeners, no Firestore reads per visitor for the Katameros data (a static Hosting JSON), new settings
  inside existing settings docs, no polling. The Katameros fetch runs in a **scheduled GitHub Action**, not in the
  client (owner reversed a direct-call idea; for the record the API is MIT open source, answers
  `Access-Control-Allow-Origin: *` and documents no rate limit).
- **Hierarchy (`resolveTopEvent`, `lib/domain/today.dart`):** (1) an admin church event covering today and not yet
  ended (on the eve, after the day's start: one covering the liturgical day) — title, times, speaker, topic, note,
  link; (2) otherwise, when `commemoration` is on, the **Katameros** feast title / Synaxarium entries of the
  liturgical day; (3) otherwise the **computed feast list** (`lib/domain/coptic_feasts.dart`: Nayrouz, Cross,
  Nativity on 7 Jan, Theophany 11 Touba, Annunciation 29 Baramhat, Entry into Egypt, Transfiguration, Assumption,
  fasts' first days, and from Easter: Nineveh, Great Lent, Lazarus Saturday, Palm Sunday, Holy Week days, Easter,
  Thomas Sunday, Ascension, Pentecost, Apostles' fast). `topEvent` off hides the card.
- **Storage:** all in **`settings/features`** (already streamed on every visit): `copticStrip`, `dayStartMode`,
  `dayStartsAt`, `topEvent`, `commemoration`, `liveEnabled`, `liveUrl`, `liveLabelAr/En`, `liveEndsAt`, and
  `dayEvents` (≤ 20 strings, `date␟endDate␟start␟end␟titleAr␟titleEn␟speakerAr␟speakerEn␟topicAr␟topicEn␟noteAr␟noteEn␟link`,
  one regex each in the rules — `validDayEvent`). Parsed into `FeatureSettings.today` / `.dayEvents`, **never written
  by `FeatureSettings.toMap()`**; edited in /admin → **«اليوم والبث المباشر» / Today & live stream** (generic
  `DocDef` form on `settings/features`, which writes only the keys it changed). No new collection, no new listener.
- **Katameros → `/data/today.json`:** `tool/fetch_synaxarium.js` (Node 22, built-ins only) fetches
  `https://api.katameros.app/readings/gregorian/dd-MM-yyyy?languageId=3|2` for the Cairo days yesterday … +7 (18 small
  GETs), keeps the feast title, Coptic date and Synaxarium titles (≈ 3 KB). `.github/workflows/synaxarium.yml` runs it
  at 16:10 and 22:10 UTC (18:10 / 00:10 in winter, 19:10 / 01:10 in summer, local) and `tool/publish_hosting_file.js`
  publishes the one file **without rebuilding**: Hosting REST API v1beta1 — clone the live version (excluding the
  file), `populateFiles` + upload the gzip, finalize, release. Concurrency group `hosting-live` is shared with
  `deploy.yml`'s `deploy-live`, so a clone can never roll back a fresh deploy; `deploy.yml`'s build also writes the
  file (fallback: the live copy); only when both Katameros and the live site fail is the file missing from that
  release, until the next scheduled publish (visitors keep their stored copy / the computed feast list). The fetcher
  retries each request once, writes a day only with both languages, and keeps the previously published entry for a
  day that still fails (PR #31 review). Each publish adds a Hosting version (files are
  de-duplicated); the owner can cap kept versions in the Firebase console (Hosting → release storage settings).
- **Client (`lib/data/synaxarium_source.dart`):** after the page is complete and idle (`ContentReady.whenIdle`), one
  same-origin GET of `/data/today.json` **only when the copy stored on the device (shared_preferences / localStorage)
  has no entry for the liturgical day** — so about one ~3 KB request per device per week at most (the file covers 8
  days), none in seed mode. Any failure → stored copy → computed feasts. Credit line «المصدر: القطمارس (katameros.app)».
- **Live banner (`LiveStreamBanner`):** red bar at the top of every page while `liveEnabled` and an http(s)
  `liveUrl` (YouTube / Facebook / any) and before `liveEndsAt`; pulsing dot (static under reduced motion); one tap
  opens the stream; default text «بث مباشر الآن من الكنيسة», admin text optional. Re-evaluated by the existing 30 s
  clock (`nowProvider`), so the automatic switch-off needs no polling.
- **Cost per visit (Firestore):** reads **+0**, listeners **+0**, writes **+0** (everything rides on the existing
  `settings/features` listener); an admin save of the Today screen = 1 write. Hosting: ≤ 1 × ~3 KB GET per device
  per day (usually per week). GitHub Actions: 2 short runs a day.
- Rules: `validFeatures` allow-list + checks (`copticStrip` ∈ all/home/off, `dayStartMode` ∈ fixed/sunset,
  `dayStartsAt` HH:mm, bools, `liveUrl` http(s) ≤ 500, labels ≤ 120, `liveEndsAt` timestamp/null, `dayEvents` ≤ 20
  valid strings) — `tool/rules_test` "ADR-039 / ADR-040" group.

## ADR-041 (PR #32) — Programme details on services, meetings and seasons: speaker, topic, choir, venue, audience, Drive PDF link

- **Context (owner plan §2.2, §2.3, §2.5, `docs/holy-week-and-revivals-roadmap.md`):** revival nights need the
  preacher, sermon title and choir; Holy Week prayers run in parallel in several halls (main church, lower hall,
  services building) for different age groups; the Pascha booklet / speakers list should be one tap away.
- **Decision:** one shared, all-optional field set `ProgramInfo` (`lib/domain/program.dart`) on `Liturgy`, `Meeting`
  and `Season`: `speakerAr/En` (≤ 200), `topicAr/En` (≤ 300), `choirAr/En` (≤ 200), `venue` / `audience` (keys of
  admin lists), `attachmentUrl` (**https link only — Google Drive or any page; nothing is uploaded, owner 4 Nov 2026**)
  + `attachmentLabelAr/En` (≤ 80). Missing keys = nothing shown, so existing cards are unchanged.
- **Venues / audiences** are admin lists in `settings/features.venues` / `.audiences` (≤ 12 strings each,
  `key␟labelAr␟labelEn`; missing / empty = defaults الكنيسة الكبرى / القاعة السفلية / مبنى الخدمات and عام / شباب /
  أطفال), edited in the new /admin screen «إعدادات المواسم» / "Season settings" (generic form, writes only changed
  keys). No new document, collection or listener: `settings/features` is already streamed. Items store the KEY, so a
  renamed hall updates everywhere.
  A key missing from the admin list still resolves through the built-in defaults (`venue()` / `audience()` fall back,
  `ProgramOptions.withUsed` keeps it in chips and in the item's dropdown), so items saved with `main` / `youth` keep
  their label after the admin replaces the list (Sentry review on PR #32).
- **Parallel prayers:** `parallelServices()` (`lib/domain/schedule.dart`) — same date (or weekday), overlapping times
  (no end = one minute), different venue (or free-text place) — adds «وفي نفس الوقت: القاعة السفلية (شباب)» to each
  card — on every list of /mass-schedule (season services, additive revivals, one-off special services and the
  regular weekday tabs; Codex review on PR #32); the seasonal lists get audience filter chips when two or more
  audiences are used (a service without an audience is for everyone). The chips live in the seasonal view only, so
  switching views clears the filter (Sentry review on PR #32), and a chosen audience applies only while its chip is
  shown; a service with no audience or an unknown audience key shows under every chip (`audienceMatches`, Sentry
  review on PR #32). CodeRabbit round on PR #32: one parallel map per view (services of two seasons can overlap); a venue key and
  its own Arabic name typed as free text are the same place (`parallelServices(list, opts)` keys venues by label);
  English-only places compare with English-only places; an end at or before the start crosses midnight (as
  `_occurrence`); the next-service card shows the line too, from that day's real occurrences (`parallelOccurrences`, so a suppressed or out-of-season service is never named — Sentry); an unknown venue key falls back to the free-text place.
  Admin: a repeated venue / audience key is refused on the later row (`FieldDef.rowUniqueKey`, `validateRowUnique`,
  error `duplicateKey`); the programme pill counts a chosen venue / audience. Rules: `attachmentUrl` path up to 500
  characters with an overall 500 cap, no whitespace (tab / newline) in host or path.
- **UI:** `ProgramDetails` widget (venue / audience pills, speaker / topic / choir lines, PDF button) on the liturgy
  card, the next-service card, the season header on /mass-schedule, the meeting card; meeting detail pages list them
  as facts. Admin: a collapsible «البرنامج: المتكلم والمكان والفئة وملف PDF» group (`FieldGroup.program`) on the
  three collections, with run-time venue / audience dropdowns.
- **Rules:** `programKeys()` added to the three allow-lists; `validProgram(d, changed)` checks all eleven on ONE
  joined string (one regex) only when one changes; `ownFieldsUnchanged` accepts programme-only meeting edits;
  `validProgramOptions` checks each list with one `join` + regex. Worst case (meeting with full detail page + every
  programme key) stays under the 1,000-expression cap (emulator group "ADR-041").
- Firebase cost per visit: +0 reads, +0 listeners. Tests: `test/program_test.dart`, rules group "ADR-041".

## ADR-042 (PR #33) — Season presets: one reversible «تجهيز الموسم» action, season verse sets, assistant season limit and topics, hero v2

- **Context (owner plan §2.6, §3, §4 SOP; `docs/holy-week-and-revivals-roadmap.md` gap 6):** before Holy Week the
  owner flips five or six switches by hand (weekly schedule replaced, meetings and clinics hidden, calm hero, no
  wedding bookings, live link, booklet) and must remember to flip them all back; the assistant's 3 questions a day run
  out at once in busy seasons and it offered sections that were switched off; "verse of the day" ignored the season.
- **Decision — season preset (`lib/domain/season_preset.dart`, /admin «تجهيز الموسم» `SeasonPresetScreen`):** pick a
  season, tick up to 7 options (`replaceRegular`, `hideMeetings`, `hideClinics`, `heroMotionOff`, `weddingOff`,
  `live`, `pdf`; defaults per season kind — Holy Week ticks the first five, Pascha / Nativity only `replaceRegular`,
  revivals none), confirm a dialog that lists every change. `planApply` writes the changes AND the values they replace
  into `settings/features.seasonPreset` `{seasonId, seasonKey, appliedAt, endsAt, options, previous}` and activates the
  season; «استرجاع الإعدادات السابقة» (`planRestore`, confirmed) writes `previous` back and clears the preset. Each is
  ONE batched write (`AdminBackend.saveDocs`) of `settings/features` + `seasons/{id}` (a deleted season is never
  recreated). `sections` is written whole (validSections), from the switches read just before.
- **Auto-revert at the season end without a write or a Cloud Function:** `FeatureSettings.effectiveAt(instant)` gives
  visitors the `previous` values of the switches the preset changed once `endsAt` has passed; `featuresProvider`
  watches the clock through a bool, so it rebuilds once at the end. The live link already stops at `liveEndsAt` =
  season end, and the season stops by its own dates. The stored values change only when the admin presses restore
  (the screen says the season is over and visitors already see the normal site). A season without an end date never
  reverts on its own (the screen warns).
- **Wedding switch:** `settings/features.weddingBookingOff` hides the `wedding` subtype of booking categories on the
  contact form and in the assistant's contact context (`ContactSettings.withoutWedding`); condolences stay. A booking
  category whose only choice was the wedding is hidden while the switch is on, so an unspecified hall booking can't be
  sent instead (Codex review on PR #33).
- **Season verse sets (`lib/domain/season_verses.dart`):** `settings/features.seasonVerses` (≤ 40 rows
  `seasonKey␟textAr␟refAr`, edited in «إعدادات المواسم»). While a season with verses is active (the latest-starting
  one when several), the home verse rotates through its set by liturgical day; a fixed admin verse still wins; no set
  = the general list. The home verse reads the seasons stream only when sets exist (the next-service card already
  opens it).
- **Assistant:** `perDaySeason` in `settings/assistant` (1–100, default 6) applies while an exceptional season is
  active (`holy_week`, `pascha`, `nativity`, `revival_maximus`, `revival_moses`; not `summer`) via
  `withSeasonLimit` (a season never lowers a higher ordinary `perDay` — Sentry review on PR #33); allowed-topic lines (defaults and the admin's) are dropped when a section group they name is
  all off (`topicSectionWords` / `topicsFor`; history and milestones are separate groups, so «history and
  milestones» goes when either is off — Codex review on PR #33); the prompt names switched-off sections ("do not offer") and the current season
  first ("use that season's schedule"); the answer cache key uses the filtered topics.
- **Hero v2:** the owner-approved Gemini clip as muted 9 s loops whose last second cross-fades into the first (no
  seam): `hero_clouds.mp4` 1280×720 (≈ 241 KB, was 308 KB), `hero_clouds_tall.mp4` 432×768 (≈ 117 KB); posters are the
  first frames (`hero_poster.webp` 1280×720, `hero_poster_tall.webp` 432×768; `web/index.html` reserves 432×768); stills
  `hero_wide*` / `hero_tall` regraded to match. Faststart (moov before mdat), no audio track.
- **Rules:** `validFeatures` allows `seasonVerses` (`validSeasonVerses`: one `join` + regex), `seasonPreset`
  (`validSeasonPreset`: key lists, timestamps, bools, the four strings checked as one joined string) and
  `weddingBookingOff` (bool); `validAssistant` allows `perDaySeason` 1–100. Emulator group "ADR-042" (apply / restore
  batch, bad presets, verse rows, limit range).
- **Cost:** visitors +0 reads, +0 listeners in the default layout (three more keys in the already-streamed
  `settings/features`; the seasons stream is already open on home for the next-service card and on /ask). Exception
  (CodeRabbit review on PR #33): while season verses exist and the next-service card is hidden (or the schedule is
  off), the home verse opens the seasons listener itself (+1 listener, ≈ 6 docs). Admin screen: 2 listeners while
  open (`seasons` ≈ 6 docs + 1 doc). Apply = 1 transaction (2 document reads + 2 writes) that re-plans from the
  current documents, so a switch saved meanwhile by another admin is kept, a preset applied meanwhile is never
  overwritten and a season deleted meanwhile is not recreated; restore = 1 transaction (2 reads + ≤ 2 writes);
  auto-revert = 0 writes. Admin screen review fixes: an ended season can't be applied (its `active` would stay on), the
  live link is cleared when another season is picked, links over 500 characters are refused before the dialog, and a
  load error is shown instead of a spinner. The home verse waits for the seasons while season verses exist (no general
  verse flash); /ask waits up to 5 s for the seasons before the daily-limit check. The preset keeps the season end it
  was applied with (visitors need no seasons listener for the auto-revert); when the admin later moves the season's
  end, the applied card says so and «نقل الرجوع التلقائي إلى النهاية الجديدة» moves `seasonPreset.endsAt` (and the
  live end the preset set) in one transaction (`planSyncEnd`, Sentry review on PR #33). After the end, the switches
  the preset covered follow the preset's previous values until «استرجاع» (by design: the screen says so). Hero video bytes −67 KB on
  tablets / desktops, +5 KB on phones.
- Tests: `test/season_preset_test.dart` (preset domain, auto-revert, verse sets, assistant limit / topics / prompt,
  wedding switch, admin screen apply / restore / validation / deleted season, poster sizes vs `index.html`, video
  duration / faststart / no audio / byte budgets), rules group "ADR-042".

## ADR-043 (PR #37) — Occasion sub-themes follow the church season; no violet anywhere; Holy Week simulation fixes

- **Context (Holy Week simulation, 4 Nov 2026, `work/sim-holy-week/report.md`):** the screenshots showed violet
  where no theme asked for it. Cause: widgets that read `Theme.of(context).colorScheme.primary` / containers instead of
  the palette, so Material 3's seeded tones (and the default violet scheme of a bare `MaterialApp`) leaked through;
  the fasts palette itself was violet (`#4A235A`) and so was the `purple` accent preset. The theme also never followed
  the season documents: Holy Week turned dark only on the computed Coptic Easter dates or an admin range, so an
  off-date Holy Week (or a fast / Marian season) kept the normal theme. The simulation also found B1 (next-service
  card skipped Holy Week prayers stored as `other`), B2 (dangling «—» in the "happening now" line), B3 (no venue /
  audience in the assistant's service lines), B4 (the seed's undated Holy Week templates mixed into an owner's dated
  Holy Week), B5 (two seasons with the same name in the preset picker) and the `kids` / `children` audience key.
- **Decision — palettes (`ThemePresets.palettes`, `lib/domain/occasion_theme.dart`):** Holy Week = black cloth
  `#0C0B0A`, charcoal `#1A1817` panels, ashen-silver `#C8C2BA` accent, ash-white ink, crimson `#7A1016` on silver and
  `#E07468` script on black, the gold dimmed to ashen parchment (`#C9BCA6`) — no gold, no violet. Fasts = ash
  `#F0EEEA` / stone `#E4E0D8` with a deep oxblood-umber `#4F2420` accent and oxblood `#7A2621` script. The legacy
  `purple` key stays valid in stored documents and the rules but reads as the same oxblood accent and is hidden from
  the admin pickers (`ThemePresets.pickable`). Golden hour, Resurrection, Nativity, Epiphany, Marian, navy / green /
  brown unchanged.
- **Every widget reads palette roles:** `context.pal` gained the scene accents (`SceneAccents.of(key, palette)`:
  ornament, bar / barDeep / onBar / onBarAccent / barEdge for title bands and filled buttons, ribbon, sepia, halo,
  notice, alert, success, live, cross, shadow tint), and `buildTheme` fills **every** Material scheme role (containers,
  tertiary, surface tints…) from the palette, so a stray Material default can't drift to violet. A test bans
  `Color(0x…)`, `Colors.*` and `AppColors.*` in `lib/ui` outside marked exemptions and scans each preset's scheme for
  violet hues.
- **The theme follows the active season (`occasions.followSeason`, default on; `occasions.seasonThemes`):** each
  season key maps to a preset or `none` (defaults: holy_week → holyWeek, pascha → resurrection, nativity → nativity,
  epiphany → epiphany, marian → marian, fast → fasting; revivals and summer → none). Only differences from the
  defaults are stored. **Precedence** (`OccasionConfig.resolve`): an admin range (with `auto`) > the active season's
  theme (with `followSeason`; when several are active the first in `SeasonThemes.seasonKeys` order wins — Holy Week
  over a fast, a feast over a revival) > the Coptic Easter dates (with `auto` + `easter`) > the selected theme. The
  admin «ثيم الموقع والمناسبات» card shows «الثيم يتبع الموسم الكنسي الجاري» and the «ثيم كل موسم» rows; the "in force
  today" line names the source «حسب الموسم الكنسي الجاري». New season keys `epiphany`, `marian`, `fast` (season form,
  services, verse sets, preset; rules lists).
- **Season preset (ADR-042) item «ثيم الموسم»:** an 8th option that sets `theme` to the season key's theme and keeps the
  old value in `previous.theme` (restore / auto-revert give it back). Offered only for a key that brings a theme and
  ticked by default only when `followSeason` is off (with it on the theme already follows the season; the hint says
  so). The preset now also stores the season's `startsAt`, so until the seasons list has loaded the theme can follow
  the applied preset's season from the first paint (`activeSeasonKeysProvider`).
- **Holy Week fixes:** B1 — while a season that replaces the regular schedule is active, every service of that season
  counts for the next-service card whatever its type, and the card is titled «الصلاة القادمة» (`computeNextMass`).
  B2 — "happening now" uses the free-text place, else the venue's name, and drops the dash when neither
  (`serviceWithPlace`). B3 — the assistant's service lines carry venue and audience names. **B4 handled narrowly
  (deviation from the report's suggestion):** the report suggested ignoring every undated seasonal service once a
  season has any dated one. We drop an undated (weekday) service only **on the days** where a schedule-replacing season
  has dated services of its own (`seasonHasDatedServicesOn`; season lists via `liturgyInSeason`), because the seed's
  Holy Week 2027 is templates only and a partly-entered programme would otherwise lose its other days; additive
  seasons (revivals) keep their nightly services on a dated feast. So the templates of weekdays the owner has not
  entered yet still show (marked «بيانات تجريبية») until he hides them or enters those days. B5 — season names in the
  preset picker carry the year. Audience alias: `kids` and `children` share one label, chip and filter.
- **Rules:** `validOccasions` allows `followSeason` (bool) and `seasonThemes` (season keys → theme keys or `none`),
  `validSeasonPreset` allows `startsAt`, the `theme` option (≤ 8 options, no duplicates) and `previous.theme`; the season
  key lists add `epiphany`, `marian`, `fast`. **Expression budget:** the new checks pushed the ADR-025 "twelve new
  slots in one write" case past Firestore's 1,000-expression limit. Fix: all slot shapes are checked by ONE regex over
  the joined schedule values (with a split count that refuses a value carrying the separator); per changed slot only
  start ≤ end remains; `seasonThemes` is checked only when present and changed, its values as one joined regex.
  Twelve new slots plus a full season map now fit one write (emulator test). Emulator group "ADR-043".
- **Cost (seasons listener):** the theme sits at the app root, so with `followSeason` on (the default) every visit now
  holds the `seasons` listener for its whole length (+1 listener, ≈ 5–8 small docs, re-sent only when a season doc
  changes). Home, /mass-schedule and /ask already held it (next-service card, assistant), so the increase is on the
  other pages and on visits that never open home. While it loads, the theme follows `settings/features.seasonPreset`
  (already streamed: +0). Switching «الثيم يتبع الموسم» off removes the listener from pages that did not hold it.
  Otherwise +0 reads: two more keys in the already-streamed `settings/features`.
- **Review fixes (Sentry on PR #37):** selected chips get a stronger edge (Holy Week's crimson `barEdge`, else the
  ornament, 1.6 px) because on dark scenes the band colour alone was close to the unselected surface; after the
  season end a preset whose previous theme was empty gives visitors the default theme, as «استرجاع» writes it.
- Tests: `test/occasion_subthemes_test.dart` (palettes, no violet in any scheme, no hard-coded colours in `lib/ui`,
  precedence, season map, legacy `purple`, preset theme item / restore / auto-revert, provider fallback to the preset),
  `test/holy_week_fixes_test.dart` (B1–B5, alias), rules group "ADR-043". Before / after renders of Holy Week, fasting,
  golden hour, resurrection and nativity at 390 px Arabic were checked by eye (no violet pixels after).

## ADR-044 (PR #35) — Liturgical web loading screen and a top utility bar (Coptic date + live badge) on the palette

(PR #35 first called itself ADR-043; PR #37 merged first with that number, so this is ADR-044.)

- **Context:**
  1. The ADR-037 first paint (a static copy of the hero: poster + church name + spinner) did not read as a church
     loading screen, and the owner wanted a calmer, liturgical identity while Flutter and the first Firestore data load.
  2. The Coptic date strip (ADR-039) sat inside the body column under the app bar and crowded the home hero title.
  3. While the church streams, visitors should see a small, persistent live indicator on every page.
  4. ADR-043 (PR #37) requires every UI colour to come from the occasion palette (test bans hard-coded colours in
     `lib/ui`), so Holy Week turns the whole shell charcoal.
- **Decision:**
  1. **Loading screen (`web/index.html`):** cream `#FBF3E4` (= `manifest.json` `background_color`), the parish seal
     (`assets/assets/branding/seal.png` — the same 27 KB file `ChurchSeal` loads, so it is downloaded once; decorative
     `alt=""` because the name follows), church name in Lalezar maroon `#6E1C1C`, a 220×4 px gold track with a shimmer
     bar. Pulse and shimmer animate `transform` only, the final fade `opacity` (both composited); a static drop-shadow. A visually hidden `role="status"`
     «جارٍ التحميل…» keeps the loading announcement; `splashFailed()` replaces the track with the reload message.
     Hero posters stay preloaded (and referenced by a hidden `<img>`) so the Flutter hero paints from cache. Dismissal
     unchanged (ADR-038: `app-content-ready`, ≤ 9 s after the first frame), 0.6 s fade, then removed; reduced motion
     stops both animations. The static HTML cannot know the occasion theme (cream on every theme).
  2. **Top utility bar (`TopUtilityBar` in `today_widgets.dart`, alias `CopticDateStrip`):** above the `AppBar` inside
     the shell's `PreferredSize`; title-band roles from the palette (`barGradient`, `onBar`, `onBarAccent`,
     `barEdge` / `ornamentLine`); 32 px at 100 % text, grows to 44 px with text capped at 1.6× (`heightFor`) instead
     of clipping; the date is `Expanded` and the live badge keeps its own width (≤ 150 px, ellipsis) — Sentry review.
     Live badge (`topBarLiveBadge`): theme `live` / `onLive`, 7 px pulse dot, admin live label or «مباشر» / "Live"
     (new l10n `liveBadge`), tap opens the stream. The bar shows when the date is shown on this page
     (`copticStrip`) or while live.
  3. **AppShell:** strip removed from the body column; the status-bar inset above the bar is `pal.bar`; the seal tab
     moves down by the bar height; the shell watches the clock via `nowProvider.select(liveBadgeOn)` so it rebuilds
     only when the bar appears / disappears. `LiveStreamBanner` stays under the app bar on every page.
  5. **Live on Home vs other pages (owner decision, 5 Nov):** on Home (`/`) only the red `LiveStreamBanner` (with its
     «شاهد البث» button) shows; the top-bar badge hides there while the banner shows. Every other page shows the badge
     (plus the banner). The badge is a button for touch, keyboard (focusable `InkWell`, Enter / Space) and screen
     readers (label «<live label> — شاهد البث», tap action) and opens `liveUrl` exactly like the banner.
     `TodaySettings.liveBadgeOn(now, location)` = `liveOn(now) && !(liveBadgeHideOnHome && location == '/')`, used by
     both `TopUtilityBar` and `AppShell` (no empty bar on Home when the date is off). Admin switch in «اليوم والبث
     المباشر»: «إخفاء شارة البث في الرئيسية عند ظهور الشريط» = `settings/features.liveBadgeHideOnHome` (bool, missing =
     on; off = Home shows both). Rules: the key is allowed and checked with `optBool` inside the existing live gate
     (`changed.hasAny([... 'liveBadgeHideOnHome'])`), +2 expressions only when a live key changes. Budget check found a
     latent limit (already on main): 20 church events with end dates plus any other changed Today key in **one** write
     exceed the 1,000 expressions, so the editor's save would fail. Fix: `dayEvents` joins `separatelySavedKeys`
     (`splitSavePayload`: the other Today keys first, then the events in their own write); the emulator test saves the
     whole form that way and shows the single write fails.
  4. **Review fixes on merge (5 Nov):** hard-coded `#3B0A0A` / gold / white / red replaced by palette roles (would
     fail ADR-043's test and stay burgundy on Holy Week); `HaloText` outline back to 2.5 px (the 3.0 px change worked
     around a Holy Week contrast failure that ADR-043's palette already fixes; tests pass at 2.5); the
     `SynaxariumSource` fallback to the live URL and the seed-mode fetch on web were removed — the live site sends no
     `Access-Control-Allow-Origin`, so a browser on another origin can never read it (and preview channels already
     serve their own `/data/today.json`); `Icon-192.png` (57 KB, preloaded) replaced by the shared 27 KB seal.
     Sentry review on `5398d91`: with the bar shown, the AppBar's `systemOverlayStyle` region sits below the status
     bar, so the icons over the dark band were left to the platform default — the band now carries its own
     `AnnotatedRegion<SystemUiOverlayStyle>` (`statusBarStyleOn(pal.bar)`: light icons on a dark band; native / PWA).
- **Cost:** +0 Firestore reads, +0 listeners, +0 writes, no new collection (reuses `todaySettingsProvider` and
  `nowProvider`; the badge switch is one more key in `settings/features`). First
  paint: −the visible poster (LCP is now the name / seal, painted with the first frame of HTML), seal shared with the app.
- **Tests:** `test/pagespeed_test.dart` (seal path / alt / size, no `Icon-192`, status text, only composited
  properties in keyframes, manifest colour), `test/today_widgets_test.dart` (32 px, badge tap, 320 px / long label,
  200 % text grows to 44 px, palette roles + contrast on Golden hour and Holy Week, date width next to the badge,
  AppShell placement and seal offset, landscape insets; Home shows only the banner, other pages show the badge, badge
  tap / Tab+Enter / semantics open the stream, switch off shows both, no empty bar on Home with the date off),
  `tool/rules_test/rules.test.mjs` (`liveBadgeHideOnHome` bool accepted / non-bool rejected; whole Today form in one write).

## ADR-045 (PR #38) — Simulation fixes: every active season's service on the next-service card, programme while «يُقام الآن», top event falls back to tonight's programme service, assistant grounds programme / events / live / paused weddings, seed templates never mix into an owner's season

- **Context:** three local simulations (`work/sim-holy-week`, the ADR-043 re-run, `work/sim-revival`, 4–5 Nov 2026, Firestore
  emulator + the real app) left these failures on `e197da9`:
  1. **B1** the next-service card skipped an *additive* revival night (`vespers` / `other`): `computeNextMass.counts`
     took `types = {'mass'}` plus services of schedule-*replacing* seasons only, so at 18:00 / 18:30 on the revival
     evening it showed tomorrow's 06:30 mass under «جدول موسمي مُفعّل: نهضة…».
  2. **B2** «يُقام الآن» rendered only «name — place»; speaker, topic, choir and the PDF button vanished exactly while
     the service runs (18:30–21:30).
  3. **B3** the assistant had no speaker / topic / choir / PDF per service, no church events of the day
     (`dayEvents`) and no live link: "who speaks at the revival tonight?" could not be grounded.
  4. **B4** with `weddingBookingOff` the wedding subtype was dropped silently from the assistant's contact section.
  5. **B5** undated seed templates (`rev-max-1…7`, `hw-day-*` / `hw-eve-*`, all `sample: true`) attached to every
     season with their key; ADR-043's per-day rule applied to replacing seasons only and kept templates of days the
     owner had not entered yet.
  6. **Spec gap (owner):** the Home top event should show tonight's revival with speaker, topic and a PDF button; it read
     only `dayEvents`, and a day event's Drive link opened from «اعرف المزيد» with no label.
- **Decision:**
  1. `computeNextMass`: a service counts when its type is in `types` **or** it belongs to any **active** season
     (additive included), whatever its type; `occurrencesForDay` already merges additive seasons with the regular
     schedule (morning masses stay). The card title is «الصلاة القادمة» when a replacing season is active or the
     service shown is not a mass. This reverses ADR-043's "additive: only masses count".
  2. The happening-now box renders `ProgramDetails` (speaker, topic, choir, audience, PDF; the venue pill only when
     the line shows a free-text place instead of the venue).
  3. `_liturgyLine` appends `speaker`, `topic`, `choir` and `<label or "programme PDF">: <url>`. New prompt sections:
     «Live stream now» (label + `liveUrl`, only while `today.liveOn(now)`) and «Church events (today and the next 7
     days)» from `dayEvents` (only while the `topEvent` card is on; an in-app link to a switched-off section is left out).
  4. `_contactForm`: with `weddingBookingOff` and a visible booking category, one explicit line — wedding (فرح) hall
     bookings are not accepted this season; the other subtypes (عزاء) stay open via /contact.
  5. Seed templates (`undatedSuppressedOn`, `seasonHasRealServices`, `liturgyInSeason`), both season types:
     (a) an undated **`sample: true`** service is not part of a season that has **any non-sample service** (dated in
     its window, or undated of its key); (b) any undated service gives way on a day where the season has a dated
     **non-sample** service — any such service for a replacing season, an **overlapping** one for an additive season
     (a real nightly revival service still runs on its dated feast-morning liturgy). Seasons made only of samples
     (the bundled seed, all of 2027) are unchanged.
  6. Top event hierarchy: admin church event > **today's / tonight's programme service** (new step: the first
     not-ended occurrence of an active season with a speaker or topic, civil today plus yesterday's still running;
     kicker «الليلة في الكنيسة» / «اليوم في الكنيسة»; time + `ProgramDetails` with its labelled PDF button) > Katameros >
     computed feasts. Admin switch «عند عدم وجود حدث: اعرض خدمة اليوم / الليلة من برنامج الموسم» =
     `settings/features.topEventServices` (bool, missing = on). Day events get three optional trailing fields
     `attachmentUrl` (https), `attachmentLabelAr`, `attachmentLabelEn` (≤ 80) and their own button (`topEventPdf`).
  7. Assistant limits: `perMinute` (default 4) stays — it only stops bursts; its admin hint now explains it applies
     together with the daily / season limit (4 a minute + 6 a day = wait a minute after the 4th quick question).
     `AssistantPage` reads `nowProvider` (real time in production) for the season limit and the instruction.
  8. **Review fixes (CodeRabbit on PR #38):** a dated service that starts before its season (morning service on an
     18:00-start day) no longer suppresses that day's weekday services; the wedding-pause line is written even when the
     booking category had only the wedding choice; the assistant page's history key also covers the live link, church
     events and service programmes (`assistantProgrammeSignature`); a sample programme service in the top event shows
     «مواعيد تقريبية»; the day-event row cap is 4,200 characters and the PDF link has no whitespace, host parts ≤ 100 + 100
     and path ≤ 290 (≤ 500 in total, the editor's limit); hints say the fallback needs the next-service card on Home and
     that `commemoration` off still lets programme services show. Declined: a minimum-build gate for `dayEvents` (an
     admin tab from before this PR would rewrite events as 13 fields — every admin gets the new build on reload, and no
     PDF field exists on live yet).
  Not changed (documented designs, reports' "spec mismatch"): a live banner switched on by hand without `liveEndsAt`
  outlives the season; stored switches stay until «استرجاع»; the wedding choice is a subtype of «حجز قاعة».
- **Rules:** `topEventServices` joins the Today gate (`optBool`, +1 expression only when a Today key changes);
  `validDayEvent`'s single regex gains an optional `(␟https-url␟label≤80␟label≤80)?` tail (still one expression per
  event; a 13-field string from before stays valid). 20 events with PDFs and 80-character labels fit one write (test).
- **Cost:** +0 reads, +0 listeners, +0 writes, no new collection. The top-event step reads `liturgiesProvider` /
  `seasonsProvider` only while Home shows the next-service card (which already holds both), else it is skipped.
- **Tests:** `test/season_programme_fixes_test.dart` (B1 domain + card, B2 box, B3 lines / events / live, B4 line,
  B5 additive / replacing / seed-only / real seed / overlap, top-event fallback / precedence / switch / no programme,
  encoded 13 / 16 fields, top-event and day-event PDF buttons); `holy_week_fixes_test.dart` (additive case updated);
  rules group "ADR-045". Simulations re-run from scratch on the merge commit: `work/fix-sims/report.md`.

## ADR-046 (PR #39) — Live user test fixes: top event waits for the stored features, English title before boot, App Check lazy again, no public sample marks, Coptic date fallback, pope-visit images on Hosting

- **Context:** the live user test of 5 Nov 2026 (`work/live-findings/rca.md`, main `af8c917`) found:
  1. the top-event card showed once on a cold load and vanished (the seeding check timed out, `guardSeeded` served
     the bundled `seed.features` — no today keys, so `topEvent` / `commemoration` read true — and the stored doc with
     `topEvent: false` replaced it 4 s later);
  2. `/?lang=en` kept the Arabic `<title>` and `lang="ar"` for 6–9 s, until `MaterialApp` built;
  3. after one visit to `/ask`, every later page load (Home, /contact) loaded reCAPTCHA Enterprise (~700 KiB) and called
     the App Check exchange: the FlutterFire App Check web plugin saves `FlutterFire-[DEFAULT]-recaptchaType` /
     `…-recaptchaSiteKey` in `localStorage` and re-activates App Check at `Firebase.initializeApp`
     (`firebase_app_check_web-0.3.1+3/lib/firebase_app_check_web.dart:41-82`), defeating ADR-037;
  4. the /about header read «تعرّف على عن الكنيسة» (accent `accent_about` + title «عن الكنيسة»);
  5. «بيانات تجريبية» badges and the yellow «مواعيد تقريبية» banner on every page — live has 47/47 liturgies, 4 priests
     and 4 facilities with `sample: true`; the owner does not want them at launch;
  6. `/data/today.json` had `coptic: ""` for 2026-11-08 (Katameros answered `copticDate: null`);
  7. `milestones/pope-visit` hotlinks 4 images from `copticorthodox.church` (CanvasKit fetch fails CORS, the `<img>`
     fallback shows them, with a console error and a double request).
- **Decision:**
  1. `featuresLiveProvider` / `featuresLive()` (`lib/state/providers.dart`): true once `featuresStreamProvider` holds a
     value that is **not `identical`** to `repo.seed.features` (the test `errorReportingSwitch` already uses), or the
     stream failed; always true off Firestore (seed mode). The bundled copy itself is accepted after
     `featuresSeedPatience` (30 s; Seer on PR #39): `guardSeeded` turns a failed stream or an unreachable database into
     that copy, so offline with no cache the card still returns with its defaults (the flicker had the stored doc ~12 s
     after the seed copy). `topEventProvider` returns null until it is true, so the
     card (and its programme-service step) never renders from the seed copy within that window. Cost of the trade:
     on a slow cold load the card can only appear late (at worst 30 s after the seed copy, with its defaults). The other features-driven blocks keep ADR-038's behaviour (seed
     defaults first) — they match the stored values on live today, and holding the splash longer was not wanted.
     **Latent bug found on the way:** `SeedData.settings` / `.features` were getters that parsed a new object on every
     read, so every `identical(v, seed.X)` test (`confirms` of settings/church and settings/features since PR #23,
     `errorReportingSwitch` since ADR-034) could never match the bundled copy. They are now `late final` (parsed once);
     with a stored doc on live nothing changes, and a *missing* doc is again treated as "not proven" as those ADRs meant.
  2. `web/index.html`: inline `<script id="boot-prefs">` right after `<title>` applies `LocaleNotifier.initialLocale`'s
     rule (`?lang=en|ar` → saved `church_portal_lang` → Arabic); English sets `<html lang="en">` and the English title
     at once. Flutter still owns both afterwards (`setDocumentLanguage`, `onGenerateTitle`).
  3. The same script drops every `FlutterFire-*-recaptcha*` key from `localStorage` and `sessionStorage` before
     `flutter_bootstrap.js` loads, so App Check is activated again only by the assistant (`ensureAppCheckActivated`,
     still enforced for AI Logic). Checked with headless Chrome: after visiting /ask, a reload of Home and of /contact
     loads no reCAPTCHA script and makes no `exchangeRecaptchaEnterpriseToken` call.
  4. `accent_about` = «كنيستنا» / "Our church".
  5. Public UI: `SampleBadge`, `PendingConfirmationNote`, `TitleWithBadge` and the `sampleData` / `timesPending` /
     `timesPendingHint` strings are removed; the next-service card and the top event no longer print «مواعيد تقريبية».
     **Kept:** the `sample` field in the data, rules, seed and admin («غير مؤكد» chip, filter, switch), the suppression of
     sample templates (ADR-045), the placeholder-doctor wording on /clinics and the assistant's `[UNCONFIRMED]` grounding
     (`mentionUnconfirmed`).
  6. `tool/fetch_synaxarium.js`: `copticDateOf()` ports `CopticDate.fromGregorian` (JDN, 1 Tout 1 AM = JDN 1825030);
     a null / empty `copticDate` becomes the computed `D/M/YYYY`. The script now exports it and only runs `main()`
     when executed directly.
  7. Pope-visit images: the main image and the three `copticorthodox.church` gallery images are served from Hosting as
     `web/media/milestones/pope-visit-{9712,9703,9744,9780}.webp` (1280 × 853, WebP q78, metadata stripped,
     205–230 KB each; same-origin, so no CORS). **Never Firebase Storage** (Spark plan rule). After merge + deploy, only
     `image.url` and `gallery[0..2].url` of that doc are rewritten on live (owner-authorised; before / after values in
     `work/live-fixes/status.md`). The `media.elwatannews.com` gallery image and the `st-takla.org` saint galleries are
     unchanged (no CORS error seen).
- **Review fixes (PR #39):** Seer / CodeRabbit — the seed copy is accepted after `featuresSeedPatience` (30 s) so a failed
  stream or an offline visit without cache still gets the card (declined the heavier "distinct error value in
  `_guard`" variant: the patience covers both cases without touching the generic guard); `SeedData.features` is never the
  shared `FeatureSettings.defaults` (an empty stored doc parses to it); the boot script reads the **last** `?lang=` like
  Dart's `Uri.queryParameters`.
- **Not changed:** the hero Ken Burns motion (approved standing rule; rca #5 is a tool artefact); live `sample` flags
  (owner data in /admin); the Antibiotic team name (owner data).
- **Cost:** +0 Firestore reads, +0 listeners, +0 writes per visit, no new collection or rule. Hosting: +4 static files
  (~864 KB in the repo), fetched only on the milestone card / page (cached a week). Visitors who used /ask save ~700 KiB
  of reCAPTCHA and one App Check exchange on every later page load. The one-off live fix is 1 document write.
- **Tests:** `test/live_test_findings_test.dart` (featuresLive rule, top event null on the seed copy, the boot script run
  under node for language and storage clean-up, `accent_about`, no sample marks on the liturgy / next-service cards and
  no banned widgets in `lib/ui` outside admin, Coptic date script vs Dart for 731 days incl. 2026-11-08, media files);
  `season_programme_fixes_test.dart` (a sample programme service shows no «times pending» note).

## ADR-047 (PR #40) — English text for the hero verse: bundled WEB (British Edition), optional English for the admin's fixed and season verses

- **Context:** live test of 5 Nov 2026 (`work/live-findings/rca.md` #2): on `/?lang=en` the hero verse body was always
  Arabic. There was no English verse text anywhere: `daily_verses.json` had `ref, refAr, refEn, textAr`, `Verse` had no
  `textEn`, `HeroVerse` drew `textAr` RTL in both languages (under the *English* reference — mixed), and the fixed verse
  (`DailyVerseConfig`) and season verses (`seasonVerses`) were Arabic-only.
- **Decision:**
  1. `Verse.textEn` (+ `Verse.display(english:)`): the English site shows `“textEn”` LTR (Ruqaa 18/22 px, line height
     1.5) with `refEn` (else the Arabic reference); a verse **without** English shows the Arabic text with the **Arabic**
     reference, so an English reference never sits under Arabic text. The Arabic site is unchanged. The shown English
     text starts with a capital letter (`capitalizeVerseStart`, after any leading quote): 28 bundled WEB verses start
     mid-sentence ("let's hold fast…"); the stored text (asset, admin field) is unchanged (owner request on PR #40).
  2. `tool/gen_daily_verses.py` also reads the **World English Bible British Edition** from eBible.org
     (`eng-webbe_vpl.zip`, SHA-256 `018b2ac4…3423a`, "not copyrighted … Public Domain"; the WEB with "the LORD"
     instead of "Yahweh", chosen for a Coptic Orthodox readership — the owner asked for "WEB, else KJV") and writes
     `textEn` byte-for-byte for the same 366 references. The selection is still made from the Arabic only: every
     `ref` / `refAr` / `refEn` / `textAr` and so every day's verse is identical to before (checked). Asset 116 → 160 KB
     (one bundled file, gzip on Hosting; no runtime request added).
  3. Admin, inside the existing `settings/features` doc (no new collection, no listener): `dailyVerse` gains optional
     `textEn` (≤ 500) / `refEn` (≤ 60), written only when set (`toMap`), with two optional fields in the fixed-verse
     card; `seasonVerses` rows gain an optional `␟textEn␟refEn` tail (two optional sub-fields in «آيات المواسم»).
     `FieldDef.encodedOptionalTail` (+ `encodeRowFields`) leaves an all-empty tail out, so rows without English keep
     the old 3-field shape (still valid under the old rules); other encoded lists (day events) are untouched.
  4. Rules: `validDailyVerse` allows `textEn` / `refEn` (strings, same lengths, one joined regex);
     `validSeasonVerses`' single regex gains `(\x1f[^\x1f\x1e]{0,500}\x1f[^\x1f\x1e]{0,60})?` per row (40 full rows fit
     one write — emulator test).
- **Cost:** +0 Firestore reads / listeners / writes per visit; an admin save is the same single write. +44 KB in the
  bundled verse asset (loaded once, cached).
- **Tests:** `test/verse_english_test.dart` (asset English + metadata + SHA pin, no Arabic or "Yahweh" in English, old
  lists still parse, `display` rules, fixed verse `fromMap` / `toMap` / resolve, season tail parse + encode, rules
  text, hero in EN / AR / fixed with and without English); rules group "ADR-047".

## ADR-048 — English documentation suite and comprehensive project README overhaul

- **Context:** The original human manual in `documentation/` (31 feature files, `architecture.md`, and `operations.md`) was written solely in Arabic. Concurrently, the root `README.md` was outdated and lacked coverage of critical features introduced across PR #10 through PR #40 (top utility bar, live badge, liturgical web loading screen, dynamic occasion themes, 1-click season presets, programme details, custom section/page builders, Gemini AI assistant, and Sentry error monitoring). International developers, contributors, and church staff needed complete, first-class English documentation.
- **Decision:**
  1. Establish the English documentation suite under `documentation/en/` with three core documents:
     - `documentation/en/README.md`: English documentation portal and overview.
     - `documentation/en/architecture.md`: Comprehensive technical architecture manual (Flutter layers, Riverpod 3, Firestore models, security rules, Spark plan media strategy, and PageSpeed engineering).
     - `documentation/en/operations.md`: Operational and deployment runbook (GitHub Actions CI/CD, preview channels, secrets, admin provisioning, safe seeding rules, Sentry telemetry, and troubleshooting).
     - `documentation/en/features.md`: Unified master reference for all 31 features, specifying visitor experiences, exact `/admin` labels and switches, and technical limits.
  2. Overhaul the root `README.md` into an authoritative, professional English entry point featuring technology stack badges/icons (Flutter, Dart, Firebase, Cloud Firestore, Gemini API, Sentry, GitHub Actions), mermaid architecture diagrams, feature matrix, admin guide, and resilience workflows.
  3. Update `documentation/README.md`, `docs/memory-bank/00-README.md`, and `AGENTS.md` to maintain bilingual cross-references.
- **Consequences:** English-speaking developers and church stakeholders have full parity with the Arabic documentation. Zero changes to runtime Dart code, rules, or database schemas.

## ADR-049 (PR #42) — Season card timing: parallel services in «يُقام الآن», overnight services, readable seasonal switch, day-to-night handover, admin time / date pickers

- **Context:** Phase 1 of the seasons simulation (`work/seasons-sim/phase1/report.md`, Holy Thursday 29 Apr 2027 18:30
  on the emulator) found D1: at 18:30 the «يُقام الآن» box showed the main church's Evening Pascha only — Youth Pascha
  (lower hall) and Children's Pascha (services building), both running since 18:30, appeared nowhere on the card
  (`computeNextMass` kept the first running occurrence, `happening ??= o`; `NextMassCard` built «وفي نفس الوقت» only
  for the next service). C1: the /mass-schedule seasonal switch read as OFF on Holy Week (ash thumb on an
  ornament-at-50 % track, grey on grey). The owner also asked to audit overnight services (end ≤ start) and the
  additive day-to-night handover, minute by minute.
- **Decision:**
  1. **Parallel now.** `NextMassResult.runningNow` keeps EVERY counted service in progress (yesterday's overnight ones
     first, then today's in start order); `happeningNow` is its first, as before. `NextMassResult.alsoRunning(opts)`
     = `parallelOccurrences(happeningNow, runningNow)`: the running services in ANOTHER venue / hall (ADR-041 rule:
     same-venue ones and ones without a place are not named). The «يُقام الآن» box shows them on the same
     «وفي نفس الوقت: [القاعة] ([الفئة])» line (`ProgramDetails.parallelText`, `Icons.call_split_rounded`) as the next
     service. At 18:30: «وفي نفس الوقت: القاعة السفلية (شباب)، مبنى الخدمات (أطفال)». No layout change otherwise.
     `alsoRunning` compares places only (every `runningNow` entry is running; a service without an end time runs its
     default 120 minutes), not the 1-minute overlap rule (Sentry / CodeRabbit on PR #42).
  2. **Overnight.** Audit of `schedule.dart`, `computeNextMass`, `programmeServiceAt` (top event),
     `isDatedLiturgyCurrent`, `DayEvent.endedAt`, the card labels, the 18:00 liturgical-day shift and both Egypt DST
     changes: occurrences already roll an end ≤ start into the next day, so an overnight service is never finished
     before it starts and stays «يُقام الآن» after midnight as the previous day's record (`dayOffset` −1) — tests now
     pin it (Easter night 22:30–03:30, Kiahk 21:00–05:30 → 05:30–07:30 liturgy, Apocalypse night Fri 23:00 → Sat
     06:00 on the DST start day, Thursday 22:30–03:30 across DST start (4 real hours) and DST end (6 real hours)).
     Two real gaps were fixed: (a) **parallel services across midnight** were never compared (`parallelServices`
     matched the same date / weekday only; the card compared the next service with its own day only): services on
     adjacent days (dated: ±1 day; weekly: ±1 weekday, Sunday ↔ Monday wraps) now compare on one clock, and the card
     uses `occurrencesAround` (the day before, the day, the day after); one-off dates compare real Cairo instants
     (`CairoTime.at`), so a wall time skipped by the spring DST change cannot fake an overlap (CodeRabbit), and the
     lists agree with the card on the DST start day (tested); (b) **the assistant** listed
     "10:30 PM – 03:30 AM" with nothing saying it ends the next morning — the line now adds
     "(ends the next morning, after midnight)", so at 00:30 the model does not read the service as over.
  3. **Seasonal switch.** Palette roles only (ADR-043), on `OccasionColors`: ON = filled `primary` track with the
     `onPrimaryAccent` thumb (gold on the maroon posters, crimson on Holy Week's ash), OFF = `surfaceAlt` track with a
     `muted` outline and thumb. Each nudged by `ensureContrast` to ≥ 3:1 (`kNonTextContrast`, WCAG 1.4.11) on the card
     grounds and the thumb on its track, so admin palette edits cannot break it. Applied to the /mass-schedule
     «المواسم والأعياد الكنسية» switch only (the /clinics «متاح اليوم» switch keeps its success colour). Before: the
     ON track was 1.4–2.1:1 on the card in every theme.
  4. **Additive handover.** Minute-by-minute test of a summer revival (EEST, additive): mass 07:00–09:00 → at 09:00
     the revival is «الصلاة القادمة» («الليلة • ليلة الخميس», after the 18:00 shift) → 19:00 «يُقام الآن» → 21:30
     the next day's mass at once, «القداس القادم» «غدًا • الخميس»; the revival never removes the regular morning
     mass. This already worked on `main`; it is now pinned against an independent oracle (2 days × 1,440 minutes).
  5. **Admin time / date pickers** (owner, added to this PR). Every `FieldType.time`, `date` and `dateTime` field of
     the generic form (`DocEditor._textField`, top-level and inside rows: liturgy `date` / `start` / `end`, meeting and
     clinic `start` / `end`, alert and season `startsAt` / `endsAt`, «اليوم والبث المباشر» `dayStartsAt`,
     `liveEndsAt` and the church-event rows `date` / `endDate` / `start` / `end`) is read-only with a trailing clock /
     calendar icon (a tap on the field opens it too). Time: `showTimePicker` as a 12-hour AM/PM picker (owner change: easier for
     admins; Arabic shows ص/م; `MediaQuery alwaysUse24HourFormat: false`), saved strictly zero-padded 24-hour `HH:mm`
     (`formatPickedTime`: 6:05 AM → `06:05`, 12:00 AM → `00:00`, 12:00 PM → `12:00`, 11:59 PM → `23:59`). Under the
     read-only field the helper shows the friendly 12-hour reading in the app's style (`formatTimeArabic` /
     `formatTimeLatin`: «٠٦:٣٠ م» / "06:30 PM"; a date-time adds the date: "26 Apr 2027, 06:30 PM"). The chosen ص/م is filled with `primary` (the theme's
     containers match the dialog surface, so the default left both periods looking unselected). Date: `showDatePicker`, saved
     `YYYY-MM-DD` (`formatPickedDate`). Date-time: date then time, `YYYY-MM-DD HH:mm` Cairo wall time. Stored types are
     unchanged: `date` / `dateTime` still parse to the same Timestamp instant (`parseFieldValue`), row dates stay text.
     The picker opens on the current value (a legacy unpadded `9:00` or Arabic digits still load,
     `parseFieldTime` / `parseFieldDateTime`); an optional field gets a clear (×) button. No Firestore shape or rules
     change. Left as they are: `looseDate` (priests' ordination dates allow `YYYY` or `YYYY-MM`, which a date picker
     cannot express) and the occasion-theme date ranges (already on `showDatePicker` since ADR-025). No admin form
     has a time or date in a plain text field.
- **Not changed (by design, noted):** in an additive season, a seasonal `mass` on a day still supersedes that day's
  regular masses (ADR-045 feast-liturgy rule), e.g. a Kiahk Sunday 05:30 liturgy would hide a regular Sunday mass;
  the owner can ask for an overlap-only rule later. **Superseded by ADR-050** (overlap only, `replacesDay` for feasts).
- **Cost:** +0 Firestore reads, +0 listeners, +0 writes: the card already holds liturgies and seasons; the extra work
  is pure Dart on data in memory (two more days of occurrences for the next service's parallel line).
- **Tests:** `test/season_card_timing_test.dart` (24: parallel now 18:30 / 19:30 / 20:30 / 22:30, same-hall and no-place
  rules; Easter night minute by minute Sat 18:00 → Sun 08:00, 00:30 top event and one-off list, assistant line, Kiahk
  minute by minute, Apocalypse night, DST start / end, cross-midnight parallels (dated, weekly wrap, card); revival
  handover minute by minute vs an oracle and at the handover points; widgets: the now box line at 18:30 Holy Week,
  00:30 «يُقام الآن», 09:00 / 19:00 / 21:30 handover; switch contrast in every theme and the Holy Week switch roles).
  `test/admin_pickers_test.dart` (formatters: padding, 00:00, 23:59, prefill parsing; liturgy form read-only fields,
  12-hour AM/PM picker (AM/PM and ص/م present, 6:05 AM / 11:59 PM / 12:00 AM / 12:00 PM → `06:05` / `23:59` / `00:00` /
  `12:00`, the 12-hour reading), prefill, date, clear, Arabic RTL; season `startsAt` date + 6:30 PM → `2027-04-26 18:30`, same instant; «اليوم» `dayStartsAt`
  and church-event rows), `test/helpers/admin_pickers.dart`; the clinic save test in `admin_test.dart` now fills times
  through the picker. Phase 1 harness re-run on the branch: `work/seasons-sim/fixes1/status.md`.

## ADR-050 (PR #45) — Seasons v2 fixes A: additive seasons hide only overlapping masses (`replacesDay` for feasts), samples never beat real services, assistant label = schedule, now-box end time, seed placeholder text, pope-visit image on Hosting, hero season tint

- **Context:** the seasons v2 simulation, phases 1–7 on the emulator (`work/seasons-v2/ISSUES.md`, phase reports) found:
  (1) B6-1 / P3 item 1 / P7 O2 — in an additive season ONE seasonal `mass` hid EVERY regular mass that day
  (`occurrencesForDay.superseded()`, no time check): the 12:00 fasting liturgy hid the real 06:30 mass, a Kiahk
  05:30 liturgy hid the Sunday 08:00 masses, the Lent 12:00 / 13:00 liturgies hid the Tuesday 07:00 mass — while
  /mass-schedule and the prompt still listed them; (2) P2 B1 — the seed's DATED sample `pascha-day` survived beside the
  owner's real Easter programme (the overnight liturgy is dated the evening before) and, being a seasonal `mass`, hid
  the real 07:00 Sunday mass; at 03:31 the card handed over to the sample; (3) P3 B2 — a sample of ANOTHER active
  season (the seed's St Moses revival night, `order: 2`) outranked the owner's real revival at the same start (the
  real one was reduced to «وفي نفس الوقت: …», its speaker / topic lost); (8) the prompt said «[ADDITIVE — regular
  morning masses continue]» on days the card hid them; (15) the now box showed no end time; (16) seed text
  «— في انتظار تأكيد الكنيسة.» on public pages and in the prompt; (17) unmarked seed samples; (18) the pope-visit
  gallery[3] image on `media.elwatannews.com` fails CORS in CanvasKit; (19) the hero stayed golden in the Marian
  theme; (20) the parallel line uses «، » not «•».
- **Decision:**
  1. **Overlap-only in additive seasons** (`schedule.dart` `occurrencesForDay`): a regular `mass` is superseded only
     by a seasonal `mass` that overlaps it in time (the rule vespers / praise already had), or by a seasonal service
     marked **`replacesDay`** on that day. `replacesDay` is a new optional bool on the liturgy doc (default false;
     admin checkbox «يحل محل قداسات اليوم المعتادة (قداس العيد)» in the liturgy form, with a hint) for a feast liturgy
     that cancels every regular mass of its day; regular vespers / praise still follow the overlap rule. A season with
     `replacesRegular: true` is unchanged (owner's choice; replaces whatever the `sample` flags).
  2. **Samples never take a real service's place:** (a) `undatedSuppressedOn` / `liturgyInSeason`: once a season has
     any real service (`seasonHasRealServices`), ALL its `sample: true` services give way, dated ones too (was undated
     only); (b) a seasonal sample supersedes a regular service only if that one is a sample too (`mayReplace`);
     (c) a seasonal sample gives way to a real seasonal service of ANY active season that overlaps it; (d) sort =
     start, then real before sample, then `order` (`compareOccurrences`). Seasons made only of samples (the bundled
     seed) are unchanged.
  3. **One function everywhere:** `regularSupersededOn(liturgies, seasons, day)` = the regular services
     `occurrencesForDay` leaves out that day. /mass-schedule's weekly tab marks them «لا يُقام اليوم» (pill, `muted`
     role) on today's weekday; the assistant prompt gains "## Services today and tomorrow (exactly as the website shows
     them)" from `occurrencesForDay` plus a "NOT held (the season replaces them)" line, and each additive season's label
     is computed: «[ADDITIVE — regular services continue]» or «[ADDITIVE — some regular services are NOT held today, see
     …]»; a `replacesDay` service is tagged «[REPLACES the day's regular masses]»; the general rule text describes the
     overlap rule.
  4. **Now box end time:** «حتى ٠٣:٣٠ ص» / "Until 03:30 AM" under the «يُقام الآن» line, from the occurrence end
     (overnight = next morning; no end = the 120-minute default the card counts), 12-hour ص/م like the rest of the app
     (`formatTimeArabic` / `formatTimeLatin`), `goldText` role.
  5. **Seed placeholder text (16):** `lib/domain/pending_text.dart` `stripPendingPlaceholders` drops a bracketed aside or
     a sentence holding «في انتظار تأكيد» / «لم يُؤكَّد» / «غير مؤكد» / "pending (church) confirmation" / "not confirmed"
     (matched without tashkeel; a link inside the sentence goes with it), but never an affiliation caveat («لم يُؤكَّد
     أنه تابع للكنيسة», "not confirmed as a church ministry": a fact visitors need, kept; the seed's two activities
     no longer say "partner", only that the church's page follows them — CodeRabbit on PR #45);
     applied on read to `descAr/En` (activities, facilities, milestones) and `bioAr/En` (priests, saints) in
     `models.dart`, so public pages and the prompt treat it as empty; the admin still edits the stored text (raw maps).
     `tool/gen_seed.py` / `seed.json` no longer carry the phrases (`sample: true` stays). Live documents were NOT
     written (owner list below).
  6. **Samples (17):** covered by 2; the Holy Week / Pascha dated samples stay in the seed for seed-only installs.
  7. **Pope-visit image (18):** `web/media/milestones/pope-visit-gallery5.webp` (the elwatannews picture fetched
     server-side, 779×439, WebP q82, 57 KB). The live field change is prepared, NOT applied:
     `work/fixall/live-gallery3.json` (`milestones/pope-visit.gallery[3].url` → the Hosting URL; 1 write).
  8. **Hero season tint (19):** `OccasionColors.heroTint` — a top-down gradient from the theme's `primary` (22 %) to its
     `background` (14 %) to transparent (stops 0 / 0.5 / 0.92; a gentle wash: the painting stays clearly visible, text contrast unchanged), on the occasion themes only (none on Golden hour, its
     accent presets, or dark themes, whose art is already dimmed). `HeroStage(tint:)` paints it as ONE extra still
     layer above the others (feathered at the bottom); Ken Burns, the haze and the rays (Flutter and the CSS
     `HeroAmbientLayer`) are untouched. Admin switch `settings/features.heroSeasonTint` (default on) «لون الموسم على
     صورة الواجهة» in the theme card.
  9. **Separator (20):** «، » kept — the correct Arabic list comma («•» already separates day and time in the pills);
     documented in `parallelSummary`.
- **Cost (Firebase):** +0 reads, +0 listeners, +0 polling, no new collection. `replacesDay` lives in the liturgy docs
  and `heroSeasonTint` in `settings/features`, both already streamed; everything else is pure Dart on data in memory
  (two days of `occurrencesForDay` for the prompt). Writes: only the owner's own edits (1 write per liturgy tick or
  switch). Rules: `validLiturgy` + `replacesDay` in the key list and `optBool` (≈3 expressions); `validFeatures`
  + `heroSeasonTint` (only evaluated when changed); the worst-case write tests still pass (< 1,000 expressions).
- **Live data for the owner (read-only list, from the seed / known data — nothing was written):**
  (a) placeholder text, now hidden on display but still stored if live kept the seed text: `facilities/nursery`,
  `facilities/employment`, `facilities/library` (`descAr`, `descEn`); `priests/bigol`, `priests/saleeb`,
  `priests/barnaba` (`bioAr`, `bioEn`; ADR-046 notes live has its own priests, these may not exist);
  `activities/davids-tones`, `activities/hymns-school` (`descAr`, `descEn`): drop «شريك/شريكة» / "partner" if live
  still says it (the affiliation caveat stays and is shown);
  (b) seed samples: `liturgies/hw-palm`, `hw-thursday`, `hw-friday`, `hw-saturday`, `pascha-eve`, `pascha-day` (dated),
  and the undated templates `hw-day-*`, `hw-eve-*`, `rev-max-*`, `rev-moses-*`: they now give way automatically once
  their season has a real service and beside a real service of any season, but still show in a season with none —
  enter the real programme or hide them; (c) `milestones/pope-visit.gallery[3].url` (`work/fixall/live-gallery3.json`).
- **Tests:** `test/season_schedule_overlap_test.dart` (phase repros: P2 03:31 → real 07:00, sample gone from lists and
  prompt, seed-only unchanged; P3 15:01 / 18:45 real revival with speaker beats the St Moses sample, real-before-sample
  sort; P3 06:30 mass stays with a 12:00 seasonal mass; P6 07:31 → Sunday 08:00; P7 Tue 07:00 stays with Lent 12:00 /
  13:00; `replacesDay` hides the day's masses but not vespers, not when sample, read from Firestore, admin field;
  prompt labels and "Services today and tomorrow"; now box «حتى ٠٣:٣٠ ص», "Until 03:00 PM", no-end default; /mass-schedule
  «لا يُقام اليوم»; placeholder stripping, models, seed and prompt clean; WebP ≤ 200 KB; hero tint per theme, layer
  and switch); `test/domain_test.dart` label updated; rules: `replacesDay` and `heroSeasonTint` bool-only, visitors
  denied. Screenshots: `work/fixall/A/png/`.
- **CodeRabbit on PR #45 (fixed):** a full-override season still replaces the regulars when its only service that day
  is a sample hidden by another season's real one; `seasonHasRealServices` counts only a real service that can take
  place (a start time; dated: starting inside the window); the prompt's season label is read against the combined
  schedule, and "Services today and tomorrow" lists a service of the evening before still running past midnight as
  «[ONGOING …, until …]» while it is still on (tomorrow: «[CONTINUES …]»; Sentry on PR #45); /mass-schedule marks a superseded dated special service «لا يُقام اليوم» too;
  `effectiveAt` keeps `heroSeasonTint` after a preset expires; placeholder matching ignores tashkeel and keeps links
  whole; affiliation caveats kept (above). Not changed: a seasonal mass of the evening before overlapping a regular
  mass after midnight (no regular mass runs then); the features editor's stale-snapshot merge (shared by every
  default-valued switch since ADR-022); hiding unconfirmed facilities / priests (owner's ADR-046 choice).

## ADR-051 (PR #44) — Season keys of their own, admin exceptional-quota list, church calendar in the assistant, feast-night replace dates, tonight's live end, Holy Week day names, EN live label

- **Context:** the seasons v2 simulation (phases 1–7, `work/seasons-v2/ISSUES.md`) used the nearest existing key for
  the Apostles' fast, Kiahk and Great Lent (`fast`) and for Nayrouz / the Cross (`pascha`), and found: no Coptic date
  or feast in the assistant prompt (4); the 6-a-day quota missing Great Lent, Kiahk and the Marian seasons (5); a Latin
  «(6)» in the Arabic limit message (6); the /ask greeting offering hidden clinics / meetings (7); the preset's live
  banner lasting until the season end (10); no way for one additive season to replace the regular schedule on the feast
  night only (11); fast presets keeping weddings (12); no Holy Week day names (13); the Arabic live label on English
  pages (14). Issues 1–3, 8, 15–20 are PR-A (ADR-050).
- **Decision:**
  1. **Season keys (9).** `lib/domain/season_keys.dart` (`SeasonKeys.all`) is the one list read by the season / liturgy
     forms, season verses, the season → theme map, the preset and the assistant; firestore.rules has
     `seasonKeyList()` (a test compares them). New keys: `apostles` (صوم الآباء الرسل), `nayrouz` (النيروز وعيد الصليب),
     `kiahk` (شهر كيهك), `great_lent` (الصوم الكبير المقدس). **Nayrouz covers the Feast of the Cross**: the Nayrouz
     season (its festive tune) runs from 1 Tout to the Cross on 17 Tout, both festive red; one key keeps the rules'
     regexes and the admin list short — a separate `cross` key can be added later if the church keeps them apart.
     `fast` stays valid (older documents; the Nativity fast before Kiahk, Nineveh), its label now says "general".
     Themes (palette roles only, no violet): `great_lent` / `apostles` / `kiahk` → `fasting` (ash, stone, oxblood),
     `nayrouz` → `resurrection` (festive red); all remappable in «ثيم الموقع والمناسبات». Theme priority:
     holy_week, pascha, nativity, epiphany, nayrouz, marian, great_lent, apostles, kiahk, fast, revivals, summer. A
     fasting key without verses of its own uses the `fast` verse set (`SeasonVerses.versesFor`).
  2. **Exceptional quota (5).** `settings/assistant.exceptionalSeasons` (list of season keys; missing = the code
     default; empty = no season raises the limit), edited as chips («المواسم الاستثنائية») in /admin → المساعد الذكي
     (new generic `FieldType.choices`). Default: holy_week, pascha, nativity, revival_maximus, revival_moses,
     **great_lent, kiahk, marian** — the busy seasons with many visitor questions (long services, revival nights,
     Kiahk praises); the general `fast`, `apostles`, `nayrouz`, `epiphany`, `summer` stay ordinary (admin can tick them).
     `perDaySeason` (default 6) and `perDay` stay admin numbers; a season never lowers `perDay`.
  3. **Church calendar line (4).** `churchCalendarLine()` adds to the system instruction: the liturgical day exactly as
     the top bar shows it (Coptic date, the admin's day start — 18:00 by default or sunset — Holy Week names) and the
     feast of that day from the Katameros day the home page already loaded (`ref.exists(synaxariumProvider)`, no new
     read) plus the computed feast list. The instruction is built for every question, so it follows the 18:00 rollover
     with no refresh of its own.
  4. **Arabic digits (6).** The limit / too-long messages pass `localDigits` → «(٦)» on Arabic pages.
  5. **/ask greeting and chips (7).** The built-in welcome (`askIntroText`) names only switched-on sections (liturgy
     times, clinics, meetings, contacts); suggested-question chips about a hidden section are dropped with the same
     `topicSections` rule as the allowed topics. The admin's own welcome text is shown as written.
  6. **Tonight's live end (10).** The preset's live option sets `liveEndsAt` = `presetLiveEnd()`: the end of the season's
     last visible evening service (start ≥ 12:00) on its first evening (today, or the season's first day when applied
     ahead) + 30 min (overnight = next morning); a service running since last night (applied at 00:30 in an all-night
     praise) gives its own end + 30; 23:59 that day when there is none or all ended; never after the season end. An
     unedited default is worked out again at confirmation from the fresh season and clock; «تطبيق» waits for the
     services; «نقل الرجوع التلقائي» now only pulls the live end in to a shortened season end, never later (CodeRabbit
     on PR #44). The screen shows it
     («ينتهي شريط البث: …») with an edit button (date + time picker); «اليوم والبث المباشر» still edits it later. The
     preset's own auto-revert stays the season end. The screen reads `liturgies` when a season is picked (snapshots for 8 s, then closed).
  7. **Feast-night replace dates (11).** `seasons/{id}.replaceDates`: up to 10 civil Cairo dates `YYYY-MM-DD` (the rules
     and the reader refuse impossible dates such as 2027-02-31 or 29 Feb outside leap years; the picker stops at
     2099, the rules' 20xx). On those
     days an additive season replaces the regular services starting inside its window (`Season.replacesOn`, used by
     `occurrencesForDay` and `undatedSuppressedOn`); other days stay additive; ignored when `replacesRegular`. Admin:
     date chips in the season form (new `FieldType.dateList`), shown read-only on «تجهيز الموسم»; the assistant prompt
     lists them per season.
  8. **Fast presets (12).** `PresetRequest.defaultsFor`: `fast`, `great_lent`, `apostles`, `kiahk` tick «إخفاء حجز
     الأفراح» by default (the Nativity fast uses `fast` / `kiahk`). Holy Week unchanged; feasts, revivals, Marian,
     Nayrouz unchanged.
  9. **Holy Week day names (13).** `holyWeekDayName()` from `orthodoxEaster`: أحد الشعانين، اثنين / ثلاثاء / أربعاء
     البصخة، خميس العهد، الجمعة العظيمة، سبت النور (Palm Sunday, Holy Monday–Wednesday, Covenant Thursday, Good Friday,
     Joyous Saturday) replace the weekday in `LiturgicalDay.label` — top bar «ليلة الجمعة العظيمة ٢٢ برموده ١٧٤٣ ش»
     after the rollover, and the prompt's calendar line. Computed from the date (no season needed).
  10. **EN live label (14).** `liveLabelEn` already existed in `settings/features` and «اليوم والبث المباشر»; the
     banner and badge used `pick(ar, en)`, which fell back to the Arabic text. Now `TodaySettings.liveLabelFor`:
     English pages show `liveLabelEn` or the generic "Live now from the church" / "Live", never the Arabic; the admin
     field's hint says so.
- **Rules:** `seasonKeyList()` used by `validSeason`, `validLiturgy`, `validSeasonPreset`, `validSeasonThemes` (13 keys,
  values regex `{0,12}`); the season-verse regex knows the new keys; `validReplaceDates` (≤ 10, unique, one regex over
  the joined list + split count); `validAssistant.exceptionalSeasons` (list ≤ 13, `hasOnly(seasonKeyList())`).
  Expression budget: a full 13-key theme map + 12 schedule slots in one write, and a season at maximum (programme,
  image style, 10 replace dates) both pass in the emulator.
- **Firebase cost:** +0 collections, +0 public listeners, +0 visitor reads or writes. New fields live in existing docs
  (`settings/assistant`, `seasons/{id}`). The assistant uses the already-loaded Katameros day (Hosting JSON, not
  Firestore) only when present. Admin only: one read of `liturgies` (~60 docs; a cached then a server snapshot) when a season is picked on «تجهيز
  الموسم», listener closed after 8 s. Spark plan unaffected.
- **Tests:** `test/season_keys_assistant_test.dart` (key list vs rules / admin / verses / themes / labels; theme map;
  verse fallback; quota defaults and admin list; Holy Week names and labels; calendar line incl. rollover, Katameros,
  sunset; prompt line; replace-date prompt line; greeting / chips filter; fast preset defaults; `presetLiveEnd` cases;
  `planApply` live end; `replaceDates` on `occurrencesForDay`; live label per language),
  `test/season_keys_assistant_widgets_test.dart` (top bar Holy Week AR / EN; EN banner / badge label; admin quota chips
  and replace-date chips; preset screen: Great Lent weddings off, tonight's live end, replace dates, one batch),
  `test/assistant_test.dart` (Arabic «(٦)», greeting / chips with clinics + meetings off); rules tests "ADR-051".

## ADR-052 (PR #46) — Church milestones on the About page («محطات الكنيسة»)

- **Context:** The owner asked (6 Nov 2026) «ضيف محطات الكنيسه في صفحه عن الكنيسه». The milestones (`milestones`
  collection, section `milestones`) were listed only by the Home block «قصتنا» (`HomeBlocks.milestones`, private
  `_MilestoneCard` in `home_page.dart`); their detail pages already live under `/about/milestones/<id>`, but Back
  went Home.
- **Decision:**
  1. **One shared card.** `_MilestoneCard` moved to `lib/ui/widgets/milestone_card.dart` as `MilestoneCard` (same
     cover / lead image, year in local digits, title, text, «التفاصيل» link). Home and About render the same widget;
     the Home block is otherwise unchanged (cards keyed `homeMilestone-<id>`).
  2. **About section.** `/about` shows «محطات الكنيسة» / "Church milestones" (`SectionTitle`, key
     `about-milestones`, cards keyed `aboutCard-<id>`, `ResponsiveGrid`) right after the history & altars and before
     the patron saints, ordered by `order` as on Home, from the existing `milestonesProvider` (no new listener or
     collection).
  3. **Switch.** New `settings/features.aboutMilestones` (bool, default **on**; `FeatureSettings.aboutMilestones`,
     `showAboutMilestones` = section `milestones` on AND the switch). /admin → «الأقسام والصفحة الرئيسية» →
     «تشغيل وإيقاف الأقسام»: an indented switch «إظهارها أيضًا في «عن الكنيسة»» under «محطات تاريخية (قصتنا)»
     (`ValueKey('features-aboutMilestones')`, disabled while the section is off). The Home block keeps its own
     home-layout switch. Saved only once off or already stored (`featuresSaveWrites`), so saves keep working against
     rules that predate the key; rules: key allowed, and `d.get('aboutMilestones', true) is bool` checked in ONE
     gate with the other hero bools (`changed.hasAny([...])`): a separate clause pushed the worst-case page-headers
     save (all 8 pages, max lengths) over the 1,000-expression cap. After merging main (ADR-050 `heroSeasonTint`)
     the two hero gates (`heroMotion` + `heroSeasonTint`, `heroShowAddress` + `aboutMilestones`) still went over,
     so all four share one gate; the worst case passes again.
  4. **Back / breadcrumb.** `DetailKind.parentPath` became `parentPathIn(FeatureSettings)`: a milestone's parent is
     `/about` while the About page lists it (`showAboutMilestones` and `/about` enabled), else Home as before.
     `parentRouteOf(location, features)` (phone Back arrow) and the detail page's «رجوع إلى …» use it.
  5. Milestones alone do not keep `/about` alive (`routeSections['/about']` unchanged: history, saints, priests,
     departed priests); with all four off the page is unavailable and milestone Back goes Home.
- **Cost:** +0 writes; +0 new listeners. The About page watches the same app-wide `milestonesProvider` (not
  autoDispose) as Home: Home → About reuses the open listener (+0 reads). Landing directly on /about opens the one
  `milestones` listener Home would have opened (one read per milestone doc, 4 today), once per session.
- **Tests:** `test/about_milestones_test.dart` (shown after the altars and before the saints in Home order, AR title,
  hidden with the switch off / the section off, Home block unchanged and independent of it, model / save / rules
  text, admin switch saves and is disabled with the section off); `test/detail_pages_test.dart` (milestone Back →
  About, → Home with the switch / section / About off); rules group "ADR-052".

## ADR-053 (PR #47) — Full-override seasons replace the regular schedule on every day of their window, cross-season samples leave the season lists, a later parallel service is named with its time

- **Context:** the seasons v2 round-2 simulation (`work/seasons-v2/r2/phase1–7/report.md`, code at `d15a225`) found
  one regression and three smaller items. **N1 (P1, FAIL):** ADR-050 hides every sample of a season that has a real
  service, *before* the replacement step; on Holy Week days where the owner entered nothing (Good Friday) the season
  then had no candidate service, was never added to `replacing`, and the regular weekly masses came back — home card
  «غدًا • الجمعة — القداس الإلهي الأول (باكر)», /mass-schedule, `computeNextMass` and the prompt's "Tomorrow" list.
  Deleting the seed sample docs would cause the same. **P3 (low):** an undated sample of one season (`rev-moses-3`,
  Wed 18:30) stayed in the /mass-schedule seasonal section and the prompt's weekly "Holy seasons" list beside another
  active season's real service at that hour, while the day views hid it. **P2 O-a:** at 03:31 on Easter morning the
  card's 06:00 mass read «وفي نفس الوقت: الكنيسة الكبرى (عام)» for a mass starting at 07:00. **P7 O3:** the seasonal
  switch subtitle did not mention fasts.
- **Decision:**
  1. **Window replacement (N1, option a).** In `occurrencesForDay`, every active season with `replacesRegular` and
     both `startsAt` and `endsAt` is in `replacing` from the start: it supersedes every regular service *starting
     inside its window* (`isSeasonActiveAt(s, o.start)`), whether or not it has a service that day and whatever the
     samples. Holy Week, Pascha and Nativity windows are exact, which is the owner's meaning of «صلوات الموسم تحل محل
     الجدول الأسبوعي». Kept: morning services before an 18:00 start; an **open-ended** full-override season (no start
     or no end) still replaces only on its service days (it would otherwise erase the weekly schedule for good);
     additive seasons (overlap rule, `replacesDay`) and `replaceDates` (feast night, decided on that day's services)
     unchanged. Card, /mass-schedule («لا يُقام اليوم» via `regularSupersededOn`), `computeNextMass` and the prompt
     ("Services today and tomorrow" + "NOT held" line) read the same function; the prompt's "Holy seasons" legend now
     says a [REPLACES regular schedule] season replaces every regular service between its dates, even on a day with
     no season service listed. Consequence for the owner: a 50-day season must stay additive (it was in the sims).
  2. **Cross-season samples in the lists (P3).** `liturgyInSeason(l, s, all, [seasons])` / `seasonalSchedule(...,
     {context})`: a `sample` is left out when a real service of another active season overlaps it (same rule as the
     day views: `_sampleHiddenByOtherSeason`, the other service must really occur in its own season) — a dated sample
     on its day; an undated one when that holds on **every** day of its weekday inside its window (on a week without
     such a real service it is still held, so it stays listed). /mass-schedule's additive view passes all seasons as
     `context`. Cheap path unchanged when no other active season has a real service.
  3. **Later parallel service (P2 O-a).** `parallelOccurrencesOf` (occurrences; `parallelOccurrences` maps it). The
     next-service card keeps «وفي نفس الوقت: …» for services starting with (or before, still running) the card's
     service and adds one line per service starting later while it runs: «وبعدها ٠٧:٠٠ ص: القداس الإلهي (صباح
     الأحد) — الكنيسة الكبرى (عام)» / "Then at 07:00 AM: …" (`parallelThen` l10n, `parallelThenLine`, 12-hour ص/م as
     elsewhere). The «يُقام الآن» box (all running now) and the /mass-schedule list cards (weekly templates, ADR-041)
     keep their wording.
  4. **Switch subtitle (P7 O3).** `holySeasonsHint`: «عرض مواعيد أسبوع الآلام والأعياد والأصوام والنهضات الروحية» /
     "Show Holy Week, feast, fast and revival times".
- **Review (CodeRabbit on PR #47):** the prompt's "Holy seasons" list also names a bounded full-override season with no
  service listed («No season services are listed yet: regular services are NOT held between these dates») and labels
  an open-ended one «[REPLACES regular schedule on its service days]» (the legend explains both); the list scan counts
  a weekday only when the occurrence starts inside the season's window, and a window longer than the 400-day scan
  keeps the sample listed. Not changed: cross-season hiding for **open-ended** seasons in the lists (no finite set of
  days to check; the day views still hide such a sample).
- **Rules:** unchanged. **Data:** no field, no write; seed unchanged.
- **Firebase cost:** +0 reads, +0 writes, +0 listeners (pure client logic on the already-loaded liturgies / seasons).
- **Tests:** `test/season_replace_window_test.dart` (Good Friday with the seed sample and with the sample docs
  deleted: no regular masses, `regularSupersededOn`, next after Thu 23:00 = Sunday after the window; Holy Thursday,
  Saturday before / after 18:00; prompt "Tomorrow … no services listed" + NOT held; Nativity and Pascha-from-18:00
  windows; open-ended full override and additive seasons unchanged; card and /mass-schedule widgets; P3 list / prompt /
  dated sample / `context` / sample-only; parallel "then" line AR + EN + no same-time line; switch subtitle).
  Updated: `domain_test.dart` (a full-override day without its own service is now replaced; additive variant keeps
  it), `season_card_timing_test.dart` (the 50 Days additive in the overnight minute-by-minute test; the next-date
  parallel service now reads «وبعدها ١٢:٠٠ ص: …»). The ADR-050 P3/P6/P7 additive repros pass unchanged.

## ADR-054 (PR #48) — Season lists polish: sample exception days, past seasons hidden, Arabic day counts, long-replace warning, no repeated now-box service, balanced season pill

- **Context:** the seasons v2 round-3 simulation (`work/seasons-v2/r3/phase1–7/report.md`, code at `aa544ab`) left
  one PARTIAL and five low observations. **P3 item 9 (PARTIAL):** the undated sample `rev-moses-3` (Wed 18:30) stays
  listed in the /mass-schedule seasonal section and the prompt's weekly "Holy seasons" list beside the owner's
  revival dated only Wed 23 Jun at the same hour — correct by ADR-053 (it is really held on Wed 30 Jun) but with no
  hint that it is not held on 23 Jun. **O-1:** the card read «بعد ٢ أيام». **O-2:** /mass-schedule (and the prompt)
  listed seasons already over (Nativity and the January revival on Good Friday). **O-3 (risk):** the Pascha preset
  default ticks «صلوات الموسم تحل محل الجدول الأسبوعي»; on the 50-day window that cancels every regular mass for 50
  days (ADR-053). **P7 12:30:** with the main fasting liturgy in the «يُقام الآن» box, the next card (youth liturgy
  13:00) repeated it as «وفي نفس الوقت: الكنيسة الكبرى (عام)». **P5 O-d:** the season chip «جدول موسمي مُفعّل: عيد
  النيروز (رأس السنة القبطية ١٧٤٤ ش)» wrapped leaving «ش)» alone.
- **Decision:**
  1. **Exception days (item 9).** `seasonListExceptions(l, s, all, {seasons, from})` (`schedule.dart`) returns the
     days of the window on which an undated `sample` kept by `liturgyInSeason` is hidden behind another active
     season's real service (`_otherSeasonServiceHiding`, the same rule as `_sampleHiddenByOtherSeason` / the day
     views), with that service; days before `from` (today) are skipped. /mass-schedule (seasonal view and the
     additive "active now" section) shows a muted pill «لا يُقام ٢٣ يونيو» / "Not held 23 Jun" (`notHeldOn`, key
     `notHeldOn`, `formatDayMonth`) on that card; the prompt line gets "(not on 2027-06-23: replaced by <name>)".
     Hidden on every matching day = dropped, as in ADR-053.
  2. **Arabic day counts (O-1).** `context.inDays(n)`: 1 «غدًا», 2 «بعد يومين», 3–10 «بعد ٣ أيام», 11+ «بعد ١١ يومًا»
     (Arabic-Indic digits); English unchanged ("In n days"). `context.dayCount(n)` for counts in sentences.
  3. **Past seasons (O-2).** `seasonalSchedule(..., {now})` leaves out a season whose `endsAt` is before the start of
     the Cairo day of `now` (`seasonEndedBeforeToday`; a season ending later today stays until midnight; it still
     counts as `context`). /mass-schedule's seasonal view and the prompt's "Holy seasons" pass `now`.
  4. **Long replace warning (O-3).** `presetReplaceDays(season, options, now)`: when the preset ticks
     replaceRegular, or the season already replaces, and the window (from the later of its start and now) is longer
     than 3 days, the apply dialog shows an alert box «تنبيه: هذا الموسم سيُلغي كل القداسات المعتادة لمدة ٥١ يومًا؛
     لن يظهر أي قداس من الجدول الأسبوعي حتى نهايته. لإبقاء القداسات المعتادة أزِل علامة «صلوات الموسم تحل محل
     الجدول الأسبوعي».» / EN (key `presetReplaceLongWarn`); when the season doc itself already replaces, the text says
     to turn off «يستبدل الجدول العادي» in «المواسم» (`presetReplaceLongWarnStored`). No warning without a start or an
     end (such a season replaces only on its service days). The apply transaction re-checks the warning against the
     fresh season and refuses (`PresetConflict(replaceChanged)`, «تغيّرت تواريخ الموسم…») when it changed. Stored
     preset defaults are unchanged (the owner decides).
  5. **No repeat (P7 12:30).** `NextMassResult.shownInNowBox(o, opts)`: the next card's «وفي نفس الوقت» / «وبعدها»
     lines leave out an occurrence already named in the now box (`happeningNow` or one of `alsoRunning`); other
     parallel services stay.
  6. **Balanced season pill (P5 O-d).** `Pill(balanced: true)` → `BalancedText`: when the label wraps it takes the
     narrowest width that keeps the same number of lines, so the last line is never a lone word; one line = plain
     `Text` (no stretching). Used by the active-season chip; owner text untouched (no digit or name change).
- **Review (CodeRabbit on PR #48):** stored-replace warning variant, apply-time re-check, no warning without a start,
  full-duration compare, day-count phrases in the string catalog, exception scan from today, the «لا يُقام» pill wraps
  freely, a balanced pill never accepts a width that truncates past `maxLines`. Not changed: exception days for an
  **open-ended** season (no finite window; ADR-053 keeps open-ended seasons out of the cross-season list check) and a
  warning for open-ended replacement (it replaces only on its service days).
- **Rules:** unchanged. **Data:** no field, no write; seed unchanged.
- **Firebase cost:** +0 reads, +0 writes, +0 listeners (client logic on the already-loaded liturgies / seasons; the
  re-check reads the season doc the apply transaction already reads).
- **Tests:** `test/season_lists_polish_test.dart` (exception day + prompt + both /mass-schedule views, AR/EN; Arabic
  counts; past seasons in lists / prompt / page; `presetReplaceDays` + the dialog AR/EN, unticked = no warning; the
  12:30 repro + a third service still named; balanced pill). Screenshots `work/fixall/D/png/` (390 px AR).

## ADR-055 (PR #49) — Seasonal list empty state («لا توجد مواسم حالية» + next season)

- **Context:** the seasons v2 round-4 simulation showed an empty screen on /mass-schedule with the «المواسم والأعياد
  الكنسية» switch on while no season was in effect (all ended — hidden since ADR-054 — or none started yet): only the
  generic «لا توجد بيانات حاليًا», or nothing useful. Owner approved a friendly empty state (6 Nov 2026 16:17).
- **Decision:**
  1. When the seasonal view is on and `activeSeasonsAt(seasons, now)` is empty, the page shows `EmptyState`
     (key `noCurrentSeasons`, icon `event_available_rounded`) «لا توجد مواسم حالية» / "No current seasons".
  2. `nextUpcomingSeason(seasons, now)` (`schedule.dart`, pure): the enabled (`active`) season with the earliest
     `startsAt` after now; disabled, started, ended and undated seasons are skipped. When there is one, a second line
     (`EmptyState.detail`, key `emptyStateDetail`, palette `primary`, bold) reads «الموسم القادم: صوم الميلاد — يبدأ ٢٥
     نوفمبر» / "Next season: Nativity Fast — starts 25 Nov" (`formatDayMonth`, Arabic-Indic digits; `formatDate` with the
     year when the start is in another Cairo year). Strings `noCurrentSeasons`, `nextSeasonLine` in `l10n.dart`.
  3. An upcoming season that already has services stays listed below the notice (unchanged since ADR-054); with no
     listed season the notice replaces the generic empty state. A season in effect now: no notice. An active season
     without services keeps the generic «لا توجد بيانات حاليًا».
  4. **Not admin-configurable (choice):** a settings field would touch model + admin schema + rules + seed (golden
     rule 3) for two short sentences; fixed i18n strings (AR + EN) are enough. Can move into `settings/features`
     later if the owner wants other wording.
- **Theme:** palette roles only (`muted`, `primary`); no hard-coded colour (the `lib/ui` colour test stays green).
- **Rules:** unchanged. **Data:** no field, no write; seed unchanged.
- **Firebase cost:** +0 reads, +0 writes, +0 listeners (uses the seasons the page already watches).
- **Tests:** `test/season_empty_state_test.dart` (`nextUpcomingSeason`; AR + EN with and without an upcoming season;
  no seasons; next season in another year carries its year; upcoming season with services listed under the notice;
  a current season shows no notice). Screenshot `work/fixall/wtE-empty-state.png` (390 px AR).

## ADR-056 (docs PR) — Phase 2 architecture: notifications & mobile apps (plan only)

- **Context:** owner request 6 Nov 2026 17:29–17:47 (Arabic): notifications for what each visitor wants (verse, season
  starts, feasts, occasions / mass reminders, announcements) on web, Android and iPhone; admin web-only manages types,
  texts, times, lead times, scheduled one-offs and deep links; users opt in per type; Android = APK from the site (no
  Play Store), iPhone = installed PWA (no App Store); local notifications on the phone where possible; an install
  prompt on the web with OS detection; responsive; small size; complete UX per feature; a handoff-ready plan; feature
  PRs as a stacked chain merged only after the whole chain is approved.
- **Decision (details in [`docs/plans/phase2/`](../plans/phase2/README.md)):**
  1. **Delivery — strict channel segregation per platform** (owner, 6 Nov evening; **revised 19:31 / 19:35**): each
     (platform, type) has one owner channel. **Local on the Android APK** (`flutter_local_notifications`): `verse_daily`
     and `katameros_daily` (rolling ~9-day window, inexact, no exact-alarm permission; tap → `/readings/<date>` with
     the full verse / full Katameros readings, offline from per-day static files `/data/readings/<date>.json` built
     from the Katameros API by `synaxarium.yml`), `feasts`, and the user's **«ذكّرني» reminders** (`reminders`,
     replacing the blanket `occasions` type; exact alarms via `USE_EXACT_ALARM` / `SCHEDULE_EXACT_ALARM` ≤ 32 with an
     inexact fallback, reboot-safe, follow edits, cancelled when the event is removed); window replenished daily by
     `workmanager`; per-brand battery-saver guidance + diagnostic check. **Remote / FCM topics**: admin **event pushes**
     (`announcements`) and dynamic season alerts on both platforms (8 fixed topics), plus **web / iPhone reminders**
     as per-event topics `web_rem_<eventKey>[-<date>]_<lead>_<lang>` (no reminder data in Firestore; may arrive up to
     ~30 min late — said in the UI — with «أضف إلى التقويم» for exact time). Verse / Katameros / feasts are never
     sent by FCM; the web shows them on Home. Data-only messages carry `type` + `nid` (+ `eventKey`); clients drop
     local-owned types and repeated `nid`s; a push and a reminder for the same event share one slot. Sender =
     **GitHub Actions** `push-sender.yml` on a **cron every 15 min only** — the instant `workflow_dispatch` / token
     design was **removed** (owner 19:31: speed is not important, delivery is): per-topic claim markers (at most once),
     retries (≤ 3), catch-up of missed runs (event pushes up to 24 h, reminders until the event), sent / partial /
     failed / expired status in `/admin`; an hourly reminder planner (~65 reads) writes the next 36 h of web-reminder
     slots; `keepalive.yml` re-enables the scheduled workflows monthly via the API (no dummy commits); sender health
     = `/admin` card (red > 3 h) + a Sentry cron monitor; `topic_override` test runs need `PUSH_TEST_ENABLED` — no
     Cloud Functions (Spark). `production` environment reviewers: recommended hygiene, no longer a prerequisite.
  2. **Config:** new top-level keys of the existing `settings/features` doc (install banner fields, `push` default
     off, `pushVapidKey`, `pushTypes`, `notifyTypes`), admin-only writes, +0 visitor reads / listeners; the one-off
     schedule and sent log in a new **admin-only** doc `settings/notifications` (not public, not streamed by
     visitors; sent markers in a sender-only `status` map, never overwritten by admin saves). Device-only: quiet
     hours, inbox, and on the APK the chosen types / language / token; on the web the token + chosen topics sit in
     `push_queue` only until the sender processes them (privacy notice says so; a token-list fallback would store
     them while subscribed and change the notice).
  3. **Web push:** lazy `push_client.js` + `firebase-messaging-sw.js` at a private scope (nothing on page load;
     messaging JS ignored at boot via `flutterfire_ignore_scripts`); browsers subscribe through a create-only
     `push_queue` (full desired topic set per doc: ≤ 2 fixed web topics + ≤ 30 reminder topics as `rem` / `drop` strings; 3 s spacing + 1,000/day cap; rejected
     requests still cost rule reads — cheap checks first; sustained-abuse response: opt-in off → App Check / rules,
     pending opt-ins resend themselves) drained by the sender with the Admin SDK `subscribeToTopic` /
     `unsubscribeFromTopic` (per-token results, union of `prevToken`s; token-list fallback with storage / cost /
     privacy contracts documented); a plain SW shows every push itself (no foreground gap); iPhone only as an installed PWA on iOS
     16.4+: the install banner never asks for permission (Share → Add to Home Screen first); the permission UI exists
     only when standalone on iOS ≥ 16.4.
  4. **APK:** split-per-abi (arm64 + arm32), R8, obfuscation, admin compiled out (`kIsWeb`), assistant opens the web
     `/ask`; a visual step-by-step sideload guide on the web (browser warning, Play Protect, «install unknown
     apps»); **in-app update** (version manifest `/app/android/version.json` on our Hosting, resumable download,
     SHA-256 + signature pre-check, `REQUEST_INSTALL_PACKAGES`, FileProvider installer intent; no releases page);
     APK host **decided by the owner 6 Nov 2026 19:57** (README §8 #6): APK files on GitHub Releases of a separate
     **public** repo `Kerollosmm/church-portal-apk` (proposed name; created at PR B time by the owner or by the agent
     with approval — not yet), the ~500 B manifest (version, size, SHA-256, download URL → Release asset) on our
     Hosting; reasons: Spark's 10 GB/month Hosting transfer cap would take the whole site down, independence from the
     main repo's visibility, main repo stays light; the release workflow publishes there with a fine-grained
     `RELEASES_REPO_TOKEN` (that repo only, Contents: Read and write) and keeps the newest 5 releases; release
     signing from GitHub secrets (owner creates and backs up the keystore). Android developer verification (global
     in 2027) must be completed before it reaches Egypt.
  5. **Process:** stacked chain PR 0 (plans) → A (ADR-057) → B (ADR-058) → C (ADR-059) → D (ADR-060) → E (ADR-061);
     each draft, reviewed (@coderabbitai, @sentry, ≤ 2 rounds), CI green, not merged; after owner approval merged
     bottom-up with squash, merging `main` into the next branch (no rebase, no force-push) — `HANDOFF.md` §5.6.
  6. **Katameros text** (owner, **decided 6 Nov 2026 19:57**, README §8 #17): Arabic full text (Van Dyck, public
     domain) + English as **references only** (e.g. "Gospel: John 15:1-12", built from the API's book / chapter /
     verse numbers), **no NKJV text** (its gratis-use limits would be exceeded by a daily lectionary); daily file
     `/data/readings/<date>.json` targeted at ≤ ~20–25 KB (Arabic payload ≈ 29–31 KB raw / ≈ 8 KB gzip on sample
     days). Future option: a public-domain English translation (WEB / ASV) in the same `textEn` fields, no
     architecture change.
- **Cost:** A, B, E +0 Firestore (B: each day's readings file ≈ 8 KB gzip once per device); C ≈ 1,750 reads +
  ≤ ~60 writes/day (sender + hourly reminder planner, admin-only doc); D 2 writes per web change batch (opt-in,
  language, debounced «ذكّرني» changes) + sender read/delete, hard-capped at 1,000 queue writes/day by the rules.
- **Rules / data / seed:** unchanged in this PR (docs only).

## ADR-057 — App install banner, sideload guide, notification preferences, and reminder foundation
- **Context:** Phase 2 adds the Android app and notifications. Phone visitors need an easy, safe way to install the APK or add the site to the Home Screen, and a place to choose notification types and keep personal reminders — with no accounts and no server storage.
- **Decision:**
  1. **Install banner (`InstallBanner`):** phone browsers only; hidden on desktop, standalone / installed, the APK build, `/admin`, and while the drawer is open; shown 4 s after content arrives. Android: `installAndroidUrl` → download + 5-step sideload guide; else the captured `beforeinstallprompt`; else a ⋮-menu steps sheet. iOS: 3-step Add-to-Home-Screen sheet, never a permission call. «لاحقًا» = `installRemindDays` (default 3), ✕ = `installReshowDays` (default 30, 0 = never), device storage. `appinstalled` hides it for the browser session; where `getInstalledRelatedApps()` exists (Chrome Android, `related_applications` webapp entry in the manifest) an empty result clears that flag, elsewhere it lasts until the tab closes (known, self-healing).
  2. **`/notifications`:** explainer, permission states incl. `iosNeedsInstall`, `iosTooOld` (UA iOS < 16.4, or standalone without PushManager), `inAppBrowser`; platform-filtered type switches; unsubscribe-all. The enable button is disabled («قريبًا») until a delivery path ships (`kPushDeliveryShipped`, flipped by PR D) whatever the VAPID key — no wasted one-time permission prompt. Quiet hours are part of the stored visitor prefs model only; **no quiet-hours UI in PR A** (plan: needs delivery). The non-web build reports `unsupported` until PR B.
  3. **Reminders («ذكّرني»):** `RemindMeButton` + lead sheet + «تذكيراتي», device-only `ReminderStore` (max 30). Times shown in Cairo (`CairoTime.fromInstant`). Occurrence identity: dated items by `yyyy-MM-dd`, weekly items without one (same on every card); lookups are strict (`null` is not a wildcard) except that an `every` reminder covers all occurrences of its event. `every` reminders never expire and roll forward weekly at the same Cairo wall time (`nextStartsAt`). The default lead clamps to the longest still-valid lead; save is disabled when none is left or the lead is not offered. Storage failures surface as an error in the sheet (`ReminderPutResult.storageError`). Event sources follow `reminderSources` (README §6; `lit` liturgies + season services, `mtg` meetings, `day` today's events; admin field from PR C, default `lit,mtg,day` in PR A): with that default «ذكّرني» is **no longer shown on clinic detail pages** (clinics are none of the three sources). A cancelled dated service («لا يقام اليوم») offers no reminder; a weekly one points at the next week a season does not replace (schedule page, `regularSupersededOn`). A weekly item's one-off reminder (no occurrence id) counts as set only on its own Cairo date. An overnight day event's reminder after midnight belongs to the occurrence that started the evening before (`DayEvent.reminderDay`). Browser storage refusals propagate (`writeJson` throws) so the sheet reports them.
  4. **Admin «التطبيق والإشعارات»:** `installPrompt`, `installTitleAr/En`, `installBodyAr/En`, `installAndroidUrl`, `installAndroidUrl32`, `installApkVersion`, `installApkBuild`, `installApkSizeMb`, `installApkSize32Mb`, `installReshowDays`, `installRemindDays`, `push`, `pushVapidKey`, `pushTypes`, `reminderLeads` (default 0/15/60/1440), `reminderDefaultLead` (default 60, null allowed). No admin quiet-hours fields. `FeatureSettings.effectiveAt` carries install / push settings through season-preset expiry.
  5. **Rules economy:** the 18 keys are kept out of the legacy allow-list; `changed.hasOnly(legacyFeatureKeys())` short-circuits, and the ADR-057 validation runs only when a non-legacy key changes. `pageHeaders.notifications` is gated with `in` on the changed set. Result: every existing worst case (page headers, hero videos, 20 day events, PDF events) passes as before; known limit: one single write that changes all 18 ADR-057 keys **and** all 9 page headers at maximum length exceeds 1,000 expressions — the admin never does this (separate screens, changed-fields-only saves).
  6. **Size:** the notifications page, the reminder sheet + «تذكيراتي», and the install guides / steps sheets are deferred imports registering their own string tables (`registerStrings`), so `main.dart.js` carries only the banner and the button.
  7. **Cost & privacy:** +0 Firestore reads / writes / listeners for visitors; prefs and reminders only on the device.
- **Consequences:** Ships dark (`push` off, banner on only on phones). Rollout / rollback uses two independent switches on `settings/features`: `installPrompt` (banner, default on) and `push` (page, «ذكّرني», drawer link; default off) — turning `push` off does not hide the banner. Delivery (APK local alarms, FCM, web push SW) follows in PR B–D; `web/firebase-messaging-sw.js` and `web/push_client.js` are scaffolds the plan requires in PR A, unused until PR D.

## ADR-058 — Android APK, local notification planner, Katameros readings pipeline, OEM battery diagnostics, and in-app updates
- **Context:** Phase 2 PR B introduces the native Android application package (APK) with zero server-side push dependencies (Spark-safe), local notification scheduling, an offline Katameros daily readings reader, OEM battery optimization troubleshooting, and an in-app update mechanism.
- **Decision:**
  1. **Local notifications & rolling 9-day planner (`notify_plan.dart`, `notify_providers.dart`):**
     - Scheduled purely on the device using `flutter_local_notifications` with exact alarms (`USE_EXACT_ALARM`) and a 10-minute early inexact fallback if exact alarms are disallowed.
     - Rolling 9-day schedule window covering daily verse (07:00), Katameros readings (06:30), and major feasts (07:30 Cairo time).
     - User reminders («ذكّرني») for dated and weekly services (up to 4 occurrences, skipping weeks replaced by seasons or Holy Week).
     - Quiet hours adjust daily notifications to quiet end. User reminders ring by default unless muted.
     - Periodic replenishment triggered on app resume, preference change, and via `workmanager` background worker (`replenish_notifications`) when remaining days fall below 4. Total alarms capped at 80 with user reminders prioritized.
  2. **Katameros readings pipeline & `/readings/<date>` screen:**
     - Pure static data fetched daily at liturgical eve by `synaxarium.yml` and `deploy.yml` into `/data/readings/<date>.json` via `tool/fetch_readings.js`.
     - Decision #17: Arabic text + English biblical references only (`refs-only`), keeping file sizes <= 25 KB raw / ~8 KB gzip.
     - Stored locally via `ReadingsStore` in `shared_preferences` with offline cache fallback and automatic pruning for entries older than yesterday.
     - Today widgets expose «اقرأ القراءات» opening `/readings/<date>`.
  3. **OEM battery guidance & diagnostic health check (`oem_guide.dart`, `/notifications/battery`):**
     - Manufacturer detection for Xiaomi, Oppo/Realme, Vivo, Huawei/Honor, Samsung, and other brands.
     - Intent try-lists for auto-start, battery optimization, and notification channel settings with graceful fallback to app details.
     - Live diagnostic checklist verifying permissions, exact alarms, battery optimization exemption, and background replenishment freshness (< 48 hours).
  4. **In-app updater (`app_update.dart`, `app_updater.dart`, `UpdateBanner`):**
     - Serverless update checking via static manifest on Hosting (`/app/android/version.json`).
     - Resumable streaming HTTP download with `Range` header support and SHA-256 integrity verification.
     - `installApkInternal` triggers package installation via Android `ACTION_VIEW` intent with a `FileProvider` content URI (`${applicationId}.updates`) and `FLAG_GRANT_READ_URI_PERMISSION`.
     - Non-dismissable forced update when `currentBuild < minSupportedBuild` (`isDismissible: false`, `enableDrag: false`).
  5. **Android native shell (`app_shell.dart`, `router.dart`, `locale_storage_io.dart`):**
     - Route `/admin` is compiled out and guarded when `isWeb` is false.
     - `PopScope` handles back button navigation (`parentRouteOf` maps subpages to listing/home, double back-press on `/` within 2 seconds exits the app).
     - Persistent language store on Android via `shared_preferences` (`initLanguageStore`, `PlatformLanguageStore`).
     - Assistant page on Android renders a clean external web redirect card to `https://maximos-domadios-church.web.app/ask` due to Play Integrity requirement.
  6. **APK scroll performance & Katameros focus reader (`readings_page.dart`, `app_shell.dart`, `golden.dart`, `hero_video_io.dart`):**
     - Lazy `CustomScrollView` with `ScrollCacheExtent.pixels(500)` and flattened `SliverList.builder` using deterministic item keys (`_CommemorationItem`, `_SectionHeaderItem`, `_ReadingCardItem`, `_AttributionItem`), replacing legacy `SingleChildScrollView` + `Column`.
     - Inner controls in floating `SliverAppBar(floating: true, snap: true, pinned: false)`.
     - Day navigation bar using RTL-aware directional arrow buttons (`Icons.arrow_back_rounded`, `Icons.arrow_forward_rounded`) and centered date display (`$_currentIso • $coptic`), replacing the misplaced `< A- A+ >` buttons.
     - Dedicated Font Resize control (`0.85x` to `2.0x`, default `1.0x`, step `0.15`, with percentage badge and one-tap reset) backed by `readingTextScaleProvider` and persisted to device storage via `InstallEnv` (`church_portal_reading_prefs`).
     - Responsive `Wrap` layout for reading card headers, verified overflow-free at 320 px width with 2.0x font scaling in both Arabic and English.
     - Adaptive focus mode: damped scroll listener (>= 40 dp hysteresis) sets `readerFocusModeProvider = true` on downward scroll past 60 px offset, causing `AppShell` to collapse its `AppBar` and hide `SealTab`, `UpdateBanner`, `LiveStreamBanner`, and `InstallBanner` for distraction-free reading; restores chrome on upward scroll or route exit.
     - Background repaint isolation: `WarmBackdrop` (`lib/ui/widgets/golden.dart`) and `HeroVideo` (`lib/ui/widgets/hero_video_io.dart`) wrapped in `RepaintBoundary` to isolate 60 fps rendering and texture caching from ancestor repaints.
- **Consequences:**
  - Android users receive reliable reminders, daily verse, Katameros notifications, and offline readings with zero battery/data bloat and +0 Firestore reads/writes.
  - Sideloaded APKs self-update seamlessly from GitHub Releases or Firebase Hosting.
- **Fix round (8 Nov 2026):** the `apk` job never produced an APK before this. Build: `flutter_local_notifications`
  pinned to `^22.3.3` (23.0.0 requires compileSdk 37 + AGP 9.1.1; same Dart API, has the DST wall-clock fix for
  repeating notifications), `minSdk 26` (required by `sentry_flutter` 10 → Android 8.0+), native libraries
  compressed (`useLegacyPackaging`, APK arm64 ≈ 15.0 MB / arm32 ≈ 14.6 MB instead of ≈ 29.6 / 27.3 MB). Behaviour:
  Android `InstallEnv` now persists prefs and reminders (`install_env_io.dart`, SharedPreferences preloaded before
  `runApp`); the worker snapshot keeps the push keys, `dayEvents` and `seasonVerses`; an expired or already-rung
  reminder is never re-scheduled; daily types use `inexactAllowWhileIdle`; the signature pre-check fails closed and
  requires this package name; the update file lives under `cacheDir/updates` (FileProvider path); the manifest build
  comes from `pubspec.yaml` (not the cwd) and `deploy.yml` carries `/app/android/version.json` over each deploy;
  `fetch_readings.js` keeps the live file for a date it cannot fetch. Verse notification / reader use the same
  seasonal choice as Home.

## ADR-059 — Admin notification manager, Cloudflare Worker FCM sender & deep links

- **Context (Phase 2 PR C, 8 Nov 2026):**
  - Admins need full control over notification types, timing, templates, and scheduled event pushes.
  - Public visitors need weekly reminders («ذكّرني») for liturgies, meetings, and special day events, respecting admin preferences and source filters (`reminderSources`).
  - Scheduled remote pushes must be sent reliably to FCM topics (`all`, `web`, `app`) without expensive server infrastructure, respecting the Spark quota (max ~197 Firestore reads/day; cron-only trigger `*/15 * * * *`; max 16 FCM topic sends / ≤ 25 subrequests per run).
  - Android client requires background FCM handling (`@pragma('vm:entry-point')`), 100-item persistent deduplication ring buffer, `event:X` slot sharing within ±60 minutes, and safe internal deep link navigation.
- **Decision:**
  - **Domain & State (`lib/domain/push.dart`, `lib/domain/features.dart`, `lib/domain/today.dart`):**
    - 6 notification types (`announcements`, `verse_daily`, `katameros_daily`, `seasons`, `feasts`, `reminders`) with built-in templates, default times, `daysBefore`, and link fallbacks.
    - `notifyTypes` (List<String>) in `FeatureSettings` configured via 7-field `\u001f`-delimited strings (`id␟time␟daysBefore␟titleAr␟titleEn␟bodyAr␟bodyEn`).
    - `reminderSources` string (comma-separated subset of `'lit,mtg,day'`) gating «ذكّرني» buttons via `pushSettings.remindsFor(eventKey)`.
    - Persistent 8-character `DayEvent.id` (17th field in `DayEvent.storedKeys`) with NFC-normalized 10-character SHA-1 prefix fallback for legacy rows (`DayEvent.computeHashId`), ensuring identical IDs across Dart and JS runtimes without positional fallbacks.
    - `ScheduledNotification` (9-field `\u001f` string) supporting admin CRUD, expiry (> 24h past schedule), claim/lease status (`status[id].state`), retry cloning with narrowed targets, and non-sending deletion.
  - **Firestore Rules (`firestore.rules`):**
    - `settings/notifications`: read restricted to `isAdmin()`, create/update restricted to valid admin writes on `schedule` (max 20 rows matching `validNotifyRow`). Server-only fields (`status`, `reminderPlan`, `remindersSent`, `health`) forbidden to clients. `sentLog` clearable by owner only.
    - `settings/features`: gated evaluation of `validInstallSettings` and `validPushSettings` behind `changed.hasAny` to strictly stay within the 1,000-expression budget on whole-document saves.
    - `validDayEvent`: updated regex to accept the optional 17th `id` field (`[a-z0-9]{8,10}`).
  - **Admin UI (`lib/ui/admin/notifications_admin.dart`):**
    - Replaced placeholder App & Notifications tab with `AppAndNotificationsScreen`.
    - Live template editor with placeholders (`{verse}`, `{reading}`, `{season}`, `{days}`, `{feast}`, `{event}`, `{time}`, `{place}`, `{lead}`, `{date}`), live preview, character counter, error flagging, and reset defaults.
    - Scheduled pushes manager: new push draft form, target selector (`all`, `web`, `app`), service linker for liturgical and day events, Cairo time picker, relative lead calculator, retry action for failed rows, and deletion of non-sending rows.
    - Sender health status card and recent sent log viewer.
  - **PR #55 UX review (9 Nov 2026, owner: "not user friendly; choices not clear; not sure it works"):**
    - Bugs fixed: schedule rows were written with millisecond timestamps (`toIso8601String()` → `.000Z`) that
      `validNotifyRow` rejects — every save failed; now `scheduleIso()` writes `YYYY-MM-DDTHH:mm:ssZ`. Arabic body
      was optional in the UI but required by the rules and the sender. Loading custom `notifyTypes` called
      `setState` during build and marked the form dirty. Raw l10n keys were shown (`appSettingsTitle`,
      `offeredTypes`, `enablePush`, `confirm`, `cleared`). Times used the device zone instead of Cairo, and the date
      picker shifted the time by the UTC offset. Scheduled-row meta overflowed at 390 px. Selected chips had dark
      text on the dark band. Season defaults differed between the admin (20:00, other texts) and the sender
      (09:00) — aligned to the sender; both pointed at `/seasons`, which is not a route — now `/mass-schedule`.
      No edit for unsent rows; delete had no confirmation; status/targets/log showed codes (`ALL`, `W:ok`).
    - UX: card layout described in `07-admin-dashboard.md`; event/page picker instead of typing `eventKey`/paths;
      `saveDocsFresh` for schedule writes. Data formats and rules unchanged (backward compatible).
  - **Remote FCM Sender (`tool/cf_push_worker.js`, `tool/push_sender.js`, `tool/firestore_rest.js`):**
    - Pure Web-API Cloudflare Worker cron trigger (`*/15 * * * *`, no `POST /trigger`) + Node 22 CLI fallback.
    - Token minting via Google OAuth2 service account JWT (RS256 with Web Crypto `crypto.subtle`), Firestore REST `:batchGet` (2 reads/run) + seasons query once per day = ~197 reads/day.
    - Claim lease with 120s timeout, exponential backoff with jitter on 429/5xx, delivery confirmation via REST write, and health updates.
  - **Android FCM Client & Deep Links (`lib/data/push_messaging*.dart`, `lib/router.dart`):**
    - Background message handler dropping local types (`verse_daily`, `katameros_daily`, `feasts`, `reminders`) to prevent duplicate native alarms.
    - 100-item persistent `seen_nids` ring buffer in SharedPreferences.
    - Notification display with `event:X` slot sharing within ±60 minutes.
    - Deep linking: notification tap opens validated in-app routes via `safeNotificationLink` and `navigateToNotification(link)` on `rootNavigatorKey`.

## ADR-060 — Web push, installed iPhone PWA & web reminder planner

- **Context (Phase 2 PR D, 9 Nov 2026):**
  - Visitors on web and iOS (installed PWA) need push delivery for announcements, seasons, and scheduled liturgy/meeting reminders.
  - Safari on iOS 16.4+ requires PWA installation (`manifest.json` with `id: "/"` and `scope: "/"`, monochrome badge, `standalone` mode) before Web Push can be granted; iOS WebKit terminates workers that fail to display user-visible notifications or send silent updates.
  - Casual visitor overhead must remain zero: 0 bytes Firebase Messaging JS, no push SW on normal visits, deferred Flutter bundle, `main.dart.js` gzip growth strictly within the +20 KB budget.
  - Spark plan safety: no Cloud Functions, no new listeners, no polling, no Cloud Storage, max 197 Firestore reads/day across all Cloudflare Worker crons.
- **Decision:**
  - **Domain Logic & RFC 5545 Calendar Generator (`lib/domain/push.dart`, `lib/domain/calendar_ics.dart`):**
    - `kPushDeliveryShipped = true`.
    - Canonical `topicKey(rawEventKey)`: lowercase, replace non-`[a-z0-9-]` with `-`, validate `(lit|meeting|day|season)-`, cap ID part at 40 chars (`{1,40}`).
    - `isValidWebReminderTopic`: regex `^web_rem_(lit|meeting|day|season)-[a-z0-9-]{1,40}(_[0-9]{8})?_(0|5|10|15|30|60|120|180|1440)_(ar|en)$`.
    - `kWebReminderMinWindow = Duration(minutes: 40);`, `isWebLeadTooSoon(...)` for honest delay copy.
    - `WebTopicPlan` and `computeWebTopicSync(...)`: want <= 2, rem <= 30 with effective occurrence calculation (`r.every ? null : (r.occurrence ?? isoDate(CairoTime.fromInstant(r.startsAt)))`), client pre-filter through `isValidWebReminderTopic`, drop capped at 30, prevToken.
    - `WebInboxItem` with `safeNotificationLink`.
    - `buildReminderIcs(...)` RFC 5545 generator with `VCALENDAR`, `VEVENT`, `VALARM`, Cairo TZID for weekly recurring events, line folding <= 75 octets. `singleCalendarUrl(...)` for Google Calendar one-offs.
  - **Additive Firestore Rules & Emulator Tests (`firestore.rules`, `tool/rules_test/rules.test.mjs`):**
    - Preserves `settings/features` <1,000 expression budget (zero edits to legacy docs).
    - `meta/push_topics` and `meta/push_plan`: admin read-only, write denied to all clients.
    - `meta/push_rate`: rate throttle (3s spacing, UTC integer day, count 1..1000, read/delete denied).
    - `push_queue/{id}`: create-only with batch validation against `meta/push_rate`, size limits (`rem.size() <= 2600`, `drop.size() <= 2600`), read/update/delete denied.
    - Emulator test suite verifies all allow and deny branches, UTC day rollover, and denied visitor/admin reads on rate docs.
  - **Cloudflare Worker 3-Cron Pipeline (`wrangler.toml`, `tool/`):**
    - Cron 1 (`*/15 * * * *`): sender & daily season alerts with condition reminders, per-type TTLs, and `remindersSent` stamping.
    - Cron 2 (`7,22,37,52 * * * *`): queue drain via Google IID REST `batchAdd`/`batchRemove`, single writer of `meta/push_topics`.
    - Cron 3 (`3 2,8,14,20 * * *`): planner reading active liturgies, meetings, and `settings/today` with `cairoToUtc` and `computeDayEventHashId`, single writer of `meta/push_plan`.
    - L1 module cache + L2 `PUSH_KV` for Google OAuth2 access token (~1 token mint per hour).
  - **Service Worker, Client & Hosting Config (`web/`):**
    - `web/manifest.json`: `"id": "/"`, `"scope": "/"`, monochrome `web/icons/badge-72.png`.
    - `firebase.json`: `no-cache` headers for `firebase-messaging-sw.js` and `push_client.js`.
    - Plain vanilla SW (`web/firebase-messaging-sw.js`): no FCM SDK, handles raw Web Push, always shows visible notification (`silent: true` during quiet hours, never drops notifications), 30-item IndexedDB inbox, window focus/open on click.
    - Plain client library (`web/push_client.js`): `window.churchPush` API with lazy SW registration, token management, inbox methods, quiet hours.
  - **Dart Interop & Deferred Web Push Repository (`lib/core/`, `lib/data/`):**
    - `PushEnv` interface with web push methods, deep links stream, inbox stream.
    - `PushEnvWeb` implementing `PushEnv` using `dart:js_interop` / `package:web`.
    - `WebPushRepository` with `push_queue` batch writing, 4-step deterministic retry with HTTP `Date` sync on `/data/today.json`, 10s debounce, 7-day token refresh check, and `unsubscribeAll`.
  - **Web UI & Admin Health (`lib/ui/`):**
    - Clamped leads in `ReminderSheet` with 40-minute minimum window, honest delay copy, zero-lead warning, Google Calendar link & `.ics` download buttons.
    - `NotificationsPage` on web: in-app browser copy link button, Safari tab install-first card, Focus mode note, test notification button, `_WebPushInboxSection` with clear history.
    - `AppShell`: `pushEnv.deepLinks` listener, deferred loading of `WebPushRepository` (`deferred as web_push`), `from_push=1` refresh.
    - Admin dashboard (`notifications_admin.dart`): web push health cards (`meta/push_topics`, `meta/push_plan`), daily cap warning banner, planner delay notice.
## ADR-061 — Phase 2 responsive layout polish, OpenType font retention & deferred bundle guard

- **Context (Phase 2 PR E, 9 Nov 2026):**
  - Following Phase 2 PRs A–D and ADR-062, an end-to-end audit of responsive layout, extreme font scaling (up to 200%), soft-keyboard interactions, font subsetting vs OpenType preservation, and web bundle isolation was executed.
  - A real-phone report noted horizontal overflow on narrow viewports (< 360 px / 320 px) in `AppShell` header chrome and modal bottom sheets with the soft keyboard open.
  - Subsetting fonts via `pyftsubset` was explored but posed severe risks of breaking Arabic `GSUB`/`GPOS` OpenType typographic features, cursive shaping, and tashkeel diacritics in liturgical Katameros readings (`/readings/:date`) and free-form admin notifications, whereas mobile APK sizes (arm64 15.0 MB, arm32 14.6 MB) already sit comfortably below the 20 MB / 18 MB budget limits.
  - Secondary web modules must be strictly deferred with zero leaks into the entry bundle, guarded by CI.
- **Decision:**
  1. **OpenType Font Retention (Drop `pyftsubset`):** Keep full OpenType Arabic fonts (`IBMPlexSansArabic`, `Lalezar`, `ArefRuqaa`) unsubsetted in `assets/fonts/` (and verified in `build/web/assets/assets/fonts/` with sizes 120–135 KB > 20 KB threshold) to preserve all Arabic ligatures, cursive joins, and diacritics. Split APK sizes (~15.0 MB arm64, ~14.6 MB arm32) already meet the release budget.
  2. **`AppShell` < 360 px Space Recovery:**
     - Clamped `SealTab` width to 54 dp (height 70 dp) on viewports < 360 px, while retaining 64×80 dp on wider screens.
     - Title typography uses `appShort` (15 pt, 2-line `height: 1.15`), and when `showBack && width < 360`, the language toggle (`EN / ع`) is moved from the `AppBar` actions into `_AppDrawer` as `drawerLanguageToggle`, guaranteeing at least 130 dp title width and >= 6 dp clearance between title and seal.
  3. **Landscape < 420 px Restraint:** Both `InstallBanner` and `TopUtilityBar` are hidden when viewport height < 420 px in landscape orientation, reserving precious vertical screen space for page content.
  4. **Dynamic Intrinsic `ReadingsPage` Header & Text Clamping:**
     - Replace rigid fixed-height headers in `ReadingsPage` with dynamic intrinsic `SliverToBoxAdapter` headers, wrapping controls on narrow screens and clamping UI control scale <= 1.5x.
     - Body reading text scale is clamped to `(osScale * readerScale).clamp(0.85, 2.5)`, eliminating catastrophic 4.0x double multiplication.
  5. **Modal Bottom Sheets Hardening:**
     - Hardened `ApkInstallGuide`, `UpdateSheet`, and `ReminderSheet` with `isScrollControlled: true`, `MediaQuery.viewInsetsOf(context).bottom` soft-keyboard padding, vertical height clamping, and narrow button stacking (`Wrap` / `Column`).
  6. **Deferred Loading Telemetry & Sibling Routing:**
     - In `AppShell` and `DeferredLoader`, sibling route transitions on deferred routes use `ValueKey(state.uri.path)` and `didUpdateWidget` reloading.
     - All deferred `loadLibrary()` failures are captured via `ErrorReporting.capture(..., section: 'deferred_chunk')`.
  7. **Web Bundle CI Guard & Lighthouse Audit:**
     - Added `tool/check_web_bundle.mjs` (tested via `tool/check_web_bundle.test.mjs`) to `.github/workflows/ci.yml`.
     - Empirically measured release bundle: `main.dart.js` raw `5,048,032 B` (~4.81 MB), `gzip -9` `1,374,520 B` (~1.31 MB), with `+21,511 B` headroom against the `1,396,031 B` ceiling.
     - Verified 22 deferred `.part.js` chunks (min 6 required) and 100% isolation of all 8 deferred modules (`ui/admin/admin_page.dart`, `ui/pages/assistant_page.dart`, `ui/pages/notifications_page.dart`, `ui/pages/readings_page.dart`, `ui/pages/notification_health_page.dart`, `ui/widgets/apk_install_guide.dart`, `data/web_push_repository.dart`, `ui/widgets/reminder_sheet.dart`) with 0 appearances in `main.dart.js.map`.
     - Added non-blocking informational `lighthouse` job to `.github/workflows/deploy.yml` auditing PR preview URLs without creating extra preview channels.
- **Cost:**
  - `+0` Firestore reads, writes, listeners, or rules expressions. Seed JSON and admin schema unchanged.

## ADR-062 — Mobile APK scroll performance, cream launch screen, single back arrow per screen
- **Context:** Mobile Android APK users faced three quality and performance defects:
  1. `HeroStage` ran an unconstrained 60 s continuous ticker (`_clock.repeat()`). While the Web animates haze and ray shimmer in CSS DOM layers (`HeroAmbientLayer`, ADR-037), on Android Flutter repainted 14 blurred rays with `MaskFilter.blur` every frame, dropping frames on Home screen scrolling and opening.
  2. The Android native launch screen hardcoded `@android:color/white` and `?android:colorBackground`, flashing a jarring white screen for 1–2 s before Flutter painted `#FBF3E4` cream. Furthermore, Android 12+ (API 31+) ignored legacy drawables and lacked `windowSplashScreenBackground`.
  3. Redundant navigation chrome: `ItemDetailPage` unconditionally rendered an in-body `_BackLink` on phones directly beneath `AppShell`'s `AppBar` leading back arrow, showing two stacked back arrows. `NotificationHealthPage` (`/notifications/battery`) introduced a nested `Scaffold` with a custom top bar and duplicate back button, while `parentRouteOf('/notifications/battery')` returned `'/'` instead of `/notifications`.
- **Decision:**
  1. **`INV-PERF-01` (Hero ambient loop gate):** Add pure testable gate `heroAmbientLoopAllowed({bool isWeb, TargetPlatform? platform}) => isWeb || (platform ?? defaultTargetPlatform) != TargetPlatform.android;`. Gate `_ambient` in `_HeroStageState.didChangeDependencies()`. On the Android APK, `_ambient` is false, stopping the clock ticker, Ken Burns zoom, and haze repaints, painting rays once at `stillShimmer = 0.25` (identical to the existing reduced-motion path). The hardware-decoded hero video remains active on Android (`heroVideoAllowed` unchanged).
  2. **`INV-SPLASH-01` (Cream launch screen across all Android versions):**
     - Define `<color name="splash_cream">#FBF3E4</color>` in `values/colors.xml`.
     - Update `drawable/launch_background.xml` and `drawable-v21/launch_background.xml` first item to `@color/splash_cream`.
     - In `values/styles.xml` and `values-night/styles.xml`, set `NormalTheme` `windowBackground` to `@color/splash_cream`; switch night theme parent to `Theme.Light.NoTitleBar` to eliminate black cold-start flashes.
     - Add `values-v31/styles.xml` and `values-night-v31/styles.xml` setting `android:windowSplashScreenBackground` to `@color/splash_cream` for Android 12+ Splash API.
  3. **`INV-NAV-01` & `INV-NAV-02` (Unified shell chrome & single back arrow):**
     - Extract `shellIsWide(BuildContext context)` helper (`width / textScale.clamp(1.0, 3.0) >= 1024`) from `AppShell`.
     - In `ItemDetailPage`, render `_BackLink` only when `shellIsWide(context)` (desktop); on phones, `AppShell.leading` provides the single back arrow.
     - In `NotificationHealthPage`, remove nested `Scaffold`, `SafeArea`, and custom top bar; adopt `PageBody` with `PageHeader`, wrap flex rows in `Expanded` to prevent mobile layout overflows down to 320 px, and register dedicated deferred strings `notificationHealthStrings` (`notifHealthTitle`, `notifHealthSubtitle`) in `initState`.
     - Update `parentRouteOf(location)`: route normalized `/notifications/battery` to `/notifications`, with tooltip `notifications` («العودة إلى الإشعارات» / "Back to Notifications").
- **Consequences:**
  - Smooth 60–120 FPS Home screen scroll and opening on mobile APK with zero continuous ambient tickers.
  - Consistent branded cream `#FBF3E4` launch experience across all Android versions (API 21 through 34+).
  - Clean, unstacked navigation chrome adhering to single-back-arrow invariant across all viewports (320 px to 1400 px).
  - +0 Firestore reads, writes, rules expressions, or admin schema changes.

## ADR-064 — Mobile performance optimization, AppBar header cleanup & notification stream
- **Context:**
  1. **AppBar Header Crowding on Mobile Viewports (< 600 px):** On narrow screens (320–390 px), displaying `appBarLanguageToggle` in `AppBar.actions` alongside the navigation drawer toggle (`_DrawerButton`) and the church seal tab (`SealTab`) compressed the church title (`appShort`), risking visual collisions or unwanted truncation. The drawer already provides a natural home for the language toggle on mobile devices (`drawerLanguageToggle`).
  2. **Continuous Animation Tickers & Compositing Overhead on Mobile:** Several continuous animation tickers and compositing layers degraded scroll and battery performance on mobile devices (Android APK and mobile web browsers):
     - Continuous 60s background tickers (`_clock.repeat()`), Ken Burns scaling transforms, and haze drifts in `HeroStage`, along with DOM-embedded CSS animation views (`HeroAmbientLayer`) on mobile web.
     - Continuous 1100 ms repeating ticker in `_PulseDot` (`lib/ui/widgets/today_widgets.dart`).
     - Continuous 900 ms shimmer ticker in `SkeletonBox` (`lib/ui/widgets/common.dart`).
     - Per-scroll `Opacity` animation layers in `Reveal` (`lib/ui/widgets/golden.dart`) triggering expensive GPU `saveLayer` raster passes during rapid scrolling.
  3. **Cluttered Notification Preferences Flow:** On `/notifications` (`notifications_page.dart`), the persistent OEM battery optimization guide card («حالة الإشعارات وتحسين البطارية - دليل استثناء التطبيق من توفير الطاقة») was displayed constantly at the top of preferences, adding noise for regular visitors and web users. In addition, notification channel switches required reactive permission prompting when enabled.
- **Decision:**
  1. **`INV-APPBAR-01` (Mobile AppBar Language Switcher Cleanup):** Omit `appBarLanguageToggle` from `AppBar.actions` on all viewports `< 600 px`. This reclaims ~54 dp horizontal space, guaranteeing the church short title (`appShort`) has >= 130 dp unobstructed width and >= 6 dp clearance from the seal tab across 320, 360, and 390 px widths. The drawer language toggle (`drawerLanguageToggle`) in `_AppDrawer` serves as the mobile language entrypoint. Desktop viewports (`width >= 600`) retain `appBarLanguageToggle`.
  2. **Expanded `INV-PERF-01` (Mobile Continuous Tickers & Compositing Bypass):**
     - Extend `heroAmbientLoopAllowed({bool isWeb, TargetPlatform? platform, double? width})` to evaluate `TargetPlatform.iOS` and narrow viewports (`width < 600`), stopping `_clock` continuous ticker, Ken Burns scaling, haze drift, and `HeroAmbientLayer` DOM views on mobile devices/viewports, cleanly falling back to static high-resolution artwork (`ArtAssets.heroTall` / `ArtAssets.heroWide`) with `RepaintBoundary` isolation.
     - Silence continuous tickers in `_PulseDot` (1100 ms) and `SkeletonBox` (900 ms) on mobile platforms and viewports (< 600 px), rendering static indicators/placeholders.
     - Bypass scroll-triggered `Reveal` opacity transitions on mobile, rendering the child immediately to eliminate GPU `saveLayer` raster penalties.
  3. **Streamlined `/notifications` Screen & Permission Flow:**
     - Remove the persistent OEM battery optimization card from `notifications_page.dart`. The screen flows directly from the status card to notification preferences and reminder toggles.
     - Standardize reactive native permission prompting when toggling notification switches if permissions have not yet been granted.
     - Standalone OEM diagnostics remain accessible at `/notifications/battery` (`notification_health_page.dart`).
- **Consequences:**
  - Zero header collision on mobile devices; clean, readable typography for the church name with generous breathing room.
  - Substantially reduced mobile CPU/GPU utilization, zero background frame drops from ambient tickers, eliminated `saveLayer` raster thrashing during fast scrolls.
  - Modern, uncluttered `/notifications` page with reactive permission handshakes.
  - +0 Firestore reads, writes, rules expressions, or admin schema changes.

## ADR-067 — Cross-platform notifications recovery, native PushEnvIo, cold-start deep links & Web Push SW isolation
- **Context:** Recent updates (`PR #60` / `2e249e7` and `PR #61` / `9f5c87b`) introduced regressions on native and web notifications:
  1. `lib/core/push_env.dart` lacked a `dart.library.io` conditional export, so Android, iOS, and macOS builds fell through to `push_env_stub.dart` (`isSupported => false`) and displayed «هذا المتصفح لا يدعم تلقي الإشعارات.» on `/notifications`.
  2. Tapped notification payloads (`verse_daily`, `katameros_daily`, `feasts`, `reminders`) and terminated cold starts could fail to route cleanly before `AppShell` mounted or initialize local/FCM plugins in headless background isolates (or overwrite main-isolate tap handlers on foreground FCM messages / duplicate iOS foreground `aps.alert` banners).
  3. On web, `web/push_client.js` registered FCM under default root scope colliding with `flutter_service_worker.js`, awaited `navigator.serviceWorker.ready`, and failed on Chrome Android where `new Notification(...)` throws `TypeError`; `firebase-messaging-sw.js` checked singular `'reminder'` rather than plural `'reminders'`; `AppShell` did not seed/reactively sync web reminders/locale/quiet-hours; Worker sender omitted iOS `apns` headers and `features.pushTypes` check for web reminders (including explicit `[]`), and `push_reminders.js` emitted non-existent `/liturgies` / `/meetings/` paths without `timestampValue` Cairo conversion or `undatedSuppressedOn` season filtering.
- **Decision:**
  1. Add `lib/core/push_env_io.dart` (`PushEnvIo`) wired via `if (dart.library.io) 'push_env_io.dart'` backed by `LocalNotifier`, with cross-platform `areNotificationsEnabled()`, `getLaunchPayload()`, `refreshPermission()`, and `openSystemSettings()` across Android, iOS, and macOS (explicitly reporting `isSupported => false` and skipping `zonedSchedule` on Linux where `flutter_local_notifications` lacks a scheduler, showing `notificationsUnsupportedApp` in the UI), plus `capPlanForPlatform(..., maxPending: 64)` on iOS with resume-time replenishment (`AppLifecycleListener`).
  2. Add pure-Dart `notificationRouteFromPayload(String?)` in `lib/domain/notify_plan.dart` mapping notification types and validated relative links, queued in `_pendingNotificationRoute` and drained post-frame in `AppShell`, with safe background-isolate initialization and foreground presentation de-duplication in `push_messaging_io.dart`.
  3. Restore native `NotificationsPage` flows (`widget.isWeb ?? kIsWeb`, `WidgetsBindingObserver` resume refresh, open-settings & recheck actions, OS permission gating on channel switch toggle, device test notification, Android-only `/notifications/battery` link, native `notificationsUnsupportedApp` copy) while preserving ADR-065 web onboarding and `tool/check_web_bundle.mjs` deferred chunk isolation (`AppShell` loads `web_push_repository.dart` strictly behind `await web_push.loadLibrary()`).
  4. Isolate `web/push_client.js` under `FIREBASE_MESSAGING_SW_SCOPE = '/firebase-cloud-messaging-push-scope'` with `waitForSwActivation` and `test()` `try/catch` SW fallback, `skipWaiting()` + `clients.claim()` in `firebase-messaging-sw.js`, SW fallback in `push_env_web.dart` on `TypeError`, plural `'reminders'` quiet-hours bypass, initial + post-subscribe `syncQuietHours` in `AppShell`/`NotificationsPage`, iOS `apns` headers + strict `features.pushTypes.includes('reminders')` check in `tool/push_sender.js`, and Cairo `toCairoIsoDate` + `undatedSuppressedOn` season parity + `/mass-schedule` & `/church-education/<id>` links in `tool/push_reminders.js`.
- **Consequences:**
  - Notifications permission state, scheduling, background FCM handling, deep links, Web Push (Desktop + Android Chrome + iOS 16.4+ PWA), and Cloudflare Worker cron dispatches work consistently across all supported platforms.
  - Zero regressions to `main.dart.js` gzip budget or deferred module isolation (`check_web_bundle.mjs`).
  - +0 Firestore reads, writes, or rules changes.

## ADR-068 — Phone hero is a still poster; release APKs cannot fall back to the debug key
- **Context:** On phones the home hero still decoded `hero_clouds_tall.mp4` (119,476 bytes) and, where the ambient gate did not apply, kept blurred light rays. The owner asked for that motion off on phones. Separately, in-place APK updates failed: `apksigner`/`openssl` on the published arm64 APKs shows apk-v1.0.0 signed by `CN=Android Debug` (SHA-256 `14f844ba4b21bbb11d5551ef7ec1cf87b309073027a2994b6acbac8202622869`) while apk-v1.0.1 and apk-v1.0.2 share `CN=Maximos and Domadios Church Portal` (SHA-256 `8e51051168246d44a66d11462d326824302a9015761613d993ee7dd2d0b97554`). Android will not install a different certificate over the same `applicationId`. versionCode did rise (arm64 2001 → 2002 → 2003, arm32 of 1.0.2 is 1003) and the application id stayed `com.asafrachurch.church_portal`. Gradle's release build type used the debug keystore whenever the release keystore was missing or incomplete, which is how a debug-signed APK can be published.
- **Decision:**
  1. `heroVideoPlatformAllowed` is true only for web that also passes `heroAmbientLoopAllowed` (not Android/iOS, width >= 600). Below 600 px the home hero shows the existing poster and omits the 14 blurred rays. The video widget is not built, so mobile web never sets `<video src>`. Wider Android/iOS keeps one static ray paint and no decoder. Desktop web is unchanged. `reducedMotionRequested` also treats `accessibleNavigation` as reduced motion. The hero clock stops when the app is not resumed.
  2. When `ANDROID_REQUIRE_RELEASE_SIGNING=true` (set on `apk-v*` tags) or a keystore path is set, Gradle throws instead of using `signingConfigs.debug`. The tag workflow also refuses an Android Debug certificate and refuses any certificate other than the 1.0.1/1.0.2 release SHA-256. `shippedApkAbi` / `MainActivity.supportedAbi` prefer `arm64-v8a` when the device lists it, so a later update is not the lower arm32 versionCode (1xxx vs 2xxx).
  3. `pubspec.yaml` is `1.0.3+4` so the next tag's versionCode is higher than 1.0.2. The install banner uses `assets/branding/seal.png` (the missing `seal_light.png` was requested as `assets/assets/branding/seal_light.png` on web).
- **Consequences:**
  - Phones do not download the hero mp4 (119,476 B tall, 246,291 B wide) and do not run the cloud/light loops. Desktop web still does. The web video and CSS ambient libraries are deferred (`hero_video.dart`, `hero_ambient.dart`); only `heroAmbientInDom` stays eager (`hero_motion_flag.dart`). The poster shows until those chunks load.
  - Users who installed apk-v1.0.0 must uninstall once, then install a release-signed APK. Users on 1.0.1 can update to 1.0.2 and later in place, as long as the same keystore stays in GitHub secrets.
  - +0 Firestore reads, writes, or rules changes.

## ADR-069 — Unhashed Flutter bundles revalidate; one reload on a stale deferred part

- **Context:** Live `/ask` and `/readings` showed «تعذّر تحميل البيانات». Sentry `CHURCH-PORTAL-H` is `DeferredLoadException: part main.dart.js_15.part.js not loaded`. `firebase.json` gave every `js`/`mjs`/`wasm` file `public, max-age=2592000, stale-while-revalidate=86400`. `main.dart.js` and `main.dart.js_N.part.js` are not content-hashed, so after a deploy the browser can keep an old main file with a new part (or the reverse). The part hash inside the current `main.dart.js` matches the current part 15 on the server.
- **Decision:**
  1. After the broad js rule, `/main.dart.@(js|mjs|wasm)` and `/main.dart.js_*.part.js` use `Cache-Control: no-cache` (ETag revalidation). Images, fonts, and `canvaskit/**` stay cached.
  2. On web, `DeferredLoader` reloads the tab once per session when the part script loads but its hash does not match (`DeferredLoadException` whose text contains `not loaded`; `sessionStorage` key `church_portal_deferred_reloaded`). A network failure of the same exception type, and a second hash failure, show the existing retry card. The reload is a conditional import; Android and tests use a stub that does not reload. `location.reload()` is enough once these files are `no-cache`: a query on the page URL would not change the part-file URL.
- **Consequences:** A deploy no longer pairs an old cached bundle with a new part. A tab that already mixed the two reloads once instead of staying on the error card. +0 Firestore.

## ADR-070 (PR 3A) — Safe admin actions: named confirmations, unsaved-change guards with beforeunload, 10s reversible delete, and sticky unsaved bar

- **Context:** During the admin panel trial and review (Phase 3 Simplification plan), servants risked losing edits by closing tabs, navigating between menu tabs, or clicking away with dirty forms. Destructive actions lacked clarity (generic "are you sure?" prompts didn't name the item being deleted or the notification being broadcast), and deleting an item was immediate and irreversible without an undo safety net.
- **Decision:**
  1. `confirmNamedAction` (`lib/ui/admin/confirm_named.dart`): prompts explicitly name the target item or action in the dialog summary. Destructive actions (`destructive: true`) style the confirmation button in `pal.alert` (e.g. deleting contact messages names the sender/«مُرسِل مجهول», removing an admin names their email). Sending an announcement draft targeting «الجميع» or «في أقرب وقت» prompts with «هيتبعت لكل المشتركين دلوقتي: {t}» and action «ابعت للكل».
  2. `UnsavedGuard` (`lib/ui/admin/unsaved_guard.dart`), `UnsavedGuardRegistry`, and `UnsavedGuardScope`: tracks dirty state across the admin workspace. Intercepts in-app navigation (`PopScope`), dashboard tab changes (`_open`, `_handleNavTap`), and sign-out (`_handleSignOut`). Dialog offers «متابعة التعديل» as the prominent primary `FilledButton` and «تجاهل» as a text button. On web platforms (`unsaved_guard_web.dart`), registers `window.addEventListener('beforeunload')` so closing the browser tab or reloading prompts native browser leave confirmation.
  3. `PendingDelete` (`lib/ui/admin/pending_delete.dart`): reversible 10-second soft-delete buffer for collection items in `collection_list.dart`. An item delete immediately writes `deletedAt: Timestamp` to Firestore (allowed by `meta()` and `optTimestamp(d, 'deletedAt')` in `firestore.rules`), removing the document immediately from public views (`_docs` and `_col` in `FirestoreRepository`) and sitemap exports (`sitemapContentFromExport`). The row hides immediately from the visible list (`_pendingDelete.isPending` / `isSoftDeleted`) and a 10-second `SnackBar` offers «اتمسح «{n}»» with action «تراجع». Tapping undo restores the item immediately and sets `deletedAt: null` in Firestore. If the timer expires, the delete commits to hard delete (`repo.delete`) and removes unreferenced media (`removeOrphanedDocMedia`). On screen exit (`dispose`) or browser tab close, local timers cancel without fire-and-forget delete calls; the soft-deleted document remains hidden from public views and is deterministically purged on subsequent admin opens via lazy purge (`purgeExpiredSoftDeletes`). Browser `beforeunload` is strictly NOT used in `PendingDelete` (kept exclusively in `UnsavedGuard`). Custom categories (`categories`) keep explicit dialog confirmation due to cascading visibility changes.
  4. `UnsavedBar` (`lib/ui/admin/unsaved_bar.dart`): fixed bottom bar shown when dirty («فيه تعديلات مش محفوظة» / «لديك تعديلات لم تُحفظ»), providing consistent «حفظ» and «تراجع» actions. Uses `Wrap` to ensure zero overflow at 320 px and 200% text scaling across `DocEditor`, `FeaturesEditor`, `ContactCategoriesScreen`, and `NotificationsAdminSection`.
- **Consequences:** Eliminates accidental broadcast pushes and accidental content loss. 0 additional Firestore reads or writes; 0 rule changes.

## ADR-071 (PR 3J) — Progressive form disclosure on church info, inbox undo separation, and named deletion + dirty-state save affordance for message types

- **Context:** Completing the Phase 3 admin panel simplification plan (Stage 3 items P3-30 and P3-31):
  1. `churchInfoDoc` (`settings/church`) presented all 27 identity, coordinate, contact, hero/verse, and history/altar fields as a single long vertical list, while `lat`/`lng`/`mapsQuery` and `alerts.priority` lacked plain-Arabic operational explanations.
  2. In `MessagesScreen`, once a non-booking message was marked handled («تمّت»), the «إعادة كجديدة» (`markNew`) control sat inline right alongside the row actions, making accidental status reversals easy.
  3. In `ContactCategoriesScreen` (`settings/contact`), removing a message type had no named confirmation prompt despite the danger of moving historical messages into the "Other / deleted category" bucket, and the floating save button remained unconditionally visible without a dirty-state sticky `UnsavedBar`.
- **Decision:**
  1. **Church info progressive disclosure (`admin_schema.dart`, `doc_editor.dart`, P3-30):** Expanded `FieldGroup` with `location`, `hero`, and `history`. Kept core identity (`nameAr`/`nameEn`, `bishopAr`/`bishopEn`, `addressAr`/`addressEn`, `sample`) open in `FieldGroup.basic`, and moved secondary fields into four collapsible `ExpansionTile` cards (`maintainState: true`): `location` («الموقع والخريطة»), `contacts` («التواصل والروابط»), `hero` («الواجهة والآية»), and `history` («التاريخ والمذابح»). Added plain AR/EN helper hints on `lat`, `lng`, `mapsQuery`, and `alerts.priority` («الرقم الأكبر يظهر أولًا في أعلى الصفحة...»). Updated `_pills` to attach `ListenableBuilder` and count non-empty `FieldType.objectList` rows (`phones`, `altars`). Every `FieldDef.key` stays identical, so `settings/church` writes the exact same flat map.
  2. **Inbox «إعادة كجديدة» overflow separation (`admin_screens.dart`, P3-31):** For handled non-booking messages (`!open && !booking`), moved `msgMarkNew-<id>` inside a trailing overflow trigger (`IconButton` `ValueKey('msgMore-<id>')` opening a `SimpleDialog` with `SimpleDialogOption` `ValueKey('msgMarkNew-<id>')`, keeping the item label wrapped in `Flexible` to prevent overflow at 320 px / 200% text scaling), away from one-tap «تمّت» (`msgToggleStatus-<id>`) and the red `delete` button.
  3. **Contact types confirmation & sticky save bar (`contact_admin.dart`, P3-31):** Deleting a type (`removeCat-<slot>`) now calls `confirmNamedAction(..., destructive: true)` naming the category (with «نوع بدون اسم» / "Unnamed type" fallback when blank). Only renders the primary-highlighted `saveContactCats` FAB when `_dirty`, paired with the sticky responsive `UnsavedBar` (`unsaved-bar-save` / `unsaved-bar-cancel`).
  4. **Deferred bundle hygiene:** All new admin copy lives in `lib/ui/admin/admin_strings.dart`, reusing `SimpleDialog` (`doc_editor.dart`) and already-bundled icons (`Icons.history_edu_outlined`, `Icons.refresh`) so `PopupMenuButton` cross-chunk dispatch isn't hoisted into `main.dart.js` (`1,395,750 B` gzip, `+281 B` headroom).
- **Consequences:** Shorter initial scroll depth on church info, clear coordinate/priority guidance, safer message-type editing/deletion, zero schema or `firestore.rules` changes, and preserved public `main.dart.js` gzip budget headroom.

## ADR-072 (PR 3J / PR #83 preview QA fixes) — Admin preview QA hardening: persistent save error banner, web popstate dirty guard, inbox soft-delete undo, and map scroll shield

- **Context:** Live preview QA review of PR #83 (`feat/p3j-remaining`) identified twelve UX, resilience, and rules edge cases before merging the Phase 3 chain:
  1. Firestore rules rejected new custom pages when `categoryId` was explicitly `null` for link/nav placements (`validPagePlacement`).
  2. In `DocEditor`, save failures (validation, permission-denied, or network errors) only triggered transient SnackBars, risking silent failures if an admin looked away.
  3. On web, browser Back did not invoke `confirmDiscardChanges` when a form was dirty, silently discarding unsaved input.
  4. In `MessagesScreen`, message deletion was permanent and lacked parity with the 10-second soft-delete undo pattern of other collections (`PendingDelete`).
  5. In `alerts` (`admin_schema.dart`), notice `priority` was hidden inside collapsed «خيارات متقدمة».
  6. In `FeaturesEditor` and `ChurchInfoScreen`, local write echos and failed-save rollbacks falsely triggered the `stale` (`updatedElsewhere`) banner.
  7. In `OverviewScreen`, unconfirmed data attention count did not show a breakdown when spanning multiple sections; sample switches lacked clear distinction from confirmed switches; and the signed-in owner's row in `AdminsScreen` showed a confusing disabled switch.
  8. In `NotificationsAdmin`, filter chips had weak contrast when active and retained past-time errors after switching to «في أقرب وقت».
  9. In `AppShell`, mid-width desktop viewports (~905px–1150px) could starve the header title and seal.
  10. In `ChurchMap`, the Google Maps iframe on web intercepted mouse wheel and keyboard scrolling before the user deliberately intended to interact with the map.
  11. In `ContactPage`, submitting a message did not reset the selected message-type dropdown and left autofill open.
  12. Public routes `/activities`, `/priests`, `/notices`, and `/donations` returned 404 instead of clean canonical redirects.
- **Decision:**
  1. **Rules normalization & soft-delete undo (`firestore.rules`):** Updated `validPagePlacement` to normalize `null` `categoryId` to `''` for non-section placements. Updated `contact_messages` update rule to allow admins to set `deletedAt` (`optTimestamp`), supporting 10-second soft-delete undo and lazy purge.
  2. **Persistent save error banner (`doc_editor.dart`):** Added a persistent inline card (`Key('editor-save-error')`) at the top of `DocEditor` that smoothly scrolls into view on save failure, cleared only upon retry or editing.
  3. **Web browser back dirty guard (`unsaved_guard_web.dart`):** Implemented history sentinel state (`_pushSentinel`) and capture-phase `popstate` event listener so browser Back triggers `confirmDiscardChanges` and repushes sentinel if cancelled.
  4. **Inbox soft-delete undo (`admin_screens.dart`):** Wired `MessagesScreen` deletion to `PendingDelete` writing `deletedAt`, a 10s `SnackBar` with «اتمسح «...» · تراجع», and lazy purge on open.
  5. **Notice priority visibility (`admin_schema.dart`):** Removed `advanced: true` from `alerts.priority`.
  6. **Save echo guard (`features_editor.dart`, `admin_screens.dart`):** Gated `stale` checks with `!saving` on `FeaturesScreen` and `ChurchInfoScreen`.
  7. **Clarity polish:** Added multi-section breakdown in `OverviewScreen` (`att_unconfirmedBreakdown`), updated `switch_sample` to `'غير مؤكد (تجريبي)'`, and replaced owner's disabled switch with `'حسابك (نشط)'` (`selfActiveTag`).
  8. **Notification chip contrast & validation:** Set `selectedColor: context.pal.bar` on `ChoiceChip`/`FilterChip` and auto-cleared `nm_errPast` on «في أقرب وقت».
  9. **Header responsive dynamic width (`app_shell.dart`):** Capped desktop nav width dynamically (`maxNavWidth`) and scaled title font down to 19px below 1150px.
  10. **Map click-to-interact shield (`map_embed.dart`, `map_embed_web.dart`):** Wrapped web iframe in `MapInteractionGuard` with click-to-interact overlay (`mapTapToInteract`: «اضغط للتفاعل مع الخريطة»), lock button (`mapLockScroll`: «قفل الخريطة للتمرير»), and mouse-exit auto-relock.
  11. **Contact form reset (`contact_page.dart`):** Reset `_slot` to `null`, re-keyed category dropdown via `_resetCount`, and called `TextInput.finishAutofillContext(shouldSave: true)`.
  12. **Public route redirects (`router.dart`):** Added `GoRoute` redirects for `/activities` → `/church-activities`, `/priests` → `/about`, `/notices` → `/notifications`, and `/donations` → `/page/donations` with query preservation.
- **Consequences:** All preview QA edge cases resolved with 0 regressions, all test suites passing, and zero disruption to production rules budget.

## ADR-073 (PR #83 / Custom Pages UX & Bugfix pass) — Featured pages discovery placement, card cover image, centered reading layout, collapsible block cards & category preservation

- **Context:** Following the initial Phase 3 preview QA fixes on PR #83 (`feat/p3j-remaining`), owner feedback and user experience testing highlighted polish and bugfix opportunities for custom pages and admin UX:
  1. Featured pages on `HomePage` rendered at the very bottom beneath all discovery blocks without a section header, and dynamically hydrated async page data caused `Reveal` to stay hidden at `opacity: 0` unless scrolled. Additionally, featured pages lacked clear sorting and deduplication, and the admin hint did not clarify that featured pages appear on Home regardless of their placement.
  2. `CustomPageCard` rendered text-only without displaying the page's optional cover image, lacking visual parity with custom section entries (`EntryCard`).
  3. `CustomPageView` stretched block content across the entire page width without constraints, and block headings used a modest font size (22px) that did not clearly separate sections.
  4. In `DocEditor`, `pages.blocks` rendered up to 20 blocks as fully expanded vertical forms, requiring extensive vertical scrolling to navigate or reorder blocks; empty block snippets used formal Arabic `(فارغ)` rather than colloquial `(فاضي)`; additionally, switching a page's placement from `'section'` to `'link'` or `'nav'` cleared `categoryId`, forcing admins to re-select the section if switching back.
  5. Custom categories with 0 visible entries and 0 section pages still rendered in visitor navigation, creating empty, unhelpful destinations; admins also lacked visual feedback explaining why an empty category was absent from public menus. In addition, the admin login screen used a hardcoded English label `'Email'` rather than localized «البريد الإلكتروني».
- **Decision:**
  1. **Home featured pages, sorting & dynamic reveal (`home_page.dart`, `custom_content.dart`, `admin_schema.dart`, `l10n.dart`, `golden.dart`):** Moved `_FeaturedPages` to render ahead of `_PatronsTeaser` before the first discovery block (`milestones`, `directory`, `map`), with a section header using `'featuredPagesTitle'` («صفحات مميزة» / "Featured pages"). When `pages.length == 1`, renders centered in `ConstrainedBox(maxWidth: 560)` to prevent excessive horizontal stretching; when `pages.length > 1`, uses `ResponsiveGrid`. Added `featuredPages(all)` sorting pages by `order` ascending, then `updatedAt` descending (newest first, non-null before null), then original index on ties, with duplicate slugs deduplicated (first wins). Updated `FieldDef('featured')` hint to «هتظهر في «صفحات مميزة» في الرئيسية مهما كان مكانها» ("Appears in 'Featured pages' on Home regardless of its placement"). Updated `ViewportVisibility` to ignore unhydrated 0-height boxes (`box.size.height <= 0`) and wrapped `_RevealState` in `SizeChangedLayoutNotifier` listening to `SizeChangedLayoutNotification`, so async data hydration triggers layout re-check and reveals to `opacity: 1` without requiring manual scrolling, with `_RevealState.viewportLead` tuned to `20` (instead of `-40`) to prevent blank viewport gaps above revealed sections.
  2. **Card cover image on custom page cards (`category_page.dart`):** Added `CardCover(collection: 'pages', itemStyle: '', image: p.image, label: title)` at the top of `CustomPageCard` (above content padding), displaying the cover image when present and respecting `Sections.media` (renders `SizedBox.shrink()` when no image or media is off).
  3. **Centered reading layout & typography (`custom_page.dart`):** Wrapped hero `FittedCover` and visible blocks in a centered container with `BoxConstraints(maxWidth: 700)`. Increased `BlockTypes.heading` size to `26px` (`fontWeight: FontWeight.w800`, line height `1.45`), with `top: 12` spacing when following another block or hero and `bottom: 16` spacing across all blocks.
  4. **Collapsible block cards, snippet formatting & `(فاضي)` label (`admin_schema.dart`, `doc_editor.dart`, `admin_strings.dart`):** Added `FieldDef.collapsibleRows: true` to `pages.blocks`. `DocEditor` renders blocks as single-open collapsible cards with formatted snippet previews via `blockSnippetSummary` (prefixed with `'· '`, reads non-empty heading/paragraph text, button/link label or URL, donation account/instapay/wallet, suppresses image blocks with URL but empty caption, or displays `context.tr('emptyBlockSnippet')` / `(فاضي)` when empty, truncated to 40 chars). Added expand/collapse controls («توسيع الفقرة» / «طي الفقرة»), auto-expanding the newly added block, auto-expanding the empty donation block in the donation template, and auto-expanding targeted rows when clicking validation errors in `editor-error-summary`.
  5. **Empty custom categories omission & admin badge (`custom_content.dart`, `app_shell.dart`, `collection_list.dart`, `admin_strings.dart`):** Unified category emptiness via `isCategoryNonEmpty` (checks for non-empty `entriesOf` or non-empty `sectionPages`) shared by both visitor nav (`publicNonEmptyCategories`) and Admin `CollectionListScreen` (`categories`). `customNavItems` filters categories through `publicNonEmptyCategories` so empty sections are omitted from visitor navigation. In `collection_list.dart`, `_categoryTile` streams `entries` and `pages` to render a badge tag **«فاضي، مش ظاهر للزوار»** (`emptyHiddenFromVisitors`) next to empty categories. Additionally, Admin `CollectionListScreen` (`categories`) now lists linked section pages (`placement == 'section'`, `_sectionPageRow` with `pageTag` «صفحة» / `'Page'`, visibility badge/toggle, and tap-to-edit) alongside entries within the category card, and only displays `'sectionEmptyItems'` («مفيش عناصر في القسم ده لسه») when BOTH entries and section pages are empty.
  6. **Admin login form localization (`admin_page.dart`, `admin_strings.dart`):** Localized the email text field label in `AdminLoginForm` with `context.tr('emailLabel')` («البريد الإلكتروني» / "Email").
- **Consequences:** Significantly improved reading UX for public custom pages, elegant home discovery integration, streamlined and compact block authoring in `/admin`, clean visitor navigation without empty ghost categories, complete safety against accidental category loss, and fully localized admin login. 0 new Firestore rules, 0 schema migrations, 1,526 passing unit and widget tests, and release web bundle size measured at `1,375,961 B` gzip (`+23,039 B` headroom under the `1,399,000 B` ceiling, reduced from `1,376,148 B` with `+22,852 B` headroom).

## ADR-074 (Phase 4 PR1 — cover-image link validation, placement hints & neutral delete wording) — `feat/p4-pr1-cover-placement-delete`

- **Context:** Phase 4 PR1 (trial, keep it small): three small admin polish items on custom pages and collection lists. (a) A custom page whose stored cover-image link was invalid (e.g. `http://`, localhost, a link with spaces) was silently dropped when the page was re-saved, because `DocEditor._collectImage` / `_initValue` (FieldType.image) used `MediaImage.fromMap`, which returns null when `isUsable` is false — the image vanished without any warning. (b) The placement dropdown labels («لينك بس» / «في القائمة» / «جوه قسم») were unclear, and the featured hint already said featured pages appear on Home regardless of placement. (c) The collection-list delete snackbar said «اتمسح "الاسم"» — the masculine verb form is wrong for a feminine page, and the inbox delete reuses the same `deletedUndo` key, so the wording could not change for lists alone without a new key.
- **Decision:**
  1. **Cover-image validation in the validator, not the editor (`admin_validators.dart`, `doc_editor.dart`, `admin_strings.dart`):** `validateDocument` now returns `'invalidCoverImage'` when `data['image']` carries an invalid URL (new pure helper `invalidImageUrl`, using `isValidImageUrl` from `lib/domain/media.dart`: https + dotted host, no image-extension requirement). `DocEditor` preserves the raw image map through `_initValue` (when `fromMap` fails but the URL is non-empty, alt preserved too) and `_collectImage`, so the validator can see the invalid link instead of a dropped image. The save is blocked, the error appears in the error summary (labelled «صورة الواجهة (اختياري) — لينك الصورة مش صالح...», tapping scrolls to the field), the image editor shows the invalid state with an alert-colored status and a working «إزالة الصورة», and «إدخال رابط» prefills the bad URL for editing. The error text is «لينك الصورة مش صالح — صلّح اللينك أو امسح الصورة.» — both choices offered, never a silent drop. No migration and no data edits: an old doc keeps its invalid image until the admin fixes or removes it.
  2. **Placement hints under each dropdown option (`admin_schema.dart`, `doc_editor.dart`, `admin_strings.dart`):** new short hint keys `opt_placement_link_hint` («الصفحة ليها لينك، ومش ظاهرة في القوايم.»), `opt_placement_nav_hint` («تظهر في قايمة الموقع.»), `opt_placement_section_hint` («تظهر جوه قسم تختاره.»), rendered as a second line in each dropdown item (label + hint, one line each on a 390 px mobile screen) via a new `fieldChoiceHint()` helper and `_choiceOptionChild()`. Labels were shortened to «لينك بس» / «في القايمة» / «جوه قسم». The closed button is only 24 px tall (`DropdownButtonFormField` defaults to `isDense`), so `selectedItemBuilder` shows the plain one-line label there — the hints appear in the open menu while picking. The featured note («هتظهر في «صفحات مميزة» في الرئيسية مهما كان مكانها») already existed as the switch subtitle — no change there.
  3. **Neutral delete wording for lists only (`collection_list.dart`, `admin_strings.dart`):** new keys `deletedItemUndo` («تم مسح «{n}»») and `deletedItemMultiUndo` («تم مسح {n} عناصر (آخرهم «{last}»)») used by the collection-list snackbar only. `deletedUndo` («اتمسح «{n}»») is unchanged and still used by the inbox message delete (`admin_screens.dart`).
- **Consequences:** No more silent cover-image loss; invalid links are surfaced with a clear fix-or-remove choice. Placement is self-explanatory in the editor. Delete wording is gender-neutral for lists without touching the inbox. 0 new Firestore rules, 0 schema changes, 0 migrations. Bundle: `main.dart.js` 1,397,497 B gzip on this machine (main at the same commit: 1,397,619 B — effectively unchanged, −122 B), +1,503 B headroom under the 1,399,000 B ceiling; the 1,375,961 B Phase 3 figure was measured in a different build environment. Tests: new `validateDocument` unit cases (valid https → null; http://, localhost, space-in-URL → `'invalidCoverImage'`; null/missing → null) plus 3 widget tests (invalid cover blocks save + error tap + remove-image then saves with image null; fix via URL dialog saves with the new URL; placement dropdown shows all 3 hints, ar locale, 390 px). Two existing `custom_content_test.dart` placement tests were updated for the shortened English labels ('Link only', 'Inside a section'). Docs updated in the same PR: `docs/memory-bank/07-admin-dashboard.md`, `documentation/features/custom-pages.md`, `documentation/en/features.md`.

## ADR-075 (Phase 4 PR2 — linking custom pages to built-in sections) — `feat/p4-pr2-builtin-sections`

- **Context:** Admins could place a custom page inside a custom category (`placement == 'section'`, `categoryId` pointing to `categories/{id}`), but could not link a custom page to one of the 7 built-in sections (Mass schedule, Sunday school & meetings, Activities & choirs, Clinics, Public services, About the church, Contact us).
- **Decision:**
  1. **Virtual built-in section namespace (`lib/domain/custom_content.dart`):** Added `BuiltInSections` with 7 `CustomCategory` items using the canonical `Sections` keys (`builtin_schedule`, `builtin_meetings`, `builtin_activities`, `builtin_clinics`, `builtin_services`, `builtin_about`, `builtin_contact` — `builtin_meetings` maps to `/church-education` and both `education` and `meetings` `pageKey`s in `idForPageKey`). `sectionPages` and `isCategoryNonEmpty` serve both custom categories and `BuiltInSections.all` as the single source of truth; no `categories/builtin_*` Firestore document is ever read, written, or deleted.
  2. **Public built-in section rendering (`category_page.dart`, `common.dart`, `clinics_page.dart`):** Added `BuiltInSectionPages` (gated by `Sections.customPages`) rendered at the bottom of `PageBody` whenever `header` is a `CustomizablePageHeader` matching `BuiltInSections.idForPageKey`. `PageBody` wraps its column in `_PageSectionScope`, and `AsyncSection` (plus unfiltered empty `ClinicsPage`) checks `isCategoryNonEmpty` so `EmptyState` is suppressed when a built-in section's primary collection is empty but has at least one visible linked custom page.
  3. **Admin UI (`admin_strings.dart`, `collection_list.dart`):** Prepended `BuiltInSections.all` to `dynamicChoices['categories']` in `_openEditor` exclusively for `pages` (leaving `entries` custom-only). In `CollectionListScreen(categories)`, grouped `sectionPages` for `BuiltInSections.isBuiltIn(cid)` and rendered `_builtInCategoryTile` (`ValueKey(b.id)`) with «قسم أساسي» (`builtInSectionTag`), «عرض بالموقع» (`openItem-${b.id}`), and `_sectionPageRow` items (with «صفحة» badge, visibility toggle, and tap-to-edit), without delete or category visibility buttons.
- **Consequences:** 0 Firestore rules changes (`validPagePlacement` already accepts `[A-Za-z0-9_-]{1,128}`), 0 schema migrations, existing custom categories and pages unchanged.

## ADR-076 (Phase 4 PR3 — unsaved custom page preview & page duplication) — `feat/p4-pr3-preview-duplicate`

- **Context:** Admins editing custom pages (`pages`) needed a way to inspect unsaved formatting, Arabic/English layouts, and pending cover images before publishing («معاينة، مش محفوظة»), and a safe way to duplicate existing pages («تكرار») for recurring events/donations without colliding slugs or sharing `media/{mediaId}` documents whose deletion from one page would break the other. Meanwhile, `main.dart.js` on CI sat just 338 B under the `1,399,000 B` `gzip -9` ceiling (`1,398,662 B`), prohibiting public-bundle bloat.
- **Decision:**
  1. **Minimal public hook (`lib/ui/pages/custom_page.dart`):** Kept `CustomPageView` untouched and added only an optional `onLinkTap` callback to `PageBlockView` (defaulting to `openLink`), keeping all preview UI, strings, and duplication logic inside the deferred `/admin` chunk.
  2. **Fullscreen `PagePreviewScreen` (`lib/ui/admin/page_preview.dart`, `lib/ui/admin/doc_editor.dart`):** Wired `Key('editor-preview-top')` and `Key('editor-preview')` («معاينة» / `Preview`) for `pages` (`popOnSave: true`), passing live `collect()` and `_pending['image']?.bytes` with zero Firestore writes or uploads and preserving `_dirty`. Preview renders `«معاينة، مش محفوظة»` (`previewUnsavedBanner`) + optional `«مخفية عن الزوار»` (`previewHiddenBadge`) in the admin's locale, wraps the golden-hour `HeroStage` + article inside explicit `Directionality` + `Localizations.override` (toggled via `Key('preview-lang-toggle')` when `englishEnabled == true`, locked Arabic RTL when false) and `ProviderScope` (so `FittedCover` resolves `media/{id}` covers even from bare harnesses), and intercepts `button`/`link` taps via `onLinkTap` to show `previewLinkDisabled` inside a preview-local `ScaffoldMessenger` without leaving `/admin` or hiding active soft-delete Undo SnackBars.
  3. **Safe page duplication (`lib/ui/admin/admin_validators.dart`, `lib/ui/admin/collection_list.dart`, `lib/ui/admin/doc_editor.dart`):** Added `buildDuplicatePageDefaults` (`DuplicatePageResult`) forcing `visible: false` and `featured: false`, avoiding double-prefixing («نسخة من » / `Copy of `), generating unique valid `<= 60`-char slugs (`-copy`, `-copy-2`, … without `-copy-copy`, trimming boundary hyphens, respecting active/hidden/pending-delete `takenSlugs`), copying external `url` covers safely, and dropping owned `inline`/`storage` covers (`droppedOwnedImage: true`). `_duplicatePage` (guarded by `_openingEditor` against async double-tap route stacking) pushes a new unsaved `DocEditor` (`data: null`) and surfaces `duplicateDroppedImage` («اتنسخت الصفحة من غير صورة الغلاف المرفوعة، ارفع صورة جديدة لو عايز.») via a dismissible `DocEditor(initialNotice: ...)` banner (`Key('editor-initial-notice')`) instead of calling `ScaffoldMessenger.removeCurrentSnackBar()`, keeping active soft-delete Undo SnackBars intact.
- **Consequences:** 0 Firestore schema, rules, or seed changes; all 8 new UI strings reside in deferred `admin_strings.dart`; `main.dart.js` `gzip -9` measured `1,376,956 B` locally (`+174 B` vs `1,376,782 B` baseline, all 8 deferred modules isolated with 0 leaks, 4 fonts intact); `flutter analyze` clean (0 issues), `1,569` Flutter tests and `96` Node tests passing (`gen_seed.py` clean). Next PR immediately after PR3 merges (before new blocks): bundle size savings (`+20 KB` target) + Firestore multi-tab persistence fix.

## ADR-077 (Web bundle headroom, isolation & pinned Flutter 3.50.0) — `fix/web-bundle-headroom-pin-flutter`

- **Context:** After PR #91 merged (`2bed5df`), `main.dart.js` measured `1,398,735 B` `gzip -9` in Linux CI (`44712923278`, only `+265 B` headroom under the fixed `1,399,000 B` ceiling) and floating `channel: stable` drifted from `3.50.0` to `3.50.1`. Raising the budget ceiling was forbidden; >= +20 KB of real savings in `main.dart.js` were needed without UI regressions, App Check changes, or losing admin/DST safety.
- **Decision:**
  1. **Africa/Cairo-only tzdb (`tool/gen_cairo_tz.dart`, `lib/domain/cairo_tzdata.dart`, `lib/domain/cairo_time.dart`):** Replaced `package:timezone/data/latest_10y.dart` in `cairo_time.dart` with a 248-byte generated `cairoTzData` (`tzdb 2026e`) extracted by `tool/gen_cairo_tz.dart` (supports `--check`). Verified in `ci.yml` and `test/bundle_isolation_test.dart` against full `latest_10y.dart` (2023–2036 transitions & offsets) so Egypt DST rule updates can be regenerated in one command.
  2. **Isolate `firebase_auth` & `firebase_app_check` from `main.dart.js`:**
     - Added read-only `ReadOnlyMediaRepository` (`upload`/`delete` throw `UnsupportedError`) and `createPublicMediaRepository(db)` in `lib/data/media_repository.dart`; `main.dart` no longer imports `firebase_auth` or `admin_repository.dart`, and `adminRepositoryProvider` moved from `lib/state/providers.dart` into deferred `lib/ui/admin/admin_page.dart`. Admin sign-in and writes work identically inside `/admin`.
     - Replaced `app_check_providers.dart` import in `lib/data/firebase_bootstrap.dart` with pure `isAppCheckConfigured({isWeb, debug, siteKey})` (tested against `selectAppCheckPlan(...).activate`), and moved `ensureAppCheckActivated()` to `lib/data/app_check_providers.dart` (imported only by deferred `assistant_model.dart` / `/ask`). `/ask` keeps the exact reCAPTCHA Enterprise enforcement on live web.
  3. **Move 418 admin-only strings & drop 13 dead keys (`lib/core/l10n.dart`, `lib/ui/admin/admin_strings.dart`):** Verified all 13 dead keys had 0 references via `git grep`, moved 418 admin-only keys to `adminStrings` registered via `registerAdminStrings()` (including standalone helpers `confirm_named.dart`, `unsaved_bar.dart`, `unsaved_guard.dart`, `session_policy.dart`), leaving 354 public/shared keys in `l10n.dart`, guarded by a public `tr()` / `trOrNull()` coverage test in `test/bundle_isolation_test.dart`.
  4. **Isolate `UpdateBanner` on web (`lib/ui/widgets/update_banner.dart`, `update_banner_stub.dart`, `update_banner_io.dart`):** Conditional export serves lightweight no-op `UpdateBanner` / `UpdateSheet` stubs on web (no flash or layout change, since APK updates are Android-only) and registers `_updateStrings` lazily on native IO.
  5. **Pin Flutter `3.50.0` & expand bundle guards:** Pinned `flutter-version: '3.50.0'` (`channel: 'stable'`) across `.github/workflows/{ci,deploy,android}.yml` (and documented `deploy-dev.yml` for `dev`); added `dart run tool/gen_cairo_tz.dart --check` in `ci.yml`; expanded `tool/check_web_bundle.mjs` to track `11` deferred modules + `4` forbidden main-bundle sources (`data/latest_10y.dart`, `ui/widgets/update_banner_io.dart`, `firebase_auth-`, `firebase_app_check-`).
- **Consequences:** `0` Firestore schema, rules, seed, or listener cost changes (`+0` reads/writes/listeners). In Linux CI (`44716250502`, `ubuntu-latest` on pinned Flutter `stable-3.50.0-x64` / Dart `3.14.0`), `main.dart.js` dropped from `1,398,735 B` (`4,761,612 B` raw vs `5,105,058 B` before) to **`1,350,901 B`** `gzip -9` (**`+48,099 B`** / **`46.97 KB`** headroom under `1,399,000 B`, saving **`47,834 B`** / **`46.71 KB`**); `/admin` chunk `main.dart.js_22.part.js`: `861,058 B` raw, `226,993 B` `gzip -9` vs `main.dart.js_21.part.js`: `736,051 B` raw / `198,791 B` `gzip -9` on `main`. Firestore multi-tab persistence remains out of scope for a separate PR.

## ADR-078 (Firestore multi-tab persistence on web) — `fix/firestore-multi-tab-persistence`

- **Context:** Sentry recorded 47 unresolved occurrences across 7 grouped issues (`CHURCH-PORTAL-A/B/C/D/E/G/K`, latest 19 Nov 2026 17:30 Cairo) across `production`, `preview`, and `dev` on Chrome 156/157 and Chrome Mobile 156 (`/admin`, `/mass-schedule`, `/notifications`). All 7 issues stem from one underlying Firestore JS SDK 13.1.0 failure (`failed-precondition`: *"Failed to obtain exclusive access to the persistence layer. To allow shared access, multi-tab synchronization has to be enabled in all tabs."*). In `lib/data/firebase_bootstrap.dart`, `bootstrapFirebase()` configured `Settings(persistenceEnabled: true, cacheSizeBytes: 40 * 1024 * 1024)` without `webPersistentTabManager`, causing `cloud_firestore_web 5.8.0` to omit `tabManager` and default to `persistentSingleTabManager` (exclusive IndexedDB lease). Because `cloud_firestore_web` initializes `_delegate` lazily on first query/listener, the `try/catch` in `bootstrapFirebase()` never caught the async lease failure; instead the failed lease rejected unhandled (`CHURCH-PORTAL-A`), poisoned the JS SDK `AsyncQueue` with `INTERNAL ASSERTION FAILED: Unexpected state (ID: b815)` across WebChannel streams (`B`, `E`), delayed timers (`C`), and `pagehide` unload handlers (`D`), and escaped into Flutter `runZonedGuarded` as fatal `JSObject` crashes during `/admin` list reads (`G`) and `StreamBuilder` listens (`K`).
- **Decision:**
  1. **Enable `WebPersistentMultipleTabManager()` on web only (`lib/data/firebase_bootstrap.dart`):** Extracted `const int kFirestoreCacheSizeBytes = 40 * 1024 * 1024` and pure `firestoreSettings({required bool isWeb})`. When `isWeb` is `true`, sets `webPersistentTabManager: const WebPersistentMultipleTabManager()`. When `isWeb` is `false` (Android/iOS), `webPersistentTabManager` remains `null`, leaving native persistence settings identical.
  2. **No Sentry suppression:** Kept `ErrorReporting` (`beforeSend`, JS gate, `error_privacy.dart`) completely unfiltered so any recurrence in Sentry remains visible immediately.
  3. **Zero changes to App Check, rules, seed, or bundle ceiling:** `isAppCheckConfigured`, `firestore.rules`, `tool/gen_seed.py`, and the `1,399,000 B` `gzip -9` ceiling remain untouched.
  4. **Unit regression tests (`test/firestore_bootstrap_test.dart`):** Asserts `firestoreSettings(isWeb: true)` produces `WebPersistentMultipleTabManager` with 40 MB cache and `persistenceEnabled: true`, and `firestoreSettings(isWeb: false)` keeps `webPersistentTabManager == null`.
- **Alternatives rejected:**
  - *Disabling persistence on web (memory-only cache):* Breaks FR-G-06 offline cached browsing and `settleFirst`'s `Source.cache` custom-content fallback, and increases Firestore Spark quota reads per reload/tab (including inline `media/{id}` images).
  - *Suppressing/ignoring in Sentry `beforeSend` or `try/catch`:* `try/catch` cannot intercept lazy async IndexedDB lock errors, and filtering Sentry would only mask a poisoned `AsyncQueue` that breaks `/admin` and public streams.
- **Consequences:** All open tabs on the new release synchronize IndexedDB persistence instead of colliding on an exclusive lease, while browsers without IndexedDB fall back automatically to `MemoryLocalCache` inside the Firebase JS SDK. However, **deployment alone does not enable sharing across already-open pre-deploy tabs**: if a pre-deploy single-tab window still holds the exclusive IndexedDB lease, a new-release tab cannot share it and may fail or fall back to memory until the user closes or reloads **all** pre-deploy tabs and then reloads the affected new-release tab. `0` Firestore schema, rules, seed, or client-side code-path read/write changes; `persistentMultipleTabManager` was already linked in `cloud_firestore_web 5.8.0` (`+0` new dependencies; Linux CI `main.dart.js` `4,762,009 B` raw / `1,351,082 B` `gzip -9`, `+181 B` vs `main`, `+47,918 B` headroom under `1,399,000 B`). Upstream trade-off noted (`firebase/firebase-js-sdk#10410`): if multiple tabs remain backgrounded > 30 min in Chrome, background timer throttling can rotate the primary lease with a stale persisted resume token; track Spark daily reads post-merge alongside Sentry verification of `0` new occurrences of `CHURCH-PORTAL-A/B/C/D/E/G/K`.

## ADR-079 (Phase 4 PR 4A — custom page list block) — `feat/p4-pr4a-list-block`

- **Context:** Custom pages (`pages`) supported 6 block types (`heading`, `paragraph`, `image`, `button`, `link`, `donation`), forcing admins to fake bullet or numbered lists inside plain paragraphs with inconsistent punctuation and no bilingual per-item alignment. Adding a structured `list` block had to stay within Firestore's 1,000-expression write budget across 20 worst-case blocks on `pages/{docId}`, avoid touching the 6 legacy block types' regexes, add zero keys to the eager `lib/core/l10n.dart` bundle, and isolate all editor widgets/strings inside the deferred `/admin` chunk.
- **Decision:**
  1. **Domain wire format & helpers (`lib/domain/custom_content.dart`):** Added `BlockTypes.list = 'list'` (7 block types in `BlockTypes.all`), `ListStyles` (`ListStyles.bullet = 'bullet'` default, `ListStyles.numbered = 'numbered'`), `listBlockMaxItems = 20`, `listItemMax = 200`, `PageBlock.listSeparator = '\u001e'`, and `typedef PageListItem = ({String ar, String en})`. Inside the existing 7 `\u001f`-delimited slots, `type = 'list'`, `textAr` holds 1–20 items joined by `\u001e`, `textEn` holds `''` (when all English items are empty) or parallel items joined by `\u001e`, `account` holds `'bullet' | 'numbered' | ''`, and `url`/`instapay`/`wallet` are `''`. Added `PageBlock.list(...)` (strips `\u001f`/`\u001e`, trims), `listStyle`, `listItems` (tolerantly handles short `textEn` and skips blank Arabic items), and `isEmpty`. Unknown block types and malformed strings continue returning `null` from `PageBlock.fromStored` and are skipped by `CustomPage.fromMap` without exception.
  2. **AI assistant grounding (`lib/domain/assistant_context.dart`):** Updated `_customContent` to format non-empty `BlockTypes.list` blocks via `x.listItems` joined by `'; '` and prefixed with `'- '` within `_pageTextBudget = 2500`, without exposing raw `\u001e` separators.
  3. **Bounded Firestore rules (`firestore.rules`, `tool/rules_test/rules.test.mjs`):** Updated `validPageBlock(b)` to branch via `b.matches('list\\x1f[\\s\\S]*')` to `validListBlock(b)`, keeping all 6 legacy block types' regexes untouched. `validListBlock(b)` enforces 1–20 non-whitespace-start Arabic items (1–200 chars each), optional 0–20 English items (0–200 chars each), empty `url`/`instapay`/`wallet`, and `account` in `'' | 'bullet' | 'numbered'` in one bounded RE2 regex, passing 20 worst-case full `list` blocks within the 1,000-expression budget (`184` emulator checks).
  4. **Public UI (`lib/ui/pages/custom_page.dart`):** Added `_ListBlockView` inside `PageBlockView`, rendering vertical rows (`8px` gap) inside the centered `700px` column: `'bullet'` uses `'•'` wrapped in `ExcludeSemantics`; `'numbered'` uses `toArabicDigits('${i + 1}')` + `'.'` in Arabic RTL and `'${i + 1}.'` in English LTR; item text renders via `SelectableText(context.pick(item.ar.trim(), item.en.trim()))` with `pal.primary` marker and `pal.ink` body. Zero new keys added to `lib/core/l10n.dart`.
  5. **Deferred admin editor & validation (`lib/ui/admin/block_editors.dart`, `doc_editor.dart`, `admin_validators.dart`, `admin_strings.dart`):** Created `ListItemDraft` and `ListBlockEditor` in `block_editors.dart`, imported only by `doc_editor.dart` (isolated in `/admin`). Supports style switch («شكل القائمة»: «نقاط» / «مرقّمة»), up to 20 bilingual items («عناصر القائمة», auto-focusing the new Arabic item; seeding 1 item when switching an empty block to `list`), reorder («لأعلى» / «لأسفل»), delete («إزالة»), preserving hidden `initialEn` alongside its paired Arabic item when `englishEnabled: false`, `blockSnippetSummary` (first item + `(+N)` or `emptyBlockSnippet` «(فاضي)»), shared `validateListBlock` (`blockListEmpty`, `blockListItemRequired`, `blockListTooMany`, `blockListItemTooLong`) wired to `validateDocument` and `DocEditor._collectErrors` + `_focusErrorEntry` auto-expansion, live unsaved `PagePreviewScreen`, and `Duplicate` (`buildDuplicatePageDefaults`).
- **Consequences:** Custom pages gain structured bilingual bullet/numbered lists with zero public `l10n.dart` growth, untouched legacy block rules, and zero Firestore schema migrations (`0` extra reads/writes/listeners). `Details` block remains queued for Phase 4 PR 4B.

## ADR-080 (Phase 4 PR 4B — custom page collapsible details block) — `feat/p4-pr4b-details-block`

- **Status:** Accepted & implemented (20 Nov 2026)
- **Context:** Church custom pages need collapsible Q&A / details cards without bloating `main.dart.js` (`ExpansionTile` and public `l10n.dart` growth must be avoided), without breaking mixed-language cards when English translation is partial, and within Firestore's 1,000-expression per-write limit for 20 worst-case blocks.
- **Decision:**
  1. **Domain wire format & block-level language resolution (`lib/domain/custom_content.dart`):** Added `BlockTypes.details = 'details'` (8 block types in `BlockTypes.all`), `detailsSummaryMax = 200`, `detailsBodyMax = 3500`, and `typedef PageDetailsData = ({String summaryAr, String summaryEn, String bodyAr, String bodyEn})`. Reuses the 7 `\u001f`-delimited slots (`textAr = '$summaryAr\u001e$bodyAr'`, `textEn = ''` or `'$summaryEn\u001e$bodyEn'`, empty `url`/`account`/`instapay`/`wallet`). Added `PageBlock.details(...)`, `details`, `resolveDetails({required bool isAr})` (shows English only when `isAr == false` AND both `summaryEn` and `bodyEn` are non-empty; otherwise both summary and body fall back to Arabic so mixed-language cards never appear), and `isEmpty`.
  2. **AI assistant grounding (`lib/domain/assistant_context.dart`):** Updated `_customContent` to format `BlockTypes.details` via `x.details` as `'- $summary: $body'` (body clipped to 400 chars, no raw `\u001e`), staying within `_pageTextBudget = 2500`.
  3. **Bounded Firestore rules (`firestore.rules`, `tool/rules_test/rules.test.mjs`):** Updated `validPageBlock(b)` to dispatch `(list|details)\x1f[\s\S]*` via `b < 'l' ? validDetailsBlock(b) : <inlined list regex>`, leaving the 6 legacy regexes and `list` validation semantics untouched. Inlining `list` inside `validPageBlock(b)` eliminates the 20× helper-call expression overhead so all worst-case 20-block suites (`20` full AR+EN `details` blocks `setDoc`+`updateDoc`, `20` `list` blocks, and `20` legacy blocks) pass under 1,000 expressions (`185` emulator checks). `validDetailsBlock(b)` uses 500-char RE2 chunks (`([^\x1f\x1e]{500}){0,6}[^\x1f\x1e]{0,499}`) to respect RE2's 1,000-repeat quantifier cap with zero intermediate gaps (`186`-char regex pattern / `212`-char literal).
  4. **Lightweight public UI (`lib/ui/pages/custom_page.dart`):** Added `_DetailsBlockView` on `WarmPanel` + `ClipRRect` + `Material(type: MaterialType.transparency)` + `InkWell` + `Semantics(button: true, expanded: _expanded)` + `AnimatedSize` (reduced-motion aware, collapsed by default, `SelectableText` body, theme tokens only), avoiding `ExpansionTile` and adding `0` keys to `lib/core/l10n.dart`.
  5. **Deferred admin editor & validation (`lib/ui/admin/block_editors.dart`, `doc_editor.dart`, `admin_validators.dart`, `admin_strings.dart`):** Added `DetailsDraft` and `DetailsBlockEditor` («تفاصيل قابلة للفتح» / `opt_details`, `detailsHint`, `detailsSummaryArLabel`, `detailsSummaryEnLabel`, `detailsBodyArLabel`, `detailsBodyEnLabel`) isolated in `/admin`, preserving `initialSummaryEn`/`initialBodyEn` when `englishEnabled: false`; added `DetailsBlockIssue` & `validateDetailsBlock` (`blockDetailsSummaryRequired`, `blockDetailsSummaryTooLong`, `blockDetailsBodyRequired`, `blockDetailsBodyTooLong`) wired to `validateDocument`, `DocEditor._collectErrors` (formatted via `detailsErrorSummaryLabel`: «بلوك {n} (تفاصيل) — {field}»), `save()` + banner-tap `_focusErrorEntry` auto-expansion/scroll/focus, `blockSnippetSummary`, live `PagePreviewScreen`, and `Duplicate`.
- **Consequences:** Custom pages gain accessible, theme-aware collapsible details blocks with zero `l10n.dart` growth, zero mixed-language cards, `185` passing emulator rules checks, and deferred-only admin weight.

## ADR-081 (Admin UX polish — row visibility feedback, undo timer drift & notification draft field errors) — `fix/admin-ux-polish`

- **Status:** Accepted & implemented (23–24 Nov 2026)
- **Context:** Before running the live servant usability trial on `/admin`, three concrete UX trust bugs needed fixing strictly within admin UI/copy/local state (zero `firestore.rules`, schema, seed, or public `l10n.dart` changes): (1) inline row visibility eye toggles gave no save-in-flight feedback or double-tap lock across all four row builders, (2) deleting multiple items sequentially left earlier `PendingDelete` timers expiring while «تراجع عن الكل» stayed visible for 10 seconds, while the SnackBar overlapped `CollectionListScreen`'s FAB on `320 px / 200%` phones because it posted on `AdminDashboard`'s outer `ScaffoldMessenger`, and (3) `NotificationsAdminSection`'s scheduled-announcement draft form surfaced validation errors at the bottom banner instead of under the exact invalid field, and showed English inputs/preview even when `settings/features.englishEnabled` was `false`. Live preview QA (Muse) further exposed rapid 3-delete `undoAll` races / SnackBar queue fallback and FAB snapping into the vacated Undo button coordinates after close.
- **Decision:**
  1. **Row visibility spinner, lock & rollback (`lib/ui/admin/collection_list.dart`, `admin_strings.dart`, `doc_editor.dart`):** Kept the existing static «ظاهر / مخفي» `_Tag` and eye `IconButton` layout intact and unified all four row builders (`_tile`, `_categoryTile`, `_sectionPageRow`, `_entryRow`) behind `_splitActionRow` + `_visibilityButton`, composite `'${collection}:${id}'` in-flight write lock (burst taps during a write collapse to one toggle; deliberate taps after the write settles, e.g. ~0.6 s later on desktop, count as separate toggles), optimistic state with rollback + `saveFailed` feedback on write errors, `savingVisibility` («جارٍ الحفظ…»), and an opaque `48×48` `GestureDetector` outside `ListTile`'s `InkWell` so taps on or around the eye can never open `DocEditor` at any timing. Added `DocEditor.popMessenger` so `popOnSave` queues `savedMsg` on `CollectionListScreen`'s inner `ScaffoldMessenger`.
  2. **Atomic multi-delete undo-all, FAB clearance + cooldown & soft-delete refresh semantics (`lib/ui/admin/pending_delete.dart`, `collection_list.dart`):** Added monotonic `_PendingHold.seq` (newest extending hold wins; overwritten/cancelled `extendingHold.anchorTimer` always cancelled) and synchronous batch registration in `_deleteItem` with serialized per-doc `_inFlightDeleteWrites` + `_deleteGen` guards so rapid consecutive deletes and immediate «تراجع عن الكل» taps atomically undo the entire batch concurrently (`Future.wait`) with immediate optimistic `_restoringIds` UI restoration and zero fallback to a single-item undo bar. Multi-delete Undo `SnackBar` uses `persist: true` driven by `_undoSnackBarTimer` and updates text in place via `_undoBarState` (`ValueNotifier`) across 2 → 3+ deletes without `ScaffoldMessenger` queue churn (clearing prior queues on user-initiated deletes while preserving queued external bars on automatic expiry refreshes). Wrapped `CollectionListScreen`'s inner `Scaffold` in `ScaffoldMessenger(key: _messengerKey, ...)` with `_UndoClearFabLocation` elevating the `+` FAB **48 px** above an active Undo SnackBar and holding that elevation across swaps and for a **650 ms** post-close cooldown (`_fabCooldownTimer`, plus a transparent `undo-vacated-tap-shield` over the vacated SnackBar strip) so follow-up taps aimed at the vacated Undo button never land on the FAB or underlying rows (verified across desktop, 342 px, and 320 px / 200%, keeping `_listBottomPadding` clearing the last card's «حذف»). Confirmed intentional ADR-070 refresh semantics: clicking delete immediately writes soft-delete `deletedAt` (so refreshing at ~2 s keeps the item hidden while `dispose()` cancels timers with **0** `repo.delete` calls); permanent hard-delete runs only after 10 s or lazily via `purgeExpiredSoftDeletes` on subsequent admin opens.
  3. **Field-keyed notification validation & `englishEnabled` parity (`lib/ui/admin/admin_validators.dart`, `notifications_admin.dart`):** Extracted pure `validateScheduledNotificationFields(ScheduledNotification)` (delegating `validateScheduledNotification` with unchanged precedence), routed draft errors directly under each input (`titleAr`, `bodyAr`, `titleEn`, `bodyEn`, `when`, `targets`, `link`), added `ExpansibleController` auto-expand + `_revealAndScrollToFirstError` (using `SingleChildScrollView` + `Column` so off-screen keys stay mounted at `320 px / 200%`), hid `draft-english` and the English phone preview toggle when `englishEnabled` is `false` (auto-revealing only on legacy English errors), and kept server conflicts (`nm_errRowGone`, `nm_errAlreadySending`, `nm_errFull`) on `draft-error`.
  4. **Explicit scope cuts (deferred):** Deferred notification channel renaming until after servant usability observation, dropped the speculative `pages.blocks` «20 paragraphs» rewording, and split `/notifications` `DeferredLoadException` auto-reload + Sentry logging into a separate Sentry-verified follow-up.
- **Consequences:** Zero public bundle / `l10n.dart` impact, untouched `firestore.rules` and schemas, atomic multi-delete undo with zero FAB tap-through, documented soft-delete refresh semantics, and accessible error recovery in the announcement composer at `320 px / 200%`.

## Timeline

| When | PR / commit | What |
|---|---|---|
| 31 Oct 2026 | `6f4a0d8` Initial commit | Empty repo (Kerollosmm) |
| 31 Oct 2026 | **PR #1** `5eb9820` — "Church portal: Flutter + Firebase app, rules, seed, CI/CD" | The whole app: public pages, next-mass/season logic, assistant, contact form, Firestore rules, seed generator + seeder, CI, deploy (live + PR previews), Seed workflow (admin by email + set-password link), Codespaces. Review rounds: server-side contact throttle, hide assistant without App Check, safe workflow inputs, tolerant SA handling, firebase-tools CLI deploy, Node 24 actions, per-occurrence season windows, DST-correct seed instants, admin lookup retry, lang query sync, `<html lang>`, compact app bar for large text, map fallback, splash failure path; CI skip of the serviceusage probe. |
| 31 Oct 2026 | **PR #2** `c42837a` — "Content: replace sample data with verified church data" | Real name/address (Qebly)/coordinates/landline/socials/bishop/history/milestones, reconciled priests, saints, activities with links, Anba Abraam, real alerts; times stay sample with page notice; no invented doctors/phones; `--force` deletes retired ids; `docs/CONTENT_SOURCES.md`. Review: unconfirmed one-offs in assistant, partner orgs labelled, new unconfirmed priests not seeded. |
| 1 Nov 2026 | **PR #3** `fc0e0ad` — "Admin dashboard overhaul + per-section feature toggles" | `settings/features` (15 sections, home layout, hero, banner, theme), visible/order on items, responsive dashboard (overview, church info, every collection, search/filters, hide/show, drag reorder, validated forms, inbox, owner-only admins), rules for every write + emulator tests + CI job, seed `--fill-missing`/`--only` + known ids, README admin guide. Review: no flash of disabled content, live role, rules expression budget, stamps bound to request time/admin, clinic days 1–7, bannerLink format, changed-fields-only saves, reload banner. |
| 1 Nov 2026 | **PR #4** `6c52698` — docs/memory-bank | This memory bank + `AGENTS.md`, `CLAUDE.md`, `.github/copilot-instructions.md`. |
| 1 Nov 2026 | **PR #5** — "Optional images (Spark-friendly inline media)" | Optional `image` on priests/departed fathers, saints, milestones, activities, alerts, seasons; admin upload (client resize/compress → `media/{id}`), https URL or remove, alt text, preview; `ItemImage` (lazy, cached, fade-in, placeholder, tap to enlarge); `media` section toggle; `MediaRepository` + Storage stub + draft `storage.rules`; rules + emulator tests; ADR-017. |
| 1 Nov 2026 | **PR #6** — "Rebrand: church title, parish seal logo, new domain" | Full church title + short name everywhere (web title/OG/manifest/app/l10n/Android label), parish seal as logo/splash/favicons/PWA/Android icons (`tool/gen_branding.sh`), new Hosting site `maximos-domadios-church` as the live app with a 301 redirect from `asafra-church-portal.web.app`, OG/robots/sitemap on the new domain; ADR-018. |
| 1 Nov 2026 | **PR #7** `6a30772` — "PR 1: domain, AI grounding, resilience & security rules" | Review plan PR 1: `Season.replacesRegular`, upcoming special services, seasonal tie-breaks, assistant grounding, seed-fallback recovery, contact timeout UX, rules SEC-01–SEC-05, clinics section off in the seed. |
| 1 Nov 2026 | **PR #8** `bc934d3` — "PR 2: UX, WCAG 2.2 AA, navigation, admin & docs" (`fix/phase2-ux-a11y-admin`) | Review plan PR 2: `AppColors.goldText`, darker WhatsApp/Facebook fills, footer `white70`, theme presets everywhere (`primaryDarkOf`); 320 px / 200 % text fixes (`Pill`, `TitleWithBadge`, timeline `Wrap`, app-bar collapse, alert/next-mass headers); Back-to-Home arrow, 48 dp targets; two-way `?lang=` sync (BUG-07); `departedDate` (BUG-08), alert link gating (BUG-09), BiDi secondary times (BUG-10), "Today" badge (FR-E-03), map `hl` (BUG-16), `runSpacing` (BUG-15); live regions, labelled buttons/switch, reduced-motion skeleton, Move up/down (2.5.7); admin: no scroll reset on save (BUG-12), departed order base 1000 + keep media on timeout (BUG-13), re-subscribe on backend change (BUG-18), Open on site; `test/accessibility_test.dart`. |
| 2 Nov 2026 | **PR #9** `ad621cf` — "PR 3: compliance, SEO, deferred bundles & locale storage" (`feat/phase3-compliance-seo-perf`) | Review plan PR 3: PDPL privacy notice + required consent checkbox (`ContactField.consent`, FR-CT-06); static canonical + verified `Church` JSON-LD in `web/index.html` (ADR-019); `/admin` and `/ask` as deferred chunks via `DeferredLoader` (`/ask` fetched only when the assistant is on — `AssistantGate`); language choice saved in `localStorage` (`LanguageStore`, `?lang=` → saved → Arabic); `test/phase3_test.dart`. |
| 2 Nov 2026 | **PR #10** — "PR #10: post-audit polish" (`fix/pr10-post-audit-polish`) | Assistant header uses the Cairo date/weekday; dated liturgies (even with a weekday) are grounded only as current one-off services (`isDatedLiturgyCurrent`); admin chip contrast, narrow reflow, tooltips, `didUpdateWidget` re-binding on Features/Messages/Admins, stamped `setAdmin`; per-route canonical + `noindex` (`setDocumentRouteMeta`, amends ADR-019), URL fragments kept by `?lang=` sync, `/clinics` commented out of the sitemap; `validFeatures` on `keysAllowed` + `optUrlOrPath`, `storage.rules` contentType guard, `deploy-rules` needs `build`. |

| 2 Nov 2026 | **PR #11** — "Domain models, security rules, seed & AI grounding" (`feat/pr11-domain-rules-seed`) | Customization plan PR #11: `ItemDetails`/`CustomField` on the 7 detail collections, cover `image` on meetings/clinics/facilities, gallery-aware media orphan helpers, prefix-aware `sectionsForPath`/`routeEnabled`, `PageCustom` `pageHeaders` + `FooterConfig` `footer`; budget-aware, change-gated rules (ADR-020) + 14 emulator tests; seed maps; assistant grounding for milestones and detail pages. |

| 2 Nov 2026 | **PR #12** — "Admin customization studio" (`feat/pr12-admin-customization-studio`) | Customization plan PR #12: `FieldGroup` + `FieldType.imageList`; detail / photos / contacts groups on the 7 collections (cover image now on meetings/clinics/facilities, BR-11 warning on meetings' photos); gallery upload / link / alt / reorder / remove (≤ 8) with orphan clean-up; split saves (`splitSavePayload`, `featuresSaveWrites`) and `mergeFields`; Page headers + Footer cards; detail badge and item link on list rows; `ObjectKey(_stream)` on lists, messages, admins; 320 px / 200 % reflow (row actions, messages, admins, dropdowns); emulator tests of the editors' write sequences. Review fixes: extra-field rows accept a title in either language (`rowRequireAnyOf`), orphan clean-up measured from the save's first attempt (`_saveBaseline`). |

| 2 Nov 2026 | **PR #13** — "Public clickable detail pages, custom headers & upgraded footer" (`feat/pr13-public-detail-pages`) | Customization plan PR #13 (final): 7 detail sub-routes + `ItemDetailPage` (lazy zoomable cover/gallery, long text, custom-field cards, contact & social actions, dual priest gating, per-item canonical/noindex); parent-aware phone Back arrow; Details links / card tap on the 7 list cards, item contact/social switches on card buttons, optional images on meeting/clinic/facility cards; `CustomizablePageHeader` + `PageIntro` on the 8 customizable pages; FR-G-04 footer (phones, social icons, quick-link switch, note); `test/detail_pages_test.dart`. |

| 2 Nov 2026 | **PR #14** — "Detail pages that actually open" (`feat/pr14-detail-pages-default-on`) | Opt-out detail pages (missing `detailsEnabled` = on) so every card opens its page; labelled key-facts card, Google Calendar link (weekly RRULE, Cairo zone), directions, copy-link share, "More in this section", hero cover; admin switch on by default with hint, phone rows move the open-page icon under the subtitle; home directory card "Learn more" wraps at 320 px / 200 %; ADR-021; `test/detail_ux_test.dart` + PR #14 group in `test/detail_pages_test.dart`. |
| 3 Nov 2026 | **PR #15** — "Golden hour identity, image display styles, seamless hero video, new parish seal" (`design/coptic-identity`, squash-merged as `a97987c`) | Poster identity (ADR-022 revised): Lalezar + Aref Ruqaa, maroon `#6E1C1C`, ribbons, halos, Gemini art, hero motion + video behind `heroMotion`; image display styles avatar/card/banner (ADR-023) with rules + emulator tests; layout pass (1/2/3-column grid, 1200 max width, `Space` tokens, collapsing optional fields). Final round: seamless hero (full-bleed feathered layers, mirrored haze strip, radial title glow, transparent bottom dissolve), hero video trimmed to 3–10 s with a crossfaded loop, portrait crop on phones, poster crossfade (native `<video>` on web); new parish seal + regenerated icons/splash (ADR-018 amendment); painted saints served at `/art/*.webp`; `test/golden_hour_test.dart`, `test/image_style_layout_test.dart`. |
| 3 Nov 2026 | **PR #16** — "Daily Bible verse on the home screen" (`feat/daily-verse`) | 366 public-domain Arabic Van Dyck verses bundled from eBible.org (`tool/gen_daily_verses.py`, SHA-pinned), rotation by the Africa/Cairo day of year (changes at Cairo midnight), golden-hour `DailyVerseCard` under the hero with «reference», admin on/off (`sections.dailyVerse`) + daily/fixed verse (`settings/features.dailyVerse`), rules + emulator tests, seed regenerated, ADR-024, `test/daily_verse_test.dart`. |

| 3 Nov 2026 | **PR #17** — "Occasion themes, YouTube hero video library, verse of the day in the hero" (`feat/occasion-themes`; PR #16 was squash-merged as `6759f0d`) | ADR-025/026 + ADR-024 amendment: full-palette themes (Golden hour default, dark Holy Week, festive Resurrection, Nativity, Epiphany, fasts, Marian, 4 accent presets), `context.pal` everywhere public, contrast model + auto-correction + rendered-text contrast walk, Cairo-date schedule + Coptic Easter, admin theme / colour / video editors, YouTube hero (IFrame player on web, `youtube_player_iframe` on mobile) with clip fallback, hero shows the verse of the day (card removed), rules + emulator groups. |

| 3 Nov 2026 | **PR #18** — "Custom categories & pages, contact categories with bookings and anonymous messages" (`feat/categories-pages-contact`; PR #17 was squash-merged as `55e2a92`) | ADR-027/028: `categories` / `entries` / `pages` collections with `/section/<slug>` and `/page/<slug>`, menu entries, block editor (heading, paragraph, image, button, link, donation info), link picker for notices; `settings/contact` types (general, hall booking with occasions + date + phone, complaint, suggestion) with anonymous sending; inbox boxes, booking status and notes; rules + emulator groups; contrast walk over the new pages on every preset. |
| 3 Nov 2026 | **PR #19** — "Assistant on web + Android: reCAPTCHA Enterprise / Play Integrity App Check, Gemini 3.1 Flash-Lite, church-only scope, admin settings" (`feat/assistant-ai-logic`; PR #18 was squash-merged as `37a58d5`) | ADR-029: `selectAppCheckPlan` (Enterprise on web, Play Integrity on Android, debug providers in debug), `INTERNET` permission for release APKs, default model `gemini-3.1-flash-lite` (Gemma not offered by AI Logic cloud), admin-editable model with fallback, fixed scope + `[[OUT_OF_SCOPE]]` refusal swap, grounding of contact types / custom sections / custom pages, per-visit limits, `/admin` → AI assistant (`settings/assistant`, rules `validAssistant`); contact categories get stable never-reused ids (ADR-028 caveat fixed); `test/assistant_test.dart` + emulator groups. |
| 3 Nov 2026 | **PR #20** — "Assistant: ground the first question on live data (mass times & all sections), App Check warm-up, one retry" (`fix/assistant-grounding-load`; PR #19 was squash-merged as `d2d1ee2`) | Root cause: Riverpod 3 pauses unlistened providers, and `/ask` only `ref.read` the content providers, so on a direct visit the content never arrived and the prompt had empty sections. Fix: `_watchGrounding()` watches every grounding provider (section-gated for milestones / contact / custom); `AssistantModel.warmUp()` pre-mints the App Check token; one automatic retry of a failed / empty model call, not for quota / rate-limit / bad-request errors (`isRetryableAssistantError`, CodeRabbit). Widget tests assert the first prompt holds the mass schedule, meetings, activities, services, priests, saints, milestones, contacts, clinics, custom sections and custom pages (donations), plus the contact form heading; the individual contact types are asserted by the prompt-builder unit tests. |
| 3 Nov 2026 | **PR #21** — "Assistant: safe Markdown, confident data answers, St-Takla-only faith source, 3 questions / device / day, no default chips" (`fix/assistant-markdown`; PR #20 was squash-merged as `8dd2680`) | ADR-030/031: `SafeMarkdown` renderer (no literal asterisks, safe links only, RTL by content, selection kept); prompt rewrite (no disclaimers on data answers, `mentionUnconfirmed` switch default off, faith questions outside the data → `[[SOURCE_SEARCH]]` → faith reply + `site:st-takla.org` search + `/contact`, "not listed → /contact", simple Markdown only); `perDay` device limit (shared_preferences), `showSuggestions` default off, `sourceDomains`, `faithReplyAr/En`; `validAssistant` + emulator cases; `test/safe_markdown_test.dart`, `test/assistant_test.dart`. |
| 3 Nov 2026 | **PR #22** — "Hero: no address pill by default, verse of the day without the panel" (`fix/hero-verse-address`; PR #21 was squash-merged as `79c7d9c`) | ADR-032: hero ribbon = admin subtitle, or the address only with the new `heroShowAddress` admin switch (default off; rules + emulator test); `HeroVerse` without `WarmPanel`, old fixed-verse typography on a 0.88 text scrim; `verseGrounds` in the palette contrast checks for every preset incl. Holy Week; widget tests (no panel, no address by default, switch on, subtitle wins). |
| 3 Nov 2026 | **PR #23** — "Custom sections, cold deep links and contact types: wait for live data; admin menu icons" (`fix/custom-content-loading`; PR #22 was squash-merged as `a29beaa`) | ADR-033: `settleFirst` + `fallbackDelay` for categories / entries / pages (no premature «غير متاحة», no endless placeholders), `confirms` for the settings docs (admin contact types reach `/contact`), re-keyed contact dropdown, fingerprinted icon fonts (`tool/fingerprint_icon_fonts.py` in ci/deploy), admin nav `Material` + consistent selected colours, assistant icon `smart_toy_outlined`; `test/live_loading_test.dart`. |

| 3 Nov 2026 | **PR #24** — "Sentry error tracking (web + Android), privacy first, admin switch" (`feat/sentry-error-tracking`; PR #23 was squash-merged as `93db6c7`) | ADR-034: `sentry_flutter` 10.3.0, `ErrorReporting.run` around start-up, DSN define / public default, environments `production` / `preview` / `ci` / `debug`, release `church-portal@version+sha7`, `scrubEvent` / `scrubBreadcrumb` / JS gate, captures in `guardSeeded`, assistant (`AssistantFailure`, redacted) and contact submit, `settings/features.errorReporting` switch (rules + emulator test + seed), owner-only Send test error; `test/error_reporting_test.dart`. |
| 4 Nov 2026 | **PR #26** — "App bar: no Clinics shortcut (owner request)" (`fix/appbar-no-clinics`; PR #24 was squash-merged as `d60261d`) | Owner request: the public app bar never shows the Clinics (`local_hospital_rounded`) action, at any width or section state; **Mass times** is the only highlight button. It used the same `sections.clinics` switch (`routeEnabled('/clinics')`, phones only) — live `sections.clinics` was `true` when checked. Clinics stay in the drawer / Services menu, Home directory and footer quick links; route, page, admin unchanged. `test/feature_gate_test.dart` group guards the bar. |

| 4 Nov 2026 | **PR #25** — "Docs: memory bank up to date + Arabic feature documentation" (`docs/feature-documentation`; PR #26 was squash-merged as `8886d08` first and merged into this branch) | ADR-035: memory bank re-checked against `d60261d` (assistant limits / suggestions / unconfirmed flags in `05-firebase.md`, clinics placeholders deleted 3 Nov + section off 4 Nov, create-only seeding re-creates deleted docs, bundled fonts, Sentry account facts, open tasks); new `documentation/` (Arabic): index, architecture, one file per feature, operations; README / AGENTS / CLAUDE link it with the same-PR rule. **ADR-036:** YouTube hero video library removed (admin card, `hero_video.dart`, `hero_youtube*.dart`, `youtube_player_iframe`; legacy `heroVideos` kept in rules, live data untouched). |
| 4 Nov 2026 | **PR #29** — "PageSpeed: same hero, CSS ambient layer on web, lazy App Check, static first paint, crawler files" (`perf/pagespeed-green`; PR #27 was squash-merged as `b7e5ed2`, PR #28 closed unmerged) | ADR-037: hero haze + ray shimmer as a CSS-animated DOM layer on web (`hero_ambient*.dart`, `HeroAmbientSpec`), App Check activated on the assistant's first use (`ensureAppCheckActivated`), static hero poster + church name splash, `Intl.v8BreakIterator` → `Intl.Segmenter` shim, seal 178 → 27 KB, Hosting regex rewrites (real 404s for missing files, dotted slugs / ids still load) + COOP, `web/llms.txt`, `--source-maps`; `test/pagespeed_test.dart`. |

| 4 Nov 2026 | **PR #30** — "Footer bundled-data note, sitemap from Firestore, loading screen until real content" (`fix/footer-sitemap-loading`; PR #29 was squash-merged as `5a6a44c`) | ADR-038: `SeedGate.markSeeded` / `whenSeeded` (the `settings/church` listener proves seeding for every stream; empty collections / missing optional docs no longer strand the footer note), `sitemap.xml` generated read-only from Firestore in `deploy.yml` (`tool/export_public_content.js`, `tool/gen_sitemap.dart`, `lib/domain/sitemap.dart`, static fallback), loading screen kept until `app-content-ready` (9 s cap), hero video / CSS motion started at page idle; `test/sitemap_test.dart`, `test/content_ready_test.dart`, new groups in `content_guard_test.dart` / `pagespeed_test.dart`. Second commit (live-check follow-ups): footer hides «العيادات» until the switches load, live query started before the seeding check + custom fallback delay counted from the subscription (missing custom / detail pages settle in ≤ ~13 s instead of 15–24 s), English image alts and Latin-only times in English, `test/live_check_followups_test.dart`; CodeRabbit fixes to `tool/build_sitemap.sh` and the docs. |

| 4 Nov 2026 | **PR #31** — "Coptic calendar, top event of the day, live banner" (`feat/coptic-calendar-today-live`, on `905cd04` = PR #30 + the owner's roadmap doc) | ADR-039 / ADR-040: `coptic_calendar.dart`, `sun.dart`, `coptic_feasts.dart`, `today.dart`, `synaxarium_source.dart`, `today_widgets.dart` (strip, live banner, top event card), liturgical-day verse and eve labels, /admin «اليوم والبث المباشر», `synaxarium.yml` + `tool/fetch_synaxarium.js` + `tool/publish_hosting_file.js`, footer note debounce (`SteadySeedNote`), time-zone labels removed from the UI; tests `coptic_calendar_test.dart`, `today_widgets_test.dart`, rules group. |

| 4 Nov 2026 | **PR #32** — "Programme details: speaker, topic, choir, venue, audience, Drive PDF link" (`feat/programme-fields`) | ADR-041: `program.dart` (`ProgramInfo`, `ProgramOptions`), `parallelServices`, `ProgramDetails` widget, audience chips on the seasonal schedule, meeting detail facts, admin programme group + «إعدادات المواسم» (venues / audiences), rules `programKeys` / `validProgram` / `validProgramOptions`; `test/program_test.dart`, rules group. |
| 4 Nov 2026 | **PR #33** — "Season presets, season verses, assistant season limit, hero v2" (`feat/season-presets`) | ADR-042: `season_preset.dart` + /admin «تجهيز الموسم» (apply / restore in one transaction, auto-revert at the season end without a write), `season_verses.dart` + «آيات المواسم» in «إعدادات المواسم», assistant `perDaySeason` / section-aware topics / current season in the prompt, `weddingBookingOff`, hero v2 9 s loops + posters, `AdminBackend.saveDocs` / `saveDocsFresh`; `test/season_preset_test.dart`, rules group. |
| 5 Nov 2026 | **PR #38** — "Simulation fixes: season services on the next-service card, programme while running, top event from tonight's programme, assistant grounding" (`fix/season-programme-sim-bugs`) | ADR-045: next-service card counts every active season's service (additive revivals too) and titles non-mass services «الصلاة القادمة»; «يُقام الآن» keeps the programme; top event falls back to today's / tonight's programme service (`topEventServices`, default on) and day events get their own labelled PDF (`attachmentUrl` / labels); assistant grounds speaker / topic / choir / PDF, church events, the live link and says wedding bookings are paused; seed `sample` templates never mix into a season with real services (both season types; additive: overlap per day); `perMinute` hint; rules: `topEventServices`, day-event regex tail. +0 reads / listeners. |
| 5 Nov 2026 | **PR #37** — "Occasion sub-themes follow the season; no violet; Holy Week fixes" (`fix/occasion-themes-holy-week`) | ADR-043: Holy Week charcoal / ashen silver / crimson, fasts ash / stone / oxblood, legacy `purple` → oxblood (hidden), every widget on palette roles + scene accents and the Material scheme filled from the palette (test bans hard-coded colours), theme follows the active season (`occasions.followSeason` + `seasonThemes`; admin range > season > Easter > selected), preset item «ثيم الموسم» + `startsAt`, season keys epiphany / marian / fast, Holy Week sim fixes B1–B5 (B4 per day) + `kids` alias, rules budget restructure (joined-regex slot check), +1 seasons listener app-wide while following the season. |
| 5 Nov 2026 | **PR #36** — "Admin: reset the settings form when switching between Today and Season settings" (`seer/fix/admin-season-settings-switch-crash`, opened by Sentry Seer; PR #37 was squash-merged as `644ce8c` and merged into this branch) | Bug fix for Sentry CHURCH-PORTAL-9: both menu entries edit `settings/features` with different fields; the dashboard reused one unkeyed `ChurchInfoScreen` and `didUpdateWidget` compared only `doc.path`, so «إعدادات المواسم» read Today's `DocEditor` state and crashed on `_rows['venues']!`. Fix: per-section `ValueKey`s + rebuild when the `DocDef` changes. Regression tests: screen-level swap and a dashboard navigation test (both fail on `main` without the fix). No data, rules or listener change; no ADR (bug fix). |
| 5 Nov 2026 | **PR #35** — "Liturgical web loading screen, top utility bar with live badge, app shell cleanup" (`feat/redesign-splash-top-bar`; PR #37 (`644ce8c`) and PR #36 (`98dc546`) were squash-merged and merged into this branch) | ADR-044 (renumbered from ADR-043): cream loading screen with the app's 27 KB seal, Lalezar name and a composited gold track (`web/index.html`); `TopUtilityBar` (alias `CopticDateStrip`) above the app bar on the palette's title band with the Coptic date and a `live`-coloured badge (`topBarLiveBadge`), grows with text; seal tab offset by the bar height; while live Home shows only the red banner and other pages the tappable badge (admin switch `liveBadgeHideOnHome`, default on); merge fixes: palette roles instead of hard-coded colours, `HaloText` back to 2.5 px, synaxarium live-URL fallback removed (no CORS on live); tests `pagespeed_test.dart`, `today_widgets_test.dart`. Not merged until the owner approves the visuals. |
| 5 Nov 2026 | **PR #39** — "Live user test fixes" (`fix/live-test-findings`) | ADR-046: top event only on the stored `settings/features` (`featuresLiveProvider`, no seed flash); boot script in `web/index.html` sets the English title / `lang` and drops FlutterFire's saved reCAPTCHA provider (App Check on /ask only again); `accent_about` «كنيستنا»; sample badges / banner / «times pending» removed from the public UI (`sample` kept in data and admin); `fetch_synaxarium.js` computes a missing Coptic date; pope-visit images as Hosting WebP files. +0 reads / listeners / writes. |

| 5 Nov 2026 | **PR #40** — "English verse of the day" (`feat/verse-english`) | ADR-047: `Verse.textEn` + `display(english:)` (English text LTR, else Arabic with the Arabic reference); `gen_daily_verses.py` adds the public-domain WEB British Edition (SHA-pinned) for the same 366 verses; optional `textEn` / `refEn` for the fixed verse and a `␟textEn␟refEn` tail for season verses in `settings/features` (`encodedOptionalTail`); rules `validDailyVerse` / `validSeasonVerses`. +0 reads / listeners. |
| 5 Nov 2026 | **Docs PR** — "English documentation suite & README overhaul" (`docs/english-readme-and-documentation`) | ADR-048: English documentation suite (`documentation/en/README.md`, `architecture.md`, `operations.md`, `features.md`), modernized root `README.md` with tech stack badges, framework icons, and architecture diagrams; cross-references in `documentation/README.md`, `AGENTS.md`, and `docs/memory-bank/00-README.md`. |
| 5 Nov 2026 | **PR #42** — "Season card timing" (`fix/season-card-timing`) | ADR-049: «يُقام الآن» names the services running now in other halls (`runningNow`, `alsoRunning`); overnight services audited and pinned (Easter night, Kiahk, Apocalypse, DST), parallel services compared across midnight (`occurrencesAround`), assistant says an overnight service ends the next morning; /mass-schedule seasonal switch from palette roles at ≥ 3:1 in every theme; additive day-to-night handover tested minute by minute; admin time / date pickers (12-hour AM/PM picker with a 12-hour reading, stored 24-hour `HH:mm`, `YYYY-MM-DD`, stored types unchanged). +0 reads. |
| 5 Nov 2026 | **Docs PR** — "README screenshots" (`docs/readme-screenshots`) | Docs only, no ADR: `screens/` now holds 4 shots: Home, Mass schedule and Ask (live site, Arabic, 390 px @2x) plus the admin dashboard overview (1280 px, real `AdminDashboard` rendered from the local Firestore-emulator export, no live sign-in); the 8 broken desktop shots from PR #41 removed; README "Visual Showcase" is one row of public shots plus an "Admin dashboard" shot. No code change. |
| 5 Nov 2026 | **PR #45** — "Seasons v2 fixes A: season schedule overlap" (`fix/season-schedule-overlap`) | ADR-050: additive seasons hide only overlapping regular masses, `liturgies.replacesDay` (admin checkbox) for a feast liturgy; samples (dated too) give way once their season has real services, never supersede / outrank a real service of any season, real before sample; `regularSupersededOn` → /mass-schedule «لا يُقام اليوم» + prompt "Services today and tomorrow" and computed season labels; now box «حتى …»; seed placeholder text stripped on read and from the seed; `web/media/milestones/pope-visit-gallery5.webp` (live field change prepared, not applied); hero season tint (`heroSeasonTint`); «،» kept. +0 reads. |
| 6 Nov 2026 | **PR #44** — "Season keys, exceptional quota, church calendar in the assistant" (`feat/season-keys-assistant`) | ADR-051: season keys `apostles`, `nayrouz` (+ the Cross), `kiahk`, `great_lent` (`SeasonKeys.all` = rules `seasonKeyList()`; fasting / festive palettes); `settings/assistant.exceptionalSeasons` chips (default + Great Lent, Kiahk, Marian); prompt «Church calendar» line (Coptic date + feast, loaded Katameros only); Arabic digits in the limit message; /ask greeting and chips skip hidden sections; preset live end = tonight's last service + 30 min (editable); `seasons.replaceDates` feast-night override (date chips); fast presets untick weddings; Holy Week day names in the top bar; EN pages use `liveLabelEn` or a generic label. +0 visitor reads / listeners. |
| 6 Nov 2026 | **PR #46** — "Church milestones on the About page" (`feat/about-milestones`) | ADR-052: shared `MilestoneCard` (`lib/ui/widgets/milestone_card.dart`) for Home «قصتنا» and a new «محطات الكنيسة» section on `/about` after the history & altars; `settings/features.aboutMilestones` (default on) with an indented admin switch under the milestones section; milestone detail Back → About while listed there; rules key + bool check. +0 writes / new listeners; direct /about landing opens the existing milestones listener. |
| 6 Nov 2026 | **PR #47** — "Season replace window, cross-season samples in lists, later parallel line" (`fix/season-replace-window`) | ADR-053: a full-override season with exact dates replaces every regular service in its window, also on days without its own service (Good Friday no longer shows the weekly Divine Liturgy; holds with the seed samples deleted); season lists / prompt weekly list drop a sample hidden behind another active season's real service on every matching weekday; next-service card names a later parallel service with its time («وبعدها ٠٧:٠٠ ص: …»); switch subtitle mentions fasts. +0 reads / writes / listeners. |
| 6 Nov 2026 | **PR #48** — "Season lists polish" (`fix/season-lists-polish`) | ADR-054: a listed undated sample states the days another season's real service replaces it («لا يُقام ٢٣ يونيو», prompt "(not on …: replaced by …)"); seasons ended before today leave /mass-schedule and the prompt; «بعد يومين» / «بعد ١١ يومًا»; preset dialog warns when a season replaces the weekly schedule for more than 3 days (defaults unchanged); the next card never repeats a service named in the «يُقام الآن» box; balanced season chip. +0 reads / writes / listeners. |
| 6 Nov 2026 | **PR #49** — "Seasonal list empty state" (`fix/season-empty-state`) | ADR-055: /mass-schedule seasonal view with no season in effect shows «لا توجد مواسم حالية» / "No current seasons" and, when an enabled season starts later, «الموسم القادم: صوم الميلاد — يبدأ ٢٥ نوفمبر» (`nextUpcomingSeason`, `EmptyState.detail`); fixed i18n strings (not admin-configurable). +0 reads / writes / listeners. |
| 6 Nov 2026 | **Phase 2 plans** (`docs/phase2-plans`, docs only) | ADR-056: `docs/plans/phase2/` — README (architecture, data contract, cost, decisions; revised 6 Nov 19:31–19:35: scheduled-only sender, event pushes, «ذكّرني» reminders, local verse + Katameros, keep-alive; owner decisions 19:57: APKs on a separate public releases repo, Katameros Arabic text + English refs only), HANDOFF (workflow, stacked chain, merge procedure), STATUS (checklists), PR A–E plans, LAUNCH-AND-OPERATIONS (consoles, keystore, user guidance, privacy, device tests, rollback, monitoring, runbook, launch day). No code. |
| 7 Nov 2026 | **PR A** — "Install banner, sideload guide, notification preferences & reminders foundation" (`feat/p2a-install-prefs`) | ADR-057: `InstallBanner` (Android APK / PWA, iOS sheet), `ApkInstallGuide` 5-step modal, `/notifications` preferences page with channel-owner model, `RemindMeButton` + «تذكيراتي» list, `ReminderStore`, admin «التطبيق والإشعارات», rules for 18 new fields on `settings/features`. +0 Firestore reads / writes for visitors. |
| 7 Nov 2026 | **PR B** — "Android APK, local notifications, Katameros readings, OEM battery diagnostics, in-app update" (`feat/p2b-android-local-notifications`) | ADR-058: Split APKs (arm64 + arm32) with R8 minification and core library desugaring; rolling 9-day local notification planner with exact alarms and replenishment worker; Katameros pipeline (`tool/fetch_readings.js`, `/readings/<date>`); OEM battery guide & diagnostics (`/notifications/battery`); in-app updater (Range resume, SHA-256 verification, FileProvider install); Android shell (PopScope double-back exit, SharedPreferences language store, Assistant web redirect). +0 Firestore reads/writes. |
| 8 Nov 2026 | **fix/mobile-chrome-perf** — "Mobile APK scroll performance, cream launch screen, single back arrow" (`fix/mobile-chrome-perf`) | ADR-062: `heroAmbientLoopAllowed` halts continuous ambient canvas repaints on Android APK (`INV-PERF-01`) while keeping hardware-decoded hero video; native launch screen `#FBF3E4` cream across API 21–34+ (`INV-SPLASH-01`); single back arrow on mobile viewports (`INV-NAV-01`, `INV-NAV-02`); `ItemDetailPage` `_BackLink` guarded by `shellIsWide(context)`; `NotificationHealthPage` adopts `PageBody` + `PageHeader` with dedicated deferred string table `notificationHealthStrings`; `parentRouteOf('/notifications/battery')` routes to `/notifications`. +0 Firestore reads/writes/rules. |
| 8 Nov 2026 | **PR C** — "Admin notification manager, Cloudflare Worker FCM sender & deep links" (`feat/p2c-notification-manager`) | ADR-059: 6 notification types with templates and times in `/admin`; scheduled pushes manager (CRUD ≤ 20 rows, non-sending deletable, retry clone); `reminderSources` gating; persistent 8-char `DayEvent.id` with NFC SHA-1 fallback; Cloudflare Worker cron-only FCM sender (`*/15 * * * *`, Spark-safe ~197 reads/day) + Node 22 fallback; Android FCM background handler, 100-nid ring buffer, `event:X` slot sharing, safe deep links. |
| 9 Nov 2026 | **PR D** — "Web push, installed iPhone PWA & web reminder planner" (`feat/p2d-web-push`) | ADR-060: Zero-overhead Web Push for Safari iOS 16.4+ installed PWA and desktop/Android browsers; RFC 5545 `.ics` and Google Calendar export; Cloudflare Worker 3-cron pipeline (queue drain, reminder planner, condition FCM sender) with L2 KV token cache; additive Firestore rules for `push_queue`, `meta/push_rate`, `meta/push_topics`, `meta/push_plan`; plain vanilla SW with quiet hours and 30-item inbox; deferred `WebPushRepository` with HTTP Date sync; admin web push health cards. |

| 9 Nov 2026 | **PR E** — "Phase 2 responsive polish, OpenType font retention & deferred bundle guard" (`fix/p2e-responsive-size`) | ADR-061: AppShell < 360 px space recovery (54 dp seal tab, drawer language toggle on subpages, >= 130 dp title width, >= 6 dp seal clearance); landscape < 420 px banner/bar suppression; ReadingsPage dynamic intrinsic header & clamped reader scaling (0.85..2.5x); modal sheets soft-keyboard viewInsets padding; full OpenType font retention (pyftsubset dropped to protect GSUB/GPOS Arabic ligatures & tashkeel); 8 deferred modules verified isolated with 0 leaks in main.dart.js.map; tool/check_web_bundle.mjs in ci.yml (main.dart.js raw 5,048,032 B, gzip 1,374,520 B <= 1,396,031 B ceiling, 22 part chunks) + informational lighthouse audit in deploy.yml. +0 Firestore reads/writes/rules. |

| 11 Nov 2026 | **feat/cf-worker-readings-sync** — "Migrate Katameros & Synaxarium daily ingestion to Cloudflare Worker" (`feat/cf-worker-readings-sync`) | ADR-063: Migrated daily Coptic lectionary readings and Synaxarium commemoration synchronization from scheduled GitHub Actions (`synaxarium.yml`, `keepalive.yml`) into Cloudflare Worker (`church-portal-push-sender`) via Cron 4 (`0 16 * * *`, 18:00 Cairo liturgical rollover). Pure Web-standard module (`tool/readings_syncer.js`) with zero Node dependencies; dual-persistence to Firestore REST `readings/<YYYY-MM-DD>` via OAuth2 service account bearer token and `PUSH_KV` cache (`reading:<YYYY-MM-DD>`, 7-day TTL); idempotency check skipping duplicate writes; unit tests `tool/readings_syncer.test.mjs`. +0 new collections / +0 client changes. |

| 12 Nov 2026 | **fix/mobile-perf-appbar-cleanup** — "Mobile performance optimization, AppBar header cleanup & notification stream" (`fix/mobile-perf-appbar-cleanup`) | ADR-064: `appBarLanguageToggle` omitted on mobile viewports (< 600 px) to reclaim ~54 dp horizontal space for church short title (`INV-APPBAR-01`); `INV-PERF-01` expanded to silence continuous tickers (`HeroStage` 60s, `_PulseDot` 1100ms, `SkeletonBox` 900ms), Ken Burns zoom, and `HeroAmbientLayer` DOM views on mobile platforms/viewports (< 600 px), and bypass `Reveal` `saveLayer` opacity costs; `/notifications` streamlined by removing persistent OEM battery card with reactive native permission prompting on toggle. +0 Firestore reads/writes/rules. |

| 12 Nov 2026 | **feat/web-push-permission-prompt** — "Explicit Web Push permission prompt, topic queuing & mobile browser guidance" (`feat/web-push-permission-prompt`) | ADR-065: Explicit user-gesture Web Push permission prompt card (`permission == 'default'`); zero permission requests on page load; switch-level reactive permission handshake triggering Web Push registration and immediate topic synchronization to Firestore `push_queue` via `WebPushRepository`; comprehensive in-app browser detection (Telegram, WhatsApp, Facebook, Instagram, TikTok, Android `; wv`) with one-tap «نسخ الرابط للمتصفح» clipboard action; iOS Safari 3-step home screen installation guide transitioning seamlessly to permission card upon standalone launch (`isStandalone == true`); denied permission guide with browser site settings instructions and re-check button. +0 Firestore rules / +0 new collections. |

| 13 Nov 2026 | **chore/apk-v1.0.1** — "Prepare Android release 1.0.1" | `pubspec.yaml` `1.0.0+1` → `1.0.1+2` (build rises so the in-app updater offers it). `android/app/build.gradle.kts` still takes `versionName` / `versionCode` from Flutter. Arabic notes in `android/RELEASE_NOTES.md` cover, since tag `apk-v1.0.0`: clearer church name with language in the drawer (ADR-064), smoother home scrolling, notification permission when a type is turned on, and the evening Katameros / Synaxarium refresh (ADR-063). Web-only push onboarding is omitted. Tag `apk-v1.0.1` is not created here. |
| 13 Nov 2026 | **fix/cross-platform-notifications (ADR-067)** — "Cross-platform notifications recovery, native PushEnvIo, cold-start deep links & Web Push SW isolation" | ADR-067: Added `lib/core/push_env_io.dart` (`PushEnvIo`) for Android/iOS/macOS (excluding Linux from scheduled notifications); iOS 64-item `capPlanForPlatform` cap + resume replenishment; wired cross-platform `LocalNotifier` permissions & cold-start launch payloads; pure-Dart `notificationRouteFromPayload` + `AppShell` pending route drain & initial/reactive Web Push sync; background-isolate FCM init + Darwin notification details without overwriting main-isolate handlers or duplicating iOS foreground banners; isolated `FIREBASE_MESSAGING_SW_SCOPE` in `web/push_client.js` with `test()` SW fallback, SW `skipWaiting`/`clients.claim`, plural `'reminders'` quiet-hours bypass, iOS `apns` headers + `features.pushTypes` check in `tool/push_sender.js`, and Cairo `toCairoIsoDate` + `undatedSuppressedOn` season filtering + valid routes in `tool/push_reminders.js`. +0 Firestore reads/writes/rules. |
| 13 Nov 2026 | **chore/release-1.0.2** — "Prepare Android release 1.0.2" | `pubspec.yaml` `1.0.1+2` → `1.0.2+3` (build rises so the in-app updater offers it over `1.0.1+2`). `android/app/build.gradle.kts` still takes `versionName` / `versionCode` from Flutter. Arabic notes in `android/RELEASE_NOTES.md` cover, since tag `apk-v1.0.1`: restoring `/notifications` and OS permission/test controls on Android, opening the target page from notification taps including cold starts, and syncing notification language with the app locale plus default Android icon/channel (PR #63, ADR-067). Tag `apk-v1.0.2` is not created here. |
| 13 Nov 2026 | **cursor/mobile-hero-apk-updates** — "Phone hero still; release signing cannot fall back to debug" | ADR-068: phones (native Android/iOS, mobile web, width < 600) show the hero poster and do not mount the video or the cloud/light layers. Tagged APK builds fail without the release keystore and must match certificate `8e510511…`. `pubspec.yaml` `1.0.2+3` → `1.0.3+4`. Tag `apk-v1.0.3` is not created here. Merged as `781bf54`. |
| 13 Nov 2026 | **cursor/release-1.0.3** — "Prepare Android release 1.0.3" | `pubspec.yaml` stays `1.0.3+4` (the bump landed in `781bf54`). `android/app/build.gradle.kts` still takes `versionName` / `versionCode` from Flutter. Arabic notes in `android/RELEASE_NOTES.md` cover, since tag `apk-v1.0.2`: a lighter phone home hero with no background video, in-place updates on the release key, the updater picking arm64 when the phone supports it, and one reinstall for anyone still on apk-v1.0.0. Tag `apk-v1.0.3` is not created here. |
| 13 Nov 2026 | **cursor/android-assistant** — "Native Ask-the-church chat on Android" | `AssistantPage` no longer replaces the chat with «فتح المساعد في المتصفح» on Android. Web stays on Firebase AI Logic + App Check. Android (non-web) posts the same instruction to `POST /assistant` on Worker `church-portal-push-sender` (Workers Free, secret `GEMINI_API_KEY`, KV caps). The on-device Cairo-day limit still runs first. +0 Firestore. Version unchanged. App Check is not enforced on Firestore. |
| 13 Nov 2026 | **chore/bump-android-1.0.4** — "Prepare Android release 1.0.4+5" | `pubspec.yaml` `1.0.3+4` → `1.0.4+5` (build rises so the in-app updater offers it over `1.0.3+4`; split APKs store `2005` for arm64 and `1005` for arm32). Arabic notes in `android/RELEASE_NOTES.md` cover, since tag `apk-v1.0.3`: «المساعد (اسأل الكنيسة) بقى شغال جوه تطبيق الأندرويد» (PR #67). Tag `apk-v1.0.4` is not created here. |

| 13 Nov 2026 | **cursor/assistant-instruction-cap** — "Android assistant Worker accepts the real grounding prompt" | `POST /assistant` returned 400 `bad_request` before Gemini: `maxInstruction` was 24,000 and the bundled seed instruction is already ~29,085 chars. Cap is 150,000 chars and the body cap is 512 KiB. History turns allow 8,000 chars, matching the reply slice. Rate limits unchanged. A non-200 Worker status and its short error code are printed and reported (no question text). Needs `npx wrangler deploy`; the 1.0.4 APK does not need a rebuild for this cap. |

| 13 Nov 2026 | **cursor/deferred-js-cache** — "Revalidate unhashed Flutter bundles" | ADR-069: `main.dart.js` and `main.dart.js_*.part.js` are `Cache-Control: no-cache` after the 30-day js rule. `DeferredLoader` reloads the web tab once on `DeferredLoadException`, then shows the retry card. Images and canvaskit stay cached. +0 Firestore. |

| 14 Nov 2026 | **PR 3A** — "Safe admin actions: named confirmations, unsaved-change guards with beforeunload, 10s reversible delete, and sticky unsaved bar" (`feat/p3a-safe-actions`) | ADR-070: Stage 1 of Phase 3 admin simplification (items 6, 7, 8, 11). `confirmNamedAction` for push broadcasts, message deletion, admin removal; `UnsavedGuard` (`PopScope` + web `beforeunload` + dashboard tab/logout intercept); `PendingDelete` upgraded to Firestore `deletedAt` soft delete + 10s undo buffer + lazy purge on admin open; `UnsavedBar` sticky bottom save bar. Rules updated with `deletedAt` in `meta()` and `common()`. |
| 14 Nov 2026 | **PR 3E** — "Grouped admin menu, per-screen help, owner-only Advanced & rules, and new home with Attention + Quick tasks" (`feat/p3e-menu-home`) | Stage 2 PR 3E (P2-18, P2-18R, P2-19, P2-21, P2-23): 7 editor groups + owner-only 8th group (`ownerSettings`), merged `SeasonsHubScreen` (`seasons` + `seasonPreset`), unread `nav-messages-badge`, owner-only Firestore rules on `settings/contact`, `settings/assistant`, and `settings/features` keys `venues`/`audiences`/`seasonVerses` (within 1,000-expression ceiling), `AdminScreenHeader` on every screen, `AdvancedOwnerScreen` (Sentry, App Check, VAPID/queues, APK), clean editor copy (S3), and `OverviewScreen` with `attentionItems(...)` (`lib/domain/attention.dart`, 0 extra reads) + T1–T6 quick task buttons. |
| 15 Nov 2026 | **PR 3F** — "Merged priests list, separated row actions, top-of-form layout & looseDate picker" (`feat/p3f-forms`) | Stage 2 PR 3F (P2-20, P2-22, P2-24, P2-26): merged `departedPriests` into one `priests` screen (18 editor / 23 owner entries; deep-link redirect `'departedPriests' => 'priests'`) with «الكل / يخدم / متنيح» filter, defaulted add status under filter, and isolated `reorderBase` (0+ serving, 1000+ departed); row tap opens editor, `openItem-<id>` external-link button in bottom action bar, and named «حذف» button separated vertically from visibility eye; moved cover `image` and primary phone to open top `FieldGroup.basic` and grouped English fields/`order`/secondary options under `FieldDef.advanced` («خيارات متقدمة», validates/saves while collapsed); added `looseDate` calendar picker with Arabic/English months (`monthNamesAr`/`fullMonthNamesEn`) keeping manual year input and zero `HH:mm` labels. |
| 15 Nov 2026 | **PR 3G** — "Error summary banner above forms & owner-only English version switch" (`feat/p3g-english-switch`) | Stage 2 PR 3G (P2-27a, P2-27b): top `DocEditor` error summary (`Key('editor-error-summary')`, Arabic pluralization) listing invalid shown fields including collapsed `advanced`/group cards, tapping jumps/expands/focuses, auto-clears when fixed; `settings/features.englishEnabled` (default `true`, seeded `true`, owner-only in rules outside `legacyFeatureKeys`) with owner-only `AdminStateSwitch` in `FeaturesEditor` (`featuresSaveWrites` omits unchanged `englishEnabled`), `FieldDef.lang == 'en'` gating across schemas/`DocEditor`/`FeaturesEditor` (skips validation while preserving stored English fields & subfields untouched), hides public `appBarLanguageToggle`/`drawerLanguageToggle` when off, and enables `OverviewScreen` missing-English counter via `englishFieldPairs` + `docMissingEnglish` (0 extra reads). |
| 15 Nov 2026 | **PR 3H** — "Inbox opens on Needs reply, WhatsApp chip safety, and one-tap Done" (`feat/p3h-inbox`) | Stage 2 PR 3H (P2-25): `MessagesScreen` opens filtered on «محتاجة رد» / `Needs reply` (`msg_new`), adds `msgWhatsApp-<id>` `ActionChip` gated strictly by pure Dart `usableWhatsappLink` (`lib/domain/rules.dart`: valid Egyptian mobile `01[0125]...` only, rejecting empty, malformed, landline, and hotline numbers), and updates `markHandled` to one-tap «تمّت» / `Done` (`msgToggleStatus-<id>`) removing handled items from the default view. |
| 15 Nov 2026 | **PR 3I** — "Assistant names visible custom sections and pages in allowed topics (P2-29)" (`feat/p3i-sitemap-assistant`) | Stage 2 PR 3I (P2-29; P2-28 deferred per `DESIGN-NOTE-item-28-sitemap.md`): `buildAssistantInstruction` (`lib/domain/assistant_context.dart`) appends visible usable custom sections (`publicCategories` when `Sections.customSections` is on) and custom pages (`publicPages` when `Sections.customPages` is on) under `Allowed topics:`; hidden/invalid-slug items and off-section names never appear, and empty/all-hidden custom content preserves baseline output. |
| 15 Nov 2026 | **PR 3J** — "Split church info, hints, overflow markNew, and contact-type save/delete polish (P3-30, P3-31)" (`feat/p3j-remaining`) | Stage 3 PR 3J (ADR-071; completes Phase 3 code changes with P3-32 left out & P3-34 deferred): `churchInfoDoc` splits secondary fields into collapsible `location`/`contacts`/`hero`/`history` cards while saving identical flat keys on `settings/church`, `_pills` counts non-empty `objectList` rows, coordinate/`alerts.priority` gain plain AR/EN hints, `MessagesScreen` moves `markNew` into `msgMore-<id>` overflow menu (`Flexible` 320px/200% clean) away from `msgToggleStatus-<id>` and red Delete, and `ContactCategoriesScreen` adds `confirmNamedAction` on type deletion + `UnsavedBar` + dirty-highlighted `saveContactCats` FAB. |
| 15 Nov 2026 | **PR #83 QA fixes** — "Admin preview QA hardening: persistent save error banner, web popstate dirty guard, inbox soft-delete undo, and map scroll shield" (`feat/p3j-remaining`) | ADR-072: Resolves 12 preview findings across `b2da189`, `fcb55c7`, `534dedd`, `9e0602c`. Normalizes nullable page `categoryId` in `validPagePlacement`; allows `deletedAt` updates for admin soft-delete undo/lazy purge on `contact_messages`; adds persistent inline `editor-save-error` in `DocEditor`; captures web `popstate` for Browser Back in `UnsavedGuard`; surfaces `alerts.priority` outside collapsed advanced; guards against false `updatedElsewhere` during save rollbacks; adds unconfirmed items section breakdown in `OverviewScreen` and clarifies sample switch to «غير مؤكد (تجريبي)»; shows non-switch active badge on signed-in owner row; enhances notification chip contrast; adds `MapInteractionGuard` to prevent iframe scroll hijacking; resets category dropdown and finishes autofill on contact submit; and adds clean canonical redirects for `/activities`, `/priests`, `/notices`, and `/donations`. |
| 16 Nov 2026 | **PR #83 Custom Pages & Admin polish** — "Custom pages UX & bugfixes: home featured pages discovery placement, sorting & async reveal, card cover image, 700px reading width, collapsible block cards with formatted snippets, categoryId preservation, empty category omission, and admin login localization" (`feat/p3j-remaining`) | ADR-073: Polish pass resolving custom page and admin QA findings. Moves `_FeaturedPages` before discovery blocks under «صفحات مميزة» (centered in `ConstrainedBox(maxWidth: 560)` when single; `ResponsiveGrid` when multiple) with `featuredPages` sorting (`order` asc, `updatedAt` desc, slug dedup), `SizeChangedLayoutNotifier` async hydration reveal, and `_RevealState.viewportLead` tuned to `20` (preventing blank viewport gaps); adds `CardCover` to `CustomPageCard`; constrains `CustomPageView` hero & blocks to 700px centered with 26px headings; adds `FieldDef.collapsibleRows` single-open block cards with formatted snippets (`blockSnippetSummary`), «(فاضي)» empty label, auto-expand on new/error-summary/donation template; preserves `categoryId` across `'link'`/`'nav'` placement saves in `DocEditor.collect()`; unifies category emptiness via `isCategoryNonEmpty` (`publicNonEmptyCategories` / `CollectionListScreen`) while badging them with «فاضي، مش ظاهر للزوار» in admin, listing linked section pages with «صفحة» tag, and showing «مفيش عناصر في القسم ده لسه» only when both entries and pages are empty; and localizes admin login email field with `context.tr('emailLabel')` («البريد الإلكتروني»). 1,526 tests passing, release web bundle `1,375,961 B` gzip (`+23,039 B` headroom under `1,399,000 B`). |
| 16 Nov 2026 | **PR #83 Admin error formatting, SnackBar auto-dismiss & E2E verification** — "Admin error code visibility via formatAdminError, 10s undo SnackBar auto-dismiss, empty heading block validation, category creation rules & E2E verification, and 320px cover rendering without legacy fallback" (`feat/p3j-remaining`) | Follow-up fixes and test coverage pass for PR #83: (1) surfaces structured Firebase error codes (e.g. `[permission-denied]`) and messages via pure `formatAdminError(Object)` in `admin_validators.dart` wired across `DocEditor.save()`, `CollectionListScreen`, `MessagesScreen`, `AdminsScreen`, and `SeasonPresetScreen`; (2) verified creating a custom category from scratch (`order: null`, `nameEn: ''`, `introAr: ''`, `introEn: ''`, `icon: 'star'`, `showInNav: true`, `visible: true`) in Firestore rules emulator (`rules.test.mjs`, 183 suites) and widget tests under `englishEnabled: false` and `true`, plus Checklist 13 & 14 E2E verification (empty section hidden from menu + `/section/<slug>` `EmptyState` + admin «فاضي، مش ظاهر للزوار» chip, toggling properly when a `placement == 'section'` page is linked/unlinked); (3) sets `persist: false` on `PendingDelete` undo SnackBar in `collection_list.dart` with `_undoSnackBarController` and dedicated 10-second `_undoSnackBarTimer` (cleaned up on new delete, undo tap, and `dispose`) so both SnackBar and «تراجع» dismiss completely after 10s; (4) enforces required Arabic text on heading blocks (`BlockTypes.heading`) via `validateHeadingBlock` and `validateDocument` with `'blockHeadingRequired'`, auto-expanding the collapsed card and focusing `textAr` when clicked in `editor-error-summary`; (5) verified `CustomPageCard` `CardCover`/`FittedCover` renders at 320px Home and `/section/<slug>` with zero overflow, confirming no legacy image fallback added and fonts left untouched. All 1,534 tests pass, 183 emulator suites, web bundle gzip `1,375,798 B` (`+23,202 B` headroom under `1,399,000 B`). |

| 17 Nov 2026 | **PR #83** — "Phase 3 admin-panel simplification chain merged" (`feat/p3j-remaining` → `main`, merge commit `d690f67440bf94d6ac1b76c71c984e064c64cba5`) | Merged stacked PR chain (PR 3A–3J, #74–#83) into `main` via merge commit `d690f67440bf94d6ac1b76c71c984e064c64cba5` (PR #74 auto-merged; PRs #75–#82 closed with `"Merged via #83 (stacked chain)"`). Deployed to Firebase Hosting + Firestore Rules via `Deploy to Firebase` run `44059123834` (`rules-test`, `build`, `deploy-rules`, `deploy-live` all succeeded). |

| 17 Nov 2026 | **PR #84** — "Phase 3 wrap-up docs" (`5610c21`) | Docs-only follow-up to the Phase 3 merge (memory bank + feature documentation). |

| 17 Nov 2026 | **PR #85** — "Version bump 1.0.5+6" (`2785509`) | `pubspec.yaml` → 1.0.5+6; tag `apk-v1.0.5`; Release `apk-v1.0.5` published with arm64 + arm32 APKs + `version.json`; live `version.json` verified (1.0.5, build 6). |

| 17 Nov 2026 | **PR #86** — "Phase 4 PR1: cover-image link validation, placement hints & neutral delete wording" (`feat/p4-pr1-cover-placement-delete` → `main`, merge commit `3f2b6343f3b16fdf3cee29117f66e81d26a79866`) | ADR-074. Merged after owner approval; CI green on final head `2fc96cc` (9 passed, 4 skipped, 1 neutral — CodeRabbit rate-limited, no re-review of already-reviewed commits). Review loop (@coderabbitai + @sentry, Sentry Seer "No issues found" on the fix): both bots found the same real bug — picking a replacement image for an invalid cover link staged the upload in `_pending` but left the old invalid map in `_values`, so `_collectErrors` blocked `save()`; fixed by skipping the invalid-image error when a replacement is staged, plus a regression test (1,539 tests passing). Manual preview test: cover fix saves, placement hints show, list delete «تم مسح "الاسم"» + «تراجع» restores. Deployed to Firebase Hosting + Firestore Rules via `Deploy to Firebase` run #307 (`44098005128`, 7m 19s; `build`, `rules-test`, `deploy-rules`, `deploy-live` all succeeded); live `version.json` verified (1.0.5, build 6). Bundle `main.dart.js` 1,397,497 B gzip (+1,503 B headroom under the 1,399,000 B ceiling). |

| 17 Nov 2026 | **PR #88** — "Worker delivery cron every minute (APK test)" (`chore/push-sender-every-minute`, squash `4e46909`) | Delivery Cron `*/15` → `* * * * *` (wrangler.toml + comments/docs only, no code change); live schedule applied via the Cloudflare connector at 18:03 EET (no wrangler deploy). APK test passed the same evening — pushes arrive within ~1 min. Sentry Seer flagged the shorter retry window (MEDIUM, review comment, not a failed check). |

| 17 Nov 2026 | **PR #89** — "Revert worker delivery cron to every 15 minutes" (`chore/revert-push-sender-15min`) | Reverts PR #88: Delivery Cron back to `*/15 * * * *` (code + comments + docs). NOTE: merging this PR alone does NOT change the live schedule — the live trigger must be reverted in the Cloudflare dashboard (or via the connector) separately. |
| 18 Nov 2026 | **Phase 4 PR2** — "Link custom pages to built-in sections" (`feat/p4-pr2-builtin-sections`) | ADR-075: `BuiltInSections` (`builtin_schedule`, `builtin_meetings`, `builtin_activities`, `builtin_clinics`, `builtin_services`, `builtin_about`, `builtin_contact`) in `custom_content.dart` using canonical `Sections` keys; `BuiltInSectionPages` in `PageBody` + `_PageSectionScope` suppressing `EmptyState` via `isCategoryNonEmpty` when primary collection is empty; `BuiltInSections.all` prepended in `DocEditor(pages)` only (no `categories/builtin_*` reads/writes); built-in section tiles («قسم أساسي») with linked «صفحة» rows in `CollectionListScreen(categories)`. |
| 19 Nov 2026 | **Phase 4 PR3** — "Unsaved custom page preview & page duplication" (`feat/p4-pr3-preview-duplicate`) | ADR-076: Optional `onLinkTap` hook on `PageBlockView` (`custom_page.dart`); fullscreen `PagePreviewScreen` (`page_preview.dart`) + «معاينة» buttons on `DocEditor(pages)` rendering live unsaved edits and pending cover bytes with zero Firestore writes/uploads, sticky «معاينة، مش محفوظة» + «مخفية» badges, AR/EN switcher (when `englishEnabled`), and link-disabled SnackBar; pure `buildDuplicatePageDefaults` (`admin_validators.dart`) + «تكرار» buttons in `CollectionListScreen(pages)` and `_sectionPageRow` opening hidden unsaved drafts with unique `<= 60`-char slugs, preserved URL covers, omitted `inline`/`storage` covers via dismissible `DocEditor(initialNotice: ...)` banner (keeping active Undo SnackBar intact), and `_openingEditor` double-tap guard. |
| 20 Nov 2026 | **Web bundle headroom & pinned Flutter 3.50.0** (`fix/web-bundle-headroom-pin-flutter`) | ADR-077: Pinned `Flutter 3.50.0` across `ci.yml`/`deploy.yml`/`android.yml`; generated `Africa/Cairo`-only `cairo_tzdata.dart` via `tool/gen_cairo_tz.dart` (`--check` in CI + test against `latest_10y.dart`); moved `firebase_auth`/`AdminRepository`/`adminRepositoryProvider` + 418 admin strings to deferred `/admin` (with `ReadOnlyMediaRepository` on public boot); moved `firebase_app_check`/`ensureAppCheckActivated` to deferred `app_check_providers.dart` (`/ask`, `isAppCheckConfigured` on boot); stubbed `UpdateBanner` on web; expanded `tool/check_web_bundle.mjs` to 11 deferred modules + 4 forbidden main sources; Linux CI `main.dart.js` gzip `-9` = `1,350,901 B` (`+48,099 B` headroom under `1,399,000 B`). |
| 20 Nov 2026 | **Firestore multi-tab persistence on web** (`fix/firestore-multi-tab-persistence`) | ADR-078: Fixed Sentry `CHURCH-PORTAL-A/B/C/D/E/G/K` (`failed-precondition` exclusive persistence lease & `b815` poisoned `AsyncQueue`) by setting `WebPersistentMultipleTabManager()` on web only (`firestoreSettings(isWeb: kIsWeb)` in `lib/data/firebase_bootstrap.dart`), leaving Android/native settings (`webPersistentTabManager: null`) and Sentry filtering untouched, with unit tests in `test/firestore_bootstrap_test.dart`. |
| 20 Nov 2026 | **Phase 4 PR 4A** — "Custom page list block" (`feat/p4-pr4a-list-block`) | ADR-079: Added `BlockTypes.list` (`ListStyles.bullet` / `numbered`, `listBlockMaxItems = 20`, `listItemMax = 200`, `\u001e` item separator inside the 7 `\u001f`-delimited slots, `PageBlock.list`, `listStyle`, `listItems`, `PageListItem`) in `lib/domain/custom_content.dart`; grounded lists in `assistant_context.dart`; branched `validPageBlock(b)` to bounded `validListBlock(b)` in `firestore.rules` keeping 6 legacy regexes untouched (`184` emulator checks incl. 20 worst-case `list` blocks); rendered `_ListBlockView` in `custom_page.dart` with zero new `l10n.dart` keys; built deferred `ListBlockEditor` / `ListItemDraft` in `lib/ui/admin/block_editors.dart` + `validateListBlock` in `admin_validators.dart` (`doc_editor.dart`, `admin_strings.dart`) with `englishEnabled: false` `initialEn` pairing, `(+N)` snippet summary, error-summary auto-expansion, live `PagePreviewScreen`, and `Duplicate` support. |
| 20 Nov 2026 | **Phase 4 PR 4B** — "Custom page collapsible details block" (`feat/p4-pr4b-details-block`) | ADR-080: Added `BlockTypes.details` (`detailsSummaryMax = 200`, `detailsBodyMax = 3500`, `\u001e` separator inside the 7 `\u001f`-delimited slots, `PageDetailsData`, `PageBlock.details`, `details`, `resolveDetails`) in `lib/domain/custom_content.dart` with block-level AR fallback when English is partial; grounded details in `assistant_context.dart`; added bounded `validDetailsBlock(b)` (500-char RE2 chunks, `186`-char regex) and inlined `list` inside `validPageBlock(b)` in `firestore.rules` keeping legacy 6 regexes untouched (`185` emulator checks incl. 20 worst-case AR+EN `details`, `list`, and legacy blocks); rendered lightweight `_DetailsBlockView` (`WarmPanel` + `InkWell` + `Semantics` + `AnimatedSize`, zero `ExpansionTile`, zero `l10n.dart` keys); built deferred `DetailsBlockEditor` / `DetailsDraft` + `validateDetailsBlock` (`admin_validators.dart`, `doc_editor.dart`, `admin_strings.dart`) with `englishEnabled: false` `initialSummaryEn`/`initialBodyEn` preservation, error-summary auto-expansion, snippet summary, live `PagePreviewScreen`, and `Duplicate` support. |
| 23–24 Nov 2026 | **Admin UX polish** (`fix/admin-ux-polish`) | ADR-081: row visibility spinner (`savingVisibility` «جارٍ الحفظ…`), `'${collection}:${id}'` in-flight write lock, `_splitActionRow` tap-through guard, optimistic state + rollback + `DocEditor.popMessenger`; atomic multi-delete batch registration & concurrent `undoAll` with monotonic `_PendingHold.seq`, in-place `_undoBarState` SnackBar updates (`persist: true` + `_undoSnackBarTimer`), `_UndoClearFabLocation` (48 px clearance above Undo SnackBar + 650 ms post-close cooldown across desktop/342 px/320 px), documented soft-delete refresh semantics; pure `validateScheduledNotificationFields` routing draft validation errors beneath inputs, `ExpansibleController` auto-expand & scroll-to-first-error (`SingleChildScrollView` + `Column`), and `englishEnabled` parity in `NotificationsAdminSection` (preserving legacy stored `titleEn`/`bodyEn` with auto-reveal on validation error). |
| 25 Nov 2026 | **Phase 5 PR 5B** — "Dedupe soft-delete undo (CollectionList + inbox)" (`refactor/p5b-simplify-undo`) | ADR-083: extracted `SoftDeleteUndo` (`pending_delete.dart`) deduplicating batch `deletedAt` scheduling, serialized per-ID write guards, `"Undo"` / `"Undo all"` SnackBars (`persist: true` + `_barTimer`), deferred error flushing, and `checkLazyPurge`, keeping `_UndoClearFabLocation` + 650 ms cooldown local to `CollectionListScreen` (`onBarChanged`), unifying on `deletedItemUndo` / `deletedItemMultiUndo`, and upgrading `MessagesScreen` (`confirmNamedAction` kept, `removeMedia: false`) to batched `"Undo all"`. |
| 25 Nov 2026 | **Phase 5 PR 5C** — "Domain deduplication (isoDate, planNotifications, push defaults)" (`refactor/p5c-domain-dedup`) | Pure behavior-preserving domain cleanup: unified 3 byte-identical `YYYY-MM-DD` formatters (`today.dayKey`, `occasion_theme.formatDate`) onto `isoDate` (`reminders.dart`, keeping `_ymd` in `assistant_context.dart` and localized `time_format.dart` `formatDate` separate); extracted `_shiftOutOfQuietHours` and `_buildReminderNotification` in `notify_plan.dart`; centralized `PushSettings.defaultReminderLeads`, `QuietHours.defaultFrom`/`defaultTo`, and `NotifyTypeConfig.defaultVerseTime`/`defaultKatamerosTime`/`defaultFeastsTime` in `push.dart` and `notifications_admin.dart`. |
| 25 Nov 2026 | **Phase 5 PR 5D** — "Admin in-file deduplication (`DocEditor` & `NotificationsAdmin`)" (`refactor/p5d-admin-dedup`) | Pure behavior-preserving admin UI cleanup: in `doc_editor.dart` extracted `_moveObjectRow`, `_removeObjectRow`, unified `_isShown`, `_blockTypeOf`, and `_Row._hasTypeField` (plus widget test covering collapsed & expanded block move/remove); in `notifications_admin.dart` collapsed the scheduled-announcement draft snapshot + baseline fields into an immutable `_Draft` value class (`==`/`hashCode` + `copyWith`) and replaced single-use `LinkTargetLike` with a named record `({String labelAr, String labelEn})?` on `_knownLink`. |
| 26 Nov 2026 | **Phase 5 PR 5E (Evaluation) & Closeout** (`docs/p5e-closeout`) | Evaluated [`PR-5E-optional-splits.md`](../plans/phase5/PR-5E-optional-splits.md) after PRs 5A–5D (`#101`–`#104`) and confirmed `Default: SKIP` with owner at `7670674` (no editing/test bottleneck: `admin_screens.dart` 1,379 lines, `doc_editor.dart` 3,247 lines; CI `firestore-rules` 1m13s–1m30s, `analyze-test-build` 6m13s–6m30s; `main.dart.js` gzip `1,349,223 B` / `+49,777 B` headroom); finalized `Gate 5D` (`7670674`, deploy `45692469461`) and closed Phase 5 in [`docs/plans/phase5/STATUS.md`](../plans/phase5/STATUS.md). |
| 26 Nov 2026 | **Phase 6 PR 6A** — "Web accessibility on (`ensureWebSemantics`)" (`feat/p6a-web-accessibility`) | ADR-084: enabled Flutter web semantics tree at startup via `ensureWebSemantics()` (`SemanticsBinding.instance.ensureSemantics()` when `kIsWeb`) in `lib/main.dart`, updated `reducedMotionRequested` (`lib/ui/widgets/golden.dart`) to ignore `accessibleNavigation` on web so desktop hero video (`disableAnimations` / `saveData`) and ambient motion (`disableAnimations`) stay active, and set `alwaysIncludeSemantics: true` on `Reveal`'s `Opacity` so unrevealed sections stay in the semantics tree; Windows `main.dart.js` gzip `-9` `1,326,489 B` (`+72,511 B` headroom), `0` deferred leaks. |
| 26 Nov 2026 | **Phase 6 PR 6B** — "Push health fixes" (`fix/p6b-push-health`) | ADR-085: stamped `cronQueue.lastDrainAt` and `cronQueue.lastIdleAt` on idle `tool/push_queue.js` runs via `patchDoc` (`updateMask`, `0` `batchGet` reads) and rethrew `meta/push_topics` write failures; rethrew `meta/push_plan` write errors in `tool/push_reminders.js`; added `buildSentryStoreRequest` in `tool/cf_push_worker.js` targeting `/api/<projectId>/store/` with `X-Sentry-Auth` and secret scrubbing (Bearer/PEM/JWT/userinfo) + `{}` options instead of `ctx`; verified `AdvancedOwnerScreen` `cronQueue.lastIdleAt` fallback with widget + Node tests. |
| 26 Nov 2026 | **Web push health live stream** (`fix/web-push-health-live-stream`) | ADR-086: replaced one-shot `watchDoc(...).first.timeout(4s)` calls in `AdvancedOwnerScreen` and `NotificationsAdminSection` (`showTechnical: true`) with shared `WebPushHealthRows` (`lib/ui/admin/web_push_health.dart`) subscribing live to `meta/push_topics` and `meta/push_plan` (cancelling in `dispose`, re-binding on `repo` change, recomputing age every 1 min) so stale IndexedDB cache snapshots flip to OK immediately when server snapshots arrive. |
| 26 Nov 2026 | **Phase 6 PR 6C** — "Admin safety pass (`CollectionListScreen`, `DocEditor`, `NextMassCard`)" (`fix/p6c-admin-safety`) | ADR-087: required `confirmNamedAction` (`deleteItemConfirm`) before soft-delete in `CollectionListScreen._confirmDelete` (and `_entryRow`) while keeping 10s Undo; made `FieldType.{time,date,dateTime}` directly editable with `normalizeDigits` + Cairo wall-time parsing and canonical ASCII/UTC serialization; showed «جارٍ الحفظ…» (`saving`) on `saveButton`/`editor-save-top`/`UnsavedBar` and removed raw `ID: <docId>`; hid «الجدول الكامل» in `NextMassCard` on `/mass-schedule`; removed write-only `NotifyConfig.reminderSources`. |
| 27 Nov 2026 | **Phase 6 PR 6D** — "Stream watchdog: deep-link & dashboard (`watchWithFallback`, `NextMassCard`, `OverviewScreen`)" (`fix/p6d-stream-watchdog`) | ADR-089: added shared bounded `watchWithFallback` watchdog (`lib/data/stream_watchdog.dart`) scoped ONLY to `FirestoreRepository` `liturgies()`, `seasons()`, `settings()`, and `features()` (`Source.cache` fallback, seed fallback only for `settings`/`features` or explicitly unseeded DB, `TimeoutException` + live retention on `liturgies`/`seasons` cache miss); unblocked `NextMassCard` & `MassSchedulePage` weekly view from `seasonsProvider` and checked `hasError && !hasValue` before `isLoading`; added 10 s per-stream timers + `_timedOut` + `'—'` / Retry UX in `OverviewScreen`. |
| 27 Nov 2026 | **Remove `daily_verses.json` HTML preload** (`perf/remove-daily-verses-preload`) | Removed `<link rel="preload" href="assets/assets/verses/daily_verses.json" as="fetch" crossorigin>` from `web/index.html`: only `/` and `/readings/:date` read `daily_verses.json` via `dailyVersesProvider` (other routes never use it, and `/readings/:date` now fetches the asset on demand without an early preload), and Chrome logged an unused-preload warning because CanvasKit + `main.dart.js` boot takes longer than Chrome's post-load preload window on cold connections. Keeps `gstatic`/`firestore` `preconnect` and Firebase `13.1.0` `modulepreload` hints intact (`test/pagespeed_test.dart`). |
| 27 Nov 2026 | **Phase 6 PR 6E** — "Quick public wins (`Footer`/`AppShell` install link, WhatsApp share, Western ص/م times, milestone sort)" (`feat/p6e-quick-public-wins`) | ADR-090: added permanent «حمّل التطبيق» (`installAppLink`) in `Footer` (`footerInstallApp`) and `AppShell` drawer (`drawerInstallApp`) gated by `shouldShowInstallEntry` (`isWeb && settings.enabled && !isStandalone && !installedEventReceived`) and triggering deferred `apk_install_guide.dart` (`launchInstallEntry`, zero `/install` route and zero `APK_HOST`); added `whatsappShareUri` (`lib/domain/share.dart`, plain canonical links with zero tracking params) on `NextMassCard`, `MassSchedulePage`, and `ReadingsPage`; switched `formatTimeArabic` / `formatRangeArabic` / `formatRangeLatin` to plain Western-digit ص/م ranges and `TimeRangeText` to a single bidi-isolated line (`\u2067…\u2069` / `\u2066…\u2069`); sorted `milestones()` by `compareMilestonesByYear`; audited hero verses & milestones read-only against `docs/CONTENT_SOURCES.md`. |
| 27 Nov 2026 | **Post-6E polish: dedupe `/mass-schedule` WhatsApp share & redirect `/readings` to today** (`fix/p6e-schedule-share-and-readings-redirect`) | Removed the duplicate `scheduleWhatsappShare` row below `NextMassCard` in `MassSchedulePage` (`nextMassWhatsappShare` on `NextMassCard` remains for `/` and `/mass-schedule`), and added a `/readings` `GoRoute` redirect in `lib/router.dart` resolving to `/readings/<CairoTodayIso>` via redirect-time `routeClockProvider` (`CairoTime.now()`) with query parameters preserved instead of hitting 404. |
| 27 Nov 2026 | **Phase 6 PR 6F-1** — "Offline-first Android reads, media cache & 7-day readings prefetch" (`feat/p6f1-offline-reads`) | ADR-091: made `SeedGate` cache-first (`Source.cache` probe + immediate background `Source.server` refresh) and `settleFirst` non-empty-cache aware (1.5 s `nonEmptyCachePatience`, 8 s kept on empty cache, `isOffline` hook prepared for PR 6F-2) plus `watchWithFallback(refreshServer: ...)` on `features()`; raised native Firestore persistence cache to 100 MB (keeping 40 MB web); switched `MediaRepository.load` to `Source.cache` first and added async native-only `UrlImageCache` (30-entry in-memory LRU + 50 MB amortized LRU disk cache in `cacheDir/url_images`, 25 s timeout, 5 MB single-image cap, retry on failure, `0 B` web delta guarded by `DEFAULT_FORBIDDEN_MAIN_SOURCES`); added an 8 s HTTP timeout to `ReadingsStore.getReadings` and unmetered `church_portal_readings_prefetch` Workmanager task for 7 Cairo days. |
| 27 Nov 2026 | **Phase 6 PR 6F-2** — "Offline UX, offline contact queue, FCM transition/resume retry & emulator integration test" (`feat/p6f2-offline-ux-writes`) | ADR-092: added conditional `ConnectivityEnv` (`connectivity_plus` isolated inside `connectivity_env_io.dart`, `navigator.onLine` + `online`/`offline` on `connectivity_env_web.dart`, guarded in `check_web_bundle.mjs`), wired 6F-1's `FirestoreRepository(..., isOffline: ...)` hook in `lib/main.dart` (with `initConnectivityEnv` capped at 500 ms) for 0 ms offline cache settle, added `OfflineBanner` (direct `ConsumerWidget`) in `AppShell` and web-only `AdminDashboard` as a hint only (no connectivity write lock; server-ack timeouts are the guard and `formatAdminError` maps `TimeoutException` to `adminTimeoutError`), added `ContactSubmitResult` (`queuedOffline` + in-session draft preservation without overwriting edits + minimal `msgId`/`timestamp`-only SharedPreferences restart marker + `contactUnverifiedPrevious` notice + `verifyPendingContactWrites`), persisted single-writer FCM `pendingTopicSyncKey` with 20 s per-topic timeout and deduplicated `offline -> online` / app-resume retry in `NotifyPlanner`, added 8 s `manifestTimeout` + 30 s `downloadIdleTimeout` bounds in `PlatformAppUpdater`, and added `integration_test/offline_test.dart` against the Firestore emulator. |

| 28 Nov 2026 | **Phase 6 PR 6H (Stage 1 enabler)** — "Test-topic enrollment and real test sends" (`feat/p6h-test-topic-enrollment`) | [#198](https://github.com/Kerollosmm/church-portal/pull/198) `c75f878`: hidden `/notifications` enrollment for `test_[a-z0-9_]{3,20}` topics (Android `subscribeToTopic` immediately; web `want` + Worker drain allowlist); isolated `tool/push_sender.js` `topic_override` path that no longer forces `dryRun` when a valid `test_*` topic is set and `dry_run: false` is passed; zero Firestore schedule mutations on that path. |
| 28 Nov 2026 | **Phase 6 PR 6H close-out (docs)** — Stage 2 launch go (`docs/p6h-phase6-closeout`) | ADR-093 (PR-6H.md had reserved ADR-092 before 6F-2 claimed it): owner explicit go for Stage 2 broad launch at 7:05 PM Africa/Cairo, 28 Nov 2026 (owner flips «تشغيل الإشعارات» himself). Stage 1 Android test passed (Actions run `46168247091` on `c75f878` to `test_kerollos1`, once, clean Arabic, tap opened `/notifications`). Web test not run. 24–48 h monitoring still pending. GitHub Actions secret `FIREBASE_SERVICE_ACCOUNT` added for `push-sender.yml` (distinct from the deploy secret). Live Worker version `8e1393f7` (owner `npx wrangler deploy`). Android 1.0.6 is a local signed sideload; pubspec bump pending. Closed Phase 6 in [`docs/plans/phase6/STATUS.md`](../plans/phase6/STATUS.md) and [`documentation/operations.md`](../../documentation/operations.md). |
| 29 Nov 2026 | **#169** — "Quiet hours UI on `/notifications` & backend alignment" (`feat/169-quiet-hours-ui`) | ADR-101: added `PushPrefsNotifier` quiet-hours setters (`setQuietHoursEnabled`, `setQuietHours`, `setRemindersRespectQuietHours`), guarded `NotifyPlanner` `_runTopicSync` on `types`/`lang` changes only, added deferred «ساعات الهدوء» / "Quiet hours" card (12h AM/PM pickers rejecting `from == to`, `remindersRespectQuietHours` switch resolving open decision #18, and `notificationsIosFocusNote` info card on iOS Web/PWA), fixed `clearAll()` to preserve custom quiet hours, aligned `'22:00'` and `remindersRespectQuietHours: false` defaults across Dart/`push_client.js`/`firebase-messaging-sw.js`, and added `shouldSilencePush` + dedicated silent Android channel `church_announcements_silent` (`Importance.low`) in `PushMessaging.handleIncomingMessage`. +0 Firestore reads/writes/rules. |
| 01 Dec 2026 | **Phase 7 PR 7.2 (#143 PR 1b)** — "Tighten `firestore.rules` public reads (`visible`/`active` + `deletedAt: null`)" (`fix/p7-2-firestore-rules-143`) | [#216](https://github.com/Kerollosmm/church-portal/pull/216) `b5505d3`: ADR-102: split `/seasons/{docId}` (`active == true && deletedAt == null`) from `match /{col}/{docId}` (`col in contentCollections() && col != 'seasons' && (isAdmin() \|\| (resource.data.visible == true && resource.data.deletedAt == null))`) and tightened `/pages/{docId}` with literal field checks compatible with Firestore's static `list` query planner; preserves `isAdmin()` full reads, draft `alerts` (`active: false, visible: true, deletedAt: null`), `/media/{mediaId}` public `get`, and `/settings/*` public reads (except `notifications`). Closes `#143` rules tightening; Owner Checklist B verified live `403`/`200` on 2 Dec 2026. |
| 02 Dec 2026 | **Phase 7 PR 7.3 (`#122`)** — "Web Cold-Load Perf, `_col` Watchdog & `#122` Chunk Recovery" (`perf/p7-3-web-perf-and-122`) | [#217](https://github.com/Kerollosmm/church-portal/pull/217) `7739e3d` (+ follow-up `#218` `0f37f33`): ADR-103: cut unused `firebase-auth.js` and `firebase-app-check.js` `modulepreload` tags on public pages (keeping `firebase-app.js` and `firebase-firestore-pipelines.js`) and moved `fetchpriority="high"` onto `flutter_bootstrap.js` (removing it from hidden `hero_poster.webp`); generalized `guardTimeSensitive` / `_watchTimeSensitiveCol` to `_col` (with optional `sort` preserved, `SeedGate` discovery/warm-cache switch fixed, and `AlertBanner` ignoring errors silently); fixed `#122` with 4 s bounded reload fallback to `ErrorState`, bundle-scoped `sessionStorage` reload tracking (`activeBundleIdFromUrls`), and Retry triggering `forceReloadStaleDeferredChunk()` instead of `loadLibrary()` on `'not loaded'` mismatches. Linux CI `main.93ccb021cde4.dart.js` `gzip -9 = 1,370,128 B` (`+28,872 B` headroom under `1,399,000 B`); deployed & verified live (`#218` added global URL `userinfo` stripping to `scrubText`/`stripQuery`). |
| 02 Dec 2026 | **Phase 7 PR 7.4** — "Empty Service Detail Fallback & Admin Hint" (`fix/p7-4-empty-service-fallback`) | [#219](https://github.com/Kerollosmm/church-portal/pull/219) `f9afaa8`: ADR-104: stripped pending placeholders on `Facility.hoursAr`/`hoursEn`, added pure `facilityHasDetailContent(Facility)` + `detailItemHasContent` wired into `detailStateFor`, `detailItemOpens`, `cardDetailPath`, `PublicServicesPage`, `ItemDetailPage`, `searchSite`, `sitemapPaths`, and Admin `itemPublicPathFor` so empty/placeholder `facilities` stay listed on `/public-services` without `DetailsLink`/card tap while showing `ContentUnavailable` (`noindex`) on direct `/public-services/<id>` until filled; added live `facility-empty-detail-hint` banner in `DocEditor` (incl. `extraFields` row updates) and tailored `facilities.detailsEnabled` hint in `admin_schema.dart` (0 new Firestore fields). Web bundle `gzip -9 = 1,348,478 B` (`+50,522 B` headroom under `1,399,000 B`). |
| 02 Dec 2026 | **Phase 7 PR 7.5** — "Public UX Fixes (Bidi, Drawer, `ScheduleTab.all`, `/clinics` 404) & `#160` Revert Copy" (`fix/p7-5-public-ux-revert-copy`) | [#220](https://github.com/Kerollosmm/church-portal/pull/220) `acb2a56`: ADR-105: added `formatBidiScriptureRef` (`\u2066...\u2069` LTR isolate on trailing numeric verse ranges), stacked `_AppDrawer` action row above 4-line title row for 320/390 px, added `ScheduleTab.all` («الكل») default + `vespersAndPraiseForTab` + auto-hide empty vespers header, removed `/clinics` redirects + rewrite regex (404), and updated `#160` revert copy. `main.50b995e793e3.dart.js` `gzip -9 = 1,370,401 B`. |
| 02 Dec 2026 | **Phase 7 PR 7A (`#108`, `#110`, `#118`, `#121`)** — "Static `.html` OG Shells, Verse/Passage Share, Native Share Sheet & Selectable Readings" (`feat/p7a-share-and-og-previews`) | ADR-106: added `tool/gen_og_shells.mjs` in `deploy.yml` (exporting `$RUNNER_TEMP/public_content.json` via `tool/build_sitemap.sh` and reading `build/web/data/readings/*.json`) to generate static per-route `.html` shells with HTML-escaped OG/canonical head tags + `**/*.html` `no-cache, no-store, must-revalidate` in `firebase.json` ($0, `0 B` main bundle); added `kCanonicalOrigin`, `formatVerseShareText`, and `formatPassageShareText` in `lib/domain/share.dart`; added `shareOrCopy` / `copyTextWithFeedback` (`navigator.share` on Web, Android `ACTION_SEND` `shareText` on `church_portal/device`, silent `AbortError` cancel handling, clipboard fallback) wired to `ShareLinkButton` and `ReadingsPage`; wrapped katameros passages and Daily Verse card in `SelectionArea` with per-passage «نسخ». |
| 05 Dec 2026 | **Admin test split (PR A)** — "Split `test/admin_test.dart` into `test/admin/`" (`chore/split-admin-tests`) | Split `test/admin_test.dart` (9,588 lines) into 14 feature-focused test files under `test/admin/<feature>_test.dart` plus `test/admin/admin_test_helpers.dart`, with allow-list and detail-field loop helpers extracted in `test/admin/schema_test.dart` (zero behavior/test-count changes; `183` test registrations, `184` runtime test runs via `TargetPlatformVariant`). |
| 05 Dec 2026 | **Admin hotspot complexity refactor (PR B)** — "Decompose admin/router hotspots" (`refactor/admin-hotspot-complexity`) | Behavior-preserving refactor behind characterization tests (`test/admin/collection_list_helpers_test.dart`, `test/admin/schema_test.dart`): decomposed `filterAdminDocs` (`_passesPriestStatus`, `_passesListFilter`, `_matchesQuery`) and `nearestAdminScheduleBoundaryUtc` (`_scheduleBoundaryFields`, `_NearestFutureBoundary`) in `lib/ui/admin/collection_list.dart`, extracted `_arabicPartnerKey` from `englishFieldPairs` in `lib/ui/admin/admin_schema.dart`, and extracted `_adminCompiledIn`, `_adminRoute`, and `_notFound` in `lib/router.dart` (zero behavior changes). |

<!-- Append new PRs to this table. -->

## Remove Clinics / Doctors Section (chore/remove-clinics)

- **Context:** The church does not operate medical clinics, so the entire `clinics` section was removed from the public site, admin dashboard, seed data, assistant context, and tests.
- **Decision:** Removed `ClinicsPage`, `Clinic` model, `Sections.clinics`, `DetailKind.clinic`, `BuiltInSections.clinics`, `PresetOption.hideClinics`, admin `clinics` collection/destination, and seeded clinic records (moved to `tool/retired_seed_ids.json`). `/clinics` and `/clinics/:id` now redirect to `/`.
- **Follow-up:** `firestore.rules` and `tool/rules_test/rules.test.mjs` were intentionally left untouched in this PR and should be cleaned up in a separate rules follow-up.

## ADR-082 — Phase 5 PR 5A: Pure Deletions (Dead Rules, Strings & Test-Only Code)

- **Context:** Following the clinics removal (#98) and Phase 3/4 admin improvements (#83, #97), several dead rules (`clinics` collection), 11 unused UI string keys, dead/test-only helpers (`confirmDialog`, `AdminRepository.adminRole`/`roleChanges`, `appSettingsDoc`/`FieldType.intChoices`, `PendingDelete.flush`/`extendAll`, `SessionPolicy.shouldWarn`/`shouldSignOut`, unused `push.dart` helpers `topicFor`/`isReminderSourceEnabled`/`dueNow`), and the speculative `StorageMediaRepository` / `AppConfig.mediaBackend` stub (ADR-017) remained in the codebase.
- **Decision:** Denied `/clinics/{id}` and extracted `contentCollections()` in `firestore.rules` while keeping `D1` legacy `settings/features` allow-list keys (`clinics`, `heroVideos`, `imageStyles`, `seasonPreset.previous`, `pageHeaders`) intact for live-doc safety; pinned and removed the dead UI strings and symbols; and removed `StorageMediaRepository` + `AppConfig.mediaBackend` while keeping `MediaRepository` and `MediaSource.storage` URL rendering.
- **Consequences:** Zero behavior change, smaller dead-code surface, and `StorageMediaRepository` can be implemented directly against `MediaRepository` if/when the project moves to Blaze.

## ADR-083 — Phase 5 PR 5B: Dedupe Soft-Delete Undo Across Collection Lists and Inbox

- **Context:** `_CollectionListScreenState` carried ~430 lines of soft-delete batch scheduling, serialized per-ID write guards, `"Undo"` / `"Undo all"` SnackBar management, deferred error flushing, and lazy purge triggers, while `MessagesScreen` (`admin_screens.dart`) duplicated single-item `PendingDelete` wiring without batch renewal or `"Undo all"` support.
- **Decision:** Extracted the non-FAB soft-delete workflow into `SoftDeleteUndo` (`lib/ui/admin/pending_delete.dart`) parameterized with `isMounted`, `onChanged`, optional `onBarChanged(bool)`, optional `removeMedia`, and optional `window` (preserving `PendingDelete`'s hold/anchor race guarantees, keeping `_UndoClearFabLocation` + 650 ms cooldown local to `CollectionListScreen`, and closing any active bar cleanly in `dispose()` while keeping `_barState` alive until exit finishes). Unified single-item wording on `deletedItemUndo` and wired `MessagesScreen` (`confirmNamedAction` kept before delete, `deletedItemUndo` / `deletedItemMultiUndo` + `"Undo all"`, `removeMedia: false`) to `SoftDeleteUndo`.
- **Consequences:** Eliminates duplicated soft-delete glue across admin screens, preserves queued external SnackBars, blocks stale lazy-purge snapshots from deleting restored items (`_undoneCutoffs`), upgrades `MessagesScreen` to batched `"Undo all"`, and keeps deferred `/admin` bundle isolation intact.

## ADR-084 — Phase 6 PR 6A: Enable Web Semantics Tree at Startup (`feat/p6a-web-accessibility`)

- **Context:** On Flutter web, the `<flt-semantics>` accessibility tree is dormant until an assistive-technology activation gesture, preventing screen readers and keyboard navigation from traversing main content immediately on load on `/` and `/mass-schedule`.
- **Decision:** Added `ensureWebSemantics({bool isWeb = kIsWeb})` in `lib/main.dart`, calling `SemanticsBinding.instance.ensureSemantics()` strictly when `kIsWeb` immediately after `WidgetsFlutterBinding.ensureInitialized()`, and retaining the returned `SemanticsHandle` in `_webSemanticsHandle` for the app lifetime. Decorative layers (`HaloText` stroke copy, hero ambient) retain their existing `ExcludeSemantics` wrappers so the semantics tree stays lean. Because Flutter Web's `EngineSemantics` flips `MediaQueryData.accessibleNavigation` to `true` once semantics is enabled, updated `reducedMotionRequested(MediaQueryData mq, {bool isWeb = kIsWeb})` (`lib/ui/widgets/golden.dart`) to check `accessibleNavigation` only off-web while honoring `disableAnimations` (`prefers-reduced-motion`) for all motion and `saveData` for hero video, and set `alwaysIncludeSemantics: true` on `Reveal`'s `Opacity` so unrevealed sections remain reachable in the semantics tree.
- **Consequences:** Screen readers and keyboard users can traverse all main and below-the-fold `Reveal` content immediately on web load while desktop hero video (`disableAnimations` / `saveData`), CSS ambient haze/rays, Ken Burns, scroll reveals, skeleton pulse, and live dot pulse (`disableAnimations`) continue running normally; zero native-platform overhead (`isWeb: false` returns `null`) and `0` deferred leaks.

## ADR-085 — Phase 6 PR 6B: Push Health Heartbeat, Write Error Propagation & Worker Sentry Store URL (`fix/p6b-push-health`)

- **Context:** When `push_queue` was empty, `tool/push_queue.js` exited before writing `meta/push_topics`, leaving `cronQueue.lastDrainAt` stale or absent on `/admin → متقدم`. Both `tool/push_queue.js` and `tool/push_reminders.js` caught and logged Firestore REST write failures without rethrowing, preventing Worker error reporting from noticing failed status writes. In addition, `tool/cf_push_worker.js` posted error payloads directly to the raw `env.SENTRY_DSN` URL (which Sentry rejects) instead of `/api/<projectId>/store/` with `X-Sentry-Auth`, and passed the Worker `ctx` object as the `options` argument to `runPushQueueDrain` and `runPushReminderPlanner`.
- **Decision:** In `tool/push_queue.js`, stamp `cronQueue.lastDrainAt` and `cronQueue.lastIdleAt` on idle runs using `patchDoc` with `updateMask` (`['cronQueue.lastDrainAt', 'cronQueue.lastIdleAt']`, keeping `0` `batchGetDocs` calls and preserving existing `topics` and `retryCounts` maps), rethrow idle `patchDoc` errors, and capture non-idle `setDocRest` errors so Step 9 still deletes completed/evicted `push_queue` docs before rethrowing (preventing duplicate queue processing on the next run). In `tool/push_reminders.js`, rethrow `setDocRest('meta/push_plan', ...)` failures after logging. In `tool/cf_push_worker.js`, pass `{}` options to `runPushQueueDrain`/`runPushReminderPlanner` and extract `buildSentryStoreRequest(dsn, err, section)` to target `/api/<projectId>/store/` with `X-Sentry-Auth`, return `null` cleanly on empty/invalid DSNs, and scrub Bearer tokens, PEM private keys, JWTs, and URL credentials. In `lib/ui/admin/advanced_owner_screen.dart`, resolve `drainAt` from `cronQueue?['lastDrainAt'] ?? cronQueue?['lastIdleAt'] ?? _topicsMeta?['lastDrainAt']`.
- **Consequences:** `/admin → متقدم` accurately reflects healthy 15-minute queue drain runs even when no subscriptions are pending (96 document writes/day updating `lastDrainAt` and `lastIdleAt`, 0 extra reads), Firestore write errors propagate to Sentry on Worker runs via the proper legacy store API without leaking credentials, and `npx wrangler deploy` remains a manual post-merge step to update the deployed Cloudflare Worker.

## ADR-086 — Live Stream Subscription for Admin Web Push Health Rows (`fix/web-push-health-live-stream`)

- **Context:** Both `AdvancedOwnerScreen` (`lib/ui/admin/advanced_owner_screen.dart`) and `NotificationsAdminSection` (`lib/ui/admin/notifications_admin.dart`, `showTechnical: true`) loaded `meta/push_topics` and `meta/push_plan` once in `initState` / `didUpdateWidget` via `watchDoc(...).first.timeout(const Duration(seconds: 4))` inside duplicated `_loadWebHealth` methods. With Firestore web persistence enabled (`WebPersistentMultipleTabManager`), `snapshots()` can emit an older IndexedDB cached snapshot first, so `.first` resolved and closed the stream before the fresh server snapshot arrived — keeping the queue drain or planner row stuck on gold delayed status even when Firestore held recent timestamps. `notifications_admin.dart` was also missing the `cronQueue.lastIdleAt` fallback added in ADR-085.
- **Decision:** Extracted shared `WebPushHealthRows` (`lib/ui/admin/web_push_health.dart`) used by both `AdvancedOwnerScreen` and `NotificationsAdminSection` (`showTechnical: true`), replacing `.first.timeout(4s)` with live `StreamSubscription` listeners on `watchDoc('meta/push_topics')` and `watchDoc('meta/push_plan')` (ignoring stream errors safely, re-subscribing when `repo` changes, cancelling on `dispose`), unified timestamp/fallback resolution (`cronQueue.lastDrainAt ?? cronQueue.lastIdleAt ?? lastDrainAt`), and added a 1-minute `Timer.periodic` refresh to recompute ages while mounted. Left `lastIidError` clearing/error-text UX and Cloudflare Worker scripts untouched.
- **Consequences:** Stale web IndexedDB cache emissions are replaced immediately when server snapshots arrive on both admin screens without code duplication or bundle impact (deferred `/admin` chunk only).

## ADR-087 — Phase 6 PR 6C: Admin Safety Pass & Public Mass Card Polish (`fix/p6c-admin-safety`)

- **Context:** In `/admin`, tapping Delete on collection items or custom-category sub-entries immediately triggered soft-delete without a confirmation step, increasing accidental-delete stress even with a 10-second Undo bar. Strict `FieldType.{time,date,dateTime}` inputs in `DocEditor` forced modal pickers (`readOnly: true`, `onTap: _pick`), slowing desktop editors who wanted to type values directly (including Arabic-Indic numerals or unpadded hours like `9:00`). Additionally, `DocEditor` kept static `'save'` labels while saving was in progress, exposed internal Firestore `ID: <docId>` text to non-technical church editors, `NextMassCard` still rendered «الجدول الكامل» even when already displayed on `/mass-schedule`, and `NotifyConfig.reminderSources` (`lib/domain/push.dart`) carried a write-only copy redundant with `PushSettings.reminderSources`.
- **Decision:**
  1. Updated `CollectionListScreen._confirmDelete` (and `_entryRow`) in `lib/ui/admin/collection_list.dart` to require `confirmNamedAction` (`deleteItemConfirm` naming the target item) before calling `_deleteItem`, preserving the 10-second `SoftDeleteUndo` SnackBar and category delete dialog (`_deleteCategory`).
  2. Enabled direct typing on `FieldType.{time,date,dateTime}` in `DocEditor._textFieldBody` (`readOnly: false`, `onTap: null`) while keeping clock/calendar picker buttons and format hints; normalized Arabic-Indic numerals and unpadded hours in `admin_validators.dart` (`validateFieldValue`, `parseFieldValue`, `validateRowOrder`) and `DocEditor` (`collect`, `_Row.collect`, plus preserving raw `FieldType.time` baselines in `_initialValues` for legacy unpadded docs), keeping invalid calendar dates (`2027-02-30`) and out-of-range times (`25:00`) rejected and canonicalizing outputs to ASCII `"HH:mm"` / `"YYYY-MM-DD"` / Cairo UTC `DateTime`.
  3. Updated `saveButton`, `editor-save-top`, and `UnsavedBar` to display `'saving'` («جارٍ الحفظ…» / `'Saving…'`) while a save is pending, and removed `SelectableText('ID: ${widget.docId}')` from `DocEditor`.
  4. Added `showFullScheduleLink` (default `true`) and `GoRouter.maybeOf(context)` `/mass-schedule` path detection to `NextMassCard` (`lib/ui/widgets/cards.dart`), passing `showFullScheduleLink: false` from `MassSchedulePage`, and removed write-only `NotifyConfig.reminderSources` in `lib/domain/push.dart` (`Q5`).
- **Consequences:** Destructive actions consistently require named confirmation without losing 10s Undo recovery; admins can either type dates/times in Arabic/English numerals or use the 12-hour/calendar pickers; `MassSchedulePage` avoids linking to itself; zero bundle bloat (`0` deferred leaks).

## ADR-088 — Phase 6 PR 6G: Cold Load Step 1 (`perf/p6g-cold-load-step1`)

- **Context:** Every return visit to the portal re-downloaded ~1.35 MB of `main.dart.js` because `main.dart.js` kept an unhashed filename with `Cache-Control: no-cache` (`ADR-069`), threatening Spark's 360 MB/day Hosting transfer cap during major feasts. Meanwhile, Firebase Hosting also deployed `*.test.mjs` and `README.md` files copied from `web/`, `web/index.html` lacked early `preconnect`/`modulepreload` hints for FlutterFire's external JS SDKs (`www.gstatic.com`, `firestore.googleapis.com`) and `daily_verses.json`, and `contentReadyProvider` (`firstContentArrived`) held the loading splash until `dailyVersesProvider` finished parsing.
- **Decision:**
  1. Added `tool/fingerprint_web_bundle.py` (with Node tests in `tool/fingerprint_web_bundle.test.mjs`) to rename ONLY `main.dart.js` → `main.<sha256[:12]>.dart.js` and `main.dart.js.map` → `main.<sha256[:12]>.dart.js.map`, update `//# sourceMappingURL=`, and rewrite `mainJsPath` in `flutter_bootstrap.js`. Deferred `main.dart.js_*.part.js` chunks remain untouched because dart2js compiles their exact filenames into `main.dart.js`. Updated `tool/check_web_bundle.mjs` to glob `^main(\.[0-9a-f]{12})?\.dart\.js$` and its `.map` while keeping `^main\.dart\.js_\d+\.part\.js$` and `DEFAULT_MAX_GZIP_BYTES = 1,399,000`. Wired `fingerprint_web_bundle.py` into `.github/workflows/ci.yml` and `.github/workflows/deploy.yml`.
  2. Updated `firebase.json` (`hosting[0]`): added `**/*.test.mjs` and `**/README.md` to `ignore`, added `Cache-Control: public, max-age=31536000, immutable` **only** for `/main.*.dart.js`, and kept `/main.dart.js_*.part.js` (`no-cache`) and `/@(flutter_bootstrap.js|flutter_service_worker.js|index.html|version.json|firebase-messaging-sw.js|push_client.js)` (`no-cache, no-store, must-revalidate`) revalidated.
  3. Added `<link rel="preconnect">` for `www.gstatic.com` and `firestore.googleapis.com`, `<link rel="modulepreload">` for pinned `firebasejs/13.1.0` modules (`firebase-app.js`, `firebase-firestore-pipelines.js`, `firebase-auth.js`, `firebase-app-check.js` matching `firebase_core_web 4.1.0` and `web_plugin_registrant.dart` dynamic ES `import()`), and `<link rel="preload" as="fetch">` for `assets/assets/verses/daily_verses.json` in `web/index.html`, guarded by a CI version-and-script check against `.dart_tool/package_config.json` / `firebase_core_web` in `.github/workflows/ci.yml`.
  4. Removed `dailyVersesProvider` gating from `firstContentArrived` / `contentReadyProvider` in `lib/state/providers.dart`, keeping `(settings.hasValue || settings.hasError) && featuresReady`, while `HeroVerse` holds an 88 px loading slot when enabled and waiting on `dailyVersesProvider` so CTA buttons avoid jumping.
- **Consequences:** Returning browsers serve `main.<hash>.dart.js` from immutable disk cache with 0 B re-downloaded while `flutter_bootstrap.js` always points to the matching deployed bundle hash and `.part.js` chunks load cleanly; bundled verse parsing never delays splash dismissal.

## ADR-089 — Phase 6 PR 6D: Bounded Stream Watchdog, Non-Blocking Schedule & Dashboard Recovery (`fix/p6d-stream-watchdog`)

- **Context:** Cold deep-links to `/mass-schedule` and initial loads of `/` or `/admin` `OverviewScreen` could sit indefinitely on loading skeletons (`SkeletonBox` / `SkeletonList`) or `'…'` if a Firestore live listener stalled on persistence/network startup: `NextMassCard` and `MassSchedulePage` blocked on both `liturgiesProvider` and `seasonsProvider`, Riverpod 3 kept `AsyncError.isLoading == true` during automatic retry backoff, and `OverviewScreen` had no per-stream timeout when a collection or `settings/features` snapshot never arrived. Meanwhile, silently substituting bundled `seed.json` values when live `liturgies` or `seasons` stalled on a cold empty cache risks displaying outdated liturgy times as if live.
- **Decision:**
  1. Extracted `watchWithFallback<T>` in `lib/data/stream_watchdog.dart` (unit-tested with `fake_async` in `test/stream_watchdog_test.dart`): waits `timeout` for the live stream, reads `readCache()`, emits cached values if present while keeping `live` subscribed, and on a cache miss emits either `fallback` (calling `onFallback(true)` / later `onFallback(false)` on recovery) or `onMissError()` while retaining the live subscription.
  2. Wired **only** `liturgies()`, `seasons()`, `settings()`, and `features()` in `FirestoreRepository` (`streamWatchdogTimeout = 8 s`, `Source.cache` read timeout `4 s`), leaving `SeedGate`, `guardSeeded`, `_custom`, and `WebPersistentMultipleTabManager` untouched:
     - `settings()` and `features()` read `Source.cache` first, then fall back to `seed.settings` / `seed.features` until live data arrives.
     - `liturgies()` and `seasons()` use `snapshots(includeMetadataChanges: true)` so empty `isFromCache` snapshots do not prematurely satisfy the watchdog; on cache miss, they emit `TimeoutException` (showing `ErrorState` + Retry rather than bundled seed times), while still serving `seed` when the server proves an unseeded DB (`_gate.markerAbsent == true` on an empty server snapshot) and automatically recovering when late live data arrives.
  3. Unblocked `NextMassCard` (`lib/ui/widgets/cards.dart`) from `seasons.isLoading` (`seasons.value ?? const []` until seasons load), checked `!hasValue && hasError` before `isLoading` in both `NextMassCard` and `MassSchedulePage`, and added a `seasons` error check when the seasonal view is active in `MassSchedulePage`.
  4. Added per-stream 10-second `Timer`s (`_streamTimers`) and `_timedOut` in `_OverviewScreenState` (`lib/ui/admin/admin_screens.dart`, cancelled in `_cancel()` / `dispose()`), showing `'—'` and `sections-retry` in «ملخص الأقسام» and `attention-error` (`attention-retry`, responsive down to `320 px`) in «محتاج انتباهك» without hiding already-loaded items.
- **Consequences:** Cold deep-links to `/mass-schedule` and `/` never stall on `seasonsProvider` or silent listeners, stale seed liturgy schedules are never presented as live on cold cache misses, partial `/admin` dashboard stalls surface `'—'` + Retry cleanly at `320 px–1400 px`, and zero timers leak on unmount.

## ADR-090 — Phase 6 PR 6E: Permanent Install Entry, Plain-Link WhatsApp Share, Western-Digit ص/م Times & Year-Sorted Milestones (`feat/p6e-quick-public-wins`)

- **Context:** Visitors who dismissed `InstallBanner` or wanted to install the app from the menu/footer had no permanent install trigger, sharing schedules or readings required copying raw links manually, Arabic `TimeRangeText` rendered a two-line Arabic-Indic + English duplicate stack where mixed numerals could suffer RTL bidi reversal, and `milestones()` sorted purely by admin `order` rather than milestone `year`.
- **Decision:**
  1. Added `shouldShowInstallEntry` (`lib/domain/app_install.dart`) and shared `launchInstallEntry` (`lib/ui/widgets/common.dart`), wired to `Key('footerInstallApp')` in `Footer` quick links and `Key('drawerInstallApp')` in `AppShell`'s drawer (`hostContext` so bottom sheets mount cleanly after drawer pop). Reuses the existing deferred `apk_install_guide.dart` sheets and `installSettings.androidUrl` (no new `/install` route, `APK_HOST` untouched, `0` deferred leaks).
  2. Added `whatsappShareUri` (`lib/domain/share.dart`) generating `https://wa.me/?text=...` with canonical `https://maximos-domadios-church.web.app/...` links and zero tracking parameters (`src`, `utm_*`), wired on `NextMassCard` (`nextMassWhatsappShare`), `MassSchedulePage` (`scheduleWhatsappShare`), and `ReadingsPage` (`readingsWhatsappShare`, `verseWhatsappShare`).
  3. Updated `formatTimeArabic` to Western digits + ص/م (`06:30 ص` / `06:30 م`), kept `formatRangeArabic` / `formatRangeLatin` returning plain text (empty when `start` is blank) so non-UI callers (`assistant_context.dart`, admin lists) remain free of invisible isolate characters, and moved the Unicode bidi isolates (`\u2067…\u2069` / `\u2066…\u2069`) into `TimeRangeText` rendered on a single line (`Q2`).
  4. Added `compareMilestonesByYear` (`lib/domain/models.dart`: `year` ascending, `null` last, tie-broken stably by `order` then `id`) and wired it in `FirestoreRepository.milestones()` and `SeedData.milestones`.
  5. Completed a read-only audit of `assets/verses/daily_verses.json` (366/366 verses intact against `docs/CONTENT_SOURCES.md`), legacy unused `tool/gen_seed.py` `settings/church.verse*` (`Rev 2:10`), and the 4 seeded milestones (noting `deacons-2022` is documented as single-source `K2` without `sample: true`) with zero church content edits.
- **Consequences:** Visitors can always open install guidance or APK download from the footer/drawer on web, share plain links directly to WhatsApp, read unambiguous single-line times without RTL reversal, and view milestones in chronological order with deterministic ties.

## ADR-091 — Phase 6 PR 6F-1: Offline-First Android Reads, Cache-First Media & 7-Day Readings Prefetch (`feat/p6f1-offline-reads`)

- **Context:** Cold opens on Android while offline or on slow/flaky mobile connections waited up to 8 s on `SeedGate` (`settings/church`) and `settleFirst` (custom pages/sections) before showing already-cached Firestore data, inline/remote images could stall on default Firestore/network fetches without a native URL disk cache, native Firestore persistence stayed at 40 MB, and `ReadingsStore.getReadings` had no HTTP timeout while Katameros readings were only cached day-by-day on open.
- **Decision:**
  1. Updated `SeedGate` (`lib/data/content_repository.dart`) to accept an optional `readCache` probe (`Source.cache` for `settings/church`) that marks the database seeded and resolves immediately when cached while triggering a single deduplicated background `Source.server` refresh (`_triggerBackgroundRefresh`). Kept sensitive control docs (`settings/features`) fresh via `watchWithFallback(..., refreshServer: ...)` in `lib/data/stream_watchdog.dart` (reusing PR 6D's single watchdog timer without adding a second watchdog) and left `minSupportedBuild` checking live HTTP `version.json` in `PlatformAppUpdater`.
  2. Extended `settleFirst` (`lib/data/content_repository.dart`) with `nonEmptyCachePatience` (1.5 s), `isNonEmpty`, and an optional `isOffline` parameter (`FirestoreRepository(..., isOffline: ...)` — wired in `lib/main.dart` in PR 6F-2 / ADR-092): provisional non-empty readings settle in 1.5 s when online (`0 ms` when offline), while empty provisional readings continue waiting the full 8 s `patience` so `/page/<slug>` never flashes «غير متاحة» prematurely on an empty cache.
  3. Increased native Firestore cache size to 100 MB (`kNativeFirestoreCacheSizeBytes` in `lib/data/firebase_bootstrap.dart`) while keeping web at 40 MB with `WebPersistentMultipleTabManager`. Updated both `ReadOnlyMediaRepository.load` and `FirestoreMediaRepository.load` (`lib/data/media_repository.dart`) to probe `GetOptions(source: Source.cache)` first before falling back to the default fetch. Added conditional `UrlImageCache` (`lib/data/url_image_cache.dart` -> async `dart:io` `url_image_cache_io.dart` / 0 B `url_image_cache_stub.dart` on web) storing fetched HTTPS images under `<cacheDir>/url_images/<sha256>.bin` behind a 30-entry in-memory LRU cache with a 25 s streaming HTTP timeout (retried on subsequent requests if a previous attempt failed), a 5 MB single-image `Content-Length` / byte limit, in-flight request deduplication, 0-byte/decode-error cleanup (`evict` via `MediaImageView`), `mtime` touch-on-hit, and amortized 50 MB oldest-first (LRU) eviction every 5 writes (added `data/url_image_cache_io.dart` to `DEFAULT_FORBIDDEN_MAIN_SOURCES` in `tool/check_web_bundle.mjs`).
  4. Added an 8 s HTTP timeout (`fetchTimeout`) to `ReadingsStore.getReadings` (`lib/data/readings_store.dart`), implemented `prefetchUpcomingDays(todayCairo: ..., days: 7)` using `CairoTime` + `isoDate` (avoiding #112/#135 rollover shifts) with `< yesterday` pruning, and registered `'church_portal_readings_prefetch'` (`readingsPrefetchTaskName`) in `lib/main.dart` with `NetworkType.unmetered`, `requiresBatteryNotLow: true`, and `ExistingPeriodicWorkPolicy.keep` while keeping `'church_portal_replenish_task'` on `NetworkType.notRequired`.
- **Consequences:** Cached Android boots, inline/URL photos, and 7 days of Katameros readings render immediately offline or on lie-fi without 8 s skeletons, stale `settings/features` updates apply as soon as the server responds, Firebase Storage `?token=...` URL churn is bounded by the 50 MB LRU disk cap, and web bundle size remains unchanged (`0 B` delta from `url_image_cache_io.dart`).

## ADR-092 — Phase 6 PR 6F-2: Offline Banner, Offline Contact Queue, Web-Only Admin Hint & Timeout Formatting, Transition/Resume FCM Retry & Emulator Integration Test (`feat/p6f2-offline-ux-writes`)

- **Context:** After PR 6F-1 improved offline reads, four offline UX/write gaps remained: (1) `FirestoreRepository(..., isOffline: ...)` was unwired in `lib/main.dart`, and visitors / admins had no visible offline indicator; (2) submitting the contact form offline waited 15 s only to report `sendTimeoutRetry` even after Firestore queued the write in local persistence, while conversely any subsequent rejection on sync (such as `firestore.rules` / `meta/contact_rate` 10 s global throttle) could not be surfaced after leaving the initial send call; (3) admins had no offline banner hint or friendly localized error formatting when saves timed out (while `/admin` exists ONLY on web and `navigator.onLine` has false positives, so a hard client-side write lock would risk false blocks); (4) failed native FCM topic subscriptions (`updateSubscriptions`) had no per-topic timeout and were never retried automatically upon reconnect/resume, and `PlatformAppUpdater` lacked explicit HTTP bounds; and (5) `connectivity_plus` could not be allowed to pull native plugin code into web `main.dart.js`.
- **Decision:**
  1. **Isolated `ConnectivityEnv` & 0 ms offline wiring:** Added `lib/core/connectivity_env.dart` conditionally routing `dart.library.js_interop` to `connectivity_env_web.dart` (`window.navigator.onLine` + `online`/`offline` DOM events) and `dart.library.io` to `connectivity_env_io.dart` (the **only** file importing `connectivity_plus`, treating `ConnectivityResult.none`-only as offline and treating connectivity APIs strictly as hints because of lie-fi). Wired `initConnectivityEnv().timeout(500 ms)` and `FirestoreRepository(..., isOffline: () => !connectivity.isOnline)` in `lib/main.dart`, and added `'core/connectivity_env_io.dart'` and `'connectivity_plus'` (ignoring only Flutter's generated `web_plugin_registrant.dart` web stubs) to `DEFAULT_FORBIDDEN_MAIN_SOURCES` in `tool/check_web_bundle.mjs`. Added `OfflineBanner` (direct `ConsumerWidget`, `lib/ui/widgets/offline_banner.dart`, `Key('offlineBanner')`) to `AppShell` and `AdminDashboard`.
  2. **Web-only admin offline hint & timeout error formatting (no write lock):** `/admin` exists ONLY on web (`admin_page.dart` compiled out off-web), so offline in admin is purely a banner hint (`OfflineBanner` with `adminOfflineBanner` copy) — **no** connectivity-based write lock is placed in `AdminRepository` (`navigator.onLine` has false positives). Existing server-ack timeouts remain the guard, and `formatAdminError(error, {isAr})` (`lib/ui/admin/admin_validators.dart`, free of `lib/data` imports) maps `TimeoutException` to `adminStrings['adminTimeoutError']` across admin editors.
  3. **Contact queue, draft preservation & restart marker (`msgId` + `timestamp` only):** Updated `FirestoreRepository.submitContact` (`lib/data/content_repository.dart`) to return `ContactSubmitResult` (`sent` / `queuedOffline(msgId, pendingCommit)`). When `isOffline()` is true, it waits (up to 1 s polling `msgRef.get(GetOptions(source: Source.cache))` — avoiding `.snapshots()` on `contact_messages` which `firestore.rules` denies to public readers) until `exists && metadata.hasPendingWrites`, then returns `queuedOffline(msgId: msgRef.id, pendingCommit: commitFuture)`. Added `ContactQueueNotifier` / `contactQueueProvider` (`lib/state/providers.dart`) and wired `ContactForm` (`lib/ui/pages/contact_page.dart`) to keep form fields intact until synced, show honest `contactQueuedOffline` copy («محفوظة وهتتبعت أول ما النت يرجع — خلي التطبيق مفتوح»), disable `Key('contactSendButton')` while `hasPendingWrites`, and keep listening to `pendingCommit` in-session so any late server rejection (`FirebaseException` / throttle) shows a persistent `Key('contactQueuedError')` banner (`contactQueuedFailed`), restores `ContactDraft` without overwriting subsequent user edits, applies `_rateLimiter.recordSubmission` to avoid hitting the server throttle on immediate resend, and re-enables resending. Across app restarts, `contactQueueProvider` persists a minimal SharedPreferences marker (`contactPendingMarkerKey`: JSON `{msgId, timestamp}` ONLY — never message text, name, phone, or email per ADR-034), cleared on confirmed sync or handled rejection; if a marker exists on startup / `/contact` open, `ContactForm` displays a dismissible `Key('contactUnverifiedNotice')` («رسالتك السابقة ممكن متكونش اتبعتت — اتصل بالكنيسة للتأكيد» / `contactUnverifiedPrevious`) until `verifyPendingContactWrites()` (`db.waitForPendingWrites()` with 5 s timeout while online, since `firestore.rules` denies public reads of `contact_messages`) confirms flush or the user taps dismiss.
  4. **Transition/resume FCM retry & updater timeouts:** Added 20 s per-topic `.timeout(topicSyncTimeout)` in `PushMessaging.updateSubscriptions` (`lib/data/push_messaging_io.dart`), keeping it as the single writer of `pendingTopicSyncKey` (persisted on error, cleared on success). Added `topicSyncProvider` + `NotifyPlanner` listeners on `connectivityProvider` (`offline -> online`) and `AppLifecycleListener(onResume: ...)` (`lib/state/notify_providers.dart`) with single-flight deduplication (`_retryingTopicSync` / `_inFlightTopicSync`). Bounded `PlatformAppUpdater.checkForUpdate` & `downloadUpdate` connection/header setup (`lib/data/app_updater_io.dart`) with `manifestTimeout = Duration(seconds: 8)` (`HttpClient.connectionTimeout` + `.timeout(8s)` + `client.close(force: true)` on cleanup) and bounded the `downloadUpdate` response stream with a per-chunk idle/stall timeout `downloadIdleTimeout = Duration(seconds: 30)`.
  5. **Firestore emulator integration test:** Added `integration_test` (`sdk: flutter` dev_dependency) and `integration_test/offline_test.dart` (setting `db.settings` before `useFirestoreEmulator`) exercising `disableNetwork()` / `enableNetwork()` against the Firestore emulator for offline cache settlement and offline contact queuing (`hasPendingWrites`) + sync, with local run steps documented in `integration_test/README.md` and `operations.md`.
- **Consequences:** Offline visitors receive immediate honest feedback without 15 s hangs and see an explicit unverified-previous warning across restarts if an offline-queued send could not be confirmed; in-session queued rejections preserve user edits and throttle immediate resends; web-only admins see a non-blocking offline hint banner and friendly localized timeout messages without false-positive `navigator.onLine` locks; FCM topic retries never spin in tight loops or hang indefinitely; and web `main.dart.js` stays under the bundle ceiling with `connectivity_plus` plugin Dart code isolated off web.

## ADR-093 — Phase 6 PR 6H: Narrow Test Launch, then Owner-Gated Broad Push (`docs/p6h-phase6-closeout`)

- **Context:** Phase 6 implementation (6A–6G, 6F-1, 6F-2) and the 6H Stage 1 enabler ([#198](https://github.com/Kerollosmm/church-portal/pull/198), `c75f878`) were on `main`, but public FCM push stayed off until a dedicated `test_*` send was verified and the owner gave an explicit Stage 2 go. Early 6H planning (`docs/plans` runbook) reserved ADR-092 for this close-out; ADR-092 was later used by PR 6F-2, so this decision is ADR-093.
- **Decision:**
  1. **Stage 1** used the existing `.github/workflows/push-sender.yml` `workflow_dispatch` only (`topic_override` must match `test_[a-z0-9_]{3,20}`). The isolated sender path sends a fixed Arabic test payload to that topic and does not mutate Firestore announcement rows. Devices enroll through a hidden long-press on `/notifications` (drawer church-seal shortcut when the master switch hides the nav item). Android subscription is immediate; web enrollment waits for the Worker drain cron after `npx wrangler deploy`.
  2. **Stage 1 verification (Android):** run [`46168247091`](https://github.com/Kerollosmm/church-portal/actions/runs/46168247091) on `main` @ `c75f878` at 7:01 PM Africa/Cairo, 28 Nov 2026, `topic_override: test_kerollos1`, arrived once, Arabic rendered cleanly, tap opened `/notifications`. **Web / PWA test was not run.**
  3. **Stage 2:** owner explicit go at 7:05 PM Africa/Cairo, 28 Nov 2026. The owner turns on «تشغيل الإشعارات» in `/admin → الإعلانات والإشعارات` himself. A 24–48 h watch (Sentry, Spark usage, `/admin → متقدم` heartbeats, `capReached == false`) remains pending and does not block this close-out.
  4. **Ops facts recorded in `documentation/operations.md`:** GitHub Actions secret `FIREBASE_SERVICE_ACCOUNT` is required by `push-sender.yml` and is not the same secret as `FIREBASE_SERVICE_ACCOUNT_ASAFRA_CHURCH_PORTAL` (deploy/seed). Kill switch is the admin master toggle + «حفظ الإعدادات» (stops new client opt-ins and Worker cron/scheduled sends immediately; it does not cancel an already-running `topic_override` workflow). Live Worker version at launch: `8e1393f7` (owner-run `npx wrangler deploy`). Android 1.0.6 was a local signed sideload (arm64 `2007` / arm32 `1007`); `pubspec.yaml` remains `1.0.5+6` until a later bump / `apk-v` release.
- **Consequences:** Phase 6 code and Stage 1 enabling work are closed on `main`. Broad send is an owner console action, not a code deploy. Remaining follow-ups are operational: 24–48 h monitoring, an optional web test enrollment, and the pubspec / public APK release when the owner wants in-app update.

## ADR-094 — #143 Part 1: Always-Present `visible` / `active` / `deletedAt` + Backfill Script, Query Switch Held for the Owner Gate (`fix/143-public-query-prep`)

- **Context:** Issue #143: `firestore.rules` lets anyone read hidden (`visible: false`) and soft-deleted (`deletedAt != null`) content through the public Firestore REST API, because public reads are bare `collection(name)` queries filtered client-side. Tightening `allow read` needs public queries that the rules can prove (`where('visible', '==', true).where('deletedAt', '==', null)`; `seasons`: `active` instead of `visible`). A Firestore equality filter **never matches a document that lacks the field**. A read-only check of live data on 28 Nov 2026 (public REST, 8:30 PM Africa/Cairo) found almost every live document without `deletedAt` (e.g. liturgies 38/45, meetings 11/11, seasons 5/5) and most without `visible` (liturgies 39/45, activities 11/11). The audit plan's PR 1a also switched the public queries; because web deploys on every merge to `main`, that switch before the backfill would have emptied the live schedule.
- **Decision:**
  1. **This PR (prep only, no visible behaviour change):** `AdminRepository.save` stamps new documents through `withPresenceKeys` (`lib/data/admin_repository.dart`): explicit `deletedAt: null` and `visible: true` (`active: true` on `seasons`) when absent; explicit values are kept. Restore / undo already wrote `{'deletedAt': null}` (never `FieldValue.delete()`). `tool/gen_seed.py` stamps `visible: true, deletedAt: null` on every seeded content doc and `active` + `deletedAt: null` on seeded `seasons` (`assets/seed/seed.json` regenerated).
  2. **`tool/backfill_visibility.js`** (+ `tool/backfill_visibility.test.mjs`): `--dry-run` by default, `--apply` opt-in; visits the 10 visible collections + `seasons` + `pages`, writes ONLY absent keys (`deletedAt: null`, `visible: true`, `active: true` on seasons) in 400-op batches; never touches `visible: false`, `active: false`, an existing `deletedAt`, `updatedAt` / `updatedBy`, or `clinics`. Idempotent.
  3. **Deviation from the plan — the public query switch moves to its own PR** (`fix/143-public-query-switch`), merged only after the owner's backfill reports `0 docs need backfill`. The Android APK `1.0.7+8` is tagged from `main` after that switch, then PR 1b (`fix/143-tighten-firestore-rules`) tightens `allow read`.
- **Owner gate (in order):** (1) `cd tool && npm install && node backfill_visibility.js --dry-run`; (2) `node backfill_visibility.js --apply`; (3) `node backfill_visibility.js --dry-run` → `0 docs need backfill`; (4) merge the query-switch PR; (5) tag / publish APK `1.0.7+8`; (6) PR 1b.
- **Consequences:** No rules, Worker, or public read change in this PR. The REST leak stays open until PR 1b. Rules already allowed `deletedAt: null` / `visible` on every content create (`meta()` + `optTimestamp`); a new emulator test checks creates with the keys and the filtered public `list`.
- **Query switch (`fix/143-public-query-switch`):** after the owner backfill (29 Nov 2026, 94 docs backfilled, second `--dry-run` `0 docs need backfill`), `FirestoreRepository` routes all 12 public collection reads (streams + `Source.cache` fallbacks) through `publicContentQuery` (`visible == true` / `seasons` `active == true` and `deletedAt == null`), leaving `AdminRepository.watch`, `settings/*`, and `contact_messages` writes untouched; hidden `/section/<slug>` and `/page/<slug>` docs are no longer fetched publicly so they render `NotFoundPage`, while visible unusable/unscheduled slugs still render `ContentUnavailable`.

## ADR-095 — #146 Part 2: 30-Day «المحذوفات مؤخرًا» (Recently Deleted) Trash, `contact_messages` Purge & Admin Open Listener Removal (`feat/146-recently-deleted-trash`)

- **Context:** Issue #146: Deleting a document in `/admin` wrote `deletedAt` and waited 10 seconds before calling `repo.delete` + `removeOrphanedDocMedia`, and `AdminDashboard.initState` opened listeners across all 12 `adminCollections` (`_purgeExpiredSoftDeletes`) on load to purge expired (> 10 s) soft-deletes. Closing the browser or hitting a missed expiry left docs stranded, accidental deletes after 10 s were unrecoverable, `categories` hard-deleted on confirmation instead of keeping a recovery window, and `contact_messages` lacked a 30-day server purge or recoverable trash tab.
- **Decision:**
  1. **Domain retention (`lib/domain/models.dart`):** Added `softDeleteRetention = Duration(days: 30)`, updated `isExpiredSoftDelete` default `grace = softDeleteRetention`, and added `trashDaysRemaining` (30-day remaining count using ceiling division from `inMicroseconds`, preserving exact-day and expired values).
  2. **10 s Undo -> 30-day Trash (`lib/ui/admin/pending_delete.dart`):** Kept the 10-second `SnackBar` Undo UX (`SoftDeleteUndo`) unchanged in feel (with updated copy «تم نقل «{n}» إلى المحذوفات مؤخرًا» / «يمكنك التراجع خلال ٣٠ يومًا…»). When the 10 s timer expires, the item stays soft-deleted in «المحذوفات مؤخرًا» with its inline `media/{id}` intact until explicit permanent delete or 30-day expiry (using a microtask yield before `_syncAfterExpiry` so synchronous `initState` expiry never calls `removeCurrentSnackBar` inside `build`). Added `isTrashed`, `restoreFromTrash`, and `permanentDeleteFromTrash`, and chained `.then<void>((_) {}, onError: (_) {})` on the unawaited cleanup in `_enqueueWrite` so rethrown write errors never leak as unhandled zone errors.
  3. **«المحذوفات مؤخرًا» UI & Category Soft-Delete (`collection_list.dart`, `admin_screens.dart`, `admin_validators.dart`, `admin_repository.dart`):**
     - `CollectionListScreen` adds `ListFilter.deleted` («المحذوفات مؤخرًا (N)») showing days remaining, **«استرجاع»** (writing `deletedAt: null`, plus `resolveRestoreSlug` collision dialog on `pages`/`categories` that re-checks live docs after confirmation and re-prompts if the proposed slug was claimed while waiting), and **«حذف نهائي»** (`confirmNamedAction` + `removeOrphanedDocMedia`). On `categories`, `ListFilter.deleted` shows both trashed categories and trashed `entries` with type badges; `_deleteCategory` and `_bulkDeleteCategories` have no 10 s Undo SnackBar and soft-delete categories atomically (`{'deletedAt': DateTime.now().toUtc(), 'visible': false}`) via `AdminBackend.batchWrite` (deviation from plan's `serverTimestamp` because UI talks through `AdminBackend`) alongside hiding `entries` and detaching section-placed `pages`. **Category restore deviation:** restoring a trashed category writes `{'deletedAt': null, 'visible': true}` (plus `'slug': ?newSlug`) so the category itself becomes visible again, while leaving cascade-hidden `entries` (`visible: false`) and unlinked `pages` (`placement: 'link'`) untouched for safety because `entries`/`categories` have no schema marker distinguishing cascade-hidden entries from entries that were already `visible: false` beforehand (`firestore.rules` `validEntry`/`validCategory` reject extra fields).
     - `MessagesScreen` always shows the `'deleted'` filter («المحذوفات مؤخرًا») and lazily opens a separate bounded `AdminBackend.watchDeleted('contact_messages', limit: 50)` query (Firestore `deletedAt > Timestamp(0)`, `orderBy('deletedAt', descending: true)`) when `'deleted'` is selected, with Restore and Permanent Delete (`removeMedia: false`), so trashed messages older than the 50-item feed limit stay recoverable without adding a listener on dashboard startup.
  4. **Zero-listener Admin Startup (`lib/ui/admin/admin_page.dart`):** Removed `_purgeExpiredSoftDeletes()` and its 12-collection `_purgeSubs` listeners from `_AdminDashboardState.initState`.
  5. **Cloudflare Worker Daily Purge (`tool/firestore_rest.js`, `tool/push_daily.js`, `tool/cf_push_worker.js`, `wrangler.toml`):** Added `deleteDocument` and `queryExpiredSoftDeletes` (structured REST query with inclusive `LESS_THAN_OR_EQUAL`, `deletedAt <= cutoff`), plus `purgeExpiredTrash` (`TRASH_RETENTION_DAYS = 30`, iterating all 12 content/page collections plus `contact_messages` with `limit: 20` per collection and `maxSubrequests: 35`, cleaning inline `media/{id}` refs while skipping `contact_messages` media). Deviation from plan: wired sequentially after `syncDailyReadingsAndSynaxarium` inside existing daily Cron 4 (`0 16 * * *`) rather than Cron 2 or adding a 5th trigger, sharing the cached OAuth token. Each purge reserves `1 + mediaIds.length` subrequests within `maxSubrequests` before deleting the parent so the cap never orphans media, while keeping the `currentDocument.updateTime` precondition on the parent `DELETE` first so a doc restored or edited after the query is skipped (`skippedConflicts`) together with its media; individual media `deleteDocument` errors remain best-effort (`.catch(() => {})`) so transient media errors never abort the purge loop.
- **Consequences:** Accidental deletes are recoverable for 30 days with media intact, `AdminDashboard` opens with 0 purge subscriptions across the 12 collections, `contact_messages` auto-purges after 30 days (`deletedAt <= cutoff`) via Worker Cron 4, and no Firestore rules or seed changes were needed (rules already allow `deletedAt: Timestamp|null` and admin `delete`). Keep PR 1a's query-switch ordering gate: `firestore.rules` still relies on PR 1b after owner backfill + `fix/143-public-query-switch`.

## ADR-096 — #160: Admin "Revert Last Save" via Dedicated `admin_revisions/{col}__{docId}` (`feat/160-revert-last-save`)

- **Context:** Issue #160: Saving edits in `DocEditor`, `ChurchInfoScreen`, and `FeaturesScreen` (`FeaturesEditor`) overwrote Firestore documents in place without keeping any prior state, so an accidental edit to schedules, custom pages, church info, or theme/section toggles could not be rolled back. Embedding `_previous` inside public documents would double public read bandwidth, risk hitting the 80-key and 1,000-expression `firestore.rules` budget on `pages` and `settings/features`, and leak hidden/private pre-edit values.
- **Decision:**
  1. **Dedicated admin-only `admin_revisions/{col}__{docId}` collection (`firestore.rules`, `lib/domain/revisions.dart`):** Deterministic 1-per-doc ID (`'${collection}__${docId}'`) bounds storage to at most one small snapshot per edited doc. Stores only changed keys (`previous`, ≤ 80) and keys added during the save (`removedKeys`, ≤ 80, mapped via `RevisionDeleteField` → `FieldValue.delete()` on revert), optional `ownerOnly`, optional one-time `pendingPreRevert` (≤ 160 keys, latched during multi-chunk revert), `savedAt == request.time`, and `savedBy`. Payloads exceeding 80 keys or 800 KB UTF-8 are skipped gracefully (`buildRevisionPayload` returns `null`). `firestore.rules` enforces `isAdmin()`, path/id integrity, and derives `revisionNeedsOwner` from `ownerOnly`, target path (`settings/contact`, `settings/assistant`, `admins/*`), and protected `settings/features` keys in `previous`, `removedKeys`, and `pendingPreRevert`.
  2. **Pure domain & per-chunk transactional repository (`lib/domain/revisions.dart`, `lib/data/admin_repository.dart`):** Added `AdminRevision`, `buildRevisionPayload`, `applyRevisionPatch`, `buildRevertWriteFields`, `applyRevisionWriteChunk`, `extractAffectedFields`, `reconstructPreRevertDoc`, `extractRevisionMediaIds`, and `isRevisionApplicableToKeys`. Added `saveDocFresh` (sharing `_commitFreshAndReadUpdatedAt` with `saveFresh`, verifying post-commit readback matches the operation's own commit before returning `updatedAt`), `getRevision`, `saveRevision` (transactionally checking `expectedDocUpdatedAt` so a slower write never overwrites a newer admin's revision), `deleteRevision`, and `revertWithRevision` (running each chunk in its own transaction with `expectedDocUpdatedAt` and `expectedRevSavedAt` preconditions; non-final chunks preserve `updatedAt` without post-commit read-back so concurrent saves still fail the next chunk's stale check and latch `pendingPreRevert` once on `admin_revisions/{revId}`, while the final chunk stamps `updatedAt` and swaps `admin_revisions/{revId}` using `reconstructPreRevertDoc`).
  3. **Editors, shared `settings/features` isolation & media retention (`doc_editor.dart`, `admin_screens.dart`, `features_editor.dart`, `confirm_named.dart`, `collection_list.dart`, `admin_page.dart`, `assistant_admin.dart`):**
     - `DocEditor`, `ChurchInfoScreen` (upgraded to `saveDocFresh`), and `FeaturesScreen` fetch `admin_revisions/{revId}` lazily on open (0 reads on collection lists), record the pre-save snapshot best-effort after main save succeeds (skipping overwrite when a non-owner saves over an existing `ownerOnly` revision under the 1-snapshot-per-doc design), and render **«رجّع آخر حفظ»** (`Key('editor-revert-last-save')`) when an applicable revision exists and `isOwner || !rev.ownerOnly`.
     - Because `todaySettingsDoc`, `seasonSettingsDoc`, `appInstallDoc`, and `FeaturesScreen` share `settings/features`, `isRevisionApplicableToKeys` scopes `settings/features` revisions to the editor whose fields were touched.
     - Clicking «رجّع آخر حفظ» captures `_loadedUpdatedAt` alongside `currentDoc` before `confirmSaveDiff` (warning via `revertConfirmSummaryDiscardUnsaved` when the form is dirty), re-validates `validateDocument`, live `pages`/`categories` slug collisions, and blocks `seasons` key reverts (`revertSeasonKeyBlocked`) while active `liturgies` reference the current key, keeping `DocEditor` / `FeaturesScreen` mounted via `reverting` while writes run through `splitSavePayload` / `featuresSaveWrites` under the 1,000-expression rules cap.
     - `DocEditor._save` retains inline `media/{id}` referenced by the active revision until overwritten by a later save; `pending_delete.dart` (`permanentDeleteFromTrash` and `purgeExpiredSoftDeletes`) cleans up `admin_revisions/{revId}` and revision-held media on permanent delete.
  4. **Deviation from plan:** Added `applyRevisionWriteChunk` and wired `saveDocFresh` in `ChurchInfoScreen` and `FeaturesScreen` so single-doc saves and reverts share the same optimistic `updatedAt` concurrency checks as collection items; kept `ownerOnlyFeaturesRevisionKeys` aligned with both the plan's keys (`englishEnabled`, `errorReporting`, `assistantEnabled`, `push`) and `firestore.rules`'s owner-only feature keys (`pushVapidKey`, `venues`, `audiences`, `seasonVerses`, `installAndroidUrl`, `installAndroidUrl32`).
- **Consequences:** Every admin editor save has a safe, concurrency-guarded 1-click rollback with zero public bandwidth/bundle impact (`revisions.dart` is imported only by deferred admin code and `admin_repository.dart`) and zero extra reads on collection lists.

## ADR-097 — #142: Prepare a Future Season Without Publishing It as "Upcoming" (`feat/142-prepare-season-draft`)

- **Context:** Issue #142: Creating and enabling (`active: true`) a future season while preparing its programme immediately exposed it on `/mass-schedule` (`nextUpcomingSeason` and `seasonalSchedule`), in client search (`site_search.dart`), in the AI assistant prompt (`assistant_context.dart`), and in pre-season push alerts (`tool/push_daily.js`). Admins needed a way to prepare an active future season in advance without announcing it early, while still having it go live automatically at `startsAt`.
- **Decision:**
  1. **Model, seed & rules (`lib/domain/models.dart`, `tool/gen_seed.py`, `firestore.rules`):** Added `Season.announceUpcoming` (`bool`, missing in Firestore defaults to `true` for full backward compatibility; new `/admin` creates default to `false`) and `Season.announceFrom` (`DateTime?`). Seeded seasons in `tool/gen_seed.py` explicitly stamp `announceUpcoming: True`. Updated `validSeason(d)` in `firestore.rules` to allow `announceUpcoming`/`announceFrom` and validate `optBool` / `optTimestamp` only when in `changed`.
  2. **Shared domain gate (`lib/domain/schedule.dart`, `site_search.dart`, `assistant_context.dart`, `tool/push_daily.js`):** Added `isSeasonAnnounced(Season s, DateTime now)`: inactive → `false`; future (`startsAt != null && now < startsAt`) → `s.announceUpcoming && (s.announceFrom == null || !now.isBefore(s.announceFrom!))`; started and not ended before today (`!seasonEndedBeforeToday(s, now)`) → `true` (so an active season activates automatically at `startsAt` even if `announceUpcoming == false`). Applied in `nextUpcomingSeason`, `seasonalSchedule` (when `now != null`), `site_search` (and `SearchPage` passes `nowProvider.value ?? DateTime.now()`), `assistant_context` (including the empty replacing-season loop), `seasonForcedActive`, and `runDailySeasons` in `tool/push_daily.js` (skipping `daysRemaining > 0` pre-season alerts when unannounced or before `announceFrom`, while firing `daysRemaining === 0` when the season starts).
  3. **Admin UX (`admin_schema.dart`, `admin_validators.dart`, `admin_strings.dart`, `collection_list.dart`, `schedule_date_preview.dart`):** Added «إظهار في المواسم القادمة» (`announceUpcoming`) and conditional «تاريخ الإعلان المبكر (اختياري)» (`announceFrom`) to `seasons`, rejecting `announceFrom > startsAt` (`announceAfterStart`). `buildDuplicateDocDefaults` resets `announceUpcoming: false` and shifts `announceFrom` +1 year via `shiftCairoYear`. `CollectionListScreen` renders a «مسودة قادمة» / "Draft upcoming" pill on active future unannounced seasons, and `ScheduleDatePreviewSheet` previews them on target dates with a «غير مُعلَن للزوار بعد» / "Not yet announced to visitors" chip.
  4. **Deviations from `.agy-plan.md`:**
     - Generalized `FieldDef.showWhen` in `admin_schema.dart` from `MapEntry<String, List<String>>?` to `MapEntry<String, List<Object>>?` (`MapEntry('announceUpcoming', [true])`) instead of `MapEntry('announceUpcoming', true)` so `DocEditor._isShown` and `collect()` handle string and boolean conditions uniformly.
     - `isSeasonAnnounced` checks `now.isBefore(startsAt)` and `!seasonEndedBeforeToday(s, now)` rather than `isSeasonActiveOnDay(s, now)` (which expects `tz.TZDateTime` and would treat an 18:00 start as active from 00:00 and drop seasons between `endsAt` and Cairo midnight).
     - `tool/push_daily.js` function is `runDailySeasons` (not `checkSeasons`), and `firestore.rules` `validSeason(d)` sits at lines 423–434.
     - Added `test/season_announce_test.dart` and `test/season_announce_admin_test.dart` alongside updating `test/duplicate_doc_test.dart`, `tool/push_daily.test.mjs`, and `tool/rules_test/rules.test.mjs`.
- **Consequences:** Zero data migration needed; existing/seeded seasons behave identically, new seasons stay draft-hidden until ready (or `announceFrom`), and active seasons never fail to go live on `startsAt`.

## ADR-098 — #163: Validity Window (`validFrom` / `validUntil`) for Regular Liturgies and Meetings (`feat/163-schedule-validity-window`)

- **Context:** Issue #163: Regular weekly liturgies (`seasonKey == null && date == null`) and weekly meetings (`weekday != null`) previously stayed active forever, so seasonal/temporary schedules (e.g., summer-only liturgies or academic-term meetings) had to be toggled manually.
- **Decision:**
  1. **Models, rules & validation (`lib/domain/models.dart`, `firestore.rules`, `admin_schema.dart`, `admin_validators.dart`):** Added optional `validFrom` and `validUntil` (`DateTime?`, Firestore `Timestamp`, edited via `FieldType.date`) to `Liturgy` and `Meeting`, with zero data migration (`null`/absent = year-round). Added `'validFrom', 'validUntil'` to `validLiturgy` and `validMeeting` allow-lists in `firestore.rules` with `changed`-gated `optTimestamp` checks (outside `ownMeeting` regex), keeping worst-case whole-doc `meetings` writes under 1,000 expressions. `validateDocument` rejects `validUntil < validFrom` on Cairo calendar dates (`endDateBeforeStart`). `DocEditor` hides and clears `validFrom`/`validUntil` on `liturgies` whenever `seasonKey` or `date` is set. `isExpiredAdminDoc` treats regular liturgies and weekly meetings with `validUntil` before today (Cairo) as expired so `/admin` lists render the «منتهي» / "Expired" pill automatically.
  2. **Pure domain & UI consumers (`lib/domain/schedule.dart`, `cards.dart`, `mass_schedule_page.dart`, `education_page.dart`, `item_detail_page.dart`, `site_search.dart`, `assistant_context.dart`, `schedule_date_preview.dart`, `notify_providers.dart`):** Added `isWithinValidityDates` (inclusive Cairo calendar-day bounds via `CairoTime.calendarDate`) and shared `nextValidWeeklyStart`. Applied only to regular weekly liturgies (`seasonKey == null && date == null`) and weekly meetings (`weekday != null`); ignored on one-off dated or seasonal liturgies. Wired into `_matchesDay`, `regularLiturgiesForTab(..., now:)`, `vespersAndPraise(..., now:)`, `nextLiturgyOccurrence`, `MassSchedulePage` (`LiturgyCard` shows subtle «حتى {d}» / `Until {d}` pill when active with `validUntil`), `EducationPage`, `ItemDetailPage` (shows validity date fact row; hides «ذكّرني» / «أضف للتقويم» and shows «متوقف حاليًا» when `nextStart == null`), `computeMeetingOccurrences` + WorkManager `PlannerSnapshot` (`validFrom?.toUtc().toIso8601String()` / `validUntil?.toUtc().toIso8601String()`), `site_search`, `assistant_context`, and `ScheduleDatePreviewSheet`.
  3. **Cloudflare Worker (`tool/push_reminders.js`):** Added `isWithinValidity(doc, dayIso)` using `toCairoIsoDate(...)` and applied it to regular weekly liturgies, weekly meetings, and `activeEventKeys` (pruning expired regular liturgies/meetings whose `validUntil < todayCairoIso`).
- **Consequences:** Temporary or seasonal weekly services and meetings start and stop automatically on Cairo calendar boundaries across web, Android local notifications, and Cloudflare Worker push planning without affecting year-round items or seasonal/one-off liturgies.

## ADR-099 — #164: Scheduled Show/Hide (`startsAt` / `endsAt`) for Custom Pages and Category Entries (`feat/164-scheduled-pages-entries`)

- **Context:** Issue #164: Custom pages (`CustomPage`) and section entries (`CategoryEntry`) previously only had a manual `visible` toggle, forcing admins to stay awake or remember to manually toggle time-bound pages (e.g. feast campaigns, trip signups) on and off.
- **Decision:**
  1. **Domain models & pure schedule helper (`lib/domain/custom_content.dart`, `lib/domain/models.dart`):** Added optional `DateTime? startsAt, endsAt` to `CategoryEntry` and `CustomPage` (no data migration: `null`/absent means always visible while `visible == true`). Added `isWithinSchedule(startsAt, endsAt, now)` (inclusive bounds; `now == null` returns `true` for backward-compatible unit tests) and optional `{DateTime? now}` to `publicPages`, `entriesOf`, `sectionPages`, `featuredPages`, `isCategoryNonEmpty`, `publicNonEmptyCategories`, and `BuiltInSections.isNonEmpty`. Added `isScheduledAdminDoc` alongside `isExpiredAdminDoc` for `pages` and `entries`.
  2. **Rebuild-efficient provider wiring (`lib/state/providers.dart`) & public consumers:** Added `customScheduleStateKey` (`lib/domain/custom_content.dart`) and `customScheduleNowProvider` using `nowProvider.select(...)` keyed on `(hasValue, customScheduleStateKey(...))` so `AppShell`, `HomePage`, and `customPagesProvider` never rebuild on 30 s `nowProvider` ticks unless `now` crosses an actual `startsAt` (`>=`) or `endsAt` (`>`) of a loaded page or entry. Wired into `CustomPageView` (unscheduled/expired → `ContentUnavailable` + `setDocumentRouteMeta(..., indexable: false)`), `CategoryPage`, `BuiltInSectionPages`, `linkedBuiltInState`, `HomePage` (`_FeaturedPages` + directory), `AppShell` (`customNavItems` + `parentRouteOf`), `sitemap.dart` (parsing `exportedAt` from `tool/export_public_content.js`; `tool/gen_sitemap.dart` falls back to `DateTime.now().toUtc()`), `site_search.dart`, and `assistant_context.dart` (+ `AssistantPage` `assistantCustomSignature`).
  3. **Admin UX & security rules (`admin_schema.dart`, `admin_strings.dart`, `admin_validators.dart`, `collection_list.dart`, `firestore.rules`):** Added `startsAt` («يظهر من» with Arabic/English helper text explaining that unfinished drafts should leave «ظاهر للزوار» off) and `endsAt` («يختفي بعد») (`FieldType.dateTime`) to `entries` and `pages`; `validateDocument` enforces `endsAt > startsAt` (`endBeforeStart`) using `parseDate`. `CollectionListScreen` renders «مجدول» / `Scheduled` and «منتهي» / `Expired` pills across `_tile`, `_sectionPageRow`, and `_entryRow`, and passes `CairoTime.now()` to `isCategoryNonEmpty` for `emptyCatIds`. Added `'startsAt', 'endsAt'` to `validEntry` and `validPage` allow-lists in `firestore.rules` with `'startsAt' in changed` / `'endsAt' in changed` checks.
  4. **Deviations from `.agy-plan.md`:**
     - Inlined `validDetailsBlock` into `validPageBlock` and inlined the `startsAt`/`endsAt` timestamp checks in `validPage` to preserve expression headroom; verified in the Firestore emulator that 20 legacy blocks + `startsAt`/`endsAt` fits in a single `setDoc`, while 20 full AR+EN `details` blocks + `startsAt`/`endsAt` passes via the 2-chunk `splitSavePayload` write (`DocEditor`'s actual save path) and subsequent `startsAt`/`endsAt` `updateDoc`s.
     - In `assistant_context.dart`, kept `Allowed topics:` listing `publicCategories` (only filtering `publicPages(pages, now: now)` and `entriesOf(c.id, entries, now: now)` in `_customContent`) so existing `assistant_context_test.dart` fixtures with entryless categories stay intact.
     - Kept `parentRouteOf`'s new `DateTime? now` as a 5th optional positional parameter (Dart disallows mixing optional positional and named parameters).
- **Consequences:** Custom pages and section entries publish and expire automatically on Cairo timestamps across the public app, search, AI assistant, and deploy-time sitemap with zero 30 s UI rebuild churn and zero Firestore index or migration requirements.

## ADR-100 — #165: Media Library Reuse (`refs` Tracking) and Owner Orphan Sweep (`feat/165-media-reuse-and-orphan-sweep`)

- **Context:** Issue #165: Admins previously could only upload a new file or paste an external URL in `DocEditor` (`_imageEditor` / `_galleryEditor`), causing duplicate base64 `media/{id}` documents on Spark, while `DocEditor`, `pending_delete.dart`, and the Worker's `purgeExpiredTrash` blindly called `media.delete(mid)` on replacement, permanent deletion, or 30-day trash expiry—unsafe once a `media/{id}` is shared across documents—and leftover orphaned `media/{id}` docs had no in-app cleanup tool.
- **Decision:**
  1. **Ref-safe `media/{id}.refs` tracking (`lib/domain/media.dart`, `lib/data/media_repository.dart`, `doc_editor.dart`, `collection_list.dart`, `pending_delete.dart`):** Extended `MediaRepository` with `upload(..., {String? initialRef})` (writes `refs: [initialRef]` when known or `[]` before new-doc creation), `canAddRef(mediaId, docPath)`, `addRef(mediaId, docPath)` (transaction append; idempotent if already present; throws `MediaRefLimitException` at 20 rather than silently discarding ownership; a no-op on legacy docs without `refs`, so reusing a legacy photo never seeds an incomplete `refs` list), `removeRef(mediaId, docPath)`, `releaseDocMediaRef(mediaId, docPath)` (re-checks committed `mediaContentCollections` and `admin_revisions` before deleting when `refs` becomes empty, protecting concurrent new-doc saves), `delete(mediaId)` (transactionally refuses with `MediaReferencedException` if `refs` is non-empty or any committed doc/revision references `mediaId`), `setRefs(mediaId, refs)` (deduplicates, throws `MediaRefLimitException` past 20), `listPage({limit = 12, startAfterId})`, and `MediaCache.put`. Added `DocEditor.onSaveWithId` (wired in `CollectionListScreen`), pre-save 20-ref enforcement (pre-attaching `addRef` on existing docs before content write and checking `canAddRef` on new docs), per-chunk `addRef` attachment right after each `splitSavePayload` chunk commits, and ref-safe rollback (`releaseDocMediaRef` when `initialRef` was attached; `delete` re-checking committed docs/revisions otherwise). Replaced blind `media.delete(mid)` in `DocEditor` and `pending_delete.dart` (which deletes `admin_revisions/{col}__{id}` first) with `releaseDocMediaRef(mid, '$col/$docId')`.
  2. **Paginated «من المكتبة» picker (`lib/ui/admin/media_picker_dialog.dart`, deferred admin chunk):** Added `imageLibraryBtn` and `galleryLibraryBtn` to `DocEditor`. Opens responsive `MediaPickerDialog` (`limit: 12` + «تحميل المزيد»), reusing `MediaCache` and dropping `previewBytes` from `_items` after hydrating cache (`withoutPreviewBytes()`), hiding very recent (`< 15 min`) unsettled uploads with empty/missing `refs` via `isSelectableInMediaPicker`, marking items at the 20-ref limit (`mediaRefLimitBadge` / `mediaRefLimitReached`), showing `w × h`, KB, upload date, and «مستخدمة في N عنصر» / «صورة قديمة», and attaching `addRef` on save with zero duplicate upload.
  3. **Owner-only Orphan Sweep (`lib/domain/media_audit.dart`, `lib/ui/admin/media_sweep_card.dart`, `advanced_owner_screen.dart`):** Pure-Dart scanner `findOrphanedMediaIds`, `computeMediaRefsMap` (deduplicated across both `allDocs` and `allRevisions` owning docs from `previous` / `pendingPreRevert`, omitting overflowed `> 20` items from backfill rather than truncating), and `auditMediaLibrary` (skipping unreferenced uploads `< 15 minutes` old via `isProtectedRecentMedia`). In `AdvancedOwnerScreen`, «تنظيف الصور غير المستخدمة» runs «فحص الصور» across all 10 `imageCollections` (including 30-day trash via `AdminBackend.getCollectionOnce`) + `admin_revisions` + `media/` in pages of 20, displays stats, reclaimable KB/MB, and orphan thumbnails, batch-deletes confirmed orphans in chunks of 20 (`confirmNamedAction`) after re-auditing live docs/revisions and respecting `MediaReferencedException`, and offers «تحديث روابط الصور» which re-audits live usage immediately before writing `setRefs`.
  4. **Tightened Firestore rules (`firestore.rules`):** Added `validMediaRefs` (list ≤ 20 `'<col>/<docId>'` strings) and an `isRefsOnly` fast path in `validMedia` verifying `dataBase64`, `contentType`, `createdAt`, and `createdBy` remain unchanged when updating only `refs`.
  5. **Deviation from plan — Ref-safe Worker 30-day trash purge (`tool/push_daily.js`, `tool/firestore_rest.js`):** The initial plan deferred Worker changes, but `purgeExpiredTrash` previously issued blind `DELETE media/{id}` calls for expired trash documents, which would break shared or legacy ref-less photos once media reuse shipped and the Worker was deployed. Updated `purgeExpiredTrash` to load `admin_revisions` (`listCollectionPage`), delete the expired doc's own `admin_revisions/{col}__{docId}` if present, `batchGetDocs` its inline `media/{id}` docs, remove `<col>/<docId>` from `refs`, delete `media/{id}` (with `updateTime` precondition) only when `refs` is present and becomes empty and no other `admin_revisions` snapshot references it, skip legacy ref-less `media/{id}` docs for Owner Sweep, and reserve worst-case subrequests for revision reads, `batchGetDocs`, and per-media writes/deletes.
- **Consequences:** Existing `media/` docs without `refs` remain safe during edits, permanent deletes, and daily Worker purges until backfilled or swept, photos can be reused across up to 20 cover/gallery/revision owners at zero extra storage cost, and owners can safely reclaim Spark Firestore storage without risking trashed, revision-pinned, concurrently linked, or newly uploaded draft photos.

## ADR-101 — #169: Quiet Hours UI on `/notifications` & Backend Alignment (`feat/169-quiet-hours-ui`)

- **Context:** Issue #169: Quiet hours (`QuietHours(from: '22:00', to: '07:00')`, `quietHoursEnabled: true`, `remindersRespectQuietHours: false`) existed in `PushPrefs` (`lib/domain/push.dart`), `NotifyPlanner` (`lib/domain/notify_plan.dart`), and the Web Service Worker (`web/firebase-messaging-sw.js`, `web/push_client.js`), but `/notifications` had no visitor UI and `PushPrefsNotifier` had no setters. An audit also uncovered 5 alignment bugs: (1) `'23:00'` fallback in `web/firebase-messaging-sw.js` and `web/push_client.js` vs `'22:00'` in Dart; (2) `remindersRespectQuietHours` defaulting to `true` in `lib/core/push_env*.dart`, `web/push_client.js`, and omitted SW records vs `false` in Dart `PushPrefs`; (3) `clearAll()` in `notifications_page.dart` building a fresh `PushPrefs` override that dropped custom quiet hours; (4) `PushMessaging.handleIncomingMessage` (`lib/data/push_messaging_io.dart`) ignoring stored quiet hours on remote Android FCM messages; and (5) `NotifyPlanner._listen` (`lib/state/notify_providers.dart`) re-running FCM topic sync even on quiet-hours-only changes.
- **Decision:**
  1. **State & topic-sync guard (`lib/state/providers.dart`, `lib/state/notify_providers.dart`, `lib/ui/widgets/app_shell.dart`):** Added `setQuietHoursEnabled`, `setQuietHours`, and `setRemindersRespectQuietHours` to `PushPrefsNotifier`. Guarded `NotifyPlanner._listen` so `_runTopicSync` fires only when `!setEquals(prev.types, next.types) || prev.lang != next.lang`, while `scheduleReplan()` continues running on every `PushPrefs` change. Updated `AppShell.initState` to check `widget.isWeb ?? kIsWeb` for `_initWebPush` so reactive `pushEnv.syncQuietHours` works identically in production and VM widget tests, and guarded `AppShell`'s post-frame web-push callback with `mounted` checks and a fresh `ref.read(pushPrefsProvider)` read after `await web_push.loadLibrary()`.
  2. **Deferred `/notifications` UI (`lib/ui/pages/notifications_page.dart`):** Placed «ساعات الهدوء» / "Quiet hours" between the notification-types card and «تذكيراتي» with all new strings kept strictly inside `notificationsPageStrings` (`0` UI bytes added to `main.dart.js`). On iOS Web/PWA (`isWeb && os == InstallOs.ios`), renders `notificationsIosFocusNote` instead of non-functional web toggles (iOS WebKit ignores `silent: true`). Otherwise renders master `SwitchListTile` (`Key('quietHoursEnabledSwitch')`, platform-specific subtitle), `Wrap` 12h AM/PM From/To pickers (`Key('quietHoursFromBtn')`, `Key('quietHoursToBtn')`, `alwaysUse24HourFormat: false`, rejecting `from == to` with a SnackBar), and secondary `SwitchListTile` (`Key('quietHoursRemindersSwitch')`, resolving open decision #18). On native iOS (`!isWeb && defaultTargetPlatform == TargetPlatform.iOS`), keeps the toggles enabled (foreground pushes and local daily notifications still honor quiet hours) and renders `quietHoursIosNativeNote` (`Key('quietHoursIosNativeNote')`) below the card noting that background APNs alerts (`aps.alert` + `sound: 'default'` from `tool/push_sender.js`) are presented directly by iOS without invoking `handleIncomingMessage`, so users needing full background silence should use iOS Focus Mode (no Notification Service Extension added).
  3. **Backend alignment & dedicated Android silent channel (`lib/domain/notify_plan.dart`, `lib/data/local_notifications.dart`, `lib/data/push_messaging_io.dart`, `lib/core/push_env*.dart`, `lib/data/web_push_repository.dart`, `web/firebase-messaging-sw.js`, `web/push_client.js`):** Aligned `'22:00'` and `remindersRespectQuietHours: false` across all Dart and JS layers; fixed `clearAll()` to use `prefs.copyWith(types: const {}, ...)`; updated `isWithinQuietHours` in `web/firebase-messaging-sw.js` to evaluate `Africa/Cairo` wall-clock minutes via cached `Intl.DateTimeFormat(..., { timeZone: 'Africa/Cairo', hourCycle: 'h23' }).formatToParts` (falling back to `getHours()`/`getMinutes()` if `Intl` fails); extracted pure `shouldSilencePush(now:, prefs:, isPersonalReminder:)` and wired `PushMessaging.handleIncomingMessage` to reload `SharedPreferences` (`sp.reload()`), evaluate stored `church_portal_push` inside a fail-open `try/catch` (defaulting `isSilent = false` and reporting via `ErrorReporting.capture` on error so alerts are never dropped), and post silenced pushes via a new dedicated Android channel `NotificationChannels.announcementsSilent` (`'church_announcements_silent'`, `Importance.low`, `playSound: false`, `enableVibration: false`, `silent: true`) without modifying existing immutable channel IDs.
- **Consequences:** Visitors can manage quiet hours and personal-reminder opt-in directly on `/notifications` across Android, native iOS (with clear background-APNs limitation notice), and non-iOS Web without adding UI weight to `main.dart.js`; quiet-hours changes cause 0 Firestore reads/writes and 0 redundant Android FCM topic syncs; existing Android installs immediately honor silence on incoming FCM pushes via `church_announcements_silent`, and Web Push quiet hours evaluate `Africa/Cairo` time consistently with Dart.

## Live QA Bugfix Pass (`fix/live-qa-bugs-1-2-3-5` — Bugs #1, #2, #3, #5)

- **Bug #1 — Web Push Inbox Empty State (`lib/ui/pages/notifications_page.dart`):** Updated `_WebPushInboxSectionState` to render «سجل الإشعارات المستلمة» and `notificationsInboxEmptyCard` («لا توجد إشعارات سابقة في هذا المتصفح.») for all web visitors once `!_loading` regardless of `Notification.permission`, hiding «مسح السجل» when empty, staying hidden on non-web, rebinding `inboxEvents` in `didUpdateWidget`, and deduplicating by non-empty `nid`.
- **Bug #2 — Admin Save `Source.server` Post-Commit Readbacks (`lib/data/admin_repository.dart`):** Added `static const _serverGet = GetOptions(source: Source.server)` to the 4 post-commit `.get()` readbacks in `_commitFreshAndReadUpdatedAt`, `saveRevision`, and `revertWithRevision` so active `snapshots()` local watch cache cannot cause false `StaleDocumentException` or stale revision readbacks after committed writes.
- **Bug #3 — Global Arabic Flexible Date Parser (`lib/domain/date_input.dart`, `lib/core/date_localizations.dart`, `lib/app.dart`):** Added pure-Dart `parseArabicFlexibleDate` (stripping bidi marks, normalizing Arabic-Indic/Persian/Latin digits, supporting `d/M/yyyy`, `d-M-yyyy`, `yyyy/M/d`, `yyyy-M-d` with day-first ambiguity, rejecting 2-digit years and mixed separators, validating calendar rollover in UTC and returning local `DateTime`) and `ArabicFlexibleDateLocalizationsDelegate` explicitly forwarding every `MaterialLocalizations` member without `noSuchMethod`, wired via `appLocalizationsDelegates` in `lib/app.dart` while keeping English `M/d/y`.
- **Bug #5 — Katameros Live API Fallback, 11-Day Mobile Offline Cache & 404 vs Network Error UI (`lib/domain/readings.dart`, `lib/data/readings_store.dart`, `lib/state/notify_providers.dart`, `lib/ui/pages/readings_page.dart`):** Added `bibleBooksEn`, `formatKatamerosApiDate`, and `DayReadings.fromKatamerosApi`; introduced `ReadingsFetchResult` (`ReadingsLoaded`, `ReadingsNotAvailable`, `ReadingsNetworkError`), Tier 2 live fallback to `api.katameros.app` on Hosting `404`/`410` only (sending `Accept: application/json` only for CORS-safelisted GET, caching `200` results, never caching `404`s), `close()`, and 11-day (`yesterday`..`+9`) `prefetchUpcomingDays`; moved `/readings` error strings to deferred `readingsPageStrings`, used `_ReadingsErrorKind` for live AR ↔ EN toggle updates, and branched `notAvailable` (`Icons.event_busy_rounded` + "Go to today" / "Retry" on today) vs `networkError` (`Icons.wifi_off_rounded` + Retry).

### Follow-up Fix: Post-Commit Transactional Server Readback (`fix/admin-post-commit-readback`, supersedes Bug #2 `_serverGet` mechanism in PR #210)
- **Context:** Live QA on `2447d61` reproduced false `StaleDocumentException` (`staleDocError`) 3/3 times on `/admin` → Seasons (`seasons/nativity-2027`) even though each write committed to Firestore (`«رجّع آخر حفظ»` was also absent because `saveRevision` never ran after `onSaveFresh` threw).
- **Cause:** On `@firebase/firestore` Web, `docRef.get(GetOptions(source: Source.server))` uses `__PRIVATE_firestoreClientGetDocumentViaSnapshotListener` (`QueryListener(..., { waitForSyncWhenOnline: true })`). When `DocEditor.watchDoc` / `CollectionListScreen.watch` already holds an active `snapshots()` target, a `runTransaction` `Commit` RPC resolves before the Watch stream delivers the commit notification, so `get(Source.server)` immediately returns the pre-transaction snapshot with `fromCache == false` and triggers `sameTimestamp` / `!_matchesExpectedDoc` mismatch.
- **Decision:** Replace the 4 post-commit `.get(_serverGet)` calls in `AdminRepository` (`_commitFreshAndReadUpdatedAt`, `saveRevision`, `revertWithRevision`) with `_getServerDoc(ref)` (`db.runTransaction((tx) => tx.get(ref))`), which issues a direct `BatchGetDocuments` RPC and bypasses `QueryListener` cache. Verified in headless Chrome against Firestore Emulator (`5/5` consecutive `saveFresh` writes passing with active `watch` + `watchDoc` listeners) and in `tool/rules_test` against `firestore.rules` (confirming read-only `runTransaction` `VerifyMutation` succeeds for `editor` on existing docs, missing docs, and `ownerOnly` `admin_revisions` docs).

### Admin UX Polish (`fix/admin-ux-polish`)
- **Fixes (all inside deferred `/admin` chunk):** (1) `DocEditor.save()` catch skips `_deleteMedia` / pre-attached ref release on `StaleDocumentException` as well as `TimeoutException`; (2) `_getServerDoc` adds a 15 s timeout and `_commitFreshAndReadUpdatedAt` (plus `saveRevision`/`revertWithRevision` post-commit reads) treats a post-commit read timeout as saved so `_saving` always clears; (3) `adminAccess(uid)` awaits `currentUser.getIdToken()` first and retries `get(Source.server).timeout(15s)` 2x (400 ms, 800 ms) before surfacing `adminCheckFailed`; (4) `AdminPage` passes `initialData: repo.auth.currentUser` to `StreamBuilder` and ignores transient `null` while `currentUser` is non-null; (5) `DocEditor._markDirty()` and field mutators compute dirty via `changedFields(_initialValues, collect()).isNotEmpty` + `_hasPendingUploads`; (6) `NotificationsAdminSection._markDirty()` computes `changedFields(_initialPush, _collectPushMap()).isNotEmpty` so expanding templates or re-selecting the same dropdown option does not mark dirty; (7) `AdminStateSwitch` wraps only `Switch` in `Directionality(textDirection: TextDirection.ltr)` so knob-right = ON in RTL without altering labels. Tests in `test/admin_ux_polish_test.dart`.

## ADR-102 — Phase 7 PR 7.2 (`#143` PR 1b): Tighten Firestore Public Reads (`fix/p7-2-firestore-rules-143`)

- **Context:** With the ADR-094 backfill (`0 docs need backfill`), `publicContentQuery` rollout (`PR #209`), Android `1.0.7+8` preparation (`4d2b350`), `PR 7.1` (`#215` / `a0b9515`), and live **Owner Checklist A** complete (`/app/android/version.json` serving `minSupportedBuild: 8`; `settings/features` updated with `installApkVersion = "1.0.7"`, Release APK URLs, and `installApkBuild = 8`), hidden (`visible == false` / `seasons` `active == false`) and soft-deleted (`deletedAt != null`) docs remained readable via unauthenticated Firestore REST calls because `firestore.rules` still allowed bare public reads on `contentCollections()` and `/pages/{docId}`.
- **Decision:**
  1. **Split `/seasons/{docId}` cleanly (`firestore.rules`):** Added a dedicated `match /seasons/{docId}` block requiring `isAdmin() || (resource.data.active == true && resource.data.deletedAt == null)` on read and `isAdmin() && validContent('seasons', request.resource.data)` on write, and gated `match /{col}/{docId}` with `col in contentCollections() && col != 'seasons'` before `isAdmin()` so `seasons` documents with `active: false, visible: true` can never fall through to the generic `visible == true` branch.
  2. **Literal field checks on `contentCollections()` (`col != 'seasons'`) and `/pages/{docId}`:** Replaced open public reads with `isAdmin() || (resource.data.visible == true && resource.data.deletedAt == null)` using direct property accesses (never `.get()` or bracket indexing) so Firestore's static `list` query planner validates `publicContentQuery` (`where('visible', '==', true).where('deletedAt', '==', null)`) while rejecting hidden docs, soft-deleted docs, docs missing `deletedAt`, and bare unfiltered collection lists. Draft `alerts` (`active: false, visible: true, deletedAt: null`) stays readable, and `/media/{mediaId}` `get` plus non-`notifications` `/settings/*` reads stay public.
  3. **Emulator regression matrix (`tool/rules_test/rules.test.mjs`):** Added `#143 PR 1b` emulator tests covering unauthenticated and signed-in non-admin vs `editor`/`owner` admin reads across all 11 content collections + `pages`, including draft `alerts` and `seasons` `active: false, visible: true` non-fallthrough, while keeping worst-case 1,000-expression write suites green.
- **Consequences:** Closes `#143` rules tightening once deployed; unauthenticated REST `GET` and unfiltered `runQuery` on hidden, soft-deleted, or un-backfilled docs fail with HTTP `403`, while `isAdmin()` and `publicContentQuery` continue working cleanly (verify live via **Owner Checklist B** immediately after deploy).

## ADR-103 — Phase 7 PR 7.3: Web Cold-Load Perf, `_col` Watchdog & `#122` Chunk Recovery (`perf/p7-3-web-perf-and-122`)

- **Context:** `web/index.html` still emitted unused `modulepreload` hints for `firebase-auth.js` and `firebase-app-check.js` on public visits and set `fetchpriority="high"` on a hidden `display:none` `hero_poster.webp` `<img>` instead of `flutter_bootstrap.js`. Meanwhile, `FirestoreRepository._col` (`alerts`, `meetings`, `activities`, `facilities`, `priests`, `milestones`, `saints`) used `_guard` on bare `.snapshots()`, which let cold empty persistence caches emit `[]` (flashing `EmptyState` on slow links) or stall indefinitely instead of timing out cleanly (`TimeoutException`) like `liturgies` and `seasons` (`ADR-089`). Separately, `#122` reported an infinite `CircularProgressIndicator` in `DeferredLoader` when `window.location.reload()` did not unload the tab, when a single tab survived across deploys (unscoped `'1'` `sessionStorage` flag), or when tapping Retry re-ran `widget.loadLibrary()` on a stale `'not loaded'` bundle.
- **Decision:**
  1. **Trim preloads & prioritize bootstrap (`web/index.html`, `test/pagespeed_test.dart`):** Removed `firebase-auth.js` and `firebase-app-check.js` `modulepreload` tags while keeping `firebase-app.js` and `firebase-firestore-pipelines.js` (`firebase_core_web` 4.1.0 boot requirement) and eager `sentry_flutter` boot init. Removed `fetchpriority="high"` from the hidden `display:none` `hero_poster.webp` `<img>` and added `fetchpriority="high"` to `<script src="flutter_bootstrap.js" async ...>`.
  2. **Generalize `guardTimeSensitive` / `_watchTimeSensitiveCol` to `_col` (`lib/data/content_repository.dart`, `test/stream_watchdog_test.dart`):** Added optional `sort` support to `_docs` and `_watchTimeSensitiveCol`, and backed `_col` with `_watchTimeSensitiveCol` (`snapshots(includeMetadataChanges: true)` + `guardTimeSensitive`). Warm non-empty caches emit at `0 ms`, cold empty caches stalling `> 8 s` emit `TimeoutException` (`ErrorState` + Retry while keeping the stream subscribed for server recovery; `AlertBanner` continues ignoring errors silently via `.value`), unseeded DBs still fall back to `seed`, and server-confirmed empty collections emit `[]`.
  3. **Bounded bundle-scoped `#122` recovery (`lib/ui/widgets/deferred_loader.dart`, `deferred_chunk_policy.dart`, `deferred_chunk_reload_web.dart`, `deferred_chunk_reload_stub.dart`, `test/deferred_loader_test.dart`):** Added `activeBundleIdFromUrls` to scope `church_portal_deferred_reloaded` in `sessionStorage` to the active `main(.<hash>)?.dart.js` script URL (so subsequent deploys get one auto-reload), bounded reload waiting in `_DeferredLoaderState` with a `4 s` `Timer` (cancelled in `dispose()` and `didUpdateWidget()`) falling back to `ErrorReporting.capture` + `ErrorState`, and updated `_retry()` so `isStaleDeferredChunkError` (`'not loaded'`) triggers `forceReloadStaleDeferredChunk()` (`window.location.reload()`) rather than re-invoking `widget.loadLibrary()`.
- **Consequences:** Less cold-load preload contention, consistent 8 s watchdog recovery across all 9 seeded Firestore collections, and resilient deferred-chunk mismatch recovery without hanging spinners, while keeping `main.b8f6c018d767.dart.js` `gzip -9` at `1,347,978 B` (`+51,022 B` headroom below `1,399,000 B`, `0` deferred leaks, `0` new deferred routes).

## ADR-104 — Phase 7 PR 7.4: Empty Service Detail Fallback & Admin Hint (`fix/p7-4-empty-service-fallback`)

- **Context:** Live `facilities` docs for `nursery`, `employment`, and `library` hold `'… — التفاصيل في انتظار تأكيد الكنيسة.'` in `descAr`, which `stripPendingPlaceholders` strips to `''`. Because item detail pages are opt-out (`detailsEnabled` defaults to `true`, ADR-021), those cards linked to empty `/public-services/<id>` detail pages with `DetailsLink` and entered `sitemap.xml` even though they had no detail content.
- **Decision:**
  1. **Placeholder parity & single-choke-point predicate (`lib/domain/models.dart`, `lib/domain/item_detail.dart`, `lib/domain/site_search.dart`, `lib/ui/widgets/cards.dart`, `lib/ui/pages/public_services_page.dart`, `lib/ui/pages/item_detail_page.dart`, `lib/ui/admin/collection_list.dart`):** Applied `stripPendingPlaceholders` to `Facility.hoursAr` / `hoursEn` in `Facility.fromMap`. Added pure `facilityHasDetailContent(Facility)` (true when any of `descAr/En`, `hoursAr/En`, `phone`, `image`, `detailsAr/En`, `extraFields`, `gallery`, `contactPhone`, `whatsapp`, `whatsappUrl`, `facebookUrl`, `youtubeUrl`, `instagramUrl`, `externalUrl`, or `contactNoteAr/En` is non-empty) and `detailItemHasContent(Object)`. Wired into `detailStateFor(..., hasContent: ...)`, `detailItemOpens`, `cardDetailPath(..., hasContent: ...)`, `_FacilityCard`, `ItemDetailPage`, `searchSite`, and Admin `itemPublicPathFor`. No new Firestore fields or collections (`firestore.rules` and `tool/gen_seed.py` untouched).
  2. **Admin visibility & live hint (`lib/ui/admin/admin_schema.dart`, `lib/ui/admin/doc_editor.dart`, `lib/ui/admin/admin_strings.dart`):** Added `facilities`-scoped `_facilityDetailsEnabledField` hints and a reactive `ListenableBuilder` warning banner (`Key('facility-empty-detail-hint')`, `facilityEmptyDetailHint` string kept strictly in deferred `admin_strings.dart`) inside `DocEditor` whenever editing a `facilities` doc whose live draft + pending uploads (`_pending['image']` / `_gallery['gallery']`) or `extraFields` rows lack detail content.
- **Consequences:** Empty/placeholder public services remain visible on `/public-services` without dead `DetailsLink`s or clickable cards, direct links `/public-services/<id>` return `ContentUnavailable` (`noindex`), `searchSite` links to `/public-services`, `sitemap.xml`, related items, and admin "Open on site" omit them automatically, and filling any qualifying field re-enables the page immediately with zero extra switches (`main.032b1889d424.dart.js` `gzip -9 = 1,348,478 B`, `+50,522 B` headroom under `1,399,000 B`, `0` deferred leaks).

## ADR-105 — Phase 7 PR 7.5: Public UX Fixes (Bidi, Drawer, `ScheduleTab.all`, `/clinics` 404) & `#160` Revert Copy (`fix/p7-5-public-ux-revert-copy`)

- **Context:** Five remaining Part A launch blockers: (1) RTL scripture reference chips in `readings_page.dart` (`1 كورنثوس 12: 1-11`, `متى 10:24-33`) suffered bidi reordering of verse ranges; (2) `_AppDrawer` header in `app_shell.dart` placed inline search and close `IconButton`s beside the church name, squeezing it to `117 px` and clipping at `320`/`390 px`; (3) `MassSchedulePage` preselected today's weekday chip and listed all vespers regardless of selected tab (showing an `EmptyState` when empty); (4) `/clinics` and `/clinics/:id` silently redirected to `/` instead of returning 404; and (5) `#160` «رجّع آخر حفظ» dialog copy led with discarding unsaved edits instead of clearly stating it restores the previous saved version before `{u}`'s save at `{t}`.
- **Decision:**
  1. **Scripture bidi & mobile drawer (`lib/ui/pages/readings_page.dart`, `lib/ui/widgets/app_shell.dart`):** Added `formatBidiScriptureRef` wrapping the trailing numeric chapter/verse range in Unicode LTR isolate (`\u2066...\u2069`) for RTL on both Katameros cards and Daily Verse chips; moved `_AppDrawer` header search/close buttons into a top action row above the seal + `maxLines: 4` church title row.
  2. **`ScheduleTab.all` & tab-filtered vespers (`lib/domain/schedule.dart`, `lib/ui/pages/mass_schedule_page.dart`):** Added `ScheduleTab.all` («الكل» / `"All"`) as the first enum value and unconditional initial tab, added `vespersAndPraiseForTab` (deriving weekday via `CairoTime.calendarDate(l.date!).weekday` for dated one-offs, with `order` tie-breaker), and hid «صلوات العشية والتسبحة» when empty for the selected tab.
  3. **`/clinics` 404 & `#160` copy (`lib/router.dart`, `lib/domain/custom_content.dart`, `firebase.json`, `lib/ui/admin/admin_strings.dart`):** Removed `/clinics` and `/clinics/:id` redirects and Hosting rewrite entry (keeping `firestore.rules` `clinics` legacy allow-list keys untouched) so they render `NotFoundPage` (`noindex`); updated `revertConfirmSummary`, `revertConfirmSummaryDiscardUnsaved`, and `revertSavedMeta` to state restoring the previous saved version before `{u}` saved on `{t}` first.
- **Consequences:** Closes the final Part A UX and copy blockers (`PR 7.5`) ahead of the Part A Launch Exit Gate.

## ADR-106 — Phase 7 PR 7A: Static Per-Route `.html` OG Shells (`#108`), Verse/Passage Share (`#110`), Native Share Sheet (`#118`) & Selectable Readings (`#121`) (`feat/p7a-share-and-og-previews`)

- **Context:** Social crawlers (WhatsApp, Facebook, iMessage) do not run Flutter Web JavaScript, so sharing any sub-route displayed the generic `/` preview (`#108`). Additionally, Verse of the Day sharing on `/readings` sent only `"آية اليوم\n<url>"` without the verse text or reference (`#110`), share buttons only copied links instead of opening the OS share sheet on supported browsers/Android (`#118`), and Katameros passages could not be text-selected or copied individually (`#121`).
- **Decision:**
  1. **Deploy-time static `.html` OG shells (`tool/gen_og_shells.mjs`, `tool/build_sitemap.sh`, `.github/workflows/deploy.yml`, `firebase.json`):** Clones the built `build/web/index.html` into extensionless `.html` files for every indexable static route, public non-empty `/section/<slug>`, public scheduled `/page/<slug>`, open item detail route (honoring section switches and `facilityHasDetailContent`), and `/readings/<date>` JSON file under `build/web/data/readings`, keeping `<base href="/">`, `#splash`, and `flutter_bootstrap.js` intact for human visitors while rewriting `<title>`, `description`, `og:*`, `twitter:*`, and `<link rel="canonical">` with HTML-escaped values and safe `https://` or `/og-image.jpg` images. Added `**/*.html` `Cache-Control: no-cache, no-store, must-revalidate` in `firebase.json` while `cleanUrls: true` serves matching files ahead of SPA rewrites ($0 cost, no Cloudflare Worker, `0 B` main bundle delta).
  2. **Pure share formatters (`lib/domain/share.dart`, `lib/core/document_lang.dart`):** Moved/exported `kCanonicalOrigin` from `lib/domain/share.dart` (re-exported by `document_lang.dart` to prevent symbol ambiguity) alongside `canonicalShareUrl`, `formatVerseShareText` (`«{verse}»\n{ref}\n{url}`), and `formatPassageShareText` (zero tracking parameters).
  3. **Native share with clean clipboard fallback (`lib/core/launch.dart`, `share_web.dart`, `share_stub.dart`, `MainActivity.kt`, `lib/ui/widgets/cards.dart`, `lib/ui/pages/readings_page.dart`):** Added `shareOrCopy` + `copyTextWithFeedback` using `navigator.share` (Web) and `Intent.ACTION_SEND` `shareText` via `church_portal/device` (Android), treating user dismissal (`AbortError`) cleanly without touching the clipboard and falling back to `Clipboard.setData` + SnackBar / `SelectableText` error feedback everywhere native share is unavailable.
  4. **Selectable passages & per-passage «نسخ» (`lib/ui/pages/readings_page.dart`):** Wrapped Katameros reading cards and Daily Verse content in `SelectionArea` and added per-passage `copyPassage_<section>_<index>` buttons copying formatted passage text + canonical URL.
- **Consequences:** Rich per-route link previews work on crawlers without Workers or bundle growth, verse/link shares match modern mobile UX across Web and Android, and readers can copy individual reading passages or highlight arbitrary excerpts.

## ADR-107 — Phase 7 PR 7B: Post-Rollover Katameros Link & Tomorrow Badge (`#112`), Localized Readings Header (`#113`), and `#109`/`#114` Verification (`fix/p7b-readings-polish`)

- **Context:** After evening liturgical rollover (18:00 Cairo by default, or Alexandria sunset when configured in `/admin`), `TopEventCard` displays the next liturgical day's Synaxarium commemoration via `liturgicalDayProvider.date`, yet «اقرأ القراءات» (`readKatamerosButton`) still navigated to Cairo civil today (`/readings/<civilIso>`), showing today's readings under tomorrow's commemoration (`#112`). In addition, the date navigation header on `/readings/:date` displayed a raw `YYYY-MM-DD • d/m/y` string instead of localized Gregorian and Coptic dates (`#113`).
- **Decision:**
  1. **Liturgical-day link on `TopEventCard` (`lib/ui/widgets/today_widgets.dart`):** Read `liturgicalDayProvider.select((d) => d.date)` so «اقرأ القراءات» (`readKatamerosButton`) routes to `/readings/<liturgicalIso>` matching the displayed commemoration in both fixed-hour and sunset rollover modes. Bare `/readings` in `lib/router.dart` remains unchanged and redirects to Cairo civil today.
  2. **Localized date header & «قراءات الغد» badge (`lib/ui/pages/readings_page.dart`):** Replaced raw `'$_currentIso • $coptic'` in `_buildDayNavBar` with localized weekday (`weekdayName`), Gregorian date (`formatDate`), and `CopticDate.fromGregorian(_currentDate).format(arabic: isAr)` (`Key('readingsDateHeaderText')`, `softWrap: true` without fixed line clipping), and rejected pre-Coptic-epoch routes before 1 AM in `_tryParseIsoDate` (`noIndex: true`). Added `'tomorrowReadings'` to deferred `readingsPageStrings` (`0 B` main bundle impact) and rendered a high-contrast `Key('tomorrowReadingsBadge')` pill (`pal.onPrimary` on `pal.primary`) when `_currentIso == tomorrowIso`.
  3. **Edge-case test coverage (`#109`, `#114`):** Added explicit regression tests confirming offline outside-window `ReadingsStore.fetchReadings` returns `ReadingsNetworkError` immediately without calling `api.katameros.app` (`Icons.wifi_off_rounded` in UI, `#109`) and overflow date `/readings/2026-13-45` falls back to Cairo civil today with `noindex` (`canonicalUrl: null`, `#114`).
- **Consequences:** Post-rollover commemorations link cleanly to the matching liturgical day's readings with clear `"Tomorrow's readings"` labeling, `/readings/:date` headers are fully localized in Arabic and English across 320/400/1400 px viewports without raw ISO dates, and bare `/readings` continues serving Cairo civil today.

## ADR-108 — Phase 7 PR 7C + PR 7D-1: Flush Hero Verse Guillemets (`#115`), Zero-Rules Contact 11 s Once-Retry (`#111`) & `#119` Live Verification (`fix/p7cd1-guillemets-and-contact-retry`)

- **Context:** On `/`, Arabic `HeroVerse` rendered `'« ${shown.text} »'`, leaving inner spaces before `.` and allowing the closing `»` to wrap onto a standalone line on narrow phones (`#115`; `#116` seal logo remains out of Phase 7 with `needs-device-repro`). On `/contact`, `meta/contact_rate` rejects writes globally within 10 s of another visitor's submission (`#111`), which immediately surfaced a generic failure banner on concurrent submissions without changing `firestore.rules` (`Q5`). Meanwhile, `/notices -> /notifications` (`#119`) needed live verification after Phase 6H (`#198`, `#199`) turned `settings/features.push` on.
- **Decision:**
  1. **Flush Arabic hero guillemets (`lib/ui/pages/home_page.dart`, tests):** Updated `HeroVerse` to render `'«${shown.text}»'` without inner spaces while keeping English `'“${shown.text}”'` unchanged, and updated hero verse widget assertions across `test/daily_verse_test.dart`, `test/verse_english_test.dart`, and `test/content_ready_test.dart`.
  2. **Zero-rules cancellable 11 s once-retry & honest error copy (`lib/ui/pages/contact_page.dart`, `lib/core/l10n.dart`, `test/contact_offline_queue_test.dart`):** Kept `firestore.rules` and `meta/contact_rate` untouched (zero sharded rate docs). When an online `contactQueueProvider.notifier.submit` call throws `permission-denied`, `ContactForm._submit` keeps `_sending = true` (`'sending'`) and the draft intact, waits 11 s (`Timer` cancelled cleanly in `dispose()` so navigating away never triggers a stale retry or post-dispose state update), and retries **once** (where `FirestoreRepository.submitContact` mints a fresh `contact_messages` doc ID and `meta/contact_rate.lastMsgId`). If attempt 2 succeeds, it clears the form only when `_formRevision == submittedRevision` and emits zero Sentry errors; if attempt 2 still fails (including another `permission-denied`, which Firestore also throws for rules validation such as message length or stale category), it logs once via `ErrorReporting.capture` without PII/form text, updates `sendFailed` in `l10n.dart` to show a clear draft-preserving error without falsely claiming the form is "busy", keeps all entered fields/category/consent intact, and re-enables Send.
  3. **`#119` live verification:** Verified live `https://maximos-domadios-church.web.app/notices` redirects to `/notifications` displaying the active notifications UI (`settings/features.push == true`, 0 console errors).
- **Consequences:** Closing guillemets no longer detach onto orphaned lines on narrow phones, concurrent `/contact` submissions recover automatically past the 10 s global cooldown without duplicating messages or dropping drafts, validation `permission-denied` failures never mislead visitors with "busy" copy, and `firestore.rules` remains untouched.

## ADR-109 — Phase 7 PR 7D-2: Assistant Resilience & Unavailable Contact Fallback (`#117`, `#123`–`#126`) (`fix/p7d2-assistant-resilience`)

- **Context:** Five issues affected `/ask`: (1) `#117` left visitors at a dead-end `EmptyState` (`askUnavailable`) without Call / WhatsApp / Contact routes when the assistant was off or App Check was unavailable; (2) `AssistantConversation.ask` called `limiter.record(now)` *before* `_generate()`, burning the visitor's 3/day quota on failed requests (`413`, `500`, timeouts, App Check failures); (3) `#123` returned HTTP `413` on Android without client-side payload trimming, checked `raw.length` (UTF-16 units) instead of UTF-8 byte length in `tool/assistant_worker.js`, left `WorkerAssistantModel` response body reads unbounded in `lib/data/assistant_model_io.dart`, and retried `413`/`forbidden`/`bad_request`; (4) `#124` reported transient `500` high-demand failures and lacked `5xx` backoff tuning or a one-tap retry button on failed chat bubbles; (5) `#125` reported `TimeoutException` events from backgrounded mobile Chrome tabs (`in_foreground: false`) to Sentry; and (6) `#126` retried invalid App Check token rejections without force-refreshing the token via `getToken(true)`.
- **Decision:**
  1. **Shared unavailable contact actions (`lib/ui/widgets/assistant_gate.dart`, `lib/ui/pages/assistant_page.dart`):** Extracted `AssistantUnavailablePage` shared between `AssistantGate` (pre-chunk main bundle) and `AssistantPage` (deferred chunk), adding «اتصال» (`callPhone`), «واتساب» / «قناة واتساب» fallback (`openWhatsApp` / `openUrl`), and «تواصل معنا» (`/contact`) gated by `Sections.contactInfo`, `Sections.socials`, and `features.routeEnabled('/contact')`, with zero new `l10n.dart` keys.
  2. **Quota fairness & `#123` payload protection (`lib/domain/assistant_conversation.dart`, `lib/domain/assistant_quota.dart`, `lib/data/assistant_model_io.dart`, `tool/assistant_worker.js`):** Moved `limiter.record(now)` after non-empty usable output (`answer`, `refused`, `sourceSearch`) with `pending: _inFlight` accounting in `AssistantRateLimiter.check` so overlapping requests cannot slip past caps and updated `DailyUsage.recorded` (`preserveNewer` via `AssistantConversation.ask` tracking `dayBefore`) so late older-day completions after Cairo midnight cannot overwrite a newer day's count while clock-corrected sequential requests still count against the current day. Added surrogate-safe `trimAssistantPayload` (`AssistantRequest` + `AssistantPayloadLimits`, `assistantClientMaxPayloadBytes = 450 * 1024`, dropping oldest `[user, model]` turn pairs first so trimmed history always begins on a user turn, then binary-searching `instruction` to fit), excluded `413`, `too_large`, `response_too_large`, `payload too large`, `request entity too large`, `forbidden`, `assistant worker 403`, `bad_request`, `bad_device`, `bad_json`, `unconfigured`, `global_cap`, `device_cap`, and `ip_cap` from `isRetryableAssistantError`, updated `tool/assistant_worker.js` to measure `new TextEncoder().encode(raw).byteLength` for `maxBodyBytes` (with helper extraction raising Code Health to `10.0`), and updated `WorkerAssistantModel` to share one `45 s` deadline across `postUrl`/`close`/read, preserve HTTP status/code via `AssistantWorkerException` from `_readErrorSnippet` on non-200 responses, and cap `200` reads with `readBoundedWorkerResponse` (`256 KiB` cap).
  3. **Backoff, background-tab timeout suppression, & App Check refresh (`lib/domain/assistant_conversation.dart`, `lib/domain/error_privacy.dart`, `lib/data/assistant_model.dart`, `lib/ui/pages/assistant_page.dart`):** Added `retryDelayFor` (`2x` backoff on `isTransientServerError` `500`/`502`/`503`/`504`/`overloaded`/`high demand`), one-tap «إعادة المحاولة» (`Key('askRetryButton')`) on failed chat bubbles preserving any typed draft in `_input` (`preset == null` clear only), `WidgetsBindingObserver` tracking `hidden`/`paused` (ignoring ephemeral `inactive` transitions) for `isBackgrounded` retry checks and `AssistantFailure.isTimeout` (minification-safe `isTimeoutAssistantError(error)` flag instead of `runtimeType.toString()`) Sentry suppression (`onError`), direct `TimeoutException` handling before HTTP-code substring checks in `isRetryableAssistantError` and `isUserFacingAssistantError` (preventing duration microseconds such as `.413`/`.429` from misclassifying timeouts), and `AssistantModel.refreshToken()` calling `FirebaseAppCheck.instance.getToken(true)` on `isAppCheckError` before retrying once without loosening App Check enforcement.
- **Consequences:** Unavailable `/ask` screens offer working contact alternatives respecting section toggles; failed assistant turns no longer consume daily visitor quota; oversized Arabic payloads are trimmed before transmission and accurately bounded server-side; background-tab timeouts stop creating Sentry noise; and invalid App Check tokens force-refresh cleanly on retry.

## ADR-110 — Phase 7 PR 7E: Muse Admin Polish & `#158` Survivors (`fix/p7e-admin-polish-audit-closeout`)

- **Context:** Three admin UX bugs were identified during Muse QA: (1) picking a date then cancelling `showTimePicker` on `FieldType.dateTime` in `doc_editor.dart` silently discarded the date; (2) `_listBottomPadding` in `collection_list.dart` did not include elevated-Undo FAB clearance (`lastUndoSnackHeight + undoGap`) and `_cancelFabCooldown` / `_FabSnackHeightTracker` did not trigger a rebuild when the Undo SnackBar activated or resized during layout, letting the elevated FAB overlap the last card footer (including `_categoriesBody`) on narrow screens; and (3) `sortAdminDocs` sorted serving priests with `order: null` (`1 << 30`) after departed priests (`order: 1000+`), while `_reorder` did not block cross-status drags in `priests`. Six remaining `#158` minor-audit items also required triage.
- **Decision:**
  1. **`FieldType.dateTime` time-cancel handling (`lib/ui/admin/doc_editor.dart`, `lib/ui/admin/admin_strings.dart`):** When `showTimePicker` is cancelled after `showDatePicker`, `DocEditor._pick` preserves the existing time `(cur.$4, cur.$5)` on the newly picked date when `cur != null`, and shows a localized `dateTimeTimeCancelled` SnackBar warning when `cur == null` instead of silently discarding.
  2. **Elevated-Undo bottom clearance (`lib/ui/admin/collection_list.dart`):** Added `undoClearance` (`_fabHeightTracker.lastUndoSnackHeight + _UndoClearFabLocation.undoGap`) to `_listBottomPadding(context)` whenever `_undo.hasActiveBar || _fabCooldownTimer != null`, triggered `setState` in `_cancelFabCooldown()`, and wired `_FabSnackHeightTracker.onChanged` post-frame rebuild when `snackBarSize.height` changes during layout.
  3. **Priest sorting & cross-group drag guard (`lib/ui/admin/collection_list.dart`):** `sortAdminDocs` now groups serving priests before departed priests before comparing `order`, and `_reorder` returns early on out-of-range indices or cross-status `priests` drags.
  4. **`#158` survivors triage & fixes:**
     - **Fixed (`lib/ui/admin/features_editor.dart`, `lib/ui/admin/contact_admin.dart`):** Removed the duplicate Save FAB on `ContactCategoriesScreen` (uses `UnsavedBar`) and hid the idle Save FAB (`features-save-idle`) on `FeaturesEditor` when `_dirty` is `true` so only `UnsavedBar` (`Key('features-save')`) renders; guarded `errorReporting` in `featuresSaveWrites` with `next.errorReporting == storedF.errorReporting` so editor saves never overwrite concurrent owner toggles.
     - **Fixed (`lib/ui/admin/admin_schema.dart`):** Removed dead `verseAr`/`verseEn`/`verseRefAr`/`verseRef` fields from `churchInfoDoc` (kept in `models.dart` & `firestore.rules` for backward compatibility) and clarified in the `alerts` `active` hint that both `active` and `visible` must be on.
     - **Triaged intentional / already fixed (no code change):** `/donations` → `/page/donations` (`lib/router.dart`, intentional alias for church-created page); page duplicate dropping owned `media/` cover images (`admin_validators.dart`, intentional ownership guard with `duplicateDroppedImage` notice); `07-admin-dashboard.md` destination count (already `22`).
- **Consequences:** Admin date-time picking, elevated-Undo scrolling, and priest reordering are predictable and regression-tested (`test/p7e_muse_and_158_test.dart`), duplicate Save buttons and dead `verse*` fields are gone, and `#158`/`#172` are ready to close after live verification.

## ADR-111 — Phase 8 PR 8.F3: Reject Equal Start/End Times on Liturgies (`fix/p8-f3-liturgies-same-time`)

- **Context:** Live QA after PR #229 (`81deff6`) flagged that saving a `liturgies` document with identical start and end times (`07:00` → `07:00`) succeeded without error and produced a zero-duration listing (`07:00 AM – 07:00 AM`), while `lib/domain/schedule.dart` (`_occurrence`, `_endMinutes`) and `lib/domain/assistant_context.dart` treat `endMinutes <= startMinutes` as a 24-hour overnight wrap. `validateDocument` in `lib/ui/admin/admin_validators.dart` previously skipped all `start`/`end` checks whenever `def?.name == 'liturgies'` so overnight liturgies (`end < start`, e.g., `23:00` → `01:00`) were allowed.
- **Decision:** Extracted `_validateTimeOrder` in `lib/ui/admin/admin_validators.dart` and added `'endSameAsStart'` (`['وقت الانتهاء لازم يختلف عن البداية', 'The end time must differ from the start time']`) in `lib/ui/admin/admin_strings.dart`. When both `start` and `end` are non-empty on `liturgies`, `_validateTimeOrder` still allows `end < start` (crossing midnight) and `end > start`, and returns `'endSameAsStart'` whenever `end` matches `start` (comparing parsed Cairo minutes via `parseFieldTime` with string-equality fallback if unparseable). All non-liturgy collections preserve `'endBeforeStart'` for `end <= start`, and runtime schedule readers retain `e <= s` defensively for any pre-existing stored records.
- **Consequences:** Admins can no longer accidentally save a zero-duration `liturgies` entry (`07:00` → `07:00`), overnight liturgies (`23:00` → `01:00`) remain valid, characterization and `DocEditor` regression tests verify both unit behavior and 320/400/1400 px RTL/LTR rendering, and `validateDocument` cyclomatic complexity drops slightly prior to `PR 8.1c`.

## ADR-112 — Phase 8 PR 8.1c: Split `admin_validators.dart` Core Validators & Finalize Barrel (`refactor/p8-1c-admin-validators-core`)

- **Context:** After PR `#229` (`8.1b`) extracted the first 4 validator modules and PR `#230` (`8.F3`) extracted `_validateTimeOrder`, `lib/ui/admin/admin_validators.dart` still held `validateFieldValue` (`CC=19`), `validateListBlock`, `validateDetailsBlock`, `validateDocument` (`CC=57`), and `overlappingActiveSeasons` (`CC=22`), and `lib/ui/admin/validators/admin_input_parsers.dart` scored `9.39` due to `Excess Number of Function Arguments` on the 5-arg `formatPickedDateTime`.
- **Decision:**
  1. Extracted `lib/ui/admin/validators/admin_field_validators.dart`, `lib/ui/admin/validators/admin_block_validators.dart` (adding `validatePageBlocks` and unifying list/details block checks with typed specs), and `lib/ui/admin/validators/admin_doc_validator.dart` (decomposing `validateDocument` and `overlappingActiveSeasons` into single-purpose helpers, reusing already-parsed `startsAt`/`endsAt` on `seasons`, and preserving `PR 8.F3`'s `_validateTimeOrder` `'endSameAsStart'` behavior).
  2. Migrated `formatPickedDateTime(int, int, int, int, int)` -> `formatPickedDateTime(DateTime)` in `lib/ui/admin/validators/admin_input_parsers.dart` and all callers (`lib/ui/admin/doc_editor.dart`, `test/admin_pickers_test.dart`, `test/admin_validators_characterization_test.dart`) with explicit characterization assertions covering 4-digit year zero-padding and `HH:mm` zero-padding, eliminating `Excess Number of Function Arguments`.
  3. Converted `lib/ui/admin/admin_validators.dart` into an `export`-only barrel over all 7 `lib/ui/admin/validators/*.dart` files (retaining `hide deepCopyValue`).
- **Consequences:** All existing public imports via `admin_validators.dart` and `/admin` deferred chunk isolation remain unchanged (`check_web_bundle.mjs`: 0 leaks), CodeScene scores reach `10.0` across 6 of 7 modules and `9.68` on `admin_input_parsers.dart` (only `Primitive Obsession` remaining, suppressed per Wave 1 decision), `pre_commit_code_health_safeguard` passes, and Wave 1 exits with **0 Red files** in the repository.

## ADR-113 — Phase 8 PR 8.2a: Refactor `ContactQueueNotifier` & `ContactQueueState` (`refactor/p8-2a-providers-contact-queue`)

- **Context:** `lib/state/providers.dart` scored `7.47` in CodeScene due to `ContactQueueNotifier._restoreAndVerifyMarker` (`CC=21`, 4 complex conditionals), `ContactQueueNotifier.submit` (`CC=15`, 5 args, bumpy road), `ContactQueueNotifier.build` (complex conditional), `ContactQueueState.copyWith` (7 args), and 3 separate `SharedPreferences.getInstance()` lookups across save/clear/has marker helpers.
- **Decision:**
  1. Extracted `_PendingContactMarkerStore` (owned by `ContactQueueNotifier`, caching `Future<SharedPreferences>` once per notifier lifecycle) for `save`, `clear`, and `has`.
  2. Replaced the 7-arg `ContactQueueState.copyWith` with explicit state transition helpers (`asSent()`, `asPending(ContactDraft)`, `asFailed(ContactDraft, Object)`, `withUnverifiedPrevious(bool)`).
  3. Introduced `ContactSubmissionRequest` and decomposed `ContactQueueNotifier` into `_isStale`, `_shouldVerifyOnReconnect`, `_isOnlineSafe`, `_runMarkerVerification`, `_markUnverifiedIfIdle`, `_verifyServerFlush`, `_completeImmediateSend`, `_queueOfflineSubmission`, and `_observePendingCommit`, preserving `_generation` cancellation and ADR-034 `ErrorReporting.capture` / `scrubText`.
  4. Added `ContactQueue call-count & listener parity` tests in `test/contact_offline_queue_test.dart` verifying `checkOnline()`, `verifyPendingContactWrites()`, and `ProviderContainer` listener notification counts across online, offline-queued, and reconnect-verify flows.
- **Consequences:** `lib/state/providers.dart` CodeScene score rises from `7.47` to `9.68` (all Complex Method, Complex Conditional, Bumpy Road, and Excess Number of Function Arguments findings resolved; `pre_commit_code_health_safeguard` passes), `main.<hash>.dart.js` gzip `-9` is `1,351,075 B` (`+47,925 B` headroom under `1,399,000 B`, `0` deferred leaks), and runtime behavior is unchanged.

## ADR-114 — Live Season Summary & 7-Day Schedule Grounding for `/ask` (`fix/assistant-live-season-grounding`)

- **Context:** Live QA on 4 Dec 2026 showed `/ask` answering `"إحنا في أنهي صوم أو موسم دلوقتي؟"` with `"nothing starts today"` instead of stating that no season is currently active and naming the next upcoming season (`أسبوع الآلام`, `2027-04-25`). Three gaps caused this: (1) `_appendOffSectionsAndActiveSeasons` emitted nothing when `activeSeasons` was empty, leaving only `churchCalendarLine`'s `"No major feast or fast begins on this day."`; (2) `nextUpcomingSeason` (`lib/domain/schedule.dart`) was never surfaced in `buildAssistantInstruction`; and (3) `_todayAndTomorrow` only pre-resolved `k in [0, 1]` instead of `k = 0..7`.
- **Decision (intentional behavior change):**
  1. **Always emit current & next season lines (`lib/domain/assistant_schedule_context.dart`, guarded by `Sections.schedule`):** When `activeSeasons` is non-empty, emit `Current church season: <name> (<start> -> <end>)` in `Africa/Cairo`; when empty, emit `Current church season: none (لا يوجد موسم جاري حاليًا).`. Always call `nextUpcomingSeason(d.seasons, d.now)` and emit `Next upcoming season: <name>, starts <date> (in <N> days).` using Cairo calendar-day difference (DST-safe), or `none announced (لا يوجد موسم قادم مُعلن حاليًا).`.
  2. **Expand resolved daily schedule to `0..7` days (`_appendUpcomingDaysSchedule`):** Pre-resolve `occurrencesForDay`, overnight continuations, and `regularSupersededOn` for today + next 7 days (`k = 0..7`) under `## Services today and the next 7 days (exactly as the website shows them)`, updating references in `_appendSeasonalSchedules` and `_seasonScheduleLabel`.
  3. **Season/schedule grounding rule (`_appendGroundingRules`):** When `Sections.schedule` is enabled, instruct the model to answer season/schedule questions strictly from these lines and state clearly when no season is running (`لا يوجد موسم جاري حاليًا`) without inventing seasons or dates; `[UNCONFIRMED]` handling remains unchanged.
  4. **Golden hash regeneration (`test/assistant_context_test.dart`, `test/assistant_season_schedule_test.dart`):** Regenerated the 11 SHA-256 golden hashes where `Sections.schedule` is enabled (`seed_sections_all_off` `79b54425...` unchanged): `seed_regular_unconfirmed_on` (`e75939bf...`), `seed_regular_unconfirmed_off` (`4724eef8...`), `seed_replacing_nativity` (`beb57d9c...`), `seed_additive_revival` (`a365a5ee...`), `empty_data` (`08371c19...`), `overnight_and_sorting` (`4cc6fdf8...`), `offToday_hidesToday_and_exceptions` (`58853b02...`), `active_and_announced_empty_replacing` (`1b4b16a0...`), `custom_topics_and_content_unconfirmed_on` (`ffae2303...`), `contacts_alerts_community_unconfirmed_on` (`10e52c3b...`), `contacts_alerts_community_unconfirmed_off` (`c7e2c660...`), and added 7 dedicated unit tests (`test/assistant_season_schedule_test.dart`).
- **Consequences:** `/ask` answers current/upcoming season questions and 7-day liturgy availability directly from live Cairo-time schedule data while preserving `Sections.schedule` gating, `[UNCONFIRMED]` behavior, and CodeScene `10.0` across `assistant_context.dart`, `assistant_schedule_context.dart`, and `assistant_season_schedule_test.dart`.

## ADR-115 — Phase 8 PR 8.F2: Compact Seasonal Prompt Bounds & Conditional Rules (`fix/p8-f2-assistant-prompt-compaction`)

- **Context:** In `lib/domain/assistant_context.dart`, `_appendSingleSeason` emitted raw `.toIso8601String()` UTC timestamps on season headers and `ADR-051` feast-night replacement windows (`2027-01-05T22:00:00.000Z -> 2027-01-07T21:59:59.000Z`), and `_appendSeasonalSchedules` unconditionally emitted all three season-mode rule sentences (`[REPLACES regular schedule]`, `[REPLACES regular schedule on its service days]`, `[ADDITIVE]`) regardless of which modes appeared in `ordered`.
- **Decision (intentional prompt-formatting compaction):**
  1. **Cairo-local compact season bounds (`_compactSeasonBound`, `_ymdHm`):** Format `00:00` and `23:59` Cairo-local boundaries as `YYYY-MM-DD` (`_ymd`) and non-midnight boundaries (e.g., `ADR-051` feast-night windows) as `YYYY-MM-DD HH:mm` (`_ymdHm`) via `CairoTime.fromInstant`, preserving every season fact (names, mode tags, start/end dates/times, `replaceDates`).
  2. **Conditional season-mode prose (`_seasonRulesLine`):** Emit only the explanation sentences matching season modes actually present in `ordered`, while always retaining the final `"Services today and the next 7 days"` sentence.
  3. **Golden hash regeneration (`test/assistant_context_test.dart`):** Regenerated only the 6 seasonal SHA-256 golden hashes (`seed_regular_unconfirmed_on`, `seed_regular_unconfirmed_off`, `seed_replacing_nativity`, `seed_additive_revival`, `offToday_hidesToday_and_exceptions`, `active_and_announced_empty_replacing`); all 6 non-seasonal golden hashes remain byte-for-byte unchanged. Added compaction metric, bound-formatting, and conditional-prose regression tests (`prompt compaction & fact retention (PR 8.F2)`).
- **Consequences:** Reduces seasonal prompt overhead (e.g., `replacing_bounded`: `6,627` → `6,115` chars / `1,689` → `1,561` estTokens; `replacing_unbounded`: `6,557` → `6,089` chars / `1,673` → `1,556` estTokens; `full_seed_nativity`: `31,793` → `31,479` chars / `9,959` → `9,880` estTokens) with zero fact loss and `10.0` CodeScene score on `lib/domain/assistant_context.dart`.

## ADR-116 — Phase 8 PR 8.F1: Fix `push_sender.js` Subrequest Cap & `runDailySeasons` Budget Accounting (`fix/p8-f1-push-subrequest-cap`)

- **Context:** Two subrequest-budget bugs existed in the Cloudflare Worker push pipeline:
  1. `sendFcmMessage` (`tool/push_sender.js`) returns `{ status: 'retry:subrequest_cap' }` without a `reason` property, so `runPushSender`'s `!(res.status === 'retry' && res.reason === 'subrequest_cap')` always incremented `attempts[t]`, `numAttempts` treated `'retry:subrequest_cap'` as 1 failed attempt when `attempts[t]` was unset, and `resultsSummary.fcmSends` incremented even when no FCM HTTP call was issued.
  2. `runDailySeasons` (`tool/push_daily.js`) issued `listCollection('seasons')` without checking or incrementing `subrequestBudget`.
- **Decision (intentional bugfix):**
  1. In `runPushSender` (`tool/push_sender.js`), check `res.status !== 'retry:subrequest_cap'` before incrementing `attempts[t]` and `resultsSummary.fcmSends`, and exclude `'retry:subrequest_cap'` from the fallback attempt count (`state && state !== 'retry:subrequest_cap' ? 1 : 0`).
  2. In `runDailySeasons` (`tool/push_daily.js`), accept an optional trailing `subrequestBudget = null` parameter, gate `listCollection('seasons')` via `consumeSubrequestBudget(subrequestBudget)` (returning `{ alerts: [], lastSeasonDate: health?.lastSeasonDate || null, skippedReason: 'subrequest_cap' }` when `count >= max`, otherwise incrementing `count`), and pass `subrequestBudget` from `runPushSender`.
  3. Added reproduction/regression tests in `tool/push_sender.test.mjs` and `tool/push_daily.test.mjs`.
  4. **Per-topic season retry (CodeRabbit review fix):** `sentLog` season entries now store 7 `\x1f`-delimited fields (`topicsSent` in field 5, `attempts` tick count in field 6) and only record `complete` when all 4 `SEASON_TOPICS` succeed. Legacy 5-field `partial` entries lack `topicsSent` and are treated as done to prevent double-sending. Retries replace the existing `sentLog` entry for the same `logKey` (no duplicate log lines), `trimSentLog` preserves incomplete today season entries under the 30-item cap, and `MAX_SEASON_RETRY_TICKS = 3` caps retries with a terminal `failed` status so `health.lastSeasonDate` can still stamp. Rollback safety: older code only parses fields 0–2 and reads 6/7-field entries as sent.
- **Consequences:** Subrequest-capped topics no longer burn `MAX_TOPIC_ATTEMPTS` or inflate `fcmSends`, `runDailySeasons` respects the shared Cloudflare Worker subrequest budget, and CodeScene scores hold/improve (`tool/push_sender.js` `4.39`, `tool/push_daily.js` `4.04` → `4.11`). Owner must deploy the Worker with `npx wrangler deploy` after merge before `PR 8.2c` proceeds.








## ADR-117 — Phase 8 PR 8.2c: Extract `tool/push_auth.js` & Decompose `tool/push_daily.js` (`refactor/p8-2c-push-daily`)

- **Context:** `tool/push_daily.js` scored `4.1` in CodeScene (Brain Method `runDailySeasons` at 112 LoC / 8 args / nesting 4; `purgeExpiredTrash` at `CC=77` / 208 LoC / 10 bumps / nesting 4; `getSeasonsSpec` at `CC=18`; `extractInlineMediaIds` at `CC=10`), and duplicated Firebase service-account / OAuth2 token bootstrap that `tool/push_sender.js` also performs (targeted in `PR 8.2d`).
- **Decision (behavior-identical refactor):**
  1. Extracted `resolveFirebaseAuth(env, options, fetchImpl, nowMs)` into `tool/push_auth.js` (CodeScene `10.0`), with unit tests in `tool/push_auth.test.mjs` (`10.0`).
  2. Decomposed `getSeasonsSpec` (`_parseSeasonsSpecRow`, `_strOrDefault`, `_parseDaysBefore`), `extractInlineMediaIds` (`_isValidInlineMediaEntry`), `runDailySeasons` (`_checkDailySeasonGate`, `_checkSeasonTimingGate`, `_resolveSeasonDaysRemaining`, `_isPreSeasonAnnounceReady`, `_buildSeasonAlert`, `_evaluateSeasonDoc` — preserving the 8-arg signature for `push_sender.js` compatibility), and `purgeExpiredTrash` (`_collectExpiredCandidates`, `_createRevisionsIndex`, `_purgeSingleCandidate`, `_deleteExpiredParent`, `_reconcileMediaRefs`).
  3. Added `fakeFetch` HTTP request-count parity tests in `tool/push_daily.test.mjs` verifying identical read, query, batchGet, patch, delete, and subrequest counts across `runDailySeasons` (gated vs active) and `purgeExpiredTrash` (`dryRun`, `412`/`400` conflict, `maxSubrequests` cap, and media ref-counting).
- **Consequences:** `tool/push_daily.js` CodeScene score improves from `4.1` → `9.09` (`0` Brain/Complex/Large/Bumpy/Deep-Nesting smells), `tool/push_auth.js` scores `10.0`, `pre_commit_code_health_safeguard` passes, and all `185` Node tests pass with zero behavior changes. Owner must deploy the Worker (`npx wrangler deploy`) after merge before `PR 8.2d` proceeds.

## ADR-118 — Phase 8 PR 8.2d: Decompose `tool/push_sender.js` & Reuse `tool/push_auth.js` (`refactor/p8-2d-push-sender`)

- **Context:** `tool/push_sender.js` scored `3.84` in CodeScene (`runPushSender` at 410 LoC / `CC=148` / 15 bumps / depth 5; `sendFcmMessage` at 100 LoC / `CC=34` / 6 args; `parseScheduleRow` at `CC=10`), and duplicated Firebase service-account / OAuth2 token bootstrap already extracted into `tool/push_auth.js` in `PR 8.2c` (`ADR-117`).
- **Decision (behavior-identical refactor):**
  1. Replaced duplicated SA/token bootstrap in `runPushSender` with `resolveFirebaseAuth` from `tool/push_auth.js` (preserving `test_topic` validation and `dryRun` short-circuit before minting tokens).
  2. Decomposed `sendFcmMessage` (`_buildFcmData`, `_assignFcmTarget`, `_buildFcmMessagePayload`, `_extractFcmErrorCode`, `_parseFcmError`, `_canRetryFcm`, `_consumeSubrequestSlot`, `_handleFcmResponse`, `_sendFcmAttempt` — preserving optional 5th/6th positional `fetchImpl`/`subrequestBudget` arguments via `arguments` while keeping 4 formal parameters) and simplified `parseScheduleRow`.
  3. Decomposed `runPushSender` (`_extractRunContext`, `_loadRunDocs`, `_docData`, `_runTestTopicOverride`, `_handlePushDisabled`, `_prepareScheduleState`, `_pruneOrphanedStatuses`, `_isFreshClaim`, `_isTopicNeeded`, `_neededTopicsForRow`, `_markRowExpired`, `_evaluateScheduleRow`, `_selectDueScheduleRows`, `_claimDueRows`, `_resolveOverallRowState`, `_channelState`, `_computeRowState`, `_sendScheduledTopic`, `_dispatchSingleScheduledRow`, `_dispatchScheduledRows`, `_dispatchDailySeasons`, `_appendDueLeadsForItem`, `_collectDueReminders`, `_resolveReminderTarget`, `_buildReminderPayload`, `_dispatchSingleReminderLang`, `_hasDispatchBudget`, `_dispatchReminderItem`, `_dispatchDueReminders`, `_pruneOldReminders`, `_persistNotificationState`).
  4. Added `fakeFetch` HTTP request-sequence and subrequest-count parity tests in `tool/push_sender.test.mjs` covering `topicOverride`, scheduled rows, daily seasons, and due web reminders.
- **Consequences:** `tool/push_sender.js` CodeScene score improves from `3.84` → `9.38` (`0` Complex/Large/Bumpy/Deep-Nesting/Excess-Args smells), `pre_commit_code_health_safeguard` passes, and all `190` Node tests pass with zero behavior changes. Owner must deploy the Worker (`npx wrangler deploy`) after merge.

## ADR-119 — Phase 8 PR 8.2e: Decompose `lib/domain/today.dart` (`refactor/p8-2e-today-domain`)

- **Context:** `lib/domain/today.dart` scored `5.81` in CodeScene (`_combiningClass` at `CC=23`, `resolveTopEvent` at `CC=18` / 72 LoC / 8 args / 3 bumps, `DayEvent.reminderDay` at `CC=13`, `TodaySettings.==` at `CC=13`, `programmeServiceAt` at `CC=10`, `DayEvent.fromStored` at `CC=10`, `nfcNormalizeArabic` with 2 bumps, `SynaxariumData.fromMap` at nesting depth 4, plus per-call `RegExp` allocation in `DayEvent.fromStored`, 4-string concatenation in `programmeServiceAt`, and `O(occurrences * seasons)` linear scans).
- **Decision (behavior-identical refactor):**
  1. Replaced `_combiningClass` with `const Map<int, int> _arabicCombiningClasses` and extracted `_flushCombiningMarks` with stable in-place insertion sort in `nfcNormalizeArabic`.
  2. Hoisted `_validStoredIdRe` in `DayEvent` and extracted `_decodePipeStoredEvent` from `DayEvent.fromStored`; flattened `SynaxariumData.fromMap` with early guards; split `TodaySettings.==` into `_coreFieldsEqual` and `_liveFieldsEqual`; simplified `DayEvent.covers` and extracted `_isStartDay`, `_isPastMidnightOvernight`, and `_isTodaySessionOpen` from `DayEvent.reminderDay`.
  3. Decomposed `resolveTopEvent` into `_compareDayEvents`, `_firstMatchingEvent`, `_pickChurchTopEvent`, `_toServiceTopEvent`, `_pickSynaxariumTopEvent`, and `_pickCopticFeastTopEvent` (preserving the 8-argument public signature).
  4. Replaced `hasProgramme` string concatenation in `programmeServiceAt` with `_hasProgrammeDetails`, indexed `seasons` by `key` once (`seasonsByKey`), and extracted `_isActiveProgrammeOccurrence`.
  5. Added parity tests and a report-only 10,000-iteration `Stopwatch` microbenchmark in `test/today_id_test.dart`.
- **Consequences:** `lib/domain/today.dart` CodeScene score improves from `5.81` → `9.38` (`0` Complex/Large/Bumpy/Deep-Nesting/Complex-Conditional smells), `pre_commit_code_health_safeguard` passes, `flutter analyze` is clean, `109/109` targeted `today`/`domain` tests pass, and `main.dart.js` gzip `-9` is `1,351,178 B` (`+47,822 B` headroom, `0` deferred leaks).

## ADR-120 — Phase 8 PR 8.2f: Decompose & Split `lib/domain/schedule.dart` (`refactor/p8-2f-schedule-domain`)

- **Context:** `lib/domain/schedule.dart` (1,172 LOC) scored `8.28` in CodeScene (`nextValidWeeklyStart` at `CC=17` / 5 args / 2 complex conditionals; `nextUpcomingSeason` with 2 complex conditionals; overall mean cyclomatic complexity above threshold) and mixed three distinct concerns: seasonal scheduling, weekly/one-off recurrence, and concrete day-occurrence/parallel-service orchestration.
- **Decision (behavior-identical refactor):**
  1. Extracted weekly/one-off recurrence into `lib/domain/recurrence_schedule.dart` (`ValidityWindow`, `isWithinValidityDates`, `nextValidWeeklyStart` accepting `{ValidityWindow? window}`, `matchesLiturgyDay`, `buildLiturgyOccurrence`, `ScheduleTab`, `regularLiturgiesForTab`, `vespersAndPraise`, `vespersAndPraiseForTab`, `isDatedLiturgyCurrent`, `upcomingSpecialLiturgies`), precomputing `untilEnd` outside the weekday loop.
  2. Extracted seasonal scheduling into `lib/domain/season_schedule.dart` (`isSeasonActiveAt`, `isSeasonActiveOnDay`, `_isAnnouncedFutureSeason`, `isSeasonAnnounced`, `visibleSeasonsFor`, `nextUpcomingSeason`, `seasonHasRealServices`, `undatedSuppressedOn`, `liturgyInSeason`, `SeasonListException`, `seasonListExceptions`, `seasonalSchedule`).
  3. Kept `lib/domain/schedule.dart` as the public barrel re-exporting both modules alongside `NextMassResult`, `occurrencesForDay`, `compareOccurrences`, `regularSupersededOn`, `liturgiesHiddenBy`, `computeNextMass`, `parallelServices`, `occurrencesAround`, `parallelOccurrences`, and `parallelOccurrencesOf`, decomposing `occurrencesForDay` and `liturgiesHiddenBy` into small single-purpose helpers.
  4. Added `ValidityWindow` unit tests in `test/schedule_validity_test.dart` and a report-only 60-day schedule expansion `Stopwatch` microbenchmark in `test/occurrences_parity_test.dart` (`10x60d occurrencesForDay=1400`, `1000x nextValidWeeklyStart`: `324 ms` → `132 ms`).
- **Consequences:** CodeScene scores reach `10.0` across all three modules (`schedule.dart` `8.28` → `10.0`, `season_schedule.dart` `10.0`, `recurrence_schedule.dart` `10.0`), `pre_commit_code_health_safeguard` passes, `flutter analyze` is clean, and `main.2f9722573220.dart.js` gzip `-9` is `1,351,002 B` (`+47,998 B` headroom, `0` deferred leaks).

## ADR-121 — Performance Measurement Harness & P0 Live Baseline (`chore/perf-harness`)

- **Context:** Before executing multi-phase web performance optimizations (`P1`–`P5`), we lacked a reproducible multi-route/multi-run Lighthouse runner, Flutter boot User Timing marks (`flutter-first-frame`, `app-content-ready`), and a `dart2js --dump-info` library/package size breakdown tool.
- **Decision (measurement-only P0):**
  1. Added `performance.mark('app-content-ready')` in a dedicated `app-content-ready` listener (ahead of `splashDone`) and `performance.mark('flutter-first-frame')` inside its existing `flutter-first-frame` handler in `web/index.html`, guarded by ES5 `typeof performance !== 'undefined' && performance.mark` checks and covered by `test/pagespeed_test.dart`.
  2. Added `tool/perf/run_lighthouse.mjs` (+ `tool/perf/run_lighthouse.test.mjs`) using `lighthouse` and `chrome-launcher` devDependencies in `tool/package.json` to run 3x mobile + 3x desktop audits across `/`, `/mass-schedule`, and `/about`, compute medians, and persist raw JSON under `.work/perf/` (with `--disable-site-isolation-trials` / `--disable-features=IsolateOrigins,site-per-process,RenderDocument` so Chromium/Edge 143+ tracing does not hit `NO_NAVSTART` on Firebase Auth COOP frames).
  3. Added `tool/perf/top_libs.py` (+ `tool/perf/top_libs_test.py`) parsing `build/web/main.dart.js.info.json` via `canonicalUri` (handling `<unnamed>` libraries cleanly) and reporting the top 25 packages and libraries.
  4. Recorded the 18-run live baseline and `--dump-info` report in `docs/perf/README.md` (`Perf = 60` across all 6 route/preset groups, mobile TBT `45.0s–49.9s`, desktop TBT `3.4s–6.2s`, `3.46–4.46 MB` total bytes, `bfcache = fail` on all routes; top bloat findings: ~419 KB across non-AR/EN Material/Widgets/Cupertino localization tables + ~166 KB Sentry packages).
- **Consequences:** No runtime UX, Hosting, or bundle behavior changes; establishes automated median benchmarking and exact package attribution for `P1`–`P5`. Post-deploy re-run of `run_lighthouse.mjs` populates live `flutter-first-frame` and `app-content-ready` marks.

## ADR-122 — Phase P1: Critical Boot Path & HTTP Caching (`perf/boot-critical-path`)

- **Context:** Post-P0 live Lighthouse measurements (`a52434f`) on `/` recorded `app-content-ready` at `24.44s` (mobile) / `11.18s` (desktop), mobile TBT at `43.4s`, and `bfcache = fail` across all routes (`firebase.json` used `no-store`, and `ErrorReporting.run` awaited `SentryFlutter.init` synchronously before `_start()`/`runApp()`).
- **Decision:**
  1. Made `ErrorReporting.run` non-blocking in `lib/data/error_reporting.dart`: installs temporary `FlutterError.onError` / `PlatformDispatcher.onError` handlers (plus `runZonedGuarded` on web preserving Sentry's `runZonedGuarded` `handled: false` + `SentryLevel.fatal` classification and `appRunner` capture), executes `appRunner()` immediately, schedules `SentryFlutter.init` after the first frame (`addPostFrameCallback` + 2s fallback + 500ms delay), hands off handlers synchronously inside `Sentry._callIntegrations` via `_RestoreEarlyHandlersIntegration` (while `_PendingEnvelopeTransport` buffers envelopes on web until `WebSdkIntegration` finishes initializing the JS client, with post-init fallback cleanup and `_initPending && !_active` guards so there is zero async gap and no double reporting), buffers up to 16 pre-init captures (explicit and uncaught) and flushes them post-init, and skips/closes SDK initialization if `ErrorReporting.gate` turns off first. Covered by new tests in `test/error_reporting_test.dart`.
  2. Marked Firebase SDK `modulepreload` tags in `web/index.html` with `fetchpriority="low"` so the browser prioritizes `flutter_bootstrap.js` and `main.<hash>.dart.js` (`test/pagespeed_test.dart`).
  3. Updated `tool/fingerprint_web_bundle.py` to idempotently inject `<link rel="preload" href="main.<hash>.dart.js" as="script" fetchpriority="high">` into `index.html` and route `.html` shells referencing `flutter_bootstrap.js`, replacing stale hashes on rebuild (`tool/fingerprint_web_bundle.test.mjs`).
  4. Updated `firebase.json` HTML/bootstrap headers (`/`, route globs, `**/*.html`, `flutter_bootstrap.js`, etc.) from `no-cache, no-store, must-revalidate` to `no-cache, max-age=0, must-revalidate` (`test/deferred_loader_test.dart`), enabling browser `bfcache` (where restores issue no HTTP request or HTML revalidation) while revalidating network requests with ETag, and updated `DeferredLoader._retry()` (`lib/ui/widgets/deferred_loader.dart`) to reload the page on web for any `DeferredLoadException` (recovering when a `bfcache`-restored release requests a `.part.js` removed by a newer release while keeping non-chunk errors in-app).
- **Consequences:** Sentry initialization no longer blocks first frame or `SeedData`/`Firebase` startup; all privacy (`beforeSend`, `scrubEvent`, admin switch) guarantees remain unchanged. `bfcache` becomes eligible across all HTML routes and `main.<hash>.dart.js` downloads in parallel with `flutter_bootstrap.js`.

## ADR-123 — Phase P2: 2-Locale Delegates & Secondary Route Code Splitting (`perf/l10n-font-icons-and-main-bundle`)

- **Context:** Post-P1 `main.dart.js` was `4,792,592 B` raw (`1,354,543 B` gzip-9), with `--dump-info` showing ~419 KB across 80 unused Material/Widgets/Cupertino/`intl` localization tables (pulled by `GlobalMaterialLocalizations.delegates`) and 9 secondary public pages eagerly compiled into `main.dart.js` (`contact_page.dart` also pulled `calendar_date_picker.dart` and `date_picker.dart`).
- **Decision:**
  1. Replaced `GlobalMaterialLocalizations.delegates` in `lib/app.dart` with `appLocalizationsDelegates` (`lib/core/date_localizations.dart`, `lib/core/app_date_symbols.dart`), supporting only `ar` and `en`: `ArabicFlexibleDateLocalizationsDelegate` (`MaterialLocalizationAr` / `MaterialLocalizationEn` + custom `ar`/`en` `intl` `DateSymbols`/`datePatterns`), `AppWidgetsLocalizationsDelegate` (`ArabicWidgetsLocalizations extends DefaultWidgetsLocalizations`), and `AppCupertinoLocalizationsDelegate` (`ArabicCupertinoLocalizations extends DefaultCupertinoLocalizations` from `cupertino_ui` to match `material_ui`'s `MaterialApp` check cleanly). Covered by `test/app_localizations_delegates_test.dart` and `test/arabic_date_picker_test.dart`.
  2. Split route page imports in `lib/router.dart` via conditional import `router_pages_stub.dart` if (`dart.library.js_interop`) `router_pages_web.dart`: `router_pages_web.dart` defers `about_page`, `activities_page`, `category_page`, `contact_page`, `custom_page`, `education_page`, `item_detail_page`, `mass_schedule_page`, and `public_services_page` (alongside existing `admin_page`, `assistant_page`, `notifications_page`, `readings_page`, `search_page`, `notification_health_page`), while `router_pages_stub.dart` uses `DeferredLoader(..., immediate: true)` (`lib/ui/widgets/deferred_loader.dart`) so non-web builds and `FakeAsync` widget tests render synchronously without `loadLibrary()` stalls. Note: `category_page.dart` remains in `main.dart.js` (~6.7 KB) because `home_page.dart`, `app_shell.dart`, and `common.dart` import its shared card/icon helpers.
  3. Audited icons (`CupertinoIcons` has 0 usages in `lib/`; already tree-shaken to `1,472 B`) and tightened `tool/check_web_bundle.mjs` (`DEFAULT_MAX_GZIP_BYTES = 1162000`, added 9 public pages to `DEFAULT_DEFERRED_MODULES`, and added `generated_widgets_localizations.dart`, `generated_date_localizations.dart`, `generated_cupertino_localizations.dart`, `firebase_ai`, `domain/assistant_context.dart` to `DEFAULT_FORBIDDEN_MAIN_SOURCES`).
- **Consequences:** `main.dart.js` drops from `4,792,592 B` raw (`1,354,543 B` gzip-9) to `3,836,799 B` raw (`1,127,607 B` gzip-9), saving `955,793 B` raw and `226,936 B` gzip-9 (`-16.8%`; Linux CI `main.a46c17e08213.dart.js` measured `3,895,105 B` raw / `1,151,013 B` gzip-9, `+10,987 B` headroom under `1,162,000 B`, `115` `.part.js` chunks, `20` tracked deferred modules, `13` forbidden main sources). Secondary public routes fetch their `.part.js` chunks on demand via `DeferredLoader`. Synced living docs (`03-architecture.md`, `05-firebase.md`, `07-admin-dashboard.md`, `08-dev-workflow.md`, `documentation/operations.md`, `documentation/architecture.md`, `documentation/features/*.md`, `documentation/en/*.md`).

## ADR-124 — Phase P3: First-Frame Deferral, Image Decode Sizing, Milestone Compression & Memoisation (`perf/first-frame`)

- **Context:** Post-P2 CDP profiling (`https://maximos-domadios-church.web.app/`) showed `main.js` down to `866 KB` transfer, `flutter-first-frame` at `6.25s`, and `app-content-ready` at `8.45s` unthrottled (`17.89s` mobile / `12.44s` desktop on Lighthouse), with `HeroStage._scheduleDesktopLayers()` triggering 3 deferred `.part.js` downloads at `8.08s` before `app-content-ready`, `web/media/milestones/*.webp` totaling `921 KB` (`205–230 KB` per photo), `MediaImageView` decoding full-resolution bitmaps (including `FittedCover`'s `sigma=18` blurred backdrop), `_PatronsTeaser` rendering bundled saint artwork alongside uploaded admin saint images, and uncached `copticFeastsOn` / `sunsetUtc` computations.
- **Decision:**
  1. Added `tool/recompress_milestones.py` (+ `tool/recompress_milestones_test.py`) using Pillow (`LANCZOS`, WebP `method=6`) and recompressed `web/media/milestones/*.webp` in place (`<= 960px` wide, `<= 90 KB` each, preserving filenames for Firestore URLs), saving `~513 KB`.
  2. Added optional `cacheWidth`, `cacheHeight`, and `coverCacheSize` (`CoverResizeImage`) to `MediaImageView` (`lib/ui/widgets/item_image.dart`), passed `coverCacheSize` (`size * devicePixelRatio`, clamping the shorter edge so landscape and portrait `BoxFit.cover` thumbnails do not upscale) from `ItemImage` and `cacheWidth` (`viewportWidth * devicePixelRatio`) from `FittedCover` (`lib/ui/widgets/styled_image.dart`), and capped `FittedCover`'s blurred backdrop decode to `96px`.
  3. Updated `_PatronsTeaser` (`lib/ui/pages/home_page.dart`) to skip bundled `saintMoses` / `saintMaximusDomadius` artwork (both halo placeholder and wide-gutter `_PaintedPatron`) when the saint already has an uploaded admin image (`showImages && saint.image != null`), using `EdgeInsetsDirectional.fromSTEB` so RTL/LTR padding follows each painting and leaving cards without uploaded images unchanged (Golden Rule 9).
  4. Memoised `copticFeastsOn` (`lib/domain/coptic_feasts.dart`) and `sunsetUtc` (`lib/domain/sun.dart`) per calendar day (bounded 64-entry cache), deferred `HeroStage._scheduleDesktopLayers()` (`lib/ui/widgets/golden.dart`) until `ContentReady.whenIdle` on web, and wrapped `_PulseDot` (`lib/ui/widgets/today_widgets.dart`) in `RepaintBoundary`.
  5. Profiled `ensureWebSemantics()` (`lib/main.dart`) in CDP traces (`Semantics` absent from top 15 CPU hotspots; initial headless scroll check was unmeasured due to Chrome's 40 Hz headless rAF cap, later measured on headed `--profile` in `docs/perf/README.md`), keeping always-on semantics enabled.
- **Consequences:** Pre-`app-content-ready` deferred chunk downloads for hero ambient/video are eliminated on web (`profile_cdp.mjs`), milestone WebP weight drops by `56%` (`921 KB` → `408 KB`), and all P3 unit/widget tests (`test/perf_p3_test.dart`, `tool/recompress_milestones_test.py`), `flutter analyze`, `check_web_bundle.mjs` (`1,128,672 B` gz9), and CodeScene gates pass.

## ADR-125 — Phase P5: Lazy Firebase Auth JS on Web (`perf/lazy-firebase-js`)

- **Context:** Live P3 network profiling on `/` (`docs/perf/README.md`) showed Firebase Auth downloading and executing on public routes (`firebase-auth.js` `42 KB` + `__/auth/iframe.js` `95 KB` + `gapi_iframes` `36 KB` = `173 KB` transfer / `556 KB` parsed before `runApp()`), even though public visitors never authenticate and Firestore does not enforce App Check. **Why Step B was needed over Step A:** Step A (keeping Dart `FirebaseAuth` references, `AdminRepository`, and `adminRepositoryProvider` inside the deferred `/admin` chunk, while keeping App Check lazy for `/ask` via `ensureAppCheckActivated`) was already complete on `main` (`Select-String -Pattern "FirebaseAuth" lib/` confirmed zero public Dart usage). However, Flutter's generated `web_plugin_registrant.dart` registers `firebase_auth_web` with `firebase_core_web` at startup regardless of deferred Dart imports, causing `Firebase.initializeApp()` inside `bootstrapFirebase()` to eagerly inject `firebase-auth.js` and its iframe/GAPI chain on every public load.
- **Decision:**
  1. **Ignore `auth` script at initial web boot (`web/index.html`):** Updated `window.flutterfire_ignore_scripts` from `['messaging']` to `['messaging', 'auth']` so `firebase_core_web` skips injecting `firebase-auth.js` (and prevents `__/auth/iframe.js` and `gapi_iframes`) during `Firebase.initializeApp()`.
  2. **Single-flight lazy Auth JS loader (`lib/data/auth_loader.dart`, `lib/data/auth_loader_stub.dart`, `lib/data/auth_loader_web.dart`):** Added conditional-import `ensureFirebaseAuthLoaded({Future<void> Function()? loader, Duration timeout = kAuthScriptLoadTimeout})`, caching the in-flight `Future<void>` (`_authLoadFuture`) for concurrent/repeated calls, bounding loads to 10 s (`kAuthScriptLoadTimeout`), and clearing `_authLoadFuture` on error or timeout so retries can succeed. On web (`auth_loader_web.dart`), `ensureFirebaseAuthScript()` returns immediately if `globalContext['firebase_auth'] != null` and otherwise dynamically imports `https://www.gstatic.com/firebasejs/$version/firebase-auth.js` (with `authScriptUrlForAttempt` appending `?retry=N` on retries so retries bypass any still-pending fetch or cached failed specifier in the browser's ES module map) via `dart:js_interop`'s `importModule` (reusing `FirebaseCoreWeb().firebaseSDKVersion` to match FlutterFire's version override while propagating module import rejections directly rather than leaving `injectSrcScript`'s `Completer` stuck) and assigns `globalContext['firebase_auth'] ??= module` (keeping an already-completed module namespace intact across late resolutions); non-web platforms (`auth_loader_stub.dart`) use a no-op since native builds link Firebase Auth statically.
  3. **Deferred-auth bootstrap guard (`lib/data/firebase_bootstrap.dart`, `lib/data/firebase_bootstrap_auth_stub.dart`, `lib/data/firebase_bootstrap_auth_web.dart`):** When `firebase-auth.js` is intentionally skipped at boot, web plugin registration inside `Firebase.initializeApp()` runs `FirebaseAuthWeb`'s `ensurePluginInitialized` and throws after `firebase-app.js`, Firestore, and the `[DEFAULT]` app have already succeeded. Added `@visibleForTesting bool isDeferredAuthInitFailure({webAuthDeferred, hasDefaultApp, error, stackTrace})` (true only when `webAuthDeferred && hasDefaultApp && error is! TimeoutException && error is! FirebaseException` AND the error/stack trace identifies missing `firebase_auth` JS interop symbols such as `indexedDBLocalPersistence` / `initializeAuth` / `getAuthInstance` / `FirebaseAuthWeb`, probing `globalContext['firebase_auth'] == null && FirebaseCoreWeb().ignoredServiceScripts.contains('auth')` on web via `firebase_bootstrap_auth_web.dart`) so `bootstrapFirebase()` stays live-ready (`FirebaseStatus(available: true, ...)`) for Firestore on public routes while preserving the unavailable/seed fallback on unrelated App Check storage or plugin failures.
  4. **Lazy Auth gate in `/admin` (`lib/ui/admin/admin_page.dart`):** Added `adminAuthLoadedProvider` (`FutureProvider.autoDispose<bool>`, `retry: (_, _) => null`) inside the deferred `/admin` chunk to return `false` when `!firebaseStatusProvider.available` and otherwise await `ensureFirebaseAuthLoaded()` (capturing failures via `ErrorReporting.capture(..., section: 'deferred_chunk', source: 'firebase_auth')`) before `adminRepositoryProvider` (`Provider.autoDispose`) constructs `AdminRepository(FirebaseFirestore.instance, FirebaseAuth.instance)`. While `repo == null`, `AdminPage` renders a `CircularProgressIndicator` inside `_AdminFrame` while loading, `ErrorState(onRetry: () => ref.invalidate(adminAuthLoadedProvider))` on load failure, and `adminUnavailable` only when Firebase itself is unavailable.
  5. **Tests (`test/perf_p5_test.dart`, `web/auth_loader.test.mjs`):** Added unit/widget tests in `test/perf_p5_test.dart` verifying single-flight `ensureFirebaseAuthLoaded()` concurrency, retry-on-failure reset, 10 s timeout bound, post-timeout late rejection zone safety, `authScriptUrlForAttempt`, `importModule` web loader invariant, public `ChurchPortalApp` `/` boot never invoking `ensureFirebaseAuthLoaded`, `adminAuthLoadedProvider` Firebase availability gating and `autoDispose` recovery, `AdminPage` pending-spinner / `ErrorState` retry recovery / `adminUnavailable` rendering, and `isDeferredAuthInitFailure` Auth-specific guard boundaries (rejecting App Check `localStorage` errors); added `web/auth_loader.test.mjs` running the `dart2js`-compiled `auth_loader` in real headless Chromium via CDP `Fetch` interception to prove stalled pending imports, failed imports, and late completions recover cleanly without duplicate fetches or unhandled errors.
- **Consequences:** Public routes (`/`, `/mass-schedule`, `/about`, etc.) no longer download or parse `firebase-auth.js`, `__/auth/iframe.js`, or `gapi_iframes` during initial boot while Firestore persistence and lazy `/ask` App Check remain intact; `/admin` loads `firebase-auth.js` once on demand before creating `FirebaseAuth.instance`; native/VM builds are unaffected via conditional stub imports.

## ADR-126 — Phase P5b / Leftover Bytes: Eliminate `fonts.gstatic.com` Font Fetches & Defer `daily_verses.json` (`perf/leftover-bytes`)

- **Context:** Live P5 profiling on `/` (`docs/perf/README.md`) showed two `fonts.gstatic.com` WOFF2 fetches (~130 KB total: `Roboto` unconditionally fetched by Flutter's `SkiaFontCollection.loadAssetFonts` when `FontManifest.json` omitted `"Roboto"`, plus `NotoSansArabic` triggered by `ActionChipButton` in `lib/ui/widgets/cards.dart:725` omitting `fontFamily: AppFonts.body`), an eager `162.6 KB` (`162,610 B`) `assets/verses/daily_verses.json` load competing ahead of `app-content-ready`, and `web/icons/Icon-192.png` (`57,431 B`) loaded by `web/manifest.json`.
- **Decision:**
  1. **Explicit body font on `ActionChipButton` (`lib/ui/widgets/cards.dart:725`):** Added `fontFamily: AppFonts.body` (`'Plex'`) to `FilledButton.styleFrom(textStyle: ...)` so Arabic button labels never fall back to `Roboto` / `NotoSansArabic`.
  2. **Alias `Roboto` to bundled `Plex` (`pubspec.yaml`):** Declared `- family: Roboto` pointing to the already-bundled `assets/fonts/IBMPlexSansArabic-Regular.ttf` and `assets/fonts/IBMPlexSansArabic-Bold.ttf` (`weight: 700`) so `SkiaFontCollection.loadAssetFonts` skips fetching `Roboto` from `fonts.gstatic.com` with zero duplicate network transfer (reusing `<link rel="preload">` / Hosting `max-age=604800` cache) while preserving full OpenType `.ttf` assets intact for Arabic ligatures and diacritics.
  3. **Post-`app-content-ready` verse deferral (`lib/state/providers.dart`, `lib/ui/pages/readings_page.dart`):** Added `dailyVersesIdleGateProvider` (`ContentReady.whenIdle` on web `kIsWeb`, immediate `Future<void>.value()` off-web; capped by `ContentReady.maxWait` = 12 s which calls `signal()` + `afterIdle` if `contentReadyProvider` has not fired within 12 s of first gate access) and awaited it at the start of `dailyVersesProvider`, so `assets/verses/daily_verses.json` normally loads after `app-content-ready` while `HeroVerse` (`lib/ui/pages/home_page.dart`) holds `HeroVerse._loadingSlot` (`Key('heroVerseLoading')`, height `88` while pending, matching ~2-line verses) and `ReadingsPage` preserves fixed-verse priority while showing `CircularProgressIndicator` (`versesLoading`) when seasonal (`seasonsProvider`) or general (`dailyVersesProvider`) verse resolution is unresolved instead of flashing a general verse or "No verse available for this day". Covered by `test/perf_leftover_bytes_test.dart`.
  4. **`Icon-192.png` documented & kept uncompressed (`web/manifest.json`):** Documented that `web/icons/Icon-192.png` (`57,431 B`) is loaded by `web/manifest.json` for PWA installability/Lighthouse checks, and skipped compressing it because pure lossless `Pillow optimize=True, compress_level=9` saves only `952 B` (below the `20 KB` threshold) while 256-palette quantization is lossy.
  5. **CI bundle guard (`chore/font-manifest-guard`, `tool/check_web_bundle.mjs`, `tool/check_web_bundle.test.mjs`, `tool/fingerprint_web_bundle.test.mjs`):** Added `verifyFontManifest` enforcing a non-empty `"Roboto"` entry in `build/web/assets/FontManifest.json` so future Flutter upgrades cannot silently reintroduce `fonts.gstatic.com` Roboto downloads.
- **Alternatives rejected:**
  - *Font subsetting (`pyftsubset`) on bundled `.ttf` assets:* rejected because preserving complete `GSUB`/`GPOS` OpenType tables is required for Arabic ligatures and tashkeel diacritics (`ADR-061`).
  - *Lossy 256-palette PNG quantization on `Icon-192.png`:* rejected to avoid visual degradation on the PWA launcher icon for negligible byte savings.
- **Consequences:** `0` `fonts.gstatic.com` requests across `/`, `/mass-schedule`, `/about`, and `/contact` in both AR and EN; `daily_verses.json` (`162.6 KB`) normally loads ~3 s after `app-content-ready` (or after `ContentReady.maxWait` 12 s fallback) while `HeroVerse._loadingSlot` preserves 88 px during loading (longer narrow-screen verses such as Philippians 4:8 can still expand below 88 px after loading and are tracked as an open follow-up in `11-open-tasks.md`) and `ReadingsPage` avoids premature general-verse flashes or empty-verse messages; all `test/perf_leftover_bytes_test.dart` tests, Firestore rules emulator suites, and release web bundle checks (`main.dd0b407a2dd6.dart.js` `1,130,296 B` gzip-9) pass.

## ADR-127 — Semantics Tree Trim While Keeping Always-On Web Semantics (`perf/semantics-trim`)

- **Context:** Headed Chrome DevTools `--profile` scroll measurements (`docs/perf/README.md`) showed `SEMANTICS (root)` costing `p95 = 10.29 ms` at `400 px` and `12.67 ms` at `1400 px` during `/` scrolling with always-on `ensureWebSemantics()` enabled (`ADR-084`), while empty/decorative semantics nodes were emitted by ornamental artwork, icon containers, fallback placeholders, timeline rails, and internal `MediaImageView` fade layers.
- **Decision:**
  1. **Keep `ensureWebSemantics()` always enabled (`lib/main.dart`):** Preserved web accessibility and search/Lighthouse readability without conditionally gating semantics.
  2. **Exclude purely decorative visuals (`ExcludeSemantics` / `excludeFromSemantics`):** Wrapped decorative artwork and UI chrome (`CopticCross`, `SealTab`, `HaloCrossFill`, `TitleRibbon` icon, `TextScrim` glow `CustomPaint`, `PageIntro` icon, `SkeletonBox`, `Pill` icon, `IconLine` icon, `LiturgyCard` circular icon badge, `NextMassCard` header clock icon, `DirectoryCard` maroon icon badge and trailing arrow, `TopEventCard` leading icon, `MilestoneCard` avatar placeholder, `CardLead` / `ItemImage` fallback placeholders when no real image is shown, `_AnnouncementBanner` icon, `_QuickContacts` header icon, `_PatronsTeaser` painted saint fallback, `CustomPageCard` article badge, `_TimelineItem` rail column, `custom_page` divider, and `ChurchMap` decorative map/location icons). Kept `Reveal`'s `Opacity` wrapper untouched after profiling showed removing `Opacity(opacity: 1)` triggered a `PAINT` regression (`0.72 ms -> 5.36 ms`).
  3. **Fix `MediaImageView` image semantics (`lib/ui/widgets/item_image.dart`):** Passed `excludeFromSemantics: true` on the inner `Image` and `_frame`/`_error` fade wrappers while wrapping loaded images that carry a non-empty `semanticLabel` in `Semantics(container: true, image: true, label: label, excludeSemantics: true)` (`_withImageSemantics`), preserving the exact `role=img` alt label with zero stray empty child nodes while keeping loading/error placeholders excluded.
  4. **Merge static blocks and 0–1 action cards (`MergeSemantics`), never multi-action cards:** Applied `MergeSemantics` to `DirectoryCard` (wrapping `Card` so its single `InkWell` action and text merge into one tapable node), `CustomPageCard` static title/subtitle column (leaving `ActionChipButton` outside), `_PatronsTeaser` static name/bio column (leaving `DetailsLink` outside), `PhoneRow` static label/number column (leaving Call and WhatsApp buttons separate), `NextMassCard` static pill/title/time/location/audience block (leaving `Full schedule`, `ProgramDetails`, `RemindMeButton`, `AddToCalendarButton`, and WhatsApp share separately focusable), and `Footer` static identity lines and signature/copyright lines (leaving `ChurchSeal` and all phone/social/link buttons separate). Multi-action cards (`NextMassCard`, `LiturgyCard`, `AlertBanner`, `TopEventCard`, `_ActivityCard`, `_FacilityCard`, `_TimelineItem`, `_QuickContacts`, `ChurchMap`, contact phone/social cards) remain unmerged so every action stays separately focusable.
  5. **Tests (`test/perf_semantics_trim_test.dart`):** Added RTL Arabic and LTR English widget tests with `tester.ensureSemantics()` asserting decorative visuals are excluded, content images keep `semanticLabel` without stray children, `DirectoryCard` merges into one tapable node with full labels, multi-action cards (`PhoneRow`, `NextMassCard`, `LiturgyCard`, `ChurchMap`) keep distinct tapable action nodes and full text/times/addresses, and `HomePage` keeps `PosterHeading` header semantics without unnamed image nodes.
- **Consequences:** Headed `--profile` scroll on this machine improved on `400 px` (`SEMANTICS p50/p95` `2.14/10.29 ms -> 1.93/7.68 ms`, Flutter `Frame` `p50/p95` `13.27/25.15 ms -> 11.91/20.46 ms`, frames `> 50 ms` `1 -> 0`, active `FireAnimationFrame > 50 ms` `6 -> 3`) and `1400 px` (`SEMANTICS p50/p95` `3.30/12.67 ms -> 2.60/11.98 ms`, Flutter `Frame` `p50/p95` `15.83/28.86 ms -> 15.26/27.23 ms`), `mid-1` DOM `<flt-semantics>` count dropped `49 -> 37` with zero stray empty image children, and `100/100` Lighthouse Accessibility & SEO and `320/400/1400 px` RTL/LTR visuals remain intact.

## ADR-128 — PSI Desktop LCP Hijack Fix (Hero `<canvas>`), Font Transfer Deduplication & Lighthouse Diagnostics (`fix/psi-lcp-and-duplicate-fonts`)

- **Context:** Live PageSpeed Insights diagnostics on `/` revealed two regressions hidden by the P0–P5 harness averages: (1) on desktop, after `#splash` hid and `ContentReady.whenIdle` mounted `HeroAmbientLayer` and `HeroVideo`, Chrome registered the HTML CSS `background-image` `<div class="hk-tile">` elements (`clouds.webp`) and the attached `#flt-pv-1 > video` first frame (`hero_clouds.mp4`) as late Largest Contentful Paint candidates, hijacking Desktop LCP from ~0.24 s–0.33 s up to ~3.9 s–21 s; (2) declaring both `Plex` and `Roboto` mapped to the same `IBMPlexSansArabic-*.ttf` files in `pubspec.yaml` (`ADR-126`) caused CanvasKit's `SkiaFontCollection.loadAssetFonts` to fetch the identical `.ttf` bytes twice in parallel, while `<link rel="preload" as="font" crossorigin>` + `@font-face` in `web/index.html` triggered duplicate/triple Font-vs-Fetch transfers for `Lalezar-Regular.ttf` and `IBMPlexSansArabic-Regular.ttf` before CanvasKit's `window.fetch`; and (3) `tool/perf/run_lighthouse.mjs` lacked `lcpElement`, `duplicateTransfers`, `scriptEvalMs`, and `consoleErrors` reporting.
- **Decision:**
  1. **Render `HeroAmbientLayer` haze strip on `<canvas>` (`lib/ui/widgets/hero_ambient_web.dart`):** Replaced the 3 CSS `background-image` `<div class="hk-tile">` nodes inside `.hk-haze` with a single `<canvas class="hk-haze">` (`_buildHaze` / `_loadHazeImage` / `_drawHazeStrip`) drawing the normal/mirrored/normal 3-tile `clouds.webp` strip once per resize (capped to `img.naturalWidth` via `scale = min(1.0, nw / size.width)`), preserving the CSS `hk-haze` transform drift animation, `HeroAmbientSpec.hazeVeil`, `BottomFeather.cssMask`, `hk-paused` offscreen pause, and RTL/LTR behavior with zero HTML image LCP candidates.
  2. **Render `HeroVideo` onto `<canvas>` from an off-DOM `<video>` (`lib/ui/widgets/hero_video_web.dart`):** Replaced `HtmlElementView.fromTagName(tagName: 'video')` with `HtmlElementView.fromTagName(tagName: 'canvas')` (`className = 'hk-video'`, `BottomFeather.cssMask`, `cssFilter`, `opacity` fade-in on `playing`) painted from a detached off-DOM `HTMLVideoElement` (`_createOffDomVideo`) via `requestAnimationFrame` throttled to ~30 fps (`_minFrameIntervalMs = 32`), preventing `<video>` from becoming a post-splash Desktop LCP element while preserving autoplay-refusal poster fallback, alignment cropping, and `dispose()` stream release.
  3. **Eliminate duplicate/triple `.ttf` downloads (`pubspec.yaml`, `lib/core/theme.dart`, `web/index.html`):** Removed the duplicate `Plex` family entry in `pubspec.yaml` and changed `AppFonts.body` in `lib/core/theme.dart` from `'Plex'` to `'Roboto'` (the single `pubspec.yaml` family pointing to `IBMPlexSansArabic-Regular.ttf` and `IBMPlexSansArabic-Bold.ttf` weight `700`), stopping CanvasKit from parallel-fetching the same `.ttf` assets under two families. Replaced `<link rel="preload" as="font" crossorigin>` and `@font-face` rules for `Lalezar` and `IBM Plex Sans Arabic` in `web/index.html` with a single-fetch `Lalezar-Regular.ttf` `FontFace` registration (for `#splash h1`, falling back to `system-ui` on `#splash` body) paired with a one-shot `window.fetch` cache handoff (30 s safety restore) so CanvasKit's `FontManifest` fetch reuses the exact in-flight/cached `ArrayBuffer` with zero duplicate wire `.ttf` transfers and zero `fonts.gstatic.com` requests.
  4. **Strengthen CI bundle guard (`tool/check_web_bundle.mjs`, `tool/check_web_bundle.test.mjs`):** Updated `verifyFontManifest` (`findDuplicateFontAssets`, `duplicateAssets`) to fail if any font asset path appears under more than one `FontManifest.json` family entry.
  5. **Evaluate splash `seal.png` (kept unchanged):** Measured `assets/branding/seal.png` (`384x384`, `27,287 B` / `26.6 KiB`, shared between `#splash` and Flutter `ChurchSeal`/`SealTab`); lossless recompression saved only `12 B` and downsizing to `208x208` saved `~14.5 KiB` (below the `15 KiB` net savings threshold) while degrading `3x` retina sharpness, so it was left unchanged.
  6. **Upgrade Lighthouse harness (`tool/perf/run_lighthouse.mjs`, `tool/perf/run_lighthouse.test.mjs`):** Added `extractLcpElement`, `extractDuplicateTransfers` (counting repeated wire transfers with `transferSize > 0` and wasted bytes), `extractScriptEvalMs`, and `extractConsoleErrors`, plus summary/Markdown columns (`LCP Element`, `Dupes`, `Script Eval`, `Console Err`).
- **Alternatives rejected:**
  - *Removing `Roboto` from `pubspec.yaml` and keeping `Plex`:* rejected because CanvasKit's `SkiaFontCollection.loadAssetFonts` falls back to `fonts.gstatic.com` whenever `Roboto` is absent from `FontManifest.json` (`ADR-126`).
  - *Keeping `<link rel="preload" as="font">` + `@font-face` alongside CanvasKit `fetch()`:* rejected because browser font-preload cache partitioning vs `fetch()` caused duplicate `.ttf` wire transfers in PSI traces.
  - *Downsizing `assets/branding/seal.png` to `208x208` or shipping a second splash-only PNG:* rejected because `< 15 KiB` net savings did not justify losing `3x` retina sharpness or adding a second asset.
- **Consequences:** Local `--release` Lighthouse on `/` verified Desktop LCP = `0.24s` (`<= 1.0s`), A11y = `100`, SEO = `100`, and CDP checks confirmed `0` `.hk-tile` divs, `0` attached `<video>` elements, and only `div#splash > h1` in LCP entries, with zero `fonts.gstatic.com` requests and zero duplicate `.ttf` wire transfers (`test/pagespeed_test.dart`, `test/perf_leftover_bytes_test.dart`, `test/accessibility_test.dart`, `tool/check_web_bundle.test.mjs`, `tool/perf/run_lighthouse.test.mjs`). Live post-deploy PSI verification and PR 3 (`docs/perf-final`) remain on hold pending Step B live CPU profiling.

## ADR-129 — Defer Web Boot Tickers Behind `ContentReady` (`perf/defer-boot-tickers`)

- **Context:** Step B live profiling (`1350x940` Desktop with `--disable-gpu`) explained why Desktop `main.dart.js` burned more CPU (`22.2 s` active, `12.5 s` TBT across `205` long tasks) than Mobile (`9.7 s` active, `4.3 s` TBT): while opaque HTML `#splash` covered the viewport before `app-content-ready` (on Desktop where `mobileMotionSuppressed` is `false`), Flutter widgets (`HeroStage`, `SkeletonBox`, `_PulseDot`, and `FeatureGate`/`DeferredLoader` `CircularProgressIndicator`) pumped ~200 invisible animation frames behind `#splash`, triggering full `1350x940` `CkOffscreenSurface.rasterizeToImageBitmaps` (`createImageBitmap` `11.29 s` self CPU) and delaying Firestore `Listen/channel` by `+9.07 s` (creating the `~11.7 s` `flutter-first-frame -> app-content-ready` gap and live PSI `Listen/channel` timeouts). Meanwhile `Intl.v8BreakIterator` (`6.8 ms`), `HeroAmbientLayer._drawPhase` (`3.5 ms`), `daily_verses.json` (`1–4 ms`), `HeroVideo` (already post-idle), and Sentry `autoInitializeNativeSdk` (`17 ms`, kept for ADR-034) were minor and intentionally left untouched. *(Note: this decision implements PR B requested under the label "ADR-127" and is numbered `ADR-129` because `ADR-127` and `ADR-128` are already assigned in this log.)*
- **Decision:**
  1. **Add `ContentReady.whenSignalled`, `ContentReady.idle`, `ContentReadyWaiter`, and test hooks (`lib/core/content_ready.dart`, `content_ready_web.dart`, `content_ready_stub.dart`, `lib/core/motion_env.dart`):** Exposed `ContentReady.whenSignalled` (completes immediately on `ContentReady.signal()`, or immediately when `!ContentReady.isWeb` / already signalled, bounded by `ContentReady.maxWait` lowered from `12 s` to `9 s` so `whenSignalled` never remains frozen after `web/index.html`'s `9 s` `splashDone` fallback hides `#splash` — Sentry Seer review fix), `ContentReady.idle`, `ContentReady.resetForTest()`, `ContentReady.debugIsWebOverride`, `ContentReady.debugAfterIdleOverride`, `MotionEnv.debugIsTestOverride`, and `ContentReadyWaiter` so each gated widget registers at most one listener cleanly across repeated `didChangeDependencies()` calls. `ContentReady.signal()` captures the current generation's `_idle` completer before scheduling `afterIdle` so an in-flight callback from an earlier generation cannot complete a post-`resetForTest()` completer (CodeRabbit review fix); `whenIdle` runs after `signal()` + `600 ms` fade + up to `2 s` `requestIdleCallback` (`2.5 s` safety timer; guarded with `if (!_signalled)` before `_armCap()`).
  2. **Gate continuous `.repeat()` tickers and boot spinners on web:**
     - `HeroStage` (`lib/ui/widgets/golden.dart`): `_bootReady = !ContentReady.isWeb || ContentReady.idle`; `_clock.repeat()` and Ken Burns (`Transform.scale`) stay inactive behind `#splash` until `ContentReady.whenIdle` completes (and never start at all when `_videoOn` is already true on desktop web). Updated `heroVideoPlatformAllowed` default `isWeb` fallback to `ContentReady.isWeb`.
     - `SkeletonBox` (`lib/ui/widgets/common.dart`): stays static (`_static = true`, rendering `_box(context.pal.surfaceAlt)`) on web while `!ContentReady.signalled`, starting `_c.repeat(reverse: true)` only after `ContentReady.whenSignalled` resolves if still `mounted && !mobileMotionSuppressed(context)`.
     - `_PulseDot` (`lib/ui/widgets/today_widgets.dart`): stays static at opacity `1.0` on web until `ContentReady.whenIdle` completes, then calls `_c.repeat(reverse: true)` if `mounted && !mobileMotionSuppressed(context)`.
     - `BootSafeSpinner` (`lib/ui/widgets/common.dart`, used by `FeatureGate` in `lib/ui/widgets/feature_gate.dart` and `DeferredLoader` in `lib/ui/widgets/deferred_loader.dart`): renders static determinate `CircularProgressIndicator(value: 0.75, semanticsValue: '')` wrapped in `Semantics(role: SemanticsRole.loadingSpinner, child: ExcludeSemantics(...))` on web while `!ContentReady.signalled` (preserving `Key('featuresLoading')` with zero active ticker behind `#splash` and without announcing a fake `75%` progress-bar value — Sentry Seer review fix) and switches to indeterminate `CircularProgressIndicator(value: null)` once `ContentReady.whenSignalled` resolves.
  3. **Tests (`test/defer_boot_tickers_test.dart`, `test/content_ready_test.dart`, etc.):** Verified web readiness gating before/after `ContentReady.signal()`, active hero video skipping Ken Burns, `motion: false` / reduced motion / `< 600 px` mobile width / off-screen pause / pre-signal `dispose()` safety, and unchanged off-web synchronous behavior.
- **Consequences:** Local `--disable-gpu` Desktop `1350x940` `--release` tracing on `/` shows zero continuous Flutter animation pumping during boot, `createImageBitmap` CPU time down from `11,291 ms` to `804 ms` (`-92.9%`), active CPU down from `22,200 ms` to `5,060 ms` (`-77.2%`), `flutter-first-frame -> app-content-ready` gap down from `11.72 s` to `2.80 s`, `Listen/channel` start delay down from `+9.07 s` to `+1.45 s`, and identical post-splash visuals at `320/400/1400 px` RTL/LTR (`0` `fonts.gstatic.com`, `0` duplicate `.ttf` transfers, `check_web_bundle.mjs` `1,131,441 B` gzip `+30,559 B` headroom). Live post-deploy `--disable-gpu` comparison and final `docs/perf-final` closeout follow deploy.

## ADR-130 — Privacy-Light Visitor Measurement via Cloudflare Web Analytics (`feat/cloudflare-web-analytics`)

- **Context:** The portal had zero usage analytics (`lib/`, `web/index.html`, `pubspec.yaml`), leaving weekly visitor counts, top pages, and mobile/desktop split unknown. Adding a Dart SDK would grow `main.dart.js` toward the `1,162,000 B` gzip ceiling and risk regressing the `#256` Lighthouse baseline.
- **Decision:**
  1. **Deferred, zero-Dart-bundle loader in `web/index.html` (`<script id="cf-web-analytics">`):** Schedules `https://static.cloudflareinsights.com/beacon.min.js` on `window.load` with `defer`, `fetchpriority="low"`, and `data-optional="1"` (so an ad-blocker blocking the beacon never triggers `splashFailed()` in the capture-phase script error listener).
  2. **Strict canonical production host & initial-route gating:** Loads only when `location.hostname` is `maximos-domadios-church.web.app` (excluding `maximos-domadios-church.firebaseapp.com` because Cloudflare validates the site hostname per apex domain and rejects cross-domain beacons with CORS), and skips when `location.pathname` or `location.hash` starts with `/admin` (or `#/admin`, `#/admin?`). Never loads on `localhost`, `127.0.0.1`, PR preview channels (`--pr-*`), `asafra-church-portal.web.app`, or the native Android app (which does not serve `web/index.html`).
  3. **Build-time token injection (`tool/inject_cf_analytics.mjs` & `.github/workflows/deploy.yml`):** `web/index.html` commits only the dormant placeholder `__CF_WEB_ANALYTICS_TOKEN__`. Production `push` builds on `main` inject `vars.CF_WEB_ANALYTICS_TOKEN` right before `tool/gen_og_shells.mjs` so static per-route OG HTML shells inherit the token while PR previews remain dormant.
  4. **What is collected & why it is cookieless:** Cloudflare Web Analytics collects aggregate pageviews, SPA route transitions, referrer hosts, device/browser category, and country without setting any cookies, localStorage identifiers, or cross-site tracking, and without logging query strings or sending PII. Because Cloudflare Web Analytics drops query strings, `?src=wa` (planned `PR D`) will not be measurable there; how to measure `PR D` is left as an open question.
  5. **Admin SPA navigation & dashboard reporting filters:** Because Firebase Hosting is not proxied through Cloudflare, proxy-only Cloudflare Web Analytics Rules are not available to block ingestion. Initial `/admin` loads never boot the beacon, while client-side SPA transitions into `/admin` from a public route remain measured and should be excluded using a `/admin*` **dashboard filter** when viewing reports.
- **Consequences:** `0 B` Dart bundle growth, zero cookies, no impact on critical-path boot (`#256` baseline preserved), automated verification in `web/analytics_beacon.test.mjs` and `tool/inject_cf_analytics.test.mjs`, and `PR D` (`?src=wa`) measurement left open since query strings are stripped.

## ADR-131 — Admin Login: Remember-Me Off by Default & Empty-Field Validation (`fix/admin-login-remember-me`)

- **Context (Phase 9 `PR A`):** On shared church/family devices, `_AdminPageState._loadRememberMe()` passed `initialRememberMe: _rememberMe` from `SharedPreferences` (`admin_remember_me`) into `AdminLoginForm`, causing fresh `/admin` login screens to start with «افتكرني (جهاز شخصي)» pre-checked if an earlier session had ticked it. Additionally, `_AdminLoginFormState._signIn()` submitted empty email/password values directly to Firebase Auth instead of validating client-side first.
- **Decision:**
  1. **Always start `rememberMe = false` on fresh login (`lib/ui/admin/admin_page.dart`):** Stopped passing `initialRememberMe: _rememberMe` to `AdminLoginForm` in `_AdminPageState.build()` so every fresh login mount defaults to `false` regardless of prior `SharedPreferences`, while keeping `_loadRememberMe()` for already-authenticated reloads (`user != null` → `AdminCheckGate`) and `setPersistence(rememberMe ? Persistence.LOCAL : Persistence.SESSION)` in `lib/ui/admin/admin_access.dart` applied only when ticked for that sign-in.
  2. **Per-field empty validation (`lib/ui/admin/admin_page.dart`, `lib/ui/admin/admin_strings.dart`):** Added `emailRequired` («أدخل البريد الإلكتروني» / "Enter your email") and `passwordRequired` («أدخل كلمة المرور» / "Enter your password") checks in `_AdminLoginFormState._signIn()` (`_email.text.trim().isEmpty` / `_password.text.isEmpty`), displaying `errorText` per field (cleared on edit) and returning early with zero `onSignIn` / Firebase Auth calls.
- **Consequences:** Shared devices never inherit a checked remember-me box on `/admin`, empty submits avoid wasted Firebase Auth network calls, and `test/admin_login_test.dart` verifies all cases in AR/EN.

## ADR-132 — Admin Notifications: Neutral Loading State & Scrubbed Composer Errors (`fix/admin-notifications-flash-e1`)

- **Context (Phase 9 `PR B`):** While `_notificationsStream` in `NotificationsAdminSection` (`lib/ui/admin/notifications_admin.dart`) was in `ConnectionState.waiting` with `!notifSnap.hasData`, `_statusCard` evaluated `_schedule.health` on `NotifySchedule.fromDoc(null)` (`SenderHealth()`), flashing a non-loading status («خدمة الإرسال لم تعمل بعد» / stopped copy) before the first Firestore snapshot arrived. Additionally, unexpected errors thrown by `saveDocsFresh` in `_saveDraft()` only showed an unscrubbed SnackBar without updating the composer banner (`draft-error`) or reporting through `ErrorReporting.capture`.
- **Decision:**
  1. **Neutral loading state in `_statusCard` (`lib/ui/admin/notifications_admin.dart`):** Pass `loading: notifSnap.connectionState == ConnectionState.waiting && !notifSnap.hasData` into `_statusCard(context, loading: ...)` so initial loading renders `ValueKey('sender-health-loading')` with `CircularProgressIndicator` and `nm_senderLoading` / `nm_senderLoadingHint`, and never flashes stopped or never-run copy.
  2. **Token/PII scrubbing & visible E1 composer error banner (`lib/domain/error_privacy.dart`, `lib/ui/admin/notifications_admin.dart`):** Extended `scrubText` in `lib/domain/error_privacy.dart` to redact bearer tokens, FCM registration tokens (`...:APA91b...`), labeled secrets (`token=`, `uid=`, `api_key=`, etc.), and opaque 28+ char tokens. In `_saveDraft()`, unexpected exceptions now redact draft title/body text + scrub tokens/PII, report via `ErrorReporting.capture(..., section: 'admin_notifications', source: 'save_draft')`, and display `ValueKey('draft-error')` (`nm_saveFailed` with `{e}`) alongside the SnackBar; `health.lastError` is also scrubbed via `scrubText`.
- **Consequences:** Opening `/admin` notifications under slow connections shows a neutral loading indicator instead of flashing stopped/never-run status, every composer validation and save/enqueue failure is visibly surfaced in Arabic/English without leaking tokens or PII, and `test/notifications_admin_test.dart` covers all paths.

## ADR-133 — Confirmed Public Mobile QA Fixes (`fix/public-mobile-qa-confirmed`)

- **Context (Phase 9 `PR C`, after Owner Phone Gate):** Owner real-phone verification confirmed that `/contact` map trapped vertical touch scrolling while `/readings` date picker (`حسناً`) worked as expected; `/readings/2026-02-29` silently fell back to today's readings without an invalid-date notice; `/ask` Arabic replies could emit raw `/contact` paths or `AM`/`PM`; and `FittedCover` (`MilestoneCard`) showed a blank `surfaceAlt` box while loading under slow connections. Cold deep-link back navigation from `/about/priests/<id>` to `/about` was also verified.
- **Decision:**
  1. **Mobile map scroll pass-through (`lib/ui/widgets/map_embed.dart`, `lib/ui/widgets/map_embed_web.dart`):** Wrapped `MapInteractionGuard.child` in `IgnorePointer(ignoring: !_active)` so Flutter Web's `HtmlElementView` platform view does not intercept touch gestures while locked, added `touchAction = active ? 'auto' : 'pan-y'` on the `iframe`, and wrapped the guard in `TapRegion(onTapOutside: ...)` so tapping outside on touch screens relocks scroll.
  2. **Invalid readings date notice (`lib/ui/pages/readings_page.dart`):** When `_dateValid` is `false` (e.g., `/readings/2026-02-29`), `_loadReadings()` skips fetching today's readings and both tabs render `_buildInvalidDateView` with `readingsInvalidDate` (`Key('readingsInvalidDateNotice')`) and `readingsGoToTodayButton`.
  3. **`/ask` reply formatting (`lib/domain/simple_markdown.dart`, `lib/ui/pages/assistant_page.dart`):** Added pure-Dart `formatAssistantReply(text, arabic: ...)` to convert bare `/contact` paths into clickable `[صفحة تواصل معنا](/contact)` / `[Contact page](/contact)` links and `AM`/`PM` into `ص`/`م` in Arabic replies without mutating `buildAssistantContext` golden prompt hashes.
  4. **Cover loading placeholder (`lib/ui/widgets/styled_image.dart`):** Added `Key('coverLoadingPlaceholder')` (`surfaceAlt` + subtle `Icons.image_outlined`) to `FittedCover`'s foreground `MediaImageView`, preserving ADR-017 optional image parity (`CardCover` still returns `SizedBox.shrink()` when `image == null`).
- **Consequences:** All 7 tests in `test/pr_c_mobile_qa_test.dart` (covering map scroll/TapRegion, cold `/about/priests/<id>` back navigation, `/readings/2026-02-29`, `formatAssistantReply`, and `FittedCover`/`MilestoneCard` parity) pass alongside the full suite.

## ADR-134 — Admin WhatsApp Copy (`?src=wa`) & 30-Day Stale Stamp (`feat/admin-whatsapp-copy-and-stale-stamp`)

- **Context (Phase 9 `PR D`):** Volunteer servants needed a one-tap way to share announcements, scheduled pushes, and schedule items in parish WhatsApp groups carrying `?src=wa` for Cloudflare Web Analytics attribution, plus visibility into when each item or section was last updated without modifying `firestore.rules` (preserving the 1,000-expression rules budget).
- **Decision:**
  1. **Pure-Dart WhatsApp formatter & `?src=wa` attribution (`lib/domain/admin_whatsapp.dart`):** Added `appendWhatsAppAttribution`, `adminSectionShareUrl`, `formatAdminWhatsAppMessage`, and `formatScheduledPushWhatsAppMessage` using `kCanonicalOrigin` (`lib/domain/share.dart` stays untracked for public user shares). All generated links preserve existing query parameters/fragments, append `src=wa`, and respect `FeatureSettings.routeEnabled` / `Sections` toggles (returning `null` / omitting links when a section is disabled). Wired into `CollectionListScreen`, `DocEditor`, and `NotificationsAdminSection` via `CopyWhatsAppButton` and `copyAdminWhatsApp` (`lib/ui/admin/freshness_stamp.dart`).
  2. **Pure-Dart freshness classification & 30-day stale nudge (`lib/domain/admin_freshness.dart`):** Added `adminAgeDays`, `adminFreshnessOf`, and `sectionFreshnessOf` using `CairoTime` calendar days against existing `updatedAt`/`updatedBy` metadata written by `AdminRepository._stamp` (zero `firestore.rules` changes). Legacy/seeded documents with `updatedAt == null` classify as `AdminFreshness.undated` («غير مؤرخ» / "Undated") and never trigger a stale warning; items/sections `> 30` Cairo calendar days old display the «منذ أكثر من ٣٠ يوماً — راجعه» / "Over 30 days old — review" badge via `AdminFreshnessStamp` in `CollectionListScreen`, `DocEditor`, and `ChurchInfoScreen`.
- **Consequences:** Servants can copy ready-to-paste WhatsApp messages with `?src=wa` attribution, stale sections/items stand out without false alarms on undated seed docs, `firestore.rules` is untouched, and `test/domain/admin_whatsapp_freshness_test.dart` + `test/admin/admin_whatsapp_freshness_widget_test.dart` cover all cases.

## ADR-135 — Suppress `InstallBanner` on Input Routes, Offline, and Open Keyboards

- **Context:** Floating `InstallBanner` at the bottom of `AppShell` could overlap interactive bottom controls on `/ask`, `/contact`, and `/search` on mobile web, prompt unfinishable APK downloads while offline, or sit above an open soft keyboard.
- **Decision:**
  1. **Pure-Dart suppression (`lib/domain/app_install.dart`):** Extended `shouldShowInstallBanner` with route suppression for `/admin`, `/ask`, `/contact`, and `/search` (including nested subpaths and query strings) and optional `isOnline` (default `true`) and `keyboardOpen` (default `false`) flags.
  2. **Widget wiring (`lib/ui/widgets/install_banner.dart`):** `InstallBanner.build` watches `connectivityProvider` and reads `MediaQuery.viewInsetsOf(context).bottom > 0`, passing both to `shouldShowInstallBanner`. `InstallBanner` remains mounted in `AppShell` so its 4-second delay timer and session dismissal state persist across route changes, and `shouldShowInstallEntry` keeps permanent install access in `_AppDrawer` and `Footer`.
- **Consequences:** Mobile chat, contact, and search controls stay unobstructed, no install prompt appears while offline or typing, and `test/install_banner_test.dart` + `test/install_banner_widget_test.dart` cover all suppression rules and 320/400/1400 px RTL/LTR layouts.

## ADR-136 — `/ask` Synchronous Send Lock, Inline Status Bubble, Composer Quota Counter & Loading Header

- **Context:** On `/ask`, `_AssistantPageState._send` awaited `seasonsProvider.future` and `assistantUsageStoreProvider.future` before setting `_busy = true`, allowing rapid double-taps on Send or suggestion chips to burn the 3-question Cairo-day limit. Slow or throttled requests (confirmed by Sentry `CHURCH-PORTAL-Y` timeout and `CHURCH-PORTAL-Z` App Check throttling) showed only a bare 22×22 spinner with screen-reader-only text, visitors had no visibility into remaining daily questions before sending, and both `AssistantGate` and `AssistantPage` omitted `CustomizablePageHeader` while `settingsProvider` loaded.
- **Decision:**
  1. **Synchronous send lock (`lib/ui/pages/assistant_page.dart`):** Set `_busy = true` synchronously at the start of `_send` before any provider `await`, always clear `_busy` in `try`/`finally`, keep `_input` intact and omit the user bubble when `precheck` blocks a question, and disable suggestion `ActionChip`s, `TextField` (`enabled: !_busy`, `onSubmitted: _busy ? null : ...`), Send, and Retry buttons while `_busy`.
  2. **Inline status bubble (`lib/ui/pages/assistant_page.dart`):** Replaced the bare spinner with `_statusBubble` (`Key('askStatusBubble')`) styled like an assistant bubble, pairing the spinner (`ExcludeSemantics`) with visible localized `context.tr('sending')` text inside `Semantics(liveRegion: true, container: true)`.
  3. **Pure-Dart remaining quota & composer caption (`lib/domain/assistant_quota.dart`, `lib/ui/pages/assistant_page.dart`):** Added `DailyUsage.remaining(String today, int limit)` clamped at 0, added deferred `/ask`-only strings `askQuotaLeft` and `askQuotaReset` to `_assistantStrings`, and rendered a single-line `Key('askQuotaCaption')` above the composer watching `assistantUsageStoreProvider`, `assistantSettingsProvider`, `seasonsProvider`, and `nowProvider` with `localDigits`.
  4. **Stable loading header (`lib/ui/widgets/assistant_gate.dart`, `lib/ui/pages/assistant_page.dart`):** Rendered `CustomizablePageHeader(pageKey: CustomizablePages.ask, title: context.tr('askTitle'), icon: Icons.auto_awesome_rounded)` above the loading spinner in both `AssistantGate` and `AssistantPage`.
- **Consequences:** Double-taps during pending provider resolution trigger at most one `AssistantModel.generate` call, sighted and screen-reader users see clear localized progress and remaining Cairo-day quota (3 ordinary / 6 exceptional season) with zero main-bundle growth, loading transitions no longer flash a headerless spinner, and `test/assistant_test.dart` verifies all behaviors across EN/AR and 320/400/1400 px viewports.

## ADR-137 — Shared Admin Stream Error View with Retry & Localized Firebase Guidance (`stitch/admin-stream-error-view-retry`)

- **Context:** Sentry issues `CHURCH-PORTAL-11` and `CHURCH-PORTAL-10` confirmed live `[cloud_firestore/permission-denied]` and network stream failures reaching `/admin`. Five admin screens (`CollectionListScreen`, `ChurchInfoScreen`, `MessagesScreen`, `AdminsScreen`, `SeasonPresetScreen`) rendered raw exception strings without a retry control, `FeaturesScreen` / `ContactCategoriesScreen` / `AdvancedOwnerScreen` formatted errors without retry, and `NotificationsAdminSection` ignored stream errors and silently populated default-off toggles.
- **Decision:**
  1. **Localized Firebase error guidance (`lib/ui/admin/validators/admin_editor_helpers.dart`, `lib/ui/admin/admin_strings.dart`):** Enhanced `formatAdminError` so `permission-denied`, `unavailable`, and `unauthenticated` return `[$code]` plus plain Arabic-first / English guidance strings stored in the deferred `/admin` string table (`admin_strings.dart`, Golden Rule 12).
  2. **Shared `AdminStreamErrorView` (`lib/ui/admin/admin_stream_error.dart`):** Created a centered vellum recovery card (plus `compact: true` card mode for `AssistantSwitches`) with an error icon, localized headline/guidance, formatted diagnostic box, and a >= 48×48 logical px burgundy retry button (`context.tr('retry')`). Reports each distinct stream error once via `ErrorReporting.capture` without PII and deduplicates rebuilds by error instance identity.
  3. **Explicit retry resubscription across all affected admin screens:** Wired `AdminStreamErrorView` and `_retry()` (recreating `StreamBuilder` streams keyed by `ObjectKey`, resetting `_screenEpoch`/sequence maps in `CollectionListScreen`, using `MessagesFeed.retry()` + `_retryDeleted()` in `MessagesScreen`, reloading revisions in `FeaturesScreen`, and checking `featSnap.hasError` / `notifSnap.hasError` before `_populateFeatures` and `NotifySchedule.fromDoc` in `NotificationsAdminSection`).
- **Consequences:** Zero raw `${snap.error}` / `${feed.error}` / `${delSnap.error}` strings remain in `/admin`, admins never see silent default-off notification states on stream failure, `main.dart.js` stays within budget (all new code/strings remain inside the deferred `/admin` chunk), and `test/admin/admin_stream_error_test.dart` verifies all screens, RTL/LTR across 320/400/1400 px, 48×48 touch targets, and deduplicated Sentry capture.

## ADR-138 — Stitch Security Hardening: Phase 2 `push_rate_tokens`, `settings/church` & `openUrl` URI Allowlist, and Service-Worker Origin/Deep-Link Hardening (`fix/stitch-security-hardening`)

- **Context:** Stitch loop `cjyu88kCeW4` (*Harden Application Security*) identified three remaining defense-in-depth gaps:
  1. `push_queue/{id}` rules still operated in Phase 1 rollout mode, allowing clients to omit `push_rate_tokens/{day}_{sha256(token)}` and bypass the 20/day per-token cap.
  2. `settings/church.{mapsUrl,heroImageUrl}` only checked string length in `firestore.rules`, and `openUrl` / `mapsSearchUrl` in `lib/core/launch.dart` did not enforce an explicit URI scheme allowlist or non-empty HTTP(S) host check.
  3. `lib/core/push_env_web.dart` registered a `window` `message` listener alongside `navigator.serviceWorker`, did not check `MessageEvent.origin`, and emitted un-sanitized `type == 'open'` deep links to `AppShell` (`context.go(link)`).
- **Decision:**
  1. **Enforce Phase 2 `push_rate_tokens` on `push_queue` (`firestore.rules`):** Enabled `getAfter` checks for `push_rate_tokens/{pushTokenRateId(request.resource.data)}` (`lastAt == request.time` and `lastId == id`) on `push_queue/{id}` `create`.
  2. **HTTP(S) rules on `settings/church` + `openUrl` allowlist (`firestore.rules`, `lib/core/launch.dart`):** Added `optHttpUrl` on `mapsUrl` and `heroImageUrl` in `validChurch(d)` (using `d.get(k, '') is string && optHttpUrl(d, k, 500)` on the 6 URL fields to stay under Firestore's 1,000-expression evaluation limit, verified by a worst-case 31-key `setDoc` emulator test). Restricted `openUrl` to `{https, http, tel, mailto}` with non-empty host checks for `http`/`https` (after trimming and normalizing scheme-less URLs to `https`), and validated `mapsSearchUrl` with HTTP(S) fallback.
  3. **Service-worker-only listener, origin check & deep-link sanitization (`lib/domain/push.dart`, `lib/core/push_env_web.dart`, `lib/ui/widgets/app_shell.dart`):** Removed `web.window.addEventListener('message', ...)`, added pure `isTrustedServiceWorkerOrigin(eventOrigin, expectedOrigin)` (allowing exact same origin or the browser's empty-origin `""` quirk on `navigator.serviceWorker` while rejecting foreign origins, prefix spoofs, scheme downgrades, and empty `expectedOrigin` when `eventOrigin` is nonempty), and applied `safeNotificationLink` in both `push_env_web.dart` and `app_shell.dart`.
- **Consequences:** Single-token spam cannot bypass the 20/day cap (cached pre-Phase-1 web clients must reload to sync push topics), custom/dangerous URI schemes are blocked both in Firestore rules and client-side `openUrl` / `mapsSearchUrl`, cross-origin `window.postMessage` injection into the web push deep-link stream is eliminated, and all unit/emulator tests (`test/launch_test.dart`, `test/push_domain_test.dart`, `tool/rules_test/rules.test.mjs`) pass.

## ADR-139 — Time Engine: Half-Open `[startsAt, endsAt)`, Cairo DST, Overnight Vigils & Dart/Node Parity (`fix/seasons-time-dst-parity`)

- **Context:** Season boundary checks in `lib/domain/season_schedule.dart` and `tool/push_reminders.js` used closed `[startsAt, endsAt]` endpoints, causing shared transitions (e.g. Holy Week ending `18:00` and Pascha starting `18:00`) to overlap at `18:00:00` and seasons ending at `00:00` to stay active on the following day. In addition, host-local `DateTime` arithmetic in `_seasonCoversWeekdayTimes` and `NextMassCard` (`eveOf`), `+ 86400 * 1000` ms stepping and `(endMin - startMin) * 60000` duration math in `tool/push_reminders.js`, missed `day - 1` overnight vigil carryover suppression in `occurrencesForDay` and `push_reminders.js`, and missing cross-season `sample` suppression in `push_reminders.js` created subtle DST and Dart/Node parity drift.
- **Decision:**
  1. **Half-open `[startsAt, endsAt)` across Dart & Node (`lib/domain/season_schedule.dart`, `tool/push_reminders.js`):** Updated `_instantInSeason` (`instant.isBefore(s.endsAt!)`), `_rangeOverlapsSeason` (`s.endsAt!.isAfter(start)`), `seasonEndedBeforeToday` (`!end.isAfter(todayStart)`), `isSeasonActiveAtMs` (`instantMs >= eMs` → `false`), and `isSeasonActiveOnCairoDay` (`eMs <= dayStartMs` → `false`).
  2. **Cairo DST-safe calendar & overnight math (`lib/domain/schedule.dart`, `lib/ui/widgets/cards.dart`, `tool/push_reminders.js`):** Switched `_seasonCoversWeekdayTimes` to `DateTime.utc(...)` calendar math, updated `NextMassCard` `eveOf` weekday lookup to `CairoTime.at(n.start.year, n.start.month, n.start.day + 1).weekday`, and extracted `stepCairoDate` (`Date.UTC`) and `computeServiceWindowUtc` (`cairoToUtc` with `day + 1` rollover for overnight ends) in `tool/push_reminders.js`.
  3. **Overnight vigil carryover & cross-season `sample` parity (`lib/domain/schedule.dart`, `tool/push_reminders.js`):** Extracted `_collectOvernightCarryover` in Dart and `collectOvernightCarryover` / `hasOverlappingRealSeasonService` / `planOccurrencesForCairoDay` in `tool/push_reminders.js` so `day - 1` overnight vigils overlapping `[dayStart, dayEnd)` supersede overlapping regular services on `day`, and `sample: true` services are suppressed by overlapping real services across seasons in both runtimes.
  4. **Shared parity fixture (`test/fixtures/seasons_time_parity.json`, `test/occurrences_parity_test.dart`, `tool/push_reminders.test.mjs`):** Locked all behaviors with a shared JSON fixture executed by both Dart and Node test suites.
- **Consequences:** Zero Firestore schema/rules changes (`npx wrangler deploy` deploys the updated Worker after merge); Dart and Node occurrence planners agree across Cairo spring-forward/fall-back DST transitions, `18:00` / `00:00` season boundaries, `day - 1` overnight vigils, and cross-season `sample` suppression.

## ADR-140 — Weekday-Shifted Fasts: `Season.replaceWeekdays`, a Dedicated `jonah_fast` Key & 320 px RTL Admin Labels (`feat/shifted-fasts-replace-weekdays`)

- **Context:** Coptic weekday-shifted fasts (Great Lent Mon–Fri, Jonah's Fast Mon–Wed) replace the regular weekday masses while Saturday/Sunday keep the regular schedule. The existing `replacesRegular` boolean could not express that, and Jonah's Fast shared the generic `fast` key with unrelated fasts. Phase 10 PR-0 already allowed `jonah_fast` in `firestore.rules` and validated an optional `replaceWeekdays` list (≤ 7 unique ISO ints `1..7`); PR-1a fixed half-open season bounds and Cairo DST. PR-1b adds the domain/UI/seed/docs side without touching the rules.
- **Decision:**
  1. **One key list (`lib/domain/season_keys.dart`, `lib/core/l10n.dart`):** Added `SeasonKeys.jonahFast = 'jonah_fast'` last in `SeasonKeys.all` (matching `seasonKeyList()` order) and to `fastFamily`, so the fast preset untick-weddings default, the `fast` verse fallback and the `fasting` theme apply automatically; added the admin label `opt_jonah_fast` («صوم يونان» / "Jonah's Fast"). The temporary PR-0 filter in `test/season_keys_assistant_test.dart` is gone, so `one list everywhere` asserts an `opt_<key>` label for every key.
  2. **Weekday replacement (`lib/domain/models.dart`, `lib/domain/schedule.dart`, `lib/state/notify_providers.dart`, `lib/domain/season_preset.dart`, `lib/domain/assistant_context.dart`, `tool/push_reminders.js`):** `Season.replaceWeekdays` (default `const []`) is parsed by `Season.fromMap` (invalid/out-of-range dropped) and `Season.replacesOn(day)` returns `replacesRegular || replaceWeekdays.contains(day.weekday) || replaceDates.contains(ymd)`. `occurrencesForDay`'s bounded `replacing` set, the mass-schedule page/cards and the assistant's prompt use `replacesOn(today)`, and `seasonForcedActive` / preset copies preserve the list. Node's `doesSeasonReplaceOnDay` derives the ISO weekday when omitted and `planOccurrencesForCairoDay` uses it, so reminders match the UI.
  3. **Admin form (`lib/ui/admin/admin_schema.dart`, `lib/ui/admin/doc_editor.dart`):** `replaceWeekdays` is `FieldType.weekdays` (one chip per ISO weekday) with `showWhen: MapEntry('replacesRegular', [false])`; `replaceDates` gets the same gate. `FieldType.weekdays` and `FieldType.dateList` now render their label as a wrapping `Text` heading above the bordered chip box (plus the non-empty `hintAr`/`hintEn`) instead of `InputDecorator.labelText`, which clipped long Arabic labels at 320 px RTL. `seasons.active.hintAr` still contains «فعّله» (`test/admin/schema_test.dart`).
  4. **Seed templates (`tool/gen_seed.py`, `assets/seed/seed.json`, `tool/known_seed_ids.json`):** Added `great-lent-2027` (`great_lent`, 8 Mar → 23 Apr 2027, `replaceWeekdays: [1,2,3,4,5]`) and `jonah-fast-2027` (`jonah_fast`, 22–24 Feb 2027, `replaceWeekdays: [1,2,3]`), both `replacesRegular: false`, `sample: true`, `active: false`: they are examples, so they ship switched off and leave the regular schedule untouched until the church adds the fast's own liturgies.
  5. **Widget tests (`test/admin/doc_editor_season_replace_test.dart`):** Assert both fields disappear while «يستبدل الجدول العادي» is on and appear with their hints when it is off, and that at 320 px RTL Arabic both headings wrap (multi-line, no `TextOverflow.ellipsis`, no overflow exception).
- **Consequences:** A weekday-shifted fast replaces only its weekdays; Saturday/Sunday keep the regular masses. Jonah's Fast is isolated from generic `fast` liturgies while inheriting the `fast` verses and `fasting` theme. No Firestore rules/schema change in PR-1b (PR-0 already covers `jonah_fast` + `replaceWeekdays`); the seed gains two inactive sample seasons, so no public schedule changes until an admin switches them on.

## ADR-141 — Staged Preset Admin UX, Night-2 Clearing & the Worker Meeting Gate (`feat/season-preset-staged-ux`)

- **Context:** PR-2 Task 1 (ADR-133 model) made an applied preset staged: it overlays the live switches only inside `[startsAt, endsAt)` and touches nothing before the season starts. The admin screen still showed only two states (running/expired), synced only a moved `endsAt`, refused every apply while any preset existed, and a hand edit of `today.liveUrl`/`today.liveEndsAt` in «اليوم والبث» could still be shadowed by the preset's older staged live target when the season started. The Cloudflare planner also scheduled meeting reminders during a `hideMeetings` season.
- **Decision:**
  1. **Three-state applied card (`lib/ui/admin/season_preset_admin.dart`, `presetStagedNote` in `admin_strings.dart`):** `_appliedCard` renders `presetStaged` (`!seasonRunningAt(now) && !expiredAt(now)`, activates automatically at `startsAt`), `presetActive` (running) or `presetExpired`, from `SeasonPreset.expiredAt`/`seasonRunningAt`.
  2. **Date sync (`_syncDates`, `planSyncDates`):** the sync offer appears when `season.startsAt` **or** `season.endsAt` differs from the preset's (`presetDatesChanged`, key `presetSyncEnd`), and one tap moves both dates; only a shortened season pulls a staged `liveEndsAt` that still equals the old end in — never later.
  3. **Apply over expired:** when the applied preset is expired, the apply checklist is shown under the applied card; `_apply` still blocks a staged/running preset or the same season, but an expired preset of another season is replaced via `planApplyOverExpired`, restoring the old season document in the same transaction (`PresetWrites.restoredSeasons`, written only when that season still exists).
  4. **Night-2 clearing (`planClearStagedLive` in `season_preset.dart`, `todaySaveWithStagedLiveCleared` in `admin_screens.dart`):** saving the Today document («اليوم والبث المباشر», `todaySettingsDoc`) with an edited `liveUrl`/`liveEndsAt` drops that field from `seasonPreset.staged` in the same write. Omitted keys (or `{}`) stay valid under `validSeasonPresetStaged` in `firestore.rules`. Note: `FeaturesEditor` never edits the live fields — today fields save through `ChurchInfoScreen`/`DocEditor`, which is where the clearing hooks in.
  5. **Worker meeting gate (`tool/push_reminders.js`):** `effectiveMeetingsAt(features, instantMs)` mirrors `FeatureSettings.effectiveAt` read-only — stored `sections.meetings=false` always hides; a `hideMeetings` preset hides only inside its half-open window (staged `[startsAt, endsAt)`, legacy from `appliedAt`). `appendMeetingReminders` skips occurrences at a hidden instant, while `collectActiveEventKeys` keeps `meeting-{id}` so subscribers are never purged during a short season. The Worker never writes `settings/features`; a future season with `announceUpcoming: false` has zero effect on either worker (owner test in `tool/push_daily.test.mjs`).
- **Consequences:** Admins see staged/running/expired at a glance, moving either season date re-windows the preset in one tap, a finished season's preset can be replaced without a manual restore first, manual nightly live edits always win over the staged copy, and meeting reminders pause exactly over the preset window without losing subscribers. No `firestore.rules` change (PR-2a's `validSeasonPresetStaged` already allows the cleared map).

## ADR-142 — Faithful Admin Date & Time Schedule Preview (`feat/faithful-admin-schedule-preview`)

- **Context:** The `/admin` → «معاينة الجدول في تاريخ» sheet only listed a chosen day's occurrences, always judged announcements against real `CairoTime.now()`, had no time-of-day simulation, and reimplemented the schedule/parallel-hall logic separately from `NextMassCard`. That drifted: the admin could see a different "next" service or parallel halls than a visitor, and an unannounced future season's badge could be wrong when previewing a different date. `resolveNextMassPresentation`/`resolveDayScheduleSnapshot` also carried 5–7 named arguments, keeping CodeScene health below 10.
- **Decision:**
  1. **`ScheduleSource` parameter object (`lib/domain/schedule_snapshot.dart`):** `const ScheduleSource({required liturgies, required seasons, ProgramOptions opts = const ProgramOptions(), bool includeUnannounced = false})`; `resolveNextMassPresentation(ScheduleSource, {required DateTime now})` and `resolveDayScheduleSnapshot(ScheduleSource, {required tz.TZDateTime day, required DateTime simInstant, Iterable<Season>? storedSeasons})`. `NextMassCard` builds the same source, so the public card and admin preview cannot diverge. Internal helpers (`_parallelsAroundNext`, `_around`, `_seasonsInEffect`, `_supersededRegular`, `_announcements`) keep every function ≤ 4 arguments.
  2. **`DayScheduleSnapshot` at `simInstant`:** `dayStart`, `simInstant`, `seasonsInEffect`, `ongoingFromPreviousDay` (overnight services begun the day before still running), `occurrences`, `supersededRegular`, `parallelByOccurrenceKey` (by `occurrenceSnapshotKey`), `announcedBySeasonId` (judged on the **stored** seasons at `simInstant`, so «include inactive» forcing a season on still shows it as unannounced) and `nextPresentation`.
  3. **Faithful sheet (`lib/ui/admin/schedule_date_preview.dart`):** seed `_day`/`_time` from `widget.now ?? CairoTime.now()`; a sticky header (`preview-pick-date`, 12-hour `preview-pick-time`, quick 06:00/08:00/18:00/23:30 chips, `preview-include-inactive`); a single `ListView` with effective `FeatureSettings.effectiveAt(simInstant)` pills, «يُقام الآن» + «التالي» (with `nowParallel`/`nextParallelSameTime`/`nextParallelThen`), seasons with `preview-unannounced-*`, the day's services with parallel halls, and `supersededRegular` in a collapsed `ExpansionTile` (`preview-suppressed-regular`). `showScheduleDatePreview` also reads `settings/features` via `watchDoc` and falls back to `const FeatureSettings()`. All time ranges use Western digits inside `Directionality.ltr`; layout is overflow-free at 320/400/1400 px RTL/LTR including `TextScaler.linear(2.0)`.
  4. **Unique tiles & tests:** every occurrence (including carryover) is keyed `ValueKey('preview-hit-<id>-<epochMs>')`; `test/schedule_date_preview_test.dart` covers the morning→revival transition, overnight vigil after midnight, collapsed suppressed regular, badge judged at `simInstant`, staged-preset pills, and the 320/400/1400 ± 200% matrix. `test/schedule_snapshot_test.dart`, `test/season_announce_admin_test.dart`, `test/schedule_validity_widgets_test.dart` and `test/arabic_date_picker_test.dart` use the new API/keys.
- **Consequences:** The admin preview now simulates the visitor's schedule view at any date **and time** using one shared, tested resolver — while intentionally keeping `includeUnannounced: true` (unlike `NextMassCard`'s `false`) and the «شغّل المواسم غير المفعّلة أيضاً» switch so admins can preview draft/disabled seasons with their «غير مُعلَن للزوار بعد» badge. Both changed files reach CodeScene 10.0, with no Firestore schema/rules change and no extra public reads (the preview reads `settings/features` only when the admin opens it).

## ADR-143 (assigned at merge) — Drawer `hostContext`, Web-Push Stale-Chunk Reload, Contact Honeypot Isolation & Hall-Booking Inbox (`fix/drawer-deferred-retry-honeypot`)

- **Context:** Four production resilience and admin-triage gaps (`PR-11.1`): (1) three handlers in `_AppDrawer` (`lib/ui/widgets/app_shell.dart`) called `context.go(...)` on the popped drawer `BuildContext` after `Navigator.of(context).pop()`, causing Sentry `TypeError` cascades; (2) four `web_push.loadLibrary()` call sites in `app_shell.dart` and `notifications_page.dart` bypassed `reloadStaleDeferredChunk`; (3) the contact form `_honeypot` `TextField` lived inside `AutofillGroup` and was focusable via keyboard Tab (`lib/ui/pages/contact_page.dart`); and (4) `messageIsOpen` (`lib/domain/contact_categories.dart`) treated only `'new'` as open so `'contacted'` hall bookings dropped out of the open inbox filter, while bulk "Mark handled" wrote `'handled'` onto bookings (`MessageStatus.booking` excludes `'handled'`).
- **Decision:**
  1. **Drawer navigation (`lib/ui/widgets/app_shell.dart`):** `_AppDrawer._popAndGo` closes the end drawer (`Scaffold.maybeOf(context)?.closeEndDrawer()`, falling back to `Navigator.of(context).pop()`) and navigates via `GoRouter.of(hostContext).go(path)` guarded by `hostContext.mounted` across nav tiles, `drawerSearch`, and `drawer-seal-open-notifications` (including `GoRouter.errorBuilder` routes outside `ShellRoute`).
  2. **Headless deferred-library reload (`lib/ui/widgets/deferred_action.dart`):** Added `loadDeferredLibraryWithStaleReload` (with `DeferredActionHandle` 4-second reload fallback and PII-free `ErrorReporting.capture`) and wired all 4 `web_push.loadLibrary()` sites in `app_shell.dart` and `notifications_page.dart`.
  3. **Honeypot isolation (`lib/ui/pages/contact_page.dart`):** Moved `_honeypot` outside `AutofillGroup`, wrapped it in `ExcludeFocus` + `ExcludeSemantics` + `Offstage` with `FocusNode(skipTraversal: true, canRequestFocus: false)` and `autofillHints: null`, and cleared `_honeypot.clear()` in `_clearFormFields()`.
  4. **Hall-booking inbox triage (`lib/domain/contact_categories.dart`, `lib/ui/admin/admin_screens.dart`):** Updated `messageIsOpen` to include `MessageStatus.contacted`, added `isBookingMessage` and `bulkHandledStatusForMessage`, skipped bookings in `_bulkMarkHandled` (disabling the bulk button when only bookings are selected), and rendered non-booking legacy statuses (e.g. `'handled'`) as the dropdown `hint` instead of coercing to `'new'`. No `firestore.rules` changes.
- **Consequences:** Eliminates deactivated-context drawer crashes, recovers headless `web_push` chunk loads after deploys, prevents keyboard/autofill users from tripping the contact honeypot, and keeps in-progress hall bookings visible and protected from invalid bulk `'handled'` writes. Covered by `test/app_shell_test.dart`, `test/deferred_action_test.dart`, `test/contact_page_test.dart`, and `test/contact_inbox_test.dart`.

## ADR-144 (assigned at merge) — `onAlert` Token, Theme-Driven Admin AppBars, Disabled Spinners, Status Pills & Update Buttons (`fix/admin-appbar-and-holyweek-contrast`)

- **Context:** Three Stitch UX/accessibility findings (`PR-11.2`: `7935f75c`, `0d151274`, `b910d987`): (1) translucent light/dark admin AppBar controls (`Save`, `Preview`, `LanguageToggle`, `preview-lang-toggle`) hardcoded `onPrimaryAccent` (`1.31:1`–`1.79:1`); (2) in `holyWeek` dark theme, destructive `FilledButton`s, `nav-messages-badge`, error `SnackBar`, and tinted status pills dropped to `2.47:1` or below `4.5:1`; (3) disabled loading `FilledButton`s (`onPressed: null` while busy) painted `onBar`/`onPrimary` over `onSurface @ 12%` (`1.27:1`–`1.33:1` on `/contact` in light themes, `1.19:1` in `holyWeek`); and (4) the four Android update buttons in `lib/ui/widgets/update_banner_io.dart` paired `pal.primary` with `pal.onBar` (`1.44:1` in `holyWeek`).
- **Decision:**
  1. **`onAlert` token (`lib/domain/occasion_theme.dart`, `lib/core/theme.dart`):** Added `onAlert` (`>= 4.5:1` over `alert`) to `SceneAccents` (`_golden`, `derive`, `all`, `checks`), exposed `OccasionColors.onAlert`, wired `onError: oc.onAlert` in `buildTheme`, and applied `onAlert` to destructive `FilledButton`s (`confirm_named.dart`, `collection_list.dart`, `media_sweep_card.dart`), `nav-messages-badge` (`admin_page.dart`), and `_snack` error `SnackBar` (`notifications_admin.dart`).
  2. **Theme-driven admin AppBar foregrounds:** Replaced `onPrimaryAccent` with `context.pal.primary` (Save in `doc_editor.dart`) and `context.pal.ink` (Preview in `doc_editor.dart`, `LanguageToggle` in `admin_page.dart`, `preview-lang-toggle` in `page_preview.dart`), preserving the translucent AppBar aesthetic.
  3. **Disabled spinners & status pills (`lib/core/theme.dart`):** Added `disabledButtonGrounds`, `disabledSpinnerFor([tint])`, and `pillForeground(tint, {alpha})` using `readableOn`, and applied them across `admin_page.dart`, `doc_editor.dart`, `notifications_admin.dart`, `unsaved_bar.dart`, `media_sweep_card.dart`, `contact_page.dart`, `notifications_page.dart`, `collection_list.dart`, and `admin_screens.dart`.
  4. **Android update buttons (`lib/ui/widgets/update_banner_io.dart`):** Switched all 4 `pal.primary` buttons (`updateNowButton`, `startDownloadButton`, `retryInstallButton`, `readyInstallButton`) from `pal.onBar` to `readableOn(pal.onPrimary, [pal.primary])`.
- **Consequences:** Guarantees `>= 4.5:1` text/badge/button contrast and `>= 3:1` (`>= 4.5:1`) disabled spinner contrast across all 7 occasion themes (`ThemePresets.occasions`), verified by 35 unit checks in `test/golden_hour_test.dart` and 5 widget regression tests in `test/accessibility_test.dart`.

## ADR-145 (assigned at merge) — Worker Conflict/Retry Hardening, Queue Checkpointing, Season Parity & Contact Inbox Alert (`fix/worker-push-livelock-retries-seasons`)

- **Context:** Six Cloudflare Worker gaps (`PR-11.3`: `519b09c1`, `5bf03607`, `845167cc`, `df89814a`, `9586af91`, `0c6bbc15`): (1) `patchDoc` (`tool/firestore_rest.js`) checked only HTTP 409/412 (missing HTTP 400 `FAILED_PRECONDITION`) and Worker fetches had no `AbortSignal` timeout or transient 429/5xx retries; (2) `tool/push_queue.js` ran `batchAdd` before `batchRemove` and never checkpointed partial progress when batches exceeded `MAX_IID_CALLS_PER_RUN` (20); (3) `_buildSeasonAlert` (`tool/push_daily.js`) reused the same `nid` for upcoming and start-day alerts; (4) `tool/push_reminders.js` lacked `isSeasonAnnounced` parity (ADR-139) when planning 7 days ahead; and (5) `contact_messages` arrivals had no Worker inbox alert.
- **Decision:**
  1. **Firestore REST resilience (`tool/firestore_rest.js`, `tool/push_sender.js`, `tool/cf_push_worker.js`):** Added `fetchWithTimeout` (`AbortController`, `8000 ms`) and `fetchWithRetry` (2 retries on 429/5xx/network errors) and updated `patchDoc` to mark HTTP 400 `FAILED_PRECONDITION` (when `currentUpdateTime` is present) as `err.isConflict = true` without retrying. Existing 10-minute `CLAIM_STALE_MS` locks prevent duplicate sends if post-send `patchDoc` fails.
  2. **Remove-first & queue checkpointing (`tool/push_queue.js`):** Ordered `batchRemove` before `batchAdd` and checkpointed remaining `rem`/`drop`/`fixedSynced` fields onto `push_queue/{id}` inside the existing `commitWrites` batch without incrementing `retryCounts` when forward progress occurs.
  3. **Season `nid` & reminder parity (`tool/push_daily.js`, `tool/push_reminders.js`):** Suffixed `_buildSeasonAlert` `nid` with `:upcoming` vs `:start` (leaving `_isPreSeasonAnnounceReady` untouched), and added `isSeasonAnnounced` in `tool/push_reminders.js` matching `lib/domain/season_schedule.dart` (ADR-139) to hide unannounced future seasons in `planOccurrencesForCairoDay`.
  4. **Zero-PII contact inbox alert (`tool/push_sender.js`):** Added `'meta/contact_rate'` to `_loadRunDocs`'s single `batchGetDocs` call; when `lastMsgId` changes from `health.lastContactMsgId`, fetches `contact_messages/{lastMsgId}` and, if `status === 'new'`, sends generic Arabic/English `admin_inbox_{ar,en}` FCM notices linking to `/admin` within `MAX_SUBREQUESTS_PER_RUN = 36` and with 0 KV writes.
- **Consequences:** Zero `firestore.rules` or Dart changes; safe before and after `npx wrangler deploy` (owner-gated). Covered by 197 passing Node tests across `tool/*.test.mjs`.

## ADR-146 (assigned at merge) — Worker Follow-up: Contact Alert Persistence, Transient IID Errors & prevToken Rotation (`cursor/pr-11-3b-worker-followup-dbf2`)

- **Context:** Post-merge review of `PR-11.3` (`bb455d4`) found four production bugs before the owner `npx wrangler deploy` gate: (1) `_notifyNewContactMessage` threw on `batchGetDocs` 429/5xx and skipped `_persistNotificationState` (duplicate scheduled/reminder sends); (2) `health.lastContactMsgId` advanced even when FCM failed or the dispatch budget skipped the alert (permanent swallow); (3) `fetchWithTimeout` abort/network errors lacked `err.isTransient`/`err.status`, so `_runSingleIidOp` permanently evicted queue docs; (4) `prevToken` cleanup consumed the 20-call IID cap and credited successes to `prevToken` rather than the owning token, so rotations with ≥15 reminder topics livelocked until `retryCounts` hit 30.
- **Decision:**
  1. **Contact alert isolation (`tool/push_sender.js`):** Wrap `_notifyNewContactMessage` in `try/catch` so failures never block `_persistNotificationState`. Advance `health.lastContactMsgId` only when both `admin_inbox_ar`/`admin_inbox_en` sends return `ok` (or the message needs no alert).
  2. **Transient IID thrown errors (`tool/push_queue.js`):** Treat `err.isTransient || err.status == null` as transient so abort/network failures retry instead of deleting the queue doc.
  3. **prevToken rotation checkpoint (`tool/push_queue.js`):** Credit `prevToken` cleanup successes to the owning queue item; persist remaining cleanup topics on `prevCleanup` (and clear `prevToken`/`prevCleanup` when finished) so 15/17/22+ reminder-topic rotations checkpoint without incrementing `retryCounts`.
- **Consequences:** Still zero Dart / `firestore.rules` / `wrangler.toml` changes; still within `MAX_SUBREQUESTS_PER_RUN = 36` and 0 new KV writes. Owner should deploy only after this follow-up merges. Covered by 204 passing Node tests across `tool/*.test.mjs`.

## ADR-147 (assigned at merge) — Honest Reminders Permission Gate, State-Gated `/notifications` & Live `/notifications/battery` Refresh (`feat/honest-reminders-and-notifications-ux`)

- **Context:** Visitors setting reminders saw a gold active badge even when notification permission or `NotifyType.reminders` was disabled (`b63c9a2d`), and `MyRemindersSection` lacked tap-to-edit and undo on delete. Meanwhile `/notifications` stacked redundant intro and status cards, showed `adminPushTypesLabel` to visitors, left switches enabled when blocked, cleared without confirmation, and `/notifications/battery` lacked resume refresh, an Exact Alarms Fix action, consistent late-delivery copy, and a web guard (`f3274eb1`).
- **Decision:**
  1. **Honest reminder gate (`lib/ui/widgets/remind_me.dart`, `lib/ui/widgets/reminder_sheet.dart`):** Gate `RemindMeButton` active badge on `pushEnv.isSupported && pushPermissionProvider == 'granted' && pushPrefsProvider.types.contains(NotifyType.reminders)` (showing `remindMePaused` otherwise). Show an inline amber paused notice in `_ReminderConfigSheet` with one-tap enable-and-save (or `/notifications` link when denied) plus quiet local save; add tap-to-edit and a 10-second Undo `SnackBar` in `MyRemindersSection`.
  2. **State-gated `/notifications` (`lib/ui/pages/notifications_page.dart`):** Collapse the static explainer and status card into one state-driven hero card, replace `adminPushTypesLabel` with `visitorPushTypesTitle`, replace inline padlock emoji/arrows with `Icons.lock_outline` and numbered steps, disable switches and Quiet Hours when `!canConfigurePush`, and add `AlertDialog` confirmation before `Unsubscribe All` and inbox `Clear`.
  3. **Live `/notifications/battery` (`lib/ui/pages/notification_health_page.dart`):** Add `WidgetsBindingObserver` resume refresh, manual refresh button, `actionKey: 'exact_alarms'` with consistent late-delivery copy, and a web-only notice hiding Android OEM accordions.
- **Consequences:** Client-only change (`0` Worker or `firestore.rules` changes), preserving deferred chunk isolation (`reminder_sheet.dart` + `notifications_page.dart` + `notification_health_page.dart`) within the `1,162,000 B` gzip `-9` bundle ceiling.

## ADR-148 (assigned at merge) — Payload-Aware `TodaySettings` Staged Live Clearing, Phase 10 QA (`#289`, `#290`), Draft Preservation & `replaceDates` Guard (`fix/today-staged-live-and-phase10-qa`)

- **Context:** Five admin defects from Phase 10 QA and Stitch insights: (1) `ChurchInfoScreen` wrapped `todaySaveWithStagedLiveCleared` inside `onSave`/`onSaveFresh`, so `DocEditor` never saw the updated `seasonPreset`, causing consecutive saves to resurrect cleared `stagedLiveUrl`/`stagedLiveEndsAt` and `TZDateTime != DateTime` to spuriously clear untouched `stagedLiveEndsAt` (`d1448f26`); (2) `ScheduleDatePreviewSheet._NextSection` omitted the date when `next.start` fell on a future Cairo day (`#289`); (3) `SeasonPresetScreen` dropdown included soft-deleted seasons (`#290`); (4) switching tabs in `SeasonsHubScreen` discarded `SeasonPresetScreen` draft state and phase timers (`5cdeea5b`); and (5) `_validateSeasonDocument` validated `replaceDates` even when hidden by `replacesRegular == true` (`c879a923`).
- **Decision:**
  1. **Payload-aware clearing (`lib/ui/admin/doc_editor.dart`, `lib/ui/admin/admin_screens.dart`, `lib/domain/season_preset.dart`):** Route `todaySaveWithStagedLiveCleared` through `DocEditor.transformSaveData` before diff confirmation, echo detection, and revision capture; compare `liveEndsAt` by `microsecondsSinceEpoch`; advance `_shown` on save; augment revision baseline for transformed non-field keys so Revert restores both live fields and `seasonPreset`; prune `PresetOption.live` in `planClearStagedLive` when both staged live fields are cleared; add a compact `Key('today-staged-live-banner')` banner and clear `presetStagedNote` Arabic copy.
  2. **Phase 10 QA & draft preservation (`lib/domain/cairo_time.dart`, `lib/ui/admin/schedule_date_preview.dart`, `lib/ui/admin/season_preset_admin.dart`, `lib/ui/admin/validators/admin_doc_validator.dart`):** Add `CairoTime.isSameDay` and render `formatDate` in `_NextSection` for future-day next services (`#289`); filter `!isSoftDeleted(d.data)` before populating the Season Preset dropdown (`#290`); mix `AutomaticKeepAliveClientMixin` into `_SeasonPresetScreenState` and wrap its body with `UnsavedGuard(handlePop: false)` (`5cdeea5b`); skip `_validateSeasonReplaceDates` when `data['replacesRegular'] == true` (`c879a923`).
- **Consequences:** Zero `firestore.rules` or Worker changes; `season_preset.dart` CodeScene `6.85` (`>= 6.69`), `schedule_date_preview.dart` `10.0`, new test files `10.0`, and web bundle within the `1,162,000 B` gzip `-9` ceiling.

## ADR-149 (assigned at merge) — Defer `sentry_flutter` into a Lazy Web Backend Chunk (`stitch/defer-sentry-flutter-web-chunk-jm1`)

- **Context:** Although `ErrorReporting.run` already delayed `SentryFlutter.init` past the first Flutter frame + 500 ms (ADR-122), the eager `package:sentry_flutter` import in `lib/data/error_reporting.dart` still pulled ~165.7 KB of raw Sentry SDK code into `main.<hash>.dart.js`, keeping Brotli wire transfer at ~891.5–892.8 KB (above the 850 KB mobile target in `docs/perf/README.md`) and leaving only ~4.4 KB of gzip headroom under `DEFAULT_MAX_GZIP_BYTES` (`1,162,000 B`).
- **Decision:**
  1. **Sentry-free facade & contract (`lib/data/error_reporting.dart`, `lib/data/error_reporting_backend.dart`):** Remove all `package:sentry_flutter` imports from `error_reporting.dart`, preserve the exact public `ErrorReporting` and `ErrorReportingGate` APIs, keep early-boot handlers (`FlutterError.onError`, `PlatformDispatcher.onError`, `runZonedGuarded`) and the 16-event pre-init buffer using plain-Dart `ErrorReportingCapture`/`ErrorReportingMechanism`, and handle `loadLibrary()` failures gracefully.
  2. **Deferred Sentry backend (`lib/data/error_reporting_sentry.dart`, `lib/data/error_reporting_loader{,_web,_io}.dart`):** Move all `sentry_flutter` types, `scrubEvent`, `scrubBreadcrumb`, `SentryErrorReporting.beforeSend`/`configure`, `_PendingEnvelopeTransport`, and `installSentryJsGate` into `error_reporting_sentry.dart`. Load it via `deferred as` on web (`dart.library.js_interop`) inside `_initAfterBoot` only after `_defaultWaitAfterFirstFrame` finishes and `gate.enabled` is true; load directly on Android and VM tests.
  3. **Bundle isolation guard (`tool/check_web_bundle.mjs`, `tool/check_web_bundle.test.mjs`):** Track `data/error_reporting_sentry.dart` in `DEFAULT_DEFERRED_MODULES`, add `sentry_flutter` and `sentry-` to `DEFAULT_FORBIDDEN_MAIN_SOURCES`, and allowlist only Flutter's generated `sentry_flutter_web.dart` web plugin registrant stub.
- **Consequences:** Release `main.<hash>.dart.js` drops to `1,098,685 B` gzip `-9` (`+63,315 B` headroom under `1,162,000 B`, `-58,958 B` vs live) and `846,484 B` (`846.5 KB`) Brotli q=11 (under the `850 KB` mobile target), with `error_reporting_sentry.dart` isolated in `main.dart.js_1.part.js`. Zero `firestore.rules`, Worker, or caller signature changes.

## ADR-150 (assigned at merge) — CI-Based Sentry Symbol Upload & Hosting Source Map Stripping (`stitch/ci-sentry-symbols-strip-sourcemaps`)

- **Context:** Production Sentry events on web suffered HTTP scraping failures (`js_invalid_sourcemap_location`, `js_missing_sources_content` in `CHURCH-PORTAL-15`) while raw `.map` files were publicly served from Firebase Hosting, and obfuscated Android split-ABI APKs discarded `build/symbols`, leaving `libapp.so` frames unsymbolicated and fragmenting identical exceptions across releases (`CHURCH-PORTAL-11`).
- **Decision:**
  1. **Web source maps (`.github/workflows/deploy.yml`, `firebase.json`):** After `tool/fingerprint_web_bundle.py build/web` and `tool/fingerprint_icon_fonts.py build/web`, install the pinned standalone `sentry-cli` binary via `tool/install_sentry_cli.sh` (SHA-256 verified, avoiding `npx` lifecycle script execution flagged by SonarCloud `githubactions:S6505`) and run `sentry-cli sourcemaps inject build/web` + `sentry-cli sourcemaps upload --release "church-portal@${APP_VERSION}+${GIT_SHA:0:7}" build/web` when `secrets.SENTRY_AUTH_TOKEN` is set (defaulting to `SENTRY_ORG=kerollos-0e`, `SENTRY_PROJECT=church-portal`, `SENTRY_URL=https://de.sentry.io`, overridable via repo variables). Unconditionally delete `build/web/**/*.map` before `actions/upload-artifact@v5`, and add `**/*.map` to `firebase.json` `hosting[0].ignore` as defense-in-depth.
  2. **Android debug symbols (`.github/workflows/android.yml`):** After APK size budget checks and keystore cleanup, when `secrets.SENTRY_AUTH_TOKEN` is set, install the pinned standalone `sentry-cli` binary via `tool/install_sentry_cli.sh` and run `releases new`, `debug-files upload --include-sources build/symbols` (ELF `.symbols` match `libapp.so` by GNU Build ID), and `releases finalize` for `church-portal@${APP_VERSION}+${GITHUB_SHA:0:7}`.
  3. **Graceful degradation & zero runtime cost:** When `SENTRY_AUTH_TOKEN` is unset (fork PRs or unconfigured environments), both workflows emit a `::notice::` and exit 0 while still stripping `.map` files from Hosting builds. Zero changes to Dart code, `pubspec.yaml`, or runtime bundle/APK budgets.
- **Consequences:** Setting `SENTRY_AUTH_TOKEN` in GitHub Actions Secrets immediately enables full Dart symbolication on web and Android; `/main.*.dart.js.map` is no longer served by Firebase Hosting (`404`).

## ADR-151 (assigned at merge) — Replace `Intl.v8BreakIterator` Grapheme-Regex Shim with UTF-16 Code-Unit Scanner (`web/boot_splash.js`)

- **Context:** The `Intl.v8BreakIterator` shim (ADR-037, moved from `web/index.html` into `web/boot_splash.js` in PR #266 for strict CSP) ran synchronously on the main thread for every Flutter Web paragraph via `Intl.Segmenter`, allocating a `starts` array of grapheme objects, running up to 11 regexes per grapheme pair, and populating a dead `this._hard` map ignored by `breakType()` (`return 'none'`).
- **Decision:** Replaced the `Intl.Segmenter` loop in `web/boot_splash.js` with a single-pass UTF-16 `charCodeAt` scanner backed by a 128-entry `Uint16Array` ASCII classification table, fast numeric range checks for Arabic/CJK/combining marks (including tashkeel, variation selectors, and low surrogates), hoisted fallback Unicode regexes (`/[\p{L}\p{N}]/u` and `/[\p{L}]/u`) only for non-ASCII/non-Arabic characters, and removed `this._hard`. Added `web/line_break_shim.test.mjs` verifying zero break-offset mismatches across all 366 bilingual verses in `assets/verses/daily_verses.json` and edge cases plus a median-based performance regression check, and updated `test/pagespeed_test.dart`.
- **Consequences:** Faster synchronous `adoptText` on both short paragraphs and long Arabic readings with identical line-breaking semantics across Arabic, Latin, CJK, and emoji sequences; Firefox/Safari remain untouched via the `'v8BreakIterator' in Intl` guard.

## ADR-152 (assigned at merge) — Remove Redundant `SeedGate` Server Read & Defer Off-Screen Home / Drawer Listeners (`stitch/remove-seedgate-read-defer-listeners`)

- **Context:** Cold Home visits opened up to 10 concurrent Firestore listeners (~70 document reads), `AppShell` subscribed to custom navigation collections (`categories`, `customPages`, `entries`) across routes, and `SeedGate.check()` fired a redundant one-shot `Source.server` `.get()` on `settings/church` even after a warm cache hit, despite `settingsProvider`'s live `snapshots()` listener already refreshing `settings/church` and confirming seeding. Under feast-day traffic spikes this risked exhausting Firebase Spark's 50,000 daily read quota.
- **Decision:**
  1. **`SeedGate` (`lib/data/content_repository.dart`):** Remove `_triggerBackgroundRefresh()` on `readCache == true` cache hits so warm reloads perform zero extra `Source.server` `.get()` reads on `settings/church`, while keeping cold-start cache-miss unseeded detection (`markerAbsent`) intact.
  2. **Deferred below-the-fold `HomePage` listeners (`lib/ui/pages/home_page.dart`, `lib/state/providers.dart`):** Add `homeDeferredIdleGateProvider` (`ContentReady.whenIdle` on web, post-first-frame off-web) and `_DeferredHomeSection` (idle gate OR `ViewportVisibility` within 400 px) to defer `milestonesProvider`, `saintsProvider`, `_FeaturedPages`, and custom directory categories while preserving immediate above-the-fold rendering and lightweight skeletons.
  3. **Gated `AppShell` custom nav & feature toggles (`lib/ui/widgets/app_shell.dart`, `lib/state/providers.dart`):** Add `shouldSubscribeCustomNav` and `{bool enabled}` gating on `customNavItems`, split desktop `_customNavPages` / `_customNavCategories`, gate `PopScope` custom reads on `/page/` routes, show an Arabic loading fallback in `_AppDrawer`, and feature-gate `customScheduleNowProvider` so disabled sections never open Firestore listeners.
- **Consequences:** Zero `firestore.rules`, seed, or backend changes; warm reloads eliminate redundant `settings/church` reads; narrow built-in routes with closed drawers open zero custom-content listeners; quick cold-cache Home bounces avoid below-the-fold Firestore reads. Covered by unit and widget tests in `test/content_guard_test.dart` and `test/listener_deferral_test.dart`.

## ADR-153 (assigned at merge) — Split Remaining Eager Web Imports & Streamline Cold Boot Pipeline (`stitch/split-web-imports-streamline-cold-boot-jm1`)

- **Context:** After ADR-149 (lazy Sentry backend on `main`), `main.<hash>.dart.js` still eagerly pulled `category_page.dart`, `notify_providers.dart`, `workmanager`, and `package_info_plus`, and cold mobile `app-content-ready` waited on avoidable boot bottlenecks: `fetchpriority="low"` on Firebase JS `modulepreload` tags, eager `SeedData.load()` before `runApp()`, a duplicate `settings/church` one-shot `Source.server` read alongside the live listener, and a nested double `addPostFrameCallback` before `ContentReady.signal()`.
- **Decision:**
  1. **Isolated `category_page.dart` (`lib/ui/widgets/custom_section_widgets.dart`):** Extracted `categoryIcon`, `CustomPageCard`, and `BuiltInSectionPages` so `home_page.dart`, `app_shell.dart`, and `common.dart` no longer pull `category_page.dart` into `main.dart.js`.
  2. **Conditional platform stubs (`lib/state/notify_bootstrap*.dart`, `lib/core/app_build_info*.dart`):** Stubbed `notify_providers.dart`, `workmanager`, and `package_info_plus` on web while preserving full Android behavior on IO builds.
  3. **Cold-boot streamlining (`web/index.html`, `lib/main.dart`, `lib/data/content_repository.dart`, `lib/data/stream_watchdog.dart`, `lib/app.dart`):** Removed `fetchpriority="low"` from `firebase-app.js` and `firebase-firestore-pipelines.js` preloads; deferred `SeedData.load()` lazily onto stream fallbacks when Firebase is available; added `SeedGate.listenerGrace` (`3 s`) + `markAbsent()` so the live `settings/church` snapshot resolves the gate without a duplicate one-shot server read; collapsed `_signalContentPainted()` to a single post-frame callback.
  4. **Bundle guardrails (`tool/check_web_bundle.mjs`):** Tracked `ui/pages/category_page.dart` as a deferred module and forbade `state/notify_providers.dart`, `workmanager`, and `package_info_plus` in `main.dart.js.map` (allowing only Flutter's generated web plugin registrant stubs); Sentry deferral remains ADR-149's `data/error_reporting_sentry.dart` guard only.
- **Consequences:** `main.<hash>.dart.js` stays within the `1,162,000 B` gzip `-9` ceiling; zero `firestore.rules` or Worker changes; Spark read count reduced by 1 `settings/church` read per cold web boot. Covered by `test/cold_boot_optimization_test.dart`, `test/pagespeed_test.dart`, and `tool/check_web_bundle.test.mjs`.

## ADR-154 (assigned at merge) — Guard Assistant JWKS KV Writes & Graceful Quota Fallback (`tool/assistant_worker.js`)

- **Context:** In `tool/assistant_worker.js`, forged JWTs with valid-looking public claims and arbitrary unknown `kid` values triggered forced Google JWKS fetches and unconditional `PUSH_KV.put` writes before RS256 signature verification, while `JWKS_REFRESH_COOLDOWN_MS` (60 s) lived only in isolate memory. Flooding `/assistant` across isolates could exhaust Cloudflare Workers Free's shared 1,000 KV writes/day cap (`PUSH_KV`, shared with OAuth tokens, daily readings, grounding, and assistant quotas) and cause unhandled HTTP 500 errors in `consumeAssistantQuota`.
- **Decision:**
  1. **Strict `kid` validation (`validFirebaseClaims`):** Enforce `KID_PATTERN = /^[A-Za-z0-9_-]{1,64}$/` before any JWKS lookup or refresh.
  2. **Conditional JWKS refresh & unchanged-key KV-write skip (`fetchJwksFromNetwork`, `loadFirebaseJwks`, `writeJwksToKv`):** Persist `fetchedAtMs` and `etag` inside the existing `asst:jwks` KV record (backwards-compatible with legacy records), send `If-None-Match` when an ETag is cached, handle HTTP `304 Not Modified`, compare canonicalized JWK fingerprints (`jwksFingerprint`), and skip `writeJwksToKv` whenever Google's key set is unchanged while preserving legitimate key rotation. Fresh isolates read `asst:jwks` and honor `fetchedAtMs` against `JWKS_REFRESH_COOLDOWN_MS` before hitting Google's JWKS endpoint.
  3. **Graceful `consumeAssistantQuota` fallback & PII-free Sentry warning (`tool/assistant_worker.js`, `tool/worker_sentry.js`, `tool/cf_push_worker.js`):** Extract shared `buildSentryStoreRequest`/`scrubSentryText` into `tool/worker_sentry.js` (also scrubbing IPs and emails per ADR-034). Wrap `PUSH_KV.get` (`safeInvokePromise`) and `PUSH_KV.put` (`writeQuotaToKv`) in `try/catch`, fall back cleanly to an isolate in-memory degraded rate-limit bucket on KV errors without overwriting KV after a read failure, and emit a throttled, PII-free Sentry warning (`level: 'warning'`, `tags.section: 'assistant_quota'`).
- **Consequences:** Zero `PUSH_KV.put` writes under forged unknown-`kid` floods when Google's JWKS has not rotated; legitimate `/assistant` requests never return HTTP 500 on KV quota 429 or transient KV errors; zero Dart, `firestore.rules`, or `wrangler.toml` changes (requires manual `npx wrangler deploy` after merge). Covered by unit tests in `tool/assistant_worker.test.mjs` and `tool/cf_push_worker.test.mjs`.

## ADR-155 (assigned at merge) — Locale-Aware Arabic Letter-Spacing Zeroing in Theme Builder (`stitch/fix-arabic-theme-letter-spacing-jm1`)

- **Context:** Flutter's Material 3 `Typography.material2021()` (`englishLike2021` and `tall2021`) assigns non-zero `letterSpacing` to 9 of 15 `TextTheme` roles (`displayLarge` `-0.25`, `titleMedium` `0.15`, `titleSmall` `0.1`, `labelLarge` `0.1`, `labelMedium` `0.5`, `labelSmall` `0.5`, `bodyLarge` `0.5`, `bodyMedium` `0.25`, `bodySmall` `0.4`). `buildTheme(Locale locale, ...)` in `lib/core/theme.dart` did not inspect `locale` or clear `letterSpacing`, causing CanvasKit/Flutter to insert gaps between joined cursive Arabic glyphs across public pages and the admin dashboard.
- **Decision:**
  1. **Pure domain rule (`lib/domain/occasion_theme.dart`):** Added `localeNeedsZeroLetterSpacing(String languageCode)` returning `true` when the normalized primary subtag is `'ar'` (pure Dart, unit-tested without widgets).
  2. **Theme builder (`lib/core/theme.dart`):** In `buildTheme`, when `localeNeedsZeroLetterSpacing(locale.languageCode)` is `true`, `_zeroLetterSpacing` explicitly sets `letterSpacing: 0` on all 15 `TextTheme` (and `primaryTextTheme`) styles so the non-null `0.0` value survives `MaterialApp`'s `ThemeData.localize(..., Typography.tall2021)`. English (`en`) leaves all styles untouched to preserve Material 3 tracking, and explicit LTR phone number overrides (`PhoneRow` `0.5`, `Footer` `0.4`) remain intact in both locales.
- **Consequences:** All Arabic headings, body paragraphs, labels, chips, and buttons render with continuous cursive joins across public and admin screens; zero new fonts, packages, or web bundle overhead; existing font families, weights, line heights, and contrast tokens are unchanged. Covered by `test/theme_letter_spacing_test.dart`.

## ADR-156 (assigned at merge) — Bound Remaining Worker Fetches with Timeouts & Katameros Retry (`tool/assistant_worker.js`, `tool/readings_syncer.js`)

- **Context:** PR #296 (`bb455d4`) and PR #297 (`c847b68`) added `fetchWithTimeout` and `fetchWithRetry` in `tool/firestore_rest.js` for Firestore, FCM, IID, and Sentry requests, but three Worker upstream `fetchImpl` calls still ran without `AbortSignal` timeouts: `fetchJwksFromNetwork` and `callGemini` in `tool/assistant_worker.js`, and `fetchKatamerosRaw` in `tool/readings_syncer.js`.
- **Decision:**
  1. **Assistant JWKS & Gemini timeouts (`tool/assistant_worker.js`):** Wrapped `fetchJwksFromNetwork` with `fetchWithTimeout(fetchImpl, url, init)` (`DEFAULT_FETCH_TIMEOUT_MS = 8000 ms`, preserving `If-None-Match`) and wrapped `callGemini` with `fetchWithTimeout(..., GEMINI_FETCH_TIMEOUT_MS)` (`15000 ms`).
  2. **Katameros bounded retry (`tool/readings_syncer.js`):** Wrapped `fetchKatamerosRaw` with `fetchWithRetry(fetchImpl, url, { headers }, { maxRetries: 1, timeoutMs: DEFAULT_FETCH_TIMEOUT_MS })` so transient `5xx`/timeout errors recover within a 2-subrequest budget while double-abort failures return `{ status: 'error' }` and still allow `purgeExpiredTrash` to run in the daily maintenance cron.
- **Consequences:** All Cloudflare Worker upstream fetches now attach `AbortSignal` timeouts; zero Dart, `firestore.rules`, or `wrangler.toml` changes. Requires manual owner-run `npx wrangler deploy` after merge to ship these wrappers together with the pending PR-11.3/11.3b Firestore retry fixes (`docs/plans/phase11/STATUS.md`). Covered by unit tests in `tool/assistant_worker.test.mjs` and `tool/readings_syncer.test.mjs`.

## ADR-157 (assigned at merge) — Gate Deferred Chunk Retry Reload on Connectivity + `OfflineBanner` Semantics Fix (`stitch/fix-deferred-reload-offline-semantics-jm1`)

- **Context:** Offline mobile web visitors lost the loaded app (navigating to a browser error page) when tapping Retry after a deferred route (`_DeferredLoaderState._retry` in `lib/ui/widgets/deferred_loader.dart`) or deferred action (`_handleDeferredRetry` in `lib/ui/widgets/deferred_action.dart`) failed, because both called `forceReloadStaleDeferredChunk()` for any `DeferredLoadException` without checking connectivity. Additionally, `OfflineBanner` (`lib/ui/widgets/offline_banner.dart`) exposed both `Semantics(label: text)` and its child `Text(text)`, causing screen readers to announce the offline message twice.
- **Decision:**
  1. **Pure Dart retry policy (`lib/ui/widgets/deferred_chunk_policy.dart`):** Added `shouldForceReloadOnDeferredRetry(Object error, {required bool isOnline})` returning `isOnline && error is DeferredLoadException` (avoiding brittle `"404"` message-text regexes, since real dart2js script-load failures for deleted `.part.js` chunks often omit `"404"`).
  2. **Web reload connectivity guard (`lib/ui/widgets/deferred_chunk_reload_web.dart`):** Added `if (!web.window.navigator.onLine) return false;` to both `reloadStaleDeferredChunk` and `forceReloadStaleDeferredChunk` (`deferred_chunk_reload_stub.dart` remains `false`).
  3. **In-place retry when offline (`lib/ui/widgets/deferred_loader.dart`, `lib/ui/widgets/deferred_action.dart`):** Gated Retry in `_DeferredLoaderState._retry` and `_handleDeferredRetry` on `shouldForceReloadOnDeferredRetry(error, isOnline: ...)` (using `PlatformConnectivityEnv().isOnline` with `@visibleForTesting` seams), preserving the 4-second reload fallback timer and `ErrorReporting.capture` telemetry while retrying `loadLibrary()` / `runDeferredAction` in place when offline.
  4. **Single-announcement semantics (`lib/ui/widgets/offline_banner.dart`):** Added `excludeSemantics: true` to the outer `Semantics(liveRegion: true, container: true, label: text)` widget so assistive technology reads the localized offline message once.
- **Consequences:** Offline Retry taps keep the loaded web app active without navigating to a browser error page; online `DeferredLoadException` retries (including stale-deploy hash mismatches and `bfcache` deleted `.part.js` script-load failures regardless of exception text) still recover via a single page reload with the 4-second fallback; `OfflineBanner` announces once in both Arabic and English; no custom service worker, Firestore rules, or seed changes. Covered by `test/deferred_loader_test.dart`, `test/deferred_action_test.dart`, and `test/offline_banner_test.dart`.

## ADR-158 (assigned at merge) — Typed Assistant Failure Classification, Offline Pre-Check, and Android Worker URL Gating (`stitch/assistant-typed-failures-and-gating-jm1`)

- **Context:** `/ask` collapsed Gemini 503 overloads (`CHURCH-PORTAL-13`), request timeouts (`CHURCH-PORTAL-Y`), 24-hour App Check throttles (`CHURCH-PORTAL-Z`, `CHURCH-PORTAL-17`), and offline attempts into one generic error message with no `/contact` fallback. `isRetryableAssistantError` checked `isAppCheckError(e)` before permanent tokens, causing futile retries and `refreshToken()` calls on `app-check/throttled` and 403 rejections; `AssistantPage._send` skipped `connectivityProvider` offline checks; and Android builds compiled without `ASSISTANT_WORKER_URL` still exposed `/ask` and threw `StateError('ASSISTANT_WORKER_URL is not set')` (`CHURCH-PORTAL-X`).
- **Decision:**
  1. **Typed failure domain model (`lib/domain/assistant_conversation.dart`):** Added `AssistantFailureKind` (`offline`, `overloaded`, `timeout`, `throttled`, `unconfigured`, `generic` with `retryable => this != throttled && this != unconfigured`), `classifyAssistantFailure(Object error)` (checking `isTimeoutAssistantError` before string tokens so microsecond digits like `403000`/`429000` stay `timeout`), and `AssistantReply.failureKind` / `AssistantReply.error(...)`. Updated `isRetryableAssistantError` to check `isTimeoutAssistantError` first and then reject permanent/throttled tokens (`app-check/throttled`, `throttled`, `403`, `forbidden`, `unconfigured`, `assistant_worker_url`, etc.) so throttled and 403 errors never retry or call `backend.refreshToken()`, while transient App Check token errors and 5xx overloads still retry once.
  2. **Android visibility gating (`lib/state/providers.dart`):** Added `isAssistantAvailableForPlatform({isWeb, appCheckActive, workerUrl})` and gated `assistantVisibleProvider` on `AppConfig.assistantWorkerUrl.trim().isNotEmpty` when `!kIsWeb`, keeping `isAppCheckConfigured` aligned with `selectAppCheckPlan.activate` while hiding `/ask` and rendering `AssistantUnavailablePage` on unconfigured Android builds.
  3. **Offline pre-check & everyday-Arabic failure UI (`lib/core/l10n.dart`, `lib/ui/pages/assistant_page.dart`):** Added localized `[ar, en]` strings (`askErrorOffline`, `askErrorOverloaded`, `askErrorTimeout`, `askErrorThrottled`, `askErrorUnconfigured`, `askErrorGeneric`). `AssistantPage` watches `connectivityProvider` and short-circuits `_send` immediately when offline without awaiting content, calling `_conversation.ask(...)`, burning quota, or reporting to Sentry. Failure bubbles render the mapped message alongside a responsive `Wrap` containing a `/contact` `ActionChip` (`Key('askFailureContactChip')`, gated on `features.routeEnabled('/contact')`) and a Retry button (`Key('askRetryButton')`) suppressed for `throttled` and `unconfigured`.
- **Consequences:** Zero `StateError('ASSISTANT_WORKER_URL is not set')` crashes on unconfigured Android builds; zero redundant retries or `refreshToken()` calls on App Check throttles/403s; immediate offline feedback with zero Sentry noise; clear everyday-Arabic and English guidance plus direct `/contact` fallback across all failure modes. Covered by `test/assistant_failure_test.dart` and `test/assistant_test.dart`.

## ADR-159 (assigned at merge) — Precompute Full 16-Source Android Assistant Grounding Snapshot via Worker Cron into `PUSH_KV` (`stitch/precompute-worker-grounding-kv-jm1`)

- **Context:** On `POST /assistant`, `tool/assistant_worker.js` previously fetched only 4 of 16 parish data sources (`settings/church`, `settings/assistant`, `liturgies`, `meetings`) on cache miss, omitted Cairo/Coptic date awareness, seasonal overrides, alerts, live stream, `dayEvents`, clinics, priests, venues, facilities, saints, milestones, history, contact form (`weddingBookingOff`), and custom sections/pages, and had a schema mismatch reading `titleAr`/`titleEn` on `liturgies` instead of production's `nameAr`/`nameEn`.
- **Decision:**
  1. **Full 16-source JS grounding builder (`tool/assistant_grounding.js`):** Added `buildFullGroundingText`, `fetchAllGroundingSources`, and `refreshAssistantGrounding` to mirror `lib/domain/assistant_context.dart` + `lib/domain/assistant_schedule_context.dart`. Reads the 4 settings docs (`settings/church`, `settings/assistant`, `settings/features`, `settings/contact`) in 1 `batchGetDocs` call, skips collections for disabled sections in `settings/features`, reads production `nameAr`/`nameEn` on `liturgies`, applies Cairo liturgical rollover (`calculateLiturgicalRolloverDate`, `copticDateOfIso`), seasonal schedule precedence (`planOccurrencesForCairoDay`, `isSeasonAnnounced`), active alert windows, live stream, 8-day `dayEvents`, `weddingBookingOff`, custom sections/pages, and `settings/assistant` (`instructions`, `topics`, `sourceDomains`, `mentionUnconfirmed`). Writes the precomputed snapshot to `PUSH_KV` under `asst:grounding` with a 24 h TTL (`5` scheduled KV writes/day).
  2. **Zero-Firestore `POST /assistant` hot path (`tool/assistant_worker.js`):** Removed per-request Firestore fetching (`fetchFirestoreGrounding`, `buildGroundingQuery`, `writeGroundingToKv`). `resolveServerSystemInstruction` reads `asst:grounding` from L1/L2 `PUSH_KV` only, prepends the live Cairo timestamp line (`formatCairoTimestampLine(now)`), and fails open to `SERVER_SYSTEM_INSTRUCTION` when `PUSH_KV` is empty or unavailable. Fixed `formatScheduleLine` to read `nameAr`/`nameEn`. Preserved HTTP `400` rejection of client-supplied `instruction`/`systemInstruction`.
  3. **Cron precomputation & admin refresh (`tool/cf_push_worker.js`, `tool/assistant_worker.js`):** Invoked `refreshAssistantGrounding` in both `3 2,8,14,20 * * *` (6-hourly) and `0 16 * * *` (18:00 Cairo liturgical rollover) crons (guarded on `FIREBASE_SERVICE_ACCOUNT && PUSH_KV`, with Sentry error reporting under `section: assistant_grounding`), and added `POST /assistant/refresh` (with `OPTIONS` CORS preflight) verifying a Firebase ID token (`401`), an active `admins/{uid}` doc matching `firestore.rules`'s `adminDocActive` (`403`), and a 60 s cooldown (`429`) before rebuilding `asst:grounding`.
- **Consequences:** Android assistant achieves grounding parity with the Web Firebase AI Logic path with zero Firestore latency or subrequests on `POST /assistant`, stays within Cloudflare Workers Free KV/subrequest limits and Firebase Spark read quotas, and requires zero Dart, `firestore.rules`, `wrangler.toml`, or seed changes (requires manual `npx wrangler deploy` after merge). Covered by `tool/assistant_grounding.test.mjs`, `tool/assistant_worker.test.mjs`, and `tool/cf_push_worker.test.mjs`.

## ADR-160 (assigned at merge) — Dedicated Bounded Open-Messages Stream & Non-Deleted Recent Feed (`contact_messages`)

- **Context:** `MessagesFeed` previously shared a single `watchLatest('contact_messages', limit: 50)` query with no `status` or `deletedAt` filter. When 50+ newer handled or soft-deleted messages occupied that window, older open parishioner messages and hall bookings (`status` in `['new', 'contacted']`) silently vanished from `nav-messages-badge`, `OverviewScreen`'s attention card, `MessagesScreen` per-category open counters, and the default `Needs reply` tab until an admin tapped Load more.
- **Decision:**
  1. **Dedicated bounded open-messages stream (`lib/data/admin_repository.dart`):** Added `AdminBackend.watchOpenMessages({int limit = 100})` (with in-memory default on `watch('contact_messages')` so test fakes keep working) implemented in `AdminRepository` as `where('deletedAt', isNull: true).where('status', whereIn: ['new', 'contacted']).orderBy('createdAt', descending: true).limit(limit)`.
  2. **Non-deleted recent feed (`lib/data/admin_repository.dart`):** Filtered `watchLatest` on `where('deletedAt', isNull: true)` (and `d.data['deletedAt'] == null` in the default fake) so 30-day soft-deleted trash items never displace active messages in `Handled` / `All`.
  3. **Presence key & rollout safety (`lib/data/content_repository.dart`, `firestore.rules`, `firestore.indexes.json`, `tool/backfill_visibility.js`):** Added `'deletedAt': null` in `FirestoreRepository.submitContact`; allowed optional `deletedAt` validated as `null` in `validContactMessage` (two-phase rollout safe for cached clients); added composite indexes `(deletedAt ASC, status ASC, createdAt DESC)` and `(deletedAt ASC, createdAt DESC)` for `contact_messages` in `firestore.indexes.json`; extended `tool/backfill_visibility.js` with `--contact-messages` for one-time idempotent legacy backfill before enabling the filtered reads in production.
  4. **Shared feed & `100+` cap indicator (`lib/domain/attention.dart`, `lib/ui/admin/admin_screens.dart`, `lib/ui/admin/admin_page.dart`):** `MessagesFeed` shares both bounded listeners (`openPageSize = 100`, `pageSize = 50`), drives `nav-messages-badge`, `OverviewScreen`, category open counters, and the `Needs reply` tab from `watchOpenMessages`, and renders `100+` (via `unreadBadgeLabel` and `withCappedNewMessages` / `AttentionItem.countLabel`) whenever the open-messages stream reaches its current query limit (with `loadMoreOpen()` to expand in 100-doc steps).
- **Consequences:** Open messages and hall bookings stay visible regardless of recent handled or soft-deleted volume while keeping Spark reads bounded (`limit(100)` + `limit(50)`). Production rollout requires deploying `firestore.indexes.json` and `firestore.rules` and running `node tool/backfill_visibility.js --contact-messages --dry-run` / `--apply` (with owner approval) before shipping the filtered client reads. Covered by `test/messages_search_paging_test.dart`, `test/contact_inbox_test.dart`, `test/contact_offline_queue_test.dart`, `test/domain_test.dart`, `tool/backfill_visibility.test.mjs`, and `tool/rules_test/rules.test.mjs`.

## ADR-161 (assigned at merge) — Bridge `UnsavedGuardScope`, Promote Idle Banner to Root `Overlay`, and Pop Routes on Auth Exit (`stitch/fix-admin-session-guard-pushed-routes-jm1`)

- **Context:** Opening any of the 12 collection item editors in `/admin` pushed `DocEditor` onto the root `Navigator` outside `AdminDashboard`'s `UnsavedGuardScope` and `AdminSessionGuard`. As a result, `UnsavedGuardScope.registryOf(context)` returned `null` inside pushed `DocEditor` routes (leaving `AdminDashboard._unsaved.isDirty` false), `AdminSessionGuard` painted its 60-second idle warning banner in a local `Stack` occluded by pushed `DocEditor`, `PagePreviewScreen`, and modal dialogs, `_onIdleLimit` bypassed `confirmDiscardChanges` and signed out silently, and `AdminPage` / `AdminCheckGate` swapped to `AdminLoginForm` or the locked screen without popping pushed routes (stranding dirty editors and active browser listeners above the login/locked UI).
- **Decision:**
  1. **Shared admin route push & cleanup helpers (`lib/ui/admin/unsaved_guard.dart`, `collection_list.dart`, `doc_editor.dart`):** Added `pushAdminRoute` to capture `UnsavedGuardScope.registryOf(context)` and re-provide `UnsavedGuardScope` inside pushed `MaterialPageRoute`s (`CollectionListScreen._openEditor` and `DocEditor._openPagePreview`), made `UnsavedGuardRegistry.addListener`/`removeListener` no-op safely once disposed so pushed scopes unmounting after dashboard teardown never assert, and added `popRoutesAboveAdmin(BuildContext)` using `Navigator.maybeOf(context, rootNavigator: true).popUntil(...)` to unconditionally pop all routes and dialogs above `/admin` (bypassing `PopScope`).
  2. **Root `Overlay` idle warning banner (`lib/ui/admin/session_policy.dart`):** Removed the local `Stack` from `AdminSessionGuard.build` and promoted the 60-second idle warning banner (`ValueKey('session-idle-warning')`, `ValueKey('session-stay-btn')`) to an `OverlayEntry` in `Overlay.maybeOf(context, rootOverlay: true)` wrapped in the admin `Theme`, refreshing the countdown in place via `markNeedsBuild()`, deferring insertion during `SchedulerPhase.persistentCallbacks`, and removing/disposing the entry safely on activity, disable, idle limit, or `dispose()`.
  3. **Auth-exit & live revocation route cleanup (`lib/ui/admin/admin_page.dart`):** Invoked `popRoutesAboveAdmin(context)` on sign-out (`_AdminPageState._handleSignOut`, `_AdminDashboardState._handleSessionSignOut`), on authenticated-to-signed-out stream transitions in `_AdminPageState`, and on allowed-to-disallowed/error transitions in `_AdminCheckGateState` (stopped, expired, or removed accounts).
- **Consequences:** All 12 collection item editors report dirty edits to `AdminSessionGuard` and trigger `confirmDiscardChanges` at the 30-minute idle limit; the 60-second idle warning banner remains visible and hit-testable above `DocEditor`, `PagePreviewScreen`, and modal dialogs at 320px width and 200% text scale in RTL Arabic; zero pushed routes or active dirty browser listeners remain after sign-out or revocation. Zero public-route, `go_router`, `firestore.rules`, or `main.dart.js` changes (all edits stay inside the deferred `/admin` chunk). Covered by `test/admin/session_policy_test.dart` and `test/admin/unsaved_test.dart`.

## ADR-162 (assigned at merge) — Full Cross-Runtime Notification Config Parity (`stitch/notification-config-parity-jm1`)

- **Context:** `/admin` saved `reminderSources`, `notifyTypes`, `pushTypes`, and `seasons` send times to `settings/features`, but the three Cloudflare push Workers (`tool/push_reminders.js`, `tool/push_sender.js`, `tool/push_daily.js`) and Android local planner (`lib/domain/notify_plan.dart`) diverged: disabled `reminderSources` still planned/fired, custom `reminders` templates were ignored and web reminders formatted raw 24-hour `startStr` instead of ADR-049 12-hour times, absent `pushTypes` disabled `seasons` in `push_daily.js` while `push_sender.js` ignored `pushTypes` for scheduled `announcements`, and `/admin` allowed saving `seasons` send times inside Worker quiet hours (`22:00`–`05:59`), causing silent drops.
- **Decision:**
  1. **Shared JS config & parity module (`tool/push_config.js`):** Added pure Web-API helpers (`parseReminderSources`, `reminderSourceOf`, `isReminderSourceEnabled`, `isPushTypeEnabled`, `formatTimeArabic`, `formatTimeLatin`, `isWorkerQuietHours`, `leadLabel`, `getRemindersSpec`, `renderReminderTemplate`) mirroring `lib/domain/push.dart`, `lib/domain/reminders.dart`, and `lib/domain/time_format.dart`.
  2. **Worker enforcement (`tool/push_reminders.js`, `tool/push_sender.js`, `tool/push_daily.js`):**
     - `push_reminders.js` filters `lit`, `mtg`, and `day` planning by `features.reminderSources` while keeping `collectActiveEventKeys` intact (no topic subscription purges), renders `features.notifyTypes` `reminders` templates with ADR-049 12-hour times, and stores `tplVars` on each plan item.
     - `push_sender.js` gates scheduled announcement claiming and dispatch on `isPushTypeEnabled(features, 'announcements')`, filters `reminderPlan` immediately by `isReminderSourceEnabled(features, item.tKey)`, and resolves per-lead `{lead}` templates via `getRemindersSpec(features)` with backward-compatible fallback for pre-deploy `meta/push_plan` items lacking `tplVars`.
     - `push_daily.js` uses `isPushTypeEnabled(features, 'seasons')` so absent `features.pushTypes` defaults to enabled (matching `lib/domain/push.dart` and `/admin`), while explicit `[]` or lists without `'seasons'` stay disabled.
  3. **Android local planner & Dart domain (`lib/domain/push.dart`, `lib/domain/notify_plan.dart`):** Added `renderReminderTemplate` and `isWorkerQuietHours` in `lib/domain/push.dart`. Updated `planNotifications` to check `features.pushSettings.remindsFor(reminder.eventKey)` and render `notifyConfig.specFor(NotifyType.reminders)` with `{event}`, `{time}` (ADR-049), `{place}`, `{lead}`, and `{date}` (trimming redundant spaces when `{place}` is empty).
  4. **Admin quiet-hours validation (`lib/ui/admin/notifications_admin.dart`, `lib/ui/admin/admin_strings.dart`):** Rejected `NotifyType.seasons` send times in `22:00`–`23:59` or `00:00`–`05:59` with inline error `nm_errSeasonsQuietTime` (in the deferred `_notificationsAdminStrings` table) and updated `nm_seasonsTimeHint` to state the allowed `06:00`–`21:59` Cairo window.
  5. **Shared Dart/Node parity fixtures (`test/fixtures/notification_config_parity.json`, `test/notification_config_parity_test.dart`, `tool/push_config.test.mjs`):** Locked `reminderSources`, `sourceOf`, `pushTypes`, ADR-049 formatting, Worker quiet hours, and `reminders` template rendering across both `flutter test` and `node --test`.
- **Consequences:** Every notification control in `/admin` behaves identically across Cloudflare Workers and Android with zero extra Firestore reads, KV writes, `firestore.rules` changes, or seed changes. **Manual owner step after merge:** deploy updated Cloudflare Workers via `npx wrangler deploy`. Covered by `test/notification_config_parity_test.dart`, `tool/push_config.test.mjs`, `test/notify_plan_test.dart`, `test/notifications_admin_widget_test.dart`, `tool/push_reminders.test.mjs`, `tool/push_sender.test.mjs`, and `tool/push_daily.test.mjs`.

## ADR-163 (assigned at merge) — Inject Sentry Debug IDs Before Web Bundle Fingerprinting and Upload After Fingerprinting (`stitch/fix-sentry-inject-before-fingerprint-jm1`)

- **Context:** In `.github/workflows/deploy.yml` (shipped in `ADR-150`, PR #302), the `build` job ran `python3 tool/fingerprint_web_bundle.py build/web` before `"$SENTRY_CLI" sourcemaps inject build/web`. Because `tool/fingerprint_web_bundle.py` hashes `main.dart.js` before Sentry injects the debug ID snippet and trailing `//# debugId=<uuid>` comment in place, the deployed `main.<hash>.dart.js` bytes differed from the bytes hashed into its filename, breaking content-addressable cache busting for the 1-year `Cache-Control: public, max-age=31536000, immutable` header in `firebase.json`.
- **Decision:**
  1. **Split Sentry injection and upload around fingerprinting (`.github/workflows/deploy.yml`):** Added `Inject Sentry debug IDs into web bundle` immediately before `Fingerprint main web bundle` — gated on `SENTRY_AUTH_TOKEN`, installing the pinned standalone `sentry-cli` binary to `"$RUNNER_TEMP/sentry-cli"` via `tool/install_sentry_cli.sh` and running `"$SENTRY_CLI" sourcemaps inject build/web` on the unhashed bundle. Kept `Fingerprint main web bundle` and `Fingerprint icon fonts` immediately after injection so `tool/fingerprint_web_bundle.py` hashes the post-injection bytes, rewrites `//# sourceMappingURL=main.dart.js.map` via multiline `_SOURCE_MAP_RE`, renames `main.dart.js` and `main.dart.js.map`, and updates `flutter_bootstrap.js` and HTML preload tags. Updated `Upload web source maps to Sentry` to reuse `"$RUNNER_TEMP/sentry-cli"` and run only `"$SENTRY_CLI" sourcemaps upload --release "$SENTRY_RELEASE" build/web`, followed immediately by `Strip source maps from web build`.
  2. **Sentry-injection regression test (`tool/fingerprint_web_bundle.test.mjs`):** Added a unit test verifying that `tool/fingerprint_web_bundle.py` produces a distinct content hash for a Sentry-injected `main.dart.js`, rewrites `//# sourceMappingURL=` to `main.<hash>.dart.js.map`, preserves the Sentry debug ID snippet and trailing `//# debugId=<uuid>` comment verbatim, and preserves `"debugId"` in `main.<hash>.dart.js.map`.
- **Consequences:** Deployed `main.<hash>.dart.js` filenames strictly match the post-injection bytes served under `immutable` caching, Sentry receives fingerprinted `main.<hash>.dart.js` and `main.<hash>.dart.js.map` files with matching debug IDs, zero `*.map` files remain in `build/web` before artifact upload, and fork/secretless builds continue exiting 0 cleanly with `::notice::` messages. Covered by `tool/fingerprint_web_bundle.test.mjs`.

## ADR-164 — Isolate Sentry Upload Steps in Place with Non-Blocking Failure Handling and `curl` Timeouts (`stitch/ci-isolate-sentry-upload-steps-jm1`)

- **Context:** In `.github/workflows/deploy.yml` (`build` job) and `.github/workflows/android.yml` (`apk` job), the Sentry debug ID injection, source map upload, and debug symbol upload steps added in ADR-150 / ADR-163 ran with `set -euo pipefail` and without `continue-on-error: true` or a step-level timeout, while `tool/install_sentry_cli.sh` called `curl` without `--connect-timeout` or `--max-time`. A Sentry outage, expired/revoked `SENTRY_AUTH_TOKEN`, or stalled GitHub Releases download could block production Firebase Hosting deploys, PR previews, or tagged Android APK releases.
- **Decision:**
  1. **Bounded `sentry-cli` download (`tool/install_sentry_cli.sh`):** Added `--connect-timeout 15 --max-time 60` to `curl` while preserving `--proto '=https' --proto-redir '=https' --tlsv1.2` (SonarCloud `shell:S6506`), `--retry 3 --retry-delay 2`, SHA-256 verification, and standalone binary installation without `npx` (SonarCloud `githubactions:S6505`).
  2. **Non-blocking web injection/upload & guarded `.map` stripping (`.github/workflows/deploy.yml`):** Added `id: sentry_inject`, `continue-on-error: true`, and `timeout-minutes: 5` on `Inject Sentry debug IDs into web bundle` (followed by `Warn on Sentry web debug ID injection failure` on `steps.sentry_inject.outcome == 'failure'`), and added `id: sentry_upload`, `continue-on-error: true`, and `timeout-minutes: 5` on `Upload web source maps to Sentry` (followed by `Warn on Sentry web source map upload failure` on `steps.sentry_upload.outcome == 'failure'`). Updated `Strip source maps from web build` with `if: "!cancelled()"` and a `[ -d build/web ]` guard so raw `.map` files are always stripped before `actions/upload-artifact@v5` without masking earlier build failures.
  3. **Non-blocking Android upload (`.github/workflows/android.yml`):** Added `id: sentry_upload`, `continue-on-error: true`, and `timeout-minutes: 5` on `Upload Android debug symbols to Sentry`, followed by a `Warn on Sentry Android debug symbol upload failure` step (`if: steps.sentry_upload.outcome == 'failure'`) emitting a `::warning::`.
- **Consequences:** Sentry outages, stalled `sentry-cli` downloads, or upload failures emit visible `::warning::` annotations without blocking Hosting deploys, PR previews, or Android APK releases; absent `SENTRY_AUTH_TOKEN` still exits `0` with `::notice::` without triggering warnings; raw `*.map` files are never uploaded to artifacts or Hosting even on partial `sourcemaps inject` failure. Zero Dart, JS, Firestore rules, or web bundle changes.

## ADR-165 — Scope `ci.yml` Push Trigger to `main` and Guard `main` Concurrency (`stitch/ci-scope-main-push-and-concurrency-jm1`)

- **Context:** `.github/workflows/ci.yml` previously triggered on both `push` for `branches: ['**']` and `pull_request` with `concurrency.group: ci-${{ github.ref }}` and unconditional `cancel-in-progress: true`. Every push to an open in-repo pull request therefore launched two parallel `CI` runs (one on `refs/heads/<branch>` and one on `refs/pull/<n>/merge`), doubling GitHub Actions runner usage, while rapid merges to `main` cancelled active `main` CI verification runs in `ci-refs/heads/main`.
- **Decision:**
  1. **Scope `push` to `main` (`.github/workflows/ci.yml`):** Restricted `on.push.branches` from `['**']` to `[main]`, matching `.github/workflows/deploy.yml`, while keeping `on.pull_request` unfiltered (no branch or path filters) so all in-repo, fork, and docs-only pull requests continue reporting required `analyze-test-build` and `firestore-rules` checks.
  2. **Manual branch runs (`workflow_dispatch`):** Added `workflow_dispatch:` under `on` so contributors can still run `CI` on demand for any feature branch prior to opening a pull request.
  3. **Guard `main` concurrency (`cancel-in-progress`):** Kept `concurrency.group: ci-${{ github.ref }}` and changed `cancel-in-progress` to `${{ github.ref != 'refs/heads/main' }}`, so superseded PR/branch runs still cancel immediately while `main` runs complete without interruption.
  4. **Docs sync (`docs/memory-bank/08-dev-workflow.md`, `documentation/architecture.md`):** Updated both English memory-bank and Arabic architecture CI/CD tables in the same PR.
- **Consequences:** Open in-repo PRs trigger a single `CI` run per push instead of two; rapid merges to `main` execute `CI` sequentially without cancelling active `main` checks; all job IDs, pinned action versions, script paths, and verification gates in `ci.yml` remain unchanged. Zero application code, `firestore.rules`, `deploy.yml`, `android.yml`, or seed changes.

## ADR-166 — Complete Cloudflare Worker and Firestore Readings Pipeline (`stitch/readings-worker-firestore-pipeline-jm1`)

- **Context:** After 8–9 days without a Firebase Hosting deployment, `/data/today.json` and `/data/readings/<date>.json` expire. Although `tool/readings_syncer.js` already wrote `readings/<date>` to Firestore and `PUSH_KV`, `firestore.rules` had no `match /readings/{date}` block (blocking all client reads), `readings_syncer.js` only fetched Arabic (`languageId=3`) and swallowed Katameros fetch and Firestore write errors, the daily cron (`0 16 * * *`) missed 18:00 Cairo during Egypt summer DST (EEST = UTC+3), and neither `ReadingsStore` nor `SynaxariumSource` read Firestore `readings/<date>`.
- **Decision:**
  1. **Public single-doc Firestore rule (`firestore.rules`):** Added `match /readings/{date}` allowing `get` (`allow get: if true`), denying collection `list` (`allow list: if false`) to protect Spark read quota, and denying all client writes (`allow write: if false`; only the Cloudflare Worker service account writes).
  2. **Bilingual Worker sync & error propagation (`tool/readings_syncer.js`, `tool/cf_push_worker.js`, `wrangler.toml`):** Extended `fetchKatamerosRaw` with configurable `languageId` (keeping `AbortController` timeout + 1 retry), fetched English feast/Synaxarium metadata (`languageId=2`) alongside Arabic readings (`languageId=3`), stored bilingual commemoration fields (`titleEn`, `feastAr`, `feastEn`, `synaxariumAr`, `synaxariumEn`) in `readings/<date>`, propagated Katameros fetch and Firestore write errors (never marking `PUSH_KV` cached on Firestore write failure) so `runDailyMaintenance` reports them to Sentry under `section: readings_syncer` without blocking `purgeExpiredTrash`, and updated the daily maintenance cron to `0 15,16 * * *` (covering 18:00 Cairo in both EEST and EET with KV idempotency: at most 2 KV reads, 1 KV write, and 1 Firestore write/day).
  3. **Client Firestore fallbacks (`lib/data/firestore_readings_reader.dart`, `lib/data/readings_store.dart`, `lib/data/synaxarium_source.dart`, `lib/domain/today.dart`):** Added a shared `readFirestoreReadingDoc` helper. Updated `ReadingsStore.fetchReadings` to query Firestore `readings/<date>` after a Hosting 404/410 and before calling live `api.katameros.app`, caching the payload in `SharedPreferences`. Added `SynaxariumDay.fromReadingDoc` / `toMap` and updated `SynaxariumSource.load` to fall back to Firestore `readings/<date>` when `/data/today.json` lacks the requested date, caching the merged result locally.
  4. **Workflow comment cleanup (`.github/workflows/deploy.yml`):** Removed obsolete `synaxarium.yml` comments while preserving static Hosting generation on deploys.
- **Consequences:** Daily Katameros readings and bilingual Synaxarium commemorations remain fresh indefinitely without deployments or scheduled GitHub Actions; fresh deploys still serve 8–9 days from Hosting at zero Firestore read cost; each device consumes at most 1 Firestore read per uncached stale day; Worker outages surface in Sentry while keeping 30-day trash cleanup isolated. **Manual owner step after merge:** deploy updated Cloudflare Worker via `npx wrangler deploy`. Covered by `tool/rules_test/rules.test.mjs`, `tool/readings_syncer.test.mjs`, `tool/cf_push_worker.test.mjs`, `test/readings_store_test.dart`, and `test/coptic_calendar_test.dart`.

## ADR-167 — Shared `readingsStoreProvider`, Bounded Parallel Prefetch, and WorkManager Client Cleanup (`stitch/shared-readings-store-parallel-prefetch-jm0`)

- **Context:** `ReadingsStore.prefetchUpcomingDays` previously ran 11 sequential `fetchReadings` calls (up to 176 s worst-case timeout exposure across two-tier 8 s Hosting + Katameros timeouts) and ran synchronous `jsonDecode` + `DayReadings.fromJson` on every warm cached day. `executeReadingsPrefetchTask` created an internal `ReadingsStore` without calling `close()` (leaking one `http.Client` per daily Android WorkManager run), and `ReadingsPage` instantiated and closed a private `ReadingsStore` on every mount/dispose, discarding `_memoryCache` on every route exit.
- **Decision:**
  1. **Shared application-scoped provider (`lib/state/readings_providers.dart`):** Added `readingsStoreProvider = Provider<ReadingsStore>` that creates a single `ReadingsStore` instance and closes it via `ref.onDispose(store.close)`. Placed in `lib/state/readings_providers.dart` (rather than `lib/state/providers.dart`) so `readings_store.dart` and `domain/readings.dart` stay inside the deferred `readings_page` web chunk with 0 B `main.dart.js` growth.
  2. **Shared store in `ReadingsPage` (`lib/ui/pages/readings_page.dart`):** Wired `ReadingsPage` to fall back to `ref.read(readingsStoreProvider)` when `widget.store` is `null` and removed widget-level `close()` calls in `didUpdateWidget` and `dispose`, while preserving the `ReadingsPage(store: ...)` constructor override for isolated widget tests and leaving `router_pages_web.dart` / `router_pages_stub.dart` unchanged.
  3. **Lightweight cache check & bounded worker pool (`lib/data/readings_store.dart`):** Added `hasFreshCachedReadings(dateIso)` to check `_memoryCache` and non-empty trimmed `SharedPreferences` string entries without running `jsonDecode` or `DayReadings.fromJson` (treating missing, empty, whitespace, or non-string entries as uncached). Updated `prefetchUpcomingDays` to filter missing dates via `hasFreshCachedReadings`, fetch only uncached days through a bounded worker pool (`defaultPrefetchConcurrency = 4`, clamped to `1..maxPrefetchConcurrency`), and prune dates older than yesterday afterward.
  4. **WorkManager client cleanup (`lib/state/notify_providers.dart`):** Wrapped `target.prefetchUpcomingDays` in `try/finally` inside `executeReadingsPrefetchTask` and closed the internally created `ReadingsStore` when `store == null` (leaving externally injected stores open).
- **Consequences:** Cold 11-day prefetch wall-clock time drops to <= 40% of the sequential baseline (~300 ms vs 1100 ms at 100 ms/request, worst-case timeout exposure <= 48 s); warm 11-day prefetch performs 0 HTTP requests and 0 JSON decodes while still pruning expired keys; WorkManager background prefetch leaks 0 `http.Client` instances across normal and error paths; revisiting `/readings/:date` in the same session serves directly from `_memoryCache` with 0 HTTP calls and 0 `SharedPreferences` JSON decodes. Zero UI layout, route, `firestore.rules`, or `main.dart.js` regressions. Covered by `test/readings_store_test.dart`, `test/readings_page_test.dart`, `test/readings_test.dart`, and `test/notify_snapshot_test.dart`.

## ADR-168 — Shared Connectivity-Aware `ReadingsStore`, Combined Fetch Deadline, Bounded Idle Prefetch, and Error-View Today Shortcut (`stitch/shared-readings-store-idle-prefetch-jm1`)

- **Context:** Mobile web visitors entering church with weak or absent cellular signal experienced missing Katameros readings and 8 s–16 s stalls (`lib/data/readings_store.dart`), because `ReadingsStore.fetchReadings()` issued sequential 8 s Hosting + fallback calls without checking connectivity, `ReadingsPage` needed connectivity fail-fast on the shared `ReadingsStore`, background readings prefetch ran only on Android WorkManager (`lib/state/notify_bootstrap_io.dart`), and `ReadingsPage` hid `readingsGoToTodayButton` during `ReadingsNetworkError`.
- **Decision:**
  1. **Connectivity fail-fast & combined deadline (`lib/data/readings_store.dart`):** Added optional `bool Function()? isOffline` to `ReadingsStore` so `fetchReadings()` returns `ReadingsNetworkError` immediately (or cached `ReadingsLoaded` on `forceFetch`) with zero HTTP/Firestore requests when offline. Wrapped Tier 1 Hosting, Tier 2 Firestore `readings/<date>`, and Tier 3 Katameros fallback under a single combined `fetchTimeout` (8 s) deadline with a timeout guard so slow online Hosting 404s never stall past 8 s or launch late fallback requests after timeout.
  2. **Connectivity-aware shared Riverpod store (`lib/state/readings_providers.dart`, `lib/ui/pages/readings_page.dart`):** Wired `readingsStoreProvider` (in `lib/state/readings_providers.dart`) to live `connectivityProvider` updates (via `ref.listen(..., fireImmediately: true)`) without recreating the store on connectivity toggles, disposing via `ref.onDispose(store.close)`. Preserved `widget.store` overrides for widget tests and kept `readings_page.dart` in its deferred web chunk.
  3. **Bounded once-per-Cairo-day idle foreground prefetch (`lib/data/readings_store.dart`, `lib/state/providers.dart`, `lib/app.dart`):** Added `ReadingsStore.prefetchForegroundWindow()` (3 Cairo days: today through `+2`, pruning cached days older than yesterday after a successful run, throttled via `church_portal_prefetch_readings_date` in `SharedPreferences`) and `readingsIdlePrefetchProvider` (web and iOS only, gated on `repositoryProvider.isLive`, online connectivity, `cairoDateProvider`, and `ContentReady.whenIdle`), triggered from `ChurchPortalApp.build` via `ref.listen` without rebuilding the app shell. Android retains its existing 11-day unmetered WorkManager task untouched.
  4. **Network-error today shortcut (`lib/ui/pages/readings_page.dart`):** Extracted `_buildErrorActions` to render `readingsGoToTodayButton` (`OutlinedButton`) alongside `readingsRetryButton` (`ElevatedButton`) inside a responsive `Wrap` whenever `ReadingsNetworkError` occurs on a date other than today.
- **Consequences:** Offline cache misses fail fast in < 100 ms with zero HTTP/Firestore calls; online fetches never exceed 8 s across all tiers; navigating away from and back to `ReadingsPage` serves cached days from `_memoryCache` with zero storage or network reads; returning web/iOS visitors have today through `+2` Cairo days cached offline after idle with automatic pruning; zero deferred-chunk leaks. Covered by `test/readings_shared_prefetch_test.dart`, `test/readings_store_test.dart`, and `test/readings_page_test.dart`.

## ADR-169 — Scroll-Synced Collapsible Header and Jump Bar on `/readings` (`stitch/feat/readings-collapsible-header-rtl-jm1`)

- **Context:** On mobile `/readings`, the 16 px hanging `SealTab` in `AppShell` overlapped the top edge of the date bar (which had only 4 px top padding), the Daily Verse tab pinned its header in a `Column` and rendered two duplicate share buttons (`shareVerseButton` / `verseWhatsappShare`) in addition to the header share group (four share buttons total), and the sticky `ReadingsSectionJumpBarDelegate` used ~30 px chips with no horizontal `ScrollController`, never updated `_activeOutlineId` during vertical scroll, and aligned jumped targets at `0.08` behind the pinned bar.
- **Decision:**
  1. **SealTab clearance (`lib/ui/pages/readings_page.dart`):** Increased `/readings` header top padding from 4 px to 20 px without altering `AppShell`'s global `SealTab` geometry, guaranteeing >= 4 px of visible parchment clearance on 360–430 px mobile viewports.
  2. **Unified collapsible sliver header & single share bar (`lib/ui/pages/readings_page.dart`):** Replaced `SliverToBoxAdapter` (Katameros) and fixed `Column` (Daily Verse) headers with a shared `SliverFloatingHeader` so the intrinsic-height header collapses smoothly on downward scroll and reveals on upward scroll across both tabs without overflowing at 320 px x 2.0x text scale. Removed the duplicate `shareVerseButton` and `verseWhatsappShare` buttons from the Daily Verse card (`Key('dailyVerseCard')`), keeping one unified WhatsApp button (`readingsWhatsappShare`) and one share button (`shareReadingButton`) in the header across both tabs. Fixed RTL date arrow direction by explicitly mapping `prevDayButton` / `nextDayButton` via `Directionality.of(context)` with `textDirection: TextDirection.ltr` so previous points right and next points left in Arabic RTL (and left/right in English LTR) without CanvasKit RTL double-flipping.
  3. **Scroll-synced jump bar, 45 dp chips, and edge fade (`lib/ui/pages/readings_widgets.dart`, `lib/ui/pages/readings_page.dart`):** Updated `ReadingsSectionJumpBarDelegate` to render a stateful `_ReadingsJumpBarStrip` with a dedicated horizontal `ScrollController` that smoothly centers the active chip on change, 45 dp minimum chip touch targets (`jumpBarExtent` 54–70 dp), and a directional end-edge fade gradient (`readingsJumpBarEndFade`) when horizontally overflowing. Added scroll-position anchor observation (`_syncActiveOutlineFromScroll`) handling virtualized off-top items, and replaced `Scrollable.ensureVisible(..., alignment: 0.08)` with jump-bar-aware offset alignment (`_alignAnchorBelowJumpBar`) placing jumped section headings cleanly 8 px below the pinned bar's bottom border.
- **Consequences:** Zero `SealTab` overlap on mobile, outward-pointing date arrows in both AR RTL and EN LTR, at most one WhatsApp and one generic share button on `tab=verse`, live scroll-synced section highlighting with auto-scrolling 45 dp chips, and zero heading clipping behind the sticky bar. All changes live inside the deferred `readings_page` chunk with 0 B `main.dart.js` growth. Covered by `test/readings_header_jump_bar_test.dart`, `test/readings_page_test.dart`, `test/share_test.dart`, and `test/perf_leftover_bytes_test.dart`.

## ADR-170 — Fix Multi-Passage Bidi References, Arabic Fallback Direction, and Jump Bar Scroll Tracking (`stitch/fix-readings-bidi-rtl-jump-bar-jm0`)

- **Context:** Three localized defects affected daily reading on `/readings`: (1) `formatBidiScriptureRef` in `lib/ui/pages/readings_page.dart` anchored `_trailingScriptureRange` at `$`, isolating only the final numeric range in `; `-joined multi-passage Arabic references from `DayReadings.fromKatamerosApi` while reversing earlier ranges in RTL text; (2) `ReadingPassageCard` and `_buildItalicNote` in `lib/ui/pages/readings_widgets.dart` omitted explicit `textDirection` when `ReadingItem` fell back to Arabic Van Dyck text in English mode, and `_buildVerseTab` in `lib/ui/pages/readings_page.dart` ignored `disp.rtl` from `Verse.display` for both text direction and bidi reference formatting; and (3) `_onScrollNotification` updated only `readerFocusModeProvider`, leaving the pinned Katameros jump bar active chip stuck on `outline.first.id` during manual scrolling.
- **Decision:**
  1. **Multi-passage bidi formatting (`lib/domain/readings.dart`, `lib/ui/pages/readings_page.dart`):** Moved `formatBidiScriptureRef` to `lib/domain/readings.dart` (re-exported from `readings_page.dart` for caller compatibility) and split `;`-separated segments so each segment's trailing numeric chapter/verse range is isolated in `\u2066...\u2069` when `isRtl` is `true`, preserving leading book numbers such as `1 كورنثوس 12: 1-11`.
  2. **Explicit RTL direction on Arabic fallbacks (`lib/domain/readings.dart`, `lib/ui/pages/readings_widgets.dart`, `lib/ui/pages/readings_page.dart`):** Added pure Dart helpers `isReferenceRtl`, `isIntroRtl`, `isTextRtl`, and `isConclusionRtl` on `ReadingItem`, applied explicit `textDirection` to reference pills, italic notes, and passage bodies in `ReadingPassageCard`, and wired `disp.rtl` into `_buildVerseTab` for both verse/reference `textDirection` and `formatBidiScriptureRef(disp.ref, isRtl: disp.rtl)`.
  3. **Scroll-synced jump bar active chip (`lib/domain/readings.dart`, `lib/ui/pages/readings_widgets.dart`, `lib/ui/pages/readings_page.dart`):** Added pure Dart `resolveActiveReadingsOutlineId` handling top-of-scroll reset (`<= 24.0`), mounted anchor thresholds, and unmounted sliver anchors. Added an `_isJumping` guard around `_jumpToEntry` cleared in `finally` only when `gen == _jumpGeneration`, added an optional `barKey` on `ReadingsSectionJumpBarDelegate`, and scheduled a frame-throttled anchor check from `_onScrollNotification` that updates `_activeOutlineId` only on change.
- **Consequences:** Every numeric range in multi-passage Arabic references renders in LTR order inside RTL text; Arabic fallback Katameros passages and Daily Verses align RTL in English mode; and the pinned jump bar tracks vertical reading progress without fighting chip-tap animations or regressing focus mode or `main.dart.js` bundle size. Covered by unit and widget tests in `test/readings_test.dart` and `test/readings_page_test.dart`.

## ADR-171 — WCAG 2.2 Semantics, 200% Text Scaling, and 48dp Touch Targets Across `ReadingsPage` and `ReadingsWidgets` (`stitch/readings-wcag-semantics-scaling-targets-jm0`)

- **Context:** After PR #271 refactored `lib/ui/pages/readings_page.dart` and extracted `lib/ui/pages/readings_widgets.dart`, both files failed four WCAG 2.2 Level A/AA criteria and omitted status-message announcements: `_buildHeader`, `ReadingsSectionJumpBarDelegate.build`, and `jumpBarExtent` clamped `MediaQuery.textScaler` at `1.5` (blocking 200% scaling, SC 1.4.4); `_buildTabSelector`, jump chips, and `fontSizeReset` used raw `InkWell` controls without tab/button roles, selected state, or descriptive labels (SC 4.1.2); date, commemoration, liturgical section, and scripture card titles lacked `Semantics(header: true)` (SC 1.3.1); tab buttons (~39dp), `fontSizeMinus`/`fontSizePlus` (`VisualDensity.compact`, 40x40dp), `fontSizeReset` (~22dp), and jump chips (~26–28dp) fell below 48dp touch targets (SC 2.5.8 / `androidTapTargetGuideline`); and loading, error, invalid-date, and empty-verse states lacked `Semantics(liveRegion: true)` (SC 4.1.3).
- **Decision:**
  1. **200% text scaling & dynamic jump-bar extent (`lib/ui/pages/readings_page.dart`, `lib/ui/pages/readings_widgets.dart`):** Raised `MediaQuery.textScaler` clamps in `_buildHeader`, `ReadingsSectionJumpBarDelegate.build`, and `_buildKatamerosTab` (`headerScale`) from `maxScaleFactor: 1.5` to `2.0`, scaled `jumpBarExtent` to `(56.0 + (headerScale - 1.0) * 16.0).ceilToDouble().clamp(56.0, 72.0)`, and tuned jump-bar vertical padding (`vertical: 3`) so 48dp hit targets fit cleanly without clipping at 1.0x–2.0x.
  2. **Tab-bar, tab, jump-chip, and reset semantics (`lib/ui/pages/readings_page.dart`, `lib/ui/pages/readings_widgets.dart`):** Imported `SemanticsRole` from `package:flutter/semantics.dart`, wrapped `_buildTabSelector` in `Semantics(role: SemanticsRole.tabBar, container: true)` and extracted `_buildTabButton` with `Semantics(role: SemanticsRole.tab, button: true, selected: selected)` and `minHeight: 48`, wrapped `jumpChip_*` in `Semantics(button: true, selected: selected)` with a 48x48dp `InkWell` hit box centering the stadium pill, and wrapped `fontSizeReset` in `Semantics(button: true, enabled: textScale != 1.0, label: '${context.tr('readingsResetText')} $scalePercent%', excludeSemantics: true)` with a 48x48dp hit box. Added `readingsResetText` and `readingsLoading` to deferred `readingsPageStrings` (zero inline `isAr ?` ternaries).
  3. **Heading & live-region semantics (`lib/ui/pages/readings_page.dart`, `lib/ui/pages/readings_widgets.dart`):** Wrapped `readingsDateHeaderText`, `_CommemorationItem` title, `_SectionHeaderItem` liturgical section title, and `ReadingPassageCard` title in `Semantics(header: true)`. Wrapped Katameros `SkeletonList`, Katameros error text, `readingsInvalidDateNotice`, and the Verse tab loading/empty subtree in `Semantics(liveRegion: true)`.
  4. **48dp font-size controls (`lib/ui/pages/readings_page.dart`):** Removed `VisualDensity.compact` from `fontSizeMinus` and `fontSizePlus` and enforced 48x48dp constraints with `MaterialTapTargetSize.padded`.
- **Consequences:** `ReadingsPage` and `ReadingsWidgets` satisfy WCAG 2.2 SC 1.3.1, 1.4.4, 2.5.8, 4.1.2, and 4.1.3 and pass `androidTapTargetGuideline` with zero overflow at 320px width and 200% OS + 200% reader scaling in Arabic (RTL) and English (LTR). All existing widget keys, routes, 800px centered column layout, and deferred web chunk isolation remain unchanged (0 B `main.dart.js` growth). Covered by `test/readings_page_test.dart`.

## ADR-172 — Hero CTAs Above Verse and Synchronized Season Gate (`stitch/hero-ctas-and-season-gate-jm1-80cb6c7c-9adf-4a41-88cc-d2b00c78ef2d`)

- **Context:** On Home (`/`), `HeroVerse` sat above the primary hero CTA buttons (`مواعيد القداسات`, `قراءات اليوم`, `تعرّف على الكنيسة`) inside a vertically `Center`-aligned hero stack, holding an 88 px `_loadingSlot` until `ContentReady.whenIdle` and then expanding to 138–246 px when multi-line Arabic verses hydrated, displacing primary tap targets mid-interaction. Meanwhile, `NextMassCard` and `MassSchedulePage` rendered regular weekly masses before `seasonsProvider` resolved, causing visible schedule flips during replacing liturgical seasons (such as Holy Week), mutated `_seasons` / `_seasonDefaultApplied` inside `MassSchedulePage.build()`, exposed a binary `SwitchListTile` instead of a symmetric mode toggle, and left dead-end `EmptyState` boxes under unmatched audience filters.
- **Decision:**
  1. **Hero CTA cluster above `HeroVerse` (`lib/ui/pages/home_page.dart`):** Reordered `_Hero` so the primary CTA `Wrap` (`Key('heroCtaCluster')`) renders directly beneath the church title and location ribbon and directly above `HeroVerse`, switched the hero overlay wrapper from `Center` to `Align(alignment: Alignment.topCenter)` so below-CTA verse expansion grows strictly downward (0 px CTA shift on mobile `390x844` and desktop `1280x800`), kept `HeroVerse` deferred after idle, and faded the resolved verse in smoothly via `TweenAnimationBuilder<double>` (respecting `MediaQuery.disableAnimationsOf`).
  2. **Bounded 1.5 s synchronized season gate (`lib/state/providers.dart`, `lib/ui/widgets/cards.dart`, `lib/ui/pages/mass_schedule_page.dart`):** Added `seasonsGateTimeout` (`1500 ms`) and `seasonsGateWaitingProvider` (backed by an `autoDispose` `_SeasonsGateTimedOut` notifier so settled streams never leak timers). Both `NextMassCard` and `MassSchedulePage` hold their loading skeletons while `seasonsGateWaitingProvider` is `true`, eliminating regular-mass flashes during active replacing seasons while falling back cleanly after 1.5 s on stalled networks.
  3. **Reactive replacing-season default, symmetric segmented control, and inline filter reset (`lib/ui/pages/mass_schedule_page.dart`, `lib/ui/widgets/common.dart`, `lib/core/l10n.dart`):** Moved replacing-season mode selection out of `MassSchedulePage.build()` into `initState`/`didUpdateWidget` + `ref.listen(seasonsProvider, ...)`; replaced `SwitchListTile` with a full-width palette-styled `SegmentedButton<bool>` (`Key('scheduleModeToggle')`) labeled `الجدول الأسبوعي` / `المواسم الكنسية` (clearing `_audience` and respecting explicit user choice); and added an optional `action` slot to `EmptyState` so unmatched seasonal audience filters render an inline one-tap `إظهار كل الفئات` reset button (`Key('resetAudienceFilter-<id>')`).
- **Consequences:** Zero vertical displacement (0 px) of Home hero CTAs across deferred verse hydration; zero regular-mass flash during active replacing seasons within the 1.5 s gate; zero build-time state mutation on `/mass-schedule`; WCAG-compliant contrast on the symmetric mode toggle across all themes including Holy Week charcoal; and one-tap recovery from empty audience filters. Covered by `test/hero_ctas_and_season_gate_test.dart` and updated schedule/card/deep-link/search/custom-content tests.

## ADR-173 — Unified Season-Mode Resolver, Contextual Banner, Atomic Home-Card Loading, Imminent Lookahead, and Season-Bounded Calendar Exports (`stitch/pr-13-3-season-mode-resolver-jm0`)

- **Context:** Visitors on `/mass-schedule` and `/` could not distinguish whether an active liturgical season paused all regular masses (`replacesRegular: true`), shifted specific weekdays/dates (`replaceWeekdays` / `replaceDates`), or ran alongside regular masses (`replacesRegular: false`). On cold load, `NextMassCard` needed synchronized season loading to avoid flashing superseded regular masses before `seasonsProvider` emitted. `computeNextMass` and `programmeServiceAt` omitted active unannounced seasons starting later today or tomorrow, `_seasonal` trapped empty replacing seasons in a generic `EmptyState` and hid `upcomingSpecialLiturgies` behind a full-page empty state, and undated seasonal liturgies (`seasonKey != null && date == null`) exported unbounded weekly calendar recurrences (`recurUntil: null`).
- **Decision:**
  1. **Shared season-mode classifier & recurrence bound (`lib/domain/season_mode.dart`, exported from `lib/domain/schedule.dart`):** Added `SeasonMode` (`fullPause`, `weekdayShift`, `additive`), `classifySeasonMode`, `classifyActiveSeasonsMode`, `seasonInclusiveEndDate` (converting half-open `[startsAt, endsAt)` in Cairo time to the inclusive end day), `liturgyRecurUntil`, `formatWeekdayList`, `formatSeasonDateRange`, `seasonModeCardLabel`, and `seasonModeBannerText` in Arabic and English.
  2. **Contextual Season Mode Banner, pending notice, and reordered `_seasonal` (`lib/ui/pages/mass_schedule_page.dart`, `lib/core/l10n.dart`):** Added `_seasonModeBanner` (`Key('seasonModeBanner')`) beneath the `SegmentedButton` (`scheduleModeToggle`) explaining the active season mode and date range with a direct `viewWeeklySchedule` button whenever regular masses still apply (`mode != SeasonMode.fullPause`). Replaced the generic `EmptyState` trap for active seasons with zero liturgies with a named pending notice (`Key('seasonPendingNotice')`). Added `upcomingSpecialLiturgies` to `_seasonal` and placed upcoming announced seasons and special services above a compact `noCurrentSeasons` notice when no season is active today.
  3. **Synchronized `NextMassCard` loading & mode-specific badge (`lib/ui/widgets/cards.dart`):** `NextMassCard` holds its skeleton state via `seasonsGateWaitingProvider` (ADR-172) while `seasonsProvider` loads, displays `seasonModeCardLabel` inside `Key('seasonActivePill')`, and passes `liturgyRecurUntil` to `RemindMeButton`.
  4. **Imminent unannounced lookahead (`lib/domain/season_schedule.dart`, `lib/domain/schedule.dart`, `lib/domain/schedule_snapshot.dart`, `lib/domain/today.dart`):** Added `visibleSeasonsWithImminent` and wired it into `computeNextMass`, `resolveNextMassPresentation`, `_SnapshotDayCache` (`imminentDays: 1` = later today or tomorrow), and `programmeServiceAt` (`imminentDays: 0` = later today) while keeping distant unannounced seasons hidden.
  5. **Season-bounded calendar exports (`lib/ui/widgets/cards.dart`, `lib/ui/widgets/today_widgets.dart`, `lib/ui/pages/mass_schedule_page.dart`):** Wired `liturgyRecurUntil` into `LiturgyCard`, `NextMassCard`, and `TopEventCard` (`RemindMeButton` and `AddToCalendarButton`), displaying the inclusive end date (`addToCalendarUntil`) on bounded weekly calendar buttons.
- **Consequences:** Zero cold-load regular-mass flashes during replacing seasons, clear AR/EN mode explanations on `/` and `/mass-schedule`, accurate imminent revival/season visibility on Home and admin date preview, no dead-end empty-state traps, and season-bounded `.ics`/Google Calendar exports. Covered by `test/season_mode_resolver_test.dart`, `test/next_mass_card_test.dart`, `test/season_announce_test.dart`, and `test/season_empty_state_test.dart`.

## ADR-174 — Deterministic Real-Season Precedence, Push Worker Parity, and Schedule Write Validation (`stitch/schedule-precedence-push-parity-validation-jm1-ba3432a3-465c-4440-aa76-9a6a5a2468df`)

- **Context:** Four schedule defects remained active across the domain engine, Cloudflare push workers, admin validators, and Firestore rules: (1) `occurrencesForDay` (`lib/domain/schedule.dart`) and `planOccurrencesForCairoDay` (`tool/push_reminders.js`) suppressed only `sample` services on cross-season overlap, allowing overlapping active non-sample seasons to emit duplicate services and reminders even when one season replaced the regular schedule; (2) `tool/push_reminders.js` omitted regular `replacesDay` mass suppression matching `lib/domain/schedule.dart` (`ScheduleIndex.regularReplacesDayFlagsOn`), so hidden regular masses still triggered push reminders; (3) `tool/push_daily.js` (`_evaluateSeasonDoc`) skipped seasons only on `data.active === false`, disagreeing with `Season.fromMap` (`active` defaults to `false` when absent) and `tool/push_reminders.js` (`active === true`); and (4) `validateDocument` (`lib/ui/admin/validators/admin_doc_validator.dart`) omitted `weekday`/`date` mutual exclusion, dated seasonal liturgy window checks, and sibling liturgy overlap warnings, while `firestore.rules` (`validLiturgy`, `validSeason`, `validSeasonPreset`) permitted empty `start`, `end == start`, missing `weekday`/`date`, simultaneous `weekday`+`date`, and inverted `startsAt`/`endsAt` timestamps.
- **Decision:**
  1. **Deterministic real-season precedence (`lib/domain/schedule.dart`, `tool/push_reminders.js`):** Added a shared precedence filter applied to seasonal candidates (and cold overnight carryover) in both Dart and JS: whenever any replacing season (`replacesOn` / `doesSeasonReplaceOnDay`) is active at a candidate's start time, a single winning replacing season is selected deterministically — bounded `[startsAt, endsAt)` before unbounded, shorter duration first, latest `startsAt` next, then lexicographic `key` and `id` — and candidates whose matching active windows do not include that winner (both additive seasons and losing replacing seasons) are suppressed before sample-behind-real and additive suppression run.
  2. **Regular `replacesDay` parity (`tool/push_reminders.js`):** Exported `isSupersededByRegularReplacesDay` mirroring Dart's regular `replacesDay` mass suppression (visible regular `mass` on the same Cairo day via `date` or `weekday`+`isWithinValidity` with valid `start` and real-over-sample guard) and invoked it from `isRegularLiturgySuperseded` via `supCtx`.
  3. **Explicit `active === true` (`tool/push_daily.js`):** Tightened `_evaluateSeasonDoc` from `data.active === false` to `data.active !== true`.
  4. **Admin validation & non-blocking overlap warning (`lib/ui/admin/validators/admin_doc_validator.dart`, `lib/ui/admin/doc_editor.dart`, `lib/ui/admin/admin_strings.dart`):** Added `weekdayAndDateConflict` mutual exclusion and optional `List<Season> seasons` bounded-window validation (`seasonalLiturgyOutsideWindow`, allowing unconfigured or open-bound seasons) to `validateDocument`, wired `widget.seasons` from `doc_editor.dart`, and added `overlappingLiturgies` (supporting midnight-crossing intervals and validity windows) driving a non-blocking `liturgy-overlap-warning` banner so parallel halls remain saveable.
  5. **Firestore rules hardening (`firestore.rules`):** Hardened `validLiturgy` (non-empty `HH:mm` `start`, `end != start`, at least one of `weekday`/`date`, and `weekday`/`date` mutual exclusion guarded by `resource == null || changed.hasAny(['weekday', 'date'])` so unrelated metadata edits on legacy docs still succeed) and added inline `startsAt < endsAt` checks in `validSeason` and `validSeasonPreset` using `let` bindings to stay well under Firestore's 1,000-expression-per-request limit.
- **Consequences:** Overlapping active seasons resolve identically across the app and push reminder planner, regular `replacesDay` masses suppress reminders consistently, missing `active` flags never trigger daily season alerts, and malformed liturgy/season writes are rejected in both the admin UI and `firestore.rules`. Covered by `test/occurrences_parity_test.dart`, `test/season_replace_window_test.dart`, `test/admin_validators_characterization_test.dart`, `tool/push_reminders.test.mjs`, `tool/push_daily.test.mjs`, and `tool/rules_test/rules.test.mjs`.

## ADR-175 — Derive Collection Freshness from Existing `updatedAt` Timestamps (`stitch/collection-freshness-updated-at-jm1-69f98568-a525-48b4-9363-59f31cfe6e7b`)

- **Context:** `AdminRepository._stamp` already stamps `'updatedAt': FieldValue.serverTimestamp()` on every admin write, and `ContentRepository` normalizes Firestore `Timestamp` values to UTC `DateTime` before invoking model factories. However, `Season`, `Liturgy`, `Meeting`, and `Activity` in `lib/domain/models.dart` omitted `updatedAt`, and `PageHeader` / `CustomizablePageHeader` in `lib/ui/widgets/common.dart` had no freshness slot, leaving visitors on `/mass-schedule`, `/church-education`, and `/church-activities` unable to verify schedule recency.
- **Decision:**
  1. **Model parsing & pure-Dart max helper (`lib/domain/models.dart`, `lib/domain/time_format.dart`):** Added optional `final DateTime? updatedAt` parsed via `parseDate(m['updatedAt'])` to `Season`, `Liturgy`, `Meeting`, and `Activity`, plus `DateTime? latestUpdatedAt(Iterable<DateTime?> instants)` returning the maximum non-null UTC instant (or `null` when absent).
  2. **Localized header freshness line (`lib/core/l10n.dart`, `lib/ui/widgets/common.dart`):** Added `'lastUpdated': ['آخر تحديث', 'Last updated']` and an optional `DateTime? lastUpdated` slot to `PageHeader` and `CustomizablePageHeader`. When non-null, renders a single quiet centered muted line (`Key('pageHeaderLastUpdated')`) directly below `TitleRibbon` inside `TextScrim` using `formatDateTime(lastUpdated!, arabic: context.isAr)` with tabular figures and no pill border or status dot; when `null` (bundled offline seed), renders nothing. `Footer` remains unchanged.
  3. **Schedule page wiring (`lib/ui/pages/mass_schedule_page.dart`, `lib/ui/pages/education_page.dart`, `lib/ui/pages/activities_page.dart`):** Passed `latestUpdatedAt(...)` from loaded `liturgies` + `seasons` on `/mass-schedule`, `meetings` on `/church-education`, and `activities` on `/church-activities`.
- **Consequences:** Zero extra Firestore reads, zero schema/rules/seed changes, automatic hiding on offline bundled seed data, and consistent Cairo-time freshness stamps across Arabic (RTL) and English (LTR). Covered by `test/collection_freshness_test.dart`.

## ADR-176 — Align Remaining Riverpod 3 Call Sites to `hasValue -> hasError -> loading` Precedence and Guard Disabled Search Details (`stitch/fix/riverpod3-async-value-precedence-jm0-ac63254d-604b-46d8-b5c1-eafc2457d049`)

- **Context:** Riverpod 3 keeps `AsyncValue.isLoading` set to `true` during automatic retry backoff on `AsyncError` (`hasValue == false`, `hasError == true`, `isLoading == true`, `isRefreshing == false`). While `NextMassCard` (`lib/ui/widgets/cards.dart`) and `MassSchedulePage` (`lib/ui/pages/mass_schedule_page.dart`) already evaluated errors before loading, three remaining UI call sites still checked `isLoading` first or omitted `!hasError`: `_searchSourcePhaseOf` in `lib/ui/pages/search_page.dart`, `linkedBuiltInState` in `lib/ui/widgets/common.dart`, and `_AdminPageState.build` in `lib/ui/admin/admin_page.dart`. In addition, `lib/domain/site_search.dart` still indexed `ItemDetails` (`detailsAr`, `detailsEn`, `extraFields`) even when `detailsEnabled` was `false`.
- **Decision:**
  1. **Search source phase precedence (`lib/ui/pages/search_page.dart`):** Updated `_searchSourcePhaseOf` to check `hasValue` first, then `isRefreshing` (so manual Retry via `ref.invalidate` on a settled `AsyncError` immediately shows `SkeletonList` / loading feedback), then `hasError` before `isLoading` so Riverpod 3 automatic retry backoff surfaces `SearchSourcePhase.error` and `ErrorState` immediately.
  2. **Linked built-in section state (`lib/ui/widgets/common.dart`):** Updated `linkedBuiltInState` to return `waiting: pagesAsync.isLoading && !pagesAsync.hasError` when `pages == null`, preventing `AsyncSection`, `MassSchedulePage`, and `AboutPage` from looping indefinitely on `SkeletonList` when `customPagesProvider` is in retry backoff.
  3. **Admin auth loading gate (`lib/ui/admin/admin_page.dart`):** Updated `_AdminPageState.build` (`repo == null`) to evaluate `!authLoaded.hasValue && authLoaded.hasError && !authLoaded.isRefreshing` before `!authLoaded.hasValue && authLoaded.isLoading`, rendering `ErrorState(onRetry: () => ref.invalidate(adminAuthLoadedProvider))` during retry backoff while preserving the spinner during manual Retry.
  4. **Disabled details search guard (`lib/domain/site_search.dart`) & `?season=0` deep-link coverage:** Added `_detailsSearchParts` and gated `_detailsDeepFields` behind `detailsEnabled` (or `detailItemOpens` for facilities) across meetings, activities, facilities, priests, saints, and milestones so disabled detail content never leaks into search hits or snippets; locked `/mass-schedule?season=0` weekly-override behavior under active replacing seasons with a widget regression test.
- **Consequences:** `/search`, empty built-in sections (`AsyncSection`, `MassSchedulePage`, `AboutPage`), and `/admin` immediately exit loading states during Riverpod 3 retry backoff and offer manual retry without waiting for backoff timers, while preserving `hasValue` precedence and manual-retry loading feedback. Disabled detail text is excluded from client-side search. Covered by `test/riverpod3_async_precedence_test.dart`, `test/site_search_test.dart`, and `test/mass_schedule_deep_link_test.dart`.

## ADR-177 — Phase 13 PR-13.4a: Hall Booking `preferredTime` & `deceasedName` Firestore Rules (`stitch/pr-13-4a-hall-booking-rules-jm1-1d2ec8a5-1a2f-4cc1-9290-2fa4d2eaef02`)

- **Context:** Phase 13 schedules condolence hall booking enhancements (`preferredTime` for bookings and `deceasedName` for condolence bookings) as a two-phase rollout: a rules-only PR (`PR-13.4a`) merged and deployed via `deploy-rules` ahead of the UI PR (`PR-13.4b`), so cached clients continue submitting bookings without breakage while Firestore security rules are ready to validate the new fields. Previously, `validContactMessage` and `validIdentifiedMessage` in `firestore.rules` strictly allow-listed only `bookingType` and `preferredDate` for bookings.
- **Decision:**
  1. **Allow-list & scope (`firestore.rules` — `validContactMessage`):** Added `preferredTime` and `deceasedName` to the `contact_messages` key allow-list (`hasOnly`) and explicitly rejected both keys on legacy (no-category) and anonymous (`anonymous: true`) messages.
  2. **Booking & condolence validation (`firestore.rules` — `validIdentifiedMessage`):**
     - Allowed optional `preferredTime` on `kind == 'booking'` messages validated as 24-hour `HH:MM` (`^([01][0-9]|2[0-3]):[0-5][0-9]$`).
     - Allowed optional `deceasedName` strictly when `kind == 'booking'` and `bookingType == 'condolence'`, validated as a non-whitespace-only string of `2..80` characters (`size() >= 2 && size() <= 80 && matches('[\\s\\S]*\\S[\\s\\S]*')`).
     - Rejected both `preferredTime` and `deceasedName` on all non-booking identified messages (`general`, `complaint`, `suggestion`), and rejected `deceasedName` on non-condolence bookings (e.g. `wedding` or omitted `bookingType`).
     - Kept both fields optional at the rules layer for two-phase rollout compatibility with cached clients prior to `PR-13.4b`, preserved `meta/contact_rate` 10-second throttling and `validContactMessageUpdate` immutability, and used simple type/size/regex guards well within Firestore's 1,000-expression limit.
  3. **Emulator tests (`tool/rules_test/rules.test.mjs`):** Added ADR-177 tests verifying valid `preferredTime` and `deceasedName` (including worst-case max-size condolence booking payloads and backwards-compatible omission), malformed values, non-condolence/non-booking/anonymous/legacy rejections, and admin update immutability.
- **Consequences:** Firestore rules safely accept and validate `preferredTime` and `deceasedName` ahead of `PR-13.4b` with zero UI/Dart/bundle changes and zero breakage for live clients. Covered by `tool/rules_test/rules.test.mjs`.

## ADR-178 — Phase 13 PR-13.4b: Deep-Link Halls to Enhanced Contact Booking Form (UI Half) (`stitch/hall-booking-deeplink-ui-jm1-0dfe2df1-80df-4129-9b5d-5efbf3878c4d`)

- **Context:** Following `PR-13.4a` (`ADR-177`, which allow-listed `preferredTime` and condolence `deceasedName` in `firestore.rules`), bereaved families still had no direct booking CTA on hall cards in `/public-services` or facility detail pages, `/contact` ignored `category`/`subtype` query parameters, and `ContactForm` / `validateContactForm` / `ContactDraft` / admin inbox lacked preferred time and deceased name support.
- **Decision:**
  1. **Public Services & Detail CTAs (`lib/ui/pages/public_services_page.dart`, `lib/ui/pages/item_detail_page.dart`):** Added a `Book hall` (`حجز قاعة`) `ActionChipButton` on `halls` facility cards and facility detail quick actions whenever `Sections.contactForm` is enabled, navigating to `/contact?category=c2&subtype=condolence`.
  2. **Router Query Forwarding (`lib/router.dart`, `lib/router_pages_stub.dart`, `lib/router_pages_web.dart`):** Forwarded optional `category` and `subtype` query parameters from `/contact` into `ContactPage` and `ContactForm`.
  3. **Domain Validation (`lib/domain/rules.dart`):** Extended `ContactField`, `ContactError`, `ContactFormInput`, and `validateContactForm` (via `_validateBookingFields` + `isValid24HourTime`) to require 24-hour `preferredTime` (`HH:MM`, rejecting times earlier than the current `CairoTime` clock on Cairo today) for bookings and `deceasedName` (`2–80` chars) strictly for `condolence` bookings, omitting `deceasedName` on non-condolence bookings and both fields on non-booking/anonymous/legacy messages to match `ADR-177` rules.
  4. **Enhanced Booking UI & Offline Queue (`lib/ui/pages/contact_page.dart`, `lib/state/providers.dart`, `lib/core/l10n.dart`):** Pre-selected matching visible category/subtype from query params with safe fallback and `weddingBookingOff` (`ContactSettings.withoutWedding()`) respect; added a responsive 24-hour `preferredTime` picker beside `preferredDate` and a `deceasedName` input for condolence bookings; persisted both fields in `ContactDraft`; preserved default-unchecked PDPL consent, honeypot isolation, and 10-second `meta/contact_rate` retry.
  5. **Admin Inbox (`lib/ui/admin/admin_screens.dart`):** Rendered `preferredTime` and `deceasedName` chips on booking cards and matched both (raw and localized time formats) in `messageMatchesQuery`.
- **Consequences:** Families can launch a pre-filled condolence hall booking in one tap from `/public-services` or facility detail pages, with full Cairo-time validation, offline draft recovery, and admin inbox visibility/search, without touching `firestore.rules` or exceeding web bundle budgets. Covered by `test/hall_booking_deeplink_test.dart` and updated `test/custom_content_test.dart`.

## ADR-179 — Phase 13 PR-13.4b: Forgiving Egyptian Phone Normalization, Split Arabic Errors, Inline Blur Validation, and Single-Subtype Auto-Selection (`stitch/pr-13-4b-phone-norm-blur-validation-jm1-4d9e5b7d-5d86-4f86-9316-df021e5967fe`)

- **Context:** `normalizeEgyptianPhone` (`lib/domain/rules.dart`) previously stripped only `[\s\-().]` and unconditionally prepended `0` after `+20`, `0020`, or bare `20`, rejecting valid Egyptian phone numbers pasted with Unicode directional marks (`\u200E`, `\u200F`, `\u202A-\u202E`, `\u061C`), en/em dashes (`\u2013`, `\u2014`), or a duplicate leading zero (`+20 010...`, `0020 010...`, `20 010...`). Meanwhile, `ContactError` merged empty, too-short, and too-long failures into single `nameLength` and `messageLength` codes rendered as terse range formulas with ASCII digits in Arabic, and `ContactForm` (`lib/ui/pages/contact_page.dart`) validated only on submit without format helper text or auto-selection of the sole remaining booking subtype (`condolence`) during fasts when `weddingBookingOff` hides weddings.
- **Decision:**
  1. **Forgiving phone normalization (`lib/domain/rules.dart`):** Strip Unicode directional marks (`\u200E`, `\u200F`, `\u202A-\u202E`, `\u061C`) and en/em dashes (`\u2013`, `\u2014`) before prefix stripping, and collapse a single duplicate leading `0` after `+20`, `0020`, or bare `20` (`200...` lengths 11–13; `20...` lengths 10–12) while still emitting local ASCII digits matching `firestore.rules` (`^[0-9+]{5,15}$`) and rejecting invalid area codes or extra digits.
  2. **Split `ContactError` & pure per-field validators (`lib/domain/rules.dart`, `lib/core/l10n.dart`):** Replaced `ContactError.nameLength` and `ContactError.messageLength` with `nameEmpty`, `nameTooShort`, `nameTooLong`, `messageEmpty`, `messageTooShort`, and `messageTooLong`, extracted `validateContactName`, `validateContactPhone`, `validateContactEmail`, and `validateContactMessage` reused by both blur and submit, replaced `errNameLength`/`errMessage` with everyday Arabic copy using Arabic-Indic digits (`٢`, `٥`, `٨٠`, `١٠٠٠`) and ASCII digits in English, updated `errPhone` Arabic example digits to `٠١٠١٢٣٤٥٦٧٨`, and added `phoneHelper` / `messageHelper` strings.
  3. **On-blur inline validation & single-subtype auto-selection (`lib/ui/pages/contact_page.dart`):** Attached and disposed `FocusNode` listeners on name, phone, email, and message fields to validate only the blurred field without scrolling or prematurely triggering full-form errors (leaving empty optional phone/email fields error-free while enforcing `phoneRequired` on booking blur), added `helperText` to phone and message fields, and added `_effectiveBookingType` to auto-select the sole subtype when `booking && cat.subtypes.length == 1` on build, category switch, and `_submit()` without overriding manual selections or restored queued drafts.
- **Consequences:** Visitors pasting Egyptian numbers from contacts or WhatsApp succeed without Firestore rule changes, receive clear everyday Arabic feedback with Arabic-Indic digits as soon as they leave a field, and skip redundant subtype taps during fasts. Covered by `test/domain_test.dart`, `test/models_and_rules_test.dart`, and `test/contact_form_validation_test.dart`.

## ADR-180 — Contextual Post-Submit Confirmation, Automatic Throttle-Retry Notice, and Status Banner Scroll (`stitch/contact-confirmation-retry-scroll-jm0-a533161b-038c-4777-bcb8-308c68741a47`)

- **Context:** In `ContactForm` (`lib/ui/pages/contact_page.dart`), both `_submit()` and the `contactQueueProvider` `pending -> sent` listener unconditionally set `_status` to `context.tr('sent')`, which promises a reply (`lib/core/l10n.dart`) even for anonymous submissions (contradicting `anonymousHint`) and omits hall booking occasion and date details after `_clearFormFields()` resets the form. In `lib/state/providers.dart`, `ContactQueueState.asSent()` discarded all submission metadata on offline-to-sent transitions. During the 11-second `permission-denied` throttle retry wait (`_waitForThrottleRetry()`), no status notice was shown, and the status banner had no `GlobalKey` or `Scrollable.ensureVisible` call so visitors on short mobile viewports could miss confirmation or error messages below the fold.
- **Decision:**
  1. **Non-PII submission summary (`lib/state/providers.dart`):** Added immutable `ContactSubmissionSummary` (`anonymous`, `slot`, `bookingType`, `preferredDate` — strictly excluding `name`, `phone`, `email`, and `message` per ADR-034) on `ContactQueueState` and `ContactSubmissionRequest`, preserved through `ContactQueueState.asPending(...)` and `ContactQueueState.asSent([ContactSubmissionSummary? summary])` in both `_completeImmediateSend()` and `_observePendingCommit()`.
  2. **Bilingual confirmation and retry copy (`lib/core/l10n.dart`):** Added `sentAnonymous` (confirms delivery without promising a reply, consistent with `anonymousHint`), `sentBooking` / `sentBookingDateOnly` (summarizes occasion label, formatted preferred date via `formatLooseDate`, and church office follow-up), and `retryingAutomatically` (`'جارٍ إعادة المحاولة تلقائيًا…'` / `'Retrying automatically…'`, avoiding any "busy" wording).
  3. **Contextual confirmation, retry banner, and post-frame scroll (`lib/ui/pages/contact_page.dart`):** Captured non-PII `ContactSubmissionSummary` in `_submit()` and read `next.summary` in the `contactQueueProvider` `pending -> sent` listener with graceful fallback to raw subtype keys or general confirmation if admin categories/subtypes change mid-queue, while preserving visitor edits when `_formRevision != submittedRevision` / `_queuedRevision`. Added `_ContactStatusTone.retrying` to display the calm automatic-retry notice before awaiting `_waitForThrottleRetry()` while keeping `_sending = true` and the draft intact. Attached `_statusBannerKey` (`GlobalKey`) to the status banner wrapper and added `_scrollToStatusBanner()` (`WidgetsBinding.instance.addPostFrameCallback` + `mounted` guard + `MediaQuery.disableAnimationsOf(context)` + `Scrollable.ensureVisible`) invoked on every status update.
- **Consequences:** Anonymous, hall booking, and general submissions show accurate bilingual confirmations across immediate online and offline-synced flows without storing PII in `ContactQueueState` or `SharedPreferences`, visitors see calm progress during the 11-second throttle wait, and status banners scroll into view reliably on short screens. Covered by `test/contact_offline_queue_test.dart`.

## ADR-181 — Phase 13 PR-13.4b: Treat Queued 15-Second Contact Timeouts as Offline Pending Writes (`stitch/fix/contact-timeout-queued-offline-jm0-3ecadb12-911d-461f-adb3-9f1432450624`)

- **Context:** On slow or lie-fi mobile networks where `navigator.onLine` stays `true`, `FirestoreRepository.submitContact` threw `TimeoutException` after 15 seconds even when Firestore had already persisted the contact message batch (`contact_messages/{id}` + `meta/contact_rate`) in local cache (`hasPendingWrites == true`). Because `ContactQueueNotifier.submit` never received `ContactSubmitResult.queuedOffline`, it skipped persisting `contact_pending_marker`, left `batch.commit()` unobserved (risking unhandled fatal Sentry rejections in `runZonedGuarded`), and showed the red `sendTimeoutRetry` error instead of calm everyday-Arabic pending-delivery feedback.
- **Decision:**
  1. **Queued timeout handoff (`lib/data/content_repository.dart`):** Extracted `_checkQueuedOrSent(commitFuture, msgRef)` and caught `TimeoutException` on `commitFuture.timeout(contactSubmitTimeout)` (default `15 s`) in `FirestoreRepository.submitContact`. When `_waitForPendingWrite(msgRef)` (local `Source.cache` metadata only — zero extra Firestore reads/writes) confirms `hasPendingWrites`, `submitContact` returns `ContactSubmitResult.queuedOffline(msgId: msgRef.id, pendingCommit: commitFuture)` (or `ContactSubmitResult.sent` if the commit wins the race). When no local pending write is observed, `submitContact` calls `commitFuture.ignore()` to prevent late unobserved rejections from leaking as fatal Sentry errors before rethrowing `TimeoutException`.
  2. **Queue & UI reuse (`lib/state/providers.dart`, `lib/ui/pages/contact_page.dart`):** Reused `ContactQueueNotifier._queueOfflineSubmission` and `_observePendingCommit` so lie-fi queued writes persist `contact_pending_marker` (`msgId` + `timestamp` only, ADR-034), transition cleanly to `sent` or handled/scrubbed `failed` (with rate-limiter recording and draft preservation), and display everyday-Arabic `contactQueuedOffline` feedback (`Key('contactQueuedStatus')`) instead of red `sendTimeoutRetry`. Defensively ignored `result.pendingCommit` on stale-generation early returns in `ContactQueueNotifier`. Preserved the 60-second client cooldown, draft retention, and `sendTimeoutRetry` banner for genuine unqueued timeouts, with zero changes to Firestore batch structure or `firestore.rules`.
- **Consequences:** Slow/lie-fi contact submissions unify with the offline pending-write queue, eliminating orphaned commit future rejections and premature red timeout errors while staying at zero extra Spark reads/writes. Covered by `test/contact_offline_queue_test.dart`.

## ADR-182 — Phase 13 PR-13.4b: Inline Location Actions, Empty Card Suppression, Connectivity-Aware Map Guard, and Live Retry Banner (`stitch/contact-inline-actions-map-guard-jm1-f5260c18-1033-4ea7-89aa-d63b618f6ad6`)

- **Context:** On `/contact`, the Address and Transport card instructed visitors to use the Directions button (`assets/seed/seed.json`), yet rendered no action buttons and buried `ChurchMap` below the 9-field `ContactForm` on mobile viewports (`< 900px`). In addition, `_InfoColumn` still rendered empty Phone numbers and Follow us cards when configured lists/URLs were empty, `ChurchMap` mounted the web Google Maps iframe over its fallback without watching `connectivityProvider`, `MapInteractionGuard` wrapped the map in `MouseRegion(onExit: ...)` which relocked desktop pointer interaction when hovering into the iframe, and `_ContactFormState._waitForThrottleRetry()` waited silently on `Sending…` for 11 seconds on `permission-denied` without showing `contactStatusBanner`.
- **Decision:**
  1. **Inline location actions (`lib/ui/pages/contact_page.dart`, `lib/core/l10n.dart`):** Added `Directions (GPS)` (`FilledButton.icon` using `mapsDirectionsUrl`), `Open in Google Maps` (`OutlinedButton.icon` using `mapsSearchUrl`), and `Copy address` (`OutlinedButton.icon` using `copyTextWithFeedback` with localized `Copied` feedback) directly beneath the transport note inside `_InfoColumn`'s Address and Transport card, preserving the single-scroll mobile and side-by-side desktop (`>= 900px`) layouts.
  2. **Empty card suppression (`lib/ui/pages/contact_page.dart`):** Omitted the Phone numbers card when `s.phones` is empty and omitted the Follow us card when all social URLs (`whatsappChannel`, `whatsapp`, `facebook`, `youtube`, `instagram`) are empty.
  3. **Connectivity-aware `ChurchMap` (`lib/ui/widgets/map_embed.dart`):** Converted `ChurchMap` from `StatelessWidget` to `ConsumerWidget` watching `connectivityProvider` (`ref.watch(connectivityProvider).value ?? true`), rendering `_fallback(context)` directly when offline without invoking `mapView` or mounting the web iframe/`mapInteractShield`, while keeping the `mapView` injection parameter backward-compatible.
  4. **Desktop `MapInteractionGuard` fix (`lib/ui/widgets/map_embed.dart`):** Removed the `MouseRegion(onExit: ...)` relock wrapper so desktop visitors can pan/zoom inside the unlocked iframe, relying on `TapRegion.onTapOutside`, `mapLockScrollBtn`, and `resetToken` to relock.
  5. **Live `permission-denied` retry status (`lib/ui/pages/contact_page.dart`, `lib/core/l10n.dart`):** Added `_ContactStatusTone.retrying` and `contactRetryingIn` with a 1-second periodic countdown in `_waitForThrottleRetry()` so `contactStatusBanner` appears immediately when a `permission-denied` wait begins and updates on retry completion, while preserving honeypot, `ContactRateLimiter`, offline queue, and `ADR-034` error privacy.
- **Consequences:** Mobile visitors reach GPS directions, Google Maps, or clipboard copy immediately in the Address card; offline sessions show a clean map fallback without occluded iframes; desktop map panning no longer relocks on cursor movement; and throttled form retries give immediate localized countdown feedback. Covered by `test/preview_qa_fixes_test.dart`, `test/contact_offline_queue_test.dart`, and `test/accessibility_test.dart`.

## ADR-183 — Phase 13 PR-13.4c: Stage-Group and Today Filter Chips on EducationPage (`stitch/education-stage-today-filters-jm0-c9f2b0b5-cddd-46e8-aec6-889dde9a4640`)

- **Context:** `EducationPage` (`lib/ui/pages/education_page.dart`) was previously a stateless `ConsumerWidget` rendering all active meetings across all three audience groups in one unfiltered `Column`. On mobile viewports, visitors had to scroll past every Sunday school card to reach youth, graduate, or special meetings, or to find meetings held today in Cairo time — unlike `ActivitiesPage` (`lib/ui/pages/activities_page.dart`), which already placed `ChoiceChip` category filters directly below `PageIntro`.
- **Decision:**
  1. **Pure-Dart education filter helper (`lib/domain/education_filter.dart`):** Extracted `stageOrder`, `stageLabels`, `educationStageGroups`, `EducationFilterKeys`, `EducationSection`, `EducationFilterResult`, `meetingGroupOf`, `isMeetingCurrent`, `sortEducationMeetings`, and `filterEducationMeetings`. Active meetings are sorted by `stageOrder` (unknown stages last), `order`, then `start`, and partitioned by stage group. Available filter options include each non-empty stage group (`sundaySchool`, `youthGraduates`, `specialMeetings`) plus `today` when any active meeting matches Cairo `todayWeekday`. When fewer than two filter options exist, `showFilterBar` is `false`; if a live update removes all meetings for the selected filter, `activeFilter` falls back to `all`. Custom stages outside `stageOrder` stay under `otherStages` when `all` or `today` is active.
  2. **Stateful `ChoiceChip` filter bar (`lib/ui/pages/education_page.dart`):** Re-exported `stageOrder`, `stageLabels`, and `meetingGroupOf` from `education_page.dart` so `item_detail_page.dart` and existing imports stay unchanged. Converted `EducationPage` to a `ConsumerStatefulWidget` rendering a `Wrap` of `ChoiceChip` filters (`educationFilter-all`, `educationFilter-<key>`) directly below `PageIntro` when `showFilterBar` is true, matching `ActivitiesPage` styling and reusing existing `allCategories` and `today` strings from `lib/core/l10n.dart` (zero new l10n keys, zero extra Firestore reads).
  3. **Documentation & tests:** Updated `documentation/features/meetings.md` and `docs/memory-bank/06-features.md`, and added unit tests in `test/domain/education_filter_test.dart` and widget tests in `test/education_filter_widgets_test.dart` (chip taps, live fallback, hidden bar when `< 2` options, custom stages, Arabic RTL & English LTR, 320/400/1400 px viewports).
- **Consequences:** Visitors on `/church-education` can jump directly to Sunday school, youth & graduates, special meetings, or today's Cairo-time meetings in one tap with zero extra reads, zero schema/rules/seed changes, and negligible bundle impact. Covered by `test/domain/education_filter_test.dart` and `test/education_filter_widgets_test.dart`.

## ADR-184 — Phase 13 PR-13.4c: Address Card Action Guards, Localized Copy Failure Fallback, and Edge-Case Coverage (`stitch/contact-address-directions-copy-jm1-bdf8fae1-b921-4073-8a84-b8db6410dd9a`)

- **Context:** After `ADR-182` added inline `Directions (GPS)` (`addressDirectionsBtn`), `Open in Google Maps` (`addressOpenMapsBtn`), and `Copy address` (`addressCopyBtn`) actions to `_InfoColumn`'s Address `Card` in `lib/ui/pages/contact_page.dart`, the navigation buttons still rendered when `mapsQuery`, coordinates, and `addressAr` were all empty, whitespace-only addresses were not trimmed before guarding `Copy address`, and clipboard errors showed the raw address without a localized prefix.
- **Decision:**
  1. **Localized copy-failure fallback (`lib/core/l10n.dart`):** Added `addressCopyFailed` (`تعذّر نسخ العنوان: {a}` / `Could not copy the address: {a}`) next to `linkCopyFailed` for `copyTextWithFeedback`'s selectable SnackBar fallback.
  2. **Destination & empty-row guards (`lib/ui/pages/contact_page.dart`):** Added `_hasDestination` (matching `_hasDestination` in `lib/ui/pages/item_detail_page.dart`: `mapsQuery`, `lat` & `lng`, or `addressAr` non-empty) to guard `addressDirectionsBtn` and `addressOpenMapsBtn`, trimmed `context.pick(s.addressAr, s.addressEn)` before guarding `addressCopyBtn`, and omitted the `12 px` spacer and `Wrap` completely when neither destination nor address exists.
- **Consequences:** Empty or partial church settings never render broken map buttons or trailing spacers, clipboard failures present a clear localized selectable fallback SnackBar, and `320 px` / `200%` text-scale wrapping is verified in AR RTL and EN LTR. Covered by `test/contact_address_actions_test.dart`.

## ADR-185 — Phase 13 PR-13.5: Shared Bilingual Primitives for Sharing, Localized State, and BiDi Isolation (`stitch/shared-bilingual-primitives-bidi-jm0-4dc9969b-5b87-4467-a953-f2eb057ff9c0`)

- **Context:** English visitors sharing readings, daily verses, copied passages, next-mass cards, or mass-schedule fallback links produced parameter-free URLs that `resolveLangSync` treated as Arabic RTL; contact form status banners, assistant error/blocked chat bubbles, and native update error banners cached pre-translated `context.tr` strings that froze in the previous language after a locale toggle; reminder swipe-delete backgrounds used hardcoded `Alignment.centerRight` (hiding the delete icon under the card in Arabic RTL); and phone call chips on public services and item detail pages interpolated raw phone strings without LTR BiDi isolation.
- **Decision:**
  1. **Language-aware share URL primitives (`lib/domain/share.dart`, `lib/ui/pages/readings_page.dart`, `lib/ui/widgets/cards.dart`, `lib/ui/pages/mass_schedule_page.dart`):** Added an optional `bool english = false` parameter to `canonicalShareUrl`, `whatsappShareUri`, `formatVerseShareText`, and `formatPassageShareText`. When `english` is `true`, `canonicalShareUrl` merges `lang=en` into URI query parameters while preserving existing parameters such as `tab=katameros` or `tab=verse`; Arabic shares remain canonical and parameter-free. Wired `english: !isAr` / `!context.isAr` across all readings share/copy actions, `NextMassCard`, and `MassSchedulePage`'s fallback WhatsApp share.
  2. **Reusable deferred-translation `LocalizedMessage` primitive (`lib/core/l10n.dart`, `lib/ui/pages/contact_page.dart`, `lib/ui/pages/assistant_page.dart`, `lib/ui/widgets/update_banner_io.dart`):** Added immutable `LocalizedMessage(key, {args, numericArgs})` in `lib/core/l10n.dart`, resolving keys through `BuildContext.tr` (so deferred chunk tables registered via `registerStrings` remain lazy with zero `main.dart.js` leaks) and localizing `numericArgs` digits at build time. Replaced cached translated status/error strings in `_ContactFormState` (alongside `_statusSummary` for booking confirmations), `_Msg` in `AssistantPage`, and `_UpdateSheetState` in `update_banner_io.dart`.
  3. **Shared LTR BiDi isolation & RTL swipe alignment (`lib/core/l10n.dart`, `lib/ui/pages/public_services_page.dart`, `lib/ui/pages/item_detail_page.dart`, `lib/ui/widgets/reminder_sheet.dart`):** Added `ltrIsolate(String)` wrapping non-empty inline LTR tokens in `\u2066…\u2069` and applied it to facility and item detail call chip labels and semantics (keeping raw phone strings for `tel:` launches). Replaced `Alignment.centerRight` with `AlignmentDirectional.centerEnd` on `MyRemindersSection`'s `Dismissible.background`.
- **Consequences:** English shares open in English LTR while Arabic links stay canonical and parameter-free; toggling language immediately re-renders visible contact, assistant, and update banners with localized digits; RTL reminder swipes expose the delete icon on the uncovered edge; and phone numbers inside Arabic call chips preserve leading `+` and digit order. Covered by `test/bilingual_primitives_test.dart`.

## ADR-186 — Phase 13 PR-13.5: Warm Arabic Copy and Localized Unit Labels (`stitch/adr-186-warm-arabic-copy-localized-units-jm1-dfe49c92-c2f4-4b99-bb7c-966e876f1ae4`)

- **Context:** After PR #335 replaced generic assistant errors in `lib/ui/pages/assistant_page.dart`, six files still surfaced cold technical Arabic or hardcoded English labels to Arabic visitors: database-style shared strings (`noItems`, `loadError`) and MSA/Egyptian register mismatch (`contactQueuedFailed`) in `lib/core/l10n.dart`, server/sync jargon (`notificationsUnsubscribeFailed`, `notificationsSyncFailed`) in `lib/ui/pages/notifications_page.dart`, hardcoded English `v` and `MB` strings in `lib/ui/widgets/install_banner.dart`, `lib/ui/widgets/update_banner_io.dart`, and `lib/ui/widgets/apk_install_guide.dart`, and a hardcoded `'YYYY-MM-DD'` hint with unconditional `TextDirection.ltr` on the booking date field in `lib/ui/pages/contact_page.dart`.
- **Decision:**
  1. **Shared localization table (`lib/core/l10n.dart`):** Replaced `noItems` (`لا يوجد محتوى هنا حاليًا`) and `loadError` (`تعذّر تحميل المحتوى الآن`) with plain Arabic, rewrote `contactQueuedFailed` in the same Egyptian Arabic register as `contactQueuedOffline` and `contactUnverifiedPrevious` (`مقدرناش نبعت رسالتك المحفوظة لما النت رجع — راجعها وجرّب تبعتها تاني`), and added shared keys `versionLabel` (`إصدار {v}` / `v{v}`), `sizeMb` (`{mb} م.ب` / `{mb} MB`), and `preferredDateHint` (`اختر التاريخ` / `YYYY-MM-DD`).
  2. **Notification error copy (`lib/ui/pages/notifications_page.dart`):** Rewrote `notificationsUnsubscribeFailed` and `notificationsSyncFailed` in plain Arabic describing automatic retry without `على الخادم`, `مع الخادم`, or `مزامنة`.
  3. **Localized units & date hint (`lib/ui/widgets/install_banner.dart`, `lib/ui/widgets/update_banner_io.dart`, `lib/ui/widgets/apk_install_guide.dart`, `lib/ui/pages/contact_page.dart`):** Formatted APK version and MB sizes with `versionLabel` and `sizeMb` while preserving empty/zero omission guards and wrapping `UpdateSheet`'s progress text in `Flexible` to avoid narrow/scaled overflow; replaced `'YYYY-MM-DD'` in `ContactForm` with `context.tr('preferredDateHint')` and applied `TextDirection.ltr` only when `_date.text.isNotEmpty`.
- **Consequences:** Arabic visitors see consistent, warm copy and localized `إصدار` / `م.ب` / `اختر التاريخ` labels with zero English leakage, while English strings, stored `YYYY-MM-DD` booking values, deferred chunk isolation, and Firestore rules stay unchanged. Covered by `test/contact_offline_queue_test.dart`, `test/deferred_action_test.dart`, `test/notifications_page_widget_test.dart`, `test/install_banner_widget_test.dart`, `test/app_update_test.dart`, `test/app_updater_service_test.dart`, and `test/contact_page_test.dart`.

## ADR-187 — Phase 13 PR-13.5: Add `linkUrl` to All `Semantics(link: true)` Link Widgets (`stitch/add-semantics-link-url-jm0-344b7e31-6c7f-4da6-84a4-b1d46aa3b319`)

- **Context:** `lib/main.dart` activates the Flutter Web semantics tree at startup via `ensureWebSemantics()`. Three public widgets set `Semantics(link: true)` without `linkUrl`: `AppShell` (`lib/ui/widgets/app_shell.dart`), `DetailsLink` (`lib/ui/widgets/cards.dart`), and `_RelatedLink` (`lib/ui/pages/item_detail_page.dart`). As a result, Flutter Web emitted `<a>` elements without an `href` attribute across public routes (`/`, `/church-education`, `/about`, and item detail pages), dropping mobile `/` Lighthouse SEO from the `100` target to `92`.
- **Decision:**
  1. **`AppShell` logo home link (`lib/ui/widgets/app_shell.dart`):** Added `linkUrl: Uri.parse('/')` to the `Semantics(link: true)` wrapping `SealTab` (`sealTabHome`), keeping `onTap: _goHome`, `label`, and `excludeSemantics: true` unchanged.
  2. **`DetailsLink` (`lib/ui/widgets/cards.dart`):** Added `linkUrl: Uri.tryParse(path)` to `Semantics(link: true)` so every detail link across Home, About, Education, Activities, Public Services, and milestone cards emits a crawlable `href` while safely handling unvalidated strings.
  3. **`_RelatedLink` (`lib/ui/pages/item_detail_page.dart`):** Computed `final route = detailPathFor(kind, id);` once in `_RelatedLink.build`, passed `linkUrl: Uri.parse(route)` to `Semantics(link: true)`, and kept `context.go(route)` in `open()`.
  4. **Regression tests (`test/accessibility_test.dart`):** Added widget tests in `screen-reader semantics & touch targets` verifying that every `Semantics(link: true)` widget and rendered `SemanticsNode` on `/`, `/church-education`, and `/church-education/angels` exposes a non-null `linkUrl` matching its route while preserving GoRouter navigation.
- **Consequences:** Flutter Web now emits crawlable `<a href="...">` anchors for every semantic link on public routes without altering visual layout, RTL/LTR behavior, or in-app GoRouter navigation, and with zero Firestore or deferred-bundle impact. Covered by `test/accessibility_test.dart`.

## ADR-192 — Phase 13: Manifest-Driven Forced Updates with Auto-Opened Blocking Sheet (`stitch/fix-manifest-driven-forced-updates-jm0-145cd0ac-77a5-421d-977f-5065c7187c08`)

- **Context:** Outdated Android clients (e.g. `1.0.6+7` after `minSupportedBuild: 8` went live, Sentry `CHURCH-PORTAL-11`) continued running and hit `[cloud_firestore/permission-denied]` errors for three reasons: (1) `updateDecisionProvider` (`lib/state/providers.dart`), `PlatformAppUpdater.checkForUpdate` (`lib/data/app_updater_io.dart`), and `decideUpdate` (`lib/domain/app_update.dart`) short-circuited or required `manifest.build == settings/features.installApkBuild`, suppressing all prompts whenever `installApkBuild` drifted from `/app/android/version.json`; (2) `UpdateBanner` (`lib/ui/widgets/update_banner_io.dart`) only opened `UpdateSheet` on a manual tap of `updateNowButton` instead of auto-presenting it for forced updates; and (3) `AppShell` (`lib/ui/widgets/app_shell.dart`) unmounted `UpdateBanner` inside the `focusMode` gate.
- **Decision:**
  1. **Manifest as single source of truth (`lib/domain/app_update.dart`, `lib/data/app_updater.dart`, `lib/data/app_updater_io.dart`, `lib/data/app_updater_stub.dart`, `lib/state/providers.dart`):** Removed the `installApkBuild <= currentBuild` short-circuits in `updateDecisionProvider` and `PlatformAppUpdater.checkForUpdate`, and updated `decideUpdate` to evaluate `manifest.build > currentBuild` and `currentBuild < manifest.minSupportedBuild` directly from `/app/android/version.json` (retaining optional `installApkBuild` parameters for call-site compatibility and keeping `settings/features.installApkBuild` untouched for web install banner settings and Firestore rules). Preserved the 8-second `manifestTimeout`, silent fallback to `UpdateDecision.none`, `kIsWeb` exclusion, and optional-update dismissal via `SharedPreferences`.
  2. **Auto-opened, deduplicated forced `UpdateSheet` (`lib/ui/widgets/update_banner_io.dart`, `lib/ui/widgets/update_banner_stub.dart`):** Added `hideBanner` (default `false`) to `UpdateBanner` and `_activeForcedSheetBuild` tracking in `_UpdateBannerState` so whenever `decision.hasUpdate && decision.isForced`, `UpdateBanner` automatically schedules and opens the existing non-dismissible `UpdateSheet` (`isDismissible: false`, `enableDrag: false`, `PopScope(canPop: false)`) without stacking duplicate modal routes across rebuilds. Optional updates remain banner-only and dismissible.
  3. **Focus-mode independence (`lib/ui/widgets/app_shell.dart`):** Moved `if (!kIsWeb) UpdateBanner(hideBanner: focusMode)` directly outside the `focusMode` `AnimatedSize` gate so `focusMode` hides only the banner strip while keeping forced-update modal enforcement active.
- **Consequences:** Publishing `/app/android/version.json` via `.github/workflows/android.yml` activates optional and forced Android updates immediately with zero manual Firestore edits; outdated Android clients automatically present the non-dismissible `UpdateSheet` on launch even in focus mode, with zero web bundle growth or Firestore rule changes. Covered by `test/app_update_test.dart`, `test/app_updater_service_test.dart`, and `test/app_shell_test.dart`.

