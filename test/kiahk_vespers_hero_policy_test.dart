// Unit and widget tests for Option 1:
// - Kiahk Midnight Blue & Warm Gold palette + Firestore key boundary
// - Domain-driven Holy Week static hero policy (HomePage + PageHeader)
// - Vespers liturgical-day alignment across activeThemeProvider, HeroVerse,
//   ReadingsPage, and OccasionThemeEditor
// - Arabic RTL zero-overflow layout at 390px and 1366px under Kiahk & Holy Week
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/app.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/domain/season_verses.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/occasion_editor.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SeedData _seedWith({Map<String, dynamic> features = const {}, List<Map<String, dynamic>>? seasons}) {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  final f = Map<String, dynamic>.from(raw['settings']['features'] as Map)..addAll(features);
  raw['settings']['features'] = f;
  if (seasons != null) raw['seasons'] = seasons;
  return SeedData(raw);
}

class _ArabicLocale extends LocaleNotifier {
  @override
  Locale build() => const Locale('ar');
}

class _SeasonsRepo extends SeedRepository {
  final List<Season> _customSeasons;
  _SeasonsRepo(super.seed, this._customSeasons);
  @override
  Stream<List<Season>> seasons() => Stream.value(_customSeasons);
}

Future<ProviderContainer> _pumpPortal(
  WidgetTester tester, {
  required DateTime nowUtc,
  Map<String, dynamic> features = const {},
  List<Season>? customSeasons,
  Size size = const Size(1366, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final seed = _seedWith(features: features);
  final repo = customSeasons != null ? _SeasonsRepo(seed, customSeasons) : SeedRepository(seed);
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(repo),
    nowProvider.overrideWithValue(AsyncData(nowUtc)),
    localeProvider.overrideWith(_ArabicLocale.new),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ChurchPortalApp()));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return container;
}

void _registerKiahkPaletteTests() {
  group('Kiahk palette & Firestore key boundary', () {
    test('Kiahk palette passes WCAG AA contrast and has zero violet/purple roles', () {
      final p = ThemePresets.palettes[ThemePresets.kiahk]!;
      expect(p.failures, isEmpty);
      expect(p.normalized(), p);
      final primaryHue = hueSat(p.primary).$1;
      expect(primaryHue, inInclusiveRange(215.0, 225.0));
      final violetRoles = [for (final k in ThemePalette.keys) if (isVioletPurple(p[k])) k];
      expect(violetRoles, isEmpty);
    });

    test('Kiahk derived SceneAccents pass contrast and avoid violet', () {
      final p = ThemePresets.palettes[ThemePresets.kiahk]!;
      final accents = SceneAccents.of(ThemePresets.kiahk, p);
      expect([for (final c in accents.checks(p)) if (!c.passes) '$c'], isEmpty);
      expect(accents.all.where(isVioletPurple), isEmpty);
    });

    test('Kiahk is registered in occasions, labels, and SeasonThemes.defaults', () {
      expect(ThemePresets.occasions, contains(ThemePresets.kiahk));
      expect(ThemePresets.labels[ThemePresets.kiahk], const ['شهر كيهك (ليلي ذهبي)', 'Kiahk (midnight & gold)']);
      expect(SeasonThemes.defaults['kiahk'], ThemePresets.kiahk);
      expect(OccasionConfig.defaults.themeForSeason('kiahk'), ThemePresets.kiahk);
    });

    test('Firestore key boundary excludes kiahk from persisted fields', () {
      expect(ThemePresets.firestoreKeys, hasLength(11));
      expect(ThemePresets.firestoreKeys, isNot(contains(ThemePresets.kiahk)));
      expect(ThemePresets.pickable, isNot(contains(ThemePresets.kiahk)));
      const cfg = OccasionConfig(
        auto: true,
        schedule: [
          ThemeRange(theme: ThemePresets.kiahk, start: '2026-12-10', end: '2027-01-06'),
          ThemeRange(theme: ThemePresets.nativity, start: '2027-01-07', end: '2027-01-07'),
        ],
        seasonThemes: {'kiahk': ThemePresets.kiahk, 'marian': ThemePresets.kiahk, 'pascha': SeasonThemes.none},
        custom: {ThemePresets.kiahk: {'primary': '#13294B'}},
      );
      final map = cfg.toMap();
      expect(map['schedule'], const {'r1': 'nativity|2027-01-07|2027-01-07'});
      expect(map['seasonThemes'], const {'pascha': 'none'});
      expect(cfg.colorsToMap(), isEmpty);
      expect(const FeatureSettings(theme: ThemePresets.kiahk).toMap()['theme'], ThemePresets.goldenHour);
    });
  });
}

