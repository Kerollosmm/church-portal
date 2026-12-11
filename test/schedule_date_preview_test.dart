// ADR-142: the admin date preview draws one Cairo day exactly as a visitor
// would see it at a simulated moment — running/next service, parallel halls,
// the announced season badge, effective FeatureSettings and suppressed masses.
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/time_format.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime cairo(int y, int m, int d, [int h = 0, int min = 0]) => CairoTime.at(y, m, d, h * 60 + min);

void main() {
  setUpAll(CairoTime.ensureInitialized);
  registerAdminStrings();

  group('ScheduleDatePreviewSheet simulated time', _registerSimulatedTimeGroup);
}

const _regular = Liturgy(
  id: 'regular-sun',
  type: 'mass',
  nameAr: 'القداس الأسبوعي',
  nameEn: 'Weekly liturgy',
  weekday: 7,
  start: '07:00',
  end: '09:00',
);

final _revivalSeason = Season(
  id: 'revival',
  key: 'revival_maximus',
  nameAr: 'نهضة القديسين',
  nameEn: 'Saints revival',
  startsAt: DateTime.utc(2027, 4, 1),
  endsAt: DateTime.utc(2027, 5, 31),
  replacesRegular: false,
);

const _revivalMain = Liturgy(
  id: 'revival-main',
  type: 'vespers',
  nameAr: 'نهضة مسائية',
  nameEn: 'Evening revival',
  weekday: 7,
  start: '18:00',
  end: '20:00',
  seasonKey: 'revival_maximus',
  program: ProgramInfo(venue: 'main'),
);

const _revivalLower = Liturgy(
  id: 'revival-lower',
  type: 'vespers',
  nameAr: 'نهضة القاعة',
  nameEn: 'Lower-hall revival',
  weekday: 7,
  start: '18:00',
  end: '20:00',
  seasonKey: 'revival_maximus',
  order: 1,
  program: ProgramInfo(venue: 'lower'),
);

Finder _keyStartingWith(String prefix) => find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith(prefix),
      description: 'widget key starting with "$prefix"',
    );

Widget _wrap(
  Widget child, {
  Locale locale = const Locale('ar'),
  double textScale = 1.0,
}) =>
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: MediaQuery(
            data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child,
          ),
        ),
      ),
    );

void _registerSimulatedTimeGroup() {
  testWidgets('advancing to the revival swaps the running service and its parallel hall', _testRevivalSwap);
  testWidgets('an overnight vigil begun the day before still runs after midnight', _testOvernightVigil);
  testWidgets('suppressed regular masses stay inside a collapsed ExpansionTile', _testCollapsedSuppressed);
  testWidgets('the unannounced badge is judged at the simulated moment, not at real now', _testUnannouncedAtSimInstant);
  testWidgets('effective feature pills follow a staged preset inside its window', _testStagedFeaturePills);
  testWidgets('a next service on a future Cairo day shows its formatted date (#289)', _testFutureDayNextDate);
  testWidgets('lays out without overflow at 320/400/1400 px RTL & LTR, including 200% text', _testResponsiveWidths);
}

Future<void> _testRevivalSwap(WidgetTester tester) async {
  const regular = _regular;
  final revivalSeason = _revivalSeason;
  const revivalMain = _revivalMain;
  const revivalLower = _revivalLower;
  final wrap = _wrap;
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(
        ScheduleDatePreviewSheet(
          liturgies: const [regular, revivalMain, revivalLower],
          seasons: [revivalSeason],
          initialDate: DateTime(2027, 4, 25),
          now: cairo(2027, 4, 25, 8, 0),
        ),
      ));
      await tester.pumpAndSettle();

      // Morning: the weekly mass runs, the revival is next with the lower hall.
      expect(
        find.descendant(of: find.byKey(const Key('preview-now')), matching: find.text('القداس الأسبوعي')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('preview-next-revival-main')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('preview-next-revival-main')),
          matching: find.textContaining('القاعة السفلية'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('preview-quick-1800')));
      await tester.pumpAndSettle();

      // Evening: the revival now runs, and its lower hall runs beside it.
      expect(
        find.descendant(of: find.byKey(const Key('preview-now')), matching: find.text('نهضة مسائية')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const Key('preview-now')), matching: find.textContaining('القاعة السفلية')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const Key('preview-now')), matching: find.text('القداس الأسبوعي')),
        findsNothing,
      );
    }

