# دليل التنفيذ لنموذج أصغر (Small-Model Guide — Phase 18)

1. **Deferred Imports (Rule 12):** `/live`, `/news`, and media editor MUST use `deferred as ...`.
2. **4-Places Rule:** New fields on `Alert` or `BlockTypes.media` touch model, `admin_schema.dart`, `firestore.rules`, `tool/gen_seed.py`, and tests.
3. **Click-to-Load (`PR-18.3`):** Never auto-load third-party iframes on page boot; render poster facade first.
4. **PR Size:** `<= ~400` non-test lines per PR.
