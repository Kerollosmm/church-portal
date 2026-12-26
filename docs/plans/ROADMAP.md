# Church Portal — Master Roadmap (2026-12-26 Re-Baseline, Phases 24–29)

> **Baseline:** `origin/main` @ `e4e2f603` (PRs `#531`–`#539` merged; Latest ADR: `ADR-243`; Phase 23 shipped and deployed live)
> **Bundle Ceiling:** `main.dart.js` gzip `-9 <= 1,162,000 B`, `0` deferred-chunk leaks (`tool/check_web_bundle.mjs`)
> **Sources:** `loops-1-19-agreed.zip` (`157` agreed insights across Loops 1–19) + live Stitch workspace `fe2eaa38-1637-4843-928d-1f3019465e99` (`18` Dec 25–26 insights + `9` Dec 21 active P0 guard insights) = **`184` distinct tracked insights**; `120` insights in 11 archived/deleted loops excluded
> **Archives:** Previous `2026-12-14` `ROADMAP.md` and superseded `phase15/`–`phase22/` plans archived under [`_archive/2026-12-26/`](_archive/2026-12-26/README.md) (earlier `2026-12-11` baseline remains in [`stitch-roadmap/README.md`](stitch-roadmap/README.md))

---

## 1. Hard Constraints & Platform Quotas

- **Branch, CI & Merge Policy (`AGENTS.md`, `hark-workflow`):** Never commit or push directly to `main`; never force-push. Squash-merge only after exact head SHA CI is green (`flutter analyze`, `flutter test`, `tool/rules_test`, `python3 tool/gen_seed.py`, `node tool/check_web_bundle.mjs`), CodeScene (`code_health_review` + `pre_commit_code_health_safeguard`) passes, and SonarCloud duplication is `<= 3%`.
- **Deploys & Owner-Only Commands:**
  - `.github/workflows/deploy.yml` runs `deploy-rules` automatically on merge to `main` (verified live on `PR-23.3` `#535` and `PR-23.7` `#539`). Merging `PR-24.6` triggers the rules deploy.
  - `npx wrangler deploy` (Cloudflare Worker) and `seed_firestore.js --force` are strictly owner-only manual commands; never run by agents or CI.
- **Free-Tier Quotas:**
  - **Firebase Spark:** `50,000` reads/day; no Blaze upgrade / Identity Platform MFA.
  - **Cloudflare Workers Free:** `50` subrequests/invocation; `1,000` KV writes/day; no Durable Objects; no extra Workers.
  - **Firestore Rules (`ADR-099`):** `<= 1,000` expressions and `<= 10` document accesses (`get`/`exists`) per request; branch on `'key' in changed` / `changed.hasOnly(...)` and cover worst-case documents in emulator tests.
  - **Web Bundle:** `main.dart.js` gzip `-9 <= 1,162,000 B`; `0` deferred-chunk leaks; secondary UI stays deferred-loaded.
  - **PR Size:** `<= ~400` non-test lines per PR.
- **Privacy & Docs:**
  - **`ADR-034`:** Never send form text, assistant questions, user IDs, emails, IPs, or query strings to Sentry; preserve `settings/features.errorReporting` kill-switch.
  - **`ADR-035`:** Update `docs/memory-bank/`, Arabic `documentation/`, and active `STATUS.md` in the same PR.
- **Locked Product Decisions:** Western numerals (`0-9`) site-wide; no Gallery; English stays disabled; zero `/donations` payment account, copy, or seed edits; never re-introduce `seasonsProvider` onto `/ask` or `/search`.

---

## 2. Owner-Gate & Prerequisite Table

| Item | Gate Type | Dependency / Trigger | Owner Action Required |
| :--- | :--- | :--- | :--- |
| **`PR-24.5` (`6a48eb72`, `c6a54506`)** | Lane B (defensive `/donations` code) | After `PR-24.4` | Approve PR diff (confirm zero payment account, copy, or seed edits) before squash-merge |
| **`PR-24.6` (`firestore.rules` batch)** | Lane B (auto-deploys rules) | **Strictly after `PR-24.3`** | Approve rules diff before squash-merge (merge triggers `deploy.yml` `deploy-rules`). Optional post-deploy hygiene: run Owner Orphan Sweep in `/admin` for legacy `refs: null` media (`38e1a1ed`) |
| **`PR-24.7a` + `PR-24.7b` (Worker batch)** | Lane B (manual Worker deploy) | `PR-24.7b` after `PR-24.7a` | Approve both PRs; run **one** manual `npx wrangler deploy` after `PR-24.7b` merges |
| **`dev` & Open PR `#540` (`156a035d`)** | External branch sync (non-blocking) | Separate from Phase 24 | Fast-forward `dev` (`89d65e10`) to `origin/main` (`e4e2f603`) and rebase PR `#540` (`c69d3821`, `/readings` files only — zero overlap with Phase 24) |

