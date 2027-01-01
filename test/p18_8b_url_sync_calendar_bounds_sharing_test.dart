import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/calendar_ics.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/share.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/poster_system.dart' show PosterFilterPill;
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

final _now = CairoTime.at(2026, 6, 3, 6 * 60); // Wed 06:00 Cairo

const _church = ChurchSettings(
  nameAr: 'كنيسة مكسيموس ودوماديوس',
  nameEn: 'St. Maximus & St. Domadius Church',
  addressAr: 'أول عباس العقاد',
  addressEn: '1st Abbas El-Akkad',
  whatsapp: '201200000000',
);

const _wedMass = Liturgy(
  id: 'wed-mass',
  nameAr: 'قداس الأربعاء',
  nameEn: 'Wednesday Liturgy',
  weekday: 3,
  start: '07:00',
  end: '09:00',
  type: 'mass',
  placeAr: 'الكنيسة الكبرى',
  placeEn: 'Main Church',
  audienceAr: 'الجميع',
  audienceEn: 'Everyone',
);

final _apostlesSeason = Season(
  id: 'apostles-2026',
  key: 'apostles',
  nameAr: 'صوم الرسل',
  nameEn: "Apostles' Fast",
  startsAt: CairoTime.at(2026, 6, 10),
  endsAt: CairoTime.at(2026, 7, 12),
  replacesRegular: false,
);

const _seasonalWed = Liturgy(
  id: 'ap-wed',
  nameAr: 'قداس صوم الرسل',
  nameEn: "Apostles' Fast Liturgy",
  weekday: 3,
  start: '08:00',
  end: '10:00',
  type: 'mass',
  seasonKey: 'apostles',
);

const _activityYouth = Activity(
  id: 'act-youth',
  titleAr: 'اجتماع الشباب',
  titleEn: 'Youth Meeting',
  category: 'youth',
  scheduleAr: 'الجمعة ٧:٠٠ م',
  scheduleEn: 'Friday 7:00 PM',
);

const _activityChoir = Activity(
  id: 'act-choir',
  titleAr: 'كورال الكنيسة',
  titleEn: 'Church Choir',
  category: 'choir',
  scheduleAr: 'الخميس ٧:٣٠ م',
  scheduleEn: 'Thursday 7:30 PM',
);

const _meetingPrimary = Meeting(
  id: 'm-primary',
  stage: 'primary',
  nameAr: 'ابتدائي',
  nameEn: 'Primary class',
  weekday: 5,
  start: '10:00',
);

const _meetingYouth = Meeting(
  id: 'm-youth',
  stage: 'youth',
  nameAr: 'اجتماع الشباب',
  nameEn: 'Youth meeting',
  weekday: 4,
  start: '19:00',
);

class _ReadingsDisabledFeatures extends FeatureSettings {
  const _ReadingsDisabledFeatures() : super();
  @override
  bool routeEnabled(String path) =>
      (path == '/readings' || path.startsWith('/readings/')) ? false : super.routeEnabled(path);
}

Widget _routedApp({
  required GoRouter router,
  List<Override> overrides = const [],
  Locale locale = const Locale('ar'),
  ({DateTime? now, FeatureSettings features}) env = (now: null, features: FeatureSettings.defaults),
}) =>
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        settingsProvider.overrideWithValue(const AsyncData(_church)),
        featuresStreamProvider.overrideWithValue(AsyncData(env.features)),
        nowProvider.overrideWithValue(AsyncData(env.now ?? _now)),
        liturgiesProvider.overrideWithValue(const AsyncData([_wedMass, _seasonalWed])),
        seasonsProvider.overrideWithValue(AsyncData([_apostlesSeason])),
        activitiesProvider.overrideWithValue(const AsyncData([_activityYouth, _activityChoir])),
        meetingsProvider.overrideWithValue(const AsyncData([_meetingPrimary, _meetingYouth])),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
        dailyVersesProvider.overrideWith((ref) async => const [
              Verse(textAr: 'الرب نوري وخلاصي', refAr: 'مزمور ٢٧: ١', textEn: 'The Lord is my light', refEn: 'Psalm 27:1'),
            ]),
        ...overrides,
      ],
      child: MaterialApp.router(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale),
        routerConfig: router,
      ),
    );

