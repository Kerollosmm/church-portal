# دليل التنفيذ لنموذج أصغر (Small-Model Guide — Phase 13)

1. Locate symbols via `git grep -n "<symbol>" <file>`.
2. **4-Places Rule (`PR-13.4`):** `preferredTime` and `deceasedName` touch `rules.dart`, `admin_schema.dart`, `firestore.rules`, `gen_seed.py`, and tests.
3. **Cairo Time:** All Coptic Eve rollover (`18:00`) and freshness timestamps go through `CairoTime`.
4. **320px RTL & ADR-090:** Wrap time ranges in `TextDirection.ltr` with Western digits; zero `RenderFlex` overflows.
5. **PR Size:** `<= ~400` non-test lines per PR.