---

## 3. Shipped Baseline — Phase 23 (`#533`–`#539`, Deployed Live)

All seven Phase 23 PRs merged on `origin/main` (`e4e2f603`) and deployed live via `Deploy to Firebase and Cloudflare` (verified on `PR-23.3` `703c059f` and `PR-23.7` `e4e2f603`).

| PR | Commit / PR | Loop 02 Insight IDs | Summary |
| :--- | :--- | :--- | :--- |
| `PR-23.1` | `037c82dd` (`#533`) | `91593d60` | Owner sweep includes `donations`; fail closed on incomplete scans |
| `PR-23.2` | `b3af6403` (`#534`) | `dfc2dc2d` | Non-prod `/admin` warning banner and notification write block |
| `PR-23.3` | `703c059f` (`#535`) | `7834b299`, `d334a58f` | 14d `auth_time` rule ceiling, URL parity (`/news`), church/media/revisions hardening & owner gates |
| `PR-23.4` | `6df586fc` (`#536`) | `90952474` | Actionable locale-reactive auth errors, Spark MFA catch, `scrubText` |
| `PR-23.5` | `73bddb72` (`#537`) | `604a123b` | 30m/8h shared & 14d personal session ceilings, clock-skew-safe age, fail-closed sign-out |
| `PR-23.6` | `a50b9f55` (`#538`) | `e16fe66a` | Scoped `sessionStorage` draft autosave (11 collections + non-donation `pages`), 7 wipe paths |
| `PR-23.7` | `e4e2f603` (`#539`) | `78b1946a` | `AdminRepository` tests, web-guard port tests, helper coverage, tap-target fixes |

---

## 4. Active Phase 24 — Critical Hardening (`PR-24.1`–`PR-24.8`)

Full plan, locked decisions, dependency DAG, pitfalls, and per-PR specs live in [`phase24/PLAN.md`](phase24/PLAN.md) and [`phase24/STATUS.md`](phase24/STATUS.md). `PR-24.7` is split into `PR-24.7a` and `PR-24.7b` to stay under `~400` non-test lines/PR before one manual `npx wrangler deploy`.

| PR | Wave | Lane | Canonical IDs (incl. Subsumed) | Est. Lines | Bundle / Cost | Depends On | Spec |
| :--- | :--- | :--- | :--- | ---: | :--- | :--- | :--- |
| **`PR-24.8`** | Wave 0 | Docs | Re-baseline + 184-ID matrix | docs | `0 B` / `0` reads | — | `docs/phase24-plan` |
| **`PR-24.1`** | Wave 1 | Lane A | `b66562a0` (`+30be3bf9`), `4fee59d6`, `d5fbafc4` | ~105L | `-389,982 B` static / `0` reads | — | [PR-24.1](phase24/PR-24.1-public-leaks-updater-dead-assets.md) |
| **`PR-24.2`** | Wave 1 | Lane A | `d2087574`, `15dbbb4e` (client), `70571845` (`+f8fea6a9`) | ~115L | `0 B` / `0` reads | — | [PR-24.2](phase24/PR-24.2-seasons-safety-wedding-lockouts.md) |
| **`PR-24.3`** | Wave 1 | Lane A | `3d7ee988`, `7a256c36`, `f4371fd7` | ~120L | `0 B` / `0` reads | `PR-24.2` | [PR-24.3](phase24/PR-24.3-admin-revisions-drafts-season-atomicity.md) |
| **`PR-24.4`** | Wave 2 | Lane A | `c142d541`, `033bbdc9`, `208600e5` | ~150L | `0 B` / `0` reads | — | [PR-24.4](phase24/PR-24.4-admin-concurrency-lockout-restore.md) |
| **`PR-24.5`** | Wave 2 | Lane B | `6a48eb72`, `c6a54506` | ~35L | `0 B` / `0` reads | `PR-24.4` | [PR-24.5](phase24/PR-24.5-donations-numerals-trash-guard.md) |
| **`PR-24.6`** | Wave 3 | Lane B | `e0bc3b63`, `3a9b93ea`, `6c43f2c1`, `38e1a1ed`, `29acf943`, `d1f43241`, `startsAt < endsAt` | ~85L | `0 B` / `+0` (`7/10` accesses max) | **`PR-24.3`** | [PR-24.6](phase24/PR-24.6-firestore-rules-hardening-batch.md) |
| **`PR-24.7a`** | Wave 4 | Lane B | `eb82b92c` (`+e7d6a78b`), `3127fa3c` quota (`+4e0f1688`), `20358646`, `756b97e7`, `89059a79` (`+1cbd64cc`) | ~210L | `0 B` / Workers Free | — | [PR-24.7a](phase24/PR-24.7a-worker-quota-auth-cooldown-sentry.md) |
| **`PR-24.7b`** | Wave 4 | Lane B | `e95f7937`, `54d19c25`, `15dbbb4e` (Worker), `27d29b0b` | ~255L | `0 B` / `<= 45` subreqs | `PR-24.7a` | [PR-24.7b](phase24/PR-24.7b-worker-pagination-cron4-grounding-retry.md) |

