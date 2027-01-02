import 'dart:async' show Timer;
import 'dart:convert';

import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/pages/readings_widgets.dart' show debugOnReadingsJumpBarStripBuild;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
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
  int strip = 0;
  int outlineSync = 0;

  void attach() {
    debugOnReadingsPageBuild = () => page++;
    debugOnReadingsThemeBuilt = () => theme++;
    debugOnKatamerosItemsBuilt = () => items++;
    debugOnReadingsJumpBarStripBuild = () => strip++;
    debugOnOutlineSync = () => outlineSync++;
  }

  void reset() {
    page = 0;
    theme = 0;
    items = 0;
    strip = 0;
    outlineSync = 0;
  }

  void detach() {
    debugOnReadingsPageBuild = null;
    debugOnReadingsThemeBuilt = null;
    debugOnKatamerosItemsBuilt = null;
    debugOnReadingsJumpBarStripBuild = null;
    debugOnOutlineSync = null;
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

RenderRepaintBoundary? _nearestRepaintBoundary(RenderObject? node) {
  var current = node;
  while (current != null) {
    if (current is RenderRepaintBoundary) return current;
    current = current.parent;
  }
  return null;
}

bool _isDescendantRenderObject(RenderObject ancestor, RenderObject? node) {
  var current = node?.parent;
  while (current != null) {
    if (identical(current, ancestor)) return true;
    current = current.parent;
  }
  return false;
}

void _registerHairlineIsolationTest() {
  testWidgets('progress hairline has its own RepaintBoundary and scroll updates trigger 0 jump-bar strip rebuilds',
      (tester) async {
    final counters = _BuildCounters()..attach();
    addTearDown(counters.detach);

    await _pumpReadings(tester);
    counters.reset();

    final jumpBarRender = tester.renderObject(find.byKey(const Key('readingsJumpBar')));
    final hairlineBoundary = _nearestRepaintBoundary(
      tester.renderObject(find.byKey(const Key('readingsScrollProgressFill'))),
    );
    final stripBoundary = _nearestRepaintBoundary(
      tester.renderObject(find.byKey(const Key('readingsJumpBarScroll'))),
    );
    expect(
      (
        hairlineBoundary != null,
        _isDescendantRenderObject(jumpBarRender, hairlineBoundary),
        !identical(hairlineBoundary, stripBoundary),
      ),
      (true, true, true),
    );

    final scrollView = find.byType(CustomScrollView);
    // Settle initial overlapsContent + focus-mode chrome transition first.
    await tester.drag(scrollView, const Offset(0, -120));
    await tester.pumpAndSettle();
    counters.reset();

    for (var i = 0; i < 4; i++) {
      await tester.drag(scrollView, const Offset(0, -20));
      await tester.pumpAndSettle();
    }
    expect((counters.page, counters.strip), (0, 0));
  });
}

void _registerOutlineThrottleTest() {
  testWidgets('rapid scroll burst throttles outline sync below frame count and converges on scroll end',
      (tester) async {
    final counters = _BuildCounters()..attach();
    addTearDown(counters.detach);

    await _pumpReadings(tester);
    final pal = buildTheme(const Locale('ar')).extension<OccasionColors>()!;
    counters.reset();

    final scrollCenter = tester.getCenter(find.byType(CustomScrollView));
    final gesture = await tester.startGesture(scrollCenter);
    const burstFrames = 12;
    for (var i = 0; i < burstFrames; i++) {
      await gesture.moveBy(const Offset(0, -140));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final midBurstSyncs = counters.outlineSync;

    await gesture.up();
    await tester.pumpAndSettle();

    final activeAfterSettle = _selectedChipId(tester, pal.primary);
    expect(
      (midBurstSyncs < burstFrames, midBurstSyncs <= 3, activeAfterSettle != null && activeAfterSettle != 'section_vespers'),
      (true, true, true),
    );
    expect(counters.page, 0);
  });
}

void _registerOutlineHeldPointerSyncTest() {
  testWidgets('throttle timer requests a frame and updates active outline while pointer is held still',
      (tester) async {
    final counters = _BuildCounters()..attach();
    addTearDown(counters.detach);

    await _pumpReadings(tester);
    final pal = buildTheme(const Locale('ar')).extension<OccasionColors>()!;
    final scrollView = find.byType(CustomScrollView);
    // Settle focus-mode chrome transition first so no unrelated animation schedules frames.
    await tester.drag(scrollView, const Offset(0, -500));
    await tester.pumpAndSettle();
    final initialActive = _selectedChipId(tester, pal.primary);
    counters.reset();

    final gesture = await tester.startGesture(tester.getCenter(scrollView));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(0, -1200));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    final idleBeforeThrottle = !SchedulerBinding.instance.hasScheduledFrame;

    bool? scheduledFrameOnThrottle;
    Timer(const Duration(milliseconds: 100), () {
      scheduledFrameOnThrottle = SchedulerBinding.instance.hasScheduledFrame;
    });
    await tester.pump(const Duration(milliseconds: 105));
    final syncsWhileHeld = counters.outlineSync;
    await tester.pump();
    final activeWhileHeld = _selectedChipId(tester, pal.primary);

    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      (idleBeforeThrottle, scheduledFrameOnThrottle, syncsWhileHeld >= 1, activeWhileHeld != initialActive),
      (true, true, true, true),
    );
  });
}

void _registerOutlineTimerCleanupTest() {
  testWidgets('disposing ReadingsPage during an active scroll burst cancels pending outline sync timers',
      (tester) async {
    final counters = _BuildCounters()..attach();
    addTearDown(counters.detach);

    await _pumpReadings(tester);
    counters.reset();

    final gesture = await tester.startGesture(tester.getCenter(find.byType(CustomScrollView)));
    await gesture.moveBy(const Offset(0, -120));
    await tester.pump(const Duration(milliseconds: 16));

    // Unmount ReadingsPage before the 100ms throttle timer fires or scroll settles.
    await tester.pumpWidget(const SizedBox.shrink());
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 200));

    expect(counters.outlineSync, 0);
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
    _registerHairlineIsolationTest();
    _registerOutlineThrottleTest();
    _registerOutlineHeldPointerSyncTest();
    _registerOutlineTimerCleanupTest();
  });
}
