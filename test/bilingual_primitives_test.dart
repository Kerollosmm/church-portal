import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/l10n.dart';
import 'package:church_portal/core/launch.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/app_updater.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/domain/share.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/pages/public_services_page.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/reminder_sheet.dart';
import 'package:church_portal/ui/widgets/update_banner.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeInstallEnv implements InstallEnv {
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

class _StubContactRepo extends SeedRepository {
  _StubContactRepo(super.seed);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async =>
      ContactSubmitResult.sent;
}

class _StubAssistantModel implements AssistantModel {
  @override
  Future<void> warmUp() async {}
  @override
  Future<void> refreshToken() async {}
  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async =>
      'Answer';
}

class _FailingUpdater extends AppUpdater {
  _FailingUpdater(this.error);
  final Object error;

  @override
  Stream<UpdateDownloadProgress> downloadUpdate(
    ApkAsset asset, {
    required int build,
    void Function()? onCancel,
  }) =>
      Stream<UpdateDownloadProgress>.error(error);
}

class _FixedRemindersNotifier extends UserRemindersNotifier {
  _FixedRemindersNotifier(this._items);
  final List<Reminder> _items;

  @override
  List<Reminder> build() => _items;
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
  'bibleEn': 'NKJV',
};

SeedData _loadSeed() => SeedData(
      jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>,
    );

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  group('Language-aware share URL primitives (ADR-185)', () {
    test('canonicalShareUrl appends lang=en only when english is true and merges existing query params', () {
      expect(
        canonicalShareUrl(path: '/mass-schedule'),
        '$kCanonicalOrigin/mass-schedule',
      );
      expect(
        canonicalShareUrl(path: '/mass-schedule', english: true),
        '$kCanonicalOrigin/mass-schedule?lang=en',
      );
      expect(
        canonicalShareUrl(path: '/readings/2026-11-08?tab=katameros', english: false),
        '$kCanonicalOrigin/readings/2026-11-08?tab=katameros',
      );
      expect(
        canonicalShareUrl(path: '/readings/2026-11-08?tab=katameros', english: true),
        '$kCanonicalOrigin/readings/2026-11-08?tab=katameros&lang=en',
      );
      expect(
        canonicalShareUrl(path: 'readings/2026-11-08?tab=verse', origin: '$kCanonicalOrigin/', english: true),
        '$kCanonicalOrigin/readings/2026-11-08?tab=verse&lang=en',
      );
      expect(
        canonicalShareUrl(path: '', english: true),
        '$kCanonicalOrigin/?lang=en',
      );
    });

    test('whatsappShareUri, formatVerseShareText, and formatPassageShareText forward english flag', () {
      final enWa = whatsappShareUri(title: 'Mass times', path: '/mass-schedule', english: true);
      expect(enWa.queryParameters['text'], 'Mass times\n$kCanonicalOrigin/mass-schedule?lang=en');

      final arWa = whatsappShareUri(title: 'مواعيد القداسات', path: '/mass-schedule', english: false);
      expect(arWa.queryParameters['text'], 'مواعيد القداسات\n$kCanonicalOrigin/mass-schedule');
      expect(arWa.queryParameters['text'], isNot(contains('lang=')));

      final enVerse = formatVerseShareText(
        verse: 'Be faithful until death',
        ref: 'Rev 2:10',
        path: '/readings/2026-11-08?tab=verse',
        english: true,
      );
      expect(enVerse, endsWith('$kCanonicalOrigin/readings/2026-11-08?tab=verse&lang=en'));

      final enPassage = formatPassageShareText(
        title: 'John 15',
        ref: 'John 15:1-5',
        text: 'I am the true vine.',
        path: '/readings/2026-11-08?tab=katameros',
        english: true,
      );
      expect(enPassage, endsWith('$kCanonicalOrigin/readings/2026-11-08?tab=katameros&lang=en'));
    });

    testWidgets('ReadingsPage English shares and passage copy include lang=en with tab query', (tester) async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings),
      });
      final launched = _captureLaunchedUrls(tester);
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
            installEnvProvider.overrideWithValue(_FakeInstallEnv()),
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
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Katameros native share (via «⋯» menu)
      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shareReadingButton')));
      await tester.pumpAndSettle();
      expect(nativeCalls.last.url, '$kCanonicalOrigin/readings/2026-11-08?tab=katameros&lang=en');

      // 2. Katameros WhatsApp share (via «⋯» menu)
      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('readingsWhatsappShare')));
      await tester.pumpAndSettle();
      expect(
        Uri.parse(launched.last).queryParameters['text'],
        contains('$kCanonicalOrigin/readings/2026-11-08?tab=katameros&lang=en'),
      );

      // 3. Passage copy action via long-press menu
      final passageCard = find.byKey(const ValueKey('readingPassage_gospel_0'));
      await tester.ensureVisible(passageCard);
      await tester.longPress(passageCard);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('passageMenuCopy')));
      await tester.pumpAndSettle();
      expect(copied.last, contains('$kCanonicalOrigin/readings/2026-11-08?tab=katameros&lang=en'));

      // 4. Verse tab in English: both native share and WhatsApp share include tab=verse&lang=en
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('readings-verse-en'),
          overrides: [
            installEnvProvider.overrideWithValue(_FakeInstallEnv()),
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
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shareReadingButton')));
      await tester.pumpAndSettle();
      expect(nativeCalls.last.text, contains('$kCanonicalOrigin/readings/2026-11-08?tab=verse&lang=en'));

      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('readingsWhatsappShare')));
      await tester.pumpAndSettle();
      expect(
        Uri.parse(launched.last).queryParameters['text'],
        contains('$kCanonicalOrigin/readings/2026-11-08?tab=verse&lang=en'),
      );
    });

    testWidgets('NextMassCard and MassSchedulePage fallback share append ?lang=en in English', (tester) async {
      final launched = _captureLaunchedUrls(tester);
      final now = CairoTime.at(2026, 11, 22, 6 * 60);
      const liturgy = Liturgy(
        id: 'm1',
        type: 'mass',
        nameAr: 'القداس الأول',
        nameEn: 'First Liturgy',
        weekday: 7,
        start: '07:00',
        end: '09:00',
      );

      // NextMassCard in English
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            liturgiesProvider.overrideWithValue(const AsyncData([liturgy])),
            seasonsProvider.overrideWithValue(const AsyncData([])),
            nowProvider.overrideWithValue(AsyncData(now)),
            settingsProvider.overrideWithValue(
              const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
            ),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(body: SingleChildScrollView(child: NextMassCard())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('nextMassWhatsappShare')));
      await tester.pump();
      expect(
        Uri.parse(launched.last).queryParameters['text'],
        contains('$kCanonicalOrigin/mass-schedule?season=0&highlight=m1&lang=en'),
      );

      // MassSchedulePage fallback share in English
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('fallback-schedule-en'),
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            liturgiesProvider.overrideWithValue(const AsyncData([liturgy])),
            seasonsProvider.overrideWithValue(AsyncError<List<Season>>(StateError('offline'), StackTrace.empty)),
            nowProvider.overrideWithValue(AsyncData(now)),
            settingsProvider.overrideWithValue(
              const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
            ),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(body: MassSchedulePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('scheduleWhatsappShare')));
      await tester.pump();
      expect(
        Uri.parse(launched.last).queryParameters['text'],
        contains('$kCanonicalOrigin/mass-schedule?lang=en'),
      );
    });
  });

  group('LocalizedMessage primitive & live locale switching (ADR-185)', () {
    testWidgets('LocalizedMessage resolves keys, args, numericArgs, and deferred chunk strings', (tester) async {
      const testChunk = <String, List<String>>{
        'testDeferredNotice': ['إشعار {name} خلال {n} ثانية', 'Notice {name} in {n}s'],
      };
      registerStrings(testChunk);

      final locale = ValueNotifier<Locale>(const Locale('ar'));
      addTearDown(locale.dispose);

      const msg = LocalizedMessage(
        'testDeferredNotice',
        args: {'name': 'A'},
        numericArgs: {'n': 15},
      );

      await tester.pumpWidget(
        ValueListenableBuilder<Locale>(
          valueListenable: locale,
          builder: (_, loc, _) => MaterialApp(
            locale: loc,
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Builder(builder: (ctx) => Scaffold(body: Text(msg.resolve(ctx)))),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('إشعار A خلال 15 ثانية'), findsOneWidget);

      locale.value = const Locale('en');
      await tester.pumpAndSettle();
      expect(find.text('Notice A in 15s'), findsOneWidget);
    });

    testWidgets('ContactForm status banner updates immediately on locale toggle (sent, rate-limited, offline)',
        (tester) async {
      tester.view.physicalSize = const Size(400, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _StubContactRepo(_loadSeed());
      final locale = ValueNotifier<Locale>(const Locale('ar'));
      addTearDown(locale.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
          ],
          child: ValueListenableBuilder<Locale>(
            valueListenable: locale,
            builder: (_, loc, _) => MaterialApp(
              locale: loc,
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(loc),
              home: const Scaffold(
                body: SingleChildScrollView(
                  child: Padding(padding: EdgeInsets.all(16), child: ContactForm()),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> fillAndSubmit() async {
        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), 'Mina Girgis');
        await tester.enterText(fields.at(1), '01234567890');
        await tester.enterText(fields.at(3), 'Question about service schedule');
        await tester.pump();
        final consent = find.byType(CheckboxListTile);
        await tester.ensureVisible(consent);
        await tester.tap(consent);
        await tester.pump();
        final send = find.byKey(const Key('contactSendButton'));
        await tester.ensureVisible(send);
        await tester.tap(send);
        await tester.pumpAndSettle();
      }

      // 1. Sent banner updates AR -> EN
      await fillAndSubmit();
      expect(find.textContaining('تم إرسال رسالتك'), findsOneWidget);

      locale.value = const Locale('en');
      await tester.pumpAndSettle();
      expect(find.textContaining('Message sent.'), findsOneWidget);

      final sendAnother = find.byKey(const Key('contactSendAnotherButton'));
      expect(sendAnother, findsOneWidget);
      await tester.ensureVisible(sendAnother);
      await tester.tap(sendAnother);
      await tester.pumpAndSettle();

      // 2. Immediate second submit hits rate limit; toggles EN -> AR with Arabic-Indic digits
      await fillAndSubmit();
      expect(find.textContaining('Please wait'), findsOneWidget);

      locale.value = const Locale('ar');
      await tester.pumpAndSettle();
      expect(find.textContaining('برجاء الانتظار'), findsOneWidget);
      expect(find.textContaining('ثانية قبل إرسال رسالة أخرى'), findsOneWidget);
    });

    testWidgets('AssistantPage error and blocked bubbles re-render immediately on locale toggle', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final locale = ValueNotifier<Locale>(const Locale('ar'));
      addTearDown(locale.dispose);
      final router = GoRouter(
        initialLocation: '/ask',
        routes: [
          GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: AssistantPage())),
          GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('CONTACT'))),
        ],
      );
      addTearDown(router.dispose);

      // Case 1: Offline error bubble
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
            assistantVisibleProvider.overrideWithValue(true),
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
            connectivityProvider.overrideWithValue(const AsyncData(false)),
            assistantModelProvider.overrideWithValue(_StubAssistantModel()),
            assistantUsageStoreProvider.overrideWith((ref) async => MemoryUsageStore()),
          ],
          child: ValueListenableBuilder<Locale>(
            valueListenable: locale,
            builder: (_, loc, _) => MaterialApp.router(
              locale: loc,
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(loc),
              routerConfig: router,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('askInput')), 'مواعيد القداسات؟');
      await tester.tap(find.byTooltip('إرسال'));
      await tester.pumpAndSettle();
      expect(find.textContaining('لا يوجد اتصال بالإنترنت حاليًا'), findsOneWidget);

      locale.value = const Locale('en');
      await tester.pumpAndSettle();
      expect(find.textContaining('You appear to be offline right now.'), findsOneWidget);

      // Case 2: Blocked day-limit bubble with localized digits
      final usage = MemoryUsageStore();
      usage.write(DailyUsage(cairoDayKey(DateTime.now()), 200)); // exceed default daily limit
      locale.value = const Locale('ar');

      final router2 = GoRouter(
        initialLocation: '/ask',
        routes: [
          GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: AssistantPage())),
          GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('CONTACT'))),
        ],
      );
      addTearDown(router2.dispose);

      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('ask-day-limit'),
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
            assistantVisibleProvider.overrideWithValue(true),
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
            connectivityProvider.overrideWithValue(const AsyncData(true)),
            assistantModelProvider.overrideWithValue(_StubAssistantModel()),
            assistantUsageStoreProvider.overrideWith((ref) async => usage),
          ],
          child: ValueListenableBuilder<Locale>(
            valueListenable: locale,
            builder: (_, loc, _) => MaterialApp.router(
              locale: loc,
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(loc),
              routerConfig: router2,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('انتهى الحد اليومي'), findsOneWidget);

      locale.value = const Locale('en');
      await tester.pumpAndSettle();
      expect(find.textContaining('Daily limit reached'), findsOneWidget);
    });

    testWidgets('UpdateSheet error banner re-renders immediately on locale toggle', (tester) async {
      final locale = ValueNotifier<Locale>(const Locale('ar'));
      addTearDown(locale.dispose);

      const decision = UpdateDecision(
        hasUpdate: true,
        targetVersion: '2.0.0',
        targetBuild: 20,
        notesAr: 'تحديث جديد',
        notesEn: 'New update',
        asset: ApkAsset(
          url: 'https://example.com/app.apk',
          sha256: 'deadbeef',
          size: 1024,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appUpdaterProvider.overrideWithValue(_FailingUpdater(const UpdateIntegrityException('bad hash'))),
          ],
          child: ValueListenableBuilder<Locale>(
            valueListenable: locale,
            builder: (_, loc, _) => MaterialApp(
              locale: loc,
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(loc),
              home: const Scaffold(
                body: SingleChildScrollView(
                  child: UpdateSheet(decision: decision, autoStart: true),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('الملف تالف أو غير مكتمل'), findsOneWidget);

      locale.value = const Locale('en');
      await tester.pumpAndSettle();
      expect(find.textContaining('The file is corrupt or incomplete.'), findsOneWidget);
    });
  });

  group('RTL reminder swipe alignment & BiDi phone isolation (ADR-185)', () {
    test('ltrIsolate wraps non-empty tokens once and preserves empty input', () {
      expect(ltrIsolate('+20 101 234 5678'), '\u2066+20 101 234 5678\u2069');
      expect(ltrIsolate('  01234567890  '), '\u206601234567890\u2069');
      expect(ltrIsolate('\u2066+20 101 234 5678\u2069'), '\u2066+20 101 234 5678\u2069');
      expect(ltrIsolate(''), '');
      expect(ltrIsolate('   '), '');
    });

    testWidgets('MyRemindersSection aligns swipe-delete background to AlignmentDirectional.centerEnd', (tester) async {
      final now = CairoTime.at(2026, 11, 22, 6 * 60).toUtc();
      final reminder = Reminder(
        eventKey: EventKey.liturgy('m1'),
        title: const {'ar': 'القداس الأول', 'en': 'First Liturgy'},
        startsAt: now.add(const Duration(hours: 2)),
        lead: 30,
        createdAt: now,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            nowProvider.overrideWithValue(AsyncData(now)),
            userRemindersProvider.overrideWith(() => _FixedRemindersNotifier([reminder])),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: SingleChildScrollView(child: MyRemindersSection())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final dismissible = tester.widget<Dismissible>(find.byType(Dismissible));
      expect(dismissible.direction, DismissDirection.endToStart);
      final bg = dismissible.background! as Container;
      expect(bg.alignment, AlignmentDirectional.centerEnd);
      // In RTL, AlignmentDirectional.centerEnd resolves to Alignment.centerLeft (the uncovered edge).
      expect(bg.alignment!.resolve(TextDirection.rtl), Alignment.centerLeft);
      expect(bg.alignment!.resolve(TextDirection.ltr), Alignment.centerRight);
    });

    testWidgets('PublicServicesPage call chip wraps phone in LTR BiDi isolate marks in Arabic RTL', (tester) async {
      const phone = '+20 101 234 5678';
      const facility = Facility(
        id: 'fac-1',
        nameAr: 'عيادة الكنيسة',
        nameEn: 'Church Clinic',
        type: 'service',
        phone: phone,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            facilitiesProvider.overrideWithValue(const AsyncData([facility])),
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
            home: const Scaffold(body: PublicServicesPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('اتصال \u2066+20 101 234 5678\u2069'), findsOneWidget);
    });

    testWidgets('ItemDetailPage call chip wraps phone in LTR BiDi isolate marks in Arabic RTL', (tester) async {
      const phone = '+20 120 987 6543';
      const meeting = Meeting(
        id: 'mtg-1',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth Meeting',
        stage: 'youth',
        weekday: 5,
        start: '19:00',
        end: '21:00',
        details: ItemDetails(contactPhone: phone),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            meetingsProvider.overrideWithValue(const AsyncData([meeting])),
            settingsProvider.overrideWithValue(
              const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
            ),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 22, 6 * 60))),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: ItemDetailPage(kind: DetailKind.meeting, id: 'mtg-1')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final callBtn = find.byKey(const Key('detailCall'));
      expect(callBtn, findsOneWidget);
      expect(
        find.descendant(of: callBtn, matching: find.text('اتصال \u2066+20 120 987 6543\u2069')),
        findsOneWidget,
      );
    });
  });
}