---

## 5. Coarse MECE Backlog (Phases 25–29 — No PR Specs Yet)

| Phase | Theme | Tracked Canonical Count | Scope Summary |
| :--- | :--- | ---: | :--- |
| **Phase 25** | Public Reliability, Offline Resilience & Runtime Performance | **23** (Zip) | Deferred perf/reliability (`37119cac`, `08627de7`, `1e93b7b8`, `c34f7f77`, `94d41701`), `contact_receipts/{id}` (`334ae13c` with TTL purge), Loop 06 perf (`9f4a1788`, `5aacbc25`, `daad765d`, `b73e2379`, `2d16ba19`), Loop 05 public (`e233f25d`), Loop 07 reliability (`41c576c3`, `3e6d7362`, `d4247d1c`, `3b9c8395`, `d87b44f9`, `7f61e474`, `b86903ae`, `eddafbf9`), native notification tests (`d4009d73`), public silent failures (`1344366d`, `880e2ffa`). Optional stateless `/push-queue` HMAC/PoW challenge only if non-browser abuse appears. |
| **Phase 26** | Public `/contact`, Seasons UX, Assistant Grounding & Custom Content | **24** (23 Zip + 1 P0) | Public `/contact` UX (`36ff7f95`, `ed3a2ce4`, `a27ef51b`), assistant link/grounding parity (`07924ff2`, `93c1fac4`, `3fde1ddb`, `0668b721`, `ff2c4894`, `94e294be`, `0e29a13d`, `737e2b80`, `ed7bd861`, `db1ddaea`), public seasons UX (`1f4235cf`, `eca43e45`, `e610dc38`, `fe070bcb`, `48fd724d`, `7ef9ee87`), public custom content & recovery (`b7916515`, `5dcac50e`, `0e842004`, `e7bf1c86`, `dec4d008`). Excludes `40d3e695`. |
| **Phase 27** | Web Accessibility (WCAG 2.2), Arabic/RTL/BiDi & Poster Visual Craft | **38** (33 Zip + 5 P0) | All 7 Loop 09 BiDi/RTL items (`0fd1120a` folding `594c0f0a` email BiDi, `1001964e`, `6b27bf0b`, `15d8f445`, `b7f6e437`, `165d93b0`, `7482c425`), all 9 Loop 12 WCAG items (`fec95a63`, `4a4a42b4`, `90f10d23`, `988185a3`, `71cafd77`, `1fa5ac19`, `0ff5a61d`, `0900b2c9`, `c15ba995`), all 10 Loop 15 visual polish items (`e6337ff6`, `26e1e2dc`, `4cb7651d`, `225d06f9`, `519614f3`, `58d16ccf`, `8c3f53db`, `1bee64da`, `9ab940c9`, `9e0f85c9`), 6 Loop 18 public craft items (`7d6ff4f4`, `35373389`, `a438d307`, `d119ccb7`, `2f7433a4`, `cc1eb009`), donations copy a11y (`feb1e51d`, zero payment/copy changes), and 5 Dec 21 P0s (`5b00c0f5` designed with `4cb7651d`/`c15ba995`, `88ce0555`, `63faab3e` post-`#540` chrome, `3950e07d`, `7ecfcfd4`). |
| **Phase 28** | `/admin` Dashboard UX, Unbounded Watches, Code Health & CI/Docs Sync | **45** (37 Zip + 8 Dec 25–26) | Loop 04 code health (`5b87e28c`, `78e6e5ee`, `dfa8a546`, `8479956c`, `ca363637`), `808dfb83` (30 unbounded watches), `4a38613c`, Loop 08 admin (`4a662ae7`, `f3d615f7`, `9b72217a`, `0422ed60`, `418fc852`), Loop 11 admin (`d0371f5f`, `5c3a8ae2`, `3496cdc2`, `6ddb52f2`), Loop 13 admin (`b51f304e`, `d031cea6`, `b7c81937`, `ea1003c1`, `75c6c9ef`), Loop 14 admin UX (`43d96bca`, `edf739ec`, `d1448f26`, `4324fe59`, `f39be9d4`, `71666689`, `7163948d`, `ce38fc94`, `a3721b4c`, `7c7edd7a`, `0ee99cf0`), Loop 16 admin (`bdfe84c5`, `7551fcd4`, `8ab90baa` nav/onboarding only — Worker Sol. B rejected, `31cef76d`), Loop 18 admin (`9c7cde6c`), and 8 Dec 25–26 items (`4533fc4c`, `9b5859ef`, `b0edd2c0` excluding active `dateRe`, `e45ee011`, `350a30ff`, `0a784bb6`, `e2a8dae4`, `0f92d4cd`). |
| **Phase 29** | Deferred Devotional Features (Loop 17, Owner-Gated & Deferred-Loaded) | **4** (Zip) | `372646bc` (keep screen awake), `d3320465` (7-day offline readings download), `2e2d2192` (`/readings/feasts` calendar), `1ab00956` (1:1 & 9:16 shareable verse PNG card). |

