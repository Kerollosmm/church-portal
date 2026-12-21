import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';

class _FakeModel implements AssistantModel {
  final Future<String?> future;
  _FakeModel(this.future);

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) =>
      future;

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async {}
}

SeedData _loadSeed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

Widget _wrap(
  Widget child, {
  Locale locale = const Locale('ar'),
  List<dynamic> overrides = const [],
}) =>
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
        ...overrides,
      ].cast(),
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale),
        home: Scaffold(body: child),
      ),
    );

void main() {
  group('P0.1: isTestOrDraftPriest guard', () {
    test('filters test/draft/placeholder priest records while keeping real clergy', () {
      const testPriest = Priest(
        id: 'p-test-1',
        name: 'A test 2026-11-30',
        nameEn: 'A test 2026-11-30',
        rank: 'priest',
      );
      const arabicTestPriest = Priest(
        id: 'p-ar-test',
        name: 'تجربة اختبار',
        nameEn: '',
        rank: 'priest',
      );
      const realPriest = Priest(
        id: 'p-real-1',
        name: 'القمص بولا كمال',
        nameEn: 'Fr. Paula Kamal',
        rank: 'hegumen',
        ordinationDate: '2001-05-12',
      );

      expect(isTestOrDraftPriest(testPriest), isTrue);
      expect(isTestOrDraftPriest(arabicTestPriest), isTrue);
      expect(isTestOrDraftPriest(realPriest), isFalse);
    });
  });

  group('P0.8, P0.9, P1.6: Arabic digit, prose & BiDi helpers', () {
    test('localizeArabicDisplayDigits converts standalone numerals while preserving URLs, emails, and Latin IDs', () {
      expect(localizeArabicDisplayDigits('تأسست عام 1968 الساعة 07:30'), 'تأسست عام ١٩٦٨ الساعة ٠٧:٣٠');
      expect(
        localizeArabicDisplayDigits('الرابط https://example.com/123 والبريد a1@b.com وكود sun-1 في 2026'),
        'الرابط https://example.com/123 والبريد a1@b.com وكود sun-1 في ٢٠٢٦',
      );
    });

    test('formatArabicProse normalizes 408م to ٤٠٨ م in Arabic', () {
      expect(formatArabicProse('تنيح عام 408م بسلام', arabic: true), 'تنيح عام ٤٠٨ م بسلام');
      expect(formatArabicProse('استشهد عام 408م.', arabic: true), 'استشهد عام ٤٠٨ م.');
      expect(formatArabicProse('Died in 408 AD', arabic: false), 'Died in 408 AD');
    });

    test('formatTransportDisplay fixes cramped بالـGPS and BiDi-isolates GPS and +20', () {
      final out = formatTransportDisplay('الوصول بالـGPS. اتصل على +201001234567', arabic: true);
      expect(out, contains('بنظام \u2066GPS\u2069.'));
      expect(out, contains('\u2066+٢٠\u2069'));
      expect(out, isNot(contains('بالـGPS')));
    });

    test('isolatePlus20Bidi isolates +20/+٢٠ cleanly in Arabic', () {
      expect(isolatePlus20Bidi('يقبل +20', arabic: true), 'يقبل \u2066+٢٠\u2069');
      expect(isolatePlus20Bidi('Accepts +20', arabic: false), 'Accepts +20');
    });
  });

  group('P0.1, P0.6, P1.3, P1.6: AboutPage visual & data-hygiene fixes', () {
    testWidgets('hides test priest records, shows real priests, and formats saint prose spacing', (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const priests = [
        Priest(id: 'test-2026', name: 'A test 2026-11-30', nameEn: 'A test 2026-11-30', rank: 'priest'),
        Priest(
          id: 'fr-real',
          name: 'القمص مرقس صادق',
          nameEn: 'Fr. Marcos Sadek',
          rank: 'hegumen',
          ordinationDate: '1998-03-15',
          bioAr: 'رُسم قسًا في 1998 ويخدم الكنيسة بمحبة.',
        ),
      ];
      const saints = [
        Saint(
          id: 'st-moussa',
          nameAr: 'الأنبا موسى الأسود',
          nameEn: 'St. Moses the Strong',
          feastCopticAr: '٢٤ بؤونة',
          feastGregorianAr: '١ يوليو',
          bioAr: 'استشهد عام 408م.',
        ),
      ];

      await tester.pumpWidget(_wrap(
        const AboutPage(),
        overrides: [
          priestsProvider.overrideWithValue(const AsyncData(priests)),
          saintsProvider.overrideWithValue(const AsyncData(saints)),
          milestonesProvider.overrideWithValue(const AsyncData([])),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          customPagesProvider.overrideWithValue(const AsyncData([])),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.text('A test 2026-11-30'), findsNothing);
      expect(find.text('القمص مرقس صادق'), findsOneWidget);
      expect(find.text('استشهد عام ٤٠٨ م.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('P0.7: AssistantPage compact utility header & parchment chat surface', () {
    testWidgets('uses compact header, parchment PosterSurfaceCard, and assistant-thinking copy', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final pending = Completer<String?>();
      await tester.pumpWidget(_wrap(
        const AssistantPage(),
        overrides: [
          assistantVisibleProvider.overrideWithValue(true),
          firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
          assistantModelProvider.overrideWithValue(_FakeModel(pending.future)),
          assistantUsageStoreProvider.overrideWith((ref) async => MemoryUsageStore()),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
        ],
      ));
      await tester.pumpAndSettle();

      final header = tester.widget<PageHeader>(find.byType(PageHeader));
      expect(header.compact, isTrue);

      final chatSurface = find.byKey(const Key('askChatSurface'));
      expect(chatSurface, findsOneWidget);
      expect(tester.widget<PosterSurfaceCard>(chatSurface).variant, PosterSurfaceVariant.parchment);

      await tester.enterText(find.byKey(const Key('askInput')), 'ما مواعيد القداسات؟');
      await tester.tap(find.byTooltip('إرسال'));
      await tester.pump();

      expect(find.text('جارٍ البحث في بيانات الكنيسة…'), findsOneWidget);
      pending.complete('الجمعة الساعة ٧:٠٠ صباحًا');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('P0.8, P1.5, P1.7: ContactPage social icons, BiDi & form labels', () {
    testWidgets('uses Icons.chat_rounded for WhatsApp channel and isolates GPS/phone BiDi', (tester) async {
      tester.view.physicalSize = const Size(1280, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const settings = ChurchSettings(
        nameAr: 'كنيسة مارجرجس',
        nameEn: 'St. George Church',
        addressAr: 'الفنت، الفشن',
        addressEn: 'El-Fant',
        transportAr: 'يمكنك الوصول بالـGPS.',
        whatsappChannel: 'https://whatsapp.com/channel/example',
      );

      await tester.pumpWidget(_wrap(
        const ContactPage(),
        overrides: [
          settingsProvider.overrideWithValue(const AsyncData(settings)),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          priestsProvider.overrideWithValue(const AsyncData([])),
          customPagesProvider.overrideWithValue(const AsyncData([])),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.chat_rounded), findsWidgets);
      expect(find.byIcon(Icons.campaign_outlined), findsNothing);
      expect(find.textContaining('بنظام \u2066GPS\u2069.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
