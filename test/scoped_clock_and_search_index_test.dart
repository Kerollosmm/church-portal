import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime _cairo(DateTime wall) => tz.TZDateTime.from(
      CairoTime.at(wall.year, wall.month, wall.day, wall.hour * 60 + wall.minute).add(Duration(seconds: wall.second)),
      CairoTime.location,
    );

class _ScopedTestRepo extends SeedRepository {
  final FeatureSettings featureSettings;
  final List<Alert> alertList;
  final List<Liturgy> liturgyList;
  final List<Meeting> meetingList;

  _ScopedTestRepo({
    this.featureSettings = FeatureSettings.defaults,
    this.alertList = const [],
    this.liturgyList = const [],
    this.meetingList = const [],
  }) : super(SeedData(const {}));

  @override
  Stream<FeatureSettings> features() => Stream.value(featureSettings);

  @override
  Stream<List<Alert>> alerts() => Stream.value(alertList);

  @override
  Stream<List<Liturgy>> liturgies() => Stream.value(liturgyList);

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      collection == 'meetings'
          ? Stream.value(meetingList as List<T>)
          : super.watchCollection(collection, fromMap, sort: sort);
}

Future<int> _measureRebuilds(
  WidgetTester tester,
  Type widgetType,
  Future<void> Function() run,
) async {
  var count = 0;
  final prev = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
    if (builtOnce && e.widget.runtimeType == widgetType) count++;
    prev?.call(e, builtOnce);
  };
  try {
    await run();
  } finally {
    debugOnRebuildDirtyWidget = prev;
  }
  return count;
}

Future<StreamController<DateTime>> _pumpClockedWidget(
  WidgetTester tester, {
  required Widget child,
  required DateTime initialNow,
  _ScopedTestRepo? repo,
}) async {
  final nowCtrl = StreamController<DateTime>.broadcast();
  addTearDown(nowCtrl.close);
  final r = repo ?? _ScopedTestRepo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(r),
        nowProvider.overrideWith((ref) => nowCtrl.stream),
        dailyVersesProvider.overrideWith((ref) async => const [
              Verse(textAr: 'الرب نوري وخلاصي', refAr: 'مزمور ٢٧: ١', textEn: 'The Lord is my light', refEn: 'Ps 27:1'),
              Verse(textAr: 'الله محبة', refAr: '١ يوحنا ٤: ٨', textEn: 'God is love', refEn: '1 John 4:8'),
            ]),
      ],
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('ar')),
        home: Scaffold(body: child),
      ),
    ),
  );
  nowCtrl.add(initialNow);
  await tester.pumpAndSettle();
  return nowCtrl;
}

Future<void> _emitIdleTicks(WidgetTester tester, StreamController<DateTime> ctrl, DateTime base) async {
  ctrl.add(base.add(const Duration(seconds: 15)));
  await tester.pump();
  ctrl.add(base.add(const Duration(seconds: 30)));
  await tester.pump();
  ctrl.add(base.add(const Duration(seconds: 45)));
  await tester.pump();
}

