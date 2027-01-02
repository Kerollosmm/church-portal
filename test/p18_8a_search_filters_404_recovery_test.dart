import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/not_found_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  _registerDomainSearchTests();
  _registerSearchFilterAndSyncTests();
  _registerSearchFilterResetTests();
  _registerSearchSuggestionAndDeepLinkTests();
  _registerNotFoundAndBackNavTests();
}

SiteSearchInput _labelFixtureInput() => const SiteSearchInput(
      liturgies: [
        Liturgy(id: 'l-vesp', type: 'vespers', nameAr: 'خدمة المساء', nameEn: 'Evening service', weekday: 6, start: '19:00', end: '20:30'),
      ],
      meetings: [
        Meeting(id: 'm-uni', stage: 'university', nameAr: 'اجتماع النور', nameEn: 'Light meeting', weekday: 5, start: '19:00'),
      ],
      activities: [
        Activity(id: 'a-scout', category: 'scouts', titleAr: 'فريق البراعم', titleEn: 'Buds team'),
      ],
      facilities: [
        Facility(id: 'f-nurs', type: 'nursery', nameAr: 'بيت الملائكة', nameEn: 'Angels house'),
      ],
    );

void _registerDomainSearchTests() {
  group('P18-8a domain search indexing & snippets', () {
    test('043bc3b6: indexes Arabic and English labels for liturgy type, meeting stage, activity category, and facility type',
        () {
      final index = SearchIndex(_labelFixtureInput());
      expect({
        'vespers': index.query('صلاة عشية').expand((g) => g.items).map((e) => e.id).toList(),
        'university': index.query('جامعة').expand((g) => g.items).map((e) => e.id).toList(),
        'scouts': index.query('كشافة').expand((g) => g.items).map((e) => e.id).toList(),
        'nursery': index.query('حضانة').expand((g) => g.items).map((e) => e.id).toList(),
      }, {
        'vespers': ['l-vesp'],
        'university': ['m-uni'],
        'scouts': ['a-scout'],
        'nursery': ['f-nurs'],
      });
    });

    test('d4fefa89 & aba2de8d: excludes superseded sample templates and out-of-window seasonal dates, indexes announced Seasons, and emits season=0 for dated regular liturgies',
        () {
      final index = SearchIndex(_seasonalFixtureInput());
      final paschaIds = index.query('بصخة').expand((g) => g.items).map((e) => e.id).toList();
      final speakerHits = index.query('الأنبا إرميا').expand((g) => g.items).toList();
      final datedHit = index.query('عشية عيد خاص').expand((g) => g.items).single;

      expect({
        'paschaIds': paschaIds,
        'speakerIds': speakerHits.map((e) => e.id).toList(),
        'speakerRoute': speakerHits.single.route,
        'datedRoute': datedHit.route,
      }, {
        'paschaIds': ['hw-real'],
        'speakerIds': ['season-hw'],
        'speakerRoute': '/mass-schedule?season=1',
        'datedRoute': '/mass-schedule?season=0&highlight=reg-dated',
      });
    });

    test('1aad692e: _excerptFor centers snippet on normalized Arabic match with diacritics and alef/teh marbuta variants',
        () {
      const longBio =
          'مقدمة طويلة جدًا عن تاريخ الخدمة في الكنيسة منذ تأسيسها وتنظيم الأنشطة الروحية المختلفة عبر السنوات، '
          'ثم تأسّست مَدْرَسَة الألحان القبطيّة الأصيلة لتعليم الأطفال والشباب التسبيح.';
      final input = const SiteSearchInput(
        activities: [
          Activity(id: 'a-hymns', category: 'hymns', titleAr: 'فصل التسبيح', titleEn: 'Hymns class', descAr: longBio),
        ],
      );
      final hit = searchSite('مدرسه الالحان', input).expand((g) => g.items).single;
      expect({
        'startsWithEllipsis': hit.matchSnippetAr.contains('…'),
        'containsOriginalMatch': hit.matchSnippetAr.contains('مَدْرَسَة'),
      }, {
        'startsWithEllipsis': true,
        'containsOriginalMatch': true,
      });
    });
  });
}

