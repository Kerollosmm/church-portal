# SDD ledger — plan: c:/Users/Kerollos/church-portal/docs/superpowers/plans/2026-12-17-donations-categories.md

- Branch: `feat/donations-categories-schema-rules` (base `origin/main` `4fb092ab`)
- Spec note: Spec is the user implementation brief (2026-12-17) embedded in the plan; no separate spec file in repo.
- Pre-flight:
  - Task 1 produces `DonationMethodTypes`, `DonationMethod`, `DonationCategory`, `publicDonationCategories`, `validateDonationMethods`, `donationCategoryTemplates`.
  - Task 2 consumes `isOwner()`, `hasOwnerRole()`, `common()`, `changedKeys()`, `validImage()`, `meta()` in `firestore.rules` and validates the exact `donations/{id}` schema + `U+001F` packed `methods` from Task 1.
  - Task 3 consumes `DonationCategory`, `publicDonationCategories` from Task 1.
  - ADR collision check: `origin/main` (`4fb092ab`) already has `ADR-227`. Ruling: Reserve `ADR-228` for donations categories (per plan's Re-plan section) — zero cost if wrong, prevents ADR collision.
Task 1: complete (tests: flutter test test/donations_domain_test.dart test/revisions_test.dart -> 24/24 PASS)
Task 2: complete (tests: node --test rules.test.mjs -> 232/232 PASS; Ruling: split validPageBlock/validOwnerPageBlock and moved slug!='donations' into validPageHeaderFields to stay under 1,000-expression cap on 20-block pages)
Task 3: complete (tests: flutter test test/donations_domain_test.dart -> 13/13 PASS; flutter analyze on 8 Packet 1 files -> No issues found!; net non-test lines: +323 <= 400; ADR-228 synced)