void _registerDomainTests() {
  group('TopEvent & LiturgyOccurrence equality', () {
    test('TopEvent compares value fields and lists element-wise', () {
      final lit = const Liturgy(id: 'l1', type: 'mass', nameAr: 'قداس', nameEn: 'Mass', start: '07:00', end: '09:00');
      final occ1 = LiturgyOccurrence(lit, _cairo(DateTime.utc(2026, 12, 11, 7)), _cairo(DateTime.utc(2026, 12, 11, 9)), 0);
      final occ2 = LiturgyOccurrence(lit, _cairo(DateTime.utc(2026, 12, 11, 7)), _cairo(DateTime.utc(2026, 12, 11, 9)), 0);
      final a = TopEvent(kind: TopEventKind.service, titleAr: 'قداس', linesAr: ['أ', 'ب'], service: occ1);
      final b = TopEvent(kind: TopEventKind.service, titleAr: 'قداس', linesAr: ['أ', 'ب'], service: occ2);
      final c = TopEvent(kind: TopEventKind.service, titleAr: 'قداس', linesAr: ['أ', 'ج'], service: occ2);

      expect(occ1, equals(occ2));
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });

    test('alertsScheduleStateKey only changes across startsAt / endsAt boundaries', () {
      final alerts = [
        Alert(
          id: 'a1',
          titleAr: 'تنبيه',
          titleEn: 'Alert',
          startsAt: _cairo(DateTime.utc(2026, 12, 11, 10, 0)),
          endsAt: _cairo(DateTime.utc(2026, 12, 11, 12, 0)),
        ),
      ];
      final kBefore1 = alertsScheduleStateKey(alerts, _cairo(DateTime.utc(2026, 12, 11, 9, 59, 0)));
      final kBefore2 = alertsScheduleStateKey(alerts, _cairo(DateTime.utc(2026, 12, 11, 9, 59, 30)));
      final kInside = alertsScheduleStateKey(alerts, _cairo(DateTime.utc(2026, 12, 11, 10, 0, 0)));
      final kAfter = alertsScheduleStateKey(alerts, _cairo(DateTime.utc(2026, 12, 11, 12, 0, 1)));

      expect(kBefore1, equals(kBefore2));
      expect(kInside, isNot(equals(kBefore1)));
      expect(kAfter, isNot(equals(kInside)));
    });

    test('SiteSearchIndex matches searchSite results across Arabic normalization', () {
      final input = SiteSearchInput(
        now: _cairo(DateTime.utc(2026, 12, 11, 10, 0)),
        liturgies: const [
          Liturgy(
            id: 'l1',
            type: 'mass',
            nameAr: 'قُدَّاس الجمعة',
            nameEn: 'Friday Mass',
            weekday: 5,
            start: '07:00',
            end: '09:00',
          ),
        ],
        meetings: const [Meeting(id: 'm1', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'Youth Meeting', weekday: 5)],
      );
      final index = SiteSearchIndex.build(input);
      final indexedHits = index.search('قداس');
      final directHits = searchSite('قداس', input);

      expect(index.itemCount, 2);
      expect(indexedHits.length, directHits.length);
      expect(indexedHits.single.items.single.id, directHits.single.items.single.id);
    });
  });
}

void _registerProviderTests() {
  group('Scoped clock providers', () {
    test('cairoDateProvider only notifies at Cairo midnight', () async {
      final ctrl = StreamController<DateTime>.broadcast();
      addTearDown(ctrl.close);
      final container = ProviderContainer(overrides: [
        nowProvider.overrideWith((ref) => ctrl.stream),
      ]);
      addTearDown(container.dispose);

      var notifications = 0;
      final sub = container.listen(cairoDateProvider, (_, _) => notifications++);
      addTearDown(sub.close);
      ctrl.add(_cairo(DateTime.utc(2026, 12, 11, 23, 59, 0)));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(sub.read(), CairoTime.at(2026, 12, 11));
      final afterFirst = notifications;

      ctrl.add(_cairo(DateTime.utc(2026, 12, 11, 23, 59, 30)));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(notifications, afterFirst);

      ctrl.add(_cairo(DateTime.utc(2026, 12, 12, 0, 0, 0)));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(sub.read(), CairoTime.at(2026, 12, 12));
      expect(notifications, afterFirst + 1);
    });

    test('siteSearchIndexProvider memoizes across idle ticks', () async {
      final ctrl = StreamController<DateTime>.broadcast();
      addTearDown(ctrl.close);
      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(_ScopedTestRepo(
          meetingList: const [Meeting(id: 'm1', stage: 'youth', nameAr: 'الشباب', nameEn: 'Youth', weekday: 5)],
        )),
        nowProvider.overrideWith((ref) => ctrl.stream),
      ]);
      addTearDown(container.dispose);

      ctrl.add(_cairo(DateTime.utc(2026, 12, 11, 10, 0, 0)));
      await Future<void>.delayed(Duration.zero);
      final first = container.read(siteSearchIndexProvider);

      ctrl.add(_cairo(DateTime.utc(2026, 12, 11, 10, 0, 30)));
      await Future<void>.delayed(Duration.zero);
      final second = container.read(siteSearchIndexProvider);
      expect(identical(first, second), isTrue);
    });
  });
}

