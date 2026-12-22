import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/contact_info_column.dart';
import 'package:church_portal/ui/pages/news_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _easternDigitsRe = RegExp(r'[٠-٩۰-۹]');

class _TestNewsRepo extends SeedRepository {
  final List<Alert> items;
  _TestNewsRepo(this.items)
      : super(SeedData(const {
          'settings': {'nameAr': 'كنيسة مكسيموس ودوماديوس', 'nameEn': 'St. Maximus & Domadius Church'},
        }));

  @override
  Stream<List<Alert>> alerts() => Stream.value(items);

  @override
  Future<NewsArchivePage> newsArchivePage({int limit = newsArchivePageSize, Object? startAfter}) async =>
      NewsArchivePage(items: items, lastDoc: null, hasMore: false);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('PR #497 follow-up: RTL back arrow direction', () {
    testWidgets('mobile navbar back button uses direction-aware arrow_back_rounded mirrored in RTL and >= 48x48',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Future<void> pumpShell(Locale locale) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
              featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
              settingsProvider.overrideWithValue(const AsyncData(ChurchSettings(
                nameAr: 'كنيسة القديسين مكسيموس ودوماديوس',
                nameEn: 'Sts. Maximus & Domadius Church',
                addressAr: 'آخر شارع 45، العصافرة قبلي',
                addressEn: 'End of Street 45, El-Asafra Qebly',
              ))),
            ],
            child: MaterialApp(
              locale: locale,
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(locale),
              home: const AppShell(
                location: '/mass-schedule',
                child: SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      // Arabic RTL: Icons.arrow_back_rounded has matchTextDirection == true and
      // is horizontally mirrored (-1 on X) so it points right (→).
      await pumpShell(const Locale('ar'));
      final backBtnAr = find.byKey(const Key('backHome'));
      expect(backBtnAr, findsOneWidget);
      final sizeAr = tester.getSize(backBtnAr);
      expect(sizeAr.width, greaterThanOrEqualTo(48));
      expect(sizeAr.height, greaterThanOrEqualTo(48));
      final iconAr = tester.widget<Icon>(find.descendant(of: backBtnAr, matching: find.byType(Icon)));
      expect(iconAr.icon, Icons.arrow_back_rounded);
      expect(iconAr.icon!.matchTextDirection, isTrue);
      final rtlTransforms = tester
          .widgetList<Transform>(find.descendant(of: backBtnAr, matching: find.byType(Transform)))
          .where((t) => t.transform.storage[0] == -1.0);
      expect(rtlTransforms, isNotEmpty, reason: 'RTL back arrow must be mirrored to point right (→)');

      // English LTR: same icon is NOT mirrored so it points left (←).
      await pumpShell(const Locale('en'));
      final backBtnEn = find.byKey(const Key('backHome'));
      expect(backBtnEn, findsOneWidget);
      final ltrTransforms = tester
          .widgetList<Transform>(find.descendant(of: backBtnEn, matching: find.byType(Transform)))
          .where((t) => t.transform.storage[0] == -1.0);
      expect(ltrTransforms, isEmpty, reason: 'LTR back arrow must remain unmirrored pointing left (←)');
    });
  });

