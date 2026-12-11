# دليل التنفيذ لنموذج أصغر (Small-Model Guide — Phase 17)

1. Locate symbols via `git grep -n "<symbol>" <file>`.
2. **Code Health:** `PR-17.4` هو Lane B لأنه يمس `pubspec.yaml`. `PR-17.5a` و`PR-17.5b` بلا تغيير سلوك. `PR-17.3` لا يُنفَّذ.
3. **Font Removal (`08fd8a55`):** Update `pubspec.yaml` and `tool/check_web_bundle.mjs` / font tests together cleanly.
4. **PR Size:** `<= ~400` non-test lines per PR.
