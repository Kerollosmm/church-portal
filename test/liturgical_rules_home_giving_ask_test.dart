import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/state/assistant_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const _church = ChurchSettings(
  nameAr: 'كنيسة القديسين مكسيموس ودوماديوس',
  nameEn: 'St. Maximos & St. Domadius Church',
  addressAr: 'آخر شارع 45، العصافرة قبلي، الإسكندرية',
  addressEn: 'End of St. 45, El-Asafra, Alexandria',
  phones: [PhoneEntry(labelAr: 'المكتب', labelEn: 'Office', number: '01001234567')],
  whatsapp: '201001234567',
);

SeedData _loadSeed() => SeedData(
      jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>,
    );

class _StubModel implements AssistantModel {
  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async {}

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async =>
      'Reply.';
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  _registerHomeDonationsTests();
  _registerContactNoticeTests();
  _registerAskSuggestionAndCaptionTests();
  _registerAskOfflineFailureTests();
  _registerAskQuotaBannerTests();
}

Future<GoRouter> _pumpHome(WidgetTester tester, {required FeatureSettings features}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: HomePage())),
      GoRoute(path: '/donations', builder: (_, _) => const Scaffold(body: Text('DONATIONS_DEST'))),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        settingsProvider.overrideWithValue(const AsyncData(_church)),
        featuresStreamProvider.overrideWithValue(AsyncData(features)),
        nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 10, 8, 10 * 60))),
        liturgiesProvider.overrideWithValue(const AsyncData(<Liturgy>[])),
        seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
        alertsProvider.overrideWithValue(const AsyncData(<Alert>[])),
        dailyVersesProvider.overrideWith((_) async => const <Verse>[]),
      ],
      child: MaterialApp.router(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

class _ContactOptions {
  FeatureSettings features = FeatureSettings.defaults;
  List<Season> seasons = const [];
  Locale locale = const Locale('ar');
  DateTime? now;
}

Future<void> _pumpContact(WidgetTester tester, [_ContactOptions? options]) async {
  final cfg = options ?? _ContactOptions();
  tester.view.physicalSize = const Size(390, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final clock = cfg.now ?? CairoTime.at(2026, 10, 8, 12 * 60).toUtc();
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
        nowProvider.overrideWith((_) => Stream.value(clock)),
        seasonsProvider.overrideWith((_) => Stream.value(cfg.seasons)),
        featuresProvider.overrideWithValue(cfg.features),
      ],
      child: MaterialApp(
        locale: cfg.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: ContactForm(initialCategory: 'c2'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _AskOptions {
  AssistantSettings assistantSettings = AssistantSettings.defaults;
  FeatureSettings features = FeatureSettings.defaults;
  String activeSeasonKeys = '';
  bool online = true;
  double textScale = 1.0;
  Locale locale = const Locale('ar');
  AssistantUsageStore? usageStore;
}

Future<GoRouter> _pumpAsk(WidgetTester tester, [_AskOptions? options]) async {
  final cfg = options ?? _AskOptions();
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final router = GoRouter(
    initialLocation: '/ask',
    routes: [
      GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: AssistantPage())),
      GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('CONTACT_DEST'))),
      GoRoute(path: '/mass-schedule', builder: (_, _) => const Scaffold(body: Text('MASS_DEST'))),
      GoRoute(path: '/readings', builder: (_, _) => const Scaffold(body: Text('READINGS_DEST'))),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
        settingsProvider.overrideWithValue(const AsyncData(_church)),
        featuresStreamProvider.overrideWithValue(AsyncData(
          cfg.activeSeasonKeys.isEmpty
              ? cfg.features
              : FeatureSettings.fromMap({'seasonPreset': {'seasonId': 's', 'seasonKey': cfg.activeSeasonKeys, 'startsAt': DateTime.utc(2020), 'endsAt': DateTime.utc(2030)}}),
        )),
        assistantSettingsProvider.overrideWithValue(AsyncData(cfg.assistantSettings)),
        assistantVisibleProvider.overrideWithValue(true),
        activeSeasonKeysProvider.overrideWithValue(cfg.activeSeasonKeys),
        firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
        connectivityProvider.overrideWithValue(AsyncData(cfg.online)),
        assistantModelProvider.overrideWithValue(_StubModel()),
        assistantUsageStoreProvider.overrideWith((_) async => cfg.usageStore ?? MemoryUsageStore()),
      ],
      child: MediaQuery(
        data: MediaQueryData(
          size: const Size(390, 844),
          textScaler: TextScaler.linear(cfg.textScale),
        ),
        child: MaterialApp.router(
          locale: cfg.locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          routerConfig: router,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void _expectTouchTargetsAtLeast48(WidgetTester tester, List<Key> keys) {
  for (final key in keys) {
    final finder = find.byKey(key);
    expect(finder, findsOneWidget, reason: '$key');
    final size = tester.getSize(finder);
    expect(size.width >= 48 && size.height >= 48, isTrue, reason: '$key size=$size');
  }
}

void _registerHomeDonationsTests() {
  group('Home /donations reachability on 390px mobile', () {
    testWidgets('reaches /donations in 1 tap from Hero CTA and shows Donations card in Home directory', (tester) async {
      final router = await _pumpHome(
        tester,
        features: const FeatureSettings(heroMotion: false),
      );

      final heroBtn = find.byKey(const Key('heroDonationsButton'));
      expect(heroBtn, findsOneWidget);

      await tester.tap(heroBtn);
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/donations');
      expect(find.text('DONATIONS_DEST'), findsOneWidget);

      router.go('/');
      await tester.pumpAndSettle();
      final dirCard = find.byKey(const Key('homeDirectoryDonationsCard'));
      await tester.scrollUntilVisible(dirCard, 200, scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(dirCard), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(dirCard, findsOneWidget);
      await tester.tap(dirCard);
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/donations');
    });

    testWidgets('hides both Hero CTA and Directory card when /donations is disabled', (tester) async {
      await _pumpHome(
        tester,
        features: const FeatureSettings(
          heroMotion: false,
          sections: {Sections.customPages: false},
        ),
      );

      expect(find.byKey(const Key('heroDonationsButton')), findsNothing);
      expect(find.byKey(const Key('homeDirectoryDonationsCard')), findsNothing);
    });
  });
}

void _registerContactNoticeTests() {
  group('/contact seasonal wedding-pause notice', () {
    testWidgets('shows inline bilingual notice with season name, resume bound, and condolence reassurance', (tester) async {
      final now = CairoTime.at(2027, 4, 27, 12 * 60).toUtc();
      final hw = Season(
        id: 'hw-2027',
        key: SeasonKeys.holyWeek,
        nameAr: 'أسبوع الآلام المقدس',
        nameEn: 'Holy Week',
        startsAt: CairoTime.at(2027, 4, 25).toUtc(),
        endsAt: CairoTime.at(2027, 5, 2, 23 * 60 + 59).toUtc(),
      );
      final preset = SeasonPreset(
        seasonId: 'hw-2027',
        seasonKey: SeasonKeys.holyWeek,
        options: const [PresetOption.weddingOff],
        startsAt: hw.startsAt,
        endsAt: hw.endsAt,
      );
      final features = FeatureSettings(weddingBookingOff: true, seasonPreset: preset);

      for (final locale in const [Locale('ar'), Locale('en')]) {
        await _pumpContact(
          tester,
          _ContactOptions()
            ..features = features
            ..seasons = [hw]
            ..locale = locale
            ..now = now,
        );

        expect(find.byKey(const ValueKey('subtype-wedding')), findsNothing);
        expect(find.byKey(const Key('contactWeddingPauseNotice')), findsOneWidget);

        final noticeText = tester
            .widget<Text>(find.descendant(of: find.byKey(const Key('contactWeddingPauseNotice')), matching: find.byType(Text)))
            .data!;
        expect(
          noticeText,
          allOf([
            contains('2027-05-02'),
            contains(locale.languageCode == 'ar' ? 'أسبوع الآلام المقدس' : 'Holy Week'),
            contains(locale.languageCode == 'ar' ? 'العزاء' : 'Condolence (عزاء)'),
          ]),
        );

        final condolenceChip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('subtype-condolence')));
        expect(condolenceChip.selected, isTrue);
      }
    });

    testWidgets('does not render pause notice when wedding bookings are open', (tester) async {
      await _pumpContact(tester);
      expect(find.byKey(const ValueKey('subtype-wedding')), findsOneWidget);
      expect(find.byKey(const Key('contactWeddingPauseNotice')), findsNothing);
    });
  });
}

void _registerAskSuggestionAndCaptionTests() {
  group('/ask seasonal starter suggestions and mobile caption wrapping', () {
    testWidgets('shows Holy Week Pascha starter chips and preserves admin custom suggestions override', (tester) async {
      await _pumpAsk(
        tester,
        _AskOptions()
          ..activeSeasonKeys = SeasonKeys.holyWeek
          ..assistantSettings = const AssistantSettings(showSuggestions: true)
          ..locale = const Locale('en'),
      );

      expect(find.text('What are the Holy Week Pascha service times?'), findsOneWidget);
      expect(find.text('Sunday school schedule'), findsNothing);
      expect(find.text("What are tomorrow's liturgy times?"), findsNothing);

      final customCfg = AssistantSettings.fromMap(const {
        'showSuggestions': true,
        'suggestionsAr': 'سؤال مخصص من الإدارة',
        'suggestionsEn': 'Custom admin question',
      });
      await _pumpAsk(
        tester,
        _AskOptions()
          ..activeSeasonKeys = SeasonKeys.holyWeek
          ..assistantSettings = customCfg
          ..locale = const Locale('en'),
      );
      expect(find.text('Custom admin question'), findsOneWidget);
      expect(find.text('What are the Holy Week Pascha service times?'), findsNothing);
    });

    testWidgets('quota caption wraps at 390px and 1.5x text scale without ellipsis clipping', (tester) async {
      await _pumpAsk(tester, _AskOptions()..textScale = 1.5);

      final caption = tester.widget<Text>(find.byKey(const Key('askQuotaCaption')));
      expect(caption.maxLines == null && caption.overflow != TextOverflow.ellipsis && caption.softWrap == true, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}

void _registerAskOfflineFailureTests() {
  group('/ask offline failure shortcuts and 48x48dp touch targets', () {
    testWidgets('offline failure actions meet 48x48dp targets and navigate to /mass-schedule and /readings', (tester) async {
      final router = await _pumpAsk(
        tester,
        _AskOptions()
          ..online = false
          ..textScale = 1.4,
      );

      await tester.enterText(find.byKey(const Key('askInput')), 'متى القداس؟');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      _expectTouchTargetsAtLeast48(tester, const [
        Key('askRetryButton'),
        Key('askFailureMassScheduleButton'),
        Key('askFailureReadingsButton'),
        Key('askFailureContactChip'),
        Key('askFailureCallButton'),
        Key('askFailureWhatsAppButton'),
      ]);

      await tester.ensureVisible(find.byKey(const Key('askFailureMassScheduleButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askFailureMassScheduleButton')));
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/mass-schedule');
      expect(find.text('MASS_DEST'), findsOneWidget);

      router.go('/ask');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('askFailureReadingsButton')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.byKey(const Key('askFailureReadingsButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askFailureReadingsButton')));
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/readings');
      expect(find.text('READINGS_DEST'), findsOneWidget);
    });
  });
}

void _registerAskQuotaBannerTests() {
  group('/ask quota-exhausted banner shortcuts and gating', () {
    testWidgets('quota-exhausted banner buttons meet 48x48dp targets and respect route feature gating', (tester) async {
      final today = CairoTime.now();
      final exhaustedStore = MemoryUsageStore(
        usage: DailyUsage(cairoDayKey(today), AssistantSettings.defaults.perDay),
      );

      await _pumpAsk(
        tester,
        _AskOptions()
          ..usageStore = exhaustedStore
          ..textScale = 1.4
          ..locale = const Locale('en'),
      );

      _expectTouchTargetsAtLeast48(tester, const [
        Key('askQuotaMassScheduleButton'),
        Key('askQuotaReadingsButton'),
        Key('askQuotaContactButton'),
      ]);

      await _pumpAsk(
        tester,
        _AskOptions()
          ..usageStore = exhaustedStore
          ..features = const FeatureSettings(sections: {
            Sections.schedule: false,
            Sections.contactInfo: false,
            Sections.socials: false,
            Sections.contactForm: false,
          })
          ..locale = const Locale('en'),
      );
      expect(find.byKey(const Key('askQuotaMassScheduleButton')), findsNothing);
      expect(find.byKey(const Key('askQuotaReadingsButton')), findsOneWidget);
      expect(find.byKey(const Key('askQuotaContactButton')), findsNothing);
    });
  });
}