void _registerIdleRebuildTests() {
  group('Zero extra rebuilds on idle 30s ticks', () {
    final t0 = _cairo(DateTime.utc(2026, 12, 11, 10, 0, 0));

    testWidgets('TopEventCard and HeroVerse skip idle ticks', (tester) async {
      final repo = _ScopedTestRepo(
        featureSettings: FeatureSettings(
          dayEvents: [
            DayEvent(
              id: 'ev1',
              titleAr: 'نهضة الشفعاء',
              date: DateTime(2026, 12, 11),
              start: '18:00',
              end: '21:00',
            ),
          ],
        ),
      );
      final ctrl = await _pumpClockedWidget(
        tester,
        initialNow: t0,
        repo: repo,
        child: const Column(children: [TopEventCard(), HeroVerse()]),
      );
      final topRebuilds = await _measureRebuilds(tester, TopEventCard, () => _emitIdleTicks(tester, ctrl, t0));
      final verseRebuilds = await _measureRebuilds(tester, HeroVerse, () => _emitIdleTicks(tester, ctrl, t0));
      expect(topRebuilds, 0);
      expect(verseRebuilds, 0);
    });

    testWidgets('LiveStreamBanner and AlertBanner skip idle ticks', (tester) async {
      final repo = _ScopedTestRepo(
        featureSettings: FeatureSettings(
          today: TodaySettings(
            liveEnabled: true,
            liveUrl: 'https://example.com/live',
            liveEndsAt: _cairo(DateTime.utc(2026, 12, 11, 12, 0)),
          ),
        ),
        alertList: [
          Alert(
            id: 'a1',
            titleAr: 'تنبيه عاجل',
            titleEn: 'Urgent',
            startsAt: _cairo(DateTime.utc(2026, 12, 11, 9, 0)),
            endsAt: _cairo(DateTime.utc(2026, 12, 11, 12, 0)),
          ),
        ],
      );
      final ctrl = await _pumpClockedWidget(
        tester,
        initialNow: t0,
        repo: repo,
        child: const Column(children: [LiveStreamBanner(), AlertBanner()]),
      );
      final liveRebuilds = await _measureRebuilds(tester, LiveStreamBanner, () => _emitIdleTicks(tester, ctrl, t0));
      final alertRebuilds = await _measureRebuilds(tester, AlertBanner, () => _emitIdleTicks(tester, ctrl, t0));
      expect(liveRebuilds, 0);
      expect(alertRebuilds, 0);
    });

    testWidgets('MassSchedulePage and LiturgyCard skip idle ticks', (tester) async {
      final lit = const Liturgy(
        id: 'l1',
        type: 'mass',
        nameAr: 'قداس الجمعة',
        nameEn: 'Friday Mass',
        weekday: 5,
        start: '11:00',
        end: '13:00',
      );
      final repo = _ScopedTestRepo(liturgyList: [lit]);
      final ctrl = await _pumpClockedWidget(
        tester,
        initialNow: t0,
        repo: repo,
        child: const MassSchedulePage(),
      );
      final pageRebuilds = await _measureRebuilds(tester, MassSchedulePage, () => _emitIdleTicks(tester, ctrl, t0));
      final cardRebuilds = await _measureRebuilds(tester, LiturgyCard, () => _emitIdleTicks(tester, ctrl, t0));
      expect(pageRebuilds, 0);
      expect(cardRebuilds, 0);
    });

    testWidgets('EducationPage and SearchPage skip idle ticks', (tester) async {
      final repo = _ScopedTestRepo(
        meetingList: const [
          Meeting(id: 'm1', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'Youth', weekday: 5, start: '19:00'),
        ],
      );
      final eduCtrl = await _pumpClockedWidget(
        tester,
        initialNow: t0,
        repo: repo,
        child: const EducationPage(),
      );
      final eduRebuilds = await _measureRebuilds(tester, EducationPage, () => _emitIdleTicks(tester, eduCtrl, t0));
      expect(eduRebuilds, 0);

      final searchCtrl = await _pumpClockedWidget(
        tester,
        initialNow: t0,
        repo: repo,
        child: const SearchPage(initialQuery: 'الشباب'),
      );
      final searchRebuilds = await _measureRebuilds(tester, SearchPage, () => _emitIdleTicks(tester, searchCtrl, t0));
      expect(searchRebuilds, 0);
    });
  });
}