---

## 6. Complete 1:1 Stitch ID Traceability Matrix (`184` Distinct Insights)

### Summary Counts

| Bucket | Zip (`loops-1-19-agreed.zip`) | Dec 25–26 Live | Dec 21 P0 Live | Total |
| :--- | ---: | ---: | ---: | ---: |
| Shipped in Phase 23 (`#533`–`#539`) | 8 | 0 | 0 | **8** |
| In-Flight (`PR #540`, owner rebases separately) | 0 | 0 | 1 | **1** |
| Cross-Loop Duplicates (Subsumed) | 7 | 2 | 1 | **10** |
| Rejected / Dropped / Parked | 2 | 1 | 0 | **3** |
| Phase 24 (`PR-24.1`–`PR-24.7b`, canonical) | 20 | 7 | 1 | **28** |
| Phase 25 | 23 | 0 | 0 | **23** |
| Phase 26 | 23 | 0 | 1 | **24** |
| Phase 27 | 33 | 0 | 5 | **38** |
| Phase 28 | 37 | 8 | 0 | **45** |
| Phase 29 | 4 | 0 | 0 | **4** |
| **TOTAL** | **157** | **18** | **9** | **184** |

> **Explicitly Excluded:** All **120** insights belonging to the 11 archived/deleted Stitch loops are excluded from this roadmap.

### 6.1 Shipped in Phase 23 (`8`)
| ID | Source | Title | Disposition |
| :--- | :--- | :--- | :--- |
| `91593d60` | L02 | Media sweep omits donations and deletes images | Shipped P23 (`PR-23.1`) |
| `dfc2dc2d` | L02 | Admin notifications lack non-production environment guards | Shipped P23 (`PR-23.2`) |
| `7834b299` | L02 | Firestore rules omit church and media checks | Shipped P23 (`PR-23.3`) |
| `d334a58f` | L02 | Client URL validators drift from Firestore rules | Shipped P23 (`PR-23.3`) |
| `90952474` | L02 | Admin auth errors hide actionable failure causes | Shipped P23 (`PR-23.4`) |
| `604a123b` | L02 | Admin session persistence lacks hard lifetime bounds | Shipped P23 (`PR-23.5`) |
| `e16fe66a` | L02 | Admin editors lose unsaved drafts on reload | Shipped P23 (`PR-23.6`) |
| `78b1946a` | L02 | Admin tests miss repository and tap targets | Shipped P23 (`PR-23.7`) |

### 6.2 In-Flight — Open PR `#540` (`1`)
| ID | Source | Title | Disposition |
| :--- | :--- | :--- | :--- |
| `156a035d` | Dec 21 P0 | Readings caps scale, fails AA contrast, clips | PR `#540` (`c69d3821`) |

### 6.3 Cross-Loop Duplicates — Subsumed (`10`)
| ID | Source | Title | Disposition |
| :--- | :--- | :--- | :--- |
| `e7d6a78b` | L01 | Assistant worker quota bypassed by concurrent requests | Dup of `eb82b92c` (`PR-24.7a`) |
| `4e0f1688` | L01 | Concurrent push queue requests bypass quota limits | Dup of `3127fa3c` (`PR-24.7a`) |
| `1cbd64cc` | L01 | Worker Sentry leaks PII and lacks tests | Dup of `89059a79` (`PR-24.7a`) |
| `68cd44a7` | L01 | Offline contact verification fails with permission-denied | Dup of `334ae13c` (Phase 25) |
| `84950cae` | L11 | Liturgy overlap warning freezes after first edit | Dup of `43d96bca` (Phase 28) |
| `8942ec3b` | L13 | Restoring custom sections orphans section pages | Dup of `7c7edd7a` (Phase 28) |
| `71d7ebae` | L14 | Admin WhatsApp share feedback hidden and inconsistent | Dup of `bdfe84c5` (Phase 28) |
| `f8fea6a9` | Dec 25–26 | Future admin fasting seasons ignored in booking | Dup of `70571845` (`PR-24.2`) |
| `594c0f0a` | Dec 25–26 | BiDi-isolated phone/email fail contact validation | Dup of `0fd1120a` (Phase 27; adds email BiDi) |
| `30be3bf9` | Dec 21 P0 | Test priest leaks into search, details, Ask | Dup of `b66562a0` (`PR-24.1`) |

