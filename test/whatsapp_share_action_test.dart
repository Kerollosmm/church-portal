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
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/pages/news_page.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeInstallEnv implements InstallEnv {
  @override
  String get userAgent => 'Mozilla/5.0 (X11; Linux x86_64)';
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

List<String> _captureLaunchedUrls(WidgetTester tester) {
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

List<String> _captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return copied;
}

Widget _rtlTestApp(
  Widget body, {
  List<Override> overrides = const [],
  double textScale = 1.0,
}) =>
    ProviderScope(
      key: UniqueKey(),
      overrides: overrides,
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('ar')),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(body: body),
      ),
    );

void _expectTouchTargetAndArabicSemantics(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  final size = tester.getSize(finder);
  expect(size.width, greaterThanOrEqualTo(48));
  expect(size.height, greaterThanOrEqualTo(48));
  final semantics = tester.getSemantics(finder);
  expect(semantics.label, contains('مشاركة على واتساب'));
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Pure Dart share helpers', () {
    test('formatNewsShareText normalizes Western numerals, truncates long body, and omits tracking params', () {
      final longBody = List.filled(40, 'اجتماع عام الساعة ٧:٣٠ مساءً في القاعة رقم ٢').join(' ');
      final text = formatNewsShareText(
        title: 'تنويه هام ٢٠٢٦',
        body: longBody,
        path: '/news',
      );
      expect(text, startsWith('تنويه هام 2026\n'));
      expect(text, contains('7:30'));
      expect(text, contains('…'));
      expect(text, endsWith('$kCanonicalOrigin/news'));
      expect(RegExp(r'[\u0660-\u0669]').hasMatch(text), isFalse);
      expect(text, isNot(contains('utm_')));
      expect(text, isNot(contains('src=')));
    });

    test('formatNewsShareText preserves resolved internal link path', () {
      final text = formatNewsShareText(
        title: 'نهضة القديسين',
        body: 'تبدأ النهضة يوم الجمعة 15 يناير.',
        path: '/mass-schedule?season=1',
      );
      expect(text, endsWith('$kCanonicalOrigin/mass-schedule?season=1'));
      expect(text, isNot(contains('utm_')));
    });

    test('formatPassageWhatsappText bounds long Arabic Katameros and Synaxarium passages to <= 1800 URI chars', () {
      final longArabic = List.filled(80, 'في البدء كان الكلمة والكلمة كان عند الله وكان الكلمة الله.').join(' ');
      const canonicalPath = '/readings/2026-11-08?tab=katameros';
      final payload = formatPassageWhatsappText(
        title: 'إنجيل القداس',
        ref: 'يو 1: 1-14',
        intro: 'فصل من بشارة معلمنا يوحنا البشير',
        text: longArabic,
        conclusion: 'والمجد لله دائماً',
        path: canonicalPath,
      );
      final uri = whatsappShareUri(title: 'إنجيل القداس', path: canonicalPath, text: payload);
      expect(uri.scheme, 'https');
      expect(uri.host, 'wa.me');
      expect(uri.toString().length, lessThanOrEqualTo(kMaxWhatsappUriLength));
      final decoded = uri.queryParameters['text']!;
      expect(decoded, contains('إنجيل القداس — يو \u20661: 1-14\u2069'));
      expect(decoded, contains('…'));
      expect(decoded, endsWith('$kCanonicalOrigin$canonicalPath'));
      expect(decoded, isNot(contains('utm_')));
    });

    test('whatsappShareUri bounds arbitrary oversized custom text while keeping trailing canonical URL', () {
      final hugeText = '${List.filled(100, 'نص طويل جداً للمشاركة على واتساب').join(' ')}\n$kCanonicalOrigin/readings/2026-11-08';
      final uri = whatsappShareUri(title: 'قراءات', path: '/readings/2026-11-08', text: hugeText);
      expect(uri.toString().length, lessThanOrEqualTo(kMaxWhatsappUriLength));
      expect(uri.queryParameters['text'], endsWith('$kCanonicalOrigin/readings/2026-11-08'));
    });
  });

  group('1-tap WhatsAppShareAction across daily parish surfaces', () {
    testWidgets('Home Hero Verse and TopEventCard launch wa.me directly at 360px & 1.3x text scale', (tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final launched = _captureLaunchedUrls(tester);
      final copied = _captureClipboard(tester);
      // Simulate desktop web where navigator.share is unsupported (returns null).
      debugNativeShare = ({required String title, required String text, String? url}) async => null;
      addTearDown(() => debugNativeShare = null);

      final now = CairoTime.at(2026, 11, 22, 9 * 60);
      final dayEvent = DayEvent(
        id: 'ev1',
        titleAr: 'نهضة القديسين مكسيموس ودوماديوس',
        titleEn: 'Saints Revival',
        start: '18:00',
        end: '20:30',
        date: now,
      );
      final overrides = <Override>[
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        nowProvider.overrideWithValue(AsyncData(now)),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        settingsProvider.overrideWithValue(
          const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'العصافرة', addressEn: 'Asafra')),
        ),
        dailyVersesProvider.overrideWithValue(
          const AsyncData([
            Verse(textAr: 'الرب نوري وخلاصي ممن أخاف', refAr: 'مز 27: 1', textEn: 'The Lord is my light', refEn: 'Ps 27:1'),
          ]),
        ),
        liturgiesProvider.overrideWithValue(const AsyncData([])),
        seasonsProvider.overrideWithValue(const AsyncData([])),
        topEventProvider.overrideWithValue(
          TopEvent(kind: TopEventKind.church, titleAr: dayEvent.titleAr, titleEn: dayEvent.titleEn, event: dayEvent),
        ),
        alertsProvider.overrideWithValue(const AsyncData([])),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ];

      await tester.pumpWidget(_rtlTestApp(const HomePage(), overrides: overrides, textScale: 1.3));
      await tester.pumpAndSettle();

      final heroWa = find.byKey(const Key('heroVerseWhatsappShare'));
      await tester.ensureVisible(heroWa);
      await tester.pumpAndSettle();
      _expectTouchTargetAndArabicSemantics(tester, heroWa);
      await tester.tap(heroWa);
      await tester.pump();
      expect(launched, hasLength(1));
      expect(Uri.parse(launched.last).host, 'wa.me');
      expect(Uri.parse(launched.last).queryParameters['text'], contains('الرب نوري وخلاصي'));
      expect(copied, isEmpty);

      // Secondary share button continues to fall back to clipboard copy on desktop web.
      final heroShare = find.byKey(const Key('heroVerseShareButton'));
      await tester.tap(heroShare);
      await tester.pumpAndSettle();
      expect(copied, hasLength(1));

      final topWa = find.byKey(const Key('topEventWhatsappShare'));
      await tester.ensureVisible(topWa);
      await tester.pumpAndSettle();
      _expectTouchTargetAndArabicSemantics(tester, topWa);
      await tester.tap(topWa);
      await tester.pump();
      expect(launched, hasLength(2));
      expect(Uri.parse(launched.last).host, 'wa.me');
      expect(Uri.parse(launched.last).queryParameters['text'], contains('نهضة القديسين'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('LiturgyCard and MassSchedulePage header share active view in normal state at 360px & 1.3x',
        (tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final launched = _captureLaunchedUrls(tester);
      final copied = _captureClipboard(tester);
      debugNativeShare = ({required String title, required String text, String? url}) async => null;
      addTearDown(() => debugNativeShare = null);

      final now = CairoTime.at(2026, 11, 22, 6 * 60);
      final overrides = <Override>[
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
              placeAr: 'الكنيسة الكبرى',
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
      ];

      await tester.pumpWidget(_rtlTestApp(const MassSchedulePage(), overrides: overrides, textScale: 1.3));
      await tester.pumpAndSettle();

      // Normal loaded state shows always-visible scheduleWhatsappShare in header.
      final headerWa = find.byKey(const Key('scheduleWhatsappShare'));
      await tester.ensureVisible(headerWa);
      await tester.pumpAndSettle();
      _expectTouchTargetAndArabicSemantics(tester, headerWa);
      await tester.tap(headerWa);
      await tester.pump();
      expect(launched, hasLength(1));
      expect(Uri.parse(launched.last).queryParameters['text'], contains('$kCanonicalOrigin/mass-schedule'));

      // Individual LiturgyCard 1-tap WhatsApp action preserves ?highlight=<id>.
      final cardWa = find.byKey(const ValueKey('liturgyWhatsappShare-m1'));
      await tester.ensureVisible(cardWa);
      await tester.pumpAndSettle();
      _expectTouchTargetAndArabicSemantics(tester, cardWa);
      await tester.tap(cardWa);
      await tester.pump();
      expect(launched, hasLength(2));
      expect(Uri.parse(launched.last).queryParameters['text'], contains('highlight=m1'));

      // Secondary CompactShareButton still works.
      final cardShare = find.byKey(const ValueKey('liturgyShare-m1'));
      await tester.ensureVisible(cardShare);
      await tester.pumpAndSettle();
      await tester.tap(cardShare);
      await tester.pumpAndSettle();
      expect(copied, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('MassSchedulePage weekly All-tab share URL preserves ?season=0 during an active replacing season',
        (tester) async {
      final launched = _captureLaunchedUrls(tester);
      final now = CairoTime.at(2026, 4, 9, 10 * 60);
      final replacingSeason = Season(
        id: 'holy-week',
        key: 'holy-week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: DateTime.utc(2026, 4, 5),
        endsAt: DateTime.utc(2026, 4, 13),
        replacesRegular: true,
      );
      final overrides = <Override>[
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
        seasonsProvider.overrideWithValue(AsyncData([replacingSeason])),
        nowProvider.overrideWithValue(AsyncData(now)),
        settingsProvider.overrideWithValue(
          const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
        ),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ];

      await tester.pumpWidget(_rtlTestApp(const MassSchedulePage(initialSeason: '0'), overrides: overrides));
      await tester.pumpAndSettle();

      final headerWa = find.byKey(const Key('scheduleWhatsappShare'));
      await tester.ensureVisible(headerWa);
      await tester.pumpAndSettle();
      await tester.tap(headerWa);
      await tester.pump();
      expect(launched, hasLength(1));
      expect(Uri.parse(launched.last).queryParameters['text'], contains('$kCanonicalOrigin/mass-schedule?season=0'));
    });

    testWidgets('Readings Verse card, Katameros & Synaxarium cards, and passage menu launch bounded wa.me URIs',
        (tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final longText = List.filled(25, 'أنا هو الراعي الصالح والراعي الصالح يبذل نفسه عن الخراف.').join(' ');
      final readingsJson = {
        'dateIso': '2026-11-08',
        'copticDateAr': '29 بابة 1743',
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
                'titleAr': 'فصل من بشارة يوحنا',
                'titleEn': 'John 10',
                'refAr': 'يو 10: 11-16',
                'refEn': 'John 10:11-16',
                'introAr': '',
                'introEn': '',
                'textAr': longText,
                'textEn': 'I am the good shepherd.',
                'conclusionAr': '',
                'conclusionEn': '',
              },
            ],
          },
          {
            'key': 'synaxarium',
            'titleAr': 'السنكسار',
            'titleEn': 'Synaxarium',
            'readings': [
              {
                'titleAr': 'استشهاد القديس مارمينا العجايبي',
                'titleEn': 'Martyrdom of St. Mina',
                'refAr': '15 هاتور',
                'refEn': '15 Hathor',
                'introAr': '',
                'introEn': '',
                'textAr': longText,
                'textEn': 'On this day...',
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
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(readingsJson)});

      final launched = _captureLaunchedUrls(tester);
      final overrides = <Override>[
        installEnvProvider.overrideWithValue(_FakeInstallEnv()),
        dailyVersesProvider.overrideWithValue(
          const AsyncData([
            Verse(textAr: 'كن أميناً إلى الموت', refAr: 'رؤ 2: 10', textEn: 'Be faithful', refEn: 'Rev 2:10'),
          ]),
        ),
      ];

      await tester.pumpWidget(
        _rtlTestApp(const ReadingsPage(dateIso: '2026-11-08'), overrides: overrides, textScale: 1.3),
      );
      await tester.pumpAndSettle();

      // 1. Katameros Gospel passage card 1-tap WhatsApp action.
      final gospelWa = find.byKey(const ValueKey('readingPassageWhatsapp_gospel_0'));
      await tester.ensureVisible(gospelWa);
      await tester.pumpAndSettle();
      _expectTouchTargetAndArabicSemantics(tester, gospelWa);
      await tester.tap(gospelWa);
      await tester.pump();
      expect(launched, hasLength(1));
      expect(launched.last.length, lessThanOrEqualTo(kMaxWhatsappUriLength));
      final gospelText = Uri.parse(launched.last).queryParameters['text']!;
      expect(gospelText, contains('فصل من بشارة يوحنا'));
      expect(gospelText, contains('$kCanonicalOrigin/readings/2026-11-08?tab=katameros'));

      // 2. Passage menu includes WhatsApp alongside Share and Copy.
      final gospelRect = tester.getRect(find.byKey(const ValueKey('readingPassage_gospel_0')));
      await tester.longPressAt(Offset(gospelRect.center.dx, gospelRect.top + 80));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('passageMenuWhatsappShare')), findsOneWidget);
      expect(find.byKey(const Key('passageMenuShare')), findsOneWidget);
      expect(find.byKey(const Key('passageMenuCopy')), findsOneWidget);
      await tester.tap(find.byKey(const Key('passageMenuWhatsappShare')));
      await tester.pumpAndSettle();
      expect(launched, hasLength(2));

      // 3. Synaxarium passage card 1-tap WhatsApp action.
      final synaxWa = find.byKey(const ValueKey('readingPassageWhatsapp_synaxarium_0'));
      final verticalScroll = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
      await tester.scrollUntilVisible(synaxWa, 500, scrollable: verticalScroll);
      await tester.pumpAndSettle();
      _expectTouchTargetAndArabicSemantics(tester, synaxWa);
      await tester.tap(synaxWa);
      await tester.pump();
      expect(launched, hasLength(3));
      expect(launched.last.length, lessThanOrEqualTo(kMaxWhatsappUriLength));
      expect(Uri.parse(launched.last).queryParameters['text'], contains('استشهاد القديس مارمينا'));

      // 4. Verse of the Day tab direct 1-tap WhatsApp action.
      await tester.pumpWidget(
        _rtlTestApp(const ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'), overrides: overrides, textScale: 1.3),
      );
      await tester.pumpAndSettle();
      final verseWa = find.byKey(const Key('dailyVerseWhatsappButton'));
      expect(verseWa, findsOneWidget);
      final verseWaSize = tester.getSize(verseWa);
      expect(verseWaSize.width, greaterThanOrEqualTo(48));
      expect(verseWaSize.height, greaterThanOrEqualTo(48));
      expect(tester.getSemantics(verseWa).label, contains('واتساب'));
      await tester.tap(verseWa);
      await tester.pump();
      expect(launched, hasLength(4));
      expect(Uri.parse(launched.last).queryParameters['text'], contains('كن أميناً إلى الموت'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('NewsPage _NewsCard renders 1-tap WhatsAppShareAction alongside learnMore at 360px & 1.3x',
        (tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final launched = _captureLaunchedUrls(tester);
      final copied = _captureClipboard(tester);
      debugNativeShare = ({required String title, required String text, String? url}) async => null;
      addTearDown(() => debugNativeShare = null);

      final now = CairoTime.at(2026, 11, 22, 10 * 60);
      final seed = SeedData({
        'alerts': {
          'n1': {
            'titleAr': 'تنويه مواعيد قداسات الأسبوع',
            'titleEn': 'Weekly Masses Notice',
            'bodyAr': 'يبدأ القداس الساعة 7:00 صباحاً يوم الجمعة.',
            'bodyEn': 'Mass starts at 7:00 AM Friday.',
            'link': '/mass-schedule',
            'active': true,
            'visible': true,
            'startsAt': now.subtract(const Duration(hours: 2)).toIso8601String(),
            'endsAt': now.add(const Duration(days: 3)).toIso8601String(),
          },
        },
      });
      final overrides = <Override>[
        repositoryProvider.overrideWithValue(SeedRepository(seed)),
        settingsProvider.overrideWithValue(
          const AsyncData(ChurchSettings(nameAr: 'كنيسة مكسيموس ودوماديوس العصافرة', nameEn: 'St. Maximus', addressAr: '', addressEn: '')),
        ),
        nowProvider.overrideWithValue(AsyncData(now)),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ];

      await tester.pumpWidget(_rtlTestApp(const NewsPage(), overrides: overrides, textScale: 1.3));
      await tester.pumpAndSettle();

      final newsWa = find.byKey(const ValueKey('newsWhatsappShare-n1'));
      await tester.ensureVisible(newsWa);
      await tester.pumpAndSettle();
      _expectTouchTargetAndArabicSemantics(tester, newsWa);
      await tester.tap(newsWa);
      await tester.pump();
      expect(launched, hasLength(1));
      final waText = Uri.parse(launched.last).queryParameters['text']!;
      expect(waText, contains('تنويه مواعيد قداسات الأسبوع'));
      expect(waText, contains('7:00'));
      expect(waText, contains('كنيسة مكسيموس ودوماديوس العصافرة'));
      expect(waText, endsWith('$kCanonicalOrigin/mass-schedule'));

      // Secondary share button copies to clipboard with parish branding.
      await tester.tap(find.byKey(const ValueKey('newsShare-n1')));
      await tester.pumpAndSettle();
      expect(copied, hasLength(1));
      expect(copied.single, contains('كنيسة مكسيموس ودوماديوس العصافرة'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('MassSchedulePage scheduleWhatsappShare updates parishName when settingsProvider emits later',
        (tester) async {
      final launched = _captureLaunchedUrls(tester);
      final settingsCtrl = StreamController<ChurchSettings>.broadcast();
      addTearDown(settingsCtrl.close);
      final now = CairoTime.at(2026, 11, 15, 10 * 60);
      final overrides = <Override>[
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
        seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
        nowProvider.overrideWithValue(AsyncData(now)),
        settingsProvider.overrideWith(() => HydratedStreamNotifier<ChurchSettings>.fromStream((_) => settingsCtrl.stream)),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ];

      await tester.pumpWidget(_rtlTestApp(const MassSchedulePage(), overrides: overrides));
      await tester.pumpAndSettle();

      const updatedParish = 'كنيسة القديسين مكسيموس ودوماديوس بالعصافرة';
      settingsCtrl.add(const ChurchSettings(nameAr: updatedParish, nameEn: 'St. Maximus', addressAr: '', addressEn: ''));
      await tester.pumpAndSettle();

      final headerWa = find.byKey(const Key('scheduleWhatsappShare'));
      await tester.ensureVisible(headerWa);
      await tester.pumpAndSettle();
      await tester.tap(headerWa);
      await tester.pump();
      expect(launched, hasLength(1));
      expect(Uri.parse(launched.last).queryParameters['text'], contains(updatedParish));
    });
  });
}
