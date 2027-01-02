import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/contact_submit_service.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestRepo extends SeedRepository with ContactSubmitService {
  _TestRepo(super.seed);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async =>
      ContactSubmitResult.sent;
}

SeedData _loadSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

class _ContactPumpConfig {
  final Size size;
  final double textScale;
  final String themeKey;
  final String? initialSubtype;

  const _ContactPumpConfig({
    required this.size,
    this.textScale = 1.0,
    this.themeKey = ThemePresets.goldenHour,
    this.initialSubtype,
  });
}

Future<void> _pumpContact(
  WidgetTester tester,
  _ContactPumpConfig config, {
  List<Season> seasons = const [],
}) async {
  const locale = Locale('ar');
  final repo = _TestRepo(_loadSeed());
  final clock = CairoTime.at(2026, 10, 8, 12 * 60).toUtc(); // Thu Oct 8, 2026 (non-fasting)
  final palette = ThemePresets.palettes[config.themeKey] ?? ThemePresets.goldenHourPalette;
  tester.view.physicalSize = config.size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        seasonsProvider.overrideWith((_) => Stream.value(seasons)),
        nowProvider.overrideWith((_) => Stream.value(clock)),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale, palette: palette, key: config.themeKey),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(config.textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: ContactPage(
            initialCategory: 'c2',
            initialSubtype: config.initialSubtype,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    resetContactRateLimiterForTest();
  });

  group('Scale-aware date/time stacking & 200% scale non-clipping', () {
    testWidgets('stacks preferredDate and preferredTime vertically at 390px 200% AR RTL with >= 48x48 picker targets',
        (tester) async {
      await _pumpContact(
        tester,
        const _ContactPumpConfig(
          size: Size(390, 2600),
          textScale: 2.0,
          initialSubtype: 'condolence',
        ),
      );
      expect(tester.takeException(), isNull);

      final dateFinder = find.byKey(const Key('preferredDate'));
      final timeFinder = find.byKey(const Key('preferredTime'));
      expect(dateFinder, findsOneWidget);
      expect(timeFinder, findsOneWidget);

      final dateRect = tester.getRect(dateFinder);
      final timeRect = tester.getRect(timeFinder);
      expect(timeRect.top, greaterThanOrEqualTo(dateRect.bottom));
      expect(dateRect.width, greaterThan(280));
      expect(timeRect.width, greaterThan(280));

      final datePickerBtn = find.descendant(of: dateFinder, matching: find.byType(IconButton));
      final timePickerBtn = find.descendant(of: timeFinder, matching: find.byType(IconButton));
      expect(tester.getSize(datePickerBtn).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(datePickerBtn).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(timePickerBtn).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(timePickerBtn).height, greaterThanOrEqualTo(48));

      // Trigger validation errors at 390px / 200% scale and confirm zero overflow exceptions.
      await tester.scrollUntilVisible(
        find.byKey(const Key('contactSendButton')),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final dateField = tester.widget<TextField>(dateFinder);
      final timeField = tester.widget<TextField>(timeFinder);
      final deceasedField = tester.widget<TextField>(find.byKey(const Key('deceasedName')));
      expect(dateField.decoration?.errorText, isNotNull);
      expect(timeField.decoration?.errorText, isNotNull);
      expect(deceasedField.decoration?.errorText, isNotNull);
      expect(dateField.decoration?.errorMaxLines, greaterThanOrEqualTo(3));
      expect(timeField.decoration?.errorMaxLines, greaterThanOrEqualTo(3));
      expect(deceasedField.decoration?.errorMaxLines, greaterThanOrEqualTo(3));
    });

    testWidgets('keeps preferredDate and preferredTime side-by-side on 1366px 1x desktop and stacks at 2x',
        (tester) async {
      await _pumpContact(
        tester,
        const _ContactPumpConfig(
          size: Size(1366, 1600),
          textScale: 1.0,
          initialSubtype: 'wedding',
        ),
      );
      expect(tester.takeException(), isNull);

      final dateRect1x = tester.getRect(find.byKey(const Key('preferredDate')));
      final timeRect1x = tester.getRect(find.byKey(const Key('preferredTime')));
      expect((dateRect1x.top - timeRect1x.top).abs(), lessThan(4));

      await _pumpContact(
        tester,
        const _ContactPumpConfig(
          size: Size(1366, 2200),
          textScale: 2.0,
          initialSubtype: 'wedding',
        ),
      );
      expect(tester.takeException(), isNull);

      final dateRect2x = tester.getRect(find.byKey(const Key('preferredDate')));
      final timeRect2x = tester.getRect(find.byKey(const Key('preferredTime')));
      expect(timeRect2x.top, greaterThanOrEqualTo(dateRect2x.bottom));
    });
  });

  group('Poster System input parity & BiDi-isolated counters', () {
    testWidgets('preferredDate, preferredTime, and deceasedName share Poster parchment decoration and BiDi counters',
        (tester) async {
      await _pumpContact(
        tester,
        const _ContactPumpConfig(
          size: Size(390, 2000),
          textScale: 1.0,
          initialSubtype: 'condolence',
        ),
      );

      // Above-field labels rendered for all hall-booking inputs and excluded from duplicate semantics.
      final semantics = tester.ensureSemantics();
      try {
        expect(find.text('التاريخ المفضل *'), findsOneWidget);
        expect(find.text('الوقت المفضل *'), findsOneWidget);
        expect(find.text('اسم المنتقل *'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(RegExp.escape('التاريخ المفضل *'))), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(RegExp.escape('الوقت المفضل *'))), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(RegExp.escape('اسم المنتقل *'))), findsOneWidget);
      } finally {
        semantics.dispose();
      }

      final nameDec = tester.widget<TextField>(find.byKey(const Key('contactNameField'))).decoration!;
      for (final key in const [Key('preferredDate'), Key('preferredTime'), Key('deceasedName')]) {
        final dec = tester.widget<TextField>(find.byKey(key)).decoration!;
        expect(dec.labelText, isNull);
        expect(dec.filled, isTrue);
        expect(dec.fillColor, nameDec.fillColor);
        expect(dec.enabledBorder, nameDec.enabledBorder);
        expect(dec.focusedBorder, nameDec.focusedBorder);
        expect(dec.errorBorder, nameDec.errorBorder);
        expect((dec.enabledBorder! as OutlineInputBorder).borderRadius, BorderRadius.circular(12));
        expect(dec.errorMaxLines, 3);
      }

      // BiDi-isolated Western-digit counter (\u20660/80\u2069) on both deceasedName and contactNameField.
      expect(find.text('\u20660/$contactNameMax\u2069'), findsNWidgets(2));
      expect(find.text('\u20660/$contactMessageMax\u2069'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('deceasedName')), 'جرجس حنا');
      await tester.pumpAndSettle();
      expect(find.text('\u20668/$contactNameMax\u2069'), findsOneWidget);
    });
  });

  group('Poster System inline notices (light & dark themes) and liturgical invariants', () {
    testWidgets('ContactWeddingDatePolicyNote and anonHint use 12px Poster parchment/dark notice styling',
        (tester) async {
      for (final key in [ThemePresets.goldenHour, ThemePresets.holyWeek]) {
        final palette = ThemePresets.palettes[key]!;
        await _pumpContact(
          tester,
          _ContactPumpConfig(
            size: const Size(390, 2200),
            textScale: 2.0,
            themeKey: key,
            initialSubtype: ContactSettings.weddingSubtype,
          ),
        );
        expect(tester.takeException(), isNull);

        final policyFinder = find.byKey(const Key('weddingDatePolicyNote'));
        expect(policyFinder, findsOneWidget);
        final policyContainer = tester.widget<Container>(
          find.descendant(of: policyFinder, matching: find.byType(Container)).first,
        );
        final policyDec = policyContainer.decoration! as BoxDecoration;
        expect(policyDec.borderRadius, BorderRadius.circular(12));
        final expectedBg = palette.dark ? Color(palette.background) : Color(palette.surface);
        expect(policyDec.color, expectedBg);

        // Switch to anonymous-capable category (c3 complaint) and enable anonymous switch.
        await tester.ensureVisible(find.byKey(const ValueKey('category-c3')));
        await tester.tap(find.byKey(const ValueKey('category-c3')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('anonSwitch')));
        await tester.tap(find.byKey(const Key('anonSwitch')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final anonFinder = find.byKey(const Key('anonHint'));
        expect(anonFinder, findsOneWidget);
        final anonContainer = tester.widget<Container>(
          find.descendant(of: anonFinder, matching: find.byType(Container)).first,
        );
        final anonDec = anonContainer.decoration! as BoxDecoration;
        expect(anonDec.borderRadius, BorderRadius.circular(12));
        expect(anonDec.color, expectedBg);
      }
    });

    testWidgets('preserves fasting wedding lockout while keeping condolence always available at 390px 200% scale',
        (tester) async {
      final activeMarian = Season(
        id: 'marian-2026',
        key: SeasonKeys.marian,
        nameAr: 'صوم السيدة العذراء',
        nameEn: "St. Mary's Fast",
        startsAt: CairoTime.at(2026, 10, 1).toUtc(),
        endsAt: CairoTime.at(2026, 10, 15).toUtc(),
        active: true,
      );
      await _pumpContact(
        tester,
        const _ContactPumpConfig(
          size: Size(390, 2400),
          textScale: 2.0,
        ),
        seasons: [activeMarian],
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('subtype-wedding')), findsNothing);
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('subtype-condolence'))).selected, isTrue);
      expect(find.byKey(const Key('deceasedName')), findsOneWidget);
      expect(find.byKey(const Key('weddingDatePolicyNote')), findsNothing);
    });
  });
}
