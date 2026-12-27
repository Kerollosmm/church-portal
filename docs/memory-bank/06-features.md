# 06 — Features & business rules

All public pages live under `lib/ui/pages/`, are wrapped by `AppShell` + `FeatureGate` (see `03-architecture.md`) and
render with `PageBody` (+ `Footer`). Content comes from Riverpod providers (hidden items already removed, sorted by
`order`).

## Public pages

### `/` Home — `home_page.dart` `HomePage`
- **Hero** (`_Hero`, always first, branch `design/coptic-identity`): parchment ground; start column = kicker
  «كنيسة قبطية أرثوذكسية», title (`heroTitleAr/En` or the church name, display face), place line (`heroSubtitleAr/En`
  or, when `settings/features.heroShowAddress` is on, the address), verse (no panel since PR #22) with a gold start rule, CTAs **Mass times** (primary) + **Daily readings** (outlined, `heroReadingsButton`, routes to `/readings/<liturgicalIso>` via `liturgicalDayProvider`) + **About the church** (outlined; Contact
  if About is off) — each only if its route is enabled; shows `ErrorState` with retry (`Key('heroError')`) when `settingsProvider` fails. End column = the **arcade**: the first two `saints` in
  gold-leaf `ArchFrame`s (the admin `heroImageUrl` takes the large arch), tapping opens the saint page; no image /
  saints or images off → arches hold the drawn Coptic cross. A plaster "ledge" closes the hero.
- **Featured pages** (`_FeaturedPages`, key `home-featuredPages`): placed in the discovery zone before the first of
  `milestones`/`directory`/`map`, ahead of `_PatronsTeaser`. Displays a `SectionTitle` with `'featuredPagesTitle'`
  («صفحات مميزة» / "Featured pages"). When `pages.length == 1`, renders centered in `ConstrainedBox(maxWidth: 560)`;
  when `pages.length > 1`, uses `ResponsiveGrid` of `CustomPageCard`s for all visible usable pages with `featured: true`,
  sorted by `order` ascending, then `updatedAt` descending (newest first, non-null before null), then original index on ties,
  with duplicate slugs deduplicated via `featuredPages` (`lib/domain/custom_content.dart`; returns `SizedBox.shrink()` when empty,
  when `Sections.customPages` is on). `ViewportVisibility` and `_RevealState` in `golden.dart` ignore 0-height unhydrated children
  and listen to `SizeChangedLayoutNotification` via `SizeChangedLayoutNotifier`, ensuring dynamically loaded async lists reveal
  to `opacity: 1` without requiring extra scroll. `_RevealState.viewportLead` is `20` (instead of `-40`), preventing blank
  viewport gaps above revealed sections.
- **Patrons teaser** (`_PatronsTeaser`, key `home-patrons`): placed before the first of milestones/directory/map
  (directly after `_FeaturedPages`). Two saint cards (small arch, name, 3 lines of the life, «التفاصيل»), hidden when `saints` or `/about` is off.
- Then the **home blocks** in `features.visibleHomeBlocks` order (admin-reorderable/hideable):
  | Block | Widget | Needs section |
  |---|---|---|
  | `banner` | `_AnnouncementBanner` (admin text + optional "Learn more"; an in-app link to a switched-off section is dropped) | `bannerEnabled` + text |
  | `alerts` | `AlertBanner` (2 highest, "show all N" toggle; an in-app link to a switched-off section shows no "Learn more", BUG-09) | alerts |
  | `nextMass` | `NextMassCard` | schedule |
  | `quickContacts` | `_QuickContacts` (first 3 phones, call + WhatsApp for mobiles) | contactInfo |
  | `milestones` | "Our story" `MilestoneCard` grid (`lib/ui/widgets/milestone_card.dart`, shared with `/about`, ADR-052; icon by `icon`, year in local digits) | milestones |
  | `directory` | `DirectoryCard` grid from `_directory` (readings, mass, education, activities, services, about, contact) + non-empty `customSections` (`publicNonEmptyCategories`) + "Ask the church" when visible; cards for disabled routes are skipped | — |
  | `map` | `ChurchMap` (iframe + Open in Maps + Directions; protected by `MapInteractionGuard` click-to-interact shield with `IgnorePointer`, `touch-action: pan-y`, and `TapRegion` relock on web, ADR-133) | contactInfo |
  On wide screens (≥ 900 px) adjacent `nextMass` + `quickContacts` share a row.

