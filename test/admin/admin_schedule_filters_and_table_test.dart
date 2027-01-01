import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart' show registerAdminStrings;
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

List<AdminDoc> _sampleLiturgies(DateTime staleUtc) => [
      AdminDoc('l_sun', {
        'nameAr': 'قداس الأحد الأول',
        'type': 'mass',
        'weekday': 7,
        'start': '07:00',
        'end': '09:00',
        'placeAr': 'الكنيسة الكبرى',
        'visible': true,
        'updatedAt': staleUtc,
        'updatedBy': 'servant@church.org',
      }),
      AdminDoc('l_mon', {'nameAr': 'قداس الإثنين', 'type': 'mass', 'weekday': 1, 'start': '07:30', 'visible': true}),
      AdminDoc('l_tue', {'nameAr': 'قداس الثلاثاء', 'type': 'mass', 'weekday': 2, 'start': '07:30', 'visible': true}),
      AdminDoc('l_wed', {'nameAr': 'قداس الأربعاء', 'type': 'mass', 'weekday': 3, 'start': '07:30', 'visible': true}),
      AdminDoc('l_thu', {'nameAr': 'قداس الخميس', 'type': 'mass', 'weekday': 4, 'start': '07:30', 'visible': true}),
      AdminDoc('l_fri', {
        'nameAr': 'قداس الجمعة الصباحي',
        'type': 'mass',
        'weekday': 5,
        'start': '06:30',
        'end': '08:30',
        'placeAr': 'مذبح مارمرقس',
        'visible': true,
        'updatedAt': staleUtc,
      }),
      AdminDoc('l_fri_hidden', {
        'nameAr': 'قداس الجمعة المخفي',
        'type': 'mass',
        'weekday': 5,
        'start': '09:00',
        'visible': false,
      }),
      AdminDoc('l_sat_vespers', {
        'nameAr': 'عشية السبت',
        'type': 'vespers',
        'weekday': 6,
        'start': '18:30',
        'end': '20:00',
        'placeAr': 'الكنيسة الكبرى',
        'visible': true,
      }),
      // 2026-11-06 is a Friday in Cairo time.
      AdminDoc('l_oneoff_fri', {
        'nameAr': 'قداس عيد خاص',
        'type': 'mass',
        'date': CairoTime.at(2026, 11, 6).toUtc(),
        'start': '08:00',
        'visible': true,
      }),
    ];

