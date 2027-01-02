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

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('AlertBanner single-pass layout', () {
    const shortAlert = Alert(
      id: 'a-short',
      titleAr: 'تنبيه قصير',
      titleEn: 'Short notice',
      bodyAr: 'رسالة موجزة.',
      bodyEn: 'Brief note.',
      priority: 10,
    );
    const longAlert = Alert(
      id: 'a-long',
      titleAr: 'إعلان هام',
      titleEn: 'Important notice',
      bodyAr: 'نص أطول للاختبار على سطح المكتب مع رابط لمعرفة التفاصيل الكاملة.',
      bodyEn: 'Longer notice body on desktop with a link to view full details.',
      link: '/news',
      priority: 9,
    );

    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets('single and paired alerts render with zero IntrinsicHeight and directional stripe ($locale)',
          (tester) async {
        tester.view.physicalSize = const Size(1366, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Single alert inside unbounded SingleChildScrollView.
        await tester.pumpWidget(_wrapApp(
          const SingleChildScrollView(child: AlertBanner()),
          locale: locale,
          overrides: [
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            visibleAlertsProvider.overrideWithValue(const [shortAlert]),
          ],
        ));
        await tester.pumpAndSettle();
        expect(find.byType(IntrinsicHeight), findsNothing);
        expect(tester.takeException(), isNull);

        // Paired alerts on desktop.
        await tester.pumpWidget(_wrapApp(
          const SingleChildScrollView(child: AlertBanner()),
          locale: locale,
          overrides: [
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            visibleAlertsProvider.overrideWithValue(const [shortAlert, longAlert]),
          ],
        ));
        await tester.pumpAndSettle();
        expect(find.byType(IntrinsicHeight), findsNothing);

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
        if (locale.languageCode == 'ar') {
          expect((stripeRect.right - cardRect.right).abs(), lessThanOrEqualTo(2.0));
        } else {
          expect((stripeRect.left - cardRect.left).abs(), lessThanOrEqualTo(2.0));
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('paired alerts scale cleanly at 1.6x text scale without overflow or IntrinsicHeight', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrapApp(
        const SingleChildScrollView(child: AlertBanner()),
        textScale: 1.6,
        overrides: [
          featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
          visibleAlertsProvider.overrideWithValue(const [shortAlert, longAlert]),
        ],
      ));
      await tester.pumpAndSettle();
      expect(find.byType(IntrinsicHeight), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('HomePage paired row, milestones, and directory use zero IntrinsicHeight at 1366px', (tester) async {
    tester.view.physicalSize = const Size(1366, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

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

  testWidgets('PublicServicesPage facility grid uses single-pass SliverResponsiveGrid without IntrinsicHeight',
      (tester) async {
    tester.view.physicalSize = const Size(1366, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrapApp(const PublicServicesPage()));
    await tester.pumpAndSettle();

    final grids = tester.widgetList<SliverResponsiveGrid>(find.byType(SliverResponsiveGrid));
    expect(grids, isNotEmpty);
    expect(grids.every((g) => !g.equalRowHeights), isTrue);
    expect(find.byType(IntrinsicHeight), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('EducationPage mobile timeline single-pass layout', () {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets('renders timeline items with zero IntrinsicHeight and directional indicator ($locale)',
          (tester) async {
        tester.view.physicalSize = const Size(390, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(_wrapApp(const EducationPage(), locale: locale));
        await tester.pumpAndSettle();

        expect(find.byType(IntrinsicHeight), findsNothing);
        final dots = find.byWidgetPredicate((w) => w is PositionedDirectional && w.width == 14 && w.height == 14);
        final connectors = find.byWidgetPredicate((w) => w is PositionedDirectional && w.width == 2 && w.top == 32);
        expect(dots, findsWidgets);
        expect(connectors, findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('AppLatestReleaseCard wide button row single-pass layout', () {
    const manifest = UpdateManifest(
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

    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets('wide button row has zero IntrinsicHeight and matching >= 60px heights ($locale)', (tester) async {
        tester.view.physicalSize = const Size(900, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(_wrapApp(
          const SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: AppLatestReleaseCard(manifest: manifest),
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
