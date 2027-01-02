import 'dart:convert';

import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/launch.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/share.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/pages/readings_widgets.dart' show debugInspectProgressHairline;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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

const _sampleVerse = Verse(
  textAr: 'أَنَا هُوَ نُورُ الْعَالَمِ. مَنْ يَتْبَعْنِي فَلاَ يَمْشِي فِي الظُّلْمَةِ بَلْ يَكُونُ لَهُ نُورُ الْحَيَاةِ.',
  refAr: 'يوحنا ٨: ١٢',
  textEn: 'I am the light of the world. He who follows Me shall not walk in darkness.',
  refEn: 'John 8:12',
);

Map<String, dynamic> _longMultiSectionFixture(String dateIso) {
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
    'date': dateIso,
    'coptic': '14/4/1743',
    'titleAr': 'تذكار صوم الميلاد المجيد',
    'titleEn': 'Nativity Fast Commemoration',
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

class _HarnessOpts {
  final Locale locale;
  final Size size;
  final String? initialTab;
  final ReadingsStore? store;
  final List<Verse> verses;

  const _HarnessOpts({
    this.locale = const Locale('ar'),
    this.size = const Size(390, 844),
    this.initialTab,
    this.store,
    this.verses = const [_sampleVerse],
  });
}

Future<void> _pumpPage(WidgetTester tester, [_HarnessOpts opts = const _HarnessOpts()]) async {
  tester.view.physicalSize = opts.size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        installEnvProvider.overrideWithValue(_TestInstallEnv()),
        dailyVersesProvider.overrideWithValue(AsyncData(opts.verses)),
      ],
      child: MaterialApp(
        locale: opts.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        theme: buildTheme(opts.locale),
        home: Scaffold(
          body: ReadingsPage(
            dateIso: '2026-12-23',
            initialTab: opts.initialTab,
            store: opts.store,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectMinTapTarget(WidgetTester tester, Finder finder) {
  final size = tester.getSize(finder);
  expect(size.width, greaterThanOrEqualTo(48.0));
  expect(size.height, greaterThanOrEqualTo(48.0));
}

List<String> _captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return copied;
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

List<({String title, String text, String? url})> _captureNativeShares() {
  final calls = <({String title, String text, String? url})>[];
  debugNativeShare = ({required String title, required String text, String? url}) async {
    calls.add((title: title, text: text, url: url));
    return ShareOutcome.shared;
  };
  addTearDown(() => debugNativeShare = null);
  return calls;
}

ReadingsStore _failingStore({required int statusCode}) => ReadingsStore(
      client: MockClient((_) async {
        if (statusCode == 0) throw http.ClientException('offline');
        return http.Response('not found', statusCode);
      }),
    );

void _registerOfflineFallbackTests() {
  testWidgets('offline network error renders compact retry card and offlineDailyVerseCard with working actions',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final copied = _captureClipboard(tester);
    final launched = _captureLaunchedUrls(tester);
    final shares = _captureNativeShares();

    await _pumpPage(tester, _HarnessOpts(store: _failingStore(statusCode: 0)));

    expect(find.byKey(const Key('readingsErrorStatusCard')), findsOneWidget);
    expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
    expect(find.byKey(const Key('offlineDailyVerseCard')), findsOneWidget);
    expect(find.byKey(const Key('verseHeadingGoldRule')), findsOneWidget);
    expect(find.text(_sampleVerse.textAr), findsOneWidget);

    final shareBtn = find.byKey(const Key('offlineVerseShareButton'));
    final waBtn = find.byKey(const Key('offlineVerseWhatsappButton'));
    final copyBtn = find.byKey(const Key('offlineVerseCopyButton'));
    _expectMinTapTarget(tester, find.byKey(const Key('readingsRetryButton')));
    _expectMinTapTarget(tester, shareBtn);
    _expectMinTapTarget(tester, waBtn);
    _expectMinTapTarget(tester, copyBtn);

    final expected = formatVerseShareText(
      verse: _sampleVerse.textAr,
      ref: _sampleVerse.refAr,
      parishName: 'كنيسة مكسيموس ودوماديوس',
      path: '/readings/2026-12-23?tab=verse',
      english: false,
    );

    await tester.ensureVisible(shareBtn);
    await tester.pumpAndSettle();
    await tester.tap(shareBtn);
    await tester.pumpAndSettle();
    expect(shares.single.text, expected);

    await tester.tap(waBtn);
    await tester.pumpAndSettle();
    expect(Uri.parse(launched.single).queryParameters['text'], expected);

    await tester.tap(copyBtn);
    await tester.pumpAndSettle();
    expect(copied.single, expected);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unavailable readings (404) renders status card and offlineDailyVerseCard on desktop', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pumpPage(
      tester,
      _HarnessOpts(
        size: const Size(1366, 900),
        store: _failingStore(statusCode: 404),
      ),
    );

    expect(find.byKey(const Key('readingsErrorStatusCard')), findsOneWidget);
    expect(find.byIcon(Icons.event_busy_rounded), findsOneWidget);
    expect(find.byKey(const Key('offlineDailyVerseCard')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline error without a resolved verse still renders compact retry notice cleanly', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pumpPage(
      tester,
      _HarnessOpts(
        store: _failingStore(statusCode: 0),
        verses: const [],
      ),
    );

    expect(find.byKey(const Key('readingsErrorStatusCard')), findsOneWidget);
    expect(find.byKey(const Key('offlineDailyVerseCard')), findsNothing);
    _expectMinTapTarget(tester, find.byKey(const Key('readingsRetryButton')));
    expect(tester.takeException(), isNull);
  });
}

void _registerDirectVerseShareTests() {
  testWidgets('dailyVerseCard exposes direct >=48dp Share (readingsShareVerse), WhatsApp, and Copy actions',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'church_portal_readings_2026-12-23': jsonEncode(_longMultiSectionFixture('2026-12-23')),
    });
    final copied = _captureClipboard(tester);
    final launched = _captureLaunchedUrls(tester);
    final shares = _captureNativeShares();

    await _pumpPage(tester, const _HarnessOpts(initialTab: 'verse'));

    final shareBtn = find.byKey(const Key('dailyVerseShareButton'));
    final waBtn = find.byKey(const Key('dailyVerseWhatsappButton'));
    final copyBtn = find.byKey(const Key('dailyVerseCopyButton'));
    expect(find.descendant(of: shareBtn, matching: find.text(readingsPageStrings['readingsShareVerse']![0])), findsOneWidget);
    _expectMinTapTarget(tester, shareBtn);
    _expectMinTapTarget(tester, waBtn);
    _expectMinTapTarget(tester, copyBtn);

    final expected = formatVerseShareText(
      verse: _sampleVerse.textAr,
      ref: _sampleVerse.refAr,
      parishName: 'كنيسة مكسيموس ودوماديوس',
      path: '/readings/2026-12-23?tab=verse',
      english: false,
    );

    await tester.tap(copyBtn);
    await tester.pumpAndSettle();
    expect(copied.single, expected);
    expect(find.text('تم النسخ'), findsOneWidget);

    await tester.tap(waBtn);
    await tester.pumpAndSettle();
    expect(Uri.parse(launched.single).queryParameters['text'], expected);

    await tester.tap(shareBtn);
    await tester.pumpAndSettle();
    expect(shares.single.text, expected);
    expect(tester.takeException(), isNull);
  });
}

