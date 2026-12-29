import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/assistant_model_io.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/coptic_feasts.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/liturgical_guidance.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/state/assistant_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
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

class _SpyRepo extends SeedRepository {
  int seasonsCalls = 0;

  _SpyRepo() : super(SeedData(const {}));

  @override
  Stream<List<Season>> seasons() {
    seasonsCalls++;
    return super.seasons();
  }
}

class _ServerGroundedSpyModel implements AssistantModel, AssistantServerGrounded {
  final List<String> prompts = [];
  final Object? error;

  _ServerGroundedSpyModel({this.error});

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
  }) async {
    prompts.add(prompt);
    if (error != null) throw error!;
    return 'Stub reply.';
  }
}

class _AskTestConfig {
  DateTime now = CairoTime.at(2026, 10, 8, 10 * 60);
  Locale locale = const Locale('ar');
  FeatureSettings features = FeatureSettings.defaults;
  AssistantSettings assistantSettings = AssistantSettings.defaults;
  bool online = true;
  bool settingsError = false;
  AssistantModel? model;
  _SpyRepo? repo;
  double width = 390;
}

Future<GoRouter> _pumpAsk(WidgetTester tester, [_AskTestConfig? config]) async {
  final cfg = config ?? _AskTestConfig();
  final size = Size(cfg.width, 844);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final router = GoRouter(
    initialLocation: '/ask',
    routes: [
      GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: AssistantPage())),
      GoRoute(path: '/mass-schedule', builder: (_, _) => const Scaffold(body: Text('MASS_DEST'))),
      GoRoute(path: '/readings', builder: (_, _) => const Scaffold(body: Text('READINGS_DEST'))),
      GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('CONTACT_DEST'))),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(cfg.repo ?? _SpyRepo()),
        settingsProvider.overrideWithValue(
          cfg.settingsError ? AsyncError<ChurchSettings>(Exception('offline'), StackTrace.empty) : const AsyncData(_church),
        ),
        featuresStreamProvider.overrideWithValue(AsyncData(cfg.features)),
        assistantSettingsProvider.overrideWithValue(AsyncData(cfg.assistantSettings)),
        assistantVisibleProvider.overrideWithValue(true),
        firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
        connectivityProvider.overrideWithValue(AsyncData(cfg.online)),
        nowProvider.overrideWithValue(AsyncData(cfg.now)),
        assistantModelProvider.overrideWithValue(cfg.model ?? _ServerGroundedSpyModel()),
        assistantUsageStoreProvider.overrideWith((_) async => MemoryUsageStore()),
      ],
      child: MaterialApp.router(
        locale: cfg.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(cfg.locale),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void _expectMinTouchTarget(WidgetTester tester, Finder finder, {required String label}) {
  final size = tester.getSize(finder);
  expect((size.width >= 48, size.height >= 48), (true, true), reason: '$label size=$size');
}

void _expectNoHorizontalClip(WidgetTester tester, Finder finder, {required double maxWidth, required String label}) {
  final rect = tester.getRect(finder);
  expect((rect.left >= 0, rect.right <= maxWidth + 0.5), (true, true), reason: '$label rect=$rect maxWidth=$maxWidth');
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  _registerPureDartSeasonTests();
  _registerLocalSeasonWidgetTests();
  _registerOfflineAndGatingShortcutTests();
  _registerErrorAndAuthShortcutTests();
  _registerLayoutAndTouchTargetTests();
}

void _registerPureDartSeasonTests() {
  group('Pure-Dart localLiturgicalSeasonKey & defaultAssistantSuggestions', () {
    test('maps dates across all local liturgical seasons deterministically', () {
      // 2026 Orthodox Easter is April 12, 2026; 2027 Orthodox Easter is May 2, 2027.
      final cases = <(DateTime, String?, String, String)>[
        (DateTime.utc(2026, 11, 26), SeasonKeys.fast, 'قداسات الصوم', 'fasting season'),
        (DateTime.utc(2026, 12, 20), SeasonKeys.kiahk, 'كيهك', 'Kiahk'),
        (DateTime.utc(2027, 1, 7), SeasonKeys.nativity, 'عيد الميلاد', 'Nativity Eve'),
        (DateTime.utc(2027, 1, 19), SeasonKeys.epiphany, 'اللقان', 'Lakkan'),
        (DateTime.utc(2027, 2, 22), SeasonKeys.jonahFast, 'صوم يونان', "Jonah's Fast"),
        (DateTime.utc(2026, 3, 15), SeasonKeys.greatLent, 'الصوم الكبير', 'Great Lent'),
        (DateTime.utc(2026, 4, 9), SeasonKeys.holyWeek, 'البصخة', 'Pascha'),
        (DateTime.utc(2026, 4, 20), SeasonKeys.pascha, 'الخماسين', 'Resurrection'),
        (DateTime.utc(2026, 6, 15), SeasonKeys.apostles, 'صوم الرسل', "Apostles' Fast"),
        (DateTime.utc(2026, 8, 15), SeasonKeys.marian, 'صوم العذراء', "St. Mary's Fast"),
        (DateTime.utc(2026, 9, 11), SeasonKeys.nayrouz, 'عيد النيروز', 'Nayrouz'),
        (DateTime.utc(2026, 10, 8), null, 'قداسات بكرة', "tomorrow's liturgy"),
      ];

      for (final (date, expectedKey, expectedAr, expectedEn) in cases) {
        final key = localLiturgicalSeasonKey(date);
        final ar = defaultAssistantSuggestions(arabic: true, enabled: (_) => true, liturgicalDate: date);
        final en = defaultAssistantSuggestions(arabic: false, enabled: (_) => true, liturgicalDate: date);
        expect(
          (key, ar.join('\n').contains(expectedAr), en.join('\n').contains(expectedEn)),
          (expectedKey, true, true),
          reason: '$date -> $key',
        );
      }
    });

    test('explicit activeSeasonKeys take precedence over local liturgicalDate fallback', () {
      final en = defaultAssistantSuggestions(
        arabic: false,
        enabled: (_) => true,
        activeSeasonKeys: const [SeasonKeys.holyWeek],
        liturgicalDate: DateTime.utc(2026, 12, 20),
      );
      expect(en.join('\n'), allOf([contains('Pascha'), isNot(contains('Kiahk'))]));
    });
  });
}

void _registerLocalSeasonWidgetTests() {
  group('/ask local season starter chips with zero seasonsProvider dependency', () {
    testWidgets('shows local season chips across seasons with 0 seasons reads and submits cleanly on tap', (tester) async {
      final cases = <(DateTime, Locale, String)>[
        (CairoTime.at(2026, 12, 20, 10 * 60), const Locale('ar'), 'مواعيد سهرات وتسابيح كيهك إيه؟'),
        (CairoTime.at(2027, 1, 7, 10 * 60), const Locale('ar'), 'مواعيد قداس ليلة عيد الميلاد والبرمون إيه؟'),
        (CairoTime.at(2027, 2, 22, 10 * 60), const Locale('ar'), 'مواعيد قداسات صوم يونان وفصح يونان إيه؟'),
        (CairoTime.at(2026, 6, 15, 10 * 60), const Locale('en'), "What are the Apostles' Fast liturgy times?"),
        (CairoTime.at(2026, 4, 9, 10 * 60), const Locale('en'), 'What are the Holy Week Pascha service times?'),
        (CairoTime.at(2026, 8, 15, 10 * 60), const Locale('ar'), 'مواعيد نهضة وقداسات صوم العذراء إيه؟'),
      ];

      for (final (now, locale, expectedChip) in cases) {
        final repo = _SpyRepo();
        final model = _ServerGroundedSpyModel();
        await _pumpAsk(
          tester,
          _AskTestConfig()
            ..now = now
            ..locale = locale
            ..assistantSettings = const AssistantSettings(showSuggestions: true)
            ..repo = repo
            ..model = model,
        );

        final chip = find.widgetWithText(ActionChip, expectedChip);
        expect((repo.seasonsCalls, chip.evaluate().length), (0, 1), reason: '$now $locale');

        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect((repo.seasonsCalls, model.prompts.length, model.prompts.single.contains(expectedChip)), (0, 1, true));
      }
    });

    testWidgets('renders Arabic RTL seasonal starter chips for active revival_maximus preset', (tester) async {
      final now = CairoTime.at(2026, 10, 8, 10 * 60);
      final preset = SeasonPreset(
        seasonId: 'revival-maximus-2026',
        seasonKey: SeasonKeys.revivalMaximus,
        startsAt: CairoTime.at(2026, 10, 1).toUtc(),
        endsAt: CairoTime.at(2026, 10, 15, 23 * 60 + 59).toUtc(),
      );
      final repo = _SpyRepo();
      final model = _ServerGroundedSpyModel();
      await _pumpAsk(
        tester,
        _AskTestConfig()
          ..now = now
          ..locale = const Locale('ar')
          ..features = FeatureSettings.defaults.withSeasonPreset(preset)
          ..assistantSettings = const AssistantSettings(showSuggestions: true)
          ..repo = repo
          ..model = model,
      );

      const expectedChip = 'مواعيد نهضة وقداسات مكسيموس ودوماديوس إيه؟';
      final chip = find.widgetWithText(ActionChip, expectedChip);
      expect((repo.seasonsCalls, chip.evaluate().length), (0, 1));
      expect(find.widgetWithText(ActionChip, 'مواعيد مدارس الأحد'), findsNothing);

      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      _expectMinTouchTarget(tester, chip, label: 'revival_maximus ar chip');
      _expectNoHorizontalClip(tester, chip, maxWidth: 390, label: 'revival_maximus ar chip');
    });

    testWidgets('hides all starter chips when AssistantSettings.defaults has showSuggestions off while keeping shortcuts',
        (tester) async {
      await _pumpAsk(tester, _AskTestConfig()..online = false);

      expect(find.byType(ActionChip), findsNothing);
      expect(find.byKey(const Key('askSuggestedHeading')), findsNothing);
      expect(find.byKey(const Key('askStarterMassScheduleButton')), findsOneWidget);
      expect(find.byKey(const Key('askStarterReadingsButton')), findsOneWidget);
    });
  });
}

void _registerOfflineAndGatingShortcutTests() {
  group('/ask offline-safe /mass-schedule and /readings shortcuts & route gating', () {
    testWidgets('renders and navigates starter shortcuts while offline before any send', (tester) async {
      final router = await _pumpAsk(tester, _AskTestConfig()..online = false);

      await tester.tap(find.byKey(const Key('askStarterMassScheduleButton')));
      await tester.pumpAndSettle();
      expect((router.routerDelegate.currentConfiguration.uri.path, find.text('MASS_DEST').evaluate().length), ('/mass-schedule', 1));

      router.go('/ask');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askStarterReadingsButton')));
      await tester.pumpAndSettle();
      expect((router.routerDelegate.currentConfiguration.uri.path, find.text('READINGS_DEST').evaluate().length), ('/readings', 1));
    });

    testWidgets('respects features.routeEnabled gating for /mass-schedule and /readings', (tester) async {
      const noSchedule = FeatureSettings(sections: {Sections.schedule: false});
      await _pumpAsk(tester, _AskTestConfig()..features = noSchedule);
      expect(
        (
          noSchedule.routeEnabled('/mass-schedule'),
          noSchedule.routeEnabled('/readings'),
          find.byKey(const Key('askStarterMassScheduleButton')).evaluate().length,
          find.byKey(const Key('askStarterReadingsButton')).evaluate().length,
        ),
        (false, true, 0, 1),
      );

      await _pumpAsk(
        tester,
        _AskTestConfig()
          ..features = noSchedule
          ..settingsError = true,
      );
      expect(
        (
          find.byKey(const Key('askErrorMassScheduleButton')).evaluate().length,
          find.byKey(const Key('askErrorReadingsButton')).evaluate().length,
        ),
        (0, 1),
      );
    });
  });
}

void _registerErrorAndAuthShortcutTests() {
  group('/ask error & auth-independent /mass-schedule and /readings shortcuts', () {
    testWidgets('renders and navigates shortcuts on settings error and #475 unconfigured-auth warm-up', (tester) async {
      final errorRouter = await _pumpAsk(tester, _AskTestConfig()..settingsError = true);
      await tester.tap(find.byKey(const Key('askErrorMassScheduleButton')));
      await tester.pumpAndSettle();
      expect(errorRouter.routerDelegate.currentConfiguration.uri.path, '/mass-schedule');

      final netRouter = await _pumpAsk(
        tester,
        _AskTestConfig()..model = _ServerGroundedSpyModel(error: Exception('503 overloaded')),
      );
      await tester.enterText(find.byKey(const Key('askInput')), 'متى القداس؟');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('askFailureMassScheduleButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askFailureMassScheduleButton')));
      await tester.pumpAndSettle();
      expect(netRouter.routerDelegate.currentConfiguration.uri.path, '/mass-schedule');

      ErrorReporting.debugSink = (_, _, _) {};
      addTearDown(() => ErrorReporting.debugSink = null);
      final authModel = WorkerAssistantModel(
        endpointUrl: 'http://127.0.0.1:9/assistant',
        tokenProvider: ({forceRefresh = false}) async {
          throw Exception('[firebase_auth/admin-restricted-operation] Restricted.');
        },
      );
      final authRouter = await _pumpAsk(tester, _AskTestConfig()..model = authModel);
      expect(
        (
          find.byKey(const Key('askRetryButton')).evaluate().length,
          find.byKey(const Key('askFailureMassScheduleButton')).evaluate().length,
          find.byKey(const Key('askFailureReadingsButton')).evaluate().length,
        ),
        (0, 1, 1),
      );

      await tester.ensureVisible(find.byKey(const Key('askFailureReadingsButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askFailureReadingsButton')));
      await tester.pumpAndSettle();
      expect(authRouter.routerDelegate.currentConfiguration.uri.path, '/readings');
    });
  });
}

