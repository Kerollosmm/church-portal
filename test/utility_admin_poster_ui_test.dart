import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart' show SeedRepository;
import 'package:church_portal/data/seed_data.dart' show SeedData;
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/donations.dart';
import 'package:church_portal/state/donations_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/assistant_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/donations_page.dart';
import 'package:church_portal/ui/pages/news_page.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin/admin_test_helpers.dart';
import 'helpers/poster_guard_helper.dart';

Widget _publicWrap(
  Widget child, {
  double textScale = 1.0,
}) {
  final seedRepo = SeedRepository(SeedData(const {}));
  final sampleDonations = const [
    DonationCategory(
      id: 'general',
      titleAr: 'التبرعات والعشور',
      titleEn: 'Donations & Tithes',
      descAr: 'وسائل التحويل الرسمية للكنيسة',
      descEn: 'Official church transfer methods',
      order: 1,
      visible: true,
      methods: [
        DonationMethod(
          type: DonationMethodTypes.instapay,
          labelAr: 'إنستاباي',
          labelEn: 'InstaPay',
          value: 'church@instapay',
        ),
        DonationMethod(
          type: DonationMethodTypes.vodafoneCash,
          labelAr: 'فودافون كاش',
          labelEn: 'Vodafone Cash',
          value: '01000000000',
        ),
      ],
    ),
  ];
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(seedRepo),
      donationsProvider.overrideWith((_) => Stream.value(sampleDonations)),
      assistantVisibleProvider.overrideWithValue(true),
    ],
    child: MaterialApp(
      theme: buildTheme(const Locale('ar')),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, w) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: w!,
        ),
      ),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('UI-3 Static Poster Guard', () {
    test('zero forbidden primitives or legacy wrappers across migrated utility & admin chrome files', () {
      const migratedFiles = [
        'lib/ui/pages/news_page.dart',
        'lib/ui/pages/donations_page.dart',
        'lib/ui/pages/contact_page.dart',
        'lib/ui/pages/assistant_page.dart',
        'lib/ui/pages/search_page.dart',
        'lib/ui/admin/admin_page.dart',
        'lib/ui/admin/screen_header.dart',
        'lib/ui/admin/state_switch.dart',
        'lib/ui/admin/admin_stream_error.dart',
        'lib/ui/admin/unsaved_bar.dart',
        'lib/ui/admin/assistant_admin.dart',
      ];
      final violations = auditMigratedFiles(migratedFiles.map(File.new));
      expect(
        violations,
        isEmpty,
        reason: 'Found poster guard violations:\n${violations.join('\n')}',
      );
    });
  });

  group('UI-3 DocEditor Single Save Action (Requirement 5)', () {
    testWidgets('تعديل — المواسم has 0 duplicate top/in-body Save buttons and 1 sticky bottom Save button on edit',
        (tester) async {
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      final seasonsDef = collectionById('seasons')!;

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'تعديل — المواسم',
          fields: seasonsDef.fields,
          def: seasonsDef,
          docId: 'great_lent_2027',
          popOnSave: false,
          data: {
            'key': 'holy_week',
            'nameAr': 'الصوم الكبير',
            'nameEn': 'Great Lent',
            'startsAt': CairoTime.at(2027, 2, 15, 0).toUtc(),
            'endsAt': CairoTime.at(2027, 4, 10, 23 * 60 + 59).toUtc(),
            'active': false,
            'replacesRegular': false,
          },
          onSave: (d) async => saved = d,
        ),
      ));
      await tester.pumpAndSettle();

      // Clean state: zero duplicate top/in-body Save buttons, UnsavedBar hidden.
      expect(find.byKey(const Key('editor-save')), findsNothing);
      expect(find.byKey(const Key('editor-save-top')), findsNothing);
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
      expect(find.byKey(const ValueKey('unsaved-bar-save')), findsNothing);

      // First edit marks form dirty and reveals the ONE sticky bottom Save button.
      final nameField = find.widgetWithText(TextFormField, 'الصوم الكبير');
      expect(nameField, findsOneWidget);
      await tester.enterText(nameField, 'الصوم الكبير المبارك');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('editor-save')), findsNothing);
      expect(find.byKey(const Key('editor-save-top')), findsNothing);
      expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('unsaved-bar-save')), findsOneWidget);

      final saveBtn = tester.widget<FilledButton>(find.byKey(const ValueKey('unsaved-bar-save')));
      expect(saveBtn.onPressed, isNotNull);
      final saveSize = tester.getSize(find.byKey(const ValueKey('unsaved-bar-save')));
      expect(saveSize.width, greaterThanOrEqualTo(48));
      expect(saveSize.height, greaterThanOrEqualTo(48));

      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
    });
  });

  group('UI-3 Admin Assistant Single Page Scroll (Requirement 6)', () {
    for (final viewport in const [
      (label: 'mobile 390px', size: Size(390, 844)),
      (label: 'desktop 1366px', size: Size(1366, 900)),
    ]) {
      testWidgets('المساعد الذكي scrolls as one page and top AssistantSwitches card scrolls away (${viewport.label})',
          (tester) async {
        tester.view.physicalSize = viewport.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repo = TestAdminBackend(initialDocs: {
          'settings/church': const {
            'nameAr': 'كنيسة الشهيد مارجرجس',
            'assistantEnabled': true,
          },
          'settings/features': const {
            'sections': {'assistant': true},
          },
          'settings/assistant': const {
            'welcomeAr': 'أهلاً بك في مساعد الكنيسة',
            'instructionsAr': 'أجب بإيجاز وبأسلوب كنسي مهذب.',
          },
        });

        await tester.pumpWidget(adminTestApp(
          AssistantAdminScreen(repo: repo, isOwner: true, appCheckActive: true),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Only one primary vertical Scrollable (no nested scroll container pinning the top card).
        final scrollableFinder = find.byType(SingleChildScrollView).first;
        final switchesFinder = find.byType(AssistantSwitches);
        expect(switchesFinder, findsOneWidget);

        final initialBottom = tester.getBottomLeft(switchesFinder).dy;
        expect(initialBottom, greaterThan(0));

        // Drag down through the page; the top AssistantSwitches card must scroll away cleanly.
        await tester.drag(scrollableFinder, const Offset(0, -700));
        await tester.pumpAndSettle();

        final scrolledTop = tester.getTopLeft(switchesFinder).dy;
        final scrolledBottom = tester.getBottomLeft(switchesFinder).dy;
        expect(scrolledTop, lessThan(0));
        expect(scrolledBottom, lessThan(initialBottom - 200));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('UI-3 Public Utility Routes RTL, 200% Text Scaling & Zero Overflow', () {
    final routes = <(String, Widget Function())>[
      ('/news', () => const NewsPage()),
      ('/contact', () => const ContactPage()),
      ('/ask', () => const AssistantPage()),
      ('/search', () => const SearchPage()),
      ('/donations', () => const DonationsPage()),
    ];

    for (final (routeName, builder) in routes) {
      for (final viewport in const [
        (label: '390px @ 200%', size: Size(390, 844), scale: 2.0),
        (label: '1366px @ 100%', size: Size(1366, 900), scale: 1.0),
      ]) {
        testWidgets('$routeName renders cleanly in AR RTL (${viewport.label}) with Poster components', (tester) async {
          tester.view.physicalSize = viewport.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(_publicWrap(builder(), textScale: viewport.scale));
          await tester.pump(const Duration(milliseconds: 250));
          await tester.pump(const Duration(milliseconds: 250));

          final hasPoster = find.byType(PosterSurfaceCard, skipOffstage: false).evaluate().isNotEmpty ||
              find.byType(PosterStateCard, skipOffstage: false).evaluate().isNotEmpty ||
              find.byType(PosterSectionHeader, skipOffstage: false).evaluate().isNotEmpty ||
              find.byType(PosterDateTab, skipOffstage: false).evaluate().isNotEmpty;
          if (!hasPoster && find.byType(Scrollable).evaluate().isNotEmpty) {
            await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
            await tester.pump(const Duration(milliseconds: 250));
          }

          expect(tester.takeException(), isNull, reason: 'Unexpected error/overflow on $routeName (${viewport.label})');
          if (routeName == '/ask') {
            expect(find.byKey(const Key('askChatList')), findsOneWidget);
            expect(find.byKey(const Key('askComposer')), findsOneWidget);
          } else {
            expect(
              find.byType(PosterSurfaceCard, skipOffstage: false).evaluate().isNotEmpty ||
                  find.byType(PosterStateCard, skipOffstage: false).evaluate().isNotEmpty ||
                  find.byType(PosterSectionHeader, skipOffstage: false).evaluate().isNotEmpty ||
                  find.byType(PosterDateTab, skipOffstage: false).evaluate().isNotEmpty,
              isTrue,
              reason: '$routeName should render Poster system widgets',
            );
          }
        });
      }
    }
  });
}