### 6.4 Rejected / Dropped / Parked (`3`)
| ID | Source | Title | Disposition |
| :--- | :--- | :--- | :--- |
| `d4671d32` | L05 | Auto-registered web plugins pull http into main | Rejected (callers already deferred; registrant hack breaks build) |
| `40d3e695` | L10 | Ask skips Firestore seasons and settings sync | Rejected (would regress `#518` stream isolation) |
| `344a3c86` | Dec 25–26 | Admin login and rules lack MFA readiness | Parked (requires Blaze / Identity Platform) |

### 6.5 Phase 24 — Critical Hardening (`28` Canonical)
| ID | Source | Title | Disposition |
| :--- | :--- | :--- | :--- |
| `b66562a0` | Dec 21 P0 | Public streams leak test Priests, Saints, News | `PR-24.1` |
| `4fee59d6` | L01 | Android updater skips validation and zero-size checks | `PR-24.1` |
| `d5fbafc4` | L05 | Unreferenced church WebP assets bloat static payload | `PR-24.1` |
| `d2087574` | L11 | New seasons hard-delete existing seasonal liturgies | `PR-24.2` |
| `15dbbb4e` | L01 | Assistant and services ignore automatic wedding lockouts | `PR-24.2` (client) + `PR-24.7b` (Worker) |
| `70571845` | L11 | Wedding date picker ignores future fasting seasons | `PR-24.2` |
| `3d7ee988` | Dec 25–26 | Revision builder misses encoded donation blocks | `PR-24.3` |
| `7a256c36` | Dec 25–26 | Draft restore wipes saved cover image | `PR-24.3` |
| `f4371fd7` | Dec 25–26 | Season workspace saves split writes sans concurrency | `PR-24.3` |
| `c142d541` | Dec 25–26 | Admin controls outside DocEditor bypass concurrency | `PR-24.4` |
| `033bbdc9` | Dec 25–26 | Admin management overwrites accounts, risks lockout | `PR-24.4` |
| `208600e5` | Dec 25–26 | Category restore and collection mutations lack atomicity | `PR-24.4` |
| `6a48eb72` | Dec 25–26 | Donations badge and admin strings emit Eastern digits | `PR-24.5` |
| `c6a54506` | L19 | Donations trash restore bypasses single-document guard | `PR-24.5` |
| `e0bc3b63` | L01 | Contact Firestore rules bypass disabled form settings | `PR-24.6` |
| `3a9b93ea` | L08 | Firestore rules reject condolence safety override | `PR-24.6` |
| `6c43f2c1` | L03 | Editors can expire or alter donation pages | `PR-24.6` |
| `38e1a1ed` | L03 | Editors can overwrite or delete donation media | `PR-24.6` |
| `29acf943` | L03 | Delimiter injection bypasses validNotifyRow validation | `PR-24.6` |
| `d1f43241` | L03 | Missing URL scheme validation on priest photoUrl | `PR-24.6` |
| `eb82b92c` | L03 | Assistant quota bypassed via concurrent requests | `PR-24.7a` |
| `3127fa3c` | L03 | Unauthenticated push-queue gate and quota race | `PR-24.7a` (quota only; Auth dropped) |
| `20358646` | L03 | Assistant endpoint prefetches body and KV pre-auth | `PR-24.7a` |
| `756b97e7` | L03 | Concurrent refresh requests bypass assistant cooldown | `PR-24.7a` |
| `89059a79` | L07 | Worker error logs bypass scrubbing and Sentry | `PR-24.7a` |
| `e95f7937` | L01 | Shared Firestore client truncates pages and NDJSON | `PR-24.7b` |
| `54d19c25` | L10 | Worker grounding drops encoded custom page blocks | `PR-24.7b` |
| `27d29b0b` | L10 | Assistant fails immediately during Gemini API overload | `PR-24.7b` |

