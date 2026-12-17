import 'dart:convert';

import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/coptic_calendar.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/occasion_theme.dart' show contrastRatio, isVioletPurple;
import 'package:church_portal/domain/readings.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/readings_date_picker.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/pages/readings_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubInstallEnv implements InstallEnv {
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

Map<String, dynamic> _numberedFixture({String date = '2026-11-08', int repeatParagraphs = 1}) {
  final longBlock = List.filled(repeatParagraphs, 'أَنَا هُوَ الرَّاعِي الصَّالِحُ وَالرَّاعِي الصَّالِحُ يَبْذِلُ نَفْسَهُ عَنِ الْخِرَافِ.').join(' ');
  Map<String, dynamic> numberedReading(String kind, String ar, String en) => {
        'kind': kind,
        'titleAr': ar,
        'titleEn': en,
        'refAr': 'يوحنا 10:11-12',
        'refEn': 'John 10:11-12',
        'textAr': '$longBlock وَأَمَّا الَّذِي هُوَ أَجِيرٌ فَيَهْرُبُ.',
        'textEn': '',
        'verses': [
          {'number': '11', 'text': longBlock},
          {'number': '12', 'text': 'وَأَمَّا الَّذِي هُوَ أَجِيرٌ فَيَهْرُبُ.'},
        ],
      };
  return {
    'date': date,
    'coptic': '29/2/1743',
    'titleAr': 'تذكار الأعياد الثلاثة السيدية',
    'titleEn': 'Feast of the Three Major Feasts',
    'sections': [
      {
        'key': 'vespers',
        'titleAr': 'العشية',
        'titleEn': 'Vespers',
        'readings': [numberedReading('psalm', 'المزمور', 'Psalm'), numberedReading('gospel', 'الإنجيل', 'Gospel')],
      },
      {
        'key': 'matins',
        'titleAr': 'باكر',
        'titleEn': 'Matins',
        'readings': [numberedReading('psalm', 'المزمور', 'Psalm'), numberedReading('gospel', 'الإنجيل', 'Gospel')],
      },
      {
        'key': 'liturgy',
        'titleAr': 'القداس',
        'titleEn': 'Liturgy',
        'readings': [
          numberedReading('pauline', 'البولس', 'Pauline Epistle'),
          numberedReading('catholic', 'الكاثوليكون', 'Catholic Epistle'),
          numberedReading('acts', 'الإبركسيس', 'Acts of the Apostles'),
          numberedReading('gospel', 'الإنجيل', 'Gospel'),
        ],
      },
    ],
  };
}