GoRouter _simpleRouter(String initialLocation, Map<String, Widget Function(GoRouterState)> routes) => GoRouter(
      initialLocation: initialLocation,
      routes: [
        for (final entry in routes.entries)
          GoRoute(
            path: entry.key,
            builder: (context, state) => Scaffold(body: entry.value(state)),
          ),
      ],
    );

Future<String> _captureClipboardCopy(WidgetTester tester, Finder button) async {
  String copied = '';
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied = ((call.arguments as Map)['text'] as String?) ?? '';
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  await tester.tap(button);
  await tester.pumpAndSettle();
  return copied;
}

void main() {
  group('P18-8b 68141a0e: URL query sync & filtered back-navigation', () {
    testWidgets('MassSchedulePage syncs ?day= and preserves ?lang=en', (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final router = _simpleRouter('/mass-schedule?lang=en', {
        '/mass-schedule': (state) => MassSchedulePage(
              initialDay: state.uri.queryParameters['day'],
              initialSeason: state.uri.queryParameters['season'],
            ),
      });
      await tester.pumpWidget(_routedApp(router: router, overrides: const [], locale: const Locale('en')));
      await tester.pumpAndSettle();

      final chips = find.byType(ChoiceChip);
      await tester.tap(chips.at(3));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.toString(), '/mass-schedule?lang=en&day=wednesday');

      await tester.tap(chips.at(0));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.toString(), '/mass-schedule?lang=en');
    });

    testWidgets('ActivitiesPage syncs ?category= and preserves ?lang=en', (tester) async {
      final router = _simpleRouter('/church-activities?lang=en&category=youth', {
        '/church-activities': (state) => ActivitiesPage(initialCategory: state.uri.queryParameters['category']),
      });
      await tester.pumpWidget(_routedApp(router: router, overrides: const [], locale: const Locale('en')));
      await tester.pumpAndSettle();

      expect(find.text('Youth Meeting'), findsOneWidget);
      expect(find.text('Church Choir'), findsNothing);

      final chips = find.byType(PosterFilterPill);
      await tester.tap(chips.at(1));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.toString(), '/church-activities?lang=en&category=choir');

      await tester.tap(chips.at(0));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.toString(), '/church-activities?lang=en');
    });

    testWidgets('EducationPage syncs ?filter= and preserves ?lang=en', (tester) async {
      final router = _simpleRouter('/church-education?lang=en&filter=sundaySchool', {
        '/church-education': (state) => EducationPage(initialFilter: state.uri.queryParameters['filter']),
      });
      await tester.pumpWidget(_routedApp(router: router, overrides: const [], locale: const Locale('en')));
      await tester.pumpAndSettle();

      expect(find.text('Primary class'), findsOneWidget);
      expect(find.text('Youth meeting'), findsNothing);

      final chips = find.byType(PosterFilterPill);
      await tester.tap(chips.at(2));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.toString(), '/church-education?lang=en&filter=youthGraduates');

      await tester.tap(chips.at(0));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.toString(), '/church-education?lang=en');
    });

    testWidgets('resolveBackTarget preserves matching filtered parent directory URL', (tester) async {
      final router1 = _simpleRouter('/church-activities/act-youth', {
        '/church-activities/act-youth': (_) => const AppShell(
              location: '/church-activities/act-youth',
              fullLocation: '/church-activities/act-youth',
              priorLocation: '/church-activities?category=youth',
              preserveBackHistory: true,
              child: SizedBox.shrink(),
            ),
      });
      await tester.pumpWidget(_routedApp(router: router1, overrides: const []));
      await tester.pumpAndSettle();
      expect(
        resolveBackTarget('/church-activities', currentPath: '/church-activities/act-youth'),
        '/church-activities?category=youth',
      );
      expect(
        resolveBackTarget('/church-education', currentPath: '/church-education/m-youth'),
        '/church-education',
      );
    });
  });

  group('P18-8b 1e29cfb7 (owner override): Long-press card menu replaces visible AddToCalendarButton', () {
    testWidgets('NextMassCard hides visible AddToCalendarButton and opens >=48dp long-press menu', (tester) async {
      final router = _simpleRouter('/', {'/': (_) => const NextMassCard()});
      await tester.pumpWidget(_routedApp(router: router, overrides: const []));
      await tester.pumpAndSettle();

      final hasVisibleBtn = find.byType(AddToCalendarButton).evaluate().isNotEmpty;
      await tester.longPress(find.byType(NextMassCard));
      await tester.pumpAndSettle();
      final calTile = find.byKey(const Key('cardMenuAddToCalendar'));
      final shareTile = find.byKey(const Key('cardMenuShare'));
      expect(
        {
          'visibleBtn': hasVisibleBtn,
          'calMenu': find.text('إضافة للتقويم').evaluate().length,
          'shareMenu': shareTile.evaluate().length,
          'calMin48': tester.getSize(calTile).height >= 48,
          'shareMin48': tester.getSize(shareTile).height >= 48,
        },
        {'visibleBtn': false, 'calMenu': 1, 'shareMenu': 1, 'calMin48': true, 'shareMin48': true},
      );
    });

    testWidgets('TopEventCard hides visible AddToCalendarButton and opens long-press menu on DayEvent and service branches',
        (tester) async {
      final dayEvent = DayEvent(
        id: 'ev-1',
        titleAr: 'نهضة الصوم',
        titleEn: 'Fast Revival',
        date: CairoTime.at(2026, 6, 3),
        endDate: CairoTime.at(2026, 6, 3),
        start: '18:00',
        end: '20:00',
      );
      final router1 = _simpleRouter('/', {'/': (_) => const TopEventCard()});
      await tester.pumpWidget(_routedApp(
        router: router1,
        overrides: [
          topEventProvider.overrideWithValue(
            TopEvent(kind: TopEventKind.church, titleAr: dayEvent.titleAr, titleEn: dayEvent.titleEn, event: dayEvent),
          ),
        ],
      ));
      await tester.pumpAndSettle();
      final evVisibleBtn = find.byType(AddToCalendarButton).evaluate().isNotEmpty;
      await tester.longPress(find.byKey(const Key('topEventCard')));
      await tester.pumpAndSettle();
      final evHasMenu = find.byKey(const Key('cardMenuAddToCalendar')).evaluate().length == 1 &&
          find.byKey(const Key('cardMenuShare')).evaluate().length == 1;

      final occ = LiturgyOccurrence(
        _wedMass,
        CairoTime.at(2026, 6, 3, 7 * 60),
        CairoTime.at(2026, 6, 3, 9 * 60),
        0,
      );
      final router2 = _simpleRouter('/', {'/': (_) => const TopEventCard()});
      await tester.pumpWidget(_routedApp(
        router: router2,
        overrides: [
          topEventProvider.overrideWithValue(
            TopEvent(kind: TopEventKind.service, titleAr: _wedMass.nameAr, titleEn: _wedMass.nameEn, service: occ),
          ),
        ],
      ));
      await tester.pumpAndSettle();
      final svcVisibleBtn = find.byType(AddToCalendarButton).evaluate().isNotEmpty;
      await tester.longPress(find.byKey(const Key('topEventCard')));
      await tester.pumpAndSettle();
      final svcHasMenu = find.byKey(const Key('cardMenuAddToCalendar')).evaluate().length == 1 &&
          find.byKey(const Key('cardMenuShare')).evaluate().length == 1;

      expect(
        {'evBtn': evVisibleBtn, 'evMenu': evHasMenu, 'svcBtn': svcVisibleBtn, 'svcMenu': svcHasMenu},
        {'evBtn': false, 'evMenu': true, 'svcBtn': false, 'svcMenu': true},
      );
    });
  });

  group('P18-8b 8a2fcf60: Calendar season bounds & invalid RRULE guard', () {
    test('nextLiturgyOccurrence bounds undated seasonal liturgies to [startsAt, endsAt)', () {
      final beforeSeason = nextLiturgyOccurrence(_seasonalWed, _now, season: _apostlesSeason);
      expect(beforeSeason, CairoTime.at(2026, 6, 10, 8 * 60));

      final lastDayPassed = CairoTime.at(2026, 7, 11, 12 * 60);
      expect(nextLiturgyOccurrence(_seasonalWed, lastDayPassed, season: _apostlesSeason), isNull);
    });

    test('buildReminderIcs and singleCalendarUrl omit RRULE when startsAt > recurUntil', () {
      final startsAt = CairoTime.at(2026, 7, 15, 8 * 60);
      final recurUntil = CairoTime.at(2026, 7, 12);
      final ics = buildReminderIcs(
        uid: 'test@church',
        title: 'Seasonal Liturgy',
        startsAt: startsAt,
        endsAt: startsAt.add(const Duration(hours: 2)),
        leadMinutes: 30,
        recurringWeekly: true,
        recurUntil: recurUntil,
      );
      final gcal = Uri.parse(singleCalendarUrl(
        title: 'Seasonal Liturgy',
        startsAt: startsAt,
        endsAt: startsAt.add(const Duration(hours: 2)),
        recurringWeekly: true,
        recurUntil: recurUntil,
      ));
      expect(ics.contains('RRULE:'), isFalse);
      expect(gcal.queryParameters.containsKey('recur'), isFalse);

      final validStart = CairoTime.at(2026, 7, 8, 8 * 60);
      final validIcs = buildReminderIcs(
        uid: 'test-ok@church',
        title: 'Seasonal Liturgy',
        startsAt: validStart,
        endsAt: validStart.add(const Duration(hours: 2)),
        leadMinutes: 30,
        recurringWeekly: true,
        recurUntil: recurUntil,
      );
      expect(validIcs.contains('RRULE:FREQ=WEEKLY;BYDAY=WE;UNTIL=20260712T205959Z'), isTrue);
    });

    testWidgets('LiturgyCard omits Calendar item in long-press menu when last-day seasonal occurrence has passed', (tester) async {
      final lastDayPassed = CairoTime.at(2026, 7, 11, 12 * 60);
      final router = _simpleRouter('/mass-schedule', {
        '/mass-schedule': (_) => LiturgyCard(liturgy: _seasonalWed, season: _apostlesSeason),
      });
      await tester.pumpWidget(_routedApp(
        router: router,
        env: (now: lastDayPassed, features: FeatureSettings.defaults),
      ));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(LiturgyCard));
      await tester.pumpAndSettle();
      expect(
        {
          'visibleBtn': find.byType(AddToCalendarButton).evaluate().isNotEmpty,
          'calItem': find.byKey(const Key('cardMenuAddToCalendar')).evaluate().isNotEmpty,
          'shareItem': find.byKey(const Key('cardMenuShare')).evaluate().isNotEmpty,
        },
        {'visibleBtn': false, 'calItem': false, 'shareItem': true},
      );
    });
  });

  group('P18-8b a9b13716: Pure share formatters & >=48dp card share buttons', () {
    test('formatScheduleShareText and formatEventShareText emit clean URLs with highlight and zero tracking', () {
      final sched = formatScheduleShareText(
        title: 'Wednesday Liturgy',
        day: 'Wednesday',
        time: '07:00 AM – 09:00 AM',
        location: 'Main Church',
        path: '/mass-schedule?season=1',
        highlightId: 'ap-wed',
        english: true,
      );
      expect(sched, contains('https://maximos-domadios-church.web.app/mass-schedule?season=1&highlight=ap-wed&lang=en'));
      expect(sched.contains('utm_'), isFalse);
      expect(sched.contains('src='), isFalse);

      final evt = formatEventShareText(
        title: 'Feast Day',
        date: '3 June 2026',
        location: 'Main Church',
        parishName: 'St. Maximus & Domadius Church',
        path: '/readings/2026-06-03',
        english: true,
      );
      expect(evt, contains('St. Maximus & Domadius Church'));
      expect(evt, contains('https://maximos-domadios-church.web.app/readings/2026-06-03?lang=en'));

      final arSched = formatScheduleShareText(
        title: 'قداس الأربعاء',
        day: 'الأربعاء',
        time: '٠٧:٠٠ – ٠٩:٠٠ ص',
        location: 'الكنيسة الكبرى',
        parishName: 'كنيسة مكسيموس ودوماديوس',
        path: '/mass-schedule?season=1',
        highlightId: 'ap-wed',
      );
      expect(arSched, contains('الأربعاء • \u206607:00 – 09:00 ص\u2069'));
      expect(arSched, contains('كنيسة مكسيموس ودوماديوس'));
      expect(arSched, contains('https://maximos-domadios-church.web.app/mass-schedule?season=1&highlight=ap-wed'));

      final dedupEvt = formatEventShareText(
        title: 'عيد الرسل',
        date: '12 يوليو 2026',
        location: 'كنيسة مكسيموس ودوماديوس، شارع 45',
        parishName: 'كنيسة مكسيموس ودوماديوس',
      );
      expect('كنيسة مكسيموس ودوماديوس'.allMatches(dedupEvt).length, 1);
    });

    testWidgets('LiturgyCard, TopEventCard, and HeroVerse render >=48dp share buttons that copy rich text', (tester) async {
      final router = _simpleRouter('/', {
        '/': (_) => ListView(children: [
              const HeroVerse(),
              const TopEventCard(),
              const LiturgyCard(liturgy: _wedMass),
            ]),
      });
      await tester.pumpWidget(_routedApp(
        router: router,
        overrides: [
          topEventProvider.overrideWithValue(
            const TopEvent(kind: TopEventKind.feast, titleAr: 'عيد الرسل', titleEn: 'Apostles Feast'),
          ),
        ],
      ));
      await tester.pumpAndSettle();

      for (final key in [
        const Key('heroVerseShareButton'),
        const Key('topEventShareButton'),
        const ValueKey('liturgyShare-wed-mass'),
      ]) {
        final size = tester.getSize(find.byKey(key));
        expect(size.width >= 48 && size.height >= 48, isTrue);
      }

      final copied = await _captureClipboardCopy(tester, find.byKey(const ValueKey('liturgyShare-wed-mass')));
      expect(copied, contains('highlight=wed-mass'));
      expect(copied, contains(_wedMass.nameAr));
      expect(copied, contains('\u2066'));
      expect(copied, contains('كنيسة'));
    });
  });

  group('P18-8b 0ecc4e9f: /readings links gated by features.routeEnabled', () {
    testWidgets('TopUtilityBar, HeroVerse, and computed TopEventCard link to /readings when enabled and hide when disabled',
        (tester) async {
      final router = _simpleRouter('/', {
        '/': (_) => ListView(children: [
              const TopUtilityBar(location: '/'),
              const HeroVerse(),
              const TopEventCard(),
            ]),
        '/readings/:date': (state) => Text('READINGS:${state.pathParameters['date']}:${state.uri.queryParameters['tab'] ?? ''}'),
      });
      await tester.pumpWidget(_routedApp(
        router: router,
        overrides: [
          topEventProvider.overrideWithValue(
            const TopEvent(kind: TopEventKind.feast, titleAr: 'عيد الرسل', titleEn: 'Apostles Feast'),
          ),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('copticDateLink')), findsOneWidget);
      expect(find.byKey(const Key('heroVerseReadingsLink')), findsNothing);
      expect(find.byKey(const Key('readKatamerosButton')), findsOneWidget);

      await tester.tap(find.byKey(const Key('readKatamerosButton')));
      await tester.pumpAndSettle();
      expect(find.text('READINGS:2026-06-03:'), findsOneWidget);

      final routerDisabled = _simpleRouter('/', {
        '/': (_) => ListView(children: [
              const TopUtilityBar(location: '/'),
              const HeroVerse(),
              const TopEventCard(),
            ]),
      });
      await tester.pumpWidget(_routedApp(
        router: routerDisabled,
        env: (now: null, features: const _ReadingsDisabledFeatures()),
        overrides: [
          topEventProvider.overrideWithValue(
            const TopEvent(kind: TopEventKind.feast, titleAr: 'عيد الرسل', titleEn: 'Apostles Feast'),
          ),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('copticDateLink')), findsNothing);
      expect(find.byKey(const Key('heroVerseReadingsLink')), findsNothing);
      expect(find.byKey(const Key('readKatamerosButton')), findsNothing);
    });
  });

  group('P18-8b CodeRabbit follow-up fixes', () {
    testWidgets('MassSchedulePage renders all announced upcoming empty seasons and their programmes', (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final firstEmpty = Season(
        id: 'empty-1',
        key: 'empty_1',
        nameAr: 'موسم أول',
        nameEn: 'First Season',
        startsAt: CairoTime.at(2026, 7, 1),
        endsAt: CairoTime.at(2026, 7, 5),
      );
      final secondEmpty = Season(
        id: 'empty-2',
        key: 'empty_2',
        nameAr: 'موسم ثاني',
        nameEn: 'Second Season',
        startsAt: CairoTime.at(2026, 8, 1),
        endsAt: CairoTime.at(2026, 8, 5),
        program: const ProgramInfo(topicAr: 'موضوع الموسم الثاني', topicEn: 'Second Season Topic'),
      );
      final router = _simpleRouter('/mass-schedule?season=1', {
        '/mass-schedule': (state) => MassSchedulePage(initialSeason: state.uri.queryParameters['season']),
      });
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          settingsProvider.overrideWithValue(const AsyncData(_church)),
          featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
          nowProvider.overrideWithValue(AsyncData(_now)),
          liturgiesProvider.overrideWithValue(const AsyncData([])),
          seasonsProvider.overrideWithValue(AsyncData([firstEmpty, secondEmpty])),
          customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
        ],
        child: MaterialApp.router(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          routerConfig: router,
        ),
      ));
      await tester.pumpAndSettle();
      expect(
        {
          'first': find.text('First Season').evaluate().isNotEmpty,
          'second': find.text('Second Season').evaluate().isNotEmpty,
          'topic': find.textContaining('Second Season Topic').evaluate().isNotEmpty,
          'notice': find.byKey(const Key('noCurrentSeasons')).evaluate().length,
        },
        {'first': true, 'second': true, 'topic': true, 'notice': 1},
      );
    });

    testWidgets('LiturgyCard shares season=0 for regular and season=1 for seasonal liturgies', (tester) async {
      final router = _simpleRouter('/mass-schedule', {
        '/mass-schedule': (_) => ListView(children: [
              const LiturgyCard(liturgy: _wedMass),
              LiturgyCard(liturgy: _seasonalWed, season: _apostlesSeason),
            ]),
      });
      await tester.pumpWidget(_routedApp(router: router, locale: const Locale('en')));
      await tester.pumpAndSettle();

      final regularCopied = await _captureClipboardCopy(tester, find.byKey(const ValueKey('liturgyShare-wed-mass')));
      final seasonalCopied = await _captureClipboardCopy(tester, find.byKey(const ValueKey('liturgyShare-ap-wed')));
      expect(
        {
          'regular': regularCopied.contains('/mass-schedule?season=0&highlight=wed-mass&lang=en'),
          'seasonal': seasonalCopied.contains('/mass-schedule?season=1&highlight=ap-wed&lang=en'),
        },
        {'regular': true, 'seasonal': true},
      );
    });

    testWidgets('TopUtilityBar exposes semantic tap action only when /readings is enabled', (tester) async {
      final semHandle = tester.ensureSemantics();
      try {
        final router = _simpleRouter('/', {
          '/': (_) => const TopUtilityBar(location: '/'),
          '/readings/:date': (state) => Text('SEM_READINGS:${state.pathParameters['date']}'),
        });
        await tester.pumpWidget(_routedApp(router: router));
        await tester.pumpAndSettle();

        final enabledNode = tester.getSemantics(find.byKey(const Key('copticDateLink')));
        expect(enabledNode.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        tester.semantics.tap(find.semantics.byAction(SemanticsAction.tap));
        await tester.pumpAndSettle();
        expect(find.text('SEM_READINGS:2026-06-03'), findsOneWidget);

        final disabledRouter = _simpleRouter('/', {'/': (_) => const TopUtilityBar(location: '/')});
        await tester.pumpWidget(_routedApp(
          router: disabledRouter,
          env: (now: null, features: const _ReadingsDisabledFeatures()),
        ));
        await tester.pumpAndSettle();
        final disabledNode = tester.getSemantics(find.byKey(const Key('copticDateLabel')));
        expect(disabledNode.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      } finally {
        semHandle.dispose();
      }
    });

    testWidgets('TopEventCard shares DayEvent occurrence date instead of next liturgical day after 18:00', (tester) async {
      final eveningNow = CairoTime.at(2026, 6, 3, 19 * 60); // 19:00 Cairo -> liturgical day is June 4
      final dayEvent = DayEvent(
        id: 'ev-eve',
        titleAr: 'نهضة مسائية',
        titleEn: 'Evening Revival',
        date: CairoTime.at(2026, 6, 3),
        endDate: CairoTime.at(2026, 6, 3),
        start: '18:00',
        end: '20:00',
      );
      final router1 = _simpleRouter('/', {'/': (_) => const TopEventCard()});
      await tester.pumpWidget(_routedApp(
        router: router1,
        locale: const Locale('en'),
        env: (now: eveningNow, features: FeatureSettings.defaults),
        overrides: [
          topEventProvider.overrideWithValue(
            TopEvent(kind: TopEventKind.church, titleAr: dayEvent.titleAr, titleEn: dayEvent.titleEn, event: dayEvent),
          ),
        ],
      ));
      await tester.pumpAndSettle();
      final eventShared = await _captureClipboardCopy(tester, find.byKey(const Key('topEventShareButton')));

      final router2 = _simpleRouter('/', {'/': (_) => const TopEventCard()});
      await tester.pumpWidget(_routedApp(
        router: router2,
        locale: const Locale('en'),
        env: (now: eveningNow, features: FeatureSettings.defaults),
        overrides: [
          topEventProvider.overrideWithValue(
            const TopEvent(kind: TopEventKind.feast, titleAr: 'عيد', titleEn: 'Feast Day'),
          ),
        ],
      ));
      await tester.pumpAndSettle();
      final feastShared = await _captureClipboardCopy(tester, find.byKey(const Key('topEventShareButton')));

      expect(
        {
          'eventUsesJune3': eventShared.contains('3 Jun 2026'),
          'eventNotJune4': !eventShared.contains('4 Jun 2026'),
          'feastUsesJune4': feastShared.contains('4 Jun 2026'),
        },
        {'eventUsesJune3': true, 'eventNotJune4': true, 'feastUsesJune4': true},
      );
    });
  });
}
