import 'dart:convert';

import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemInstallEnv implements InstallEnv {
  @override
  String userAgent = 'TestAgent';
  @override
  String platform = 'Linux';
  @override
  int maxTouchPoints = 5;
  @override
  bool isStandalone = false;
  @override
  bool hasDeferredPrompt = false;
  @override
  bool installedEventReceived = false;
  final Map<String, dynamic> _storage = {};

  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};

  @override
  void clearInstalledSessionFlag() => installedEventReceived = false;

  @override
  Future<bool> promptInstall() async => true;

  @override
  Map<String, dynamic>? readJson(String key) => _storage[key] as Map<String, dynamic>?;

  @override
  void writeJson(String key, Map<String, dynamic> data) => _storage[key] = data;

  @override
  void remove(String key) => _storage.remove(key);
}

Map<String, dynamic> _multiSectionFixture() {
  final body = List.filled(6, 'نص طويل لقراءة القطمارس اليومي من الكتاب المقدس.').join(' ');
  Map<String, dynamic> reading(String kind, String ar, String en) => {
        'kind': kind,
        'titleAr': ar,
        'titleEn': en,
        'refAr': 'متى 5:1-12',
        'refEn': 'Matthew 5:1-12',
        'textAr': body,
        'textEn': body,
      };
  return {
    'date': '2026-11-08',
    'coptic': '29/2/1743',
    'titleAr': 'تذكار الأعياد الثلاثة السيدية',
    'titleEn': 'Feast of the Three Major Feasts',
    'sections': [
      {
        'key': 'vespers',
        'titleAr': 'العشية',
        'titleEn': 'Vespers',
        'readings': [reading('psalm', 'المزمور', 'Psalm'), reading('gospel', 'الإنجيل', 'Gospel')],
      },
      {
        'key': 'matins',
        'titleAr': 'باكر',
        'titleEn': 'Matins',
        'readings': [reading('psalm', 'المزمور', 'Psalm'), reading('gospel', 'الإنجيل', 'Gospel')],
      },
      {
        'key': 'liturgy',
        'titleAr': 'القداس',
        'titleEn': 'Liturgy',
        'readings': [
          reading('pauline', 'البولس', 'Pauline Epistle'),
          reading('catholic', 'الكاثوليكون', 'Catholic Epistle'),
          reading('acts', 'الإبركسيس', 'Acts of the Apostles'),
          reading('gospel', 'الإنجيل', 'Gospel'),
        ],
      },
    ],
  };
}

class _BuildCounters {
  int page = 0;
  int theme = 0;
  int items = 0;

  void attach() {
    debugOnReadingsPageBuild = () => page++;
    debugOnReadingsThemeBuilt = () => theme++;
    debugOnKatamerosItemsBuilt = () => items++;
  }

  void reset() {
    page = 0;
    theme = 0;
    items = 0;
  }

  void detach() {
    debugOnReadingsPageBuild = null;
    debugOnReadingsThemeBuilt = null;
    debugOnKatamerosItemsBuilt = null;
  }

  (int, int, int) snapshot() => (page, theme, items);
}

Future<ProviderContainer> _pumpReadings(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(overrides: [
    installEnvProvider.overrideWithValue(_MemInstallEnv()),
    dailyVersesProvider.overrideWithValue(const AsyncData([])),
  ]);
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        theme: buildTheme(const Locale('ar')),
        home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08')),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

String? _selectedChipId(WidgetTester tester, Color activeColor) {
  final jumpBar = find.byKey(const Key('readingsJumpBar'));
  final inkWells = find.descendant(of: jumpBar, matching: find.byType(InkWell));
  for (final element in inkWells.evaluate()) {
    final key = element.widget.key;
    if (key is! ValueKey<String> || !key.value.startsWith('jumpChip_')) continue;
    final mat = tester.widget<Material>(
      find.ancestor(of: find.byKey(key), matching: find.byType(Material)).first,
    );
    if (mat.color == activeColor) return key.value.substring('jumpChip_'.length);
  }
  return null;
}

void _registerScrollRebuildTest() {
  testWidgets('scrolling past 40px focus threshold and >=2 section boundaries triggers 0 full-page rebuilds',
      (tester) async {
    final counters = _BuildCounters()..attach();
    addTearDown(counters.detach);

    final container = await _pumpReadings(tester);
    final pal = buildTheme(const Locale('ar')).extension<OccasionColors>()!;
    expect(_selectedChipId(tester, pal.primary), 'section_vespers');
    counters.reset();

    final seenActiveChips = <String>{'section_vespers'};
    final scrollView = find.byType(CustomScrollView);
    for (var i = 0; i < 12; i++) {
      await tester.drag(scrollView, const Offset(0, -450));
      await tester.pumpAndSettle();
      final active = _selectedChipId(tester, pal.primary);
      if (active != null) seenActiveChips.add(active);
    }

    final animatorDown = tester.widget<AnimatedCrossFade>(find.byKey(const Key('readingsChromeAnimator')));
    expect(
      (container.read(readerFocusModeProvider), animatorDown.crossFadeState, seenActiveChips.length >= 3),
      (true, CrossFadeState.showSecond, true),
    );
    expect(counters.snapshot(), (0, 0, 0));

    for (var i = 0; i < 14; i++) {
      await tester.drag(scrollView, const Offset(0, 450));
      await tester.pumpAndSettle();
    }

    final animatorUp = tester.widget<AnimatedCrossFade>(find.byKey(const Key('readingsChromeAnimator')));
    expect(
      (container.read(readerFocusModeProvider), animatorUp.crossFadeState, _selectedChipId(tester, pal.primary)),
      (false, CrossFadeState.showFirst, 'section_vespers'),
    );
    expect(counters.snapshot(), (0, 0, 0));
  });
}

void _registerMemoizationTests() {
  testWidgets('memoization reuses theme and Katameros items across unrelated rebuilds and invalidates on real changes',
      (tester) async {
    final counters = _BuildCounters()..attach();
    addTearDown(counters.detach);

    await _pumpReadings(tester);
    counters.reset();

    // Font scale change rebuilds page, but neither theme nor Katameros items.
    await tester.tap(find.byKey(const Key('fontSizePlus')));
    await tester.pumpAndSettle();
    expect((counters.page > 0, counters.theme, counters.items), (true, 0, 0));
    counters.reset();

    // Collapsing a section rebuilds Katameros items, not theme.
    await tester.tap(find.byKey(const ValueKey('sectionToggle_section_vespers')));
    await tester.pumpAndSettle();
    expect((counters.theme, counters.items), (0, 1));
    counters.reset();

    // Dark reading mode toggle rebuilds theme, not Katameros items.
    await tester.tap(find.byKey(const Key('readingDarkModeToggle')));
    await tester.pumpAndSettle();
    expect((counters.theme, counters.items), (1, 0));
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'church_portal_readings_2026-11-08': jsonEncode(_multiSectionFixture()),
    });
  });

  group('ReadingsPage scroll rebuild performance', () {
    _registerScrollRebuildTest();
    _registerMemoizationTests();
  });
}