### 6.6 Phase 25 — Reliability, Offline Resilience & Performance (`23`)
| ID | Source | Title | Disposition |
| :--- | :--- | :--- | :--- |
| `94d41701` | L01 | Cancelled meetings and events trigger stale reminders | Phase 25 |
| `d4009d73` | L01 | Native notification and push runtime lack tests | Phase 25 |
| `e233f25d` | L05 | Desktop nav opens unconditional cold pages listener | Phase 25 |
| `9f4a1788` | L06 | Ask page eagerly watches 13 grounding streams | Phase 25 |
| `37119cac` | L06 | Cold-boot Firestore WebChannel waterfall delays content | Phase 25 |
| `08627de7` | L06 | Deferred idle queue drains during active scroll | Phase 25 |
| `5aacbc25` | L06 | Desktop scroll animation re-decodes seal asset | Phase 25 |
| `daad765d` | L06 | HeroStage mounts desktop platform views mid-scroll | Phase 25 |
| `b73e2379` | L06 | Small slots download full-HD YouTube thumbnails | Phase 25 |
| `2d16ba19` | L06 | Unmemoized buildTheme triggers 200ms boot animation | Phase 25 |
| `1e93b7b8` | L06 | Warm boot renders spinner on first frame | Phase 25 |
| `41c576c3` | L07 | Android updater misses post-upgrade cleanup and errors | Phase 25 |
| `c34f7f77` | L07 | Cloudflare Pages caches HTML for missing media | Phase 25 |
| `3e6d7362` | L07 | Localhost and CI builds pollute production Sentry | Phase 25 |
| `d4247d1c` | L07 | Native notification startup lacks guards and timeouts | Phase 25 |
| `3b9c8395` | L07 | Readings date picker skips deferred-load error handling | Phase 25 |
| `d87b44f9` | L07 | Readings fallback hides errors and leaks timeouts | Phase 25 |
| `b86903ae` | L07 | Web push dynamic imports lack timeout and retry | Phase 25 |
| `eddafbf9` | L07 | Web push IndexedDB failures block showNotification | Phase 25 |
| `7f61e474` | L07 | Web Sentry drops startup and JS errors | Phase 25 |
| `334ae13c` | L08 | Offline contact verification fails and blocks retries | Phase 25 (`contact_receipts/{id}` w/ TTL) |
| `1344366d` | L16 | Error states and home failures lack resilience | Phase 25 |
| `880e2ffa` | L16 | Notification health screen has silent failure gaps | Phase 25 |

### 6.7 Phase 26 — Public `/contact`, Seasons UX, Assistant Grounding & Custom Content (`24`)
| ID | Source | Title | Disposition |
| :--- | :--- | :--- | :--- |
| `07924ff2` | L03 | Spoofed host matching in assistant Markdown links | Phase 26 |
| `36ff7f95` | L08 | Layout shift wipes contact form and retry | Phase 26 |
| `93c1fac4` | L10 | Admin showSuggestions toggle bypassed on /ask | Phase 26 |
| `3fde1ddb` | L10 | Ask auto-linker breaks URLs, phones, and routes | Phase 26 |
| `0668b721` | L10 | Ask UI leaks disabled routes and contacts | Phase 26 |
| `ff2c4894` | L10 | Assistant omits /news and /donations sources | Phase 26 |
| `94e294be` | L10 | Worker blocks admin models and masks 4xx | Phase 26 |
| `0e29a13d` | L10 | Worker grounding drops details and ignores schedules | Phase 26 |
| `737e2b80` | L10 | Worker grounding goes stale or fails open | Phase 26 |
| `ed7bd861` | L10 | Worker grounding leaks routes and drops blocks | Phase 26 |
| `db1ddaea` | L10 | Worker grounding misses liturgical and FAQ parity | Phase 26 |
| `eca43e45` | L11 | Mobile reminders bypass season liturgy suppression | Phase 26 |
| `e610dc38` | L11 | Seasonal cards schedule reminders on suppressed dates | Phase 26 |
| `1f4235cf` | L11 | Season midnight ends shift dates one day | Phase 26 |
| `fe070bcb` | L11 | Season WhatsApp exports omit seasonal prayers | Phase 26 |
| `b7916515` | L13 | Entry cards and grounding leak dead custom links | Phase 26 |
| `5dcac50e` | L13 | Public link checks allow links to empty sections | Phase 26 |
| `0e842004` | L13 | Site search indexes list style as account | Phase 26 |
| `ed3a2ce4` | L16 | Contact booking time format and blur validation | Phase 26 |
| `e7bf1c86` | L16 | Inconsistent recovery on unavailable sections/pages | Phase 26 |
| `dec4d008` | L16 | Parish assistant replies lack copy or share | Phase 26 |
| `48fd724d` | L16 | Season program uses raw dates and times | Phase 26 |
| `7ef9ee87` | L16 | Superseded weekly liturgies omit active season link | Phase 26 |
| `a27ef51b` | Dec 21 P0 | Contact booking sub-form labels and counters | Phase 26 |

