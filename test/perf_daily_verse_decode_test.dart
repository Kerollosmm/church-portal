// Regression tests for gated daily_verses.json loading and single-entry
// Flutter Web parsing (HeroVerse, ReadingsPage, and micro-benchmark).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_verses.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart' show HeroVerse;
import 'package:church_portal/ui/pages/readings_page.dart' show ReadingsPage;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeInstallEnv implements InstallEnv {
  @override
  String get userAgent => 'TestAgent';
  @override
  String get platform => 'Linux x86_64';
  @override
  int get maxTouchPoints => 0;
  @override
  bool get isStandalone => false;
  @override
  bool get hasDeferredPrompt => false;
  @override
  bool get installedEventReceived => false;
  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
  @override
  void clearInstalledSessionFlag() {}
  @override
  Future<bool> promptInstall() async => false;
  @override
  Map<String, dynamic>? readJson(String key) => null;
  @override
  void writeJson(String key, Map<String, dynamic> data) {}
  @override
  void remove(String key) {}
}

final _cachedReadingsPayload = jsonEncode({
  'date': '2026-11-08',
  'coptic': '29/2/1743',
  'titleAr': 'تذكار',
  'titleEn': 'Feast',
  'sections': const [],
});

final _cachedNextDayPayload = jsonEncode({
  'date': '2026-11-09',
  'coptic': '30/2/1743',
  'titleAr': 'تذكار',
  'titleEn': 'Feast',
  'sections': const [],
});

const _testChurch = ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A');

const _fixedVerseFeatures = FeatureSettings(
  dailyVerse: DailyVerseConfig(mode: DailyVerseConfig.fixed, textAr: 'آية ثابتة', refAr: 'يوحنا ٣: ١٦'),
);

const _seasonVerseFeatures = FeatureSettings(
  seasonVerses: SeasonVerses({
    'nativity': [Verse(textAr: 'ولد لنا ولد', refAr: 'إشعياء ٩: ٦')],
  }),
);

List<Season> _activeNativitySeasons() => [
      Season(
        id: 'nativity',
        key: 'nativity',
        nameAr: 'صوم الميلاد',
        nameEn: 'Nativity Fast',
        startsAt: CairoTime.at(2026, 11, 1, 0),
        endsAt: CairoTime.at(2026, 11, 30, 23 * 60),
      ),
    ];

List<String> _installAssetSpy() {
  rootBundle.evict(dailyVersesAsset);
  final requests = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMessageHandler('flutter/assets', (ByteData? message) async {
    final key = utf8.decode(message!.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes));
    requests.add(key);
    final file = File(Uri.decodeFull(key));
    if (!file.existsSync()) return null;
    return ByteData.sublistView(file.readAsBytesSync());
  });
  addTearDown(() {
    messenger.setMockMessageHandler('flutter/assets', null);
    rootBundle.evict(dailyVersesAsset);
  });
  return requests;
}

int _verseAssetLoads(List<String> requests) => requests.where((k) => k == dailyVersesAsset).length;

Future<ProviderContainer> _pumpWidgetWithOverrides(
  WidgetTester tester,
  Widget child,
  List<Override> overrides,
) async {
  final container = ProviderContainer(overrides: overrides);
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('ar')),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return container;
}

List<Override> _baseOverrides({FeatureSettings features = FeatureSettings.defaults, List<Override> extra = const []}) =>
    [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      installEnvProvider.overrideWithValue(_FakeInstallEnv()),
      settingsProvider.overrideWithValue(const AsyncData(_testChurch)),
      featuresStreamProvider.overrideWithValue(AsyncData(features)),
      nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 8, 12 * 60))),
      ...extra,
    ];

