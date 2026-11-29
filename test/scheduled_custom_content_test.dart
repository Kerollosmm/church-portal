import 'dart:async';
import 'dart:io';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime _cairo(int y, int m, int d, [int h = 0, int min = 0, int sec = 0]) =>
    tz.TZDateTime.from(CairoTime.at(y, m, d, h * 60 + min).add(Duration(seconds: sec)), CairoTime.location);

class _StreamCustomRepo extends SeedRepository {
  final Stream<List<CustomPage>> _pages;
  final Stream<List<CategoryEntry>> _entries;

  _StreamCustomRepo(this._pages, this._entries) : super(SeedData(const {}));

  @override
  Stream<List<CustomPage>> pages() => _pages;

  @override
  Stream<List<CategoryEntry>> entries() => _entries;
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('isWithinSchedule & model parsing (#164)', () {
    test('isWithinSchedule handles null now, open bounds, and exact inclusive boundaries', () {
      final start = _cairo(2026, 12, 1, 9, 0);
      final end = _cairo(2026, 12, 10, 18, 0);

      expect(isWithinSchedule(start, end, null), isTrue);
      expect(isWithinSchedule(null, null, _cairo(2026, 12, 5)), isTrue);

      expect(isWithinSchedule(start, end, start.subtract(const Duration(microseconds: 1))), isFalse);
      expect(isWithinSchedule(start, end, start), isTrue);
      expect(isWithinSchedule(start, end, _cairo(2026, 12, 5, 12, 0)), isTrue);
      expect(isWithinSchedule(start, end, end), isTrue);
      expect(isWithinSchedule(start, end, end.add(const Duration(microseconds: 1))), isFalse);

      // Open-ended start-only / end-only
      expect(isWithinSchedule(start, null, start.subtract(const Duration(seconds: 1))), isFalse);
      expect(isWithinSchedule(start, null, start), isTrue);
      expect(isWithinSchedule(start, null, end.add(const Duration(days: 365))), isTrue);
      expect(isWithinSchedule(null, end, end), isTrue);
      expect(isWithinSchedule(null, end, end.add(const Duration(seconds: 1))), isFalse);
    });

    test('CategoryEntry.fromMap and CustomPage.fromMap parse optional startsAt/endsAt', () {
      final start = DateTime.utc(2026, 12, 1, 7, 0);
      final end = DateTime.utc(2026, 12, 10, 16, 0);

      final entry = CategoryEntry.fromMap('e1', {
        'categoryId': 'c1',
        'titleAr': 'نشاط',
        'startsAt': start,
        'endsAt': end.toIso8601String(),
      });
      expect(entry.startsAt, start);
      expect(entry.endsAt, end);

      final entryDefault = CategoryEntry.fromMap('e2', {'categoryId': 'c1', 'titleAr': 'عادي'});
      expect(entryDefault.startsAt, isNull);
      expect(entryDefault.endsAt, isNull);

      final page = CustomPage.fromMap('p1', {
        'slug': 'christmas',
        'titleAr': 'الميلاد',
        'startsAt': start.toIso8601String(),
        'endsAt': end,
      });
      expect(page.startsAt, start);
      expect(page.endsAt, end);

      final pageDefault = CustomPage.fromMap('p2', {'slug': 'plain', 'titleAr': 'عادي'});
      expect(pageDefault.startsAt, isNull);
      expect(pageDefault.endsAt, isNull);
    });
  });

