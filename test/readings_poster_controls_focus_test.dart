import 'dart:convert';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/readings_date_picker.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/pages/readings_widgets.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _sampleReadingsJson({String date = '2026-11-08'}) => {
      'date': date,
      'titleAr': 'الأحد الأول من هاتور',
      'titleEn': 'First Sunday of Hathor',
      'sections': [
        {
          'key': 'vespers',
          'readings': [
            {
              'kind': 'psalm',
              'refAr': 'مزمور 68:11',
              'refEn': 'Psalm 68:11',
              'textAr': 'الرب يعطي كلمة المبشرات بها جند كثير.',
              'textEn': 'The Lord gave the word; great was the company of those who proclaimed it.',
            },
          ],
        },
        {
          'key': 'liturgy',
          'readings': [
            {
              'kind': 'gospel',
              'refAr': 'لوقا 8:4-15',
              'refEn': 'Luke 8:4-15',
              'textAr': 'خرج الزارع ليزرع زرعه.',
              'textEn': 'A sower went out to sow his seed.',
            },
          ],
        },
      ],
    };

Widget _buildReadingsApp({
  required Locale locale,
  double textScale = 1.0,
  String dateIso = '2026-11-08',
  ReadingsStore? store,
  String themeKey = ThemePresets.goldenHour,
}) {
  final palette = ThemePresets.palettes[themeKey]!;
  return ProviderScope(
    overrides: [
      nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 8, 9 * 60).toUtc())),
      dailyVersesProvider.overrideWithValue(const AsyncData([])),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale, palette: palette, key: themeKey),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(body: ReadingsPage(dateIso: dateIso, store: store)),
    ),
  );
}

void _expectFocusRingPainted(WidgetTester tester, Key inkWellKey, {double expectedWidth = 2.5}) {
  final inkWellFinder = find.byKey(inkWellKey);
  expect(inkWellFinder, findsOneWidget, reason: '$inkWellKey exists');
  final focusRingFinder = find.ancestor(of: inkWellFinder, matching: find.byType(FocusRingInkWell));
  expect(focusRingFinder, findsOneWidget, reason: '$inkWellKey is wrapped in FocusRingInkWell');

  final ringBoxFinder = find.descendant(
    of: inkWellFinder,
    matching: find.byWidgetPredicate(
      (w) => w is DecoratedBox && w.position == DecorationPosition.foreground,
    ),
  );
  expect(ringBoxFinder, findsOneWidget, reason: '$inkWellKey has foreground DecoratedBox');
  final box = tester.widget<DecoratedBox>(ringBoxFinder).decoration as BoxDecoration;
  final border = box.border as Border?;
  expect(border, isNotNull, reason: '$inkWellKey paints focus border when focused');
  expect(border!.top.width, closeTo(expectedWidth, 0.01), reason: '$inkWellKey focus border is ${expectedWidth}px');
}

