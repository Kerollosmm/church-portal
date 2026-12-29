import 'package:church_portal/app.dart';
import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _BoolNotifier extends Notifier<bool> {
  final bool _initial;
  _BoolNotifier(this._initial);

  @override
  bool build() => _initial;

  void setValue(bool next) => state = next;
}

class _NullableBoolNotifier extends Notifier<bool?> {
  final bool? _initial;
  _NullableBoolNotifier(this._initial);

  @override
  bool? build() => _initial;

  void setValue(bool? next) => state = next;
}

class _ActiveThemeNotifier extends Notifier<ActiveTheme> {
  final ActiveTheme _initial;
  _ActiveThemeNotifier(this._initial);

  @override
  ActiveTheme build() => _initial;

  void setValue(ActiveTheme next) => state = next;
}

class _ThemeProbe extends StatelessWidget {
  const _ThemeProbe({required this.onBuild});

  final VoidCallback onBuild;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    context.pal;
    onBuild();
    return const Scaffold(body: Text('probe'));
  }
}

void _expectSwitchColors(SwitchThemeData switchTheme, OccasionColors oc) {
  const selectedStates = <Set<WidgetState>>[
    {WidgetState.selected},
    {WidgetState.selected, WidgetState.hovered},
  ];
  const unselectedStates = <Set<WidgetState>>[
    {},
    {WidgetState.disabled},
  ];

  for (final states in selectedStates) {
    expect(switchTheme.thumbColor?.resolve(states), oc.switchOnThumb);
    expect(switchTheme.trackColor?.resolve(states), oc.switchOnTrack);
    expect(switchTheme.trackOutlineColor?.resolve(states), Colors.transparent);
  }
  for (final states in unselectedStates) {
    expect(switchTheme.thumbColor?.resolve(states), oc.switchOffThumb);
    expect(switchTheme.trackColor?.resolve(states), oc.switchOffTrack);
    expect(switchTheme.trackOutlineColor?.resolve(states), oc.switchOffThumb);
  }
}

void _runBuildThemeEqualityTests() {
  group('buildTheme structural equality and switchTheme colors', () {
    test('buildTheme returns equal ThemeData and SwitchThemeData across locales and palettes', () {
      const locales = [Locale('ar'), Locale('en')];
      for (final locale in locales) {
        final a = buildTheme(locale);
        final b = buildTheme(locale);
        expect(a.switchTheme, equals(b.switchTheme));
        expect(a.switchTheme.hashCode, equals(b.switchTheme.hashCode));
        expect(a, equals(b));
        expect(a.hashCode, equals(b.hashCode));

        for (final entry in ThemePresets.palettes.entries) {
          final p = entry.value.normalized();
          final t1 = buildTheme(locale, palette: p, key: entry.key);
          final t2 = buildTheme(locale, palette: p, key: entry.key);
          expect(t1.switchTheme, equals(t2.switchTheme));
          expect(t1.switchTheme.hashCode, equals(t2.switchTheme.hashCode));
          expect(t1, equals(t2));
          expect(t1.hashCode, equals(t2.hashCode));
        }
      }
      final light = buildTheme(const Locale('ar'));
      final dark = buildTheme(
        const Locale('ar'),
        palette: ThemePresets.palettes[ThemePresets.holyWeek]!.normalized(),
        key: ThemePresets.holyWeek,
      );
      expect(light == dark, isFalse);
    });

    test('switchTheme resolves identical selected and unselected colors for light and dark palettes', () {
      const keys = [
        ThemePresets.goldenHour,
        ThemePresets.holyWeek,
        ThemePresets.resurrection,
        ThemePresets.nativity,
      ];
      for (final key in keys) {
        final palette = ThemePresets.palettes[key]!.normalized();
        final oc = OccasionColors(palette, key: key);
        final theme = buildTheme(const Locale('ar'), palette: palette, key: key);
        _expectSwitchColors(theme.switchTheme, oc);
      }
    });
  });
}

