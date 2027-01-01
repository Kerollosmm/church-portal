import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

CollectionDef _col(String name) => adminCollections.firstWhere((c) => c.name == name);

void main() {
  setUpAll(registerAdminStrings);

  group('PR #724 CodeRabbit preset-boundary link and preview parity', () {
    testWidgets(
      'DocEditor refreshes previewPageSlugs when hideMeetings preset expires so PagePreviewScreen shows restored meetings page button',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var nowUtc = DateTime.utc(2027, 4, 15, 12, 0, 0);
        final presetMap = SeasonPreset(
          seasonId: 'hw',
          seasonKey: 'holy_week',
          appliedAt: DateTime.utc(2027, 4, 10),
          startsAt: DateTime.utc(2027, 4, 14),
          endsAt: DateTime.utc(2027, 4, 15, 12, 0, 1),
          options: const [PresetOption.hideMeetings],
          isStaged: true,
        ).toMap();
        final repo = TestAdminBackend(
          initialDocs: {
            'settings/features': {
              'sections': {
                Sections.meetings: true,
                Sections.services: false,
                Sections.customPages: true,
                Sections.customSections: true,
              },
              'seasonPreset': presetMap,
            },
          },
          initialCollections: {
            'pages': [
              const AdminDoc('p-meet', {
                'slug': 'meetings-guide',
                'titleAr': 'دليل الاجتماعات',
                'placement': PagePlacements.section,
                'categoryId': BuiltInSections.meetings,
                'visible': true,
                'order': 0,
              }),
              const AdminDoc('p-serv', {
                'slug': 'services-guide',
                'titleAr': 'دليل الخدمات',
                'placement': PagePlacements.section,
                'categoryId': BuiltInSections.services,
                'visible': true,
                'order': 1,
              }),
              AdminDoc('p-host', {
                'slug': 'host-page',
                'titleAr': 'صفحة رئيسية',
                'visible': true,
                'order': 2,
                'blocks': [
                  const PageBlock(
                    type: BlockTypes.button,
                    textAr: 'افتح دليل الاجتماعات',
                    url: '/page/meetings-guide',
                  ).encode(),
                  const PageBlock(
                    type: BlockTypes.button,
                    textAr: 'افتح دليل الخدمات',
                    url: '/page/services-guide',
                  ).encode(),
                ],
              }),
            ],
            'categories': const [],
            'entries': const [],
          },
        );

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(def: _col('pages'), repo: repo, now: () => nowUtc),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.text('صفحة رئيسية'));
        await tester.pumpAndSettle();

        // Advance past hideMeetings expiry while DocEditor stays open.
        nowUtc = DateTime.utc(2027, 4, 15, 12, 0, 2);
        await tester.pump(const Duration(seconds: 2));

        await tester.tap(find.byKey(const Key('editor-preview-top')));
        await tester.pumpAndSettle();

        expect(find.text('افتح دليل الاجتماعات'), findsOneWidget);
        expect(find.text('افتح دليل الخدمات'), findsNothing);
      },
    );

    testWidgets(
      'DocEditor keeps /page/ under manually disabled /public-services disabled when unrelated hideMeetings preset expires',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var nowUtc = DateTime.utc(2027, 4, 15, 12, 0, 0);
        final presetMap = SeasonPreset(
          seasonId: 'hw',
          seasonKey: 'holy_week',
          appliedAt: DateTime.utc(2027, 4, 10),
          startsAt: DateTime.utc(2027, 4, 14),
          endsAt: DateTime.utc(2027, 4, 15, 12, 0, 1),
          options: const [PresetOption.hideMeetings],
          isStaged: true,
        ).toMap();
        final repo = TestAdminBackend(
          initialDocs: {
            'settings/features': {
              'sections': {
                Sections.meetings: true,
                Sections.services: false,
                Sections.customPages: true,
                Sections.customSections: true,
              },
              'seasonPreset': presetMap,
            },
          },
          initialCollections: {
            'pages': const [
              AdminDoc('p-meet', {
                'slug': 'meetings-guide',
                'titleAr': 'دليل الاجتماعات',
                'placement': PagePlacements.section,
                'categoryId': BuiltInSections.meetings,
                'visible': true,
                'order': 0,
              }),
              AdminDoc('p-serv', {
                'slug': 'services-guide',
                'titleAr': 'دليل الخدمات',
                'placement': PagePlacements.section,
                'categoryId': BuiltInSections.services,
                'visible': true,
                'order': 1,
              }),
            ],
            'categories': const [
              AdminDoc('c1', {'slug': 'c1-slug', 'nameAr': 'قسم 1', 'visible': true, 'order': 0}),
            ],
            'entries': const [
              AdminDoc('e1', {
                'titleAr': 'عنصر مرتبط بالخدمات',
                'categoryId': 'c1',
                'visible': true,
                'externalUrl': '/page/services-guide',
                'order': 0,
              }),
            ],
          },
        );

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(def: _col('entries'), repo: repo, now: () => nowUtc),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.text('عنصر مرتبط بالخدمات'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('group-advanced')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('linkWarn-externalUrl')), findsOneWidget);
        expect(find.text(adminStrings['linkWarnDisabledRoute']![0]), findsOneWidget);

        // Expire unrelated hideMeetings preset: services-guide must STAY disabledRoute.
        nowUtc = DateTime.utc(2027, 4, 15, 12, 0, 2);
        await tester.pump(const Duration(seconds: 2));

        expect(find.byKey(const ValueKey('linkWarn-externalUrl')), findsOneWidget);
        expect(find.text(adminStrings['linkWarnDisabledRoute']![0]), findsOneWidget);

        // Picker keeps disabled badge on /page/services-guide while /page/meetings-guide recovers.
        await tester.tap(find.byKey(const ValueKey('linkPick-externalUrl')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('linkTargetStatus-/page/services-guide')), findsOneWidget);
        expect(find.byKey(const ValueKey('linkTargetStatus-/page/meetings-guide')), findsNothing);
        Navigator.of(tester.element(find.byKey(const ValueKey('linkTarget-/page/meetings-guide')))).pop();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'standalone DocEditor without linkPreviewSource never promotes explicit disabledRoute /page/ to live on unrelated section changes',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var nowUtc = DateTime.utc(2027, 4, 15, 12, 0, 0);
        final preset = SeasonPreset(
          seasonId: 'hw',
          seasonKey: 'holy_week',
          appliedAt: DateTime.utc(2027, 4, 10),
          startsAt: DateTime.utc(2027, 4, 14),
          endsAt: DateTime.utc(2027, 4, 15, 12, 0, 1),
          options: const [PresetOption.hideMeetings],
          isStaged: true,
        );
        final features = FeatureSettings(
          sections: const {
            Sections.meetings: true,
            Sections.services: false,
            Sections.customPages: true,
          },
          seasonPreset: preset,
        );
        await tester.pumpWidget(adminTestApp(
          DocEditor(
            title: 'تعديل عنصر',
            def: _col('entries'),
            fields: _col('entries').fields,
            data: const {
              'titleAr': 'عنصر مرتبط بالخدمات',
              'categoryId': 'c1',
              'visible': true,
              'externalUrl': '/page/services-guide',
            },
            dynamicChoices: const {
              'categories': [('c1', 'قسم 1')],
            },
            features: features,
            now: () => nowUtc,
            linkTargets: const [
              ('/page/services-guide', 'دليل الخدمات'),
            ],
            linkTargetStatuses: const {
              '/page/services-guide': LinkTargetStatus.disabledRoute,
            },
            previewPageSlugs: const {},
            onSave: (_) async {},
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('group-advanced')));
        await tester.pumpAndSettle();

        nowUtc = DateTime.utc(2027, 4, 15, 12, 0, 2);
        await tester.pump(const Duration(seconds: 2));

        expect(find.byKey(const ValueKey('linkWarn-externalUrl')), findsOneWidget);
        expect(find.text(adminStrings['linkWarnDisabledRoute']![0]), findsOneWidget);
      },
    );
  });
}
