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

tz.TZDateTime _cairo(int y, int m, int d, [int h = 0, int min = 0]) =>
    CairoTime.at(y, m, d, h * 60 + min);

Widget _wrap(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(body: child),
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);
  registerAdminStrings();

  group('initialSeasonPreviewInstant', () {
    test('clamps morning preview of an evening-start season to startsAt Cairo clock', () {
      final season = Season(
        id: 'hw-2027',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام ٢٠٢٧',
        nameEn: 'Holy Week 2027',
        startsAt: _cairo(2027, 4, 25, 18, 0),
        endsAt: _cairo(2027, 5, 1, 23, 59),
      );
      final instant = initialSeasonPreviewInstant(season, _cairo(2027, 4, 25, 10, 0));
      expect(instant, _cairo(2027, 4, 25, 18, 0));
    });

    test('clamps post-end preview of a same-day season back inside [startsAt, endsAt)', () {
      final season = Season(
        id: 'same-day',
        key: 'holy_week',
        nameAr: 'يوم نهضة',
        nameEn: 'One-day Feast',
        startsAt: _cairo(2027, 4, 25, 8, 0),
        endsAt: _cairo(2027, 4, 25, 12, 0),
      );
      final instant = initialSeasonPreviewInstant(season, _cairo(2027, 4, 25, 16, 0));
      expect(instant, _cairo(2027, 4, 25, 8, 0));
      expect(!instant.isBefore(season.startsAt!) && instant.isBefore(season.endsAt!), isTrue);
    });

    test('keeps cairoNow date and clock when season is currently running', () {
      final season = Season(
        id: 'running',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: _cairo(2027, 4, 25, 18, 0),
        endsAt: _cairo(2027, 5, 1, 23, 59),
      );
      final instant = initialSeasonPreviewInstant(season, _cairo(2027, 4, 27, 10, 35));
      expect(instant, _cairo(2027, 4, 27, 10, 35));
    });

    test('rounds up non-zero seconds on startsAt to guarantee simInstant >= startsAt', () {
      final startsAt = _cairo(2027, 4, 25, 18, 0).add(const Duration(seconds: 30));
      final season = Season(
        id: 'sub-min',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: startsAt,
        endsAt: _cairo(2027, 5, 1, 23, 59),
      );
      final instant = initialSeasonPreviewInstant(season, _cairo(2027, 4, 25, 10, 0));
      expect(instant, _cairo(2027, 4, 25, 18, 1));
      expect(instant.isBefore(startsAt), isFalse);
    });

    test('steps back one minute when startsAt is null and now is at or after endsAt', () {
      final season = Season(
        id: 'open-start',
        key: 'fast',
        nameAr: 'صوم',
        nameEn: 'Fast',
        endsAt: _cairo(2027, 4, 25, 12, 0),
      );
      final instant = initialSeasonPreviewInstant(season, _cairo(2027, 4, 25, 16, 0));
      expect(instant, _cairo(2027, 4, 25, 11, 59));
    });

    test('handles degenerate empty window without throwing', () {
      final season = Season(
        id: 'empty-window',
        key: 'holy_week',
        nameAr: 'موسم',
        nameEn: 'Season',
        startsAt: _cairo(2027, 4, 25, 18, 0),
        endsAt: _cairo(2027, 4, 25, 18, 0),
      );
      final instant = initialSeasonPreviewInstant(season, _cairo(2027, 4, 25, 10, 0));
      expect(instant, _cairo(2027, 4, 25, 18, 0));
    });
  });

  group('showSeasonWorkspacePreview first-frame clock & overrides', () {
    const allOverridesRequest = PresetRequest(
      options: {
        PresetOption.theme,
        PresetOption.heroMotionOff,
        PresetOption.hideMeetings,
        PresetOption.weddingOff,
        PresetOption.live,
      },
      liveUrl: 'https://youtu.be/holy-week-live',
    );

    testWidgets('evening-start season previewed at 10:00 Cairo starts at 18:00 with all staged overrides on first frame', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final draft = Season(
        id: 'hw-evening',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام ٢٠٢٧',
        nameEn: 'Holy Week 2027',
        startsAt: _cairo(2027, 4, 25, 18, 0),
        endsAt: _cairo(2027, 5, 1, 23, 59),
        active: false,
      );

      await tester.pumpWidget(_wrap(
        Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              key: const Key('open-evening-preview'),
              onPressed: () => showSeasonWorkspacePreview(
                ctx,
                draftSeason: draft,
                existingSeasons: const [],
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
                features: const FeatureSettings(today: TodaySettings(liveEnabled: true)),
                request: allOverridesRequest,
                now: _cairo(2027, 4, 25, 10, 0),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ));

      await tester.tap(find.byKey(const Key('open-evening-preview')));
      await tester.pumpAndSettle();

      final sheet = tester.widget<ScheduleDatePreviewSheet>(find.byType(ScheduleDatePreviewSheet));
      expect(sheet.initialTime, const TimeOfDay(hour: 18, minute: 0));
      expect(
        find.descendant(
          of: find.byKey(const Key('preview-pick-time')),
          matching: find.textContaining(formatTimeArabic('18:00')),
        ),
        findsOneWidget,
      );

      // All staged seasonal overrides must be visible on the very first frame.
      expect(find.byKey(const Key('preview-feature-theme')), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-meetings-off')), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-wedding-off')), findsOneWidget);
      expect(find.byKey(const Key('preview-summary-live-active')), findsOneWidget);
    });

    testWidgets('same-day season [08:00, 12:00) previewed at 16:00 Cairo clamps inside window and shows active overrides on first frame', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final draft = Season(
        id: 'same-day-feast',
        key: 'holy_week',
        nameAr: 'قداس العيد',
        nameEn: 'Feast Morning',
        startsAt: _cairo(2027, 4, 25, 8, 0),
        endsAt: _cairo(2027, 4, 25, 12, 0),
        active: false,
      );

      await tester.pumpWidget(_wrap(
        Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              key: const Key('open-same-day-preview'),
              onPressed: () => showSeasonWorkspacePreview(
                ctx,
                draftSeason: draft,
                existingSeasons: const [],
                linkedServices: const [],
                features: const FeatureSettings(today: TodaySettings(liveEnabled: true)),
                request: allOverridesRequest,
                now: _cairo(2027, 4, 25, 16, 0),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ));

      await tester.tap(find.byKey(const Key('open-same-day-preview')));
      await tester.pumpAndSettle();

      final sheet = tester.widget<ScheduleDatePreviewSheet>(find.byType(ScheduleDatePreviewSheet));
      expect(sheet.initialTime, const TimeOfDay(hour: 8, minute: 0));
      expect(
        find.descendant(
          of: find.byKey(const Key('preview-pick-time')),
          matching: find.textContaining(formatTimeArabic('08:00')),
        ),
        findsOneWidget,
      );

      expect(find.byKey(const Key('preview-feature-theme')), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-meetings-off')), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-wedding-off')), findsOneWidget);
      expect(find.byKey(const Key('preview-summary-live-active')), findsOneWidget);
    });

    testWidgets('currently running season opens at cairoNow date and clock for live visitor parity', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final draft = Season(
        id: 'running-hw',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: _cairo(2027, 4, 25, 18, 0),
        endsAt: _cairo(2027, 5, 1, 23, 59),
        active: true,
      );

      await tester.pumpWidget(_wrap(
        Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              key: const Key('open-running-preview'),
              onPressed: () => showSeasonWorkspacePreview(
                ctx,
                draftSeason: draft,
                existingSeasons: const [],
                linkedServices: const [],
                features: const FeatureSettings(today: TodaySettings(liveEnabled: true)),
                request: allOverridesRequest,
                now: _cairo(2027, 4, 27, 11, 15),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
        locale: const Locale('en'),
      ));

      await tester.tap(find.byKey(const Key('open-running-preview')));
      await tester.pumpAndSettle();

      final dateBtn = find.byKey(const Key('preview-pick-date'));
      final timeBtn = find.byKey(const Key('preview-pick-time'));
      expect(find.descendant(of: dateBtn, matching: find.textContaining(formatDate(_cairo(2027, 4, 27), arabic: false))), findsOneWidget);
      expect(find.descendant(of: timeBtn, matching: find.textContaining(formatTimeLatin('11:15'))), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-theme')), findsOneWidget);
    });

    testWidgets('standalone ScheduleDatePreviewSheet without initialTime continues starting at cairoNow', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
        ScheduleDatePreviewSheet(
          liturgies: const [],
          seasons: const [],
          now: _cairo(2027, 4, 25, 10, 20),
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
