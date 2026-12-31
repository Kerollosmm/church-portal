import 'dart:async';
import 'dart:convert';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/coptic_calendar.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

Future<List<String>> _cachedReadingDates() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs
      .getKeys()
      .where((k) => k.startsWith(ReadingsStore.prefix))
      .map((k) => k.substring(ReadingsStore.prefix.length))
      .toList()
    ..sort();
}

tz.TZDateTime _cairo(String iso) {
  final d = DateTime.parse(iso);
  return tz.TZDateTime(CairoTime.location, d.year, d.month, d.day, d.hour, d.minute, d.second);
}

class _TestRepo extends SeedRepository {
  final List<Liturgy> liturgyList;
  final List<Meeting> meetingList;
  final List<Priest> priestList;

  _TestRepo({
    this.liturgyList = const [],
    this.meetingList = const [],
    this.priestList = const [],
  }) : super(SeedData(const {}));

  @override
  Stream<FeatureSettings> features() => Stream.value(FeatureSettings.defaults);

  @override
  Stream<List<Liturgy>> liturgies() => Stream.value(liturgyList);

  @override
  Stream<List<Season>> seasons() => Stream.value(const []);

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      switch (collection) {
        'meetings' => Stream.value(meetingList as List<T>),
        'priests' => Stream.value(priestList as List<T>),
        _ => super.watchCollection(collection, fromMap, sort: sort),
      };
}

Future<int> _countRebuilds(
  WidgetTester tester,
  bool Function(Element) match,
  Future<void> Function() action,
) async {
  var count = 0;
  final prev = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
    if (builtOnce && match(e)) count++;
    prev?.call(e, builtOnce);
  };
  try {
    await action();
  } finally {
    debugOnRebuildDirtyWidget = prev;
  }
  return count;
}

