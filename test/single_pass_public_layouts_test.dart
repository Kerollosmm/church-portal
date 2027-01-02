import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/public_services_page.dart';
import 'package:church_portal/ui/widgets/alert_banner.dart';
import 'package:church_portal/ui/widgets/app_latest_release_card.dart';
import 'package:church_portal/ui/widgets/responsive_grid.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SeedData _seed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('ar'),
  List<dynamic> overrides = const [],
  double textScale = 1.0,
}) =>
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_seed())),
        nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 1, 10 * 60))),
        contentReadyProvider.overrideWith((ref) => true),
        ...overrides.cast(),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale),
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(
            textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
            child: inner!,
          ),
        ),
        home: Scaffold(body: child),
      ),
    );

const _shortAlert = Alert(
  id: 'a-short',
  titleAr: 'تنبيه قصير',
  titleEn: 'Short notice',
  bodyAr: 'رسالة موجزة.',
  bodyEn: 'Brief note.',
  priority: 10,
);

const _longAlert = Alert(
  id: 'a-long',
  titleAr: 'إعلان هام',
  titleEn: 'Important notice',
  bodyAr: 'نص أطول للاختبار على سطح المكتب مع رابط لمعرفة التفاصيل الكاملة.',
  bodyEn: 'Longer notice body on desktop with a link to view full details.',
  link: '/news',
  priority: 9,
);

const _releaseManifest = UpdateManifest(
  schema: 1,
  version: '1.5.2',
  build: 19,
  minSupportedBuild: 8,
  publishedAt: '2026-12-23T12:33:35.090Z',
  notesAr: '',
  notesEn: '',
  certSha256: 'abc',
  apks: {
    'arm64-v8a': ApkAsset(url: 'https://example.com/arm64.apk', sha256: 's1', size: 15701769),
    'armeabi-v7a': ApkAsset(url: 'https://example.com/arm32.apk', sha256: 's2', size: 15350045),
  },
);

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _pumpAlertBanner(
  WidgetTester tester, {
  required List<Alert> alerts,
  Locale locale = const Locale('ar'),
  double textScale = 1.0,
}) async {
  await tester.pumpWidget(_wrapApp(
    const SingleChildScrollView(child: AlertBanner()),
    locale: locale,
    textScale: textScale,
    overrides: [
      featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
      visibleAlertsProvider.overrideWithValue(alerts),
    ],
  ));
  await tester.pumpAndSettle();
}

void _expectAlertStripe(WidgetTester tester, Locale locale) {
  final title = locale.languageCode == 'ar' ? 'تنبيه قصير' : 'Short notice';
  final cardFinder = find.ancestor(of: find.text(title), matching: find.byType(Container)).first;
  final cardRect = tester.getRect(cardFinder);
  expect(cardRect.height, greaterThanOrEqualTo(112.0));

  final stripeFinder = find.descendant(
    of: cardFinder,
    matching: find.byWidgetPredicate((w) => w is PositionedDirectional && w.width == 5),
  );
  expect(stripeFinder, findsOneWidget);
  final stripeRect = tester.getRect(stripeFinder);
  final edgeDelta = locale.languageCode == 'ar'
      ? (stripeRect.right - cardRect.right).abs()
      : (stripeRect.left - cardRect.left).abs();
  expect(edgeDelta, lessThanOrEqualTo(2.0));
}