Future<void> _waitForRawBytes(WidgetTester tester, ProviderContainer container) async {
  for (var i = 0; i < 200; i++) {
    await tester.pump();
    final state = container.read(dailyVersesRawBytesProvider);
    if (state.hasValue || state.hasError) break;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  group('HeroVerse bundled asset gating', () {
    testWidgets('skips daily_verses.json when fixed admin verse is active', (tester) async {
      final requests = _installAssetSpy();
      await _pumpWidgetWithOverrides(tester, const HeroVerse(), _baseOverrides(features: _fixedVerseFeatures));
      expect(
        {'text': find.text('«آية ثابتة»').evaluate().length, 'loads': _verseAssetLoads(requests)},
        {'text': 1, 'loads': 0},
      );
    });

    testWidgets('skips daily_verses.json when active seasonSet applies or seasonsProvider is pending', (tester) async {
      final requests = _installAssetSpy();
      final seasonsCtrl = StreamController<List<Season>>.broadcast();
      addTearDown(seasonsCtrl.close);
      await _pumpWidgetWithOverrides(
        tester,
        const HeroVerse(),
        _baseOverrides(
          features: _seasonVerseFeatures,
          extra: [seasonsProvider.overrideWith((ref) => seasonsCtrl.stream)],
        ),
      );
      final pendingLoads = _verseAssetLoads(requests);
      final hadLoadingSlot = find.byKey(const Key('heroVerseLoading')).evaluate().length == 1;

      seasonsCtrl.add(_activeNativitySeasons());
      await tester.pumpAndSettle();
      expect(
        {
          'pendingLoads': pendingLoads,
          'hadLoadingSlot': hadLoadingSlot,
          'seasonVerseShown': find.text('«ولد لنا ولد»').evaluate().length == 1,
          'finalLoads': _verseAssetLoads(requests),
        },
        {'pendingLoads': 0, 'hadLoadingSlot': true, 'seasonVerseShown': true, 'finalLoads': 0},
      );
    });
  });

  group('ReadingsPage bundled asset gating', () {
    testWidgets('skips daily_verses.json on default Katameros tab, loads once on verse tab, reuses bytes on day shift',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': _cachedReadingsPayload,
        'church_portal_readings_2026-11-09': _cachedNextDayPayload,
      });
      final requests = _installAssetSpy();
      final container = await _pumpWidgetWithOverrides(
        tester,
        const ReadingsPage(dateIso: '2026-11-08'),
        _baseOverrides(extra: [useSingleDayVerseParserProvider.overrideWithValue(true)]),
      );
      await tester.pumpAndSettle();
      final katamerosLoads = _verseAssetLoads(requests);

      await tester.tap(find.byKey(const Key('verseTabButton')));
      await _waitForRawBytes(tester, container);
      final afterVerseTabLoads = _verseAssetLoads(requests);
      final cardShown = find.byKey(const Key('dailyVerseCard')).evaluate().length == 1;

      await tester.tap(find.byKey(const Key('nextDayButton')));
      await tester.pumpAndSettle();
      expect(
        {
          'katamerosLoads': katamerosLoads,
          'afterVerseTabLoads': afterVerseTabLoads,
          'cardShown': cardShown,
          'afterShiftLoads': _verseAssetLoads(requests),
        },
        {'katamerosLoads': 0, 'afterVerseTabLoads': 1, 'cardShown': true, 'afterShiftLoads': 1},
      );
    });

    testWidgets('skips daily_verses.json on verse tab for fixed verse and active seasonSet', (tester) async {
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': _cachedReadingsPayload});
      final requests = _installAssetSpy();
      await _pumpWidgetWithOverrides(
        tester,
        const ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'),
        _baseOverrides(features: _fixedVerseFeatures),
      );
      final fixedLoads = _verseAssetLoads(requests);
      final fixedShown = find.text('آية ثابتة').evaluate().length == 1;

      await _pumpWidgetWithOverrides(
        tester,
        const ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'),
        _baseOverrides(
          features: _seasonVerseFeatures,
          extra: [seasonsProvider.overrideWith((ref) => Stream.value(_activeNativitySeasons()))],
        ),
      );
      await tester.pumpAndSettle();
      expect(
        {
          'fixedLoads': fixedLoads,
          'fixedShown': fixedShown,
          'seasonShown': find.text('ولد لنا ولد').evaluate().length == 1,
          'totalLoads': _verseAssetLoads(requests),
        },
        {'fixedLoads': 0, 'fixedShown': true, 'seasonShown': true, 'totalLoads': 0},
      );
    });
  });

  group('Web single-day parser path', () {
    testWidgets('HeroVerse resolves single day without invoking dailyVersesProvider and honors idle gate',
        (tester) async {
      final requests = _installAssetSpy();
      final gate = Completer<void>();
      var fullListInvoked = false;
      final container = await _pumpWidgetWithOverrides(
        tester,
        const HeroVerse(),
        _baseOverrides(extra: [
          useSingleDayVerseParserProvider.overrideWithValue(true),
          dailyVersesIdleGateProvider.overrideWithValue(() => gate.future),
          dailyVersesProvider.overrideWith((ref) async {
            fullListInvoked = true;
            throw StateError('dailyVersesProvider must not run on web single-day path');
          }),
        ]),
      );
      final loadsBeforeGate = _verseAssetLoads(requests);
      final loadingBeforeGate = find.byKey(const Key('heroVerseLoading')).evaluate().length == 1;

      gate.complete();
      await _waitForRawBytes(tester, container);
      expect(
        {
          'loadsBeforeGate': loadsBeforeGate,
          'loadingBeforeGate': loadingBeforeGate,
          'fullListInvoked': fullListInvoked,
          'heroShown': find.byKey(const Key('heroVerse')).evaluate().length == 1,
          'loadsAfterGate': _verseAssetLoads(requests),
        },
        {
          'loadsBeforeGate': 0,
          'loadingBeforeGate': true,
          'fullListInvoked': false,
          'heroShown': true,
          'loadsAfterGate': 1,
        },
      );
    });

    testWidgets('ReadingsPage verse tab resolves single day without invoking dailyVersesProvider', (tester) async {
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': _cachedReadingsPayload});
      final requests = _installAssetSpy();
      var fullListInvoked = false;
      final container = await _pumpWidgetWithOverrides(
        tester,
        const ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'),
        _baseOverrides(extra: [
          useSingleDayVerseParserProvider.overrideWithValue(true),
          dailyVersesProvider.overrideWith((ref) async {
            fullListInvoked = true;
            throw StateError('dailyVersesProvider must not run on web single-day path');
          }),
        ]),
      );
      await _waitForRawBytes(tester, container);
      expect(
        {
          'fullListInvoked': fullListInvoked,
          'cardShown': find.byKey(const Key('dailyVerseCard')).evaluate().length == 1,
          'loads': _verseAssetLoads(requests),
        },
        {'fullListInvoked': false, 'cardShown': true, 'loads': 1},
      );
    });
  });

  test('micro-benchmark: single-entry byte parse is significantly faster than full utf8 + jsonDecode', () {
    final bytes = File(dailyVersesAsset).readAsBytesSync();
    const targetDay = 183;
    const iterations = 100;

    // Warm up JIT
    final baselineVerse = parseDailyVerses(utf8.decode(bytes))[targetDay - 1];
    final singleVerse = parseDailyVerseAtIndexFromBytes(bytes, targetDay)!;

    final fullSw = Stopwatch()..start();
    for (var i = 0; i < iterations; i++) {
      parseDailyVerses(utf8.decode(bytes));
    }
    fullSw.stop();

    final singleSw = Stopwatch()..start();
    for (var i = 0; i < iterations; i++) {
      parseDailyVerseAtIndexFromBytes(bytes, targetDay);
    }
    singleSw.stop();

    final speedup = fullSw.elapsedMicroseconds / (singleSw.elapsedMicroseconds == 0 ? 1 : singleSw.elapsedMicroseconds);
    // ignore: avoid_print
    print(
      'daily_verses benchmark ($iterations iters, day $targetDay): '
      'full=${fullSw.elapsedMicroseconds}us vs single=${singleSw.elapsedMicroseconds}us '
      '(${speedup.toStringAsFixed(1)}x faster)',
    );
    expect(
      {
        'parity': singleVerse.textAr == baselineVerse.textAr && singleVerse.refAr == baselineVerse.refAr,
        'faster': singleSw.elapsedMicroseconds < fullSw.elapsedMicroseconds,
      },
      {'parity': true, 'faster': true},
    );
  });
}