void _registerHeroPolicyAndVespersUnitTests() {
  group('Holy Week static hero policy & Vespers theme transitions', () {
    test('ThemePresets.requiresStaticHero is true only for holyWeek', () {
      expect(ThemePresets.requiresStaticHero(ThemePresets.holyWeek), isTrue);
      for (final k in ThemePresets.keys.where((k) => k != ThemePresets.holyWeek)) {
        expect(ThemePresets.requiresStaticHero(k), isFalse, reason: k);
      }
    });

    test('effectiveHeroMotionProvider suppresses motion on Holy Week without mutating features.heroMotion', () async {
      final c = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_seedWith(features: const {
          'theme': 'goldenHour',
          'heroMotion': true,
          'occasions': {'auto': true, 'easter': true},
        }))),
        // Palm Sunday Eve after Vespers: 24 Apr 2027 18:01 Cairo (16:01 UTC, EET).
        nowProvider.overrideWithValue(AsyncData(DateTime.utc(2027, 4, 24, 16, 1))),
      ]);
      addTearDown(c.dispose);
      c.listen(featuresStreamProvider, (_, _) {});
      expect(c.read(featuresProvider).heroMotion, isTrue);
      expect(c.read(activeThemeProvider).key, ThemePresets.holyWeek);
      expect(c.read(activeThemeProvider).allowsHeroMotion, isFalse);
      expect(c.read(effectiveHeroMotionProvider), isFalse);
    });

    test('activeThemeProvider switches at Palm Sunday Eve and Easter Eve Vespers (incl. Egypt DST)', () async {
      Future<String> themeAt(DateTime utc) async {
        final c = ProviderContainer(overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_seedWith(features: const {
            'theme': 'goldenHour',
            'occasions': {'auto': true, 'easter': true, 'resurrectionDays': 7},
          }))),
          nowProvider.overrideWithValue(AsyncData(utc)),
        ]);
        addTearDown(c.dispose);
        c.listen(featuresStreamProvider, (_, _) {});
        return c.read(activeThemeProvider).key;
      }

      // EET (UTC+2): 18:00 Cairo on 24 Apr 2027 = 16:00 UTC.
      expect(await themeAt(DateTime.utc(2027, 4, 24, 15, 59)), ThemePresets.goldenHour);
      expect(await themeAt(DateTime.utc(2027, 4, 24, 16, 0)), ThemePresets.holyWeek);
      // EEST (UTC+3, after Egypt DST spring-forward on 30 Apr 2027): 18:00 Cairo on 1 May = 15:00 UTC.
      expect(await themeAt(DateTime.utc(2027, 5, 1, 14, 59)), ThemePresets.holyWeek);
      expect(await themeAt(DateTime.utc(2027, 5, 1, 15, 0)), ThemePresets.resurrection);
    });

    test('SeasonVerses.activeSetForLiturgicalDate evaluates at Cairo noon across DST boundary', () {
      final dstStart = CairoTime.at(2027, 4, 30, 0).toUtc();
      final dstEnd = CairoTime.at(2027, 5, 1, 23 * 60 + 59).toUtc();
      final season = Season(id: 'hw', key: 'holy_week', nameAr: 'أسبوع الآلام', nameEn: 'Holy Week', startsAt: dstStart, endsAt: dstEnd);
      final sv = SeasonVerses.fromList(['holy_week${SeasonVerses.sep}آية البصخة${SeasonVerses.sep}مت ٢٦']);
      expect(sv.activeSetForLiturgicalDate([season], DateTime.utc(2027, 4, 30)).single.textAr, 'آية البصخة');
      expect(sv.activeSetForLiturgicalDate([season], DateTime.utc(2027, 5, 1)).single.textAr, 'آية البصخة');
      expect(sv.activeSetForLiturgicalDate([season], DateTime.utc(2027, 5, 2)), isEmpty);
    });
  });
}