### 6.8 Phase 27 — Web Accessibility (WCAG 2.2), Arabic/RTL/BiDi & Poster Visual Craft (`38`)
| ID | Source | Title | Disposition |
| :--- | :--- | :--- | :--- |
| `1001964e` | L09 | Admin dialogs and bilingual inputs overflow | Phase 27 |
| `6b27bf0b` | L09 | Android install rows leave Arabic text unwrapped | Phase 27 |
| `15d8f445` | L09 | Arabic search snippets omit donation BiDi isolation | Phase 27 |
| `b7f6e437` | L09 | Coptic date picker overflows under text scaling | Phase 27 |
| `165d93b0` | L09 | Deferred l10n collision and untranslated admin labels | Phase 27 |
| `7482c425` | L09 | Public URLs and versions lack BiDi isolation | Phase 27 |
| `0fd1120a` | L09 | Unicode BiDi isolates break phone/donation normalization | Phase 27 (folds `594c0f0a` email BiDi) |
| `fec95a63` | L12 | About page section jump buttons ignore focus | Phase 27 |
| `4a4a42b4` | L12 | Event card wrappers lack visible focus indicators | Phase 27 |
| `90f10d23` | L12 | Install and update widgets lack text alternatives | Phase 27 |
| `988185a3` | L12 | Interactive buttons/cards use low-contrast borders | Phase 27 |
| `71cafd77` | L12 | News archive omits status live regions | Phase 27 |
| `1fa5ac19` | L12 | Readings, assistant, footer omit semantic landmarks | Phase 27 |
| `0ff5a61d` | L12 | Readings picker/header omit interactive semantics | Phase 27 |
| `0900b2c9` | L12 | Readings font-size reset strips focus semantics | Phase 27 |
| `c15ba995` | L12 | Top utility bar caps text scaling at 160% | Phase 27 |
| `e6337ff6` | L15 | Admin freshness stamps default to 11 dp | Phase 27 |
| `26e1e2dc` | L15 | Admin sub-entry arrow points outward in RTL/LTR | Phase 27 |
| `4cb7651d` | L15 | Coptic date strip link undersized without affordance | Phase 27 |
| `225d06f9` | L15 | Desktop nav overflow clips labels and shifts | Phase 27 |
| `519614f3` | L15 | Disabled viewer buttons vanish on light themes | Phase 27 |
| `58d16ccf` | L15 | Holy Week dark theme degrades WhatsApp/donations logos | Phase 27 |
| `8c3f53db` | L15 | Interactive controls lack press/active-state cues | Phase 27 |
| `1bee64da` | L15 | Public bottom sheets bypass shared sheet theme | Phase 27 |
| `9ab940c9` | L15 | Readings controls clash with Holy Week theme | Phase 27 |
| `9e0f85c9` | L15 | Schedule preview sheet crushes list on mobile | Phase 27 |
| `7d6ff4f4` | L18 | Assistant status, composer, and fallback lack craft | Phase 27 |
| `35373389` | L18 | Contact buries mobile form, splits desktop map | Phase 27 |
| `a438d307` | L18 | Home hero dilutes CTA hierarchy and daily verse | Phase 27 |
| `d119ccb7` | L18 | Home utility cards/discovery grid misalign | Phase 27 |
| `2f7433a4` | L18 | Mobile web APK card skips install guide/leaks path | Phase 27 |
| `cc1eb009` | L18 | Readings omit offline verse and ergonomics | Phase 27 |
| `feb1e51d` | L19 | Donations copy buttons lack labels and fallback | Phase 27 |
| `5b00c0f5` | Dec 21 P0 | TopUtilityBar caps text scale and shrinks targets | Phase 27 (with `4cb7651d`/`c15ba995`) |
| `88ce0555` | Dec 21 P0 | Shared utility bar, event card, footer drift | Phase 27 |
| `63faab3e` | Dec 21 P0 | Readings header <48dp and legacy chrome | Phase 27 (post-`#540` chrome) |
| `3950e07d` | Dec 21 P0 | Hero base espresso flash and flat-to-cloud seam | Phase 27 |
| `7ecfcfd4` | Dec 21 P0 | Stacked hero overlays glare and delayed pop | Phase 27 |