  group('custom_content schedule filtering with optional now (#164)', () {
    final start = _cairo(2026, 12, 5, 10, 0);
    final end = _cairo(2026, 12, 10, 20, 0);
    final before = _cairo(2026, 12, 5, 9, 59);
    final inside = _cairo(2026, 12, 7, 12, 0);
    final after = _cairo(2026, 12, 10, 20, 1);

    final cats = [
      const CustomCategory(id: 'cat-entry', slug: 'cat-entry', nameAr: 'قسم بعنصر'),
      const CustomCategory(id: 'cat-page', slug: 'cat-page', nameAr: 'قسم بصفحة'),
      const CustomCategory(id: 'cat-always', slug: 'cat-always', nameAr: 'قسم دائم'),
    ];
    final entries = [
      CategoryEntry(id: 'e-sched', categoryId: 'cat-entry', titleAr: 'مجدول', startsAt: start, endsAt: end),
      const CategoryEntry(id: 'e-always', categoryId: 'cat-always', titleAr: 'دائم'),
    ];
    final pages = [
      CustomPage(
        id: 'p-sched-sec',
        slug: 'sched-sec',
        titleAr: 'صفحة قسم',
        placement: PagePlacements.section,
        categoryId: 'cat-page',
        featured: true,
        startsAt: start,
        endsAt: end,
      ),
      CustomPage(
        id: 'p-sched-bi',
        slug: 'sched-bi',
        titleAr: 'صفحة مدمجة',
        placement: PagePlacements.section,
        categoryId: BuiltInSections.activities,
        startsAt: start,
        endsAt: end,
      ),
      const CustomPage(
        id: 'p-always',
        slug: 'always',
        titleAr: 'دائمة',
        placement: PagePlacements.nav,
        featured: true,
      ),
    ];

    test('now == null preserves legacy unfiltered-by-time behavior', () {
      expect(publicPages(pages).map((p) => p.id), ['p-sched-sec', 'p-sched-bi', 'p-always']);
      expect(entriesOf('cat-entry', entries).map((e) => e.id), ['e-sched']);
      expect(sectionPages('cat-page', pages).map((p) => p.id), ['p-sched-sec']);
      expect(featuredPages(pages).map((p) => p.id), ['p-sched-sec', 'p-always']);
      expect(publicNonEmptyCategories(cats, entries, pages).map((c) => c.id), ['cat-entry', 'cat-page', 'cat-always']);
      expect(BuiltInSections.isNonEmpty(BuiltInSections.activities, pages), isTrue);
    });

    test('before startsAt hides scheduled items and empties their categories', () {
      expect(publicPages(pages, now: before).map((p) => p.id), ['p-always']);
      expect(entriesOf('cat-entry', entries, now: before), isEmpty);
      expect(sectionPages('cat-page', pages, now: before), isEmpty);
      expect(featuredPages(pages, now: before).map((p) => p.id), ['p-always']);
      expect(isCategoryNonEmpty(cats[0], entries, pages, now: before), isFalse);
      expect(isCategoryNonEmpty(cats[1], entries, pages, now: before), isFalse);
      expect(publicNonEmptyCategories(cats, entries, pages, now: before).map((c) => c.id), ['cat-always']);
      expect(BuiltInSections.isNonEmpty(BuiltInSections.activities, pages, now: before), isFalse);
    });

    test('inside [startsAt, endsAt] (including exact boundaries) shows items and categories', () {
      for (final t in [start, inside, end]) {
        expect(publicPages(pages, now: t).map((p) => p.id), ['p-sched-sec', 'p-sched-bi', 'p-always']);
        expect(entriesOf('cat-entry', entries, now: t).map((e) => e.id), ['e-sched']);
        expect(sectionPages('cat-page', pages, now: t).map((p) => p.id), ['p-sched-sec']);
        expect(featuredPages(pages, now: t).map((p) => p.id), ['p-sched-sec', 'p-always']);
        expect(publicNonEmptyCategories(cats, entries, pages, now: t).map((c) => c.id),
            ['cat-entry', 'cat-page', 'cat-always']);
        expect(BuiltInSections.isNonEmpty(BuiltInSections.activities, pages, now: t), isTrue);
      }
    });

    test('after endsAt hides expired items and empties their categories', () {
      expect(publicPages(pages, now: after).map((p) => p.id), ['p-always']);
      expect(entriesOf('cat-entry', entries, now: after), isEmpty);
      expect(sectionPages('cat-page', pages, now: after), isEmpty);
      expect(featuredPages(pages, now: after).map((p) => p.id), ['p-always']);
      expect(publicNonEmptyCategories(cats, entries, pages, now: after).map((c) => c.id), ['cat-always']);
      expect(BuiltInSections.isNonEmpty(BuiltInSections.activities, pages, now: after), isFalse);
    });
  });