void _registerBoundaryTransitionTests() {
  group('Boundary crossings update immediately', () {
    testWidgets('AlertBanner updates across startsAt and endsAt boundaries', (tester) async {
      final start = _cairo(DateTime.utc(2026, 12, 11, 10, 0));
      final end = _cairo(DateTime.utc(2026, 12, 11, 10, 5));
      final repo = _ScopedTestRepo(
        alertList: [Alert(id: 'a1', titleAr: 'تنبيه مجدول', titleEn: 'Scheduled', startsAt: start, endsAt: end)],
      );
      final ctrl = await _pumpClockedWidget(
        tester,
        initialNow: _cairo(DateTime.utc(2026, 12, 11, 9, 59)),
        repo: repo,
        child: const AlertBanner(),
      );
      expect(find.text('تنبيه مجدول'), findsNothing);

      ctrl.add(start);
      await tester.pumpAndSettle();
      expect(find.text('تنبيه مجدول'), findsOneWidget);

      ctrl.add(end.add(const Duration(seconds: 1)));
      await tester.pumpAndSettle();
      expect(find.text('تنبيه مجدول'), findsNothing);
    });

    testWidgets('LiveStreamBanner hides immediately at liveUntil cutoff', (tester) async {
      final cutoff = _cairo(DateTime.utc(2026, 12, 11, 11, 0));
      final repo = _ScopedTestRepo(
        featureSettings: FeatureSettings(
          today: TodaySettings(liveEnabled: true, liveUrl: 'https://example.com/live', liveEndsAt: cutoff),
        ),
      );
      final ctrl = await _pumpClockedWidget(
        tester,
        initialNow: _cairo(DateTime.utc(2026, 12, 11, 10, 59)),
        repo: repo,
        child: const LiveStreamBanner(),
      );
      expect(find.byKey(const Key('liveStreamBanner')), findsOneWidget);

      ctrl.add(cutoff.add(const Duration(seconds: 1)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('liveStreamBanner')), findsNothing);
    });

    testWidgets('EducationPage updates Today badge across Cairo midnight', (tester) async {
      final repo = _ScopedTestRepo(
        meetingList: const [
          Meeting(id: 'm1', stage: 'youth', nameAr: 'اجتماع السبت', nameEn: 'Saturday', weekday: 6, start: '19:00'),
        ],
      );
      final ctrl = await _pumpClockedWidget(
        tester,
        initialNow: _cairo(DateTime.utc(2026, 12, 11, 23, 59)), // Friday
        repo: repo,
        child: const EducationPage(),
      );
      expect(find.byIcon(Icons.today_rounded), findsNothing);

      ctrl.add(_cairo(DateTime.utc(2026, 12, 12, 0, 0))); // Saturday Cairo midnight
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.today_rounded), findsOneWidget);
    });

    testWidgets('LiturgyCard hides RemindMeButton when dated liturgy start passes', (tester) async {
      final lit = Liturgy(
        id: 'l-dated',
        type: 'mass',
        nameAr: 'قداس العيد',
        nameEn: 'Feast Mass',
        date: DateTime(2026, 12, 11),
        start: '10:00',
        end: '12:00',
      );
      final repo = _ScopedTestRepo(
        featureSettings: const FeatureSettings(
          pushSettings: PushSettings(
            enabled: true,
            offered: [NotifyType.reminders],
          ),
        ),
        liturgyList: [lit],
      );
      final ctrl = await _pumpClockedWidget(
        tester,
        initialNow: _cairo(DateTime.utc(2026, 12, 11, 9, 59)),
        repo: repo,
        child: LiturgyCard(liturgy: lit, showDate: true),
      );
      final remindButton = find.descendant(
        of: find.byType(RemindMeButton),
        matching: find.byIcon(Icons.notifications_none_outlined),
      );
      expect(remindButton, findsOneWidget);

      ctrl.add(_cairo(DateTime.utc(2026, 12, 11, 10, 0, 1)));
      await tester.pumpAndSettle();
      expect(remindButton, findsNothing);
    });
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerDomainTests();
  _registerProviderTests();
  _registerIdleRebuildTests();
  _registerBoundaryTransitionTests();
}