void _requestFocusOnInkWell(WidgetTester tester, Key inkWellKey) {
  final innerBoxEl = tester.element(
    find.descendant(
      of: find.byKey(inkWellKey),
      matching: find.byWidgetPredicate(
        (w) => w is DecoratedBox && w.position == DecorationPosition.foreground,
      ),
    ),
  );
  Focus.of(innerBoxEl).requestFocus();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'church_portal_readings_2026-11-08': jsonEncode(_sampleReadingsJson()),
    });
  });

  group('FocusRingInkWell on /readings controls bar and ReadingsDatePickerDialog', () {
    testWidgets('katamerosTabButton, verseTabButton, and fontSizeReset paint 2.5px focus ring when focused',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_buildReadingsApp(locale: const Locale('ar')));
      await tester.pumpAndSettle();

      // Enable keyboard focus highlight mode.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();

      // Increase text scale to 115% so fontSizeReset is enabled and focusable.
      await tester.tap(find.byKey(const Key('fontSizePlus')));
      await tester.pumpAndSettle();

      for (final key in const [
        Key('katamerosTabButton'),
        Key('verseTabButton'),
        Key('fontSizeReset'),
      ]) {
        _requestFocusOnInkWell(tester, key);
        await tester.pump();
        await tester.pump();
        _expectFocusRingPainted(tester, key);
      }
    });

    testWidgets('date picker mode tabs and calendar day cells paint 2.5px focus ring when focused', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const locale = Locale('ar');
      final pal = OccasionColors(ThemePresets.palettes[ThemePresets.goldenHour]!, key: ThemePresets.goldenHour);
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(locale, palette: pal.palette, key: pal.key),
          home: Scaffold(
            body: ReadingsDatePickerDialog(
              initialDate: DateTime.utc(2026, 11, 8),
              firstDate: DateTime.utc(2026, 1, 1),
              lastDate: DateTime.utc(2026, 12, 31),
              pal: pal,
              isAr: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final key in const [
        Key('datePickerCopticTab'),
        Key('datePickerGregorianTab'),
        ValueKey('copticDay_1'),
        ValueKey('copticDay_15'),
      ]) {
        _requestFocusOnInkWell(tester, key);
        await tester.pump();
        await tester.pump();
        _expectFocusRingPainted(tester, key);
      }

      // Switch to Gregorian mode and verify gregorianDay_* focus ring too.
      await tester.tap(find.byKey(const Key('datePickerGregorianTab')));
      await tester.pumpAndSettle();
      _requestFocusOnInkWell(tester, const ValueKey('gregorianDay_8'));
      await tester.pump();
      await tester.pump();
      _expectFocusRingPainted(tester, const ValueKey('gregorianDay_8'));
    });
  });

  group('Responsive layout and 200% text scaling across 390px, 600px, and 1366px', () {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      for (final width in const [390.0, 600.0, 1366.0]) {
        for (final scale in const [1.0, 2.0]) {
          testWidgets(
            '/readings controls bar renders without overflow or clipping (${locale.languageCode}, ${width.toInt()}px, ${scale}x)',
            (tester) async {
              tester.view.physicalSize = Size(width, 900);
              tester.view.devicePixelRatio = 1.0;
              addTearDown(tester.view.reset);

              await tester.pumpWidget(_buildReadingsApp(locale: locale, textScale: scale));
              await tester.pumpAndSettle();

              expect(tester.takeException(), isNull);

              final katRect = tester.getRect(find.byKey(const Key('katamerosTabButton')));
              final verseRect = tester.getRect(find.byKey(const Key('verseTabButton')));
              final resetRect = tester.getRect(find.byKey(const Key('fontSizeReset')));
              final minusRect = tester.getRect(find.byKey(const Key('fontSizeMinus')));
              final plusRect = tester.getRect(find.byKey(const Key('fontSizePlus')));

              for (final r in [katRect, verseRect, resetRect, minusRect, plusRect]) {
                expect(r.width, greaterThanOrEqualTo(48.0));
                expect(r.height, greaterThanOrEqualTo(48.0));
                expect(r.left, greaterThanOrEqualTo(0.0));
                expect(r.right, lessThanOrEqualTo(width));
              }

              // Check wrapBar two-row structure on mobile (390px) and scaled mid-width (600px @ 2.0x).
              final expectTwoRows = width < 454 || (scale > 1.25 && width < 744);
              if (expectTwoRows) {
                expect((katRect.center.dy - verseRect.center.dy).abs(), lessThan(4.0));
                expect(resetRect.top, greaterThanOrEqualTo(katRect.bottom - 1.0));
              }

              // Verify Western digits and no maxLines: 1 / softWrap: false clipping risk.
              final resetText = tester.widget<Text>(
                find.descendant(of: find.byKey(const Key('fontSizeReset')), matching: find.byType(Text)),
              );
              expect(resetText.data, matches(RegExp(r'^\d+%$')));
              expect(resetText.maxLines, isNull);
              expect(resetText.softWrap, isNull);
              expect(resetText.style?.fontFeatures?.contains(const FontFeature.tabularFigures()), isTrue);

              final minusText = tester.widget<Text>(
                find.descendant(of: find.byKey(const Key('fontSizeMinus')), matching: find.byType(Text)),
              );
              expect(minusText.maxLines, isNull);
              expect(minusText.softWrap, isNull);

              expect(find.byType(BackdropFilter), findsNothing);
              expect(find.byType(ShaderMask), findsNothing);
            },
          );
        }
      }
    }

    for (final locale in const [Locale('ar'), Locale('en')]) {
      for (final width in const [390.0, 600.0, 1366.0]) {
        testWidgets(
          'ReadingsDatePickerDialog renders with PosterSurfaceCard and zero overflow (${locale.languageCode}, ${width.toInt()}px, 2.0x)',
          (tester) async {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            final pal = OccasionColors(ThemePresets.palettes[ThemePresets.goldenHour]!, key: ThemePresets.goldenHour);
            await tester.pumpWidget(
              MaterialApp(
                locale: locale,
                supportedLocales: const [Locale('ar'), Locale('en')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                theme: buildTheme(locale, palette: pal.palette, key: pal.key),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
                  child: child!,
                ),
                home: Scaffold(
                  body: ReadingsDatePickerDialog(
                    initialDate: DateTime.utc(2026, 11, 8),
                    firstDate: DateTime.utc(2026, 1, 1),
                    lastDate: DateTime.utc(2026, 12, 31),
                    pal: pal,
                    isAr: locale.languageCode == 'ar',
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            expect(
              find.ancestor(
                of: find.byKey(const Key('datePickerMonthDropdown')),
                matching: find.byType(PosterSurfaceCard),
              ),
              findsOneWidget,
            );
            expect(
              tester.widget<PosterSurfaceCard>(find.byKey(const Key('datePickerPreview'))).variant,
              PosterSurfaceVariant.parchment,
            );
            expect(
              tester.widget<PosterSurfaceCard>(find.byKey(const Key('datePickerPreview'))).elevated,
              isFalse,
            );
            expect(find.byType(BackdropFilter), findsNothing);
            expect(find.byType(ShaderMask), findsNothing);
          },
        );
      }
    }
  });

  group('Poster System surfaces in dark reading mode and ReadingsErrorStatusCard', () {
    testWidgets('ReadingsDatePickerDialog preserves local dark reading mode compatibility with PosterSurfaceCard',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('ar')),
          home: Scaffold(
            body: ReadingsDatePickerDialog(
              initialDate: DateTime.utc(2026, 11, 8),
              firstDate: DateTime.utc(2026, 1, 1),
              lastDate: DateTime.utc(2026, 12, 31),
              pal: kDarkReadingColors,
              isAr: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final previewCtx = tester.element(find.byKey(const Key('datePickerPreview')));
      expect(Theme.of(previewCtx).brightness, Brightness.dark);
      expect(previewCtx.pal.dark, isTrue);
    });

    testWidgets('ReadingsErrorStatusCard renders via PosterStateCard.error with liveRegion, Retry, and Go to Today',
        (tester) async {
      final sem = tester.ensureSemantics();
      try {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var attempts = 0;
        final failingStore = ReadingsStore(
          baseUrl: 'https://hosting.example',
          katamerosApiBase: 'https://katameros.example/readings/gregorian',
          client: MockClient((_) async {
            attempts++;
            return http.Response('Error', 500);
          }),
        );
        addTearDown(failingStore.close);

        // Non-today date triggers both Retry and Go to Today buttons.
        await tester.pumpWidget(
          _buildReadingsApp(
            locale: const Locale('ar'),
            textScale: 2.0,
            dateIso: '2026-11-05',
            store: failingStore,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final cardFinder = find.byKey(const Key('readingsErrorStatusCard'));
        expect(cardFinder, findsOneWidget);
        expect(tester.widget(cardFinder), isA<PosterStateCard>());
        expect(find.byKey(const Key('readingsRetryButton')), findsOneWidget);
        expect(find.byKey(const Key('readingsGoToTodayButton')), findsOneWidget);

        // Live-region semantics on the error message.
        final msgText = find.descendant(of: cardFinder, matching: find.byType(Text)).first;
        expect(tester.getSemantics(msgText).getSemanticsData().flagsCollection.isLiveRegion, isTrue);

        // Retry button works and triggers another fetch.
        final beforeAttempts = attempts;
        final retryFinder = find.byKey(const Key('readingsRetryButton'));
        await tester.ensureVisible(retryFinder);
        await tester.pumpAndSettle();
        await tester.tap(retryFinder);
        await tester.pumpAndSettle();
        expect(attempts, greaterThan(beforeAttempts));

        // Go to Today button works and loads cached 2026-11-08 readings.
        final todayFinder = find.byKey(const Key('readingsGoToTodayButton'));
        await tester.ensureVisible(todayFinder);
        await tester.pumpAndSettle();
        await tester.tap(todayFinder);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('readingsErrorStatusCard')), findsNothing);
        expect(find.text('الأحد الأول من هاتور'), findsOneWidget);

        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(ShaderMask), findsNothing);
      } finally {
        sem.dispose();
      }
    });
  });
}