SiteSearchInput _seasonalFixtureInput() => SiteSearchInput(
      now: DateTime.utc(2026, 4, 7, 10, 0),
      seasons: [
        Season(
          id: 'hw',
          key: 'holy_week',
          nameAr: 'أسبوع الآلام المقدس',
          nameEn: 'Holy Week',
          startsAt: DateTime.utc(2026, 4, 5),
          endsAt: DateTime.utc(2026, 4, 13),
          active: true,
          replacesRegular: true,
          program: const ProgramInfo(speakerAr: 'الأنبا إرميا', speakerEn: 'Anba Ermia'),
        ),
      ],
      liturgies: [
        const Liturgy(
          id: 'hw-sample',
          type: 'vespers',
          nameAr: 'بصخة نموذجية مكررة',
          nameEn: 'Sample Pascha',
          seasonKey: 'holy_week',
          weekday: 2,
          start: '18:00',
          end: '20:00',
          sample: true,
        ),
        Liturgy(
          id: 'hw-real',
          type: 'vespers',
          nameAr: 'بصخة الثلاثاء الفعلية',
          nameEn: 'Real Tuesday Pascha',
          seasonKey: 'holy_week',
          date: DateTime.utc(2026, 4, 7),
          start: '18:00',
          end: '20:00',
        ),
        Liturgy(
          id: 'hw-out-of-window',
          type: 'vespers',
          nameAr: 'بصخة خارج الموعد',
          nameEn: 'Out of window Pascha',
          seasonKey: 'holy_week',
          date: DateTime.utc(2026, 4, 25),
          start: '18:00',
          end: '20:00',
        ),
        Liturgy(
          id: 'reg-dated',
          type: 'vespers',
          nameAr: 'عشية عيد خاص',
          nameEn: 'Special Feast Vespers',
          date: DateTime.utc(2026, 4, 8),
          start: '19:00',
          end: '20:30',
        ),
      ],
    );

void _registerSearchFilterAndSyncTests() {
  group('P18-8a SearchPage filters & URL sync', () {
    testWidgets('043bc3b6 & 07dec472: group ChoiceChip filters filter results, reset on query change, and meet 48dp target',
        (tester) async {
      await _pumpApp(tester, initialRoute: '/search?q=الشباب', locale: const Locale('ar'));

      final filterBar = find.byKey(const Key('site-search-group-filters'));
      expect(filterBar, findsOneWidget);
      final allChipSize = tester.getSize(find.byKey(const Key('search-filter-all')));
      expect(allChipSize.height, greaterThanOrEqualTo(48));

      await tester.tap(find.byKey(const ValueKey('search-filter-meeting')));
      await tester.pump();
      expect({
        'meetingGroup': find.byKey(const ValueKey('search-group-meeting')).evaluate().length,
        'liturgyGroup': find.byKey(const ValueKey('search-group-liturgy')).evaluate().length,
      }, {
        'meetingGroup': 1,
        'liturgyGroup': 0,
      });

      await tester.enterText(find.byKey(const Key('site-search-field')), 'قداس');
      await tester.pump(const Duration(milliseconds: 300));
      await _pumpFrames(tester, count: 6);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('search-group-liturgy')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const ValueKey('search-group-liturgy')), findsOneWidget);
    });

    testWidgets('07dec472 & 1aad692e: autofocus is false for non-empty initialQuery, PageBody dismisses keyboard on drag, and trailing space is preserved across 250ms URL sync',
        (tester) async {
      await _pumpApp(tester, initialRoute: '/search?q=قداس', locale: const Locale('ar'));
      final prefilledField = tester.widget<TextField>(find.byKey(const Key('site-search-field')));
      final scrollView = tester.widget<CustomScrollView>(find.byType(CustomScrollView).first);
      expect({
        'autofocusWhenPrefilled': prefilledField.autofocus,
        'keyboardDismiss': scrollView.keyboardDismissBehavior,
      }, {
        'autofocusWhenPrefilled': false,
        'keyboardDismiss': ScrollViewKeyboardDismissBehavior.onDrag,
      });

      await tester.enterText(find.byKey(const Key('site-search-field')), 'قداس ');
      await tester.pump(const Duration(milliseconds: 300));
      await _pumpFrames(tester, count: 6);
      expect(prefilledField.controller!.text, 'قداس ');
    });
  });
}

void _registerSearchFilterResetTests() {
  group('P18-8a SearchPage filter persistence', () {
    testWidgets('clears stored filter when its group disappears so returning results stay unfiltered', (tester) async {
      final meetingsCtrl = StreamController<List<Meeting>>.broadcast();
      addTearDown(meetingsCtrl.close);
      final container = _buildContainer(meetingsStream: meetingsCtrl.stream);
      await _pumpRouter(tester, container, const Locale('ar'), '/search?q=الشباب');
      meetingsCtrl.add(const [_youthMeeting]);
      await _pumpFrames(tester, count: 6);

      await tester.tap(find.byKey(const ValueKey('search-filter-meeting')));
      await tester.pump();
      final filteredLiturgy = find.byKey(const ValueKey('search-group-liturgy')).evaluate().length;

      meetingsCtrl.add(const []);
      await _pumpFrames(tester, count: 6);
      final afterRemovalLiturgy = find.byKey(const ValueKey('search-group-liturgy')).evaluate().length;

      meetingsCtrl.add(const [_youthMeeting]);
      await _pumpFrames(tester, count: 6);
      final afterReturnLiturgy = find.byKey(const ValueKey('search-group-liturgy')).evaluate().length;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('search-group-meeting')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect({
        'filteredLiturgy': filteredLiturgy,
        'afterRemovalLiturgy': afterRemovalLiturgy,
        'afterReturnLiturgy': afterReturnLiturgy,
        'afterReturnMeeting': find.byKey(const ValueKey('search-group-meeting')).evaluate().length,
      }, {
        'filteredLiturgy': 0,
        'afterRemovalLiturgy': 1,
        'afterReturnLiturgy': 1,
        'afterReturnMeeting': 1,
      });
    });
  });
}