void _runAppThemeProviderTests() {
  group('appThemeDataProvider memoization', () {
    test('preserves identical ThemeData reference until locale or (key, palette) changes', () {
      final goldenPalette = ThemePresets.goldenHourPalette.normalized();
      final holyPalette = ThemePresets.palettes[ThemePresets.holyWeek]!.normalized();
      final themeSource = NotifierProvider<_ActiveThemeNotifier, ActiveTheme>(
        () => _ActiveThemeNotifier(ActiveTheme(ThemePresets.goldenHour, ThemeSource.fallback, goldenPalette)),
      );
      final container = ProviderContainer(
        overrides: [
          activeThemeProvider.overrideWith((ref) => ref.watch(themeSource)),
        ],
      );
      addTearDown(container.dispose);

      final initial = container.read(appThemeDataProvider);

      // Different ThemeSource with identical (key, palette) must keep the exact same ThemeData.
      container.read(themeSource.notifier).setValue(
            ActiveTheme(ThemePresets.goldenHour, ThemeSource.manual, goldenPalette),
          );
      expect(identical(container.read(appThemeDataProvider), initial), isTrue);

      // Changing locale produces a new ThemeData immediately.
      container.read(localeProvider.notifier).set(const Locale('en'));
      final english = container.read(appThemeDataProvider);
      expect(identical(english, initial), isFalse);
      expect(english.textTheme.bodyMedium?.letterSpacing, isNot(0));

      // Changing (key, palette) produces a new dark ThemeData immediately.
      container.read(themeSource.notifier).setValue(
            ActiveTheme(ThemePresets.holyWeek, ThemeSource.manual, holyPalette),
          );
      final holyWeek = container.read(appThemeDataProvider);
      expect(identical(holyWeek, english), isFalse);
      expect(holyWeek.brightness, Brightness.dark);
    });
  });
}

GoRouter _probeRouter(VoidCallback onBuild) => GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, _) => _ThemeProbe(onBuild: onBuild)),
      ],
    );

void _runBootListenerTests() {
  group('ChurchPortalApp boot side-effect decoupling', () {
    setUp(() {
      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      ErrorReporting.gate.reset();
    });

    tearDown(() {
      ContentReady.resetForTest();
      ErrorReporting.gate.reset();
    });

    testWidgets('boot transitions fire side effects with 0 AnimatedTheme frames and 0 Theme.of rebuilds',
        (tester) async {
      final readyCtrl = NotifierProvider<_BoolNotifier, bool>(() => _BoolNotifier(false));
      final reportingCtrl = NotifierProvider<_NullableBoolNotifier, bool?>(() => _NullableBoolNotifier(null));
      var themeBuilds = 0;
      final router = _probeRouter(() => themeBuilds++);
      addTearDown(router.dispose);

      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          routerProvider.overrideWithValue(router),
          contentReadyProvider.overrideWith((ref) => ref.watch(readyCtrl)),
          errorReportingSwitchProvider.overrideWith((ref) => ref.watch(reportingCtrl)),
          nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ChurchPortalApp()));
      await tester.pump();
      expect(ContentReady.signalled, isFalse);
      expect(ErrorReporting.gate.known, isFalse);

      final buildsBeforeTransitions = themeBuilds;

      // Transition both boot providers as initial Firestore settings arrive.
      container.read(reportingCtrl.notifier).setValue(true);
      container.read(readyCtrl.notifier).setValue(true);

      // Flush the single post-frame callback that ContentReady.signal() uses,
      // then verify no follow-up AnimatedTheme animation frames are scheduled.
      await tester.pump();
      expect(ContentReady.signalled, isTrue);
      expect(ErrorReporting.gate.known, isTrue);
      expect(ErrorReporting.gate.enabled, isTrue);
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Advance past the 200ms AnimatedTheme duration to prove 0 Theme.of rebuilds occurred.
      final extraFrames = await tester.pumpAndSettle(const Duration(milliseconds: 16));
      expect(extraFrames, 1);
      expect(themeBuilds, buildsBeforeTransitions);
    });

    testWidgets('initial already-ready and already-known states execute both side effects on mount', (tester) async {
      final router = _probeRouter(() {});
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            routerProvider.overrideWithValue(router),
            contentReadyProvider.overrideWithValue(true),
            errorReportingSwitchProvider.overrideWithValue(false),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
          ],
          child: const ChurchPortalApp(),
        ),
      );

      expect(ContentReady.signalled, isTrue);
      expect(ErrorReporting.gate.known, isTrue);
      expect(ErrorReporting.gate.enabled, isFalse);
    });
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  _runBuildThemeEqualityTests();
  _runAppThemeProviderTests();
  _runBootListenerTests();
}