Map<String, dynamic> _readingJson(String dateIso) => {
      'date': dateIso,
      'coptic': '21/3/1743',
      'titleAr': 'قراءات اليوم',
      'titleEn': '',
      'sections': [
        {
          'key': 'liturgy',
          'titleAr': 'القداس',
          'titleEn': 'Liturgy',
          'readings': [
            {
              'kind': 'gospel',
              'titleAr': 'الإنجيل',
              'titleEn': 'Gospel',
              'refAr': 'يوحنا 3:16',
              'refEn': 'John 3:16',
              'introAr': '',
              'introEn': '',
              'textAr': 'لأنه هكذا أحب الله العالم',
              'textEn': '',
              'conclusionAr': '',
              'conclusionEn': '',
            },
          ],
        },
      ],
      'source': 'api.katameros.app',
      'bibleAr': 'Van Dyck',
      'bibleEn': 'refs-only',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Root providers skip idle 30s ticks and update at boundaries', () {
    test('activeThemeProvider & liturgicalDayProvider stay silent on idle ticks and update at fixed/sunset/midnight rollovers',
        () async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      final container = ProviderContainer(overrides: [
        nowProvider.overrideWith((_) => nowCtrl.stream),
        featuresStreamProvider.overrideWithValue(
          const AsyncData(FeatureSettings(
            theme: ThemePresets.goldenHour,
            occasions: OccasionConfig(auto: true, easter: true),
            today: TodaySettings(dayStartMode: DayStartModes.fixed, dayStartsAt: '18:00'),
          )),
        ),
        seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
      ]);
      addTearDown(container.dispose);

      var dayNotifies = 0;
      var themeNotifies = 0;
      container.listen(liturgicalDayProvider, (_, _) => dayNotifies++);
      container.listen(activeThemeProvider, (_, _) => themeNotifies++);

      // Palm Sunday Eve before Vespers: 24 Apr 2027 17:58 Cairo.
      nowCtrl.add(_cairo('2027-04-24 17:58:00'));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(liturgicalDayProvider).date, DateTime.utc(2027, 4, 24));
      expect(container.read(activeThemeProvider).key, ThemePresets.goldenHour);
      final baseDay = dayNotifies;
      final baseTheme = themeNotifies;

      // Idle 30s ticks before 18:00 -> zero notifications.
      nowCtrl.add(_cairo('2027-04-24 17:58:30'));
      await Future<void>.delayed(Duration.zero);
      nowCtrl.add(_cairo('2027-04-24 17:59:00'));
      await Future<void>.delayed(Duration.zero);
      expect(dayNotifies, baseDay);
      expect(themeNotifies, baseTheme);

      // Vespers rollover at 18:00 -> both liturgicalDayProvider and activeThemeProvider update.
      nowCtrl.add(_cairo('2027-04-24 18:00:00'));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(liturgicalDayProvider).date, DateTime.utc(2027, 4, 25));
      expect(container.read(liturgicalDayProvider).isEve, isTrue);
      expect(container.read(activeThemeProvider).key, ThemePresets.holyWeek);
      expect(dayNotifies, baseDay + 1);
      expect(themeNotifies, baseTheme + 1);

      // Cairo midnight -> civilDate advances (isEve becomes false), theme stays holyWeek.
      nowCtrl.add(_cairo('2027-04-25 00:00:00'));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(liturgicalDayProvider).isEve, isFalse);
      expect(dayNotifies, baseDay + 2);
      expect(themeNotifies, baseTheme + 1);
    });

    test('liturgicalDayProvider updates accurately at Alexandria sunset rollover', () async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      final container = ProviderContainer(overrides: [
        nowProvider.overrideWith((_) => nowCtrl.stream),
        featuresStreamProvider.overrideWithValue(
          const AsyncData(FeatureSettings(
            today: TodaySettings(dayStartMode: DayStartModes.sunset),
          )),
        ),
      ]);
      addTearDown(container.dispose);

      var dayNotifies = 0;
      container.listen(liturgicalDayProvider, (_, _) => dayNotifies++);

      final civil = DateTime.utc(2026, 12, 11);
      final sunsetMin = dayStartOn(civil, mode: DayStartModes.sunset);
      nowCtrl.add(CairoTime.at(2026, 12, 11, sunsetMin - 2));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(liturgicalDayProvider).isEve, isFalse);
      final base = dayNotifies;

      nowCtrl.add(CairoTime.at(2026, 12, 11, sunsetMin - 1));
      await Future<void>.delayed(Duration.zero);
      expect(dayNotifies, base);

      nowCtrl.add(CairoTime.at(2026, 12, 11, sunsetMin));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(liturgicalDayProvider).isEve, isTrue);
      expect(dayNotifies, base + 1);
    });

    test('activeSeasonKeysProvider skips idle ticks and updates at season start/end (loaded & preset fallback)',
        () async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      final season = Season(
        id: 's1',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: _cairo('2026-12-11 10:00:00'),
        endsAt: _cairo('2026-12-11 12:00:00'),
      );

      // Case 1: seasonsProvider loaded.
      final c1 = ProviderContainer(overrides: [
        nowProvider.overrideWith((_) => nowCtrl.stream),
        seasonsProvider.overrideWithValue(AsyncData([season])),
      ]);
      addTearDown(c1.dispose);

      var c1Notifies = 0;
      c1.listen(activeSeasonKeysProvider, (_, _) => c1Notifies++);
      nowCtrl.add(_cairo('2026-12-11 09:59:00'));
      await Future<void>.delayed(Duration.zero);
      expect(c1.read(activeSeasonKeysProvider), '');
      final base1 = c1Notifies;

      nowCtrl.add(_cairo('2026-12-11 09:59:30'));
      await Future<void>.delayed(Duration.zero);
      expect(c1Notifies, base1);

      nowCtrl.add(_cairo('2026-12-11 10:00:00'));
      await Future<void>.delayed(Duration.zero);
      expect(c1.read(activeSeasonKeysProvider), 'holy_week');
      expect(c1Notifies, base1 + 1);

      nowCtrl.add(_cairo('2026-12-11 12:00:00'));
      await Future<void>.delayed(Duration.zero);
      expect(c1.read(activeSeasonKeysProvider), '');
      expect(c1Notifies, base1 + 2);

      // Case 2: seasonsProvider still loading -> falls back to seasonPreset phase selector.
      final pendingSeasons = StreamController<List<Season>>.broadcast();
      addTearDown(pendingSeasons.close);
      final c2 = ProviderContainer(overrides: [
        nowProvider.overrideWith((_) => nowCtrl.stream),
        seasonsProvider.overrideWith((_) => pendingSeasons.stream),
        featuresStreamProvider.overrideWithValue(
          AsyncData(FeatureSettings(
            seasonPreset: SeasonPreset(
              seasonId: 's1',
              seasonKey: 'holy_week',
              startsAt: _cairo('2026-12-11 10:00:00'),
              endsAt: _cairo('2026-12-11 12:00:00'),
            ),
          )),
        ),
      ]);
      addTearDown(c2.dispose);

      var c2Notifies = 0;
      c2.listen(activeSeasonKeysProvider, (_, _) => c2Notifies++);
      nowCtrl.add(_cairo('2026-12-11 09:59:00'));
      await Future<void>.delayed(Duration.zero);
      expect(c2.read(activeSeasonKeysProvider), '');
      final base2 = c2Notifies;

      nowCtrl.add(_cairo('2026-12-11 09:59:30'));
      await Future<void>.delayed(Duration.zero);
      expect(c2Notifies, base2);

      nowCtrl.add(_cairo('2026-12-11 10:00:00'));
      await Future<void>.delayed(Duration.zero);
      expect(c2.read(activeSeasonKeysProvider), 'holy_week');
      expect(c2Notifies, base2 + 1);

      nowCtrl.add(_cairo('2026-12-11 12:00:00'));
      await Future<void>.delayed(Duration.zero);
      expect(c2.read(activeSeasonKeysProvider), '');
      expect(c2Notifies, base2 + 2);
    });

    test('topEventProvider skips idle ticks and updates at event end and programme-service end boundaries', () async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      final revivalSeason = Season(
        id: 'rev1',
        key: 'revival_moses',
        nameAr: 'نهضة الأنبا موسى',
        nameEn: 'Anba Moussa Revival',
        replacesRegular: false,
        startsAt: _cairo('2026-12-11 00:00:00'),
        endsAt: _cairo('2026-12-12 00:00:00'),
      );
      final revivalService = Liturgy(
        id: 'rev-lit',
        type: 'vespers',
        nameAr: 'عشية النهضة',
        nameEn: 'Revival Vespers',
        seasonKey: 'revival_moses',
        date: DateTime(2026, 12, 11),
        start: '18:30',
        end: '20:00',
        program: const ProgramInfo(speakerAr: 'أبونا يوحنا', topicAr: 'التوبة'),
      );
      final churchEvent = DayEvent(
        id: 'ev1',
        titleAr: 'لقاء خاص',
        date: DateTime(2026, 12, 11),
        start: '10:00',
        end: '12:00',
      );
      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(_TestRepo()),
        featuresLiveProvider.overrideWithValue(true),
        nowProvider.overrideWith((_) => nowCtrl.stream),
        featuresStreamProvider.overrideWithValue(
          AsyncData(FeatureSettings(
            dayEvents: [churchEvent],
            today: const TodaySettings(topEvent: true, topEventServices: true, commemoration: false),
          )),
        ),
        liturgiesProvider.overrideWithValue(AsyncData([revivalService])),
        seasonsProvider.overrideWithValue(AsyncData([revivalSeason])),
      ]);
      addTearDown(container.dispose);

      var notifies = 0;
      container.listen(topEventProvider, (_, _) => notifies++);

      nowCtrl.add(_cairo('2026-12-11 11:00:00'));
      await pumpEventQueue();
      expect(container.read(topEventProvider)?.kind, TopEventKind.church);
      final base = notifies;

      // Idle ticks before 12:00 -> zero notifications.
      nowCtrl.add(_cairo('2026-12-11 11:00:30'));
      await Future<void>.delayed(Duration.zero);
      nowCtrl.add(_cairo('2026-12-11 11:59:30'));
      await Future<void>.delayed(Duration.zero);
      expect(notifies, base);

      // Church event ends at 12:00 -> falls through to revival programme service.
      nowCtrl.add(_cairo('2026-12-11 12:00:00'));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(topEventProvider)?.kind, TopEventKind.service);
      expect(notifies, base + 1);

      // Idle ticks while programme service is active -> zero notifications.
      nowCtrl.add(_cairo('2026-12-11 19:00:00'));
      await Future<void>.delayed(Duration.zero);
      nowCtrl.add(_cairo('2026-12-11 19:30:00'));
      await Future<void>.delayed(Duration.zero);
      // Note: 18:00 Vespers rollover occurred between 12:00 and 19:00; verify subsequent idle ticks stay silent.
      final afterVespers = notifies;
      nowCtrl.add(_cairo('2026-12-11 19:30:30'));
      await Future<void>.delayed(Duration.zero);
      expect(notifies, afterVespers);

      // Programme service ends at 20:00 -> topEvent becomes null (commemoration is off).
      nowCtrl.add(_cairo('2026-12-11 20:00:00'));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(topEventProvider), isNull);
      expect(notifies, afterVespers + 1);
    });
  });

  group('NextMassCard scoped rebuilds', () {
    testWidgets('skips 30s ticks when dayOffset > 0 and updates countdown pill per minute when dayOffset == 0',
        (tester) async {
      // Friday (weekday 5) 2026-12-11; mass on Sunday (weekday 7) -> dayOffset == 2.
      final sundayMass = const Liturgy(
        id: 'sun-mass',
        type: 'mass',
        nameAr: 'قداس الأحد',
        nameEn: 'Sunday Mass',
        weekday: 7,
        start: '08:00',
        end: '10:00',
      );
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      final repo = _TestRepo(liturgyList: [sundayMass]);

      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWith((_) => nowCtrl.stream),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          home: const Scaffold(body: SingleChildScrollView(child: NextMassCard())),
        ),
      ));

      final tFar = _cairo('2026-12-11 10:00:00'); // Friday -> Sunday is dayOffset 2
      nowCtrl.add(tFar);
      await tester.pumpAndSettle();
      expect(find.text('Sunday Mass'), findsOneWidget);
      expect(find.byIcon(Icons.timer_outlined), findsNothing);

      final farRebuilds = await _countRebuilds(
        tester,
        (e) => e.widget is NextMassCard,
        () async {
          nowCtrl.add(tFar.add(const Duration(seconds: 30)));
          await tester.pump();
          nowCtrl.add(tFar.add(const Duration(seconds: 60)));
          await tester.pump();
          nowCtrl.add(tFar.add(const Duration(seconds: 90)));
          await tester.pump();
        },
      );
      expect(farRebuilds, 0);

      // Advance to Sunday 07:00 (dayOffset == 0, 60 min before 08:00).
      final tToday = _cairo('2026-12-13 07:00:00');
      nowCtrl.add(tToday);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.timer_outlined), findsOneWidget);
      expect(find.textContaining('1 h 0 min'), findsOneWidget);

      // Tick 1 minute forward: countdown pill updates to 59 min while NextMassCard itself does NOT rebuild.
      final todayCardRebuilds = await _countRebuilds(
        tester,
        (e) => e.widget is NextMassCard,
        () async {
          nowCtrl.add(tToday.add(const Duration(seconds: 30)));
          await tester.pump();
          nowCtrl.add(tToday.add(const Duration(minutes: 1)));
          await tester.pump();
        },
      );
      expect(todayCardRebuilds, 0);
      expect(find.textContaining('59 min'), findsOneWidget);
    });
  });

  group('ItemDetailPage gated clock subscription', () {
    testWidgets('static detail page (empty calendarDays) skips 30s ticks; weekly meeting updates paused pill',
        (tester) async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      final priest = const Priest(
        id: 'p1',
        name: 'القمص يوحنا',
        nameEn: 'Fr. John',
        bioAr: 'كاهن الكنيسة',
        bioEn: 'Parish priest',
      );
      final meeting = Meeting(
        id: 'm1',
        stage: 'youth',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth Meeting',
        weekday: 5,
        start: '19:00',
        validFrom: DateTime(2026, 12, 1),
        validUntil: DateTime(2026, 12, 11),
      );
      final repo = _TestRepo(priestList: [priest], meetingList: [meeting]);

      // 1. Static priest detail page (calendarDays is empty) -> zero rebuilds on 30s ticks.
      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWith((_) => nowCtrl.stream),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          home: const Scaffold(body: ItemDetailPage(kind: DetailKind.priest, id: 'p1')),
        ),
      ));
      final t0 = _cairo('2026-12-11 18:00:00');
      nowCtrl.add(t0);
      await tester.pumpAndSettle();
      expect(find.text('Fr. John'), findsWidgets);

      final priestRebuilds = await _countRebuilds(
        tester,
        (e) => e.widget.runtimeType.toString() == '_DetailView',
        () async {
          nowCtrl.add(t0.add(const Duration(seconds: 30)));
          await tester.pump();
          nowCtrl.add(t0.add(const Duration(seconds: 60)));
          await tester.pump();
        },
      );
      expect(priestRebuilds, 0);

      // 2. Weekly meeting detail page -> updates paused pill when validity window expires.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWith((_) => nowCtrl.stream),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          home: const Scaffold(body: ItemDetailPage(kind: DetailKind.meeting, id: 'm1')),
        ),
      ));
      await tester.pumpAndSettle();
      nowCtrl.add(_cairo('2026-12-11 18:30:00'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detailPausedPill')), findsNothing);

      // Advance past validUntil (19:01 on the final valid day -> no future valid weekly start).
      nowCtrl.add(_cairo('2026-12-11 19:01:00'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detailPausedPill')), findsOneWidget);
    });
  });

  group('MassSchedulePage nextMassProvider reuse & LiturgyCard occurrence cache stability', () {
    testWidgets('MassSchedulePage uses nextMassProvider for fallback share chip and preserves heldOn closure across tab switches',
        (tester) async {
      final friMass = const Liturgy(
        id: 'fri-1',
        type: 'mass',
        nameAr: 'قداس الجمعة',
        nameEn: 'Friday Mass',
        weekday: 5,
        start: '07:00',
        end: '09:00',
      );
      final sunMass = const Liturgy(
        id: 'sun-1',
        type: 'mass',
        nameAr: 'قداس الأحد',
        nameEn: 'Sunday Mass',
        weekday: 7,
        start: '08:00',
        end: '10:00',
      );
      final repo = _TestRepo(liturgyList: [friMass, sunMass]);
      final now = _cairo('2026-12-11 10:00:00'); // Friday
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWithValue(AsyncData(now)),
          // Override nextMassProvider to return empty next -> verifies MassSchedulePage reads nextMassProvider.
          nextMassProvider.overrideWithValue(const NextMassResult()),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          home: const Scaffold(body: MassSchedulePage()),
        ),
      ));
      await tester.pumpAndSettle();

      // Fallback WhatsApp share chip appears because nextMassProvider.next == null.
      expect(find.byKey(const Key('scheduleWhatsappShare')), findsOneWidget);

      // Select the Friday tab so fri-1 is visible regardless of wall-clock weekday.
      await tester.tap(find.widgetWithText(ChoiceChip, 'Friday'));
      await tester.pumpAndSettle();

      // Capture the Friday LiturgyCard's heldOn closure and state on the Friday tab.
      final friCardFinder = find.byWidgetPredicate((w) => w is LiturgyCard && w.liturgy.id == 'fri-1');
      expect(friCardFinder, findsOneWidget);
      final heldOnBefore = tester.widget<LiturgyCard>(friCardFinder).heldOn;
      final stateBefore = tester.state(friCardFinder);
      expect(heldOnBefore, isNotNull);

      // Switch to All tab: Friday card stays mounted with the EXACT same heldOn closure & State!
      await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
      await tester.pumpAndSettle();
      expect(friCardFinder, findsOneWidget);
      final heldOnAfter = tester.widget<LiturgyCard>(friCardFinder).heldOn;
      final stateAfter = tester.state(friCardFinder);
      expect(identical(heldOnBefore, heldOnAfter), isTrue);
      expect(identical(stateBefore, stateAfter), isTrue);
    });

    testWidgets('LiturgyCard._resolveOccurrence hits cache across parent rebuilds with stable heldOn', (tester) async {
      final lit = const Liturgy(
        id: 'l-cache',
        type: 'mass',
        nameAr: 'قداس الجمعة',
        nameEn: 'Friday Mass',
        weekday: 5,
        start: '11:00',
        end: '13:00',
      );
      var heldOnCalls = 0;
      bool stableHeldOn(DateTime _) {
        heldOnCalls++;
        return true;
      }

      final now = _cairo('2026-12-11 10:00:00');
      final tick = ValueNotifier<int>(0);
      addTearDown(tick.dispose);

      await tester.pumpWidget(ProviderScope(
        overrides: [
          nowProvider.overrideWithValue(AsyncData(now)),
          seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          home: Scaffold(
            body: ValueListenableBuilder<int>(
              valueListenable: tick,
              builder: (_, _, _) => LiturgyCard(liturgy: lit, heldOn: stableHeldOn),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(heldOnCalls, 1);

      // Trigger parent rebuilds without changing schedule inputs -> zero additional heldOn calls.
      tick.value++;
      await tester.pump();
      tick.value++;
      await tester.pump();
      expect(heldOnCalls, 1);
    });
  });

  group('ReadingsStore.prefetchForegroundWindow optimization', () {
    test('skips fresh cached days with zero onCacheDecode calls and prunes old entries on success', () async {
      SharedPreferences.setMockInitialValues({
        '${ReadingsStore.prefix}2026-12-08': jsonEncode(_readingJson('2026-12-08')), // old -> pruned
        '${ReadingsStore.prefix}2026-12-09': jsonEncode(_readingJson('2026-12-09')), // yesterday -> kept
        for (var d = 10; d <= 16; d++)
          '${ReadingsStore.prefix}2026-12-$d': jsonEncode(_readingJson('2026-12-$d')), // 7-day window -> cached
      });
      var decodeCalls = 0;
      var httpCalls = 0;
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        onCacheDecode: (_) => decodeCalls++,
        client: MockClient((_) async {
          httpCalls++;
          return http.Response('unexpected', 500);
        }),
      );

      final ok = await store.prefetchForegroundWindow(todayCairo: _cairo('2026-12-10 10:00:00'));
      expect(ok, isTrue);
      expect(decodeCalls, 0);
      expect(httpCalls, 0);
      expect(await _cachedReadingDates(), [
        '2026-12-09',
        '2026-12-10',
        '2026-12-11',
        '2026-12-12',
        '2026-12-13',
        '2026-12-14',
        '2026-12-15',
        '2026-12-16',
      ]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(ReadingsStore.lastForegroundPrefetchKey), '2026-12-10');
    });

    test('fetches missing days concurrently while skipping cached days with zero decodes', () {
      fakeAsync((async) {
        SharedPreferences.setMockInitialValues({
          '${ReadingsStore.prefix}2026-12-10': jsonEncode(_readingJson('2026-12-10')),
        });
        var decodeCalls = 0;
        var inFlight = 0;
        var maxInFlight = 0;
        final requested = <String>[];

        final store = ReadingsStore(
          baseUrl: 'https://hosting.example',
          onCacheDecode: (_) => decodeCalls++,
          client: MockClient((req) async {
            inFlight++;
            if (inFlight > maxInFlight) maxInFlight = inFlight;
            final iso = req.url.pathSegments.last.replaceAll('.json', '');
            requested.add(iso);
            try {
              await Future<void>.delayed(const Duration(milliseconds: 100));
              return http.Response.bytes(utf8.encode(jsonEncode(_readingJson(iso))), 200);
            } finally {
              inFlight--;
            }
          }),
        );

        bool? result;
        store.prefetchForegroundWindow(todayCairo: _cairo('2026-12-10 10:00:00')).then((v) => result = v);
        // 6 missing days across 4 concurrent workers take 200ms (2 waves of 100ms), far less than 600ms sequential.
        async.elapse(const Duration(milliseconds: 250));

        expect(result, isTrue);
        expect(decodeCalls, 0);
        expect(
          requested,
          unorderedEquals(['2026-12-11', '2026-12-12', '2026-12-13', '2026-12-14', '2026-12-15', '2026-12-16']),
        );
        expect(maxInFlight, ReadingsStore.defaultPrefetchConcurrency);
      });
    });

    test('aborts on partial ReadingsNetworkError without stamping lastForegroundPrefetchKey', () async {
      SharedPreferences.setMockInitialValues({
        '${ReadingsStore.prefix}2026-12-08': jsonEncode(_readingJson('2026-12-08')),
        '${ReadingsStore.prefix}2026-12-10': jsonEncode(_readingJson('2026-12-10')),
      });
      var decodeCalls = 0;
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        onCacheDecode: (_) => decodeCalls++,
        client: MockClient((req) async {
          if (req.url.host != 'hosting.example') return http.Response('err', 500);
          final iso = req.url.pathSegments.last.replaceAll('.json', '');
          if (iso == '2026-12-11') return http.Response('err', 500);
          return http.Response.bytes(utf8.encode(jsonEncode(_readingJson(iso))), 200);
        }),
      );

      final ok = await store.prefetchForegroundWindow(todayCairo: _cairo('2026-12-10 10:00:00'));
      expect(ok, isFalse);
      expect(decodeCalls, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(ReadingsStore.lastForegroundPrefetchKey), isNull);
      expect(await _cachedReadingDates(), isNot(contains('2026-12-11')));
    });

    test('does not prune old entries when ReadingsNetworkError aborts before any day is fetched', () async {
      SharedPreferences.setMockInitialValues({
        '${ReadingsStore.prefix}2026-12-08': jsonEncode(_readingJson('2026-12-08')),
        '${ReadingsStore.prefix}2026-12-10': jsonEncode(_readingJson('2026-12-10')),
      });
      var decodeCalls = 0;
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        onCacheDecode: (_) => decodeCalls++,
        client: MockClient((_) async => http.Response('err', 500)),
      );

      final ok = await store.prefetchForegroundWindow(todayCairo: _cairo('2026-12-10 10:00:00'));
      expect(ok, isFalse);
      expect(decodeCalls, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(ReadingsStore.lastForegroundPrefetchKey), isNull);
      expect(await _cachedReadingDates(), ['2026-12-08', '2026-12-10']);
    });
  });
}
