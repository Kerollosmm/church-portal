import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/time_format.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:church_portal/ui/admin/season_behavior_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime _cairo(int month, int day, [String hhmm = '00:00']) {
  final parts = hhmm.split(':');
  final minutes = int.parse(parts[0]) * 60 + int.parse(parts[1]);
  return CairoTime.at(2027, month, day, minutes);
}

Season _season(String id, tz.TZDateTime? startsAt, tz.TZDateTime? endsAt) => Season(
      id: id,
      key: 'holy_week',
      nameAr: 'أسبوع الآلام ٢٠٢٧',
      nameEn: 'Holy Week 2027',
      startsAt: startsAt,
      endsAt: endsAt,
      active: false,
    );

Widget _wrap(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(body: child),
    );

const _allOverridesRequest = PresetRequest(
  options: {
    PresetOption.theme,
    PresetOption.heroMotionOff,
    PresetOption.hideMeetings,
    PresetOption.weddingOff,
    PresetOption.live,
  },
  liveUrl: 'https://youtu.be/holy-week-live',
);

class _PreviewSpec {
  const _PreviewSpec({
    required this.draft,
    required this.now,
    this.linkedServices = const [],
    this.locale = const Locale('ar'),
  });

  final Season draft;
  final tz.TZDateTime now;
  final List<AdminDoc> linkedServices;
  final Locale locale;
}

Future<void> _openSeasonPreview(WidgetTester tester, _PreviewSpec spec) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(_wrap(
    Builder(
      builder: (ctx) => Center(
        child: ElevatedButton(
          key: const Key('open-season-preview'),
          onPressed: () => showSeasonWorkspacePreview(
            ctx,
            draftSeason: spec.draft,
            existingSeasons: const [],
            linkedServices: spec.linkedServices,
            features: const FeatureSettings(today: TodaySettings(liveEnabled: true)),
            request: _allOverridesRequest,
            now: spec.now,
          ),
          child: const Text('Open'),
        ),
      ),
    ),
    locale: spec.locale,
  ));

  await tester.tap(find.byKey(const Key('open-season-preview')));
  await tester.pumpAndSettle();
}

tz.TZDateTime _cairoUtc(String isoUtc) => CairoTime.fromInstant(DateTime.parse(isoUtc));

void _expectInitialArabicClockAndOverrides(
  WidgetTester tester,
  DateTime expectedInstant,
  String hhmm,
) {
  final sheet = tester.widget<ScheduleDatePreviewSheet>(find.byType(ScheduleDatePreviewSheet));
  expect(sheet.initialInstant, expectedInstant);
  expect(
    find.descendant(
      of: find.byKey(const Key('preview-pick-time')),
      matching: find.textContaining(formatTimeArabic(hhmm)),
    ),
    findsOneWidget,
  );
  expect(find.byKey(const Key('preview-feature-theme')), findsOneWidget);
  expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsOneWidget);
  expect(find.byKey(const Key('preview-feature-meetings-off')), findsOneWidget);
  expect(find.byKey(const Key('preview-feature-wedding-off')), findsOneWidget);
  expect(find.byKey(const Key('preview-summary-live-active')), findsOneWidget);
}

void _registerInitialInstantTests() {
  group('initialSeasonPreviewInstant', () {
    final cases = <({
      String description,
      Season season,
      tz.TZDateTime now,
      tz.TZDateTime expected,
    })>[
      (
        description: 'clamps morning preview of an evening-start season to startsAt Cairo clock',
        season: _season('hw-2027', _cairo(4, 25, '18:00'), _cairo(5, 1, '23:59')),
        now: _cairo(4, 25, '10:00'),
        expected: _cairo(4, 25, '18:00'),
      ),
      (
        description: 'clamps post-end preview of a same-day season back inside [startsAt, endsAt)',
        season: _season('same-day', _cairo(4, 25, '08:00'), _cairo(4, 25, '12:00')),
        now: _cairo(4, 25, '16:00'),
        expected: _cairo(4, 25, '08:00'),
      ),
      (
        description: 'keeps cairoNow date and clock when season is currently running',
        season: _season('running', _cairo(4, 25, '18:00'), _cairo(5, 1, '23:59')),
        now: _cairo(4, 27, '10:35'),
        expected: _cairo(4, 27, '10:35'),
      ),
      (
        description: 'rounds up non-zero seconds on startsAt to guarantee simInstant >= startsAt',
        season: _season(
          'sub-min',
          _cairo(4, 25, '18:00').add(const Duration(seconds: 30)),
          _cairo(5, 1, '23:59'),
        ),
        now: _cairo(4, 25, '10:00'),
        expected: _cairo(4, 25, '18:01'),
      ),
      (
        description: 'steps back one minute when startsAt is null and now is at or after endsAt',
        season: _season('open-start', null, _cairo(4, 25, '12:00')),
        now: _cairo(4, 25, '16:00'),
        expected: _cairo(4, 25, '11:59'),
      ),
      (
        description: 'handles degenerate empty window without throwing',
        season: _season('empty-window', _cairo(4, 25, '18:00'), _cairo(4, 25, '18:00')),
        now: _cairo(4, 25, '10:00'),
        expected: _cairo(4, 25, '18:00'),
      ),
      (
        description: 'preserves first Cairo DST fall-back occurrence when rounding startsAt',
        season: _season('dst-first-start', _cairoUtc('2027-10-28T20:15:00Z'), _cairoUtc('2027-10-28T20:45:00Z')),
        now: _cairoUtc('2027-10-28T18:00:00Z'),
        expected: _cairoUtc('2027-10-28T20:15:00Z'),
      ),
      (
        description: 'preserves first Cairo DST fall-back occurrence when now is inside window',
        season: _season('dst-first-now', _cairoUtc('2027-10-28T20:15:00Z'), _cairoUtc('2027-10-28T20:45:00Z')),
        now: _cairoUtc('2027-10-28T20:30:45Z'),
        expected: _cairoUtc('2027-10-28T20:30:00Z'),
      ),
      (
        description: 'preserves first Cairo DST fall-back occurrence when stepping back from endsAt',
        season: _season('dst-first-end', null, _cairoUtc('2027-10-28T20:45:00Z')),
        now: _cairoUtc('2027-10-28T21:15:00Z'),
        expected: _cairoUtc('2027-10-28T20:44:00Z'),
      ),
    ];

    for (final c in cases) {
      test(c.description, () {
        final instant = initialSeasonPreviewInstant(c.season, c.now);
        expect(instant, c.expected);
        final start = c.season.startsAt;
        final end = c.season.endsAt;
        if (start != null && end != null && start.isBefore(end)) {
          expect(!instant.isBefore(start) && instant.isBefore(end), isTrue);
        }
      });
    }
  });
}