void _registerAlertBannerTests() {
  group('AlertBanner single-pass layout', () {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets('single and paired alerts render with zero IntrinsicHeight and directional stripe ($locale)',
          (tester) async {
        _setViewport(tester, const Size(1366, 900));

        // Single alert inside unbounded SingleChildScrollView.
        await _pumpAlertBanner(tester, alerts: const [_shortAlert], locale: locale);
        expect(find.byType(IntrinsicHeight), findsNothing);
        expect(tester.takeException(), isNull);

        // Paired alerts on desktop.
        await _pumpAlertBanner(tester, alerts: const [_shortAlert, _longAlert], locale: locale);
        expect(find.byType(IntrinsicHeight), findsNothing);
        _expectAlertStripe(tester, locale);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('paired alerts scale cleanly at 1.6x text scale without overflow or IntrinsicHeight', (tester) async {
      _setViewport(tester, const Size(1280, 900));
      await _pumpAlertBanner(tester, alerts: const [_shortAlert, _longAlert], textScale: 1.6);
      expect(find.byType(IntrinsicHeight), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

void _registerHomePageTests() {
  testWidgets('HomePage paired row, milestones, and directory use zero IntrinsicHeight at 1366px', (tester) async {
    _setViewport(tester, const Size(1366, 1200));

    await tester.pumpWidget(_wrapApp(const HomePage()));
    await tester.pumpAndSettle();

    final scrollable = find.byType(Scrollable).first;
    for (final key in const [
      ValueKey('home-nextMass+quickContacts'),
      ValueKey('home-milestones'),
      ValueKey('home-directory'),
    ]) {
      final section = find.byKey(key);
      await tester.scrollUntilVisible(section, 350, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: section, matching: find.byType(IntrinsicHeight)),
        findsNothing,
        reason: 'Unexpected IntrinsicHeight inside $key',
      );
    }
    expect(tester.takeException(), isNull);
  });
}

void _registerPublicServicesTests() {
  testWidgets('PublicServicesPage facility grid uses single-pass SliverResponsiveGrid without IntrinsicHeight',
      (tester) async {
    _setViewport(tester, const Size(1366, 1000));

    await tester.pumpWidget(_wrapApp(const PublicServicesPage()));
    await tester.pumpAndSettle();

    final grids = tester.widgetList<SliverResponsiveGrid>(find.byType(SliverResponsiveGrid));
    expect(grids, isNotEmpty);
    expect(grids.every((g) => !g.equalRowHeights), isTrue);
    expect(find.byType(IntrinsicHeight), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

bool _isTimelineDot(Widget w) => w is PositionedDirectional && w.width == 14 && w.height == 14;

bool _isTimelineConnector(Widget w) => w is PositionedDirectional && w.width == 2 && w.top == 32;

void _registerEducationTimelineTests() {
  group('EducationPage mobile timeline single-pass layout', () {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets('renders timeline items with zero IntrinsicHeight and directional indicator ($locale)',
          (tester) async {
        _setViewport(tester, const Size(390, 900));

        await tester.pumpWidget(_wrapApp(const EducationPage(), locale: locale));
        await tester.pumpAndSettle();

        expect(find.byType(IntrinsicHeight), findsNothing);
        expect(find.byWidgetPredicate(_isTimelineDot), findsWidgets);
        expect(find.byWidgetPredicate(_isTimelineConnector), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }
  });
}

void _registerLatestReleaseCardTests() {
  group('AppLatestReleaseCard wide button row single-pass layout', () {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets('wide button row has zero IntrinsicHeight and matching >= 60px heights ($locale)', (tester) async {
        _setViewport(tester, const Size(900, 800));

        await tester.pumpWidget(_wrapApp(
          const SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: AppLatestReleaseCard(manifest: _releaseManifest),
          ),
          locale: locale,
        ));
        await tester.pumpAndSettle();

        expect(find.byType(IntrinsicHeight), findsNothing);
        final arm64 = tester.getSize(find.byKey(const ValueKey('app-release-download-arm64')));
        final arm32 = tester.getSize(find.byKey(const ValueKey('app-release-download-arm32')));
        expect(arm64.height, greaterThanOrEqualTo(60.0));
        expect(arm32.height, greaterThanOrEqualTo(60.0));
        expect((arm64.height - arm32.height).abs(), lessThanOrEqualTo(0.5));
        expect(tester.takeException(), isNull);
      });
    }
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerAlertBannerTests();
  _registerHomePageTests();
  _registerPublicServicesTests();
  _registerEducationTimelineTests();
  _registerLatestReleaseCardTests();
}
