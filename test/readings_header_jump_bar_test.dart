import 'dart:convert';

import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestInstallEnv implements InstallEnv {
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

Map<String, dynamic> _longMultiSectionFixture() {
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

Widget _buildReadingsApp({
  required Locale locale,
  String? initialTab,
  bool wrapInShell = false,
}) {
  final page = ReadingsPage(dateIso: '2026-11-08', initialTab: initialTab);
  final home = wrapInShell
      ? AppShell(location: '/readings/2026-11-08', child: page)
      : Scaffold(body: page);
  return ProviderScope(
    overrides: [
      installEnvProvider.overrideWithValue(_TestInstallEnv()),
      dailyVersesProvider.overrideWithValue(
        const AsyncData([
          Verse(
            textAr: 'كُنْ أَمِينًا إِلَى الْمَوْتِ',
            refAr: 'رؤ ٢: ١٠',
            textEn: 'Be faithful until death',
            refEn: 'Rev 2:10',
          ),
        ]),
      ),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: appLocalizationsDelegates,
      theme: buildTheme(locale),
      home: home,
    ),
  );
}

Color? _chipBackgroundColor(WidgetTester tester, String id) {
  final chip = find.byKey(ValueKey('jumpChip_$id'));
  final material = tester.widget<Material>(
    find.ancestor(of: chip, matching: find.byType(Material)).first,
  );
  return material.color;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(CairoTime.ensureInitialized);

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'church_portal_readings_2026-11-08': jsonEncode(_longMultiSectionFixture()),
    });
  });

  testWidgets('SealTab has at least 4px parchment clearance above date bar on 390x844 mobile RTL', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_buildReadingsApp(locale: const Locale('ar'), wrapInShell: true));
    await tester.pumpAndSettle();

    final sealRect = tester.getRect(find.byKey(const Key('sealTabHome')));
    final prevBtnRect = tester.getRect(find.byKey(const Key('prevDayButton')));
    expect(prevBtnRect.top - sealRect.bottom, greaterThanOrEqualTo(4.0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('date navigation arrows point outward in both Arabic RTL and English LTR', (tester) async {
    await tester.pumpWidget(_buildReadingsApp(locale: const Locale('ar')));
    await tester.pumpAndSettle();

    final prevRtl = tester.getRect(find.byKey(const Key('prevDayButton')));
    final nextRtl = tester.getRect(find.byKey(const Key('nextDayButton')));
    expect(prevRtl.center.dx, greaterThan(nextRtl.center.dx));

    final prevIconRtl = tester.widget<Icon>(
      find.descendant(of: find.byKey(const Key('prevDayButton')), matching: find.byType(Icon)),
    );
    final nextIconRtl = tester.widget<Icon>(
      find.descendant(of: find.byKey(const Key('nextDayButton')), matching: find.byType(Icon)),
    );
    expect(prevIconRtl.icon, Icons.arrow_forward_rounded);
    expect(nextIconRtl.icon, Icons.arrow_back_rounded);
    expect(prevIconRtl.textDirection, TextDirection.ltr);

    await tester.pumpWidget(_buildReadingsApp(locale: const Locale('en')));
    await tester.pumpAndSettle();

    final prevLtr = tester.getRect(find.byKey(const Key('prevDayButton')));
    final nextLtr = tester.getRect(find.byKey(const Key('nextDayButton')));
    expect(prevLtr.center.dx, lessThan(nextLtr.center.dx));

    final prevIconLtr = tester.widget<Icon>(
      find.descendant(of: find.byKey(const Key('prevDayButton')), matching: find.byType(Icon)),
    );
    final nextIconLtr = tester.widget<Icon>(
      find.descendant(of: find.byKey(const Key('nextDayButton')), matching: find.byType(Icon)),
    );
    expect(prevIconLtr.icon, Icons.arrow_back_rounded);
    expect(nextIconLtr.icon, Icons.arrow_forward_rounded);
    expect(prevIconLtr.textDirection, TextDirection.ltr);
  });

  testWidgets('Daily Verse tab exposes direct Share/WhatsApp/Copy on card while keeping overflow menu actions',
      (tester) async {
    await tester.pumpWidget(_buildReadingsApp(locale: const Locale('ar'), initialTab: 'verse'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('dailyVerseCard')), findsOneWidget);
    expect(find.byKey(const Key('dailyVerseShareButton')), findsOneWidget);
    expect(find.byKey(const Key('dailyVerseWhatsappButton')), findsOneWidget);
    expect(find.byKey(const Key('dailyVerseCopyButton')), findsOneWidget);
    await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
    await tester.pumpAndSettle();
    final menu = find.byKey(const Key('readingsMoreMenu'));
    expect(find.descendant(of: menu, matching: find.byIcon(Icons.chat_rounded)), findsOneWidget);
    expect(find.descendant(of: menu, matching: find.byIcon(Icons.share_rounded)), findsOneWidget);
  });

  testWidgets('jump bar chips are >= 44dp tall, show end-edge fade on overflow, and clear jumped headings',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_buildReadingsApp(locale: const Locale('ar')));
    await tester.pumpAndSettle();

    final matinsChip = find.byKey(const ValueKey('jumpChip_section_matins'));
    expect(tester.getRect(matinsChip).height, greaterThanOrEqualTo(44.0));
    expect(find.byKey(const Key('readingsJumpBarEndFade')), findsOneWidget);

    await tester.tap(matinsChip);
    await tester.pumpAndSettle();

    final jumpBarRect = tester.getRect(find.byKey(const Key('readingsJumpBar')));
    final matinsHeaderRect = tester.getRect(find.byKey(const ValueKey('section_matins')));
    expect(matinsHeaderRect.top, greaterThanOrEqualTo(jumpBarRect.bottom));
  });

  testWidgets('vertical scroll syncs active jump chip and auto-scrolls the chip strip into view', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_buildReadingsApp(locale: const Locale('ar')));
    await tester.pumpAndSettle();

    final pal = buildTheme(const Locale('ar')).extension<OccasionColors>()!;
    expect(_chipBackgroundColor(tester, 'section_vespers'), pal.primary);

    final scrollView = find.byType(CustomScrollView);
    for (var i = 0; i < 10; i++) {
      await tester.drag(scrollView, const Offset(0, -500));
      await tester.pumpAndSettle();
    }

    expect(_chipBackgroundColor(tester, 'section_vespers'), isNot(pal.primary));
    final chipScroll = tester.widget<SingleChildScrollView>(find.byKey(const Key('readingsJumpBarScroll')));
    expect(chipScroll.controller?.offset ?? 0.0, greaterThan(0.0));
  });
}