### 6.9 Phase 28 — `/admin` UX, Unbounded Watches, Code Health & CI/Docs Sync (`45`)
| ID | Source | Title | Disposition |
| :--- | :--- | :--- | :--- |
| `5b87e28c` | L04 | Document editor duplicates revert and reset blocks | Phase 28 |
| `78e6e5ee` | L04 | ReminderSheet uses deprecated RadioListTile API | Phase 28 |
| `dfa8a546` | L04 | Season schedule modules duplicate clone/comparator | Phase 28 |
| `8479956c` | L04 | Unused reminder reconciler and calendar URL builder | Phase 28 |
| `ca363637` | L04 | Unused web push and readings store methods | Phase 28 |
| `808dfb83` | L05 | Admin screens bypass watchActive with unbounded watches | Phase 28 |
| `4a38613c` | L07 | Admin auth hangs and skips refresh retries | Phase 28 |
| `9b72217a` | L08 | Admin inbox search misses Arabic variants | Phase 28 |
| `4a662ae7` | L08 | Contact category editor skips off-screen validation | Phase 28 |
| `f3d615f7` | L08 | Contact category editor wipes mid-save edits | Phase 28 |
| `0422ed60` | L08 | Inbox paging hides spinner and cap indicator | Phase 28 |
| `418fc852` | L08 | Inbox trash paging wipes loaded messages | Phase 28 |
| `5c3a8ae2` | L11 | Admin screens ignore staged season-preset state | Phase 28 |
| `d0371f5f` | L11 | Season key change drops workspace edits | Phase 28 |
| `3496cdc2` | L11 | Season preview shifts Cairo date on midnight starts | Phase 28 |
| `6ddb52f2` | L11 | Season program rows omit service type selector | Phase 28 |
| `b51f304e` | L13 | Non-owner actions fail on donation-block pages | Phase 28 |
| `b7c81937` | L13 | Open on site sends admins to unavailable pages | Phase 28 |
| `ea1003c1` | L13 | Page preview/banner pickers show unpublishable targets | Phase 28 |
| `75c6c9ef` | L13 | Section add dialog ignores custom pages toggle | Phase 28 |
| `d031cea6` | L13 | WhatsApp copy shares unsaved or unavailable pages | Phase 28 |
| `f39be9d4` | L14 | Admin forms and dialogs cramp mobile screens | Phase 28 |
| `71666689` | L14 | Admin forms hide or skip validation errors | Phase 28 |
| `7163948d` | L14 | Admin forms reject common Arabic mobile inputs | Phase 28 |
| `ce38fc94` | L14 | Admin screens misreport visibility for hidden items | Phase 28 |
| `a3721b4c` | L14 | Arabic admin screens expose raw English errors | Phase 28 |
| `7c7edd7a` | L14 | Destructive admin actions lack safety guards | Phase 28 |
| `43d96bca` | L14 | DocEditor banners stay stale after field edits | Phase 28 |
| `0ee99cf0` | L14 | Save diffs show codes and lack BiDi | Phase 28 |
| `edf739ec` | L14 | Season workspace loses state and validation feedback | Phase 28 |
| `d1448f26` | L14 | Staged live clearing leaves Today echo stale | Phase 28 |
| `4324fe59` | L14 | Unguarded admin actions stack dialogs and writes | Phase 28 |
| `7551fcd4` | L16 | Admin message copy drops booking metadata silently | Phase 28 |
| `8ab90baa` | L16 | Admin navigation and owner onboarding friction | Phase 28 (Sol. B Worker rejected) |
| `bdfe84c5` | L16 | Admin WhatsApp sheet hides feedback, drops edits | Phase 28 |
| `31cef76d` | L16 | Media picker feedback and orphan cleanup gaps | Phase 28 |
| `9c7cde6c` | L18 | Admin sign-in and overview lack interaction craft | Phase 28 |
| `4533fc4c` | Dec 25–26 | Season workspace drafts drop prayers and presets | Phase 28 |
| `9b5859ef` | Dec 25–26 | Admin screens duplicate bulk selection chrome | Phase 28 |
| `b0edd2c0` | Dec 25–26 | Unused admin helpers, getters, and validators | Phase 28 (excludes active `dateRe`) |
| `e45ee011` | Dec 25–26 | Legacy constructors suppress prefer_initializing_formals | Phase 28 |
| `350a30ff` | Dec 25–26 | Modal sheets duplicate responsive container layout | Phase 28 |
| `0a784bb6` | Dec 25–26 | Split feature editors duplicate scaffold boilerplate | Phase 28 |
| `e2a8dae4` | Dec 25–26 | CI and Android workflows omit verification gates | Phase 28 |
| `0f92d4cd` | Dec 25–26 | Public portal routes and Worker docs drifted | Phase 28 |

### 6.10 Phase 29 — Deferred Devotional Features (`4`)
| ID | Source | Title | Disposition |
| :--- | :--- | :--- | :--- |
| `2e2d2192` | L17 | Missing feasts and fasts calendar vs Katameros | Phase 29 |
| `372646bc` | L17 | Missing keep-screen-awake toggle vs Coptic Reader | Phase 29 |
| `d3320465` | L17 | Missing offline readings download vs Coptic Reader | Phase 29 |
| `1ab00956` | L17 | Missing shareable verse image card vs YouVersion | Phase 29 |
