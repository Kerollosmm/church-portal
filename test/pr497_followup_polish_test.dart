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

const _defaultSettings = ChurchSettings(
  nameAr: 'كنيسة القديسين مكسيموس ودوماديوس',
  nameEn: 'Sts. Maximus & Domadius Church',
  addressAr: 'آخر شارع 45، العصافرة قبلي',
  addressEn: 'End of Street 45, El-Asafra Qebly',
);

final _sampleAlerts = [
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

const _sampleLiturgies = [
  Liturgy(
    id: 'vigil',
    type: 'mass',
    nameAr: 'القداس الأول',
    nameEn: 'First Mass',
    weekday: 5,
    start: '07:00',
    end: '11:00',
  ),
  Liturgy(
    id: 'mass',
    type: 'mass',
    nameAr: 'القداس الثاني',
    nameEn: 'Second Mass',
    weekday: 5,
    start: '11:00',
    end: '13:00',
  ),
];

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

  _registerRtlBackArrowTests();
  _registerAnnouncementParityTests();
  _registerNextMassCardTests();
  _registerContactNumeralsTests();
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _buildMaterialApp({
  required Widget home,
  Locale locale = const Locale('ar'),
}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: buildTheme(locale),
    home: home,
  );
}

Future<void> _pumpAppShell(WidgetTester tester, Locale locale) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        settingsProvider.overrideWithValue(const AsyncData(_defaultSettings)),
      ],
      child: _buildMaterialApp(
        locale: locale,
        home: const AppShell(location: '/mass-schedule', child: SizedBox.expand()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Iterable<Transform> _mirroredTransforms(WidgetTester tester, Finder root) {
  return tester
      .widgetList<Transform>(find.descendant(of: root, matching: find.byType(Transform)))
      .where((t) => t.transform.storage[0] == -1.0);
}

Future<void> _verifyRtlBackArrow(WidgetTester tester) async {
  _setViewport(tester, const Size(390, 844));

  // Arabic RTL: Icons.arrow_back_rounded has matchTextDirection == true and
  // is horizontally mirrored (-1 on X) so it points right (→).
  await _pumpAppShell(tester, const Locale('ar'));
  final backBtnAr = find.byKey(const Key('backHome'));
  expect(backBtnAr, findsOneWidget);
  final sizeAr = tester.getSize(backBtnAr);
  expect(sizeAr.width, greaterThanOrEqualTo(48));
  expect(sizeAr.height, greaterThanOrEqualTo(48));
  final iconAr = tester.widget<Icon>(find.descendant(of: backBtnAr, matching: find.byType(Icon)));
  expect(iconAr.icon, Icons.arrow_back_rounded);
  expect(iconAr.icon!.matchTextDirection, isTrue);
  expect(_mirroredTransforms(tester, backBtnAr), isNotEmpty, reason: 'RTL back arrow must be mirrored to point right (→)');

  // English LTR: same icon is NOT mirrored so it points left (←).
  await _pumpAppShell(tester, const Locale('en'));
  final backBtnEn = find.byKey(const Key('backHome'));
  expect(backBtnEn, findsOneWidget);
  expect(_mirroredTransforms(tester, backBtnEn), isEmpty, reason: 'LTR back arrow must remain unmirrored pointing left (←)');
}

void _registerRtlBackArrowTests() {
  group('PR #497 follow-up: RTL back arrow direction', () {
    testWidgets(
      'mobile navbar back button uses direction-aware arrow_back_rounded mirrored in RTL and >= 48x48',
      _verifyRtlBackArrow,
    );
  });
}

Future<void> _pumpAlertsView(WidgetTester tester, Widget home) async {
  _setViewport(tester, const Size(1366, 900));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(_TestNewsRepo(_sampleAlerts)),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        alertsProvider.overrideWithValue(AsyncData(_sampleAlerts)),
        nowProvider.overrideWithValue(AsyncData(DateTime.utc(2026, 12, 21, 10, 0))),
      ],
      child: _buildMaterialApp(home: home),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _verifyAlertBannerDesktop(WidgetTester tester) async {
  await _pumpAlertsView(tester, const Scaffold(body: SingleChildScrollView(child: AlertBanner())));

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
}

Future<void> _verifyNewsPageDesktop(WidgetTester tester) async {
  await _pumpAlertsView(tester, const Scaffold(body: NewsPage()));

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
}

void _registerAnnouncementParityTests() {
  group('PR #497 follow-up: Announcement card parity across /mass-schedule & /news', () {
    testWidgets(
      'AlertBanner desktop renders matching 5px maroon accent bar on both cards and pill CTA',
      _verifyAlertBannerDesktop,
    );
    testWidgets(
      '/news desktop renders unified AlertLearnMoreButton pill CTA and 5px accent bars',
      _verifyNewsPageDesktop,
    );
  });
}

Future<void> _pumpNextMass(WidgetTester tester, Size size) async {
  _setViewport(tester, size);
  // Friday 2027-03-12 08:00 Cairo: first liturgy (07:00–11:00) is happening now, second (11:00–13:00) is next.
  final now = CairoTime.at(2027, 3, 12, 8 * 60);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        liturgiesProvider.overrideWithValue(const AsyncData(_sampleLiturgies)),
        seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
        nowProvider.overrideWithValue(AsyncData(now)),
      ],
      child: _buildMaterialApp(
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

void _registerNextMassCardTests() {
  group('PR #497 follow-up: NextMassCard mobile full-width box & desktop pairing', () {
    testWidgets('mobile 390px happeningNowBox spans full inner width of NextMassCard', (tester) async {
      await _pumpNextMass(tester, const Size(390, 844));
      final cardSize = tester.getSize(find.byKey(const Key('testNextMass')));
      final boxSize = tester.getSize(find.byKey(const Key('happeningNowBox')));
      // Mobile card uses Space.m (16px) padding on each side + 1px border => inner width ≈ cardWidth - 34.
      expect(boxSize.width, greaterThanOrEqualTo(cardSize.width - 38));
    });

    testWidgets('desktop 1366px pairs happeningNowBox inside nextMassWideRow beside infoColumn', (tester) async {
      await _pumpNextMass(tester, const Size(1366, 900));
      final wideRow = find.byKey(const Key('nextMassWideRow'));
      expect(wideRow, findsOneWidget);
      expect(
        find.descendant(of: wideRow, matching: find.byKey(const Key('happeningNowBox'))),
        findsOneWidget,
        reason: 'Desktop NextMassCard should place happeningNowBox in the trailing column of nextMassWideRow',
      );
    });
  });
}

Future<void> _verifyContactNumerals(WidgetTester tester) async {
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
      child: _buildMaterialApp(
        home: const Scaffold(body: SingleChildScrollView(child: ContactInfoColumn(s: settings))),
      ),
    ),
  );
  await tester.pumpAndSettle();

  final texts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').join('\n');
  expect(texts, contains('آخر شارع 45'));
  expect(texts, contains('وشارع 45'));
  expect(_easternDigitsRe.hasMatch(texts), isFalse, reason: 'Contact العنوان card must not mix Eastern digits');
}

void _registerContactNumeralsTests() {
  group('PR #497 follow-up: Unified numerals in Contact العنوان card', () {
    testWidgets(
      'ContactInfoColumn normalizes both address and transport lines to Western digits',
      _verifyContactNumerals,
    );
  });
}