void _registerHeroAndVerseWidgetTests() {
  group('Static Holy Week hero & Vespers verse parity', () {
    testWidgets('HomePage and PageHeader enforce static HeroStage under automatic Holy Week', (tester) async {
      final c = await _pumpPortal(
        tester,
        nowUtc: DateTime.utc(2027, 4, 24, 16, 5), // Palm Sunday Eve 18:05 Cairo
        features: const {
          'theme': 'goldenHour',
          'heroMotion': true,
          'occasions': {'auto': true, 'easter': true},
        },
      );
      expect(tester.widget<HeroStage>(find.byType(HeroStage)).motion, isFalse);
      expect(find.byKey(const Key('heroMotionToggle')), findsNothing);
      c.read(routerProvider).go('/about');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(PageHeader), findsOneWidget);
      expect(tester.widget<HeroStage>(find.byType(HeroStage)).motion, isFalse);
      expect(find.byKey(const Key('heroMotionToggle')), findsNothing);
    });

    testWidgets('HomePage enforces static HeroStage when Holy Week activates via followSeason', (tester) async {
      final hw = Season(
        id: 'hw',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: CairoTime.at(2027, 4, 25, 0).toUtc(),
        endsAt: CairoTime.at(2027, 5, 1, 23 * 60 + 59).toUtc(),
      );
      await _pumpPortal(
        tester,
        nowUtc: CairoTime.at(2027, 4, 27, 12 * 60).toUtc(),
        features: const {'theme': 'goldenHour', 'heroMotion': true, 'occasions': {'auto': false, 'followSeason': true}},
        customSeasons: [hw],
      );
      expect(tester.widget<HeroStage>(find.byType(HeroStage)).motion, isFalse);
      expect(find.byKey(const Key('heroMotionToggle')), findsNothing);
    });

    testWidgets('HeroVerse and ReadingsPage show identical seasonal verse at 20:00 Cairo on season eve', (tester) async {
      // Kiahk starts on civil 2026-12-10 00:00 Cairo; at 20:00 Cairo on 2026-12-09,
      // liturgicalDayProvider is already 2026-12-10.
      final kiahkSeason = Season(
        id: 'k1',
        key: 'kiahk',
        nameAr: 'شهر كيهك',
        nameEn: 'Kiahk',
        startsAt: CairoTime.at(2026, 12, 10, 0).toUtc(),
        endsAt: CairoTime.at(2027, 1, 6, 23 * 60 + 59).toUtc(),
      );
      const kiahkVerse = 'تعظم نفسي الرب وتبتهج روحي بالله مخلصي';
      final features = {
        'seasonVerses': ['kiahk${SeasonVerses.sep}$kiahkVerse${SeasonVerses.sep}لوقا ١: ٤٦'],
      };
      final eveUtc = CairoTime.at(2026, 12, 9, 20 * 60).toUtc();
      final c = await _pumpPortal(tester, nowUtc: eveUtc, features: features, customSeasons: [kiahkSeason]);
      expect(find.textContaining(kiahkVerse), findsOneWidget);

      c.read(routerProvider).go('/readings?tab=verse');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.byType(ReadingsPage), findsOneWidget);
      expect(find.textContaining(kiahkVerse), findsOneWidget);
    });
  });
}

