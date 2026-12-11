# دليل التنفيذ لنموذج أصغر (Small-Model Guide — Phase 16)

1. Locate symbols via `git grep -n "<symbol>" <file>`.
2. **WCAG 2.2 Contrast:** Non-text interactive borders `>= 3.0:1`; text `>= 4.5:1` across all 7 occasion themes.
3. **48dp & 12dp Floors:** Keep all interactive controls `>= 48x48 dp` and readable text `>= 12 dp`.
4. **Protected Areas:** Never seed `/donations` or alter donation content.
5. **PR Size:** `<= ~400` non-test lines per PR.