  group('boundary-aware nowProvider.select in providers (#164)', () {
    test('customScheduleNowProvider and customPagesProvider only emit when now crosses a startsAt/endsAt boundary',
        () async {
      final start = _cairo(2026, 12, 1, 10, 0);
      final end = _cairo(2026, 12, 1, 12, 0);
      final pages = [
        CustomPage(id: 'p1', slug: 'p1', titleAr: 'مجدولة', startsAt: start, endsAt: end),
        const CustomPage(id: 'p2', slug: 'p2', titleAr: 'دائمة'),
      ];
      final entries = [
        CategoryEntry(id: 'e1', categoryId: 'c1', titleAr: 'عنصر', startsAt: _cairo(2026, 12, 1, 11, 0)),
      ];
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);

      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(_StreamCustomRepo(Stream.value(pages), Stream.value(entries))),
        nowProvider.overrideWith((ref) => nowCtrl.stream),
      ]);
      addTearDown(container.dispose);

      var nowNotifications = 0;
      var pagesNotifications = 0;
      final log = <String>[];
      container.listen(customScheduleNowProvider, (prev, next) {
        nowNotifications++;
        log.add('now: $prev -> $next');
      });
      container.listen(customPagesProvider, (prev, next) {
        pagesNotifications++;
        log.add('pages: ${prev?.value?.length} -> ${next.value?.length}');
      });

      Future<void> flush() async {
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
      }

      // Wait for Stream.value(pages) and Stream.value(entries) to emit.
      await container.read(rawPagesProvider.future);
      await container.read(entriesProvider.future);
      await flush();

      nowNotifications = 0;
      pagesNotifications = 0;
      log.clear();

      // 1. First tick before start (09:00)
      nowCtrl.add(_cairo(2026, 12, 1, 9, 0));
      await flush();
      expect(nowNotifications, 1, reason: log.join('\n'));
      expect(pagesNotifications, 1, reason: log.join('\n'));
      expect(container.read(customPagesProvider).requireValue.map((p) => p.id), ['p2']);

      // 2. Subsequent 30s ticks before start: 0 notifications!
      nowCtrl.add(_cairo(2026, 12, 1, 9, 0, 30));
      nowCtrl.add(_cairo(2026, 12, 1, 9, 1, 0));
      nowCtrl.add(_cairo(2026, 12, 1, 9, 59, 30));
      await flush();
      expect(nowNotifications, 1, reason: log.join('\n'));
      expect(pagesNotifications, 1);

      // 3. Crosses p1.startsAt (10:00): both notify and p1 appears!
      nowCtrl.add(start);
      await flush();
      expect(nowNotifications, 2);
      expect(pagesNotifications, 2);
      expect(container.read(customPagesProvider).requireValue.map((p) => p.id), ['p1', 'p2']);

      // 4. Ticks between 10:00 and 11:00: 0 notifications!
      nowCtrl.add(_cairo(2026, 12, 1, 10, 30));
      await flush();
      expect(nowNotifications, 2);
      expect(pagesNotifications, 2);

      // 5. Crosses e1.startsAt (11:00): customScheduleNowProvider notifies (entry boundary), customPagesProvider unchanged
      nowCtrl.add(_cairo(2026, 12, 1, 11, 0));
      await flush();
      expect(nowNotifications, 3);

      // 6. Ticks between 11:00 and 12:00 (including exact endsAt): 0 extra notifications!
      nowCtrl.add(end);
      await flush();
      expect(nowNotifications, 3);

      // 7. Crosses after p1.endsAt (12:00:30): both notify and p1 disappears!
      nowCtrl.add(_cairo(2026, 12, 1, 12, 0, 30));
      await flush();
      expect(nowNotifications, 4);
      expect(container.read(customPagesProvider).requireValue.map((p) => p.id), ['p2']);
    });
  });

  group('admin validation & status helpers (#164)', () {
    test('validateDocument rejects endsAt <= startsAt on pages and entries', () {
      final pagesDef = collectionById('pages')!;
      final entriesDef = collectionById('entries')!;
      final t1 = DateTime.utc(2026, 12, 10, 10, 0);
      final t0 = DateTime.utc(2026, 12, 1, 10, 0);

      expect(
        validateDocument(pagesDef, {'titleAr': 'ص', 'slug': 's', 'startsAt': t1, 'endsAt': t0}),
        'endBeforeStart',
      );
      expect(
        validateDocument(pagesDef, {'titleAr': 'ص', 'slug': 's', 'startsAt': t1, 'endsAt': t1}),
        'endBeforeStart',
      );
      expect(
        validateDocument(pagesDef, {'titleAr': 'ص', 'slug': 's', 'startsAt': t0, 'endsAt': t1}),
        isNull,
      );

      expect(
        validateDocument(entriesDef, {'categoryId': 'c1', 'titleAr': 'ع', 'startsAt': t1, 'endsAt': t0}),
        'endBeforeStart',
      );
      expect(
        validateDocument(entriesDef, {'categoryId': 'c1', 'titleAr': 'ع', 'startsAt': t1, 'endsAt': t1}),
        'endBeforeStart',
      );
      expect(
        validateDocument(entriesDef, {'categoryId': 'c1', 'titleAr': 'ع', 'startsAt': t0, 'endsAt': t1}),
        isNull,
      );
    });

    test('isExpiredAdminDoc and isScheduledAdminDoc cover pages and entries', () {
      final nowCairo = _cairo(2026, 12, 5, 12, 0);
      expect(isExpiredAdminDoc('pages', {'endsAt': _cairo(2026, 12, 5, 11, 59)}, nowCairo), isTrue);
      expect(isExpiredAdminDoc('pages', {'endsAt': _cairo(2026, 12, 5, 12, 0)}, nowCairo), isFalse);
      expect(isExpiredAdminDoc('entries', {'endsAt': _cairo(2026, 12, 5, 11, 59)}, nowCairo), isTrue);
      expect(isExpiredAdminDoc('entries', {'endsAt': _cairo(2026, 12, 5, 12, 1)}, nowCairo), isFalse);

      expect(isScheduledAdminDoc('pages', {'startsAt': _cairo(2026, 12, 5, 12, 1)}, nowCairo), isTrue);
      expect(isScheduledAdminDoc('pages', {'startsAt': _cairo(2026, 12, 5, 12, 0)}, nowCairo), isFalse);
      expect(isScheduledAdminDoc('entries', {'startsAt': _cairo(2026, 12, 5, 12, 1)}, nowCairo), isTrue);
      expect(isScheduledAdminDoc('entries', {'startsAt': _cairo(2026, 12, 5, 11, 59)}, nowCairo), isFalse);
    });

    test('admin_schema exposes startsAt/endsAt with helper text and matches firestore.rules allow-lists', () {
      final rules = File('firestore.rules').readAsStringSync();
      Set<String> allowedKeys(String fnName) {
        final start = rules.indexOf('function $fnName(');
        expect(start, greaterThan(0));
        final body = rules.substring(start, rules.indexOf('}', start));
        final match = RegExp(r'changed\.hasOnly\(\[([^\]]*)\]').firstMatch(body)!;
        final keys = RegExp(r"'([A-Za-z]+)'").allMatches(match.group(1)!).map((m) => m.group(1)!).toSet();
        if (body.contains('concat(meta())')) {
          keys.addAll(['visible', 'sample', 'order', 'deletedAt', 'updatedAt', 'updatedBy']);
        }
        return keys;
      }

      final entriesDef = collectionById('entries')!;
      final pagesDef = collectionById('pages')!;
      final entryKeys = allowedKeys('validEntry');
      final pageKeys = allowedKeys('validPage');

      for (final def in [entriesDef, pagesDef]) {
        final sField = def.fields.firstWhere((f) => f.key == 'startsAt');
        final eField = def.fields.firstWhere((f) => f.key == 'endsAt');
        expect(sField.type, FieldType.dateTime);
        expect(eField.type, FieldType.dateTime);
        expect(sField.hintAr, contains('للنشر المجدول تلقائيًا'));
        expect(sField.hintEn, isNotEmpty);
      }
      for (final f in entriesDef.fields) {
        expect(entryKeys, contains(f.key), reason: 'entries.${f.key}');
      }
      for (final f in pagesDef.fields) {
        expect(pageKeys, contains(f.key), reason: 'pages.${f.key}');
      }
    });
  });
}