void _registerSearchSuggestionAndDeepLinkTests() {
  group('P18-8a SearchPage suggestions & season=0 deep link', () {
    testWidgets('043bc3b6: idle quick-search chips respect FeatureSettings and trigger search on tap', (tester) async {
      final features = FeatureSettings.defaults.copyWith(
        sections: {...FeatureSettings.defaults.sections, Sections.activities: false},
      );
      await _pumpApp(tester, initialRoute: '/search', features: features, locale: const Locale('en'));

      expect({
        'autofocusWhenIdle': tester.widget<TextField>(find.byKey(const Key('site-search-field'))).autofocus,
        'massSuggestion': find.byKey(const ValueKey('search-suggestion-mass')).evaluate().length,
        'choirDisabled': find.byKey(const ValueKey('search-suggestion-choir')).evaluate().length,
      }, {
        'autofocusWhenIdle': false,
        'massSuggestion': 1,
        'choirDisabled': 0,
      });

      await tester.tap(find.byKey(const ValueKey('search-suggestion-mass')));
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('site-search-total-count')), findsOneWidget);
    });

    testWidgets('aba2de8d: tapping dated regular liturgy opens /mass-schedule?season=0 in regular mode even during active replacing season',
        (tester) async {
      final harness = await _pumpApp(
        tester,
        locale: const Locale('en'),
        initialRoute: '/search?q=ZZSpecialVespers&lang=en',
        now: DateTime.utc(2026, 4, 7, 10, 0),
      );
      final hit = find.byKey(const ValueKey('search-hit-liturgy-lit-special-vespers'));
      expect(hit, findsOneWidget);
      await tester.tap(hit);
      await _pumpFrames(tester, count: 16);

      final uri = harness.router.routerDelegate.currentConfiguration.uri;
      final modeToggle = tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle')));
      expect({
        'path': uri.path,
        'season': uri.queryParameters['season'],
        'highlight': uri.queryParameters['highlight'],
        'selectedMode': modeToggle.selected,
      }, {
        'path': '/mass-schedule',
        'season': '0',
        'highlight': 'lit-special-vespers',
        'selectedMode': const {false},
      });
    });
  });
}

void _registerNotFoundAndBackNavTests() {
  group('P18-8a 404 NotFoundPage recovery & preserved back navigation', () {
    testWidgets('017f87d5: NotFoundPage renders themed icon, explanation, Home/Search CTAs, and feature-gated shortcuts with 48dp targets',
        (tester) async {
      final features = FeatureSettings.defaults.copyWith(
        sections: {...FeatureSettings.defaults.sections, Sections.meetings: false},
      );
      await _pumpApp(tester, initialRoute: '/nonexistent-route', features: features, locale: const Locale('en'));

      final homeBtn = find.byKey(const Key('notFoundHomeButton'));
      final searchBtn = find.byKey(const Key('notFoundSearchButton'));
      expect({
        'hasDesc': find.byKey(const Key('notFoundDesc')).evaluate().length,
        'hasHome': homeBtn.evaluate().length,
        'hasSearch': searchBtn.evaluate().length,
        'hasScheduleShortcut': find.byKey(const ValueKey('notFoundShortcut-massSchedule')).evaluate().length,
        'educationHidden': find.byKey(const ValueKey('notFoundShortcut-education')).evaluate().length,
      }, {
        'hasDesc': 1,
        'hasHome': 1,
        'hasSearch': 1,
        'hasScheduleShortcut': 1,
        'educationHidden': 0,
      });
      expect(tester.getSize(homeBtn).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(searchBtn).height, greaterThanOrEqualTo(48));
    });

    testWidgets('017f87d5: navigating from /search?q=... to a 404 preserves back navigation to /search?q=...',
        (tester) async {
      final container = _buildContainer(isWeb: false);
      final harness = await _pumpRouter(tester, container, const Locale('ar'), '/search?q=الشباب');
      harness.router.go('/missing-page-404');
      await _pumpFrames(tester, count: 14);
      expect(find.byType(NotFoundPage), findsOneWidget);

      await tester.tap(find.byKey(const Key('backParent')));
      await _pumpFrames(tester, count: 14);
      final uri = harness.router.routerDelegate.currentConfiguration.uri;
      expect({'path': uri.path, 'q': uri.queryParameters['q']}, {'path': '/search', 'q': 'الشباب'});
    });

    testWidgets('017f87d5: tracks consecutive 404 routes and preserves prior shell history after returning from 404',
        (tester) async {
      final container = _buildContainer(isWeb: false);
      final harness = await _pumpRouter(tester, container, const Locale('ar'), '/about');
      for (final route in ['/contact', '/search?q=الشباب', '/missing-a', '/missing-b']) {
        harness.router.go(route);
        await _pumpFrames(tester, count: 16);
      }

      final backTrail = <String>[];
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.byKey(const Key('backParent')));
        await _pumpFrames(tester, count: 16);
        backTrail.add(Uri.decodeFull(harness.router.routerDelegate.currentConfiguration.uri.toString()));
      }
      expect(backTrail, ['/missing-a', '/search?q=الشباب', '/contact', '/about']);
    });
  });
}