({double progress, Rect fillRect, TextDirection textDirection}) _inspectHairline(WidgetTester tester) {
  final trackSize = tester.getSize(find.byKey(const Key('readingsScrollProgressBar')));
  final paint = tester.widget<CustomPaint>(find.byKey(const Key('readingsScrollProgressFill')));
  return debugInspectProgressHairline(paint, trackSize)!;
}

void _registerScrollProgressTests() {
  testWidgets('scroll-progress hairline grows RTL in Arabic without rebuilding ReadingsPage', (tester) async {
    SharedPreferences.setMockInitialValues({
      'church_portal_readings_2026-12-23': jsonEncode(_longMultiSectionFixture('2026-12-23')),
    });
    var builds = 0;
    debugOnReadingsPageBuild = () => builds++;
    addTearDown(() => debugOnReadingsPageBuild = null);

    await _pumpPage(tester);
    builds = 0;

    final track = find.byKey(const Key('readingsScrollProgressBar'));
    final fill = find.byKey(const Key('readingsScrollProgressFill'));
    expect(_inspectHairline(tester).progress, 0.0);

    final scrollView = find.byType(CustomScrollView);
    await tester.drag(scrollView, const Offset(0, -600));
    await tester.pumpAndSettle();

    final trackSize = tester.getSize(track);
    final mid = _inspectHairline(tester);
    expect(
      (mid.progress > 0.0, mid.progress < 1.0, mid.textDirection, builds),
      (true, true, TextDirection.rtl, 0),
    );
    expect(mid.fillRect.right, closeTo(trackSize.width, 1.0));
    expect(mid.fillRect.left, greaterThan(0.0));
    expect(fill, paints..rect(rect: mid.fillRect));

    for (var i = 0; i < 12; i++) {
      await tester.drag(scrollView, const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    expect(_inspectHairline(tester).progress, closeTo(1.0, 0.02));
    expect(builds, 0);
  });

  testWidgets('scroll-progress hairline grows LTR in English', (tester) async {
    SharedPreferences.setMockInitialValues({
      'church_portal_readings_2026-12-23': jsonEncode(_longMultiSectionFixture('2026-12-23')),
    });

    await _pumpPage(tester, const _HarnessOpts(locale: Locale('en')));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();

    final trackSize = tester.getSize(find.byKey(const Key('readingsScrollProgressBar')));
    final fill = find.byKey(const Key('readingsScrollProgressFill'));
    final ltr = _inspectHairline(tester);
    expect(ltr.textDirection, TextDirection.ltr);
    expect(ltr.fillRect.left, closeTo(0.0, 1.0));
    expect(ltr.fillRect.right, lessThan(trackSize.width));
    expect(fill, paints..rect(rect: ltr.fillRect));
  });

  _registerScrollMetricsRefreshTest();
}

void _registerScrollMetricsRefreshTest() {
  testWidgets('scroll-progress hairline refreshes when font size increases without scrolling', (tester) async {
    SharedPreferences.setMockInitialValues({
      'church_portal_readings_2026-12-23': jsonEncode(_longMultiSectionFixture('2026-12-23')),
    });

    await _pumpPage(tester);

    final scrollView = find.byType(CustomScrollView);
    await tester.drag(scrollView, const Offset(0, -600));
    await tester.pumpAndSettle();

    final before = _inspectHairline(tester).progress;
    expect(before, greaterThan(0.0));
    expect(before, lessThan(1.0));

    await tester.tap(find.byKey(const Key('fontSizePlus')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fontSizePlus')));
    await tester.pumpAndSettle();

    final after = _inspectHairline(tester).progress;
    final position = Scrollable.of(tester.element(find.byKey(const Key('readingsJumpBar')))).position;
    final expected = position.maxScrollExtent <= 0.0
        ? 0.0
        : (position.pixels / position.maxScrollExtent).clamp(0.0, 1.0);
    expect(after, lessThan(before));
    expect(after, closeTo(expected, 0.005));
    expect(tester.takeException(), isNull);
  });
}

void _registerFooterTests() {
  testWidgets('end-of-reading devotional footer renders above katamerosCredit with working >=48dp actions',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'church_portal_readings_2026-12-23': jsonEncode(_longMultiSectionFixture('2026-12-23')),
      'church_portal_readings_2026-12-24': jsonEncode(_longMultiSectionFixture('2026-12-24')),
    });
    final shares = _captureNativeShares();

    await _pumpPage(tester);

    final scrollView = find.byType(CustomScrollView);
    for (var i = 0; i < 14; i++) {
      await tester.drag(scrollView, const Offset(0, -600));
      await tester.pumpAndSettle();
    }

    final footer = find.byKey(const Key('readingsEndFooter'));
    final credit = find.textContaining('katameros.app');
    expect(footer, findsOneWidget);
    expect(credit, findsOneWidget);
    expect(tester.getRect(footer).bottom, lessThanOrEqualTo(tester.getRect(credit).top + 2.0));

    final topBtn = find.byKey(const Key('readingsFooterBackToTop'));
    final shareBtn = find.byKey(const Key('readingsFooterShare'));
    final verseBtn = find.byKey(const Key('readingsFooterDailyVerse'));
    final nextBtn = find.byKey(const Key('readingsFooterNextDay'));
    for (final btn in [topBtn, shareBtn, verseBtn, nextBtn]) {
      _expectMinTapTarget(tester, btn);
    }

    await tester.tap(shareBtn);
    await tester.pumpAndSettle();
    expect(shares, hasLength(1));

    await tester.tap(topBtn);
    await tester.pumpAndSettle();
    expect(_inspectHairline(tester).progress, closeTo(0.0, 0.02));

    for (var i = 0; i < 14; i++) {
      await tester.drag(scrollView, const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    await tester.tap(verseBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dailyVerseCard')), findsOneWidget);

    await tester.tap(find.byKey(const Key('katamerosTabButton')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 14; i++) {
      await tester.drag(scrollView, const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    await tester.tap(nextBtn);
    await tester.pumpAndSettle();
    expect(find.textContaining('24'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  group('Offline Daily Verse fallback', _registerOfflineFallbackTests);
  group('Direct Daily Verse sharing', _registerDirectVerseShareTests);
  group('Scroll-progress hairline', _registerScrollProgressTests);
  group('End-of-reading devotional footer', _registerFooterTests);
}
