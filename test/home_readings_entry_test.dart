import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _ReadingsDisabledFeatures extends FeatureSettings {
  const _ReadingsDisabledFeatures();

  @override
  bool routeEnabled(String path) =>
      path == '/readings' || path.startsWith('/readings/') ? false : super.routeEnabled(path);
}

DateTime _cairo(int y, int m, int d, int h, [int min = 0]) => CairoTime.at(y, m, d, h * 60 + min).toUtc();

SeedData _loadSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

Future<({GoRouter router, List<String> navigated})> _pumpHome(
  WidgetTester tester, {
  required DateTime now,
  Locale locale = const Locale('en'),
  Size size = const Size(1400, 2400),
  FeatureSettings features = FeatureSettings.defaults,
  TopEvent? topEvent,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final navigated = <String>[];
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: HomePage())),
      GoRoute(
        path: '/readings',
        builder: (_, state) {
          navigated.add(state.uri.toString());
          return const Scaffold(body: Text('Readings index'));
        },
      ),
      GoRoute(
        path: '/readings/:date',
        builder: (_, state) {
          navigated.add(state.uri.toString());
          return Scaffold(body: Text('Readings ${state.pathParameters['date']}'));
        },
      ),
      GoRoute(path: '/mass-schedule', builder: (_, _) => const Scaffold(body: Text('Mass schedule'))),
      GoRoute(path: '/about', builder: (_, _) => const Scaffold(body: Text('About'))),
      GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('Contact'))),
    ],
  );
  addTearDown(router.dispose);

  final seed = _loadSeed();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(seed)),
      featuresProvider.overrideWithValue(features),
      featuresReadyProvider.overrideWithValue(true),
      featuresLiveProvider.overrideWithValue(true),
      nowProvider.overrideWith((ref) => Stream.value(now)),
      topEventProvider.overrideWithValue(topEvent),
    ],
    child: MaterialApp.router(
      locale: locale,
      theme: buildTheme(locale),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: router,
    ),
  ));
  await tester.pumpAndSettle();
  return (router: router, navigated: navigated);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Home hero and service directory daily readings entry points', () {
    testWidgets('hero readings button renders when TopEventCard shows an admin DayEvent', (tester) async {
      final event = DayEvent(
        id: 'ev-1',
        titleAr: 'نهضة عيد القديسين',
        titleEn: 'Patron Saints Revival',
        date: DateTime.utc(2026, 11, 4),
        start: '18:30',
        end: '20:30',
      );
      final topEvent = TopEvent(
        kind: TopEventKind.church,
        titleAr: event.titleAr,
        titleEn: event.titleEn,
        event: event,
      );

      final result = await _pumpHome(
        tester,
        now: _cairo(2026, 11, 4, 10),
        size: const Size(400, 1600),
        topEvent: topEvent,
      );

      expect(find.byKey(const Key('topEventCard')), findsOneWidget);
      expect(find.text('Patron Saints Revival'), findsOneWidget);
      // TopEventCard keeps its clean event layout without the fallback Katameros button.
      expect(find.byKey(const Key('readKatamerosButton')), findsNothing);

      final hero = find.byKey(const Key('homeHero'));
      final heroReadingsBtn = find.descendant(of: hero, matching: find.byKey(const Key('heroReadingsButton')));
      expect(heroReadingsBtn, findsOneWidget);
      expect(find.descendant(of: heroReadingsBtn, matching: find.byIcon(Icons.menu_book_rounded)), findsOneWidget);
      expect(find.descendant(of: heroReadingsBtn, matching: find.text('Daily readings')), findsOneWidget);

      await tester.tap(heroReadingsBtn);
      await tester.pumpAndSettle();
      expect(result.navigated, ['/readings/2026-11-04']);
    });

    testWidgets('hero readings button renders when TopEventCard shows a seasonal LiturgyOccurrence', (tester) async {
      final liturgy = Liturgy(
        id: 'revival-vespers',
        nameAr: 'عشية النهضة',
        nameEn: 'Revival Vespers & Sermon',
        type: 'vespers',
        start: '18:30',
        end: '20:30',
        seasonKey: 'revival',
        program: const ProgramInfo(speakerAr: 'أبونا بيشوي', speakerEn: 'Fr. Bishoy'),
      );
      final occ = LiturgyOccurrence(
        liturgy,
        CairoTime.at(2026, 11, 4, 18 * 60 + 30),
        CairoTime.at(2026, 11, 4, 20 * 60 + 30),
        0,
      );
      final topEvent = TopEvent(
        kind: TopEventKind.service,
        titleAr: liturgy.nameAr,
        titleEn: liturgy.nameEn,
        service: occ,
        tonight: true,
      );

      final result = await _pumpHome(
        tester,
        // After 18:00 Cairo time: liturgicalDayProvider rolls to tomorrow (2026-11-05).
        now: _cairo(2026, 11, 4, 19),
        size: const Size(400, 1600),
        topEvent: topEvent,
      );

      expect(find.byKey(const Key('topEventCard')), findsOneWidget);
      expect(find.text('Revival Vespers & Sermon'), findsOneWidget);
      expect(find.byKey(const Key('readKatamerosButton')), findsNothing);

      final hero = find.byKey(const Key('homeHero'));
      final heroReadingsBtn = find.descendant(of: hero, matching: find.byKey(const Key('heroReadingsButton')));
      expect(heroReadingsBtn, findsOneWidget);

      await tester.tap(heroReadingsBtn);
      await tester.pumpAndSettle();
      expect(result.navigated, ['/readings/2026-11-05']);
    });

    testWidgets('service directory renders Daily readings card in Arabic and English and navigates to /readings',
        (tester) async {
      // English (LTR)
      final enResult = await _pumpHome(
        tester,
        now: _cairo(2026, 11, 4, 10),
        locale: const Locale('en'),
      );
      final enDir = find.byKey(const ValueKey('home-directory'));
      expect(enDir, findsOneWidget);
      final enCard = find.descendant(
        of: enDir,
        matching: find.ancestor(of: find.text('Daily readings'), matching: find.byType(DirectoryCard)),
      );
      expect(enCard, findsOneWidget);
      expect(find.descendant(of: enCard, matching: find.byIcon(Icons.menu_book_rounded)), findsOneWidget);
      expect(
        find.descendant(of: enCard, matching: find.text("Today's Katameros and Synaxarium readings")),
        findsOneWidget,
      );

      await tester.ensureVisible(enCard);
      await tester.pumpAndSettle();
      await tester.tap(enCard);
      await tester.pumpAndSettle();
      expect(enResult.navigated, ['/readings']);

      // Arabic (RTL)
      await _pumpHome(
        tester,
        now: _cairo(2026, 11, 4, 10),
        locale: const Locale('ar'),
      );
      final arDir = find.byKey(const ValueKey('home-directory'));
      expect(arDir, findsOneWidget);
      final arCard = find.descendant(
        of: arDir,
        matching: find.ancestor(of: find.text('قراءات اليوم'), matching: find.byType(DirectoryCard)),
      );
      expect(arCard, findsOneWidget);
      expect(find.descendant(of: arCard, matching: find.byIcon(Icons.menu_book_rounded)), findsOneWidget);
      expect(
        find.descendant(of: arCard, matching: find.text('قراءات القطمارس والسنكسار اليومية')),
        findsOneWidget,
      );
    });

    testWidgets('hero button and directory card disappear when routeEnabled("/readings") returns false',
        (tester) async {
      await _pumpHome(
        tester,
        now: _cairo(2026, 11, 4, 10),
        locale: const Locale('en'),
        features: const _ReadingsDisabledFeatures(),
      );

      final hero = find.byKey(const Key('homeHero'));
      expect(find.descendant(of: hero, matching: find.byKey(const Key('heroReadingsButton'))), findsNothing);
      expect(find.descendant(of: hero, matching: find.text('Daily readings')), findsNothing);

      final dir = find.byKey(const ValueKey('home-directory'));
      expect(find.descendant(of: dir, matching: find.text('Daily readings')), findsNothing);
      expect(find.descendant(of: dir, matching: find.text("Today's Katameros and Synaxarium readings")), findsNothing);
      // Other directory cards remain visible.
      expect(find.descendant(of: dir, matching: find.text('Mass times')), findsOneWidget);
    });

    testWidgets('renders without overflow at 320px, 400px, and 1400px in both RTL Arabic and LTR English',
        (tester) async {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        for (final width in const [320.0, 400.0, 1400.0]) {
          await _pumpHome(
            tester,
            now: _cairo(2026, 11, 4, 10),
            locale: locale,
            size: Size(width, 2400),
          );
          expect(tester.takeException(), isNull, reason: 'overflow at ${locale.languageCode} ${width}px');
          expect(find.byKey(const Key('heroReadingsButton')), findsOneWidget,
              reason: 'hero readings button missing at ${locale.languageCode} ${width}px');
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('home-directory')),
              matching: find.text(locale.languageCode == 'ar' ? 'قراءات اليوم' : 'Daily readings'),
            ),
            findsOneWidget,
            reason: 'directory readings card missing at ${locale.languageCode} ${width}px',
          );
        }
      }
    });
  });
}