Map<String, dynamic> _loadSeedRaw() =>
    jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;

Future<void> _pumpFrames(WidgetTester tester, {int count = 12}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _Harness {
  final ProviderContainer container;
  final GoRouter router;
  const _Harness(this.container, this.router);
}

ProviderContainer _buildContainer({
  Locale locale = const Locale('ar'),
  FeatureSettings features = FeatureSettings.defaults,
  bool isWeb = true,
  Stream<List<Meeting>>? meetingsStream,
  DateTime? now,
}) {
  final repo = _P18SearchRepo(SeedData(_loadSeedRaw()), features, meetingsStream: meetingsStream);
  return ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(repo),
    localeProvider.overrideWith(() => _FixedLocale(locale)),
    nowProvider.overrideWith((_) => Stream.value(now ?? DateTime.utc(2026, 3, 10, 10, 0))),
    isWebProvider.overrideWithValue(isWeb),
  ]);
}

Future<_Harness> _pumpApp(
  WidgetTester tester, {
  Locale locale = const Locale('ar'),
  String initialRoute = '/search',
  FeatureSettings features = FeatureSettings.defaults,
  DateTime? now,
}) =>
    _pumpRouter(tester, _buildContainer(locale: locale, features: features, now: now), locale, initialRoute);

Future<_Harness> _pumpRouter(
  WidgetTester tester,
  ProviderContainer container,
  Locale locale,
  String initialRoute,
) async {
  tester.view.physicalSize = const Size(400, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(container.dispose);
  final router = container.read(routerProvider);

  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      routerConfig: router,
    ),
  ));
  router.go(initialRoute);
  await _pumpFrames(tester, count: 16);
  return _Harness(container, router);
}

class _FixedLocale extends LocaleNotifier {
  final Locale locale;
  _FixedLocale(this.locale);
  @override
  Locale build() => locale;
}

const _youthMeeting = Meeting(
  id: 'm-youth',
  stage: 'youth',
  nameAr: 'اجتماع الشباب',
  nameEn: 'Youth Meeting',
  weekday: 5,
  start: '19:00',
  end: '21:00',
);

class _P18SearchRepo extends SeedRepository {
  final FeatureSettings _features;
  final Stream<List<Meeting>>? meetingsStream;
  _P18SearchRepo(super.seed, this._features, {this.meetingsStream});

  @override
  Stream<FeatureSettings> features() => Stream.value(_features);

  @override
  Stream<List<Season>> seasons() => Stream.value([
        Season(
          id: 'hw-1',
          key: 'holy_week',
          nameAr: 'أسبوع الآلام',
          nameEn: 'Holy Week',
          startsAt: DateTime.utc(2026, 4, 5),
          endsAt: DateTime.utc(2026, 4, 13),
          active: true,
          replacesRegular: true,
        ),
      ]);

  @override
  Stream<List<Liturgy>> liturgies() => Stream.value([
        const Liturgy(
          id: 'lit-youth',
          type: 'mass',
          nameAr: 'قداس الشباب الأسبوعي',
          nameEn: 'Weekly Youth Mass',
          weekday: 5,
          start: '08:00',
          end: '10:00',
        ),
        Liturgy(
          id: 'lit-special-vespers',
          type: 'vespers',
          nameAr: 'عشية عيد خاص',
          nameEn: 'ZZSpecialVespers Feast',
          date: DateTime.utc(2026, 4, 8),
          start: '19:00',
          end: '20:30',
        ),
      ]);

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      collection == 'meetings'
          ? (meetingsStream ?? Stream.value(const [_youthMeeting])) as Stream<List<T>>
          : super.watchCollection(collection, fromMap, sort: sort);
}