void _registerLayoutAndTouchTargetTests() {
  group('/ask 390px RTL & LTR wrapping and >=48x48 touch targets', () {
    testWidgets('chips and shortcuts wrap without overflow or clipping at 390px in AR RTL and EN LTR', (tester) async {
      const locales = [Locale('ar'), Locale('en')];
      final dates = [
        CairoTime.at(2026, 12, 20, 10 * 60),
        CairoTime.at(2027, 1, 7, 10 * 60),
        CairoTime.at(2027, 2, 22, 10 * 60),
        CairoTime.at(2026, 4, 9, 10 * 60),
        CairoTime.at(2026, 6, 15, 10 * 60),
      ];

      for (final locale in locales) {
        for (final date in dates) {
          await _pumpAsk(
            tester,
            _AskTestConfig()
              ..now = date
              ..locale = locale
              ..assistantSettings = const AssistantSettings(showSuggestions: true)
              ..width = 390,
          );
          expect(tester.takeException(), isNull, reason: '$locale $date');

          for (final key in const [Key('askStarterMassScheduleButton'), Key('askStarterReadingsButton')]) {
            final btn = find.byKey(key);
            await tester.ensureVisible(btn);
            await tester.pumpAndSettle();
            _expectMinTouchTarget(tester, btn, label: '$key $locale $date');
            _expectNoHorizontalClip(tester, btn, maxWidth: 390, label: '$key $locale $date');
          }

          final chips = find.byType(ActionChip);
          expect(chips, findsWidgets);
          for (var i = 0; i < chips.evaluate().length; i++) {
            final chip = chips.at(i);
            await tester.ensureVisible(chip);
            await tester.pumpAndSettle();
            _expectMinTouchTarget(tester, chip, label: 'chip[$i] $locale $date');
            _expectNoHorizontalClip(tester, chip, maxWidth: 390, label: 'chip[$i] $locale $date');
          }
        }
      }
    });
  });
}
