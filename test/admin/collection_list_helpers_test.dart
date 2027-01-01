import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  final facilities = collectionById('facilities')!;
  final priests = collectionById('priests')!;

  test('filterAdminDocs list-filter truth table', () {
    final docs = [
      const AdminDoc('live', {'nameEn': 'Live', 'nameAr': 'متاح'}),
      const AdminDoc('hidden', {'nameEn': 'Hidden', 'nameAr': 'مخفي', 'visible': false}),
      const AdminDoc('sample', {'nameEn': 'Sample', 'nameAr': 'نموذج', 'sample': true}),
      AdminDoc('trashed', {'nameEn': 'Trashed', 'nameAr': 'محذوف', 'deletedAt': DateTime.utc(2026, 1, 1)}),
      AdminDoc('trashedHidden', {
        'nameEn': 'Trashed Hidden',
        'nameAr': 'محذوف مخفي',
        'visible': false,
        'deletedAt': DateTime.utc(2026, 1, 2),
      }),
    ];

    const cases = [
      (ListFilter.all, true, ['live', 'hidden', 'sample']),
      (ListFilter.all, false, ['live', 'hidden', 'sample', 'trashed', 'trashedHidden']),
      (ListFilter.visible, true, ['live', 'sample']),
      (ListFilter.visible, false, ['live', 'sample', 'trashed']),
      (ListFilter.hidden, true, ['hidden']),
      (ListFilter.hidden, false, ['hidden', 'trashedHidden']),
      (ListFilter.unconfirmed, true, ['sample']),
      (ListFilter.unconfirmed, false, ['sample']),
      (ListFilter.deleted, true, ['trashed', 'trashedHidden']),
      (ListFilter.deleted, false, ['live', 'hidden', 'sample', 'trashed', 'trashedHidden']),
    ];

    for (final (filter, filterSoftDeleted, expected) in cases) {
      expect(
        filterAdminDocs(facilities, docs, filter: filter, filterSoftDeleted: filterSoftDeleted).map((d) => d.id),
        expected,
        reason: '${filter.name} / filterSoftDeleted=$filterSoftDeleted',
      );
    }

    final withTrashedSample = [
      ...docs,
      AdminDoc('trashedSample', {'sample': true, 'deletedAt': DateTime.utc(2026, 1, 3)}),
    ];
    expect(
      filterAdminDocs(facilities, withTrashedSample, filter: ListFilter.unconfirmed, filterSoftDeleted: true)
          .map((d) => d.id),
      ['sample'],
    );
    expect(
      filterAdminDocs(facilities, withTrashedSample, filter: ListFilter.unconfirmed, filterSoftDeleted: false)
          .map((d) => d.id),
      ['sample', 'trashedSample'],
    );
  });

  test('filterAdminDocs priest status only applies to priests', () {
    const docs = [
      AdminDoc('p-default', {'nameEn': 'Abouna A'}),
      AdminDoc('p-empty', {'nameEn': 'Abouna B', 'status': ''}),
      AdminDoc('p-serving', {'nameEn': 'Abouna C', 'status': 'serving'}),
      AdminDoc('p-departed', {'nameEn': 'Abouna D', 'status': 'departed'}),
    ];

    final cases = [
      (priests, PriestStatusFilter.all, ['p-default', 'p-empty', 'p-serving', 'p-departed']),
      (priests, PriestStatusFilter.serving, ['p-default', 'p-empty', 'p-serving']),
      (priests, PriestStatusFilter.departed, ['p-departed']),
      (facilities, PriestStatusFilter.all, ['p-default', 'p-empty', 'p-serving', 'p-departed']),
      (facilities, PriestStatusFilter.serving, ['p-default', 'p-empty', 'p-serving', 'p-departed']),
      (facilities, PriestStatusFilter.departed, ['p-default', 'p-empty', 'p-serving', 'p-departed']),
    ];

    for (final (def, status, expected) in cases) {
      expect(
        filterAdminDocs(def, docs, statusFilter: status).map((d) => d.id),
        expected,
        reason: '${def.name} / ${status.name}',
      );
    }
  });

  test('filterAdminDocs query matches data text and doc id', () {
    const docs = [
      AdminDoc('doc-alpha-1', {'nameEn': 'Nursery Hall', 'nameAr': 'قاعة الحضانة'}),
      AdminDoc('priest-moussa', {'nameEn': 'Abouna Moussa', 'nameAr': 'أبونا موسى الأنبا'}),
      AdminDoc('Arabic-ID-٢', {'order': 42, 'visible': true}),
    ];

    const cases = [
      ('', ['doc-alpha-1', 'priest-moussa', 'Arabic-ID-٢']),
      ('   \t ', ['doc-alpha-1', 'priest-moussa', 'Arabic-ID-٢']),
      ('nursery', ['doc-alpha-1']),
      ('الحضانه', ['doc-alpha-1']),
      ('ابونا موسي', ['priest-moussa']),
      ('أَبُونَا', ['priest-moussa']),
      ('ALPHA-1', ['doc-alpha-1']),
      ('arabic-id-2', ['Arabic-ID-٢']),
      ('arabic-id-٢', ['Arabic-ID-٢']),
      ('42', <String>[]),
      ('missing', <String>[]),
    ];

    for (final (query, expected) in cases) {
      expect(
        filterAdminDocs(facilities, docs, query: query).map((d) => d.id),
        expected,
        reason: 'query="$query"',
      );
    }
  });

  test('filterAdminDocs respects CollectionDef filter', () {
    const docs = [
      AdminDoc('d1', {'kind': 'a'}),
      AdminDoc('d2', {'kind': 'b'}),
      AdminDoc('d3', {}),
    ];
    const kindField = FieldDef('kind', 'نوع', 'Kind', FieldType.choice, options: ['a', 'b'], defaultOption: 'a');
    const defA = CollectionDef('items', 'عناصر', 'Items', [kindField], ['kind'], filter: MapEntry('kind', 'a'));
    const defB = CollectionDef('items', 'عناصر', 'Items', [kindField], ['kind'], filter: MapEntry('kind', 'b'));

    expect(filterAdminDocs(defA, docs).map((d) => d.id), ['d1', 'd3']);
    expect(filterAdminDocs(defB, docs).map((d) => d.id), ['d2']);
  });

  group('nearestAdminScheduleBoundaryUtc', () {
    final nowUtc = DateTime.utc(2026, 1, 10, 12);

    test('categories uses entries and sectionPages, not docs', () {
      final earlierAnnounce = nowUtc.add(const Duration(minutes: 5));
      final docsOnly = [AdminDoc('cat', {'startsAt': nowUtc.add(const Duration(minutes: 10))})];
      expect(nearestAdminScheduleBoundaryUtc('categories', docsOnly, nowUtc), isNull);
      expect(
        nearestAdminScheduleBoundaryUtc(
          'categories',
          docsOnly,
          nowUtc,
          entries: [AdminDoc('e0', {'announceFrom': earlierAnnounce})],
        ),
        isNull,
      );

      final pageEnd = nowUtc.add(const Duration(minutes: 20));
      expect(
        nearestAdminScheduleBoundaryUtc(
          'categories',
          docsOnly,
          nowUtc,
          sectionPages: [AdminDoc('sp1', {'announceFrom': earlierAnnounce, 'endsAt': pageEnd})],
        ),
        pageEnd,
      );

      final entryStart = nowUtc.add(const Duration(minutes: 15));
      expect(
        nearestAdminScheduleBoundaryUtc(
          'categories',
          docsOnly,
          nowUtc,
          entries: [AdminDoc('e1', {'announceFrom': earlierAnnounce, 'startsAt': entryStart})],
          sectionPages: [AdminDoc('sp1', {'endsAt': pageEnd})],
        ),
        entryStart,
      );
    });

    test('endsAt at now is a boundary, startsAt at now is not', () {
      expect(
        nearestAdminScheduleBoundaryUtc('pages', [AdminDoc('p1', {'startsAt': nowUtc})], nowUtc),
        isNull,
      );
      expect(
        nearestAdminScheduleBoundaryUtc('pages', [AdminDoc('p2', {'endsAt': nowUtc})], nowUtc),
        nowUtc,
      );
      expect(
        nearestAdminScheduleBoundaryUtc('entries', [AdminDoc('e1', {'startsAt': nowUtc})], nowUtc),
        isNull,
      );
      expect(
        nearestAdminScheduleBoundaryUtc('entries', [AdminDoc('e2', {'endsAt': nowUtc})], nowUtc),
        nowUtc,
      );
    });

    test('seasons also consider announceFrom', () {
      final futureAnnounce = nowUtc.add(const Duration(minutes: 30));
      expect(
        nearestAdminScheduleBoundaryUtc('seasons', [AdminDoc('s1', {'announceFrom': nowUtc})], nowUtc),
        isNull,
      );
      expect(
        nearestAdminScheduleBoundaryUtc(
          'seasons',
          [AdminDoc('s2', {'announceFrom': futureAnnounce, 'startsAt': nowUtc.add(const Duration(hours: 2))})],
          nowUtc,
        ),
        futureAnnounce,
      );
      expect(
        nearestAdminScheduleBoundaryUtc('pages', [AdminDoc('p1', {'announceFrom': futureAnnounce})], nowUtc),
        isNull,
      );
    });

    test('alerts consider both startsAt and endsAt (including Cairo wall-clock strings)', () {
      final futureStart = nowUtc.add(const Duration(minutes: 5));
      final futureEnd = nowUtc.add(const Duration(minutes: 45));
      expect(
        nearestAdminScheduleBoundaryUtc('alerts', [AdminDoc('a1', {'startsAt': futureStart})], nowUtc),
        futureStart,
      );
      expect(
        nearestAdminScheduleBoundaryUtc(
          'alerts',
          [AdminDoc('a2', {'startsAt': futureStart, 'endsAt': futureEnd})],
          nowUtc,
        ),
        futureStart,
      );
      expect(
        nearestAdminScheduleBoundaryUtc('alerts', [AdminDoc('a3', {'endsAt': nowUtc})], nowUtc),
        nowUtc,
      );
    });

    test('liturgies and meetings consider Cairo midnight validFrom and validUntil boundaries', () {
      final cairoMidday = CairoTime.at(2026, 5, 10, 12 * 60).toUtc();
      final nextDayMidnight = CairoTime.at(2026, 5, 11).toUtc();
      final dayAfterEndMidnight = CairoTime.at(2026, 5, 13).toUtc();
      expect(
        nearestAdminScheduleBoundaryUtc(
          'liturgies',
          [
            AdminDoc('l1', {'weekday': 5, 'validFrom': '2026-05-11', 'validUntil': '2026-05-12'}),
          ],
          cairoMidday,
        ),
        nextDayMidnight,
      );
      expect(
        nearestAdminScheduleBoundaryUtc(
          'meetings',
          [
            AdminDoc('m1', {'weekday': 5, 'validFrom': '2026-05-09', 'validUntil': '2026-05-12'}),
          ],
          cairoMidday,
        ),
        dayAfterEndMidnight,
      );
    });

    test('meetings and seasons include staged seasonPreset startsAt and endsAt transitions', () {
      final presetStart = nowUtc.add(const Duration(minutes: 10));
      final presetEnd = nowUtc.add(const Duration(hours: 2));
      final features = FeatureSettings(
        seasonPreset: SeasonPreset(
          seasonId: 'hw',
          seasonKey: 'holy_week',
          startsAt: presetStart,
          endsAt: presetEnd,
          options: const [PresetOption.hideMeetings],
          isStaged: true,
        ),
      );
      expect(
        nearestAdminScheduleBoundaryUtc('meetings', const [], nowUtc, features: features),
        presetStart,
      );
      expect(
        nearestAdminScheduleBoundaryUtc('meetings', const [], presetStart, features: features),
        presetEnd,
      );
      expect(
        nearestAdminScheduleBoundaryUtc('seasons', const [], nowUtc, features: features),
        presetStart,
      );
    });

    test('unknown collection returns null', () {
      final future = nowUtc.add(const Duration(hours: 1));
      final docs = [AdminDoc('x1', {'startsAt': future, 'endsAt': future, 'announceFrom': future})];
      expect(nearestAdminScheduleBoundaryUtc('priests', docs, nowUtc), isNull);
      expect(
        nearestAdminScheduleBoundaryUtc('unknown', docs, nowUtc, entries: docs, sectionPages: docs),
        isNull,
      );
    });

    test('past-only boundaries return null', () {
      final past = nowUtc.subtract(const Duration(seconds: 1));
      expect(
        nearestAdminScheduleBoundaryUtc(
          'seasons',
          [
            AdminDoc('empty', {}),
            AdminDoc('s1', {'announceFrom': past, 'startsAt': past, 'endsAt': past}),
          ],
          nowUtc,
        ),
        isNull,
      );
      expect(
        nearestAdminScheduleBoundaryUtc(
          'categories',
          const [],
          nowUtc,
          entries: [AdminDoc('e1', {'startsAt': past, 'endsAt': past})],
          sectionPages: [AdminDoc('sp1', {'startsAt': past, 'endsAt': past})],
        ),
        isNull,
      );
    });

    test('earliest of several future boundaries wins', () {
      final t5 = nowUtc.add(const Duration(minutes: 5));
      final t10 = nowUtc.add(const Duration(minutes: 10));
      final t20 = nowUtc.add(const Duration(minutes: 20));
      final result = nearestAdminScheduleBoundaryUtc(
        'seasons',
        [
          AdminDoc('d1', {
            'announceFrom': nowUtc.subtract(const Duration(minutes: 1)),
            'startsAt': nowUtc,
            'endsAt': t20,
          }),
          AdminDoc('d2', {
            'announceFrom': t10.millisecondsSinceEpoch,
            'startsAt': '2026-01-10T14:05:00+02:00',
          }),
        ],
        nowUtc,
      );
      expect(result, t5);
      expect(result?.isUtc, isTrue);
    });
  });

  group('itemPublicPathFor section-placed pages', () {
    final pagesDef = collectionById('pages')!;
    final presetStart = CairoTime.at(2026, 4, 5, 0).toUtc();
    final presetEnd = CairoTime.at(2026, 4, 12, 23 * 60).toUtc();
    final duringPreset = CairoTime.at(2026, 4, 7, 12 * 60).toUtc();

    test('suppresses path when parent built-in section is disabled or paused by season preset', () {
      const meetingsPage = {
        'slug': 'meetings-guide',
        'placement': PagePlacements.section,
        'categoryId': BuiltInSections.meetings,
        'visible': true,
      };
      final presetFeatures = FeatureSettings(
        sections: const {Sections.meetings: true},
        seasonPreset: SeasonPreset(
          seasonId: 'hw-2026',
          seasonKey: 'holy_week',
          startsAt: presetStart,
          endsAt: presetEnd,
          options: const [PresetOption.hideMeetings],
          isStaged: true,
        ),
      );

      expect(
        itemPublicPathFor(
          pagesDef,
          'p1',
          meetingsPage,
          english: false,
          features: const FeatureSettings(sections: {Sections.meetings: false}),
          nowUtc: duringPreset,
        ),
        isNull,
      );
      expect(
        itemPublicPathFor(
          pagesDef,
          'p1',
          meetingsPage,
          english: false,
          features: presetFeatures,
          nowUtc: duringPreset,
        ),
        isNull,
      );
      expect(
        itemPublicPathFor(
          pagesDef,
          'p1',
          meetingsPage,
          english: false,
          features: presetFeatures,
          nowUtc: presetEnd.add(const Duration(hours: 1)),
        ),
        '/page/meetings-guide',
      );
    });

    test('suppresses path when parent custom category is hidden or customSections is disabled', () {
      const catPage = {
        'slug': 'retreat-page',
        'placement': PagePlacements.section,
        'categoryId': 'cat-1',
        'visible': true,
      };
      const linkPage = {
        'slug': 'direct-link',
        'placement': PagePlacements.link,
        'visible': true,
      };

      expect(
        itemPublicPathFor(
          pagesDef,
          'p2',
          catPage,
          english: false,
          features: FeatureSettings.defaults,
          nowUtc: duringPreset,
          parentCategoryVisible: false,
        ),
        isNull,
      );
      expect(
        itemPublicPathFor(
          pagesDef,
          'p2',
          catPage,
          english: false,
          features: const FeatureSettings(sections: {Sections.customSections: false}),
          nowUtc: duringPreset,
          parentCategoryVisible: true,
        ),
        isNull,
      );
      expect(
        itemPublicPathFor(
          pagesDef,
          'p2',
          catPage,
          english: false,
          features: FeatureSettings.defaults,
          nowUtc: duringPreset,
          parentCategoryVisible: true,
        ),
        '/page/retreat-page',
      );
      expect(
        itemPublicPathFor(
          pagesDef,
          'p3',
          linkPage,
          english: false,
          features: const FeatureSettings(sections: {Sections.customSections: false}),
          nowUtc: duringPreset,
        ),
        '/page/direct-link',
      );
    });
  });

  group('isCustomSectionPage', () {
    test('includes section and link placements and excludes nav', () {
      expect(
        isCustomSectionPage(const AdminDoc('p-sec', {'placement': PagePlacements.section})),
        isTrue,
      );
      expect(
        isCustomSectionPage(const AdminDoc('p-link', {'placement': PagePlacements.link})),
        isTrue,
      );
      expect(
        isCustomSectionPage(const AdminDoc('p-nav', {'placement': PagePlacements.nav})),
        isFalse,
      );
    });

    test('falls back to legacy showInNav when placement is missing or unknown', () {
      expect(
        isCustomSectionPage(const AdminDoc('p-legacy-nav', {'showInNav': true})),
        isFalse,
      );
      expect(
        isCustomSectionPage(const AdminDoc('p-legacy-link', {'showInNav': false})),
        isTrue,
      );
      expect(
        isCustomSectionPage(const AdminDoc('p-default', {})),
        isTrue,
      );
      expect(
        isCustomSectionPage(const AdminDoc('p-unknown-nav', {'placement': 'weird', 'showInNav': true})),
        isFalse,
      );
      expect(
        isCustomSectionPage(const AdminDoc('p-unknown-link', {'placement': 'weird', 'showInNav': false})),
        isTrue,
      );
    });
  });

  group('trashTypeTagKey', () {
    test('maps categories, pages, and entries/fallback to their tag keys', () {
      expect(trashTypeTagKey('categories'), 'trashSectionTag');
      expect(trashTypeTagKey('pages'), 'pageTag');
      expect(trashTypeTagKey('entries'), 'trashEntryTag');
      expect(trashTypeTagKey('alerts'), 'trashEntryTag');
      expect(trashTypeTagKey(''), 'trashEntryTag');
    });
  });
}
