import 'dart:async';
import 'dart:convert';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/launch.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/share.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeEnv implements InstallEnv {
  @override
  String get userAgent => 'Mozilla/5.0';
  @override
  String get platform => 'Linux';
  @override
  int get maxTouchPoints => 0;
  @override
  bool get isStandalone => false;
  @override
  bool get hasDeferredPrompt => false;
  @override
  bool get installedEventReceived => false;
  @override
  void clearInstalledSessionFlag() {}
  @override
  Future<bool> promptInstall() async => false;
  @override
  Map<String, dynamic>? readJson(String key) => null;
  @override
  void writeJson(String key, Map<String, dynamic> data) {}
  @override
  void remove(String key) {}
  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
}

const _sampleReadings = {
  'dateIso': '2026-11-08',
  'copticDateAr': '٢٩ بابة ١٧٤٣',
  'copticDateEn': '29 Baba 1743',
  'titleAr': 'أحد التكريس',
  'titleEn': 'Consecration Sunday',
  'sections': [
    {
      'key': 'gospel',
      'titleAr': 'الإنجيل',
      'titleEn': 'Gospel',
      'readings': [
        {
          'titleAr': 'فصل من بشارة معلمنا يوحنا',
          'titleEn': 'John 15',
          'refAr': 'يو ١٥ : ١ - ٥',
          'refEn': 'John 15:1-5',
          'introAr': '',
          'introEn': '',
          'textAr': 'أنا الكرمة الحقيقية وأبي الكرام.',
          'textEn': 'I am the true vine.',
          'conclusionAr': '',
          'conclusionEn': '',
        },
      ],
    },
  ],
  'source': 'api.katameros.app',
  'bibleAr': 'Van Dyck',
  'bibleEn': 'refs-only',
};

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('whatsappShareUri', () {
    test('produces clean https://wa.me/ URL with canonical path and zero tracking params', () {
      final uri = whatsappShareUri(title: 'القداس القادم', path: '/mass-schedule');
      expect(uri.scheme, 'https');
      expect(uri.host, 'wa.me');
      expect(uri.path, '/');
      final text = uri.queryParameters['text'];
      expect(text, isNotNull);
      expect(text, contains('القداس القادم'));
      expect(text, contains('https://maximos-domadios-church.web.app/mass-schedule'));
      expect(text, isNot(contains('src=')));
      expect(text, isNot(contains('utm_')));
    });

    test('normalizes missing leading slash and trailing origin slash', () {
      final uri = whatsappShareUri(
        title: '',
        path: 'readings/2026-11-08?tab=katameros',
        origin: 'https://maximos-domadios-church.web.app/',
      );
      expect(uri.queryParameters['text'], 'https://maximos-domadios-church.web.app/readings/2026-11-08?tab=katameros');
    });

    test('includes optional parishName when provided', () {
      final uri = whatsappShareUri(
        title: 'مواعيد القداسات',
        parishName: 'كنيسة مكسيموس ودوماديوس',
        path: '/mass-schedule',
      );
      expect(
        uri.queryParameters['text'],
        'مواعيد القداسات\nكنيسة مكسيموس ودوماديوس\n$kCanonicalOrigin/mass-schedule',
      );
    });

    test('enforces kWhatsAppSafeUriLength (1800) on long Katameros passages while preserving header, parishName, and canonical URL', () {
      const parish = 'كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود';
      final longPassage = formatPassageShareText(
        title: 'فصل من بشارة معلمنا يوحنا',
        ref: 'يو ١٥ : ١ - ٢٧',
        intro: 'مقدمة القراءة اليومية من القطمارس القبطي.',
        text: List.filled(
          45,
          'أنا الكرمة الحقيقية وأبي الكرام كل غصن فيّ لا يأتي بثمر ينزعه وكل ما يأتي بثمر ينقيه ليأتي بثمر أكثر.',
        ).join(' '),
        conclusion: 'والمجد لله دائمًا أبديًا آمين.',
        parishName: parish,
        path: '/readings/2026-11-08?tab=katameros',
      );
      final rawCheck = checkWhatsAppShareUri(longPassage);
      expect(rawCheck.exceedsLimit, isTrue);
      expect(rawCheck.encodedLength, greaterThan(kWhatsAppSafeUriLength));

      final uri = whatsappShareUri(
        title: 'الإنجيل',
        text: longPassage,
        parishName: parish,
        path: '/readings/2026-11-08?tab=katameros',
      );
      expect(uri.toString().length, lessThanOrEqualTo(kWhatsAppSafeUriLength));
      final payload = uri.queryParameters['text']!;
      expect(payload, startsWith('فصل من بشارة معلمنا يوحنا — يو \u206615 : 1 - 27\u2069\n\n'));
      expect(payload, contains('…'));
      expect(payload, contains(parish));
      expect(payload, endsWith('$kCanonicalOrigin/readings/2026-11-08?tab=katameros'));
      expect(payload, isNot(contains('utm_')));
      expect(payload, isNot(contains('src=')));
    });

    test('truncates over-budget verse cleanly with closing guillemet while preserving ref, parishName, and URL', () {
      const parish = 'كنيسة مكسيموس ودوماديوس';
      final longVerse = formatVerseShareText(
        verse: List.filled(40, 'الرب نوري وخلاصي ممن أخاف الرب حصن حياتي ممن أرتعب').join(' '),
        ref: 'مز ٢٧: ١',
        parishName: parish,
        path: '/readings/2026-11-08?tab=verse',
      );
      final uri = whatsappShareUri(
        title: '',
        text: longVerse,
        parishName: parish,
        path: '/readings/2026-11-08?tab=verse',
      );
      expect(uri.toString().length, lessThanOrEqualTo(kWhatsAppSafeUriLength));
      final payload = uri.queryParameters['text']!;
      expect(payload, startsWith('«'));
      expect(payload, contains('…»'));
      expect(payload, contains('مز \u206627: 1\u2069'));
      expect(payload, contains(parish));
      expect(payload, endsWith('$kCanonicalOrigin/readings/2026-11-08?tab=verse'));
    });

    test('truncates long two-paragraph verse while preserving ref, parishName, URL, and body blank lines', () {
      const parish = 'كنيسة مكسيموس ودوماديوس';
      final longFirstPara = List.filled(35, 'الرب نوري وخلاصي ممن أخاف الرب حصن حياتي ممن أرتعب').join(' ');
      final secondPara = List.filled(10, 'وإن نزل عليّ جيش لا يخاف قلبي').join(' ');
      final overBudgetFirst = formatVerseShareText(
        verse: '$longFirstPara\n\n$secondPara',
        ref: 'مز ٢٧: ١-٣',
        parishName: parish,
        path: '/readings/2026-11-08?tab=verse',
      );
      final uri1 = whatsappShareUri(
        title: '',
        text: overBudgetFirst,
        parishName: parish,
        path: '/readings/2026-11-08?tab=verse',
      );
      expect(uri1.toString().length, lessThanOrEqualTo(kWhatsAppSafeUriLength));
      final payload1 = uri1.queryParameters['text']!;
      expect(payload1, startsWith('«'));
      expect(payload1, contains('…»\nمز \u206627: 1-3\u2069\n$parish\n$kCanonicalOrigin/readings/2026-11-08?tab=verse'));

      const shortFirstPara = 'الرب نوري وخلاصي ممن أخاف.';
      final cutInSecond = formatVerseShareText(
        verse: '$shortFirstPara\n\n$longFirstPara',
        ref: 'مز ٢٧: ١-٣',
        parishName: parish,
        path: '/readings/2026-11-08?tab=verse',
      );
      final uri2 = whatsappShareUri(
        title: '',
        text: cutInSecond,
        parishName: parish,
        path: '/readings/2026-11-08?tab=verse',
      );
      expect(uri2.toString().length, lessThanOrEqualTo(kWhatsAppSafeUriLength));
      final payload2 = uri2.queryParameters['text']!;
      expect(payload2, startsWith('«$shortFirstPara\n\n'));
      expect(payload2, contains('…»\nمز \u206627: 1-3\u2069\n$parish\n$kCanonicalOrigin/readings/2026-11-08?tab=verse'));
    });

    test('does not mistake a short quoted verse line for a parish signature when parishName is omitted', () {
      final overBudgetNoParish = formatVerseShareText(
        verse: '${List.filled(35, 'الرب نوري').join(' ')}\n\nآية قصيرة',
        path: '/readings/2026-11-08?tab=verse',
      );
      final uri = whatsappShareUri(title: '', text: overBudgetNoParish, path: '/readings/2026-11-08?tab=verse');
      expect(uri.toString().length, lessThanOrEqualTo(kWhatsAppSafeUriLength));
      final payload = uri.queryParameters['text']!;
      expect(payload, contains('…»\n$kCanonicalOrigin/readings/2026-11-08?tab=verse'));
    });
  });

  group('formatVerseShareText & formatPassageShareText (#110, #121)', () {
    test('formatVerseShareText wraps verse in guillemets with BiDi-isolated Western ref, optional parishName, and canonical URL', () {
      final text = formatVerseShareText(
        verse: 'كُنْ أَمِينًا إِلَى الْمَوْتِ',
        ref: 'رؤ ٢: ١٠',
        path: '/readings/2026-11-08?tab=verse',
      );
      expect(
        text,
        '«كُنْ أَمِينًا إِلَى الْمَوْتِ»\nرؤ \u20662: 10\u2069\n$kCanonicalOrigin/readings/2026-11-08?tab=verse',
      );
      expect(text, isNot(contains('utm_')));
      expect(text, isNot(contains('src=')));

      final branded = formatVerseShareText(
        verse: 'كُنْ أَمِينًا إِلَى الْمَوْتِ',
        ref: 'رؤ ٢: ١٠',
        parishName: 'كنيسة مكسيموس ودوماديوس',
        path: '/readings/2026-11-08?tab=verse',
      );
      expect(
        branded,
        '«كُنْ أَمِينًا إِلَى الْمَوْتِ»\nرؤ \u20662: 10\u2069\nكنيسة مكسيموس ودوماديوس\n$kCanonicalOrigin/readings/2026-11-08?tab=verse',
      );
    });

    test('formatVerseShareText omits empty ref and strips redundant guillemets', () {
      final text = formatVerseShareText(
        verse: '«أنا هو نور العالم»',
        ref: '   ',
        path: 'readings/2026-11-08?tab=verse',
        origin: 'https://maximos-domadios-church.web.app/',
      );
      expect(text, '«أنا هو نور العالم»\n$kCanonicalOrigin/readings/2026-11-08?tab=verse');
    });

    test('formatPassageShareText builds clean passage copy with BiDi-isolated Western ref, optional parts, parishName, and URL', () {
      final full = formatPassageShareText(
        title: 'الإنجيل',
        ref: 'يو ١٥ : ١ - ٥',
        intro: 'مقدمة',
        text: 'أنا الكرمة الحقيقية وأبي الكرام.',
        conclusion: 'والمجد لله دائماً',
        parishName: 'كنيسة مكسيموس ودوماديوس',
        path: '/readings/2026-11-08?tab=katameros',
      );
      expect(
        full,
        'الإنجيل — يو \u206615 : 1 - 5\u2069\n\n'
        'مقدمة\n\n'
        'أنا الكرمة الحقيقية وأبي الكرام.\n\n'
        'والمجد لله دائماً\n\n'
        'كنيسة مكسيموس ودوماديوس\n\n'
        '$kCanonicalOrigin/readings/2026-11-08?tab=katameros',
      );
    });
  });

  group('WhatsApp share buttons', () {
    List<String> captureLaunched(WidgetTester tester) {
      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments;
        if (args is Map && args['url'] is String) launched.add(args['url'] as String);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      return launched;
    }

    testWidgets('NextMassCard shares /mass-schedule without overflow at 320px', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final launched = captureLaunched(tester);
      final now = CairoTime.at(2026, 11, 22, 6 * 60);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            liturgiesProvider.overrideWithValue(
              const AsyncData([
                Liturgy(
                  id: 'm1',
                  type: 'mass',
                  nameAr: 'القداس الأول',
                  nameEn: 'First Liturgy',
                  weekday: 7,
                  start: '07:00',
                  end: '09:00',
                ),
              ]),
            ),
            seasonsProvider.overrideWithValue(const AsyncData([])),
            nowProvider.overrideWithValue(AsyncData(now)),
            settingsProvider.overrideWithValue(
              const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
            ),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: SingleChildScrollView(child: NextMassCard())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final btn = find.byKey(const Key('nextMassWhatsappShare'));
      expect(btn, findsOneWidget);
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pump();

      expect(launched, hasLength(1));
      final launchedUri = Uri.parse(launched.single);
      expect(launchedUri.host, 'wa.me');
      expect(launchedUri.queryParameters['text'], contains('كنيسة'));
      expect(launchedUri.queryParameters['text'], contains('\u2066'));
      expect(launchedUri.queryParameters['text'], contains('https://maximos-domadios-church.web.app/mass-schedule'));
      expect(launchedUri.queryParameters['text'], isNot(contains('src=')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('NextMassCard uses nextPrayer label when next service is not a mass', (tester) async {
      final launched = captureLaunched(tester);
      final now = CairoTime.at(2026, 11, 22, 14 * 60);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            liturgiesProvider.overrideWithValue(
              const AsyncData([
                Liturgy(
                  id: 'v1',
                  type: 'vespers',
                  nameAr: 'عشية',
                  nameEn: 'Vespers',
                  weekday: 7,
                  start: '18:00',
                  end: '19:30',
                  seasonKey: 'revival_maximus',
                ),
              ]),
            ),
            seasonsProvider.overrideWithValue(
              AsyncData([
                Season(
                  id: 'rev',
                  key: 'revival_maximus',
                  nameAr: 'نهضة',
                  nameEn: 'Revival',
                  active: true,
                  replacesRegular: false,
                  startsAt: CairoTime.at(2026, 11, 20, 0),
                  endsAt: CairoTime.at(2026, 11, 25, 23),
                ),
              ]),
            ),
            nowProvider.overrideWithValue(AsyncData(now)),
            settingsProvider.overrideWithValue(
              const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
            ),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: SingleChildScrollView(child: NextMassCard())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('nextMassWhatsappShare')));
      await tester.tap(find.byKey(const Key('nextMassWhatsappShare')));
      await tester.pump();

      final launchedUri = Uri.parse(launched.single);
      expect(launchedUri.queryParameters['text'], startsWith('الصلاة القادمة — عشية\n'));
    });

    testWidgets('MassSchedulePage shares /mass-schedule without overflow at 320px', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final launched = captureLaunched(tester);
      final now = CairoTime.at(2026, 11, 22, 6 * 60);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            liturgiesProvider.overrideWithValue(
              const AsyncData([
                Liturgy(
                  id: 'm1',
                  type: 'mass',
                  nameAr: 'القداس الأول',
                  nameEn: 'First Liturgy',
                  weekday: 7,
                  start: '07:00',
                  end: '09:00',
                ),
              ]),
            ),
            seasonsProvider.overrideWithValue(const AsyncData([])),
            nowProvider.overrideWithValue(AsyncData(now)),
            settingsProvider.overrideWithValue(
              const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
            ),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: MassSchedulePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('scheduleWhatsappShare')), findsOneWidget);
      final btn = find.byKey(const Key('nextMassWhatsappShare'));
      expect(btn, findsOneWidget);
      await tester.ensureVisible(btn);
      await tester.pumpAndSettle();
      await tester.tap(btn);
      await tester.pump();

      expect(launched, hasLength(1));
      final launchedUri = Uri.parse(launched.single);
      expect(launchedUri.host, 'wa.me');
      expect(launchedUri.queryParameters['text'], contains('https://maximos-domadios-church.web.app/mass-schedule'));
      expect(launchedUri.queryParameters['text'], isNot(contains('utm_')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('MassSchedulePage falls back to scheduleWhatsappShare when seasonsProvider fails', (tester) async {
      final launched = captureLaunched(tester);
      final now = CairoTime.at(2026, 11, 22, 6 * 60);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            liturgiesProvider.overrideWithValue(
              const AsyncData([
                Liturgy(
                  id: 'm1',
                  type: 'mass',
                  nameAr: 'القداس الأول',
                  nameEn: 'First Liturgy',
                  weekday: 7,
                  start: '07:00',
                  end: '09:00',
                ),
              ]),
            ),
            seasonsProvider.overrideWithValue(AsyncError<List<Season>>(StateError('offline'), StackTrace.empty)),
            nowProvider.overrideWithValue(AsyncData(now)),
            settingsProvider.overrideWithValue(
              const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
            ),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: MassSchedulePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('nextMassWhatsappShare')), findsNothing);
      final fallback = find.byKey(const Key('scheduleWhatsappShare'));
      expect(fallback, findsOneWidget);
      await tester.ensureVisible(fallback);
      await tester.tap(fallback);
      await tester.pump();
      expect(launched, hasLength(1));
      expect(Uri.parse(launched.single).queryParameters['text'], contains('https://maximos-domadios-church.web.app/mass-schedule'));
    });

    testWidgets('ReadingsPage shares /readings/:date without overflow at 320px', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings),
      });
      final launched = captureLaunched(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installEnvProvider.overrideWithValue(_FakeEnv()),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      final btn = find.byKey(const Key('readingsWhatsappShare'));
      expect(btn, findsOneWidget);
      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(launched, hasLength(1));
      final launchedUri = Uri.parse(launched.single);
      expect(launchedUri.host, 'wa.me');
      expect(
        launchedUri.queryParameters['text'],
        contains('https://maximos-domadios-church.web.app/readings/2026-11-08?tab=katameros'),
      );
      expect(launchedUri.queryParameters['text'], isNot(contains('src=')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('ReadingsPage Verse tab shares /readings/:date?tab=verse and uses filled whatsappGreen contrast',
        (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings),
      });
      final launched = captureLaunched(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installEnvProvider.overrideWithValue(_FakeEnv()),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(
              const Locale('ar'),
              palette: ThemePresets.palettes[ThemePresets.holyWeek]!,
              key: ThemePresets.holyWeek,
            ),
            home: const Scaffold(
              body: ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('dailyVerseWhatsappButton')), findsOneWidget);
      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      final verseBtn = find.byKey(const Key('readingsWhatsappShare'));
      expect(verseBtn, findsOneWidget);
      final waIcon = tester.widget<Icon>(find.descendant(of: verseBtn, matching: find.byType(Icon)));
      expect(waIcon.color, whatsappGreen);
      await tester.tap(verseBtn);
      await tester.pumpAndSettle();

      expect(launched, hasLength(1));
      final launchedUri = Uri.parse(launched.single);
      expect(launchedUri.host, 'wa.me');
      final sharedWaText = launchedUri.queryParameters['text'] ?? '';
      expect(sharedWaText, contains('https://maximos-domadios-church.web.app/readings/2026-11-08?tab=verse'));
      // #110: Verse tab WhatsApp share must include the actual verse text and reference.
      expect(sharedWaText, contains('«'));
      expect(sharedWaText, isNot(contains('src=')));
      expect(tester.takeException(), isNull);
    });
  });

  group('Native share sheet with clipboard fallback (#110, #118)', () {
    testWidgets('ReadingsPage verse share includes verse text, ref, and URL on native share and fallback copy',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings),
      });
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      final nativeCalls = <({String title, String text, String? url})>[];
      debugNativeShare = ({required String title, required String text, String? url}) async {
        nativeCalls.add((title: title, text: text, url: url));
        return ShareOutcome.shared;
      };
      addTearDown(() => debugNativeShare = null);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installEnvProvider.overrideWithValue(_FakeEnv()),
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
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(
              body: ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('shareVerseButton')), findsNothing);
      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shareReadingButton')));
      await tester.pumpAndSettle();

      expect(nativeCalls, hasLength(1));
      const expectedVerseShare =
          '«كُنْ أَمِينًا إِلَى الْمَوْتِ»\nرؤ \u20662: 10\u2069\nكنيسة مكسيموس ودوماديوس\n$kCanonicalOrigin/readings/2026-11-08?tab=verse';
      expect(nativeCalls.single.text, expectedVerseShare);
      // Native share succeeded: clipboard stays untouched.
      expect(copied, isEmpty);

      // User cancels native share -> does not overwrite clipboard automatically,
      // and offers an explicit Copy action in the SnackBar.
      debugNativeShare = ({required String title, required String text, String? url}) async => ShareOutcome.cancelled;
      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shareReadingButton')));
      await tester.pumpAndSettle();
      expect(copied, isEmpty);
      expect(find.text('لم تكتمل المشاركة'), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(SnackBar), matching: find.text('نسخ')));
      await tester.pumpAndSettle();
      expect(copied.single, expectedVerseShare);
      copied.clear();

      // Native share unavailable -> falls back cleanly to clipboard copy.
      debugNativeShare = ({required String title, required String text, String? url}) async => null;
      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shareReadingButton')));
      await tester.pumpAndSettle();
      expect(copied.single, expectedVerseShare);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ShareLinkButton invokes native share when supported and falls back to clipboard when unavailable',
        (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      final nativeCalls = <({String title, String text, String? url})>[];
      debugNativeShare = ({required String title, required String text, String? url}) async {
        nativeCalls.add((title: title, text: text, url: url));
        return ShareOutcome.shared;
      };
      addTearDown(() => debugNativeShare = null);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          home: const Scaffold(
            body: ShareLinkButton(
              url: '$kCanonicalOrigin/about/priests/fr-mina?lang=en',
              title: 'Fr. Mina',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(ShareLinkButton));
      await tester.pump();
      expect(nativeCalls, hasLength(1));
      expect(nativeCalls.single.title, 'Fr. Mina');
      expect(nativeCalls.single.url, '$kCanonicalOrigin/about/priests/fr-mina?lang=en');
      expect(copied, isEmpty);

      debugNativeShare = null;
      await tester.tap(find.byType(ShareLinkButton));
      await tester.pump();
      expect(copied, ['$kCanonicalOrigin/about/priests/fr-mina?lang=en']);
      expect(find.text('Link copied'), findsOneWidget);
    });

    testWidgets('Android ACTION_SEND MethodChannel shares text and falls back to clipboard when false',
        (tester) async {
      debugIsAndroidShare = () => true;
      addTearDown(() => debugIsAndroidShare = null);

      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      var allowNative = true;
      final deviceCalls = <Map<dynamic, dynamic>>[];
      const deviceChannel = MethodChannel('church_portal/device');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(deviceChannel, (call) async {
        if (call.method == 'shareText') {
          deviceCalls.add(Map<dynamic, dynamic>.from(call.arguments as Map));
          return allowNative;
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(deviceChannel, null));

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('ar')),
          home: const Scaffold(
            body: ShareLinkButton(
              url: '$kCanonicalOrigin/about/priests/fr-mina',
              title: 'أبونا مينا',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(ShareLinkButton));
      await tester.pump();
      expect(deviceCalls, hasLength(1));
      expect(deviceCalls.single['text'], 'أبونا مينا\n$kCanonicalOrigin/about/priests/fr-mina');
      expect(deviceCalls.single['subject'], 'أبونا مينا');
      expect(copied, isEmpty);

      allowNative = false;
      await tester.tap(find.byType(ShareLinkButton));
      await tester.pump();
      expect(copied, ['$kCanonicalOrigin/about/priests/fr-mina']);
      expect(find.text('تم نسخ الرابط'), findsOneWidget);
    });

    test('webSharePayload avoids duplicating url or title inside text', () {
      const url = '$kCanonicalOrigin/about/priests/fr-mina';
      expect(
        webSharePayload(title: 'أبونا مينا', text: 'أبونا مينا\n$url', url: url),
        {'title': 'أبونا مينا', 'url': url},
      );
      expect(
        webSharePayload(
          title: 'آية اليوم',
          text: '«كُنْ أَمِينًا»\nرؤ ٢: ١٠\n$kCanonicalOrigin/readings/2026-11-08?tab=verse',
          url: '$kCanonicalOrigin/readings/2026-11-08?tab=verse',
        ),
        {
          'title': 'آية اليوم',
          'text': '«كُنْ أَمِينًا»\nرؤ ٢: ١٠',
          'url': '$kCanonicalOrigin/readings/2026-11-08?tab=verse',
        },
      );
      expect(
        webSharePayload(title: 'آية اليوم', text: '«كُنْ أَمِينًا»\nرؤ ٢: ١٠\n$kCanonicalOrigin/readings'),
        {'title': 'آية اليوم', 'text': '«كُنْ أَمِينًا»\nرؤ ٢: ١٠\n$kCanonicalOrigin/readings'},
      );
    });

    testWidgets('shareParishName applies bilingual fallback in Arabic and English before appShort', (tester) async {
      late String arFallback;
      late String arEmpty;
      late String enFallback;

      Future<String> eval(Locale locale, ChurchSettings s) async {
        late String out;
        await tester.pumpWidget(MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Builder(builder: (context) {
            out = shareParishName(context, s);
            return const SizedBox.shrink();
          }),
        ));
        return out;
      }

      arFallback = await eval(
        const Locale('ar'),
        const ChurchSettings(nameAr: '   ', nameEn: 'St. Maximus Parish', addressAr: '', addressEn: ''),
      );
      arEmpty = await eval(
        const Locale('ar'),
        const ChurchSettings(nameAr: '  ', nameEn: '', addressAr: '', addressEn: ''),
      );
      enFallback = await eval(
        const Locale('en'),
        const ChurchSettings(nameAr: 'كنيسة مكسيموس', nameEn: '  ', addressAr: '', addressEn: ''),
      );

      expect(arFallback, 'St. Maximus Parish');
      expect(arEmpty, 'كنيسة مكسيموس ودوماديوس');
      expect(enFallback, 'كنيسة مكسيموس');
    });

    testWidgets('ReadingsPage passage copy/share updates parish name when settingsProvider emits later', (tester) async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings),
      });
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      final settingsCtrl = StreamController<ChurchSettings>.broadcast();
      addTearDown(settingsCtrl.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installEnvProvider.overrideWithValue(_FakeEnv()),
            settingsProvider.overrideWith(
              () => HydratedStreamNotifier<ChurchSettings>.fromStream((_) => settingsCtrl.stream),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const updatedParish = 'كنيسة القديسين مكسيموس ودوماديوس بالعصافرة';
      settingsCtrl.add(const ChurchSettings(nameAr: updatedParish, nameEn: 'St. Maximus', addressAr: '', addressEn: ''));
      await tester.pumpAndSettle();

      final passage = find.textContaining('أنا الكرمة الحقيقية وأبي الكرام.');
      expect(passage, findsOneWidget);
      await tester.ensureVisible(passage);
      await tester.longPress(passage);
      await tester.pumpAndSettle();
      await tester.tap(find.text('نسخ'));
      await tester.pumpAndSettle();

      expect(copied, hasLength(1));
      expect(copied.single, contains(updatedParish));
      expect(tester.takeException(), isNull);
    });
  });
}
