# دليل التنفيذ لنموذج أصغر (Small-Model Guide — Phase 14)

1. Locate symbols via `git grep -n "<symbol>" <file>`.
2. **Deferred Isolation:** Admin stays in its deferred chunk; never import public widgets into `lib/ui/admin/`.
3. **Pure Dart:** `admin_visibility.dart` and Arabic numeral/date normalization belong in `lib/domain/`.
4. **Protected String:** Never remove `'فعّله'` from `seasons.active.hintAr`.
5. **PR Size:** `<= ~400` non-test lines per PR.