  group('PR #497 follow-up: Announcement card parity across /mass-schedule & /news', () {
    final alerts = [
      Alert(
        id: 'a1',
        titleAr: 'التبرعات',
        titleEn: 'Donations',
        bodyAr: 'تبرعات الكنيسة',
        bodyEn: 'Church donations',
        active: true,
        updatedAt: DateTime.utc(2026, 12, 17, 19, 50),
      ),
      Alert(
        id: 'a2',
        titleAr: 'تابع إعلانات الكنيسة أولاً بأول',
        titleEn: 'Follow parish announcements',
        bodyAr: 'انضم إلى قناة الكنيسة على واتساب.',
        bodyEn: 'Join the parish WhatsApp channel.',
        active: true,
        link: 'https://whatsapp.com/channel/example',
        updatedAt: DateTime.utc(2026, 11, 3, 10, 0),
      ),
    ];

    testWidgets('AlertBanner desktop renders matching 5px maroon accent bar on both cards and pill CTA', (tester) async {
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(_TestNewsRepo(alerts)),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            alertsProvider.overrideWithValue(AsyncData(alerts)),
            nowProvider.overrideWithValue(AsyncData(DateTime.utc(2026, 12, 21, 10, 0))),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: SingleChildScrollView(child: AlertBanner())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bar1 = find.byKey(const Key('alertAccentBar-a1'));
      final bar2 = find.byKey(const Key('alertAccentBar-a2'));
      expect(bar1, findsOneWidget);
      expect(bar2, findsOneWidget);
      expect(tester.getSize(bar1).width, 5.0);
      expect(tester.getSize(bar2).width, 5.0);

      final cta = find.byType(AlertLearnMoreButton);
      expect(cta, findsOneWidget);
      expect(tester.getSize(cta).height, greaterThanOrEqualTo(48));
      expect(find.descendant(of: cta, matching: find.byIcon(Icons.arrow_forward_rounded)), findsOneWidget);
    });

    testWidgets('/news desktop renders unified AlertLearnMoreButton pill CTA and 5px accent bars', (tester) async {
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(_TestNewsRepo(alerts)),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            alertsProvider.overrideWithValue(AsyncData(alerts)),
            nowProvider.overrideWithValue(AsyncData(DateTime.utc(2026, 12, 21, 10, 0))),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: NewsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('newsAccentBar-a1')), findsOneWidget);
      expect(find.byKey(const Key('newsAccentBar-a2')), findsOneWidget);
      final cta = find.byType(AlertLearnMoreButton);
      expect(cta, findsOneWidget);
      expect(tester.getSize(cta).height, greaterThanOrEqualTo(48));
      expect(find.descendant(of: cta, matching: find.byIcon(Icons.arrow_forward_rounded)), findsOneWidget);
      // Verify PageHeader lastUpdated pill uses consistent Western digits (no mixed Eastern digits).
      final stamp = tester.widget<Text>(find.byKey(const Key('pageHeaderLastUpdated'))).data!;
      expect(_easternDigitsRe.hasMatch(stamp), isFalse, reason: 'lastUpdated pill must not mix Eastern digits: $stamp');
      expect(stamp, contains('17 ديسمبر 2026'));
    });
  });

  group('PR #497 follow-up: NextMassCard mobile full-width box & desktop pairing', () {
    // Friday 2027-03-12 08:00 Cairo: first liturgy (07:00–11:00) is happening now, second (11:00–13:00) is next.
    final now = CairoTime.at(2027, 3, 12, 8 * 60);
    const liturgies = [
      Liturgy(id: 'vigil', type: 'mass', nameAr: 'القداس الأول', nameEn: 'First Mass', weekday: 5, start: '07:00', end: '11:00'),
      Liturgy(id: 'mass', type: 'mass', nameAr: 'القداس الثاني', nameEn: 'Second Mass', weekday: 5, start: '11:00', end: '13:00'),
    ];

    Future<void> pumpNextMass(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            liturgiesProvider.overrideWithValue(const AsyncData(liturgies)),
            seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
            nowProvider.overrideWithValue(AsyncData(now)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: NextMassCard(cardKey: Key('testNextMass'), showFullScheduleLink: false),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('mobile 390px happeningNowBox spans full inner width of NextMassCard', (tester) async {
      await pumpNextMass(tester, const Size(390, 844));
      final cardSize = tester.getSize(find.byKey(const Key('testNextMass')));
      final boxSize = tester.getSize(find.byKey(const Key('happeningNowBox')));
      // Mobile card uses Space.m (16px) padding on each side + 1px border => inner width ≈ cardWidth - 34.
      expect(boxSize.width, greaterThanOrEqualTo(cardSize.width - 38));
    });

    testWidgets('desktop 1366px pairs happeningNowBox inside nextMassWideRow beside infoColumn', (tester) async {
      await pumpNextMass(tester, const Size(1366, 900));
      final wideRow = find.byKey(const Key('nextMassWideRow'));
      expect(wideRow, findsOneWidget);
      expect(
        find.descendant(of: wideRow, matching: find.byKey(const Key('happeningNowBox'))),
        findsOneWidget,
        reason: 'Desktop NextMassCard should place happeningNowBox in the trailing column of nextMassWideRow',
      );
    });
  });

  group('PR #497 follow-up: Unified numerals in Contact العنوان card', () {
    testWidgets('ContactInfoColumn normalizes both address and transport lines to Western digits', (tester) async {
      const settings = ChurchSettings(
        nameAr: 'كنيسة القديسين مكسيموس ودوماديوس',
        nameEn: 'Sts. Maximus & Domadius Church',
        addressAr: 'آخر شارع 45، العصافرة قبلي، قطاع المنتزه، الإسكندرية',
        addressEn: 'End of Street 45, El-Asafra Qebly, Alexandria',
        transportAr: 'الكنيسة في آخر شارع ٤٥ بالعصافرة قبلي، وشارع ٤٥ هو الشارع الرئيسي.',
        transportEn: 'End of Street 45.',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: SingleChildScrollView(child: ContactInfoColumn(s: settings))),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final texts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').join('\n');
      expect(texts, contains('آخر شارع 45'));
      expect(texts, contains('وشارع 45'));
      expect(_easternDigitsRe.hasMatch(texts), isFalse, reason: 'Contact العنوان card must not mix Eastern digits');
    });
  });
}