Future<void> _testOvernightVigil(WidgetTester tester) async {
  final keyStartingWith = _keyStartingWith;
  final wrap = _wrap;
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pascha = Season(
        id: 'pascha',
        key: 'pascha',
        nameAr: 'عيد القيامة',
        nameEn: 'Pascha',
        startsAt: DateTime.utc(2027, 5, 1),
        endsAt: DateTime.utc(2027, 6, 1),
        replacesRegular: false,
      );
      final vigil = Liturgy(
        id: 'vigil',
        type: 'mass',
        nameAr: 'قداس العيد',
        nameEn: 'Pascha vigil',
        date: DateTime(2027, 5, 1),
        start: '22:30',
        end: '03:30',
        seasonKey: 'pascha',
        program: const ProgramInfo(venue: 'main'),
      );

      await tester.pumpWidget(wrap(
        ScheduleDatePreviewSheet(
          liturgies: [vigil],
          seasons: [pascha],
          initialDate: DateTime(2027, 5, 2),
          now: cairo(2027, 5, 2, 0, 30),
        ),
      ));
      await tester.pumpAndSettle();

      expect(keyStartingWith('preview-hit-vigil-'), findsOneWidget);
      expect(find.textContaining('بدأ أمس'), findsWidgets);
      expect(
        find.descendant(of: find.byKey(const Key('preview-now')), matching: find.text('قداس العيد')),
        findsOneWidget,
      );
    }

Future<void> _testCollapsedSuppressed(WidgetTester tester) async {
  final wrap = _wrap;
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final lent = Season(
        id: 'lent',
        key: 'great_lent',
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 3, 20),
        replacesRegular: true,
      );
      const lentMass = Liturgy(
        id: 'lent-mass',
        type: 'mass',
        nameAr: 'قداس الصوم',
        nameEn: 'Lent liturgy',
        weekday: 5,
        start: '08:00',
        end: '10:00',
        seasonKey: 'great_lent',
      );
      const regularFriday = Liturgy(
        id: 'regular-fri',
        type: 'mass',
        nameAr: 'قداس الجمعة',
        nameEn: 'Friday liturgy',
        weekday: 5,
        start: '07:00',
        end: '09:00',
      );

      await tester.pumpWidget(wrap(
        ScheduleDatePreviewSheet(
          liturgies: const [regularFriday, lentMass],
          seasons: [lent],
          initialDate: DateTime(2027, 3, 12),
          now: cairo(2027, 3, 12, 7, 0),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('preview-suppressed-regular')), findsOneWidget);
      expect(find.text('قداس الجمعة'), findsNothing);
      expect(find.text('قداس الصوم'), findsWidgets);

      await tester.tap(find.byKey(const Key('preview-suppressed-regular')));
      await tester.pumpAndSettle();

      expect(find.text('قداس الجمعة'), findsOneWidget);
    }

