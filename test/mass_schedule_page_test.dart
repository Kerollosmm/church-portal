// ADR-142: the weekly and seasonal parallel-hall lines never name a service
// that is not held (a superseded regular mass) or lives in a disjoint season.
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);
  testWidgets('a regular mass superseded today is not named in another service\'s parallel line', _testWeeklySupersededExcluded);
  testWidgets('two non-overlapping seasons do not cross-pair undated weekly services', _testSeasonalDisjointExcluded);
}

Future<void> _pumpPage(
  WidgetTester tester, {
  required List<Liturgy> liturgies,
  required List<Season> seasons,
  required DateTime now,
}) async {
  tester.view.physicalSize = const Size(400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        liturgiesProvider.overrideWithValue(AsyncData(liturgies)),
        seasonsProvider.overrideWithValue(AsyncData(seasons)),
        nowProvider.overrideWithValue(AsyncData(now)),
        settingsProvider.overrideWithValue(
            const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A'))),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ],
      child: const MaterialApp(
        locale: Locale('en'),
        supportedLocales: [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: MassSchedulePage()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _parallelLines(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(find.textContaining('At the same time'))) text.data ?? '',
    ];

Future<void> _testWeeklySupersededExcluded(WidgetTester tester) async {
    final day = CairoTime.at(2027, 3, 12); // a Friday
    final weekday = day.weekday;
    final superseded = Liturgy(
      id: 'superseded-mass',
      type: 'mass',
      nameAr: 'قداس معتاد',
      nameEn: 'Regular Mass',
      weekday: weekday,
      start: '07:00',
      end: '09:00',
      program: const ProgramInfo(venue: 'main'),
    );
    final feast = Liturgy(
      id: 'feast-mass',
      type: 'mass',
      nameAr: 'قداس العيد',
      nameEn: 'Feast Mass',
      weekday: weekday,
      start: '07:00',
      end: '09:00',
      replacesDay: true,
      program: const ProgramInfo(venue: 'services'),
    );
    final revivalService = Liturgy(
      id: 'revival-service',
      type: 'vespers',
      nameAr: 'نهضة',
      nameEn: 'Revival',
      weekday: weekday,
      start: '07:00',
      end: '09:00',
      seasonKey: 'revival',
      program: const ProgramInfo(venue: 'lower'),
    );
    final revival = Season(
      id: 'revival',
      key: 'revival',
      nameAr: 'نهضة',
      nameEn: 'Revival season',
      startsAt: DateTime.utc(2027, 3, 10),
      endsAt: DateTime.utc(2027, 3, 20),
      replacesRegular: false,
    );

    await _pumpPage(
      tester,
      liturgies: [superseded, feast, revivalService],
      seasons: [revival],
      now: CairoTime.at(2027, 3, 12, 7 * 60 + 30),
    );

    // The superseded mass is still listed, marked «Not held today»…
    expect(find.text('Regular Mass'), findsOneWidget);
    expect(find.byKey(const Key('notHeldToday')), findsOneWidget);
    // …and the two services that ARE held still name each other.
    expect(_parallelLines(tester), isNotEmpty);
    // …but the superseded mass is never named as a parallel hall.
    expect(_parallelLines(tester).every((line) => !line.contains('Main church')), isTrue,
        reason: 'a service not held today leaked into a parallel-hall line: ${_parallelLines(tester)}');
  }

Future<void> _testSeasonalDisjointExcluded(WidgetTester tester) async {
    final lent = Season(
      id: 'lent',
      key: 'lent',
      nameAr: 'الصوم الكبير',
      nameEn: 'Great Lent',
      startsAt: DateTime.utc(2027, 3, 1),
      endsAt: DateTime.utc(2027, 3, 20),
      replacesRegular: false,
    );
    final apostles = Season(
      id: 'apostles',
      key: 'apostles',
      nameAr: 'صوم الرسل',
      nameEn: "Apostles' Fast",
      startsAt: DateTime.utc(2027, 6, 1),
      endsAt: DateTime.utc(2027, 7, 10),
      replacesRegular: false,
    );
    final lentService = Liturgy(
      id: 'lent-fri',
      type: 'mass',
      nameAr: 'قداس الصوم',
      nameEn: 'Lent Mass',
      weekday: 5,
      start: '19:00',
      end: '21:00',
      seasonKey: 'lent',
      program: const ProgramInfo(venue: 'main'),
    );
    final apostlesService = Liturgy(
      id: 'apostles-fri',
      type: 'mass',
      nameAr: 'قداس الرسل',
      nameEn: 'Apostles Mass',
      weekday: 5,
      start: '19:00',
      end: '21:00',
      seasonKey: 'apostles',
      program: const ProgramInfo(venue: 'lower'),
    );

    await _pumpPage(
      tester,
      liturgies: [lentService, apostlesService],
      seasons: [lent, apostles],
      now: CairoTime.at(2027, 3, 12, 12),
    );

    await tester.tap(find.byKey(const Key('scheduleModeSeasons')));
    await tester.pumpAndSettle();

    expect(find.text('Great Lent'), findsAtLeastNWidgets(1));
    expect(find.text("Apostles' Fast"), findsAtLeastNWidgets(1));
    expect(find.text('Lent Mass'), findsAtLeastNWidgets(1));
    expect(find.text('Apostles Mass'), findsAtLeastNWidgets(1));
    expect(_parallelLines(tester), isEmpty,
        reason: 'disjoint seasons cross-paired their weekly services: ${_parallelLines(tester)}');
  }