- **Hero ribbon (PR #22, ADR-032; unboxed editorial pass in ADR-239):** under the hero title, an unboxed editorial `TitleRibbon` (key `heroRibbon`) over `TextScrim` shows the admin's `heroSubtitleAr/En` when set; otherwise the church address only when `settings/features.heroShowAddress` is on (default **off**). The address always shows on `/contact`, in the footer and on the map. `HeroMotionToggle` renders as a labeled frosted pill (`إيقاف الحركة` / `تشغيل الحركة`) on the Home hero only (`motion: false` on secondary `PageHeader`s).
- **Verse of the day (PR #16, ADR-024; moved into the hero in PR #17; `#115`):** `HeroVerse` (`home_page.dart`) is the hero's
  verse, set straight on the hero with **no panel** since PR #22 (ADR-032): `«verse»` (flush guillemets with no inner spaces in Arabic RTL) in Ruqaa 20/24 px on `ink`,
  centred, line height 1.8, reference in `goldText` 13 px bold (the old fixed-verse typography), on a soft radial
  `TextScrim` at `ThemePalette.verseScrimAlpha` (0.88) like the title's glow, each line a `HaloText` (a 2.5 px
  outline of the scene colour under the glyphs + soft shadows, like the title's halo) so the ground beside every
  stroke stays ≥ the 0.88 scrim even where the radial glow fades at wide line ends; keys `heroVerse` (the scrim),
  `dailyVerseText`, `dailyVerseRef` (the `HaloText`s)). Daily mode = entry
  (Cairo day of year − 1) of `assets/verses/daily_verses.json` (366 Van Dyck verses + their World English Bible British
  Edition text since ADR-047, both public domain; the English site shows `“textEn”` LTR with the English reference, a
  verse without English shows the Arabic with the Arabic reference), changing at Cairo
  midnight; fixed mode = the admin's verse. Hidden when `Sections.dailyVerse` is off or until the first
  `settings/features` value arrives (`featuresReadyProvider`); while `dailyVersesProvider` (deferred behind `ContentReady.whenIdle` on web via `dailyVersesIdleGateProvider`, `ADR-126`) or `seasonsProvider` is settling, `HeroVerse` holds `HeroVerse._loadingSlot` (`Key('heroVerseLoading')`, height `88`), keeping hero CTAs stable while pending and matching typical ~2-line verses (post-load CTA stability is not guaranteed when a long multi-line verse exceeds `88 px` on narrow screens or when an error/empty state collapses to `SizedBox.shrink()`; keeping CTAs strictly fixed afterward would require a separate layout change in `HeroVerse`). The separate card under the
  hero is gone (the verse is shown once); `settings/church.verseAr/En` are no longer shown publicly.
- **Occasion themes (PR #17, ADR-025):** the whole site (scene, panels, cards, text, buttons, tabs, titles, the
  next-mass bar and chips, footer) follows the theme in force — see `03-architecture.md` → Theming. Holy Week is a
  dark scene (black wash, dark panels, light text, ashen-silver accent with dark text, crimson accent word, art in
  dim greyscale); the Resurrection is festive (Easter red, bright gold, luminous ivory).
- **Occasion sub-themes (PR #37, ADR-043):** Holy Week = black cloth / charcoal / ashen silver with deep crimson (no
  gold, no violet); fasts = ash / stone with deep oxblood (was violet); legacy `purple` reads as oxblood and is hidden
  from the pickers. Every widget takes its colours from the palette and its scene accents (`context.pal.bar`,
  `ornament`, `notice`, `alert`…), and the Material scheme is filled from the palette, so nothing falls back to
  Material violet. **The theme follows the active church season** (`occasions.followSeason`, default on; per-key map
  `occasions.seasonThemes`, revivals / summer = no theme): admin range > active season > Easter dates > selected
  theme. A Holy Week season document turns the site dark from its start to its end even off the computed Easter
  dates; until the seasons list loads, the applied season preset decides (first paint already dark).
- **Hero video (ADR-068 / ADR-128):** desktop web (width >= 600, not Android/iOS) plays the **bundled cloud clip** only
  (muted, looping, no controls) over its poster, painted onto `<canvas class="hk-video">` from an off-DOM
  `<video>` (~30 fps, `hero_video_web.dart`) so the first post-splash video frame never hijacks Desktop LCP (`ADR-128`). Phones, the Android/iOS app, and mobile browsers do not build the
  video widget, so the mp4 is not downloaded; they show the existing poster (`hero_poster_tall.webp` below 600 px,
  `hero_poster.webp` otherwise). The painting shows when video is not allowed and there is no poster (page headers).
  Never for reduced motion (`disableAnimations`, web `prefers-reduced-motion`, or off-web `accessibleNavigation` — ADR-084 keeps desktop web motion active when `ensureSemantics()` sets `accessibleNavigation`), data saver,
  `heroMotion` off or under `flutter test`. The YouTube hero video library of PR #17 (ADR-026) was **removed in PR #25
  (ADR-036, owner request 4 Nov 2026)**; a `heroVideos` map already stored in `settings/features` is ignored.
- **Hero ambient motion on web (ADR-037, PR #29; phones ADR-068; canvas haze ADR-128):** the haze drift and light-ray shimmer look exactly as before but
  run in one DOM platform view (`HeroAmbientLayer` in `hero_ambient_web.dart`, rendering the 3-tile `clouds.webp` strip on `<canvas class="hk-haze">` animated with CSS `transform` instead of CSS `background-image` divs, so no late HTML image steals LCP) on desktop web instead of a per-frame Flutter repaint; see `documentation/features/performance-pagespeed.md`.
  On mobile platforms (Android, iOS) and viewports (< 600 px), ambient tickers, Ken Burns, haze, and the DOM layer are off (`heroAmbientLoopAllowed() == false`, `INV-PERF-01`, ADR-062, ADR-064, ADR-068). Below 600 px the blurred rays are omitted and the home hero is the static poster in a `RepaintBoundary`. The clock also stops when the app is paused.
  Similarly, continuous tickers in `_PulseDot` (1100 ms) and `SkeletonBox` (900 ms) are silenced on mobile, and `Reveal` renders child immediately without `saveLayer` opacity overhead. On web (all widths), `HeroStage`, `_PulseDot`, `SkeletonBox`, and `BootSafeSpinner` (`FeatureGate` / `DeferredLoader`) also stay static behind `#splash` until `ContentReady.whenSignalled` / `ContentReady.whenIdle` completes (`ADR-129`).
- **Liturgical web loading screen (ADR-044, PR #35; replaces the ADR-037 static hero copy):** `web/index.html` shows,
  on the cream `#FBF3E4` ground (= `manifest.json` `background_color`), the parish seal (`assets/assets/branding/seal.png`,
  the same 27,287 B / 26.6 KiB `384x384` file the app's `ChurchSeal` loads, 104 px, decorative `alt=""`) with a slow scale pulse, the church
  name in Lalezar maroon `#6E1C1C` (28 / 36 / 42 px), and a 220×4 px gold track with a shimmer bar. `Lalezar-Regular.ttf` is fetched once by an inline script in `web/index.html` (`FontFace` for `#splash h1` + one-shot `window.fetch` cache handoff to CanvasKit, eliminating duplicate Font-vs-Fetch `.ttf` transfers while `#splash` body uses `system-ui`, ADR-128). Pulse and shimmer animate only
  `transform`, the fade `opacity` (composited; `test/pagespeed_test.dart` bans `left` / `filter` / `width` in keyframes). A visually hidden
  `role="status"` «جارٍ التحميل…» keeps the loading announcement; the failure path (30 s / script error) replaces the
  track with the reload message. `web/index.html` preloads `firebase-app.js` and `firebase-firestore-pipelines.js` with `fetchpriority="low"` (dropping unused `firebase-auth.js` and `firebase-app-check.js` `modulepreload` tags), sets `fetchpriority="high"` on `flutter_bootstrap.js`, and keeps the hidden `display:none` `hero_poster.webp` `<img>` without `fetchpriority="high"` (ADR-103 / ADR-122). The hero posters stay preloaded so the Flutter hero paints
  from cache. It stays over the app until `app-content-ready` (ADR-038; ≤ 9 s after Flutter's first frame), then fades
  out in 0.6 s and is removed. On desktop web the hero video and CSS ambient layer start once the page is idle (`ContentReady.whenIdle`). Phones never start them (ADR-068).
  The screen is static HTML, so it is always cream / maroon whatever the occasion theme (open question for the owner:
  Holy Week goes cream → charcoal when the app appears).

### Today layer on every page and Home (PR #31, ADR-039 / ADR-040; PR #35, ADR-044)

- **Top utility bar & Coptic date** (`TopUtilityBar`, alias `CopticDateStrip`, key `copticDateStrip`; above the
  `AppBar`, inside the shell's `PreferredSize`): 32 px at 100 % text (grows to 44 px at ≥ 160 %, text capped at
  1.6× — `TopUtilityBar.heightFor`), on the palette's title band (`barGradient` bar → barDeep, text `onBar`, icon
  `onBarAccent`, bottom line `barEdge` or `ornamentLine`; ADR-043 roles — maroon on Golden hour, charcoal with a crimson
  edge on Holy Week). The liturgical day in Coptic, «الأربعاء ٢٥ بابه ١٧٤٣ ش»; after the day's start (18:00 by
  default, or sunset at the church) «ليلة الخميس ٢٦ بابه ١٧٤٣ ش». `copticStrip`: every page / Home only / off. No
  time-zone label anywhere. The date takes all the width the badge leaves. **Holy Week (ADR-051):** the day's name
  replaces the weekday, computed from `orthodoxEaster` (`holyWeekDayName`): «أحد الشعانين»، «اثنين / ثلاثاء / أربعاء
  البصخة»، «خميس العهد»، «الجمعة العظيمة»، «سبت النور»; after the rollover «ليلة الجمعة العظيمة ٢٢ برموده ١٧٤٣ ش» /
  "Eve of Good Friday 22 Baramouda 1743 AM".
- **Top bar live badge** (`_LiveBadge`, key `topBarLiveBadge`): while `liveOn(now)`, a pill (≤ 150 px, ellipsis) in the
  theme's `live` / `onLive` colours with a 7 px pulsing dot and the admin's live label for the page language
  (`liveLabelFor`: `liveLabelAr` on Arabic pages, `liveLabelEn` on English ones — never the other language, ADR-051)
  or «مباشر» / "Live"; tap,
  keyboard (focusable `InkWell`, Enter / Space) and screen readers (button «مباشر — شاهد البث» with a tap action) open
  the stream (`openUrl(liveUrl)`, the banner's behaviour). **Owner decision (5 Nov):** on **Home** (`/`) only the red
  banner shows — the badge hides while the banner shows (`TodaySettings.liveBadgeOn(now, location)`, switch
  `liveBadgeHideOnHome`, default on; off = Home shows both). Every other page shows the badge. The bar also appears
  with only the badge when `copticStrip` hides the date on that page, and disappears on Home when the date is off and
  the badge is hidden.
- **AppShell**: the bar is no longer in the body column. The status-bar inset above it takes `pal.bar` (status-bar
  icons from `statusBarStyleOn(pal.bar)` — light on the dark band); the hanging
  seal tab moves down by the bar's height. The shell watches the clock through `select` (rebuilds only when the bar
  appears / disappears). +0 reads, +0 listeners.
- **Live banner** (`LiveStreamBanner`): red bar under the AppBar on every page while `liveEnabled` + an http(s)
  `liveUrl` and before `liveEndsAt`; pulsing dot (static under reduced motion); «شاهد البث» pill; tap opens the stream.
  On Home it is the only live indicator (ADR-044 owner decision, above).
- **Top event card** (`TopEventCard`, first on Home): «حدث اليوم» = an admin church event (`dayEvents`) covering today
  and not ended (on the eve: the next liturgical day's event) with times, speaker, topic, note, link; else
  «عيد اليوم» / «تذكار اليوم» from `/data/today.json` (Katameros) for the liturgical day (whose «اقرأ القراءات» button `readKatamerosButton` routes to `/readings/<liturgicalIso>` matching `liturgicalDayProvider.date` — advancing to tomorrow after the evening rollover — `PR 7B` / `ADR-107`; Katameros attribution stays solely as small muted secondary text on `/readings` itself, `ADR-240`); else the computed
  feast list; nothing on an ordinary day without data. It renders only once the **stored** `settings/features` has
  arrived, never on the bundled seed copy (`featuresLiveProvider`, ADR-046: no cold-load flash). `topEvent` off hides it; `commemoration` off = church events (and programme services while `topEventServices` is on) only.
  **ADR-045:** between the church event and Katameros, today's / tonight's programme service (the first not-ended
  occurrence of an active season with a speaker or topic) — «الليلة في الكنيسة» / «اليوم في الكنيسة», time, speaker,
  topic, choir, venue / audience and its labelled PDF button (`topEventServices`, default on; reads the liturgies /
  seasons only while Home shows the next-service card). A church event's PDF (`attachmentUrl`) has its own button
  with its label.
- **Verse of the day** rotates on the liturgical day (changes at the day's start, not midnight).
- **Next service card**: a service starting after the day's start is labelled «الليلة • ليلة الخميس». Every service
  of an **active** season counts whatever its type, additive revivals included (ADR-045); the title is «الصلاة
  القادمة» during a replacing season or when the service shown is not a mass. «يُقام الآن» keeps the programme
  (speaker, topic, choir, PDF) and, since ADR-049, names every other service running at that moment in another hall
  («وفي نفس الوقت: القاعة السفلية (شباب)، مبنى الخدمات (أطفال)» — `NextMassResult.runningNow` / `alsoRunning`).
  An overnight service (end ≤ start: Easter night 22:30–03:30, Kiahk 21:00–05:30) stays «يُقام الآن» after midnight
  as the previous day's record; parallel services compare across midnight (`occurrencesAround`, adjacent days in
  `parallelServices`). The /mass-schedule seasonal switch uses `pal.switchOnTrack/OnThumb/OffTrack/OffThumb`
  (≥ 3:1 on every theme, ADR-049).
- **Seed templates (ADR-045, widened ADR-050):** any `sample: true` seasonal service, undated or dated, is hidden in a
  season that has any real (non-sample) service; any undated service gives way on a day with a dated real service of
  its season (replacing: any; additive: overlapping). A seasonal sample also gives way to a real seasonal service of
  ANY active season held at the same time, never supersedes a real regular service, and sorts after a real service at
  the same start. All-sample seasons (the seed) are unchanged. Since ADR-053 the season lists (`seasonalSchedule` /
  `liturgyInSeason`, read by /mass-schedule and the prompt's weekly "Holy seasons") apply the cross-season rule too:
  a sample is left out on a day a real service of another active season overlaps it (dated: its day; undated: every
  day of its weekday in the window). /mass-schedule's additive view passes all seasons as `context`.
- **Season lists polish (ADR-054):** an undated sample still listed but hidden on some day by another active season's
  real service names that day: «لا يُقام ٢٣ يونيو» / "Not held 23 Jun" pill on its /mass-schedule card (seasonal and
  additive views) and "(not on 2027-06-23: replaced by <name>)" in the prompt's weekly list
  (`seasonListExceptions`, past days skipped). `seasonalSchedule(..., now:)` drops seasons that ended before today
  (/mass-schedule seasonal view, prompt). The card's day label uses Arabic counts (`context.inDays`: «غدًا»، «بعد
  يومين»، «بعد ٣ أيام»، «بعد ١١ يومًا»). The next card's parallel lines skip a service already in the «يُقام الآن» box
  (`shownInNowBox`). The active-season chip wraps with balanced lines (`Pill(balanced: true)` / `BalancedText`).
  Preset apply dialog: alert box when the season replaces the weekly schedule for more than 3 days
  (`presetReplaceDays`, `presetReplaceLongWarn`); stored defaults unchanged.
- **Seasonal empty state (ADR-055):** with the seasonal switch on and no season in effect now, /mass-schedule shows
  «لا توجد مواسم حالية» / "No current seasons" and, when an enabled season starts later (`nextUpcomingSeason`), a
  second line «الموسم القادم: صوم الميلاد — يبدأ ٢٥ نوفمبر» / "Next season: Nativity Fast — starts 25 Nov" (year added
  when it starts in another year). Upcoming seasons with services stay listed below it. Fixed i18n strings
  (`noCurrentSeasons`, `nextSeasonLine`), not admin fields. +0 reads.
- **Draft / scheduled upcoming seasons (ADR-097, #142):** `isSeasonAnnounced(Season s, DateTime now)` returns `false` when `!s.active`; for a future active season (`now < startsAt`), returns `s.announceUpcoming && (s.announceFrom == null || !now.isBefore(s.announceFrom!))`; once `startsAt` is reached (and before `seasonEndedBeforeToday`), always returns `true` so an active season still goes live automatically on `startsAt` even if `announceUpcoming == false`. Applied in `nextUpcomingSeason`, `seasonalSchedule(..., now:)` (both list & cross-season `context`), `occurrencesForDay`, `effectiveLiturgiesForDay`, `regularSupersededOn`, `occurrencesAround`, `computeNextMass`, `seasonListExceptions`, `programmeServiceAt`, `computeLiturgyOccurrences`, `site_search.dart` (`SearchPage` passes `now`), `assistant_context.dart` (including `_todayAndTomorrow` and the empty full-override season loop), and `tool/push_daily.js` (`runDailySeasons` skips pre-season alerts `daysRemaining > 0` when `announceUpcoming === false` or `now < announceFrom`, while still firing `daysRemaining === 0` on `startsAt`). Admin `ScheduleDatePreviewSheet` passes `includeUnannounced: true` so drafts stay previewable with the «غير مُعلَن للزوار بعد» chip.
- **Visitor-faithful date & time preview (ADR-142):** `lib/domain/schedule_snapshot.dart` exposes the pure `ScheduleSource` parameter object (`liturgies`, `seasons`, `opts`, `includeUnannounced`) plus `resolveNextMassPresentation(ScheduleSource, {required DateTime now})` and `resolveDayScheduleSnapshot(ScheduleSource, {required tz.TZDateTime day, required DateTime simInstant, Iterable<Season>? storedSeasons})`. Both `NextMassCard` and the admin `/admin` → «معاينة الجدول في تاريخ» sheet call the same resolver for «يُقام الآن»/«التالي», parallel halls (`nowParallel`, `nextParallelSameTime`, `nextParallelThen`), overnight carryover (`ongoingFromPreviousDay`), superseded regular services (`supersededRegular`) and announcement badges (`announcedBySeasonId`, judged at `simInstant`, never at real now). Intentionally, `NextMassCard` uses `includeUnannounced: false` for live visitors, whereas `ScheduleDatePreviewSheet` passes `includeUnannounced: true` (and supports the «شغّل المواسم غير المفعّلة أيضاً» switch) so admins can still inspect draft/unannounced seasons alongside their «غير مُعلَن للزوار بعد» badge. The sheet seeds `simInstant` from `now`/a 12-hour «الوقت» picker + quick chips (06:00/08:00/18:00/23:30), applies `FeatureSettings.effectiveAt(simInstant)` so a staged preset's pills (theme/meetings/hero motion) follow its window, and keys every tile uniquely (`preview-hit-<id>-<epochMs>`).
- **Validity window for regular liturgies & meetings (ADR-098, #163):** `isWithinValidityDates(validFrom, validUntil, day)` (`lib/domain/schedule.dart`, inclusive Cairo calendar day via `CairoTime.calendarDate`) and `nextValidWeeklyStart` gate regular weekly liturgies (`seasonKey == null && date == null`) and weekly meetings (`weekday != null`) across `_matchesDay`, `regularLiturgiesForTab(..., now:)`, `vespersAndPraise(..., now:)`, `nextLiturgyOccurrence`, `MassSchedulePage` (showing subtle «حتى {d}» / `Until {d}` pill on active limited liturgies), `EducationPage`, `ItemDetailPage` (shows validity fact row, hides «ذكّرني» / «أضف للتقويم» and shows «متوقف حاليًا» / `Currently paused` when `nextStart == null`), `computeMeetingOccurrences` + `PlannerSnapshot` serialization, `site_search.dart`, `assistant_context.dart`, `ScheduleDatePreviewSheet`, and `tool/push_reminders.js` (`isWithinValidity` + `activeEventKeys` expiry pruning). One-off dated and seasonal liturgies ignore validity bounds.
- **Parallel line on the next-service card (ADR-053):** `parallelOccurrencesOf` keeps each parallel occurrence; one
  starting with (or before) the card's service stays in «وفي نفس الوقت: …», one starting later while it runs gets its
  own line «وبعدها 07:00 ص: <name> — <place> (<audience>)» (`parallelThen` / "Then at {t}: {v}",
  `parallelThenLine`, keys `parallelThen0…`). /mass-schedule's list cards keep the ADR-041 overlap summary.
- **Additive seasons (ADR-050):** a seasonal `mass` hides only the regular masses that overlap it in time (the 12:00
  fasting liturgy keeps the 06:30 mass; a Kiahk 05:30–07:30 liturgy hides the 06:00 mass, not the 08:00 ones); a
  seasonal service with `replacesDay` (feast liturgy) hides every regular mass of its day; vespers / praise keep the
  overlap rule. `regularSupersededOn` lists what is hidden: /mass-schedule's weekly tab marks them «لا يُقام اليوم»
  on today's weekday, and the assistant prompt lists today's / tomorrow's services from `occurrencesForDay` with a
  "NOT held" line and a computed season label. The «يُقام الآن» box shows its end: «حتى 03:30 ص» (12-hour ص/م).
- **Placeholder text (ADR-050, PR 7.4):** «— في انتظار تأكيد الكنيسة.», «(لم يُؤكَّد …)», "pending church confirmation" in
  `descAr/En` / `bioAr/En` / `Facility.hoursAr/En` is dropped on read (`stripPendingPlaceholders`), on public pages and in the prompt.
- **Hero season tint (ADR-050):** on an occasion theme (Marian, fasting, Resurrection, Nativity, Epiphany) the hero
  painting gets a still wash from the theme's `primary` to `background` (`OccasionColors.heroTint`); none on Golden
  hour or dark themes; switch `heroSeasonTint`. Ken Burns, haze and rays unchanged. The parallel line keeps «، ».

### `/about` — `about_page.dart` `AboutPage`
- History card (bishop line + `historyAr/En`, omitted when both are blank) and **altars** grid (main altar gets a gold cross) — section `history`.
- **«محطات الكنيسة» / "Church milestones"** (ADR-052, key `about-milestones`): the same `MilestoneCard`s as Home
  "Our story", sorted chronologically by `compareMilestonesByYear` (`year` ascending, `null` last, `order` then `id`
  tie-breaker, ADR-090), right after the history & altars — section `milestones` AND
  `settings/features.aboutMilestones` (default on; also keeps `routeEnabled('/about')` open while both are on). Milestone detail Back goes to `/about` while listed here.
- Patron saints cards (name, feast pills Coptic + Gregorian, bio) — section `saints`.
- Priests (`PriestCard`: avatar/photo, name (`nameEn` in English if set), rank «قمص/قس», ordination date, hegumen
  date, repose date «تاريخ النياحة / Departed» (`departedDate`, BUG-08), bio) — section `priests` (status ≠ departed); departed fathers on a cream card — section
  `departedPriests` (shown only if any).
- **Shared test/draft/placeholder filtering (PR-24.1):** `Alert.fromMap` strips pending placeholders via `stripPendingPlaceholders(...)`. Pure-Dart guards `isTestOrDraftPriest`, `isTestOrDraftSaint`, and `isTestOrDraftAlert` (in `lib/domain/models.dart`) exclude empty, pending-only, and Arabic/English test/draft/WIP records (handling hamza variants and clerical prefixes for priests) across `alertsProvider`, `priestsProvider`, `saintsProvider`, `newsArchivePage` (Firestore and Seed), and `sitemap.dart`, while `/admin` continues to show them and `AboutPage` keeps its `!isTestOrDraftPriest` check as defense-in-depth.

### `/mass-schedule` — `mass_schedule_page.dart` `MassSchedulePage`
- `AlertBanner`, `NextMassCard` (no «times pending» banner since ADR-046).
- **Non-blocking schedule & timeout error state (PR 6D, ADR-089):** `NextMassCard` and the `/mass-schedule` weekly view depend only on `liturgiesProvider` (treating `seasons.value ?? const []` while `seasonsProvider` is pending so a stalled `seasons` listener never leaves an infinite skeleton); checking `!hasValue && hasError` before `isLoading` (so Riverpod 3's automatic retry backoff never masks errors with a skeleton), a timed-out/failed `liturgies` stream (or `seasons` stream when Holy Seasons is toggled on) renders `ErrorState` with a Retry button (`ref.invalidate(...)`) instead of fake seed times.
- **Holy Seasons** switch (`holySeasons`): defaults to **on** the first time seasons load only while a season that
  **replaces** the regular schedule is active (`activeSeasonsAt(seasons, now).any((s) => s.replacesRegular)`), so an
  additive evening revival keeps the weekly tabs; once the visitor flips it, their choice wins.
- Weekly view: wrapping `ChoiceChip` tabs (`Wrap(spacing: 8, runSpacing: 8)`) **All | Friday | Sunday | Wednesday | Saturday | Other days** (`ScheduleTab`,
  `scheduleTabWeekdays`: `all` = `{1..7}`, `other` = Mon/Tue/Thu); `ScheduleTab.all` («الكل» / `"All"`) is selected by default every day.
  `regularLiturgiesForTab` = regular (no `seasonKey`, no `date`), weekday in tab, **excluding vespers/praise**;
  then a separate **Vespers & praise** section (`vespersAndPraiseForTab(all, _tab, now: now)`: weekly ones by `weekday` and one-off dated ones by `CairoTime.calendarDate(date).weekday`, sorted with `order` tie-breaker; section hidden completely when empty for the chosen tab).
- **Active additive seasons** (PR 1): while an additive season (revival) is in effect, the weekly view opens and
  lists that season's services (evening services, feast liturgy) at the top, with an "Active now" pill. The weekly
  tabs remain the recurring timetable; the next-liturgy card applies the day's actual overrides (e.g. the feast
  liturgy instead of Thursday's mass on 1 July).
- **Upcoming special services** («صلوات ومناسبات خاصة قادمة», `specialServices`, PR 1): above the weekly tabs whenever
  `upcomingSpecialLiturgies(all, now)` is non-empty — dated liturgies with no `seasonKey`, not vespers/praise, from
  today's Cairo date on (a previous-day one stays while it is still running past midnight), sorted by date, start,
  order (e.g. New Year's Eve, a 40th-day memorial). Before PR 1 such
  services reached `NextMassCard` and the assistant but never `/mass-schedule` (BUG-02).
- Seasonal view: `seasonalSchedule(seasons, liturgies)` → **active seasons only** (`s.active`), each with the liturgies
  of its key; a dated liturgy is attached when its Cairo calendar day overlaps the season's `[startsAt, endsAt]` window
  (so 2027 and 2028 docs sharing a key never cross-attach, though an intraday transition such as May 1 at `18:00` still
  attaches to both seasons on that calendar day); equal start times tie-break by `order` (BUG-03). Seasons in effect
  now are listed first, then the rest by `startsAt`; title + date range + "Active now" pill +
  `LiturgyCard(showDate: true)`. Instant activity and occurrence checks (`isSeasonActiveAt`, `occurrencesForDay`, and
  `tool/push_reminders.js`) enforce half-open `[startsAt, endsAt)` boundaries, DST-safe Cairo calendar math, `day - 1`
  overnight vigil carryover suppression (even when `endsAt == 00:00` today), and cross-season `sample` suppression (`ADR-139`).
- `LiturgyCard`: name, single-line Western-digit bidi-isolated time range (`TimeRangeText`), place, audience, weekday/date (no sample badge since ADR-046), plus `AddToCalendarButton` (`liturgyCalendar-<id>`, deferred `.ics` download on web / `singleCalendarUrl` on native, weekly `RRULE` for weekly items or single event for dated items).
- **Plain-link WhatsApp & Native Share (`PR 6E` / `ADR-090`, updated `PR 7A` / `ADR-106`, `PR 13.5` / `ADR-185`):** `lib/domain/share.dart` defines `kCanonicalOrigin`, `canonicalShareUrl`, `whatsappShareUri`, `formatVerseShareText` (`«{verse}»\n{ref}\n{url}` — `#110`), and `formatPassageShareText` (title + ref + optional intro + passage + conclusion + canonical URL — `#121`) with zero tracking parameters and an optional `english` flag (`false` by default) that merges `lang=en` for English shares while keeping Arabic links canonical and parameter-free. Native sharing goes through `shareOrCopy` (`lib/core/launch.dart`, backed by Web Share API `navigator.share` in `share_web.dart` + Android `ACTION_SEND` `shareText` in `MainActivity.kt`), returning silently on user cancel (`AbortError`) and falling back cleanly to `copyTextWithFeedback` (`Clipboard.setData` + SnackBar / `SelectableText` error fallback) across `ShareLinkButton` (`item_detail_page.dart`, `category_page.dart`, `custom_page.dart`) and `ReadingsPage` (`#118`); WhatsApp chips remain on `NextMassCard` (`nextMassWhatsappShare`), `/mass-schedule` fallback (`scheduleWhatsappShare`), and `ReadingsPage` (`readingsWhatsappShare` / `verseWhatsappShare`, sending the full verse + ref + URL on the Verse tab).

#### Programme details & parallel services (PR #32, ADR-041)

`ProgramDetails` (`lib/ui/widgets/program_details.dart`) under each liturgy card, the next-service card, the season
header on the seasonal view (and on additive revivals in the weekly view) and each meeting card: venue / audience
pills, «المتكلم: …», «الموضوع: …», «الكورال: …», and a «البرنامج / الكتيب» button opening the Drive link. Services on
the same day with overlapping times in different venues (`parallelServices`) get «وفي نفس الوقت: القاعة السفلية
(شباب)» on every list (season, revival, special services and the weekly tabs). When the seasonal services use two or more audiences, chips «كل الفئات / عام / شباب / أطفال» filter them
(a service without an audience always shows; switching views clears the filter). Nothing renders for items without these keys.

#### Season presets, season verses, assistant in seasons, hero v2 (PR #33, ADR-042)

- **Season preset (staged, ADR-133/ADR-141):** applying in /admin «تجهيز الموسم» writes no live switch; the ticked
  options (weekly schedule replaced, meetings hidden, still hero, no wedding booking choice, live link, season
  booklet, theme) overlay the stored settings only inside the preset's `[startsAt, endsAt)` window
  (`FeatureSettings.effectiveAt`, re-evaluated at the window boundaries by `featuresProvider`), so the site is
  untouched before the season and back to normal at its end with no write. Legacy presets (no `staged` map) keep
  the ADR-042 behaviour: live values until `endsAt`, then the saved previous switches. The push planner mirrors
  the meetings overlay (`effectiveMeetingsAt` in `tool/push_reminders.js`) without ever unsubscribing
  `meeting-{id}`.
- **Season verses:** `HeroVerse` uses `resolveSeasonalVerse`: fixed admin verse > the active season's set (rotating by
  liturgical day) > the general list.
- **Contact form:** `effectiveContactSettings` (`lib/domain/booking_policy.dart`, `PR-24.2`) enforces `withCondolenceSafety()` and drops the `wedding` subtype (`withoutWedding()`) whenever `isWeddingBookingEffectivelyOff` is true (manual/preset `weddingBookingOff`, active fasting season, or multi-day Coptic fast) across `/contact`, `/public-services` (clock scoped via `seasonsScheduleNowProvider`), and `/ask` (client grounding via `assistant_session.dart` one-shot `ref.read(seasonsProvider.future)` when `Sections.schedule || Sections.contactForm` and `assistant_context.dart`). On `/contact`, `_readEnabledSeasons()` passes all enabled seasons (`s.active`) into `weddingBlockedFastOn` / `nextAllowedWeddingDate` / `ContactFormInput.activeSeasons` so future custom fasting seasons block wedding dates inside their windows.
- **Assistant:** daily limit `perDaySeason` (default 6) while an active season's key is in
  `settings/assistant.exceptionalSeasons` (default Holy Week, Pascha, Nativity, both revivals, Great Lent, Kiahk,
  Marian — ADR-051); topics of switched-off sections are dropped; the prompt names the current season and the
  switched-off sections, and (ADR-051) a «Church calendar» line: the liturgical day as the top bar shows it and the
  feast of that day (loaded Katameros day, else the computed list).
- **Hero v2:** 9 s seamless loops (1280×720 / 432×768) and matching first-frame posters (ADR-042).

### `/church-education` — `education_page.dart` `EducationPage`
- Pure-Dart filtering & sorting (`lib/domain/education_filter.dart`, ADR-183; `stageOrder`, `stageLabels`, and
  `meetingGroupOf` re-exported from `education_page.dart`): active meetings (`isMeetingCurrent`) sorted by `stageOrder`
  (angels → elderly), then `order`, then start, and partitioned into **مدارس الأحد** (angels, primary, preparatory,
  secondary), **الشباب والجامعة والخريجون** (youth, university, graduates), **اجتماعات خاصة** (family, men, women,
  elderly), plus "Other stages" for unknown stage keys (shown under `all` and `today`).
- **Stage-group & today filter chips (ADR-183):** when 2+ filter options exist (non-empty stage groups plus `today`
  when any active meeting matches Cairo `todayWeekday`), a `Wrap` of `ChoiceChip` buttons (`educationFilter-all`,
  `educationFilter-sundaySchool`, `educationFilter-youthGraduates`, `educationFilter-specialMeetings`,
  `educationFilter-today`) renders directly below `PageIntro`, matching `ActivitiesPage` styling and reusing
  `allCategories` / `today` from `lib/core/l10n.dart`; falls back to `all` if a live update removes all meetings for
  the active filter.
- Timeline item: a `Wrap` of stage pill (`stageLabels`), «اليوم / Today» pill when `m.weekday` is today's Cairo
  weekday (FR-E-03) (wraps at 320 px instead of overflowing, BUG-11); name, weekday (goldText),
  both-digit time, hall, notes, Facebook/WhatsApp buttons (screen-reader label names the meeting), and `RemindMeButton` (recurring weekly from `weekday` + `start`).

### `/church-activities` — `activities_page.dart` `ActivitiesPage`
- Cards sorted by `_categoryOrder` (service, choir, hymns, youth, servants, media, drama, scouts, deacons, bible,
  summer, sports, exhibitions; unknown last), stable within a category (admin order kept), grouped under category `SectionTitle` headers with `ChoiceChip` filters when 2+ categories exist. Icon per category
  (`activityIcon`). Schedule, ages, "Open page" link (YouTube/Facebook styled), call + WhatsApp (mobiles only).

### `/public-services` — `public_services_page.dart` `PublicServicesPage`
- Facilities grid (`facilityIcon` by type, description, hours, call + WhatsApp button when `details.whatsapp` or `isEgyptianMobile(phone)`).

### `/contact` — `contact_page.dart` `ContactPage`
- `_InfoColumn`: phones (`PhoneRow`, call + WhatsApp for `isMobile`, card omitted when `phones` is empty) and
  address/transport with inline **Directions (GPS)** (`Key('addressDirectionsBtn')`, `mapsDirectionsUrl(s)`), **Open in
  Google Maps** (`Key('addressOpenMapsBtn')`, `mapsSearchUrl(s)`) — both guarded by `_hasDestination` (`mapsQuery`,
  `lat`/`lng`, or `addressAr`) — and **Copy address** (`Key('addressCopyBtn')`, `copyTextWithFeedback` with localized
  `copied` / `addressCopyFailed` feedback when trimmed address is non-empty) inside a `Wrap(spacing: 8, runSpacing: 8)`
  omitted when empty (ADR-182, ADR-184, section `contactInfo`); social buttons — WhatsApp channel, WhatsApp chat,
  Facebook, YouTube, Instagram, each only if set and card omitted when all are empty (section `socials`). `ContactForm`
  (section `contactForm`). Map at the bottom (contactInfo). Info and form side by side on ≥ 900 px.

### `/section/<slug>` — `category_page.dart` `CategoryPage` (PR #18, ADR-027)
An admin-defined category: poster header with its name, optional intro panel, `ShareLinkButton` (`Key('categoryShare')`, copying `shareableUrlForPath` with title semantic label), then its visible items
(`entriesOf`) as `EntryCard`s in the `ResponsiveGrid` with `CardCover` / `CardLead` (collection `entries`, the
item's `imageStyle` else the category's), description, call / WhatsApp, and a link button (in-app path via
`context.go`, else `openUrl`), plus any visible custom pages with `placement == 'section'` (`sectionPages`) as
`CustomPageCard`s (whole card tappable via `InkWell` with `CardCover` `enlargeOnTap: false`, keeping the «اعرف المزيد / Learn more» `ActionChipButton` with RTL-aware `Icons.arrow_forward_rounded` and `semanticLabel`, gated by `Sections.customPages`, PR 3D / P1-18). Widget tests in `test/custom_content_test.dart` verify `CustomPageCard` (`CardCover`) and `CustomPageView` (`FittedCover`) render at 320 px Home and `/section/<slug>` with zero overflow, confirming no legacy image field fallback was added and fonts are untouched per owner directive. Missing or hidden slug → `ContentUnavailable` (`Key('categoryUnavailable')`, `noindex`); `NotFoundPage` is reserved for unknown routes that do not exist; no items and no section pages →
«لا توجد عناصر في هذا القسم بعد». Gated by `Sections.customSections` (all categories and
their menu entries) plus each category's own `visible`. **PR #23:** the page (and its items list) stays on the
loading skeleton until the categories / items have loaded from the server, or 8 s pass without an answer — a cold deep link no longer
flashes «غير متاحة» from a stale cache, and the items can no longer stay on placeholders forever (`settleFirst`,
8 s patience then the cache; see 03-architecture).

### `/page/<slug>` — `custom_page.dart` `CustomPageView` (PR #18, ADR-027)
Header (title + subtitle), then a centered reading column constrained to `maxWidth: 700` containing the optional hero
`FittedCover` (aspect ratio 16/7, `maxHeight: 420`), `ShareLinkButton` (`Key('pageShare')`, copying `shareableUrlForPath` with title semantic label), and the blocks (`PageBlockView`): heading (`BlockTypes.heading`,
semantic header, Arabic heading text strictly required via `validateHeadingBlock` and `validateDocument` with `'blockHeadingRequired'`, `fontSize: 26`, `fontWeight: FontWeight.w800`, line height 1.45, `top: 12` spacing when following
another block or hero, `bottom: 16`), paragraph (`BlockTypes.paragraph`, selectable, `fontSize: 16`, line height 1.8),
image (https link + caption), button (`FilledButton`), text link, donation info (`DonationInfoCard`: bank account /
InstaPay / wallet with copy buttons, notes, «للعلم فقط: لا يتم أي دفع عبر الموقع»), and list (`BlockTypes.list`,
`_ListBlockView`, PR 4A / ADR-079: vertical rows with `8px` gap inside the `700px` column; `'bullet'` renders `'•'`
wrapped in `ExcludeSemantics`; `'numbered'` renders `toArabicDigits('${i + 1}')` + `'.'` in Arabic RTL and `'${i + 1}.'`
in English LTR; item text renders with `SelectableText(context.pick(item.ar.trim(), item.en.trim()))`, `pal.primary`
marker and `pal.ink` body; zero new keys in `l10n.dart`), and collapsible details (`BlockTypes.details`,
`_DetailsBlockView`, PR 4B / ADR-080: built on `WarmPanel` + `ClipRRect` + `Material(transparency)` + `InkWell` +
`Semantics(button: true, expanded: _expanded)` + `AnimatedSize` reduced-motion aware without `ExpansionTile`; block-level
language selection via `resolveDetails(isAr: context.isAr)` renders English only when both `summaryEn` and `bodyEn` are
non-empty, otherwise both summary and body fall back to Arabic; collapsed by default, `SelectableText` body, zero new
keys in `l10n.dart`). Empty blocks and button/link blocks whose internal target is disabled (`features.routeEnabled`), hidden, or missing (`isPageBlockVisible`) are skipped; external links stay unchanged. Missing, hidden, or unscheduled → `ContentUnavailable` (`Key('pageUnavailable')`, `noindex`); `NotFoundPage` is reserved for routes that do not exist. Placement (`placement`, PR 3D / P1-18): `'link'` (default, reached from
notices/buttons/links), `'nav'` (synced with `showInNav`), or `'section'` (`categoryId`, rendered as an «اعرف المزيد»
`CustomPageCard` inside `/section/<slug>` — or, since Phase 4 PR2 / ADR-075, inside the linked built-in section page
`/mass-schedule`, `/church-education`, `/church-activities`, `/public-services`, `/about`, or `/contact` via
`BuiltInSectionPages` in `PageBody` + `_PageSectionScope`, suppressing `EmptyState` via `isCategoryNonEmpty` when a
built-in section's primary collection is empty and a visible linked custom page exists). `DocEditor.collect()` retains `categoryId` across `'link'` and `'nav'` saves so
switching placement back retains the category, while `sectionPages` strictly checks `placement == 'section'`. Setting
`featured` (admin hint «هتظهر في «صفحات مميزة» في الرئيسية مهما كان مكانها») places a card on `HomePage`
(`_FeaturedPages`, key `home-featuredPages`) under section title «صفحات مميزة» before discovery blocks whenever `Sections.customPages` is on (sorted via `featuredPages`). Gated by `Sections.customPages`, each page's `visible`, and its optional `[startsAt, endsAt]` display schedule (`isWithinSchedule`, #164 / ADR-099; unscheduled/expired pages show `ContentUnavailable` with `indexable: false` on `/page/<slug>` and are omitted from `CategoryPage`, `BuiltInSectionPages`, `HomePage`, `customNavItems`, `parentRouteOf`, `site_search`, `assistant_context`, and deploy-time `sitemap.dart` via `exportedAt`; categories left with 0 active items hide cleanly; `customScheduleNowProvider` uses boundary-aware `nowProvider.select(...)` so `AppShell` and `HomePage` never rebuild on 30 s clock ticks). Loading follows the same rule as `/section/<slug>` (PR #23).

### Menu entries for custom content (PR #18)
`customNavItems(ref)` (`app_shell.dart`): categories with `showInNav` are filtered via `publicNonEmptyCategories` (checking `isCategoryNonEmpty` so empty sections with 0 visible entries and 0 section pages are omitted from visitor navigation) and appended to the "Church services" popup
(desktop) and drawer group; pages with `inNav` (`placement == 'nav'`, or legacy `showInNav: true`) to the desktop bar
(after the services menu) and the "The church" drawer group. `NavItem.labelAr/labelEn` carry their own labels.

### `/ask` — `assistant_page.dart` `AssistantPage`
Chat UI with a welcome bubble (admin `welcomeAr/En`, else `askIntroText` naming only the switched-on sections —
liturgy times, meetings, contacts; ADR-051), **no suggestion chips by default** (PR #21:
only when admin `showSuggestions` is on, then only `suggestionsAr/En`, no built-ins; a suggestion about a hidden section
is dropped, ADR-051), an input capped at `maxChars` (default 500), disclaimer «إجابات آلية قد
تحتوي أخطاء». Answers only about the church and its services (ADR-029): off-topic questions get the admin refusal
message in the visitor's language; limits (questions per minute per visit, and **per device per Cairo day**,
default 3 — ADR-031, counter in shared_preferences / localStorage under a random device id, resets at Cairo
midnight) show `askSlowDown` / `askDayLimit` (with a `/contact` link; the number in Arabic-Indic digits on Arabic
pages, ADR-051) without calling the model. Faith questions
the data does not answer get the faith reply + a `site:st-takla.org` search link + `/contact` (ADR-031). When `assistantVisibleProvider` is
false (`AssistantGate` before chunk load, and `AssistantPage` fallback), renders `AssistantUnavailablePage` with «المساعد غير متاح حاليًا.» plus Call (`callPhone`, gated on `Sections.contactInfo`), WhatsApp (`openWhatsApp` or `whatsappChannel` fallback, gated on `Sections.socials`), and «تواصل معنا» (`/contact`, gated on `features.routeEnabled('/contact')`, PR 7D-2 / ADR-109, `#117`). **Resilience & quota fairness (PR 7D-2 / ADR-109, `#123`–`#126`):** `limiter.record(now)` runs only after `_generate()` returns a usable non-empty answer, refusal, or `sourceSearch` (failed requests never burn the 3/day quota) while `AssistantRateLimiter.check(pending: _inFlight)` accounts for concurrent in-flight requests; `trimAssistantPayload` drops oldest user+model turn pairs first (keeping trimmed history starting with a user turn) and truncates oversized instructions (surrogate-safe, `450 KiB` JSON UTF-8 cap) while `tool/assistant_worker.js` checks `TextEncoder` UTF-8 byte length against `maxBodyBytes` (`413 too_large`), `readBoundedWorkerResponse` (`assistant_model_io.dart`) enforces a 45 s / 256 KiB read cap, and `isRetryableAssistantError` excludes `413` / `too_large` / `forbidden` / `bad_request` / `bad_device` / `bad_json`; transient `500`/5xx server errors retry once with `2x` backoff (`retryDelayFor`) and failed chat bubbles offer a one-tap «إعادة المحاولة» (`Key('askRetryButton')`); `WidgetsBindingObserver` latches background transitions (`isBackgrounded`) so backgrounded `TimeoutException`s skip background retry and Sentry capture (`#125`); invalid App Check rejections trigger `AssistantModel.refreshToken()` (`FirebaseAppCheck.instance.getToken(true)`) before retrying once without loosening App Check enforcement (`#126`). **Replies render as safe Markdown** (PR #21, ADR-030; upgraded in `ADR-240`: `lib/domain/simple_markdown.dart` parser +
`lib/ui/widgets/safe_markdown.dart` `SafeMarkdown`): bold, italics, bullet / numbered lists, links — only http(s),
`tel:` and internal `/routes` are tappable (internal via go_router), no HTML / images, unpaired `*` dropped so a
literal asterisk never shows; direction from the reply's first strong character (Arabic RTL even in the English UI);
`formatAssistantReply` also auto-links bare `http(s)` URLs, `tel:` URIs, Egyptian/international phone numbers (BiDi-isolated via `ltrIsolate`), and internal routes (`/news`, `/donations`, `/notifications`, `/search` included), replaces raw URL labels with friendly Arabic/English labels (e.g. `whatsapp.com/channel/...` → «قناة الكنيسة على واتساب», folding duplicate preceding label prefixes), and rewrites any external Katameros or known portal URL to internal `/readings` (or `/readings/YYYY-MM-DD`) respecting `routeEnabled`. Inline links render underlined in `pal.primary`, and unique safe links also render as `>= 48x48` action pills (`safeMarkdownLinksBar` / `safeMarkdownLink_<i>`, external icon on `http(s)`, call affordance on `tel:`) **below** the single `SelectionArea` so copy/select stays intact while mobile visitors tap reliably. **Mobile declutter & Stitch Canvas skeleton (`ADR-240`, `ADR-241`):** the header uses a circular `CopticCross` medallion (`_AskCrossEmblem`, zero `Icons.auto_awesome_rounded` inside `AssistantPage`) rendered inside `askChatSurface` via `CustomizablePageHeader(..., compact: true, embedded: true)` alongside a localized `askSuggestedHeading` (`أسئلة مقترحة` / `Suggested questions`) above full-pill `ActionChip`s; once the visitor sends the first question, `CustomizablePageHeader`, `PageIntro`, welcome text, starter shortcuts, `askSuggestedHeading`, and suggestion chips hide and are replaced by a slim `askCompactHeader` bar with `CopticCross`, the admin-customizable title, and `askNewConversationButton`; nested `PosterSurfaceCard` borders inside `askChatSurface` (`radius: 20`) are removed (user bubbles align to `AlignmentDirectional.centerStart` as full pills; assistant replies use a directional `3.0px` start accent bar, `15–16px` / `1.7` line height; `askStatusBubble` is an unboxed inline row); mobile (`< 900px`) pins the compact composer edge-to-edge below `askChatSurface` while desktop (`>= 900px`) anchors it inside the centered `800px` reading card; the composer merges `askQuotaCaption` and `askCharCounter` onto one row above the rounded full-pill `askInput` (keeping `decoration.counterText == null`); and `askSendButton` / `askRetryButton` / `askNewConversationButton` / outlined actions / `SafeMarkdown` pills stay `>= 4.5:1` legible across light and `holyWeek` dark themes (`pal.dark ? pal.goldText : pal.primary` for icons/links, never `pal.onPrimaryAccent` on dark surfaces). The same chat runs in the Android app (the old «فتح المساعد في المتصفح» card is gone). Web uses Firebase AI
Logic with reCAPTCHA Enterprise. Android sends the same instruction to the Cloudflare Worker; the device
counter in `AssistantConversation` still runs first (default 3 per Cairo day, 6 in an exceptional season, 4 per minute).
**Allowed topics & grounding:** only switched-on built-in topics plus visible usable custom sections (`Sections.customSections`) and custom pages (`Sections.customPages`) are listed under `Allowed topics:` in `buildAssistantInstruction` (PR 3I / P2-29); hidden or disabled ones never appear. **Synchronous send lock, inline status & quota counter (ADR-136):** `_send` sets `_busy = true` synchronously before awaiting `seasonsProvider.future` or `assistantUsageStoreProvider.future` (clearing `_busy` in `try`/`finally`), disables suggestion `ActionChip`s, `TextField` input/submission, Send, and Retry buttons while busy, keeps `_input` intact and omits the user bubble when `precheck` blocks a turn, replaces the bare busy spinner with an assistant-styled `askStatusBubble` pairing the spinner with visible localized `sending` text inside `Semantics(liveRegion: true)`, renders a single-line Cairo-day `askQuotaCaption` (`DailyUsage.remaining` in `lib/domain/assistant_quota.dart` with `localDigits`, showing remaining questions or midnight reset at 0) above the composer, and keeps `CustomizablePageHeader` rendered during `settingsProvider` loading in both `AssistantGate` and `AssistantPage`. **Typed failure states, offline pre-check & Android gating (ADR-158):** `AssistantFailureKind` (`offline`, `overloaded`, `timeout`, `throttled`, `unconfigured`, `generic`) and `classifyAssistantFailure` in `lib/domain/assistant_conversation.dart` map failures onto everyday-Arabic/English strings in `lib/core/l10n.dart` (`askErrorOffline`..`askErrorGeneric`) and render a `/contact` `ActionChip` (`Key('askFailureContactChip')`, gated on `features.routeEnabled('/contact')`) beside Retry (suppressed for `throttled` and `unconfigured`). `isRetryableAssistantError` rejects `app-check/throttled`, `throttled`, `403`, `forbidden`, and `unconfigured` before retrying so throttled/403 failures never invoke `refreshToken()`. `AssistantPage._send` checks `connectivityProvider` first and short-circuits offline attempts immediately without awaiting content or reporting to Sentry. `assistantVisibleProvider` requires a non-empty `AppConfig.assistantWorkerUrl` when `!kIsWeb` (`isAssistantAvailableForPlatform`) so unconfigured Android builds hide `/ask` and show `AssistantUnavailablePage`. Details in `05-firebase.md`.

### `/search` — `search_page.dart` `SearchPage`

Client-side search over the 12 public collection streams (`liturgies`, `seasons`, `meetings`, `activities`, `facilities`, `priests`, `saints`, `milestones`, `settings/church`, `categories`, `entries`, `pages` — zero extra Firestore queries). Arabic normalization is shared with the admin list filter (`normalizeSearchText`). The page is a deferred chunk; a search icon in the app bar and a drawer row open `/search`. The page is `noindex`.

- **History & locale preservation:** typing debounces at 250 ms and updates the URL in place via `Router.neglect(context, () => context.replace(...))`, preserving `lang=en` when English is active (`localeProvider == en && features.englishEnabled`) so typing pauses never stack browser history entries or trigger redundant `resolveLangSync` redirects. The Clear (`×`) button visibility binds directly to `_controller.text.isNotEmpty` for instant response.
- **Deep links & highlight targets (`lib/ui/widgets/highlight_target.dart`):**
  - Weekly liturgies route to `/mass-schedule?tab=<ScheduleTab>&highlight=<id>`; seasonal liturgies route to `/mass-schedule?season=<seasonKey>&highlight=<id>` (opening the matching weekly tab or seasonal view and scrolling to + briefly highlighting the target card for 3 s, respecting reduced motion).
  - Non-detail hits (facilities without detail content, custom section entries, and `ChurchSettings` hits) route with `?highlight=<id>` to `/public-services`, `/church-education`, `/church-activities`, `/about`, `/section/<slug>`, or `/contact`, where `HighlightTarget` scrolls the item/section into view and applies a brief accent highlight.
- **Back preservation:** `AppShell` tracks `fullLocation` (`state.uri.toString()`) and `resolveBackTarget` preserves `/search?q=...` (and `lang=en`) across mobile AppBar Back, Android `PopScope`, and desktop/body `ItemDetailPage` Back links when a result page was opened from `/search`.
- **`ChurchSettings` indexing (`SearchResultKind.churchInfo`, `SearchSource.settings`):** indexes church address, phones, transport (`Sections.contactInfo` → `/contact?highlight=contact`), history, bishop (`Sections.history` → `/about?highlight=history`), and altars (`Sections.history` → `/about?highlight=altars`).
- **Result counts & deep-field snippets:** displays a localized total hit count below the search input, per-group counts beside each `SectionTitle`, and a one-line localized `matchSnippetAr`/`matchSnippetEn` excerpt when a hit matched a non-title field (bio, description, speaker, phone, history, etc.).
- **Progressive readiness state machine (`lib/domain/site_search.dart`):** `SearchSourcePhase` (`loading` / `ready` / `error`), `SearchSourceStates` (filtered by `FeatureSettings` so disabled sections never hold loading or trigger error, with `settings` gated on `contactInfo || history`), and `resolveSearchViewState` drive the view:
  - Idle (`!hasQuery`) shows plain bilingual visitor guidance (`searchEmptyHint`, no device-caching jargon) without subscribing to collection streams.
  - Cold start / `/search?q=...` deep link with zero hits while any enabled source is `loading` renders `SkeletonList`.
  - Progressive hits render immediately once any matching collection arrives, with a compact `searchLoadingMore` indicator while other enabled collections finish loading and/or a warm-sand `searchPartialError` inline retry banner if another enabled collection failed.
  - Zero hits after all enabled streams settle with at least one `error` renders `ErrorState` with a targeted Retry button that invalidates only the failed underlying `StreamProvider` instances (`rawCategoriesProvider` for `categoriesProvider`, `rawPagesProvider` for `customPagesProvider`, `settingsProvider`, and the 9 direct collection `StreamProvider`s).
  - Zero hits with every enabled source `ready` renders `searchNoResults`.
  - `SeedRepository` emits immediate `Stream.value` events so offline fallback resolves straight to `ready`.


### Item detail pages (PR #13, ADR-020) — `item_detail_page.dart` `ItemDetailPage`
- Routes: `/church-education/:id`, `/church-activities/:id`, `/public-services/:id`,
  `/about/priests/:id`, `/about/saints/:id`, `/about/milestones/:id` (shareable; `detailPathFor(kind, id)`).
- **Every visible item has one** (PR #14, ADR-021: opt-out — a missing `detailsEnabled` means on), **except** `facilities` items that have no real content after `stripPendingPlaceholders` (`facilityHasDetailContent(f) == false`, PR 7.4 / ADR-104: `nursery`, `employment`, `library` stay listed on `/public-services` as non-tappable cards without `DetailsLink`, while `/public-services/:id`, related items, and sitemap exclude them until an admin fills description, hours, phone, image, or detail/contact/link fields); an explicit
  `detailsEnabled: false`, empty `Facility`, or hidden / unknown id shows «هذه الصفحة غير متاحة حاليًا» + «العودة إلى …» (noindex). A departed father needs `departedPriests`, a
  serving one `priests` (else `SectionUnavailable`, noindex). Available pages are indexable with their canonical URL.
- Layout (320 px × 200 % safe, RTL/LTR): «العودة إلى <القسم>» link; `PageHeader` with the item title (priests: rank); pills (stage / rank + departed) and
  (no sample badge / note since ADR-046); hero cover (column width, 120–320 px, PR #14) and gallery
  thumbnails (104 px) **only when `showImages && showDetailImages`** — tapping any opens the zoomable
  `showImageViewer`; **«المعلومات الأساسية / Key information»** card (`Key('detailFacts')`, PR #14: labelled rows —
  icon, small label, value — Day / Time / Place / Notes for meetings, Schedule / Ages for activities, Hours for services, Ordained / Hegumen since / Departed for priests,
  Feast / Gregorian date for saints, Year for milestones; empty rows dropped); **quick actions** (`detailActions`,
  PR #14): «أضف إلى التقويم» (`detailAddToCalendar`, meetings with a weekday + start: deferred `.ics` download on web via `buildReminderIcs` + `downloadIcsFile` or Google Calendar `singleCalendarUrl` on native), «ذكّرني» (`RemindMeButton` on meeting detail pages only; activity/facility reminders are not supported yet — no `reminderSources` or Worker planner entry; they need structured weekday/start/end fields on activities/facilities first — their `scheduleAr`/`hoursAr` are free text — plus a `reminderSources` value, topic prefix, rules regex and Worker planner entry). The in-app Back arrow / `detailBackLink` use `goBackTo` (`app_shell.dart`, `core/back_navigation.dart`): on web it pops browser history when the visitor came from the parent, else `context.replace`s; native apps `go`. `RemindMeButton.endsAt` feeds the sheet's `.ics` (one-off = UTC) and Google link; `deploy.yml` stamps `commit` into `version.json`; `#splash.passthrough` stops the loading screen blocking taps after the first frame, «الاتجاهات (GPS)» to the church (`detailDirections`, on-site
  items — meetings, activities, services — while `contactInfo` is on), «مشاركة الرابط» (`detailShare` via `ShareLinkButton`,
  every page: copies `absoluteDetailUrl` — canonical origin, `?lang=en` in English — and shows «تم نسخ الرابط»); summary
  (desc/bio); long text `detailsAr/En` as `SelectableText` (line height 1.8); custom fields (`extraFields`) as cream
  cards in a `ResponsiveGrid` (title primary bold, value body text, `context.pick`).
- **Contact & registration** (when `showContacts`): Call `<phone>` (primary phone: `contactPhone`, facilities `phone`), WhatsApp chat (`whatsapp`; activities: also a mobile `contactPhone`, like
  their card); the `contactNoteAr/En` box.
- **Links & pages** (when `showSocials && Sections.socials`): WhatsApp group/channel (`whatsappUrl`), Facebook,
  YouTube, Instagram, external/registration button (`externalUrl`, activities' `link`) labelled
  `externalLabelAr/En` or «افتح الصفحة». Every action has `actionSemanticLabel(action, itemTitle)`.
- No extra Firestore read for the item: it comes from the list stream. Gallery inline bytes (`media/{id}`) load only
  here; an inline cover loads on the listing card too (`CardImageLead` / `ItemImage` → `MediaImageView`) and is
  then served from `MediaCache` here.
- **«من نفس القسم / More in this section»** (`Key('detailRelated')`, PR #14): up to 3 other publicly listed items of
  the same collection, same group first (meetings: stage group; activities: category; priests: serving/departed),
  each a full-width row (`relatedLink-<id>`, ≥ 48 dp, chevron) to its page. Read from the same list stream.

### Card ↔ detail integration (PR #13)
- Since PR #14 every card has its page by default (`facilities` also requires `facilityHasDetailContent`, PR 7.4 / ADR-104). `detailsEnabled: false` (or empty `Facility`) ⇒ that card has no link and no card
  tap (images still enlarge on tap).
- On (default) ⇒ a «التفاصيل ›» link (`DetailsLink`, `ValueKey('detailsLink-<id>')`, announced «التفاصيل — <title>»), the card
  surface opens the page (`DetailTapArea`: pointer-only `GestureDetector`, inner buttons keep their taps, no nested
  screen-reader button), and the small avatar no longer opens the viewer (`enlargeOnTap: false`; zoom lives on the
  detail page). Applies to meetings, activities, facilities, priests, saints and milestones ("Our story").
- Card buttons follow the item switches too: activity phone and facility phone
  need `showContacts`; meeting Facebook/WhatsApp and the activity link need `showSocials && Sections.socials`
  (the activity link was previously shown even with socials off).
- Optional `image` now also on meeting cards (beside the title, `CardImageLead`) and facility cards (in
  place of the type icon); no image ⇒ identical card.

### Custom page headers & intro notes (PR #13)
- `CustomizablePageHeader(pageKey:)` on about, schedule, education, activities, services, contact and ask
  (incl. the "assistant unavailable" view): the admin's title / subtitle **for the current language** replace the
  built-in ones (an empty or other-language-only override keeps the built-in text). `PageIntro(pageKey:)`
  (`Key('pageIntro')`) at the top of the page shows `context.pick(introAr, introEn)` in a cream note card; nothing
  when both are empty.

### `/admin` — see `07-admin-dashboard.md`.

### Error reporting — Sentry (PR #24, ADR-034)
Invisible to visitors: crashes, failed Firestore streams (`guardSeeded` → `ErrorReporting.capture(section:
'content:<key>')`), assistant failures (`AssistantFailure`, question redacted; quota / rate-limit / safety not reported)
and contact submit errors (type + scrubbed message, never the form) are sent to Sentry from the web and Android
release builds. No personal data: `sendDefaultPii: false`, `scrubEvent` / `scrubBreadcrumb` /
`scrubEventJson` (`lib/domain/error_privacy.dart`) strip user, IP, cookies, headers except User-Agent, query strings,
e-mails and 7+ digit runs. Switched by `/admin` → Sections & home page → **Error reports** (`errorReporting`, default
on); owners can press **Send test error**. Details: `03-architecture.md` → *Error reporting*, external account:
`05-firebase.md` → *Sentry*.

### Optional images (PR #5) — `ItemImage` / `MediaImageView` (`lib/ui/widgets/item_image.dart`)
- Where: priest + departed-father avatars (`PriestCard`, `/about`; legacy https `photoUrl` as fallback), patron
  saints (avatar beside the name), milestone avatars ("Our story" on `/`), activity thumbnails
  (`/church-activities`, replaces the category icon), alert thumbnails (`AlertBanner`, replaces the megaphone icon),
  season / revival picture beside the date range (seasonal view of `/mass-schedule`).
- **No image ⇒ the exact current look** (`ItemImage` returns its placeholder: person icon, category icon, milestone
  icon, megaphone, or nothing for saints/seasons). Same when the admin switches **Images** (`Sections.media`) off —
  `FeatureSettings.showImages`; nothing is fetched then.
- `url`/`storage` images: on web, `Image.network` with `webHtmlElementStrategy: fallback` (hosts without CORS still show on
  the web); on native platforms (Android/IO), `MediaImageView` resolves via conditional `UrlImageCache`
  (`lib/data/url_image_cache_io.dart` -> async `cacheDir/url_images/<sha256>.bin`, 30-entry in-memory LRU, 25 s HTTP timeout with next-attempt retry after failure, 5 MB max single image via `Content-Length`, 50 MB amortized LRU eviction cap, captive-portal/image-header verification, 0-byte/decode-error cleanup; `0 B` web bundle delta). `inline` images: `MediaRepository.load(mediaId)`
  reads `Source.cache` first before default Firestore fetch (`media/{id}`), cached in `MediaCache.instance` (in-memory LRU, 60 entries, failures retried, and pre-hydrated by the admin library picker / orphan sweep). Fade-in (300 ms), placeholder while loading and on any error, semantic label = `alt` or the item's name, fixed square / circle sizes (no layout shift).
- Tap an image ⇒ `showImageViewer` dialog (pinch/scroll zoom, close button).
- The assistant never sees image data (cover `image`, `gallery` URLs, media ids or alt text — PR #11 test).

### Image display styles (PR #15, ADR-023) — `lib/ui/widgets/styled_image.dart`

- Every card with an optional image shows it as `avatar` (round, gold halo, leads the title row), `card` (large cover
  on top, whole picture visible over a blurred sepia fill; portrait for saints) or `banner` (full width, edge to edge).
  Item `imageStyle` → admin section default → built-in default (priests/departed `avatar`, the rest `card`).
- Applied to priests, saints, activities, milestones (home), meetings (timeline), alerts (banner block), seasons
  (schedule), public services, and the detail page cover (`DetailCover`; saint detail keeps its header halo
  unless the style is `banner`). With `card`/`banner` the section icon is dropped from the title row.
- No image / images off → identical to the image-less card (golden rule #9).

### Layout rules (PR #15)

- Grids are 1/2/3 columns (phone/tablet/desktop), content ≤ 1200 px, start-aligned in RTL; cards size to their
  content; optional fields (description, bio, feast pills, time, weekday, degree, contact buttons) collapse with their
  spacing. Checked at 320/390/1440 px and 200 % text in `test/image_style_layout_test.dart`.

### Shared UI behaviours
- **No sample marks in the public UI (ADR-046, owner, 5 Nov 2026):** the «بيانات تجريبية» badge, the
  «مواعيد تقريبية — في انتظار تأكيد الكنيسة» banner and the cards' «times pending» line were removed. `sample` stays in the
  data, rules, seed, admin («غير مؤكد») and internal logic (ADR-045 template suppression, assistant `[UNCONFIRMED]`).
- `AsyncSection` handles loading skeletons, empty and error (+ retry by invalidating the provider).
- Footer (FR-G-04, PR #13): church name, address (if contactInfo on), clickable church phone numbers
  (`Key('footerPhone-<number>')`, `footer.showPhones` and contactInfo on), official social icon buttons (48 dp,
  tooltips; `Key('footerSocial-whatsappChannel|whatsapp|facebook|youtube|instagram')`, `footer.showSocials` and
  socials on), quick links (mass, education, contact — enabled ones, plus the permanent «حمّل التطبيق» `Key('footerInstallApp')`
  link on non-standalone web when `installSettings.enabled` paired with `Key('drawerInstallApp')` in `AppShell`'s drawer,
  loading deferred `apk_install_guide.dart`, PR 6E / ADR-090; `footer.showQuickLinks`), the admin
  note (`footer.noteAr/En`, `Key('footerNote')`), ©, and «تعرض البيانات المحفوظة مع التطبيق» while serving the seed.
  Defaults show phones, socials and quick links; phones and social icons wait for `settings/features`
  (`featuresReadyProvider`) so switched-off ones never flash.

## Feature toggles (`settings/features`, `lib/domain/features.dart`)

- 18 sections (`Sections.all`; `media` is not a page — it shows/hides all optional item images; `dailyVerse` (PR #16)
  is the hero verse of the day; `customSections` / `customPages` (PR #18) gate `/section/*` and `/page/*` with their
  menu entries);
  **missing key = on**; before the doc loads and when it does not exist, everything is on.
- A switched-off section disappears from: home blocks/CTAs/directory, app-bar links, Services menu, drawer, footer
  links, and the **assistant's grounding**. Its route renders
  `SectionUnavailable` («هذا القسم غير متاح حاليًا» + Back to home).
- Multi-section pages stay up while **any** of their sections is on (`routeSections`): `/about` (history, saints,
  priests, departedPriests) and `/contact` (contactInfo, socials, contactForm); the page hides the switched-off parts.
- `/` is never gated; unknown paths are always allowed by `routeEnabled`.
- **Prefix-aware (PR #11, `sectionsForPath`)**: detail sub-routes are gated by their parent section —
  `/church-education/*` (meetings), `/church-activities/*` (activities), `/public-services/*`
  (services), `/about/priests/*` (priests or departedPriests), `/about/saints/*` (saints), `/about/milestones/*`
  (milestones); other sub-paths follow their top-level page. The routes exist since PR #13 (`ItemDetailPage`).
  Back from a detail page: `parentRouteOf(location, features)` → `DetailKind.parentPathIn(features)`; milestones go
  to `/about` while it lists them (ADR-052), else Home.
- `settings/features` also carries `pageHeaders` (per-page title / subtitle / intro overrides) and `footer`
  (FR-G-04 options) since PR #11 (model + rules; admin cards since PR #12; rendered since PR #13).
- Per-item visibility: `visible: false` items never reach public pages (`publicItems`).
- Gated pages wait for the first `settings/features` value (`featuresReadyProvider`) so switched-off content never
  flashes.
- Tests: `test/features_test.dart`, `test/feature_gate_test.dart`, `test/detail_pages_test.dart` (PR #13: routes,
  back navigation, detail gating/SEO/gallery/contacts, cards, page headers, footer).

## Business rules

### Next liturgy (`computeNextMass`, `lib/domain/schedule.dart`)
1. Convert *now* to Africa/Cairo (`CairoTime.fromInstant`; EET UTC+2 / EEST UTC+3 DST from the IANA database —
   never the device zone, never a hard-coded offset).
2. For each Cairo day, `occurrencesForDay` builds concrete occurrences:
   - A liturgy matches a day by one-off `date` (Cairo calendar date) or by `weekday`.
   - Occurrence = `start` … `end`; `end ≤ start` ⇒ crosses midnight (+24 h); no end ⇒ start + 120 min.
   - **Season replacement:** a seasonal liturgy (`seasonKey`) counts only if its occurrence **starts inside** an
     active season window with that key (`isSeasonActiveAt`: `active` flag on and instant within
     `[startsAt, endsAt)`). Then, by `Season.replacesRegular` (PR 1, BUG-01):
     - **Full override** (`true`: Holy Week, Pascha, Nativity; also any season doc without the field): regular
       liturgies are dropped if they start inside the window of the season — **on every day of the window when the
       season has both `startsAt` and `endsAt`**, whether or not it has a service that day (ADR-053, sims r2 P1 N1:
       Good Friday fell back to the regular Divine Liturgy once the seed samples hid behind the owner's Thursday
       programme); an open-ended full-override season only on a day it has at least one valid service. Morning
       masses before an 18:00 season start remain. Replacement is decided on **all** seasonal services (e.g. Holy
       Week Pascha hours suspend weekday masses), then filtered by type.
     - **Additive** (`false`: fasts, the Maximus and Moses revivals, the Holy 50 Days): the regular schedule stays
       (ADR-050). A regular `mass` that starts inside the season's window is dropped only when one of the season's
       services that day is a `mass` that **overlaps it in time** (e.g. the 1 July feast liturgy `rev-moses-feast`
       supersedes Thursday's `thu-1` at the same hour), or is marked **`replacesDay`** (feast liturgy: every regular
       mass of that day goes); a regular `vespers`/`praise` is dropped only when it overlaps in time one of the
       season's services that day (e.g. Saturday vespers 18:30 vs the 18:30 revival service). Before PR 1 a revival
       erased every morning mass for 9 days and the next-mass card showed "no upcoming liturgies".
     - **Sample guards (ADR-050):** a `sample: true` seasonal service never supersedes a real (non-sample) regular
       service (only a sample one); it is skipped when a real seasonal service of any active season overlaps it
       (its full-override season still replaces the regular schedule that day); every sample of a season that has
       a usable real service (`seasonHasRealServices`: a start time, and a dated one starting inside the window) is
       left out; at the same start a real service sorts before a sample (`compareOccurrences`).
   - **Undated templates vs a dated programme (ADR-043, Holy Week sim B4):** on a day where a schedule-replacing
     season has dated services of its own (`seasonHasDatedServicesOn`), the undated (weekday) services of its key do
     not occur that day; the season list drops an undated service only when every such weekday in the window has
     dated services (`liturgyInSeason`). A season of templates only (the seed's Holy Week 2027) and additive seasons
     are unchanged.
   - `effectiveLiturgiesForDay` simply returns `occurrencesForDay(…, dayOffset: 0)`'s liturgies, so the two can never
     disagree.
3. Default types `{'mass'}` (vespers/praise/other ignored unless `types` given) — **except** that while a season that
   replaces the regular schedule is active, every service of that season counts whatever its type (the Holy Week
   hours are `other`; ADR-043, sim B1), and the card is titled «الصلاة القادمة» instead of «القداس القادم».
4. "Happening now": any occurrence of yesterday (past midnight) or today with `start ≤ now < end`.
5. "Next": first occurrence with `start > now`, today first, then up to **7 days** ahead (`lookAheadDays`).
6. Card shows: active season pill, happening-now strip, day label (today / tomorrow / in N days) + weekday,
   countdown "starts in Xh Ym" (today only), name, both-digit times, place, audience.
   The happening-now line is «name — place»: the free-text place, else the ADR-041 venue's name, and no dash when
   neither (`serviceWithPlace`, ADR-043 sim B2).
   Empty → «لا توجد قداسات قادمة خلال الأسبوع».
7. Refreshes every 30 s (`nowProvider`).

Tests: `test/domain_test.dart` "next mass" group (DST, midnight crossing, mid-day season start, inactive season, …),
"additive revival seasons" and "mass-schedule page lists" groups; `test/seed_test.dart` "next mass always resolves
on seed data" (**every day** 1 Nov 2026 → 1 Nov 2027, 366 days), "Holy Week 2027 dated services fall on their Cairo
day".

### Seasons (`seasons` collection)
Keys (`SeasonKeys.all`, rules `seasonKeyList()`): `holy_week` (أسبوع الآلام / البصخة), `pascha` (عيد القيامة),
`nativity` (عيد الميلاد), `epiphany`, `marian`, `fast` (general fast), `revival_maximus`
(نهضة القديسين مكسيموس ودوماديوس), `revival_moses` (نهضة الأنبا موسى الأسود), `summer` (allowed key, no season seeded),
and since ADR-051 `apostles` (صوم الرسل), `nayrouz` (النيروز وعيد الصليب — one key for 1–17 Tout), `kiahk`
(شهر كيهك), `great_lent` (الصوم الكبير), and since ADR-140 `jonah_fast` (صوم يونان — its own key so its three days are not
mixed with the generic `fast`). Themes: the fasting family → `fasting`, `nayrouz` → `resurrection`.
**Feast-night override (ADR-051):** `replaceDates` (≤ 10 `YYYY-MM-DD`): on those days an additive season replaces the
regular services starting inside its window (`Season.replacesOn`); other days stay additive.
**Weekday-shifted fasts (ADR-140):** `replaceWeekdays` (ISO 1..7, ≤ 7 unique): on those weekdays an additive season
replaces the regular services starting inside its window; the other weekdays stay additive. Great Lent shifts
Mon–Fri, Jonah's Fast Mon–Wed, while Saturday/Sunday keep the regular masses. `Season.replacesOn(day)` returns true for
`replacesRegular || replaceWeekdays.contains(day.weekday) || replaceDates.contains(ymd)`, and Dart `occurrencesForDay`
plus Node `planOccurrencesForCairoDay` / `doesSeasonReplaceOnDay` share it.
Seeded 2027 windows (Cairo): Nativity 6–7 Jan; revival Maximus 21–25 Jan; Holy Week 25 Apr 00:00 → 1 May 18:00;
Pascha 1 May 18:00 → 2 May 23:59; revival Moses 22 Jun → 1 Jul; since ADR-140 Great Lent 8 Mar → 23 Apr (Mon–Fri) and
Jonah's Fast 22–24 Feb (Mon–Wed) as switched-off `sample` templates. Seasons must be re-dated each year (admin).
Admin field «يستبدل الجدول العادي» (`replacesRegular`, missing = on): keep it on for feasts/Holy Week, switch it off
for evening revivals.

### Coptic feasts used in content
- Sts Maximus & Domadius: **14 Tuba** (Maximus) and **17 Tuba** (Domadius) = **22 & 25 January** (one day later in a
  Gregorian leap year, e.g. 2028).
- St Moses the Black: **24 Paona** (martyrdom) = **1 July**.
- Nativity 7 Jan (eve liturgy 6 Jan night); Nativity Fast from 25 Nov; Palm Sunday 25 Apr 2027; Pascha 2 May 2027.
- Annual revivals: 5 days in January ending 25 Jan; ~10 days ~22 Jun → 1 Jul.

### Alerts (`visibleAlerts`, `lib/domain/rules.dart`)
Shown only when `active` and now ∈ `[startsAt, endsAt]` (open-ended if null); sorted by `priority` desc, then most
recent `startsAt`. In `admin_schema.dart`, `priority` (0–1000, higher shows first) is directly accessible in the basic form fields (not collapsed in advanced). Links: a single leading `/` = in-app route (`context.go`), `//…` or scheme = external. Public shortcut `/notices` redirects to `/notifications`.

### Phones (`normalizeEgyptianPhone`)
Accepts Arabic-Indic/Persian digits, spaces, parentheses, dots, hyphens/en-dashes/em-dashes (`\u2013`, `\u2014`), Unicode directional marks (`\u200E`, `\u200F`, `\u202A-\u202E`, `\u061C`), and `+20`/`0020`/bare `20` prefixes with or without a duplicate leading `0` (`ADR-179`). Valid: mobile `01[0125]` + 8 digits, Cairo `02` + 8, Alexandria `03` + 7, other governorates `0[4-9]` + 7–8, 5-digit hotlines `1xxxx` (all matching `firestore.rules` `^[0-9+]{5,15}$`).
`isEgyptianMobile` gates WhatsApp buttons.

### Contact form (`validateContactForm`, `ContactRateLimiter`, `ContactForm`, rules)
- Name 2–80 (whitespace collapsed); phone (valid Egyptian) **or** email required; email RFC-ish ≤ 254; message 5–1000. Split `ContactError` codes (`nameEmpty`/`nameTooShort`/`nameTooLong`, `messageEmpty`/`messageTooShort`/`messageTooLong`) render everyday Arabic copy with Arabic-Indic digits, `FocusNode` listeners validate name/phone/email/message inline on blur without scrolling or flagging empty optional fields, phone/message inputs show `helperText`, and booking categories with a sole remaining subtype (e.g. `condolence` under `weddingBookingOff`) auto-select it without overriding manual selections or restored drafts (`ADR-179`).
- Honeypot `Offstage` field: if filled, pretend success and send nothing.
- **Client throttle** (`ContactRateLimiter`, shared per session): ≥ 60 s between sends and ≤ 3 per hour → message
  «برجاء الانتظار N ثانية».
- **Server throttle** (rules): message + `meta/contact_rate {lastAt: serverTimestamp(), lastMsgId: <message id>}` in
  one batch; the rate doc may advance only every **10 s** globally and only together with a new message (SEC-01);
  rules re-validate every field; the public can never read messages.
- **Outcomes (`#111`, `ADR-108`):** sent; **online `permission-denied` 11 s once-retry**: when an online `submitContact` throws `permission-denied` (which may indicate a global 10 s `meta/contact_rate` collision or rules validation), `ContactForm` preserves the draft and `_sending = true` («جارٍ الإرسال…» / `"Sending…"`), waits 11 s with a disposal-safe timer, and retries **once** (`submitContact` mints a fresh Firestore document ID so `lastMsgId` validation succeeds without duplicating); if the single retry still fails, `ContactForm` reports once to Sentry (without PII/form text), shows `sendFailed` (clear error noting the draft remains in the form — never labeling `permission-denied` as "busy", since validation rejections such as length or stale category surface identically), keeps the draft intact (and only clears on retry success if `_formRevision == submittedRevision`), and re-enables Send; **queuedOffline** (`ContactSubmitStatus.queuedOffline`, PR 6F-2 / ADR-092): when `isOffline()` hints no connection, `FirestoreRepository.submitContact` polls `msgRef.get(Source.cache)` (never an active `.snapshots()` listener, since `contact_messages` denies public reads) until `hasPendingWrites` is true and returns `queuedOffline(msgId: msgRef.id, pendingCommit: commitFuture)`, keeping fields until synced, disabling Send (`Key('contactSendButton')`) while `hasPendingWrites`, and showing «محفوظة وهتتبعت أول ما النت يرجع — خلي التطبيق مفتوح» (`contactQueuedOffline`, `Key('contactQueuedStatus')`); `contactQueueProvider` persists a minimal SharedPreferences marker (`contactPendingMarkerKey` with `msgId` + `timestamp` ONLY, never message text/name/phone per ADR-034) cleared on sync or handled rejection, and on restart/reopen shows a dismissible `Key('contactUnverifiedNotice')` (`contactUnverifiedPrevious`) until `verifyPendingContactWrites()` (`db.waitForPendingWrites()` with 5 s timeout while online, since `firestore.rules` denies public reads of `contact_messages`) confirms flush or the visitor dismisses it; meanwhile `contactQueueProvider` continues listening to `pendingCommit` so if the server later rejects on sync (e.g. global `meta/contact_rate` 10 s throttle or rules), `ContactForm` surfaces a persistent `Key('contactQueuedError')` (`contactQueuedFailed`) banner, restores `ContactDraft` without overwriting user edits, and applies `_rateLimiter.recordSubmission`; **timeout** (15 s, PR 1 / BUG-06, updated in ADR-181): when `commitFuture.timeout(15 s)` fires while online (e.g. lie-fi), `FirestoreRepository.submitContact` checks `_waitForPendingWrite(msgRef)` in `Source.cache` first and hands locally queued writes off as `queuedOffline(msgId, pendingCommit)` (persisting `contact_pending_marker`, showing `contactQueuedOffline`, and observing late settlement via `_observePendingCommit`); only genuine unqueued timeouts absorb late commit errors (`commitFuture.ignore()`), propagate `TimeoutException`, record the 60 s cooldown, show «لم نتمكن من تأكيد الإرسال…» (`sendTimeoutRetry`) as an error, and **keep the visitor's text in the form**; unavailable (seed mode); failed.
- **Privacy notice + consent** (PR 3 of the review plan, FR-CT-06, Egyptian PDPL Law 151/2020): under the message
  field a notice (`privacyNotice`: name, contact details and message are read only by the church's authorized clergy
  and secretariat, solely to reply, never shared with anyone else; stored on Google Firebase, whose servers may be
  outside Egypt — disclosed after Codex review) and an **unticked** `CheckboxListTile` (`consentLabel`).
  `ContactFormInput.consented` (default `true` for non-UI callers; the form passes the box) → `ContactField.consent` /
  `ContactError.consentRequired` («برجاء الموافقة على إشعار الخصوصية لإرسال الرسالة») blocks sending and keeps the
  typed text. Consent is **not** written to Firestore (payload keys unchanged, rules untouched); the box is cleared
  after a successful send.
- **Categories (PR #18, ADR-028):** a «نوع الرسالة» dropdown (`Key('contactCategory')`, shown when more than one
  type is on) from `contactSettingsProvider` (`settings/contact`, else code defaults). The admin's stored list
  always wins over the defaults once it is read, even when the seeding check cannot answer, and the dropdown is
  re-keyed by the list of ids so a newly arrived list replaces the defaults in place (PR #23). **Hall booking**: occasion
  chips (`subtype-<key>`), a preferred date (`Key('preferredDate')`, date picker from today; `ContactError.dateInvalid`
  for a past / malformed date on the Cairo calendar), phone required (`ContactError.phoneRequired`), occasion
  required when the type has some (`subtypeRequired`). **Complaint / suggestion** with anonymous allowed: «إرسال دون
  ذكر الاسم» switch (`Key('anonSwitch')`): name / phone / email disappear, a hint says nothing identifying is stored
  and no reply is possible (`anonymousHint`), and the notice / consent switch to `privacyNoticeAnon` /
  `consentLabelAnon` (only the message text is stored; same Firebase disclosure). The anonymous payload is
  `{category, kind, anonymous: true, message}` only (`validateContactForm`).
- **Post-submit reset:** After a successful send, `ContactForm` clears all controllers, resets `_slot` to `null` (re-keying `KeyedSubtree` via `_resetCount` to reset the category dropdown to default), unticks consent, and completes autofill via `TextInput.finishAutofillContext(shouldSave: true)`.
- Not implemented yet: retention clean-up (12 months).

### Time formatting (`time_format.dart`)
`formatTimeLatin("06:30")` → `06:30 AM`; `formatTimeArabic("06:30")` → `06:30 ص` (Western digits + ص/م since PR 6E / ADR-090);
`formatRangeArabic` / `formatRangeLatin` return plain ranges (`08:00 ص – 09:30 ص` / `08:00 AM – 09:30 AM`), while `TimeRangeText` wraps rendered ranges in `\u2067…\u2069` / `\u2066…\u2069`; weekday names AR/EN (ISO index);
`formatDate` → `6 يناير 2027` (Arabic digits) / `6 Jan 2027`; `formatLooseDate` for priest dates.

### Katameros Daily Readings (`/readings/<date>`, `readings_page.dart`, ADR-058)
- Displays complete liturgical readings for any date: Matins Prophecies, Matins Gospel, Paul, Catholic Epistle, Acts, Synaxarium, Liturgy Psalm, Liturgy Gospel.
- **Scroll architecture & sliver virtualization:** Lazy `CustomScrollView` with `ScrollCacheExtent.pixels(500)` and flattened `SliverList.builder` using deterministic item keys (`_CommemorationItem`, `_SectionHeaderItem`, `_ReadingCardItem`, `_AttributionItem`), replacing legacy `SingleChildScrollView` + `Column` to guarantee stutter-free 60 fps rendering on lower-tier Android devices.
- **Collapsible header chrome (`AnimatedCrossFade`, `readingsChromeAnimator`, ADR-061, ADR-169, ADR-226):** `ReadingsPage.build` renders the shared header above the `Expanded` tab body inside `AnimatedCrossFade` (`readingsChromeAnimator`), driven by `readerFocusModeProvider` so chrome hides smoothly on downward scroll and returns on upward scroll or tapping any passage. `_buildHeader` applies 16 px top clearance inside `SafeArea` below `AppShell`'s hanging `SealTab`, keeps unified share actions (`shareReadingButton` + `readingsWhatsappShare`) in `readingsMoreMenu` across both tabs (no duplicate share buttons inside `dailyVerseCard`), and clamps UI controls text scale with `maxScaleFactor: 2.0` while reader body text scale clamps to `0.85x–2.5x`.
- **Scroll-synced section jump bar (`ReadingsSectionJumpBarDelegate`, ADR-169, ADR-226, ADR-239):** Slim pinned horizontal strip (`54px` extent) with `>= 48dp` touch-target chips (`pal.controlBorder` `>= 3:1` borders; Holy Week active chip unified to `pal.barEdge ?? pal.bar` with `pal.onBar`), narrow `38px` end fade with crisp `26×26` `<` circle (`readingsJumpBarStartFade` / `readingsJumpBarEndFade`) on overflow, live scroll-position anchor tracking (`_syncActiveOutlineFromScroll`), dedicated `ScrollController` auto-scrolling the active chip into view, collapse-aware active-section resync, and jump-bar-offset alignment (`_alignAnchorBelowJumpBar`) so jumped-to section banners never clip behind the sticky bar. The `fontSizeControl` pill keeps full `48px` height with zero-width vertical dividers (`أ- | 100% | أ+`).
- **Calm reading surface, slim status line & minimal controls (`ADR-107`, `ADR-220`, `ADR-226`):** One slim centered borderless status line at top (`_buildStatusLineContent`: tonal `readingsFastingStatus` badge via `formatReadingsFastStatus`, `readingsDateHeaderText` Gregorian date, `readingsCopticDateText` Coptic date, and inline `Icons.calendar_today_rounded` icon — two intentional centered lines on narrow widths `< 460px` with zero `·` separators) symmetrically flanked by RTL-aware `prevDayButton`/`nextDayButton` (`48×48`); tapping the date status (`pickReadingsDateButton` / `readingsDateHeaderTap`) opens the offline Coptic/Gregorian date picker (`ReadingsDatePickerDialog`, mirrored RTL year chevrons, `pal.controlBorder` cells). When viewing any date other than the current liturgical day (`liturgicalDayProvider`, 18:00 Cairo rollover), `_buildTodayPill` renders a centered `readingsHeaderTodayButton` pill directly beneath the nav row. Minimal controls row (`_buildMinimalControlsBar`) uses a deterministic single-row `LayoutBuilder` + `Row` (compact `< 370px` narrows `fontSizeReset` to `36px` and tab horizontal padding to `4px`, and ultra-narrow `< 332px` moves `readingDarkModeToggle` into `readingsMoreMenu` while keeping all tabs and buttons `>= 48dp`): quiet underline tabs (with label-only `FittedBox` scale-down), font size (`fontSizeControl` with `أ-`/`أ+` / `A-`/`A+` step labels and tabular-figure `fontSizeReset`), dark reading toggle (`readingDarkModeToggle`, hidden on dark occasion themes), and a compact `«⋯»` scrollable overflow sheet (`_openMoreMenu` / `readingsMoreMenu`: `readingDarkModeToggle` when moved at `< 332px`, `readingSpacingToggle` on the Katameros tab, `readingsCollapseAllButton` when `>= 2` sections are collapsible, `shareReadingButton`, and `readingsWhatsappShare`). Local dark reading mode and verse spacing persist via `installEnvProvider`, and local dark reading surfaces, date picker, overflow sheet, and passage menu wrap subtrees in a full dark `ThemeData` (`buildReadingsTheme`) with `>= 3:1` focus highlights and themed `TooltipThemeData`.
- **Dedicated font scaling control (`fontSizeControl`):** Stepped font scale from `0.85x` to `2.0x` (default `1.0x`, step `0.15`, with percentage badge and one-tap reset `fontSizeReset`) backed by `readingTextScaleProvider` and persisted to device storage via `InstallEnv` (`church_portal_reading_prefs`).
- **Editorial borderless passages, quiet occasion line & accessible long-press menu (`#121`, `ADR-106`, `ADR-226`, `ADR-239`):** The liturgical occasion («مناسبة اليوم») renders as a quiet typographic line, and each passage (`ReadingPassageCard`, `readingPassage_<section>_<index>`) renders directly on the full-width reading surface without nested cards or box borders — passage titles in church primary accent, bidi-isolated references (`formatBidiScriptureRef` in `lib/domain/bidi.dart`, wrapping Eastern-digit range dashes with LRM `\u200E` inside `\u2066...\u2069` and normalizing `,` → `،`, `ADR-105`, `ADR-239`), introductions/conclusions in a distinct second church color (darkened light `readingsNoteColor` lerp `0.48` / `script` terracotta in dark), `?` → `؟` in RTL verses, and generous vocalized Arabic line height (`1.9` paragraph / `2.1` line-by-line) verified overflow-free down to 320 px width at 2.0x scaling. Both Katameros passages and Daily Verse wrap text in `SelectionArea`, and each passage replaces inline copy buttons with an accessible long-press / right-click / keyboard (`ContextMenu`, `Shift+F10`, `Enter`/`Space`) / semantics (`SemanticsAction.longPress`) bottom sheet (`showReadingPassageMenu`) offering **«مشاركة»** (`passageMenuShare`, rich text + canonical URL via `shareOrCopy`) and **«نسخ»** (`passageMenuCopy`, via `copyTextWithFeedback`).
- **Adaptive focus reader mode (ADR-193):** Damped scroll listener with 40 dp hysteresis activates `readerFocusModeProvider` on downward scroll past 60 px offset, triggering `AppShell` to omit its `Scaffold.appBar` (`null` in focus mode so `Scaffold` preserves `MediaQuery.padding.top` for `ReadingsPage`'s `SafeArea`, keeping the pinned jump bar below the edge-to-edge system status bar on Android/iOS while leaving web unchanged) and hide `SealTab`, `UpdateBanner`, `LiveStreamBanner`, and `InstallBanner` for distraction-free immersion; restores chrome on upward scroll or route exit.
- **Background repaint isolation:**
  - `WarmBackdrop` (`lib/ui/widgets/golden.dart`) wrapped in `RepaintBoundary` for zero-cost raster caching of the clouds texture + color filter.
  - `HeroVideo` (`lib/ui/widgets/hero_video_io.dart`) wrapped in `RepaintBoundary` to isolate 60 fps video rendering from ancestor repaint layers.
- Arabic scripture text (Van Dyck) and English chapter:verse references (`refs-only`).
- Offline caching & two-tier live fallback via `ReadingsStore` (`fetchReadings` returning sealed `ReadingsFetchResult`: `ReadingsLoaded`, `ReadingsNotAvailable`, `ReadingsNetworkError`): checks memory and `SharedPreferences` (`church_portal_readings_<date>`), then fetches Tier 1 Hosting `/data/readings/<date>.json` (`8 s` timeout); on Hosting `404`/`410` (only — never after a `5xx`/timeout), falls back to Tier 2 live `https://api.katameros.app/readings/gregorian/<dd-MM-yyyy>?languageId=3` using `Accept: application/json`-only (CORS-safelisted simple GET) and pure-Dart `DayReadings.fromKatamerosApi` (`bibleBooksEn`, HTML fallback, `CopticDate.fromGregorian`), caching `200` results for offline reuse while **never caching 404s**. `ReadingsPage` separates `notAvailable` (`Icons.event_busy_rounded` + «العودة إلى اليوم» / "Go to today" when not on Cairo today, falling back to Retry on today) from `networkError` (`Icons.wifi_off_rounded` + Retry), resolving strings from deferred `readingsPageStrings` so AR ↔ EN toggles update error copy immediately. Automatic pruning removes dates older than yesterday; Android registers an unmetered periodic Workmanager job (`church_portal_readings_prefetch`, `ExistingPeriodicWorkPolicy.keep`) executing `prefetchUpcomingDays` for the **11-day** `Africa/Cairo` rolling window (`yesterday` through `+9` days).
- Accessible directly via the Home hero «قراءات اليوم» button (`heroReadingsButton`, `/readings/<liturgicalIso>` matching `liturgicalDayProvider.date`), the «اقرأ القراءات» action on the Today card (`/readings/<liturgicalIso>`, advancing after the evening rollover), permanent «قراءات اليوم» navigation links in the Home service directory, desktop bar, mobile drawer, and footer (`/readings`, always redirecting to today's Cairo civil date `/readings/YYYY-MM-DD`, preserving query parameters), or direct link `/readings/YYYY-MM-DD`. Calls `setDocumentRouteMeta` (`noindex` for invalid dates, `#114`) and when `_dateValid` is `false` (e.g., `/readings/2026-02-29`) skips fetching and shows `readingsInvalidDateNotice` with a «العودة إلى اليوم» button (ADR-133). Syncs tab taps (`katameros` / `verse`) to `?tab=` while preserving other query parameters. `ReadingsPage` preserves fixed-verse priority, renders an active seasonal verse as soon as `seasonsProvider` resolves without waiting on `dailyVersesProvider`, and holds a `CircularProgressIndicator` (`versesLoading`) in `_buildVerseTab` while `seasonsProvider` (when `seasonVerses` is non-empty and not in fixed mode) or `dailyVersesProvider` (deferred behind `ContentReady.whenIdle` on web, `ADR-126`) is still loading instead of prematurely showing a general verse or "No verse available for this day".
- Contact form (`ContactForm._pickDate`) uses the same Cairo date (`CairoTime`) for `firstDate`/`currentDate`/`initialDate` as submit validation.

### Notification Preferences & Reminders (`/notifications`, `notifications_page.dart`, ADR-057, ADR-064, ADR-065, ADR-067, ADR-101)
- Screen manages user notification channel subscriptions (`announcements`, `verse_daily`, `katameros_daily`, `seasons`, `feasts`), device quiet hours («ساعات الهدوء»), and personal reminders (`RemindMeButton`, «تذكيراتي»).
- **Quiet Hours UI & State (`PushPrefsNotifier`, `NotifyPlanner`, `PushMessaging`, ADR-101):**
  - `PushPrefsNotifier` (`lib/state/providers.dart`) exposes `setQuietHoursEnabled(bool)`, `setQuietHours(QuietHours)`, and `setRemindersRespectQuietHours(bool)`, persisting to `church_portal_push` (`QuietHours(from: '22:00', to: '07:00')`, `quietHoursEnabled: true`, `remindersRespectQuietHours: false`).
  - Between the notification-types card and «تذكيراتي», deferred `NotificationsPage` renders «ساعات الهدوء» / "Quiet hours": on iOS Web/PWA (`web && os == InstallOs.ios`), renders an info card with `notificationsIosFocusNote` because iOS WebKit ignores `silent: true`; on native Android, native iOS, and non-iOS Web, renders master `SwitchListTile` (`Key('quietHoursEnabledSwitch')`) with platform-specific explanation, responsive `Wrap` 12-hour AM/PM pickers (`Key('quietHoursFromBtn')`, `Key('quietHoursToBtn')`, rejecting `from == to` with a SnackBar), and secondary opt-in `SwitchListTile` (`Key('quietHoursRemindersSwitch')`, «تطبيق ساعات الهدوء على تذكيراتي» / "Silence my personal reminders during quiet hours"), while native iOS (`!web && defaultTargetPlatform == TargetPlatform.iOS`) additionally shows `quietHoursIosNativeNote` (`Key('quietHoursIosNativeNote')`) explaining that closed-app APNs alerts are presented directly by iOS and require Focus Mode to silence completely.
  - `clearAll()` preserves custom quiet-hours fields (`prefs.copyWith(types: const {}, ...)`).
  - On Web, `AppShell._initWebPush` reactively syncs changes to all quiet-hours fields via `pushEnv.syncQuietHours(...)` (`remindersRespectQuietHours` default `false` across `push_env*.dart`, `web/push_client.js`, and `web/firebase-messaging-sw.js` with `'22:00'` default start, evaluated against `Africa/Cairo` wall clock via `Intl.DateTimeFormat`).
  - On native platforms, `NotifyPlanner._listen` (`lib/state/notify_providers.dart`) replans local notifications on any `PushPrefs` change while guarding `_runTopicSync` on `types` or `lang` changes only; `PushMessaging.handleIncomingMessage` (`lib/data/push_messaging_io.dart`) reloads `SharedPreferences` (`sp.reload()`) and evaluates `shouldSilencePush` (`lib/domain/notify_plan.dart`) against stored `PushPrefs` in `Africa/Cairo` time inside a fail-open `try/catch` (defaulting `isSilent = false` on error so alerts are never dropped) and posts silenced remote FCM pushes on dedicated Android channel `NotificationChannels.announcementsSilent` (`'church_announcements_silent'`, `Importance.low`, `playSound: false`, `enableVibration: false`, `silent: true`); background APNs alerts when the native iOS app is closed are presented directly by iOS without invoking `handleIncomingMessage`.
- **Honest reminder permission gate (`remind_me.dart`, `reminder_sheet.dart`, ADR-147):** `RemindMeButton` and `_ReminderConfigSheet` read `pushPermissionProvider` and `pushPrefsProvider` (`NotifyType.reminders`). When delivery is inactive, the sheet shows a calm amber inline notice with one-tap «تفعيل الإشعارات وحفظ التذكير» ("Enable notifications & save") or quiet «حفظ بدون تنبيهات الآن» ("Save without alerts for now"), or links to `/notifications` when blocked; `RemindMeButton` shows «محفوظ — الإشعارات متوقفة» ("Saved — notifications paused") instead of the gold active badge until delivery is active. `MyRemindersSection` supports tap-to-edit (`showReminderSheet(..., existing: r)`) and a 10-second Undo `SnackBar` on delete/swipe.
- **State-gated `/notifications` UX (`notifications_page.dart`, ADR-147):** Collapses the redundant static explainer and status card into one state-driven hero card, uses visitor-facing heading `visitorPushTypesTitle` («اختر التنبيهات التي تريدها» / "Choose the alerts you want") instead of `adminPushTypesLabel`, removes inline padlock emojis and raw arrow characters in favor of `Icons.lock_outline` and numbered steps, disables type switches and Quiet Hours controls (`canConfigurePush`) when blocked/unsupported with `Key('notificationsLockedHint')`, and requires `AlertDialog` confirmation before «إيقاف كل الإشعارات» and «مسح السجل».
- **Streamlined flow (ADR-064):** Persistent OEM battery optimization card («حالة الإشعارات وتحسين البطارية») has been removed from `notifications_page.dart`, allowing the screen to flow directly from the overall status banner to channel preferences and reminders without clutter.
- **Native Multi-Platform Support (ADR-067):**
  - `lib/core/push_env.dart` routes `dart.library.io` to `lib/core/push_env_io.dart` (`PushEnvIo`), wiring `LocalNotifier` across Android, iOS, and macOS (instead of falling through to `push_env_stub.dart`); `TargetPlatform.linux` reports `isSupported == false` (displaying `notificationsUnsupportedApp` cleanly) because `flutter_local_notifications` lacks Linux `zonedSchedule`, while `showInstant` keeps `LinuxNotificationDetails`.
  - `_NotificationsPageState` refreshes native permission via `WidgetsBindingObserver` (`AppLifecycleState.resumed`) and initial post-frame check, exposes `openSystemSettings()` and «التحقق من الإذن مجددًا» when denied, triggers device test notifications via `showLocalNotification()`, and displays the `/notifications/battery` health link on Android only.
  - On iOS, `capPlanForPlatform` caps scheduled & stored plans to the earliest 64 entries (`iosPendingNotificationCap`, matching `UNUserNotificationCenter`'s limit) and `NotifyPlanner` replenishes omitted entries on app resume via `AppLifecycleListener`.
  - `AppShell` triggers native `notifyPlannerProvider.scheduleReplan(Duration(seconds: 2))` on startup and drains any queued `_pendingNotificationRoute` from cold-start local/FCM launches (`getLaunchPayload()`, `getInitialMessage()`), mapped cleanly by pure-Dart `notificationRouteFromPayload` (`/readings/<date>?tab=verse|katameros`, `/mass-schedule`, `/church-education/<id>`, or validated `/...` links).
  - `notify_providers.dart` listens to `localeProvider` changes to keep `pushPrefsProvider.lang` in sync.
- **Explicit Web Push Permission Prompt (ADR-065):**
  - On web viewports when `permission == 'default'`, a dedicated primary action card is rendered with an explicit «السماح بإشعارات المتصفح» / "Allow browser notifications" button.
  - Zero automatic `Notification.requestPermission()` calls are made on initial page load (adheres strictly to user-gesture browser security policies).
  - Toggling any notification channel switch while unpermitted prompts for permission reactively in the tap handler before activating the switch.
  - Granting permission retrieves the FCM web registration token via `WebPushRepository` and immediately flushes active topics to Firestore `push_queue` while seeding `syncQuietHours(...)`.
  - Toggling switches or clearing notifications triggers `_syncWebPush` to keep topic state aligned; `AppShell` also seeds `syncQuietHours(...)` for existing active tokens and listens reactively to reminders, locale, and `pushPrefs` on web via deferred `web_push.loadLibrary()`.
- **In-App Browser & WebView Mitigation (ADR-065):**
  - Detects restricted in-app browser WebViews (Telegram, WhatsApp, Facebook, Instagram, TikTok, and Android `; wv`).
  - Displays a high-visibility warning card detailing that in-app browsers do not support push notifications, equipped with a one-tap «نسخ الرابط للمتصفح» (Copy link) button and clipboard feedback.
- **iOS Safari PWA & Standalone Transition (ADR-065):**
  - In a standard Safari browser tab on iOS, Web Push is blocked prior to PWA installation; the screen renders a 3-step "Add to Home Screen" visual guide.
  - Once launched from the Home Screen (`isStandalone == true`), the page seamlessly transitions to expose the Web Push permission prompt card and channel switches.
- **Denied Permission Recovery (ADR-065):**
  - When `permission == 'denied'`, the screen branches instructions by platform (`NotificationsPage.blockedInstructionsKey`: Android Chrome, desktop browser, iOS/iPadOS PWA, native Android/iOS) and renders a «التحقق من الإذن مجددًا» / "Check permission again" button to re-evaluate without reloading.
- Standalone OEM battery health diagnostics remain available on the dedicated route `/notifications/battery` on Android (`notification_health_page.dart`, ADR-058, ADR-062; non-Android platforms redirect to `/notifications`).
- **Web Push Local Inbox (`_WebPushInboxSection`, `notifications_page.dart`):**
  - On web (`isWeb == true`), once IndexedDB `readInbox()` finishes loading (`!_loading`), always renders «سجل الإشعارات المستلمة» regardless of `Notification.permission`: when empty, displays the bordered `notificationsInboxEmptyCard` («لا توجد إشعارات سابقة في هذا المتصفح.» / "No previous notifications in this browser.") and hides «مسح السجل» (`notificationsInboxClearBtn`); when populated, renders items and the Clear button; hides completely on non-web (`isWeb == false`); rebinds `inboxEvents` in `didUpdateWidget` if `pushEnv` changes and deduplicates incoming items by non-empty `nid`.
- **Offline Banner & Admin Offline Hint (PR 6F-2 / ADR-092):** `OfflineBanner` (`lib/ui/widgets/offline_banner.dart`, `Key('offlineBanner')`) is a `ConsumerWidget` watching `connectivityProvider` (`ConnectivityEnv` hint only) inside `AppShell` and web-only `AdminDashboard` (`adminOfflineBanner`). Offline in `/admin` is a banner hint only — there is **no** connectivity-based write lock (`navigator.onLine` has false positives), existing server-ack timeouts are the guard, and `formatAdminError` (`admin_validators.dart`) maps `TimeoutException` to `adminTimeoutError`. Failed native FCM topic sync (`pendingTopicSyncKey`, written solely in `PushMessaging.updateSubscriptions` with a 20 s per-topic timeout) retries once per `offline -> online` transition or app resume (`AppLifecycleListener`) via `NotifyPlanner` (`notify_providers.dart`).

### Notification Health & OEM Guidance (`/notifications/battery`, `notification_health_page.dart`, ADR-058, ADR-062)
- Screen uses unified `PageBody` + `PageHeader` (ADR-062, `INV-NAV-01`; no nested `Scaffold` or custom top bar) with localized strings registered via dedicated deferred string table `notificationHealthStrings`. `parentRouteOf('/notifications/battery')` routes back to `/notifications` with tooltip «العودة إلى الإشعارات» / "Back to Notifications".
- **Live refresh, Exact Alarms Fix & web guard (ADR-147):** Mixes `WidgetsBindingObserver` into `_NotificationHealthPageState` to re-run `_runDiagnostics()` on `AppLifecycleState.resumed`, adds a manual refresh `IconButton` (`Key('healthRefreshBtn')`), wires `actionKey: 'exact_alarms'` on the Exact Alarms row with consistent "may arrive a few minutes late" copy, and renders a phone-app-only notice (`Key('healthWebOnlyNotice')`) on web (`kIsWeb`) instead of Android OEM accordions.
- Diagnostic check for Android background delivery: notification permissions, exact alarms capability (defaulting to `null` / neutral unknown until the channel answers), battery optimization exemption, and background replenishment worker recency (< 48 hours).
- OEM vendor detection (Xiaomi/Redmi/POCO, Oppo/Realme/OnePlus, Vivo/iQOO, Huawei/Honor, Samsung, Other).
- Step-by-step guidance tailored to the user's phone brand with one-click intent launcher buttons (`church_portal/device` platform channel) falling back to App Info settings.

### In-App Update Banner (`UpdateBanner`, `UpdateSheet`, `app_updater.dart`, ADR-058)
- Native Android app fetches `/app/android/version.json` when `installApkBuild` > its own build. The download is the device ABI (`arm64-v8a` when the phone lists it, else `armeabi-v7a`), because those splits use versionCodes `2000+build` and `1000+build`. The package installer runs only when the APK certificate matches the installed app (ADR-068). apk-v1.0.0's debug certificate does not match later releases.
- If a newer build is published (`installApkBuild > currentBuild`), a dismissable bottom banner appears.
- If `currentBuild < minSupportedBuild`, the update is mandatory and non-dismissable.
- Tapping «تحديث الآن» opens `UpdateSheet` displaying Arabic release notes, file size, download progress bar with speed/percentage, and triggers APK installation via Android `FileProvider`; forced updates wrap the sheet in `PopScope(canPop: false)`, and resuming from Settings in `permissionNeeded` re-checks `canRequestPackageInstalls()`.
- Streaming download supports HTTP `Range` resume on network dropouts, verifies SHA-256 hash before renaming `.apk.part` to `.apk`, bounds manifest and download connection/response headers by `PlatformAppUpdater.manifestTimeout` (`8 s`), and bounds the download stream by `PlatformAppUpdater.downloadIdleTimeout` (`30 s` per-chunk idle timeout, PR 6F-2 / ADR-092).
- **Manifest & download validation (PR-24.1):** `_fetchSingleManifest` validates responses with `parseAppReleaseManifestJson`; `_fetchManifestWithFallback` returns the winning manifest `Uri` and `checkForUpdate` binds root-relative `/app/android/...` URLs to that winning host before returning `UpdateDecision` (`resolveReleaseDownloadUri`, with `defaultManifestUrl` origin fallback for direct `downloadUpdate` calls). `decideUpdate` returns `UpdateDecision.none` for unsafe URLs, `size <= 0`, or empty `sha256`, and `downloadUpdate` validates all three before stale cleanup or cached-file checks and guards progress ratio division.

### Latest App Release Section (`AppLatestReleaseCard`, `AppLatestReleaseSection`, `AppReleaseSource`, ADR-243)
- Single source of truth: reads strictly from the live `/app/android/version.json` manifest (no hardcoded version numbers anywhere).
- Public `HomePage` renders deferred `AppLatestReleaseSection` (`_DeferredHomeSection` via conditional `app_release_section_slot*.dart`) **only on mobile web (`kIsWeb` and `width < 600`)**, gated by both `Sections.appRelease` and `installSettings.enabled` (hidden completely on native/Android builds `!kIsWeb` and on tablet/desktop web widths `>= 600` with zero spacing/gap and without fetching), with poster styling (`PosterSectionHeader`, `PosterSurfaceCard`, `PosterStatusBadge`, `PosterStateCard`), version badge (without build number badge), Cairo publish date (`formatReleasePublishedAt`), and `>= 48px` download buttons labeled «هاتف جديد» (`New phone`) and «هاتف قديم» (`Older phone`) with file sizes validated via `isSafeReleaseDownloadUrl`.
- `InstallBanner` derives its Android APK action selection, version, sizes, and download URLs strictly from `appReleaseManifestProvider` (gated by `Sections.appRelease`; zero fallback to legacy `settings.androidUrl` / `settings.androidUrl32` / `settings.apkVersion` / `settings.apkSizeMb`). `Footer` / drawer `launchInstallEntry` (in `lib/ui/widgets/install_entry.dart`) also prefers the live manifest when loaded.
- Loading shows `PosterStateCard.loading`; HTTP errors, timeouts, malformed JSON, or HTML SPA fallbacks show a calm `PosterStateCard.error` card with Retry and zero fabricated version data.

### Android Native Shell (`app_shell.dart`, `router.dart`, ADR-058)
- Route `/admin` is completely compiled out when `!isWeb`.
- `PopScope` intercepts device back buttons: detail routes return to parent listing (`parentRouteOf`), `/notifications/battery` returns to `/notifications` (ADR-062), subpages return to `/`, and pressing back on `/` shows a toast «اضغط مرة أخرى للخروج من التطبيق» exiting if tapped again within 2 seconds.
- Single back arrow invariant (`INV-NAV-02`, ADR-062): phone viewports display exactly one back arrow located in `AppShell.leading`; `ItemDetailPage` hides its in-body back link on mobile and only displays it on desktop (`shellIsWide(context)` >= 1024 unscaled text width).
- Assistant page on Android native displays a clean redirect card with a button opening the web assistant at `https://maximos-domadios-church.web.app/ask` in the external browser.

### Admin Notification Manager & Remote FCM Push (ADR-059, ADR-067)
- **Administrative control plane:** `/admin` → «التطبيق والإشعارات» provides full configuration for the 6 notification types (`announcements`, `verse_daily`, `katameros_daily`, `seasons`, `feasts`, `reminders`).
- **Template management:** Admin can configure custom send times, lead days, and Arabic/English title/body templates with dynamic placeholders (`{verse}`, `{ref}`, `{reading}`, `{season}`, `{days}`, `{feast}`, `{event}`, `{time}`, `{place}`, `{lead}`, `{date}`). Live character counters and placeholder validation prevent invalid drafts.
- **Schedule queue:** Admins can draft and schedule up to 20 remote push broadcasts targeting `'all'`, `'app'`, or `'web'` with deep links (`/liturgies`, `/readings/...`, etc.).
- **Deletable non-sending rows:** Non-sending rows (`draft`, `ok`, `partial`, `error`, `unconfirmed`, `expired`) can be deleted at any time so the 20-row limit never deadlocks.
- **Retry cloning:** Partial or errored rows can be cloned into new drafts with targets automatically narrowed to the failed platform (`web` or `app`).
- **Cloudflare Worker sender:** Runs cron `*/15 * * * *`, queries `settings/notifications` via `:batchGet`, claims due rows, mints RS256 JWT, sends up to 16 FCM messages (including iOS `apns` alert payload + priority headers) within ≤ 25 subrequests, verifies `'reminders'` in `features.pushTypes` (treating explicit `[]` as disabled), and commits delivery status. Spark quota protected (~197 reads/day).
- **Client FCM guard:** Native background handler initializes `WidgetsFlutterBinding`, Firebase, and `FlutterLocalNotificationsPlugin` when running in a headless isolate (without overwriting main-isolate tap callbacks when `plugin == null`), disables duplicate iOS foreground `aps.alert` presentation, drops incoming FCM messages matching local types to eliminate duplicates, uses a 100-item ring buffer (`seen_nids`), shares `event:X` notification slots within ±60 minutes across Android and iOS/macOS Darwin details, and routes non-empty payloads via `notificationRouteFromPayload`.

### Web Push, Installed iPhone PWA & Web Reminder Planner (ADR-060, ADR-067)
- **Zero casual visitor overhead:** 0 bytes Firebase Messaging JS, no push service worker registered on normal visits, deferred bundle loading (`web_push_repository.dart` loaded via `deferred as web_push`).
- **Isolated SW scope & Chrome Android fallback (`web/push_client.js`, `push_env_web.dart`):** Registers `firebase-messaging-sw.js` under `FIREBASE_MESSAGING_SW_SCOPE = '/firebase-cloud-messaging-push-scope'` (avoiding collision with Flutter's `'/'` service worker) using `waitForSwActivation` (`skipWaiting()` + `clients.claim()`) and cached Firebase Messaging SDK, falls back to SW `showNotification` when `new Notification(...)` throws `TypeError` on mobile Chrome, and catches SW `getRegistration`/`register`/`showNotification` rejections in `test()` so `Notification` fallback runs cleanly.
- **Safari iOS 16.4+ PWA support:** `manifest.json` configured with `"id": "/"` and `"scope": "/"`, monochrome badge (`badge-72.png`), and standalone display mode. On iOS Safari in a browser tab, `/notifications` displays an install-first guide card explaining that iOS requires adding the app to the Home Screen before Web Push notifications can be received.
- **In-App Browser detection:** Detects embedded WebViews (Facebook, Instagram, Telegram) and renders a prominent warning with a one-tap «نسخ الرابط» (Copy link) button and Safari/Chrome open guidance.
- **Focus mode & quiet hours:** Plain service worker (`firebase-messaging-sw.js`) defaults overnight quiet hours to `'22:00'`–`'07:00'` and `remindersRespectQuietHours: false` (aligned with `web/push_client.js` and Dart `PushPrefs`), adding `silent: true` without dropping notifications (matching both singular `'reminder'` and plural `'reminders'` bypass unless `remindersRespectQuietHours === true`), ensuring compliance with WebKit's background push termination policy.
- **Web Reminder Planner & Condition FCM Reminders:**
  - `ReminderSheet` clamps single-occurrence leads with `isWebLeadTooSoon` (40-minute minimum window on web; recurring «كل مرة» reminders skip the past-lead check) and displays honest delay copy («قد يصل التنبيه قبل الموعد بـ ١٥ دقيقة أو بعده بقليل حسب جدول الخادم») plus alternative Google Calendar (`singleCalendarUrl`) and RFC 5545 `.ics` export (downloaded via `Blob` + `<a download>` in `ics_download*.dart`, both including weekly `RRULE` when recurring).
  - Zero-lead ("at service time") triggers a warning badge explaining server cron latency.
  - Cloudflare Worker Cron 3 (`tool/push_reminders.js`) compiles visible, non-soft-deleted (`!isSoftDeleted`, mirroring Dart `deletedAt != null`) weekly liturgies, meetings, and special day events (normalizing Firestore `timestampValue` dates via `toCairoIsoDate`, filtering Cairo active seasons, and applying `undatedSuppressedOn` / `seasonHasRealServices` parity) into `meta/push_plan` with valid `/mass-schedule` and `/church-education/<id>` deep links; `tool/push_daily.js` likewise skips soft-deleted seasons (`isSoftDeleted` in `tool/firestore_rest.js`) and runs `purgeExpiredTrash` (`0 15,16 * * *` Cron 4) using `:batchWrite` and `admin_revisions` `pageSize=300` within a shared `45`-subrequest Cron 4 ledger (`PR-24.7b`: Cron 4 skips trailing `refreshAssistantGrounding` whenever trash cleanup executed writes or `< 13` subrequests remain, while `tool/assistant_grounding.js` matches client `\u001f`/`\u001e` block decode and wedding/fasting lockout parity).
  - Cloudflare Worker Cron 1 sends due reminders targeting web reminder topics (using FCM boolean topic condition `'<recurring>' in topics || '<once>' in topics` when both recurring and single-occurrence subscribers exist).
- **IndexedDB Web Inbox:** Plain service worker stores incoming notifications in IndexedDB (max 30 items) with a visible notification guarantee. Visitors can view past notifications on `/notifications` and clear inbox history.

### Unified Donations (`/donations`, ADR-228 / ADR-229)
- **Deferred public route (`lib/ui/pages/donations_page.dart`):** Loaded via deferred chunk (`router_pages_web.dart`, listed in `tool/check_web_bundle.mjs` `DEFAULT_DEFERRED_MODULES`) with isolated `donationsPageStrings` registered in `initState()`. `/page/donations` redirects to `/donations` preserving query params (e.g. `?lang=en`).
- **Single unified church giving view:**
  - Regardless of how many published documents exist, `/donations` always renders `_DonationDetailView` directly for the first usable published document by `order` (`publicDonationCategories(cats).first`), with unified subtitle copy, no category cards, no category selector, and no "all categories" back button. `?cat=` is ignored for selecting between documents.
  - Detail view shows a `Key('donationsShare')` action that calls `shareOrCopy` with a BiDi-isolated formatted transfer summary (`formatDonationShareSummary` in `lib/domain/donations.dart`) and canonical `/donations` URL, optional `FittedCover` gated on `image != null && showImages`, optional `Key('donationWarningBanner')`, method count pill (`Key('donationDetailMethodCount')`) with grammatically accurate Arabic pluralization via `donationMethodCountKey` (0, 1, 2 dual, 3–10 plural, 11+ singular accusative) and Western digits `0-9` (`_formatMethodCount` uses `count.toString()` directly, `PR-24.5`), stacked `Key('donationMethod-<i>')` cards with LTR `SelectableText` + `>= 48x48` copy buttons for `value` and optional `iban` (`Semantics(liveRegion: true)` feedback auto-resetting after 2 s and resetting if the displayed document changes), an inline `>= 48x48` Open link button (`Key('donationOpen-<i>-value')`) calling `openUrl` strictly for valid `https://` method values (`isHttpsPaymentUrl`), and a bottom display-only disclaimer (zero amount selectors, progress bars, or checkout controls).
  - Admin `/admin` donations (`CollectionListScreen`) manages a single setup: `+ Add` (`_openNewDonationChooser`, offering a blank entry or 1 unified church giving starter template from `donationCategoryTemplates()` with zero hardcoded church copy or account numbers) is only shown when no active donations document exists and is hidden once a document exists (`_undo.onChanged` keeps `_hasDonationDoc.value` synced against `_lastDonationDocs` so `+ Add` updates immediately on delete/Undo/restore, `PR-24.5`), and both `_restoreFromTrash` and `SoftDeleteUndo._undoAll` (via `undoConflict`) block restoring a `donations` document while another active (published or hidden) `donations` document exists (`restoreDonationsConflict` SnackBar, `PR-24.5`).
- **Payment brand marks (ADR-233):** InstaPay and Vodafone Cash badges (`donationMethodBadge-<i>`, keys `donationMethodLogo-instapay` / `donationMethodLogo-vodafone_cash`) show `assets/images/payments/instapay.png` and `vodafone_cash.png` at 30 logical px (`BoxFit.contain`, `semanticLabel` = the type label) before the label. `_kInstapayTint` / `_kVodafoneTint` stay the badge fill and border. Bank, wallet, and other types keep their Material icons. Credit: `ASSETS_CREDITS.md`.
- **Navigation & SEO:** Wired in `AppShell` (`navItems` drawer + `_ServicesMenu`), `Footer` (`common.dart`), `builtInLinkTargets` (`custom_content.dart`), `sitemapStaticPaths` (`sitemap.dart`), `document_lang.dart` (`routeTitleKeyForPath` and `_staticRouteHeadMeta`), and `tool/gen_og_shells.mjs` (`STATIC_ROUTE_META`).