Future<void> _testUnannouncedAtSimInstant(WidgetTester tester) async {
  final wrap = _wrap;
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final nativity = Season(
        id: 'nat',
        key: 'nativity',
        nameAr: 'عيد الميلاد',
        nameEn: 'Nativity',
        startsAt: cairo(2027, 1, 6, 18, 0),
        endsAt: cairo(2027, 1, 7, 23, 59),
        announceUpcoming: false,
      );
      final feast = Liturgy(
        id: 'nat-mass',
        type: 'mass',
        nameAr: 'قداس العيد',
        nameEn: 'Nativity liturgy',
        date: DateTime(2027, 1, 6),
        start: '20:00',
        end: '23:00',
        seasonKey: 'nativity',
      );

      await tester.pumpWidget(wrap(
        ScheduleDatePreviewSheet(
          liturgies: [feast],
          seasons: [nativity],
          initialDate: DateTime(2027, 1, 6),
          now: cairo(2027, 1, 6, 8, 0),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('preview-season-nat')), findsOneWidget);
      expect(find.byKey(const ValueKey('preview-unannounced-nat')), findsOneWidget);

      await tester.tap(find.byKey(const Key('preview-quick-1800')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('preview-season-nat')), findsOneWidget);
      expect(find.byKey(const ValueKey('preview-unannounced-nat')), findsNothing);
    }

Future<void> _testStagedFeaturePills(WidgetTester tester) async {
  const regular = _regular;
  final wrap = _wrap;
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final staged = SeasonPreset(
        seasonId: 'holy-week',
        seasonKey: 'holy_week',
        startsAt: cairo(2027, 4, 20, 18, 0),
        endsAt: cairo(2027, 4, 21),
        options: const [PresetOption.hideMeetings, PresetOption.heroMotionOff, PresetOption.theme],
        isStaged: true,
      );

      await tester.pumpWidget(wrap(
        ScheduleDatePreviewSheet(
          liturgies: const [regular],
          seasons: const [],
          features: FeatureSettings(seasonPreset: staged),
          initialDate: DateTime(2027, 4, 20),
          now: cairo(2027, 4, 20, 8, 0),
        ),
      ));
      await tester.pumpAndSettle();

      // Outside the staged window the stored switches are untouched.
      expect(find.byKey(const Key('preview-feature-theme')), findsNothing);
      expect(find.byKey(const Key('preview-feature-meetings-off')), findsNothing);
      expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsNothing);

      await tester.tap(find.byKey(const Key('preview-quick-1800')));
      await tester.pumpAndSettle();

      // Inside it, the season's theme and its switch-offs are in effect.
      expect(find.byKey(const Key('preview-feature-theme')), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-meetings-off')), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsOneWidget);
    }

Future<void> _testResponsiveWidths(WidgetTester tester) async {
  const regular = _regular;
  final revivalSeason = _revivalSeason;
  const revivalMain = _revivalMain;
  const revivalLower = _revivalLower;
  final wrap = _wrap;
      final lent = Season(
        id: 'lent',
        key: 'great_lent',
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 4, 30),
        replacesRegular: true,
      );
      const lentMass = Liturgy(
        id: 'lent-mass',
        type: 'mass',
        nameAr: 'قداس الصوم',
        nameEn: 'Lent liturgy',
        weekday: 7,
        start: '08:00',
        end: '10:00',
        seasonKey: 'great_lent',
      );

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          for (final scale in const [1.0, 2.0]) {
            tester.view.physicalSize = Size(width, 2000);
            tester.view.devicePixelRatio = 1;

            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpWidget(wrap(
              ScheduleDatePreviewSheet(
                key: ValueKey('preview-$width-${locale.languageCode}-$scale'),
                liturgies: const [regular, lentMass, revivalMain, revivalLower],
                seasons: [lent, revivalSeason],
                initialDate: DateTime(2027, 4, 25),
                now: cairo(2027, 4, 25, 8, 0),
              ),
              locale: locale,
              textScale: scale,
            ));
            await tester.pumpAndSettle();

            expect(find.textContaining('18:00'), findsWidgets);
            expect(
              tester.takeException(),
              isNull,
              reason: 'w=$width locale=${locale.languageCode} scale=$scale',
            );
          }
        }
      }
      tester.view.reset();
}

Future<void> _testFutureDayNextDate(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  // Saturday 2027-04-24: the weekly Sunday liturgy is tomorrow (#289).
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      liturgies: const [_regular],
      seasons: const [],
      initialDate: DateTime(2027, 4, 24),
      now: cairo(2027, 4, 24, 8, 0),
    ),
  ));
  await tester.pumpAndSettle();

  final nextSection = find.byKey(const ValueKey('preview-next-regular-sun'));
  expect(nextSection, findsOneWidget);
  expect(
    find.descendant(of: nextSection, matching: find.byKey(const Key('preview-next-date'))),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: nextSection,
      matching: find.textContaining(formatDate(cairo(2027, 4, 25, 7), arabic: true)),
    ),
    findsOneWidget,
  );

  // Same-day «التالي» (Sunday before the liturgy) renders exactly as before.
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      key: const ValueKey('preview-same-day'),
      liturgies: const [_regular],
      seasons: const [],
      initialDate: DateTime(2027, 4, 25),
      now: cairo(2027, 4, 25, 6, 0),
    ),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('preview-next-regular-sun')), findsOneWidget);
  expect(find.byKey(const Key('preview-next-date')), findsNothing);
}