Widget _buildPage({
  Locale locale = const Locale('ar'),
  DateTime? fixedNow,
  ProviderContainer? container,
}) {
  final app = MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: appLocalizationsDelegates,
    theme: buildTheme(locale),
    home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08')),
  );
  if (container != null) {
    return UncontrolledProviderScope(container: container, child: app);
  }
  return ProviderScope(
    overrides: [
      installEnvProvider.overrideWithValue(_StubInstallEnv()),
      if (fixedNow != null) nowProvider.overrideWithValue(AsyncData(fixedNow)),
      dailyVersesProvider.overrideWithValue(const AsyncData([
        Verse(textAr: 'كُنْ أَمِينًا إِلَى الْمَوْتِ', refAr: 'رؤ ٢: ١٠', textEn: 'Be faithful until death', refEn: 'Rev 2:10'),
      ])),
    ],
    child: app,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await preloadReadingsDatePickerForTest();
  });

  group('Verse parsing & Katameros API preservation (70e7d394)', () {
    test('fromKatamerosApi preserves verse numbers and backward-compatible textAr', () {
      final day = DayReadings.fromKatamerosApi({
        'title': 'الأحد',
        'sections': [
          {
            'id': 3,
            'title': 'القداس',
            'subSections': [
              {
                'id': 1,
                'title': 'المزمور والإنجيل',
                'readings': [
                  {
                    'passages': [
                      {
                        'bookId': 19,
                        'bookTranslation': 'مزامير',
                        'ref': '23:1-2',
                        'verses': [
                          {'number': 1, 'text': 'الرَّبُّ رَاعِيَّ.'},
                          {'number': 2, 'text': 'فِي مَرَاعٍ خُضْرٍ يُرْبِضُنِي.'},
                        ],
                      },
                    ],
                  },
                ],
              },
            ],
          },
        ],
      }, '2026-11-08');
      final item = day.sections.first.readings.first;
      expect(
        {'textAr': item.textAr, 'count': item.verses.length, 'nums': item.verses.map((v) => v.number).toList()},
        {'textAr': 'الرَّبُّ رَاعِيَّ. فِي مَرَاعٍ خُضْرٍ يُرْبِضُنِي.', 'count': 2, 'nums': ['1', '2']},
      );
      final roundtrip = DayReadings.fromJson(day.toJson()).sections.first.readings.first;
      expect(roundtrip.verses.map((v) => '${v.number}:${v.text}').toList(), ['1:الرَّبُّ رَاعِيَّ.', '2:فِي مَرَاعٍ خُضْرٍ يُرْبِضُنِي.']);
    });

    test('parseReadingVerses handles inline markers, legacy unnumbered fallback, and digit formatting', () {
      const inlineItem = ReadingItem(
        kind: 'gospel', titleAr: 'الإنجيل', titleEn: 'Gospel', refAr: '', refEn: '', introAr: '', introEn: '',
        textAr: '(١) فِي الْبَدْءِ كَانَ الْكَلِمَةُ. (٢) هذَا كَانَ فِي الْبَدْءِ عِنْدَ اللهِ.', textEn: '',
        conclusionAr: '', conclusionEn: '',
      );
      const legacyItem = ReadingItem(
        kind: 'gospel', titleAr: 'الإنجيل', titleEn: 'Gospel', refAr: '', refEn: '', introAr: '', introEn: '',
        textAr: 'نص قديم بدون أرقام آيات.', textEn: '', conclusionAr: '', conclusionEn: '',
      );
      final inlineParsed = parseReadingVerses(inlineItem, isAr: true);
      final legacyParsed = parseReadingVerses(legacyItem, isAr: true);
      expect(
        {
          'inlineCount': inlineParsed.length,
          'inlineNums': inlineParsed.map((v) => formatVerseNumber(v.number!, arabic: false)).toList(),
          'legacyNum': legacyParsed.single.number,
          'arDigits': formatVerseNumber('12', arabic: true),
        },
        {'inlineCount': 2, 'inlineNums': ['1', '2'], 'legacyNum': null, 'arDigits': '١٢'},
      );
    });
  });

  group('Dark reading palette WCAG AA contrast (67a65162)', () {
    test('kDarkReadingColors satisfies WCAG AA contrast and zero violet hues', () {
      final p = kDarkReadingColors.palette;
      final textRatios = [
        contrastRatio(p.ink, p.background),
        contrastRatio(p.ink, p.surface),
        contrastRatio(p.muted, p.surface),
        contrastRatio(p.primary, p.surface),
        contrastRatio(p.goldText, p.surface),
        contrastRatio(p.onPrimary, p.primary),
      ];
      expect(textRatios.every((r) => r >= 4.5), isTrue);
      expect(contrastRatio(p.controlBorder, p.surface), greaterThanOrEqualTo(3.0));
      expect([p.primary, p.background, p.surface, p.ink, p.goldText].any(isVioletPurple), isFalse);
    });
  });

  group('Offline Coptic Date Picker (0c83892a)', () {
    testWidgets('Nasie month shows 5 days in non-leap 1742 AM and 6 days in leap 1743 AM', (tester) async {
      // 1742 AM (non-leap): 1 Nasie = 2026-09-06..2026-09-10 (5 days).
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: const [Locale('ar'), Locale('en')],
        home: ReadingsDatePickerDialog(
          initialDate: CopticDate(1742, 13, 1).toGregorian(),
          firstDate: DateTime.utc(2025, 1, 1),
          lastDate: DateTime.utc(2028, 12, 31),
          pal: OccasionColors.golden,
          isAr: false,
        ),
      ));
      expect(find.byKey(const ValueKey('copticDay_5')), findsOneWidget);
      expect(find.byKey(const ValueKey('copticDay_6')), findsNothing);

      // Step to leap year 1743 AM -> Nasie has 6 days.
      await tester.tap(find.byKey(const Key('datePickerNextYear')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('copticDay_6')), findsOneWidget);
    });

    testWidgets('tapping readingsDateHeaderText opens Coptic picker and selects a Coptic date', (tester) async {
      final fixedNow = CairoTime.at(2026, 11, 8, 12 * 60).toUtc();
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(_numberedFixture(date: '2026-11-08')),
        'church_portal_readings_2026-11-09': jsonEncode(_numberedFixture(date: '2026-11-09')),
      });
      await tester.pumpWidget(_buildPage(locale: const Locale('ar'), fixedNow: fixedNow));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('readingsDateHeaderTap')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('readingsDatePickerDialog')), findsOneWidget);

      // 2026-11-08 is 29 Baba 1743 AM; pick 30 Baba -> 2026-11-09.
      await tester.tap(find.byKey(const ValueKey('copticDay_30')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('datePickerConfirmButton')));
      await tester.pumpAndSettle();
      expect(find.textContaining('٣٠ بابه'), findsOneWidget);
    });
  });

  group('Dark mode, collapsible sections, verse spacing & jump bar (67a65162, 8a5cd1a3, 70e7d394, 61fb307f)', () {
    testWidgets('dark reading mode toggle applies dark surface locally and switches back', (tester) async {
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_numberedFixture())});
      await tester.pumpWidget(_buildPage(locale: const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('readingDarkModeToggle')));
      await tester.pumpAndSettle();
      final mat = tester.widget<Material>(find.descendant(of: find.byType(ReadingsPage), matching: find.byType(Material)).first);
      expect(mat.color, kDarkReadingColors.background);

      await tester.tap(find.byKey(const Key('readingDarkModeToggle')));
      await tester.pumpAndSettle();
      final matLight = tester.widget<Material>(find.descendant(of: find.byType(ReadingsPage), matching: find.byType(Material)).first);
      expect(matLight.color, Colors.transparent);
    });

    testWidgets('collapsible sections, Collapse All, and jump-to-collapsed auto-expand work', (tester) async {
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_numberedFixture())});
      await tester.pumpWidget(_buildPage(locale: const Locale('en')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('sectionToggle_section_vespers')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reading_vespers_0')), findsNothing);
      expect(find.byKey(const ValueKey('sectionCount_section_vespers')), findsOneWidget);

      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('readingsCollapseAllButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reading_liturgy_0')), findsNothing);

      // Jump to Liturgy Gospel chip -> auto-expands Liturgy and mounts the Gospel card.
      final gospelChip = find.byKey(const ValueKey('jumpChip_reading_liturgy_3'));
      await tester.ensureVisible(gospelChip);
      await tester.pumpAndSettle();
      await tester.tap(gospelChip);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reading_liturgy_3')), findsOneWidget);
    });

    testWidgets('verse numbers render in AR/EN digits and spacing toggle switches paragraph <-> line', (tester) async {
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_numberedFixture())});
      await tester.pumpWidget(_buildPage(locale: const Locale('ar')));
      await tester.pumpAndSettle();

      expect(find.textContaining('١١', findRichText: true), findsWidgets);
      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('readingSpacingToggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('١٢', findRichText: true), findsWidgets);
    });

    testWidgets('long reading day jump reaches Liturgy Gospel and upward jump preserves focus mode', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(_numberedFixture(repeatParagraphs: 12)),
      });
      final container = ProviderContainer(overrides: [
        installEnvProvider.overrideWithValue(_StubInstallEnv()),
        dailyVersesProvider.overrideWithValue(const AsyncData([])),
      ]);
      addTearDown(container.dispose);

      await tester.pumpWidget(_buildPage(locale: const Locale('ar'), container: container));
      await tester.pumpAndSettle();

      // Jump to distant Liturgy Gospel on a long reading day.
      final gospelChip = find.byKey(const ValueKey('jumpChip_reading_liturgy_3'));
      await tester.ensureVisible(gospelChip);
      await tester.pumpAndSettle();
      await tester.tap(gospelChip);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reading_liturgy_3')), findsOneWidget);

      // Enable focus mode, then programmatically jump upward to Vespers -> focus mode stays ON.
      container.read(readerFocusModeProvider.notifier).setFocus(true);
      await tester.pump();
      final vespersChip = find.byKey(const ValueKey('jumpChip_section_vespers'));
      await tester.ensureVisible(vespersChip);
      await tester.pumpAndSettle();
      await tester.tap(vespersChip);
      await tester.pumpAndSettle();
      expect(container.read(readerFocusModeProvider), isTrue);
    });
  });
}