Future<void> _pumpOccasionEditor(
  WidgetTester tester, {
  required FeatureSettings Function() readCurrent,
  required void Function(FeatureSettings Function(FeatureSettings) edit) onEdit,
  Locale locale = const Locale('en'),
  Size size = const Size(1000, 3000),
  DateTime? nowUtc,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      if (nowUtc != null) nowProvider.overrideWithValue(AsyncData(nowUtc)),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (context, setState) => OccasionThemeEditor(
              value: readCurrent(),
              today: nowUtc == null ? DateTime(2026, 12, 15) : null,
              onChanged: (edit) => setState(() => onEdit(edit)),
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
}

void _expectKiahkPreviewActive(WidgetTester tester, {required bool isArabic}) {
  final kiahk = ThemePresets.palettes[ThemePresets.kiahk]!;
  final accents = SceneAccents.of(ThemePresets.kiahk, kiahk);
  final previewBox = tester.widget<Container>(find.byKey(const Key('themePreview'))).decoration! as BoxDecoration;
  expect(previewBox.color, Color(kiahk.background));
  final bandBox = tester.widget<Container>(find.byKey(const Key('themePreviewBand'))).decoration! as BoxDecoration;
  expect((bandBox.gradient! as LinearGradient).colors, [Color(accents.bar), Color(accents.barDeep)]);
  expect(find.byKey(const Key('themeKiahkPreviewNote')), findsOneWidget);
  expect(
    find.descendant(
      of: find.byKey(const Key('themeKiahkPreviewNote')),
      matching: find.textContaining(isArabic ? 'طابع كيهك الموسمي' : 'activates automatically during Kiahk'),
    ),
    findsOneWidget,
  );
  expect(find.textContaining(isArabic ? 'معاينة فقط' : 'Preview only'), findsOneWidget);
  expect(find.byKey(const ValueKey('occasions-resetColors')), findsNothing);
  for (final k in ThemePalette.keys) {
    final field = tester.widget<TextFormField>(find.byKey(ValueKey('occasions-hex-$k')));
    expect(field.enabled, isFalse, reason: k);
    expect(field.controller!.text, colorToHex(kiahk[k]), reason: k);
  }
}

void _registerAdminAndRtlTests() {
  group('Admin preview & Arabic RTL layout', () {
    testWidgets('OccasionThemeEditor uses liturgicalDayProvider and omits kiahk default on save', (tester) async {
      FeatureSettings current = FeatureSettings.defaults.copyWith(
        occasions: const OccasionConfig(auto: true, easter: true, seasonThemes: {'kiahk': ThemePresets.marian}),
      );
      await _pumpOccasionEditor(
        tester,
        readCurrent: () => current,
        onEdit: (edit) => current = edit(current),
        // Palm Sunday Eve after Vespers: 24 Apr 2027 18:05 Cairo (16:05 UTC).
        nowUtc: DateTime.utc(2027, 4, 24, 16, 5),
      );
      expect(find.textContaining('In force today: Holy Week'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('occasions-seasonMap')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('occasions-season-kiahk-theme')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kiahk (midnight & gold)').last);
      await tester.pumpAndSettle();
      expect(current.occasions.seasonThemes, isEmpty);
      expect(current.occasions.toMap()['seasonThemes'], isEmpty);
    });

    testWidgets('OccasionThemeEditor previews Kiahk read-only via chip & dropdown and restores editable preset',
        (tester) async {
      FeatureSettings current = FeatureSettings.defaults.copyWith(
        occasions: const OccasionConfig(
          custom: {
            ThemePresets.goldenHour: {'ink': '#2A1D12'},
            // Malformed legacy in-memory entry must be ignored during read-only preview.
            ThemePresets.kiahk: {'primary': '#111111'},
          },
        ),
      );
      var onChangedCalls = 0;
      await _pumpOccasionEditor(
        tester,
        readCurrent: () => current,
        onEdit: (edit) {
          onChangedCalls++;
          current = edit(current);
        },
      );
      await tester.tap(find.byKey(const ValueKey('occasions-colors')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextFormField>(find.byKey(const ValueKey('occasions-hex-ink'))).controller!.text, '#2A1D12');

      // Toggle Kiahk preview via chip.
      await tester.tap(find.byKey(const ValueKey('occasions-preview-kiahk')));
      await tester.pumpAndSettle();
      _expectKiahkPreviewActive(tester, isArabic: false);

      // Hex inputs are disabled and never call onChanged or persist 'kiahk'.
      await tester.enterText(find.byKey(const ValueKey('occasions-hex-primary')), '#ABCDEF');
      await tester.pump();
      expect(onChangedCalls, 0);
      expect(current.toMap()['theme'], isNot(ThemePresets.kiahk));
      expect(current.occasions.colorsToMap().containsKey(ThemePresets.kiahk), isFalse);
      expect(current.occasions.toMap().toString().contains(ThemePresets.kiahk), isFalse);

      // Toggle chip off: restores goldenHour with stored override and re-enables hex editing.
      await tester.tap(find.byKey(const ValueKey('occasions-preview-kiahk')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('themeKiahkPreviewNote')), findsNothing);
      final inkField = tester.widget<TextFormField>(find.byKey(const ValueKey('occasions-hex-ink')));
      expect(inkField.enabled, isTrue);
      expect(inkField.controller!.text, '#2A1D12');
      expect(find.byKey(const ValueKey('occasions-resetColors')), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('occasions-hex-ink')), '#3B2614');
      await tester.pump();
      expect(onChangedCalls, 1);
      expect(current.occasions.custom[ThemePresets.goldenHour]?['ink'], '#3B2614');

      // Select Kiahk directly from occasions-editing dropdown, then switch back via dropdown.
      await tester.tap(find.byKey(const ValueKey('occasions-editing')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kiahk (midnight & gold) (Preview only)').last);
      await tester.pumpAndSettle();
      _expectKiahkPreviewActive(tester, isArabic: false);
      expect(onChangedCalls, 1);

      await tester.tap(find.byKey(const ValueKey('occasions-editing')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Golden hour (default)').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('themeKiahkPreviewNote')), findsNothing);
      expect(tester.widget<TextFormField>(find.byKey(const ValueKey('occasions-hex-ink'))).controller!.text, '#3B2614');
    });

    for (final size in const [Size(390, 1400), Size(1366, 1000)]) {
      testWidgets('Arabic RTL OccasionThemeEditor Kiahk preview has zero RenderFlex overflow at ${size.width.toInt()}px',
          (tester) async {
        final errors = <FlutterErrorDetails>[];
        final prev = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = prev);
        FeatureSettings current = FeatureSettings.defaults;
        await _pumpOccasionEditor(
          tester,
          readCurrent: () => current,
          onEdit: (edit) => current = edit(current),
          locale: const Locale('ar'),
          size: size,
        );
        await tester.tap(find.byKey(const ValueKey('occasions-colors')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('occasions-preview-kiahk')));
        await tester.pumpAndSettle();
        expect(Directionality.of(tester.element(find.byType(Scaffold).first)), TextDirection.rtl);
        _expectKiahkPreviewActive(tester, isArabic: true);
        final overflows = errors.where((e) => e.exceptionAsString().contains('RenderFlex overflowed')).toList();
        expect(overflows, isEmpty);
      });
    }

    for (final entry in const [
      ('Kiahk', ThemePresets.kiahk, Size(390, 900)),
      ('Kiahk', ThemePresets.kiahk, Size(1366, 900)),
      ('Holy Week', ThemePresets.holyWeek, Size(390, 900)),
      ('Holy Week', ThemePresets.holyWeek, Size(1366, 900)),
    ]) {
      final (label, themeKey, size) = entry;
      testWidgets('Arabic RTL $label has zero RenderFlex overflow at ${size.width.toInt()}px', (tester) async {
        final errors = <FlutterErrorDetails>[];
        final prev = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = prev);
        await _pumpPortal(
          tester,
          nowUtc: CairoTime.at(2026, 12, 15, 20 * 60).toUtc(),
          features: {'theme': themeKey, 'heroMotion': true},
          size: size,
        );
        expect(Directionality.of(tester.element(find.byType(Scaffold).first)), TextDirection.rtl);
        final overflows = errors.where((e) => e.exceptionAsString().contains('RenderFlex overflowed')).toList();
        expect(overflows, isEmpty);
      });
    }
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerKiahkPaletteTests();
  _registerHeroPolicyAndVespersUnitTests();
  _registerHeroAndVerseWidgetTests();
  _registerAdminAndRtlTests();
}