void _registerPreviewSheetTests() {
  group('showSeasonWorkspacePreview first-frame clock & overrides', () {
    testWidgets('evening-start season previewed at 10:00 Cairo starts at 18:00 with all staged overrides on first frame', (tester) async {
      await _openSeasonPreview(
        tester,
        _PreviewSpec(
          draft: _season('hw-evening', _cairo(4, 25, '18:00'), _cairo(5, 1, '23:59')),
          now: _cairo(4, 25, '10:00'),
          linkedServices: const [
            AdminDoc('vespers-1', {
              'nameAr': 'بصخة مسائية',
              'nameEn': 'Evening Pascha',
              'seasonKey': 'holy_week',
              'weekday': 7,
              'start': '18:00',
              'end': '20:30',
            }),
          ],
        ),
      );
      _expectInitialArabicClockAndOverrides(tester, _cairo(4, 25, '18:00'), '18:00');
    });

    testWidgets('same-day season [08:00, 12:00) previewed at 16:00 Cairo clamps inside window and shows active overrides on first frame', (tester) async {
      await _openSeasonPreview(
        tester,
        _PreviewSpec(
          draft: _season('same-day-feast', _cairo(4, 25, '08:00'), _cairo(4, 25, '12:00')),
          now: _cairo(4, 25, '16:00'),
        ),
      );
      _expectInitialArabicClockAndOverrides(tester, _cairo(4, 25, '08:00'), '08:00');
    });

    testWidgets('season inside first Cairo DST fall-back occurrence preserves occurrence and shows active overrides on first frame', (tester) async {
      final dstStart = _cairoUtc('2027-10-28T20:15:00Z');
      final dstEnd = _cairoUtc('2027-10-28T20:45:00Z');
      await _openSeasonPreview(
        tester,
        _PreviewSpec(
          draft: _season('dst-fallback', dstStart, dstEnd),
          now: _cairoUtc('2027-10-28T18:00:00Z'),
        ),
      );
      _expectInitialArabicClockAndOverrides(tester, dstStart, '23:15');
    });

    testWidgets('currently running season opens at cairoNow date and clock for live visitor parity', (tester) async {
      await _openSeasonPreview(
        tester,
        _PreviewSpec(
          draft: _season('running-hw', _cairo(4, 25, '18:00'), _cairo(5, 1, '23:59')),
          now: _cairo(4, 27, '11:15'),
          locale: const Locale('en'),
        ),
      );

      final dateBtn = find.byKey(const Key('preview-pick-date'));
      final timeBtn = find.byKey(const Key('preview-pick-time'));
      expect(find.descendant(of: dateBtn, matching: find.textContaining(formatDate(_cairo(4, 27), arabic: false))), findsOneWidget);
      expect(find.descendant(of: timeBtn, matching: find.textContaining(formatTimeLatin('11:15'))), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-theme')), findsOneWidget);
    });

    testWidgets('standalone ScheduleDatePreviewSheet without initialInstant continues starting at cairoNow', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
        ScheduleDatePreviewSheet(
          liturgies: const [],
          seasons: const [],
          now: _cairo(4, 25, '10:20'),
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const Key('preview-pick-time')),
          matching: find.textContaining(formatTimeLatin('10:20')),
        ),
        findsOneWidget,
      );
    });
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  registerAdminStrings();
  _registerInitialInstantTests();
  _registerPreviewSheetTests();
}