List<AdminDoc> _allStageMeetings(DateTime staleUtc) {
  const stages = [
    'angels',
    'primary',
    'preparatory',
    'secondary',
    'youth',
    'university',
    'graduates',
    'family',
    'men',
    'women',
    'elderly',
  ];
  return [
    for (var i = 0; i < stages.length; i++)
      AdminDoc('m_${stages[i]}', {
        'nameAr': 'اجتماع ${stages[i]}',
        'stage': stages[i],
        'weekday': 5,
        'start': '18:00',
        'end': '19:30',
        'hallAr': 'قاعة ${i + 1}',
        'visible': true,
        'updatedAt': staleUtc,
        'updatedBy': 'secretary@church.org',
      }),
  ];
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  final liturgiesDef = collectionById('liturgies')!;
  final meetingsDef = collectionById('meetings')!;
  final facilitiesDef = collectionById('facilities')!;
  final nowUtc = CairoTime.at(2026, 12, 9, 12 * 60).toUtc();
  final staleUtc = CairoTime.at(2026, 10, 15, 10 * 60).toUtc();

  group('filterAdminDocs domain filters', () {
    test('liturgyFilter covers all 9 values including vespers and one-off dates', () {
      final docs = _sampleLiturgies(staleUtc);
      const expected = {
        LiturgyScheduleFilter.all: 9,
        LiturgyScheduleFilter.sunday: 1,
        LiturgyScheduleFilter.monday: 1,
        LiturgyScheduleFilter.tuesday: 1,
        LiturgyScheduleFilter.wednesday: 1,
        LiturgyScheduleFilter.thursday: 1,
        LiturgyScheduleFilter.friday: 3, // l_fri, l_fri_hidden, l_oneoff_fri
        LiturgyScheduleFilter.saturday: 1, // l_sat_vespers
        LiturgyScheduleFilter.vespers: 1, // l_sat_vespers
      };
      for (final entry in expected.entries) {
        final result = filterAdminDocs(liturgiesDef, docs, liturgyFilter: entry.key);
        expect(result.length, entry.value, reason: entry.key.name);
      }
      final friIds = filterAdminDocs(liturgiesDef, docs, liturgyFilter: LiturgyScheduleFilter.friday)
          .map((d) => d.id)
          .toList();
      expect(friIds, containsAll(['l_fri', 'l_fri_hidden', 'l_oneoff_fri']));
      // Non-liturgy collection ignores liturgyFilter.
      expect(filterAdminDocs(facilitiesDef, docs, liturgyFilter: LiturgyScheduleFilter.vespers).length, docs.length);
    });

    test('meetingStageFilter covers all 4 groups across all 11 stages', () {
      final docs = _allStageMeetings(staleUtc);
      expect(filterAdminDocs(meetingsDef, docs, meetingStageFilter: MeetingStageGroupFilter.all).length, 11);
      expect(
        filterAdminDocs(meetingsDef, docs, meetingStageFilter: MeetingStageGroupFilter.sundaySchool)
            .map((d) => d.data['stage']),
        ['angels', 'primary', 'preparatory', 'secondary'],
      );
      expect(
        filterAdminDocs(meetingsDef, docs, meetingStageFilter: MeetingStageGroupFilter.youth)
            .map((d) => d.data['stage']),
        ['youth', 'university', 'graduates'],
      );
      expect(
        filterAdminDocs(meetingsDef, docs, meetingStageFilter: MeetingStageGroupFilter.general)
            .map((d) => d.data['stage']),
        ['family', 'men', 'women', 'elderly'],
      );
      // Non-meeting collection ignores meetingStageFilter.
      expect(filterAdminDocs(facilitiesDef, docs, meetingStageFilter: MeetingStageGroupFilter.youth).length, 11);
    });

    test('domain filters compose cleanly with ListFilter and Arabic text search', () {
      final docs = _sampleLiturgies(staleUtc);
      final visibleFriday = filterAdminDocs(
        liturgiesDef,
        docs,
        filter: ListFilter.visible,
        liturgyFilter: LiturgyScheduleFilter.friday,
      );
      expect(visibleFriday.map((d) => d.id), ['l_fri', 'l_oneoff_fri']);

      final searchedFriday = filterAdminDocs(
        liturgiesDef,
        docs,
        filter: ListFilter.visible,
        liturgyFilter: LiturgyScheduleFilter.friday,
        query: 'الصباحي',
      );
      expect(searchedFriday.map((d) => d.id), ['l_fri']);
    });
  });

  group('390px Arabic RTL mobile schedule filters & stale-badge de-noise', () {
    testWidgets('liturgies pills scroll without overflow, meet 48x48, filter items, pre-fill Add, and suppress card stale badge',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {'liturgies': _sampleLiturgies(staleUtc)});
      await tester.pumpWidget(
        adminTestApp(
          locale: const Locale('ar'),
          CollectionListScreen(repo: repo, def: liturgiesDef, now: () => nowUtc),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('liturgy-filter-strip')), findsOneWidget);
      expect(find.byKey(const Key('schedule-view-toggle')), findsNothing);
      expect(find.byKey(const ValueKey('section-freshness-liturgies')), findsOneWidget);

      // Verify >= 48x48 tap targets on pills.
      for (final f in [LiturgyScheduleFilter.all, LiturgyScheduleFilter.sunday, LiturgyScheduleFilter.friday]) {
        final pill = find.byKey(ValueKey('liturgyFilter-${f.name}'));
        await tester.ensureVisible(pill);
        await tester.pumpAndSettle();
        final size = tester.getSize(pill);
        expect(size.width, greaterThanOrEqualTo(48), reason: '${f.name} width');
        expect(size.height, greaterThanOrEqualTo(48), reason: '${f.name} height');
      }

      // Tap Friday -> narrows to 3 Friday entries; per-card stale badge suppressed while stamp text remains.
      await tester.ensureVisible(find.byKey(const ValueKey('liturgyFilter-friday')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('liturgyFilter-friday')));
      await tester.pumpAndSettle();
      expect(find.text('قداس الجمعة الصباحي'), findsOneWidget);
      expect(find.text('قداس الأحد الأول'), findsNothing);
      expect(find.byKey(const ValueKey('stamp-l_fri')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('stamp-l_fri')),
          matching: find.byKey(const ValueKey('stale-stamp-badge')),
        ),
        findsNothing,
      );

      // Scroll back to top so header Add button is mounted, then tap Add -> pre-fills weekday = 5 (Friday).
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('admin-add-liturgies')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'قداس جمعة جديد');
      await tester.enterText(find.byKey(const ValueKey('field-start')), '10:00');
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(repo.savedDocs.last.data['weekday'], 5);

      // Tap Vespers -> narrows to vespers and pre-fills type = 'vespers' on Add.
      final vespersPill = find.byKey(const ValueKey('liturgyFilter-vespers'));
      await tester.ensureVisible(vespersPill);
      await tester.pumpAndSettle();
      await tester.tap(vespersPill);
      await tester.pumpAndSettle();
      expect(find.text('عشية السبت'), findsOneWidget);
      expect(find.text('قداس الجمعة الصباحي'), findsNothing);

      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('admin-add-liturgies')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      // Verify type dropdown is pre-filled to 'vespers' (صلاة عشية).
      expect(find.text('صلاة عشية'), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('meetings stage pills meet 48x48, filter groups, scope bulk actions, and suppress card stale badge',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {'meetings': _allStageMeetings(staleUtc)});
      await tester.pumpWidget(
        adminTestApp(
          locale: const Locale('ar'),
          CollectionListScreen(repo: repo, def: meetingsDef, now: () => nowUtc),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('meeting-stage-filter-strip')), findsOneWidget);
      expect(find.byKey(const ValueKey('section-freshness-meetings')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('stamp-m_angels')),
          matching: find.byKey(const ValueKey('stale-stamp-badge')),
        ),
        findsNothing,
      );

      for (final g in MeetingStageGroupFilter.values) {
        final pill = find.byKey(ValueKey('meetingStageFilter-${g.name}'));
        await tester.ensureVisible(pill);
        await tester.pumpAndSettle();
        final size = tester.getSize(pill);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }

      // Filter to Sunday School (4 meetings) and enter bulk selection mode.
      final sundaySchoolPill = find.byKey(const ValueKey('meetingStageFilter-sundaySchool'));
      await tester.ensureVisible(sundaySchoolPill);
      await tester.pumpAndSettle();
      await tester.tap(sundaySchoolPill);
      await tester.pumpAndSettle();
      expect(find.text('اجتماع angels'), findsOneWidget);
      expect(find.text('اجتماع youth'), findsNothing);

      final selectBtn = find.byKey(const Key('admin-selectMode'));
      await tester.ensureVisible(selectBtn);
      await tester.pumpAndSettle();
      await tester.tap(selectBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bulk-select-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bulk-hide')));
      await tester.pumpAndSettle();

      expect(repo.batchCalls, hasLength(1));
      expect(repo.batchCalls.single.updates.keys.map((k) => k.$2).toSet(), {
        'm_angels',
        'm_primary',
        'm_preparatory',
        'm_secondary',
      });
      expect(tester.takeException(), isNull);
    });
  });

  group('1366px Arabic RTL desktop compact table mode', () {
    testWidgets('toggles between card grid and compact table at >=980px, fits 12+ rows, preserves actions & keyboard focus, falls back <980px',
        (tester) async {
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final manyLiturgies = [
        for (var i = 0; i < 14; i++)
          AdminDoc('l_$i', {
            'nameAr': 'قداس رقم ${i + 1}',
            'type': i == 13 ? 'vespers' : 'mass',
            'weekday': (i % 7) + 1,
            'start': '07:00',
            'end': '09:00',
            'placeAr': 'الكنيسة الكبرى',
            'visible': true,
            'updatedAt': staleUtc,
            'updatedBy': 'servant@church.org',
          }),
      ];
      final repo = TestAdminBackend(initialCollections: {'liturgies': manyLiturgies});
      await tester.pumpWidget(
        adminTestApp(
          locale: const Locale('ar'),
          CollectionListScreen(repo: repo, def: liturgiesDef, now: () => nowUtc),
        ),
      );
      await tester.pumpAndSettle();

      // Default is card grid; toggle is visible at 1366px.
      expect(find.byKey(const Key('schedule-view-toggle')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-grid-liturgies')), findsOneWidget);

      // Switch to compact table mode.
      await tester.tap(find.byKey(const Key('view-mode-table')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-compact-table-liturgies')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-grid-liturgies')), findsNothing);

      // Measure twelve rows against the available 900px viewport (accounting for
      // header, toolbar, filter strips, and table header via measured positions).
      final rowRects = [
        for (var i = 0; i < 14; i++) tester.getRect(find.byKey(ValueKey('l_$i'))),
      ]..sort((a, b) => a.top.compareTo(b.top));
      final tableTop = tester.getTopLeft(find.byKey(const ValueKey('admin-compact-table-liturgies'))).dy;
      expect(rowRects.first.top, greaterThan(tableTop));
      expect(rowRects[11].bottom, lessThanOrEqualTo(900));

      // Per-row stale badge omitted in compact table; toolbar freshness stamp remains.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('stamp-l_0')),
          matching: find.byKey(const ValueKey('stale-stamp-badge')),
        ),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('section-freshness-liturgies')), findsOneWidget);

      // Inline actions present with >= 48x48 targets.
      for (final key in ['edit-l_0', 'visibility-l_0', 'copy-wa-l_0', 'duplicate-l_0', 'delete-l_0']) {
        final f = find.byKey(ValueKey(key));
        expect(f, findsOneWidget, reason: key);
        final sz = tester.getSize(f);
        expect(sz.width, greaterThanOrEqualTo(48), reason: '$key width');
        expect(sz.height, greaterThanOrEqualTo(48), reason: '$key height');
      }

      // Visibility toggle works inline.
      await tester.tap(find.byKey(const ValueKey('visibility-l_0')));
      await tester.pumpAndSettle();
      expect(repo.updates.last.id, 'l_0');
      expect(repo.updates.last.data['visible'], false);

      // Edit button opens DocEditor.
      await tester.tap(find.byKey(const ValueKey('edit-l_0')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      // Keyboard tab traversal works cleanly.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(tester.takeException(), isNull);

      // Bulk selection mode renders row checkboxes in compact table.
      await tester.tap(find.byKey(const Key('admin-selectMode')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('select-l_0')), findsOneWidget);
      await tester.tap(find.byKey(const Key('bulk-cancel')));
      await tester.pumpAndSettle();

      // Resizing below 980px automatically falls back to cards and hides toggle.
      tester.view.physicalSize = const Size(900, 900);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('schedule-view-toggle')), findsNothing);
      expect(find.byKey(const ValueKey('admin-compact-table-liturgies')), findsNothing);
      expect(find.byKey(const ValueKey('admin-grid-liturgies')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('meetings compact table omits per-row stale badge and preserves AdminActionGuard delete locking',
        (tester) async {
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {'meetings': _allStageMeetings(staleUtc)});
      await tester.pumpWidget(
        adminTestApp(
          locale: const Locale('ar'),
          CollectionListScreen(repo: repo, def: meetingsDef, now: () => nowUtc),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('view-mode-table')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-compact-table-meetings')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('stamp-m_angels')),
          matching: find.byKey(const ValueKey('stale-stamp-badge')),
        ),
        findsNothing,
      );

      // Opening delete confirmation engages AdminActionGuard dialog lock, disabling other row delete/share buttons.
      await tester.tap(find.byKey(const ValueKey('delete-m_angels')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('confirm-ok')), findsOneWidget);
      final otherDelete = tester.widget<IconButton>(find.byKey(const ValueKey('delete-m_primary')));
      expect(otherDelete.onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('m_angels')), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('980px Arabic RTL compact table constrains dual badges without overflow at 200% text scaling',
        (tester) async {
      tester.view.physicalSize = const Size(980, 900);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(() {
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        tester.view.reset();
      });

      final dualBadgeDoc = AdminDoc('l_dual', {
        'nameAr': 'قداس الأحد الصباحي الطويل جداً بالكنيسة الكبرى',
        'type': 'mass',
        'weekday': 7,
        'start': '07:00',
        'end': '09:00',
        'placeAr': 'الكنيسة الكبرى',
        'visible': false,
        'sample': true,
        'updatedAt': staleUtc,
        'updatedBy': 'servant@church.org',
      });
      final repo = TestAdminBackend(initialCollections: {'liturgies': [dualBadgeDoc]});
      await tester.pumpWidget(
        adminTestApp(
          locale: const Locale('ar'),
          CollectionListScreen(repo: repo, def: liturgiesDef, now: () => nowUtc),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('view-mode-table')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('admin-compact-table-liturgies')), findsOneWidget);
      final titleCellRect = tester.getRect(find.byKey(const ValueKey('title-cell-l_dual')));
      final badgesFinder = find.byKey(const ValueKey('badges-l_dual'));
      final badgesRect = tester.getRect(badgesFinder);
      expect(find.descendant(of: badgesFinder, matching: find.byType(Text)), findsNWidgets(2));
      expect(badgesRect.left, greaterThanOrEqualTo(titleCellRect.left));
      expect(badgesRect.right, lessThanOrEqualTo(titleCellRect.right));
      expect(badgesRect.width, lessThan(titleCellRect.width));
      expect(tester.takeException(), isNull);
    });
  });
}
