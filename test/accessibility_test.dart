import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/launch.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/app_updater.dart';
import 'package:church_portal/data/contact_submit_service.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/confirm_named.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/media_sweep_card.dart';
import 'package:church_portal/ui/admin/page_preview.dart';
import 'package:church_portal/ui/admin/unsaved_bar.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';

import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/map_embed.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/widgets/apk_install_guide.dart';
import 'package:church_portal/ui/widgets/install_banner.dart';
import 'package:church_portal/ui/widgets/reminder_sheet.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:church_portal/ui/widgets/update_banner.dart';
import 'package:church_portal/data/assistant_usage_store.dart';
import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/readings_providers.dart';
import 'package:church_portal/ui/pages/readings_date_picker.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/pages/readings_widgets.dart';

// ---------------------------------------------------------------------------
// WCAG contrast maths (relative luminance, WCAG 2.x definition).
// ---------------------------------------------------------------------------

double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// [fg] with its alpha composited over the opaque [bg].
Color over(Color fg, Color bg) => Color.alphaBlend(fg, bg);

/// Primaries of the presets on the Golden hour scene (the accent-only
/// presets). Occasion presets with their own scene (Holy Week, the
/// Resurrection…) are covered by test/occasion_theme_test.dart.
final _goldenScene = [
  for (final p in ThemePresets.palettes.values)
    if (p.background == ThemePresets.goldenHourPalette.background) p.primary,
];

const _publicRoutes = [
  '/',
  '/about',
  '/mass-schedule',
  '/church-education',
  '/church-activities',
  '/public-services',
  '/contact',
  '/ask',
];

/// Seed with every section on, plus an alert pointing at an in-app route and
/// a departed father with a repose date (fixtures for BUG-08 / BUG-09).
Map<String, dynamic> _raw({
  Map<String, bool> sections = const {},
  String theme = 'burgundy',
  Map<String, dynamic> featuresOverride = const {},
}) {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  final features = Map<String, dynamic>.from(raw['settings']['features'] as Map);
  features['sections'] = {...(features['sections'] as Map), ...sections};
  features['theme'] = theme;
  features.addAll(featuresOverride);
  raw['settings']['features'] = features;
  return raw;
}

SeedData _seed({
  Map<String, bool> sections = const {},
  String theme = 'burgundy',
  bool fixtures = false,
  Map<String, dynamic> featuresOverride = const {},
}) {
  final raw = _raw(sections: sections, theme: theme, featuresOverride: featuresOverride);
  if (fixtures) {
    final alerts = raw['alerts'] as Map<String, dynamic>;
    final base = Map<String, dynamic>.from(alerts['follow-announcements'] as Map);
    raw['alerts'] = {
      'internal-meetings': {
        ...base,
        'titleAr': 'تنبيه الاجتماعات',
        'titleEn': 'Meetings notice',
        'bodyAr': '',
        'bodyEn': '',
        'link': '/church-education',
      },
    };
    (raw['priests'] as Map<String, dynamic>)['test-departed'] = {
      'name': 'القمص مينا',
      'nameEn': 'Fr. Mina',
      'rank': 'hegumen',
      'status': 'departed',
      'departedDate': '1990-05-01',
      'order': 1010,
    };
    // A serving priest with a stale repose date (status changed in /admin).
    (raw['priests'] as Map<String, dynamic>)['test-serving'] = {
      'name': 'القس بطرس',
      'nameEn': 'Fr. Peter',
      'rank': 'priest',
      'status': 'serving',
      'departedDate': '1991-02-02',
      'order': 990,
    };
  }
  return SeedData(raw);
}

class _FakeLocalNotifier implements LocalNotifier {
  @override
  Future<void> initialize({void Function(String? payload)? onSelectNotification}) async {}
  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<bool> areNotificationsEnabled() async => true;
  @override
  Future<bool> canScheduleExactAlarms() async => true;
  @override
  Future<void> schedulePlan(List<PlannedNotification> plan, {String? lang}) async {}
  @override
  Future<void> applyPlanDiff(NotificationPlanDiff diff, {String? lang}) async {}
  @override
  Future<void> cancel(int id) async {}
  @override
  Future<void> cancelAll() async {}
  @override
  Future<void> showInstant(int id, String title, String body, {String? channelId, String? payload}) async {}
  @override
  Future<int> pendingCount() async => 0;
  @override
  Future<String?> getLaunchPayload() async => null;
}

class _FixedLocale extends LocaleNotifier {
  final Locale locale;
  _FixedLocale(this.locale);
  @override
  Locale build() => locale;
}

final _now = CairoTime.at(2026, 11, 1, 12 * 60).toUtc(); // Sunday 1 Nov 2026, 12:00 Cairo

Future<(GoRouter, ProviderContainer)> _pumpApp(
  WidgetTester tester, {
  SeedData? seed,
  Size size = const Size(320, 800),
  double textScale = 1.0,
  Locale? locale = const Locale('en'),
  Color? primary,
  String theme = 'burgundy',
  Map<String, dynamic> featuresOverride = const {},
  InstallEnv? installEnv,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(SeedRepository(seed ?? _seed(theme: theme, featuresOverride: featuresOverride))),
    nowProvider.overrideWith((ref) => Stream.value(_now)),
    localNotifierProvider.overrideWithValue(_FakeLocalNotifier()),
    if (locale != null) localeProvider.overrideWith(() => _FixedLocale(locale)),
    if (installEnv != null) installEnvProvider.overrideWithValue(installEnv),
  ]);
  addTearDown(container.dispose);
  final router = container.read(routerProvider);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: Consumer(
      builder: (context, ref, _) {
        final l = ref.watch(localeProvider);
        final active = ref.watch(activeThemeProvider);
        final themeData = primary != null
            ? buildTheme(l, primary: primary)
            : buildTheme(l, palette: active.palette, key: active.key);
        return MaterialApp.router(
          locale: l,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: themeData,
          routerConfig: router,
        );
      },
    ),
  ));
  await tester.pumpAndSettle();
  return (router, container);
}

String _location(GoRouter r) => r.routerDelegate.currentConfiguration.uri.toString();

/// Simulates the platform reporting a URL (browser Back/Forward, deep link).
Future<void> _platformPush(WidgetTester tester, String location) async {
  final message = const JSONMethodCodec()
      .encodeMethodCall(MethodCall('pushRouteInformation', {'location': location, 'state': null}));
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage('flutter/navigation', message, (_) {});
  await tester.pumpAndSettle();
}

/// In-memory admin backend for the screens' stream / save behaviour.
class _FakeBackend extends AdminBackend {
  final watched = <String>[];
  final Map<String, StreamController<AdminDoc?>> _docs = {};
  final Map<String, Map<String, dynamic>> _data = {};
  List<String>? reordered;
  int? reorderedBase;

  _FakeBackend({Map<String, Map<String, dynamic>> docs = const {}}) {
    _data.addAll({for (final e in docs.entries) e.key: {...e.value}});
  }

  @override
  String get actor => 'admin@example.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    watched.add(collection);
    return Stream.value(const []);
  }

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    watched.add(path);
    final c = _docs[path] = StreamController<AdminDoc?>();
    c.add(_data[path] == null ? null : AdminDoc(path.split('/').last, _data[path]!));
    return c.stream;
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    final next = _data[path] = {
      ...?_data[path],
      ...data,
      'updatedAt': DateTime.utc(2026, 11, 1, 10, (_data.length + data.length) % 60),
      'updatedBy': actor,
    };
    _docs[path]?.add(AdminDoc(path.split('/').last, next));
  }

  /// The stored document at [path] (saveDoc replaces each written top-level
  /// field, like AdminRepository's mergeFields).
  Map<String, dynamic>? stored(String path) => _data[path];

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'new';
  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {}
  @override
  Future<void> delete(String collection, String id) async {}
  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {
    reordered = ids;
    reorderedBase = base;
  }

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}
  @override
  Future<void> removeAdmin(String uid) async {}
}

Widget _adminApp(Widget child) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: child),
    );


const _sampleKatamerosFixture = {
  'date': '2026-11-08',
  'coptic': '29/2/1743',
  'titleAr': 'تذكار الأعياد الثلاثة السيدية',
  'titleEn': 'Feast of the Three Major Feasts',
  'sections': [
    {
      'key': 'vespers',
      'titleAr': 'العشية',
      'titleEn': 'Vespers',
      'readings': [
        {
          'kind': 'psalm',
          'titleAr': 'المزمور',
          'titleEn': 'Psalm',
          'refAr': 'مزامير 144:5,7',
          'refEn': 'Psalms 144:5,7',
          'introAr': 'مزمور لداود',
          'introEn': 'A Psalm of David',
          'textAr': 'يَارَبُّ، طَأْطِئْ سَمَاوَاتِكَ وَٱنْزِلْ.',
          'textEn': 'Bow down Your heavens, O LORD, and come down.',
          'conclusionAr': 'هللويا',
          'conclusionEn': 'Alleluia',
        },
        {
          'kind': 'gospel',
          'titleAr': 'الإنجيل',
          'titleEn': 'Gospel',
          'refAr': 'لوقا 7:36-50',
          'refEn': 'Luke 7:36-50',
          'introAr': '',
          'introEn': '',
          'textAr': 'وَسَأَلَهُ وَاحِدٌ مِنَ ٱلْفَرِّيسِيِّينَ أَنْ يَأْكُلَ مَعَهُ.',
          'textEn': 'Then one of the Pharisees asked Him to eat with him.',
          'conclusionAr': '',
          'conclusionEn': '',
        },
      ],
    },
    {
      'key': 'liturgy',
      'titleAr': 'قداس',
      'titleEn': 'Liturgy',
      'readings': [
        {
          'kind': 'pauline',
          'titleAr': 'البولس',
          'titleEn': 'Pauline Epistle',
          'refAr': 'رومية 3:1-31',
          'refEn': 'Romans 3:1-31',
          'introAr': 'فصل من رسالة بولس',
          'introEn': 'A chapter from the epistle of Paul',
          'textAr': 'إِذًا مَا هُوَ فَضْلُ ٱلْيَهُودِيِّ؟',
          'textEn': 'What advantage then has the Jew?',
          'conclusionAr': 'نعمة الله الآب فلتحل معكم',
          'conclusionEn': 'The grace of God the Father be with you',
        },
      ],
    },
  ],
  'source': 'api.katameros.app',
  'bibleAr': 'Van Dyck',
  'bibleEn': 'refs-only',
};

Future<void> _loadFonts() async {
  Future<ByteData> loadFont(String path) async {
    final bytes = await File(path).readAsBytes();
    return ByteData.sublistView(bytes);
  }

  final plex = FontLoader(AppFonts.body);
  plex.addFont(loadFont('assets/fonts/IBMPlexSansArabic-Regular.ttf'));
  plex.addFont(loadFont('assets/fonts/IBMPlexSansArabic-Bold.ttf'));
  await plex.load();

  final lalezar = FontLoader('Lalezar');
  lalezar.addFont(loadFont('assets/fonts/Lalezar-Regular.ttf'));
  await lalezar.load();

  final ruqaa = FontLoader('Ruqaa');
  ruqaa.addFont(loadFont('assets/fonts/ArefRuqaa-Bold.ttf'));
  await ruqaa.load();
}

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadFonts();
  });
  tearDown(() => AdminEnvGuard.debugOverride = null);

  setUp(() async {
    AdminEnvGuard.debugOverride = true;
    SharedPreferences.setMockInitialValues({
      'church_portal_readings_2026-11-08': jsonEncode(_sampleKatamerosFixture),
      'church_portal_readings_2026-11-07': jsonEncode(_sampleKatamerosFixture),
      'church_portal_readings_2026-11-09': jsonEncode(_sampleKatamerosFixture),
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('church_portal_readings_2026-11-08', jsonEncode(_sampleKatamerosFixture));
      await prefs.setString('church_portal_readings_2026-11-07', jsonEncode(_sampleKatamerosFixture));
      await prefs.setString('church_portal_readings_2026-11-09', jsonEncode(_sampleKatamerosFixture));
    } catch (_) {}
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('church_portal/device'),
      (MethodCall call) async {
        if (call.method == 'getDiagnostics') {
          return <String, dynamic>{
            'manufacturer': 'Google',
            'brand': 'Pixel',
            'isIgnoringBatteryOptimizations': true,
            'canScheduleExactAlarms': true,
            'notificationsAllowed': true,
          };
        }
        return null;
      },
    );
  });

  group('WCAG AA colour contrast (>= 4.5:1 for text)', () {
    const white = Color(0xFFFFFFFF);

    test('gold text and icons on light surfaces use goldText', () {
      expect(contrast(AppColors.goldText, white), greaterThanOrEqualTo(4.5));
      expect(contrast(AppColors.goldText, AppColors.cream), greaterThanOrEqualTo(4.5));
      // Decorative gold alone fails, which is why it is not used for text.
      expect(contrast(AppColors.gold, white), lessThan(4.5));
    });

    test('white text on the WhatsApp / Facebook buttons', () {
      expect(contrast(white, whatsappGreen), greaterThanOrEqualTo(4.5));
      expect(contrast(white, facebookBlue), greaterThanOrEqualTo(4.5));
    });

    test('ink and muted body text on cards and the page background', () {
      for (final bg in [white, AppColors.cream, AppColors.parchment]) {
        expect(contrast(AppColors.ink, bg), greaterThanOrEqualTo(4.5));
      }
      // Muted secondary text sits on white cards and the cream background.
      for (final bg in [white, AppColors.cream]) {
        expect(contrast(AppColors.muted, bg), greaterThanOrEqualTo(4.5));
      }
    });

    test('every theme preset: primary text on light, white/goldLight on primary, footer text', () {
      for (final e in ThemePresets.all.entries.where((e) => _goldenScene.contains(e.value))) {
        final primary = Color(e.value);
        final dark = Color.lerp(primary, Colors.black, 0.30)!;
        expect(contrast(primary, white), greaterThanOrEqualTo(4.5), reason: '${e.key} on white');
        expect(contrast(primary, AppColors.cream), greaterThanOrEqualTo(4.5), reason: '${e.key} on cream');
        expect(contrast(white, primary), greaterThanOrEqualTo(4.5), reason: 'white on ${e.key}');
        expect(contrast(AppColors.goldLight, primary), greaterThanOrEqualTo(4.5), reason: 'goldLight on ${e.key}');
        // Footer: offline notice (white70), copyright (white54), links (white70).
        expect(contrast(over(Colors.white70, dark), dark), greaterThanOrEqualTo(4.5), reason: 'white70 ${e.key}');
        expect(contrast(over(Colors.white54, dark), dark), greaterThanOrEqualTo(4.5), reason: 'white54 ${e.key}');
        expect(contrast(AppColors.goldLight, dark), greaterThanOrEqualTo(4.5), reason: 'address ${e.key}');
      }
    });

    test('Golden hour: text over imagery sits on panels / scrims that keep AA', () {
      // Translucent panel worst case: composited over the darkest sepia of the art.
      const darkestArt = Color(0xFF4B2E17);
      final panelOverArt = over(AppColors.panel, darkestArt);
      expect(contrast(panelOverArt, AppColors.panelOverDark), lessThan(1.1), reason: 'documented token is accurate');
      for (final bg in [AppColors.cream, AppColors.vellum, AppColors.parchment, panelOverArt]) {
        expect(contrast(AppColors.ink, bg), greaterThanOrEqualTo(4.5), reason: 'ink on $bg');
        expect(contrast(AppColors.muted, bg), greaterThanOrEqualTo(4.5), reason: 'muted on $bg');
        expect(contrast(AppColors.goldText, bg), greaterThanOrEqualTo(4.5), reason: 'goldText on $bg');
        expect(contrast(AppColors.script, bg), greaterThanOrEqualTo(4.5), reason: 'script on $bg');
        for (final p in _goldenScene) {
          expect(contrast(Color(p), bg), greaterThanOrEqualTo(4.5), reason: 'preset $p on $bg');
        }
      }
      // Sepia story panel (lighter end of its gradient is the worst case for light text; ink is dark).
      for (final bg in const [Color(0xFFE6CFA9), Color(0xFFDDC197)]) {
        expect(contrast(AppColors.ink, bg), greaterThanOrEqualTo(4.5));
      }
      // Title ribbon: cream text on its solid middle.
      expect(contrast(TitleRibbon.textColor, TitleRibbon.fill), greaterThanOrEqualTo(4.5));
      // Hero / header scrim: the centre (0.84 cream) over the darkest art.
      final scrim = over(AppColors.cream.withValues(alpha: 0.84), darkestArt);
      for (final p in _goldenScene) {
        expect(contrast(Color(p), scrim), greaterThanOrEqualTo(4.5), reason: 'title $p on hero scrim');
      }
      expect(contrast(AppColors.script, scrim), greaterThanOrEqualTo(4.5), reason: 'accent on hero scrim');
      // Seal tab / drawer header / badges: light text and icons on every preset.
      for (final p in _goldenScene) {
        final dark = Color.lerp(Color(p), Colors.black, 0.30)!;
        expect(contrast(const Color(0xFFFFF1D6), Color(p)), greaterThanOrEqualTo(4.5));
        expect(contrast(AppColors.goldLight, dark), greaterThanOrEqualTo(4.5));
      }
    });
  });

  group('320 px at 200% text: no RenderFlex overflow on any public route', () {
    for (final lang in const ['ar', 'en']) {
      testWidgets('all public routes ($lang)', (tester) async {
        final (router, _) =
            await _pumpApp(tester, seed: _seed(fixtures: true), textScale: 2.0, locale: Locale(lang));
        final failures = <String>[];
        for (final route in _publicRoutes) {
          router.go(route);
          await tester.pumpAndSettle();
          final e = tester.takeException();
          if (e != null) failures.add('$route ($lang): $e');
        }
        expect(failures, isEmpty);
      });
    }

    testWidgets('education timeline at 320 px / 100% wraps instead of overflowing (BUG-11)', (tester) async {
      final (router, _) = await _pumpApp(tester, locale: const Locale('ar'));
      router.go('/church-education');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('ThemePresets reach every public widget', () {
    testWidgets('navy preset: no burgundy left on public pages', (tester) async {
      final navy = Color(ThemePresets.all['navy']!);
      final (router, _) = await _pumpApp(tester,
          seed: _seed(theme: 'navy', fixtures: true), size: const Size(1200, 4000), primary: navy);
      final banned = {AppColors.burgundy, AppColors.burgundyDark, AppColors.burgundyLight};
      for (final route in _publicRoutes) {
        router.go(route);
        await tester.pumpAndSettle();
        for (final t in tester.widgetList<Text>(find.byType(Text))) {
          expect(banned.contains(t.style?.color), isFalse, reason: '$route text "${t.data}"');
        }
        for (final i in tester.widgetList<Icon>(find.byType(Icon))) {
          expect(banned.contains(i.color), isFalse, reason: '$route icon ${i.icon}');
        }
        for (final c in tester.widgetList<Container>(find.byType(Container))) {
          expect(banned.contains(c.color), isFalse, reason: '$route container');
          final d = c.decoration;
          if (d is BoxDecoration) {
            expect(banned.contains(d.color), isFalse, reason: '$route decoration');
            for (final g in d.gradient?.colors ?? const <Color>[]) {
              expect(banned.contains(g), isFalse, reason: '$route gradient');
            }
          }
        }
      }
      // Golden hour: the footer is a warm panel (preset-independent ground).
      final panel = tester.widget<Container>(find.byKey(const Key('footerPanel')));
      expect((panel.decoration as BoxDecoration).color, OccasionColors.golden.panel);
    });

    testWidgets('ChurchPortalApp maps settings/features.theme to the theme', (tester) async {
      // Tall enough to build the footer below the (taller) Coptic-identity sections.
      tester.view.physicalSize = const Size(1200, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final navy = Color(ThemePresets.all['navy']!);
      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_seed(theme: 'navy'))),
        nowProvider.overrideWith((ref) => Stream.value(_now)),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ChurchPortalApp()));
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/about');
      await tester.pumpAndSettle();
      final title = find.descendant(of: find.byType(SectionTitle), matching: find.byType(Text)).first;
      expect(Theme.of(tester.element(title)).colorScheme.primary, navy);
      expect(tester.widget<Text>(title).style?.color, navy);
      final panel = tester.widget<Container>(find.byKey(const Key('footerPanel')));
      expect((panel.decoration as BoxDecoration).color, OccasionColors.golden.panel);
    });
  });

  group('screen-reader semantics & touch targets', () {
    testWidgets('mobile subpages have a Back-to-Home button; home does not', (tester) async {
      final (router, _) = await _pumpApp(tester, size: const Size(400, 800));
      expect(find.byKey(const Key('backHome')), findsNothing);
      router.go('/about');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back to home'), findsOneWidget);
      await tester.tap(find.byKey(const Key('backHome')));
      await tester.pumpAndSettle();
      expect(_location(router), anyOf('/', '/?lang=en'));
    });

    testWidgets('compact app-bar buttons are at least 48x48 dp', (tester) async {
      await _pumpApp(tester, size: const Size(400, 800));
      // On phones (< 600 px) Mass times collapses into the drawer; Search and Menu stay >= 48x48 dp.
      expect(find.byTooltip('Mass times'), findsNothing);
      for (final label in ['Search', 'Menu']) {
        final button = find.ancestor(of: find.byTooltip(label), matching: find.byType(IconButton)).first;
        final size = tester.getSize(button);
        expect(size.width, greaterThanOrEqualTo(48), reason: label);
        expect(size.height, greaterThanOrEqualTo(48), reason: label);
      }
      // On tablet width (700 px) the compact Mass times icon button is shown and >= 48x48 dp.
      await _pumpApp(tester, size: const Size(700, 800));
      for (final label in ['Mass times', 'Search', 'Menu']) {
        final button = find.ancestor(of: find.byTooltip(label), matching: find.byType(IconButton)).first;
        final size = tester.getSize(button);
        expect(size.width, greaterThanOrEqualTo(48), reason: 'tablet $label');
        expect(size.height, greaterThanOrEqualTo(48), reason: 'tablet $label');
      }
    });

    testWidgets('subpage at 360 px / 149 % text: Back arrow and a readable title', (tester) async {
      final (router, _) = await _pumpApp(tester, size: const Size(360, 800), textScale: 1.49);
      router.go('/about');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backHome')), findsOneWidget);
      expect(find.byTooltip('Mass times'), findsNothing); // moved to the drawer
      final title = find.descendant(of: find.byType(AppBar), matching: find.text('St. Maximus & Domadius Church'));
      expect(tester.getSize(title).width, greaterThanOrEqualTo(100));
    });

    testWidgets('below 360 px the highlight buttons move to the drawer', (tester) async {
      await _pumpApp(tester, size: const Size(320, 800));
      expect(find.byTooltip('Mass times'), findsNothing);
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(Drawer), matching: find.text('Mass times')), findsOneWidget);
    });


    testWidgets('phone rows name the line in their tooltips', (tester) async {
      await _pumpApp(tester, size: const Size(1200, 3000));
      expect(find.byTooltip(RegExp('^Call — .+')), findsWidgets);
    });

    bool isLiveRegion(Widget w) => w is Semantics && w.properties.liveRegion == true;

    testWidgets('the contact form status is a live region', (tester) async {
      final (router, _) = await _pumpApp(tester, size: const Size(1200, 4000));
      router.go('/contact');
      await tester.pumpAndSettle();
      final form = find.byType(ContactForm);
      final fields = find.descendant(of: form, matching: find.byType(TextField));
      await tester.enterText(fields.at(0), 'Mina Adel');
      await tester.enterText(fields.at(1), '01012345678');
      await tester.enterText(fields.at(3), 'When is the next youth meeting?');
      await tester.tap(find.descendant(of: form, matching: find.byType(CheckboxListTile))); // PDPL consent
      await tester.tap(find.descendant(of: form, matching: find.byIcon(Icons.send_rounded)));
      await tester.pumpAndSettle();
      // The bundled-data repository cannot send: an error status appears.
      final status = find.descendant(of: form, matching: find.byIcon(Icons.error_outline));
      expect(status, findsOneWidget);
      expect(find.ancestor(of: status, matching: find.byWidgetPredicate(isLiveRegion)), findsOneWidget);
    });

    testWidgets('assistant: labelled send button and a live-region spinner while busy', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(PrefsUsageStore.idKey);
      await prefs.remove(PrefsUsageStore.dayKey);
      await prefs.remove(PrefsUsageStore.countKey);
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final pending = Completer<String?>();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_seed())),
          nowProvider.overrideWith((ref) => Stream.value(_now)),
          assistantVisibleProvider.overrideWithValue(true),
          assistantModelProvider.overrideWithValue(_PendingAssistantModel(pending)),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: AssistantPage()),
        ),
      ));
      await tester.pumpAndSettle();
      final send = find.byTooltip('Send');
      expect(send, findsOneWidget);
      await tester.enterText(find.byType(TextField), 'When is the next liturgy?');
      await tester.pump();
      await tester.tap(send);
      await tester.pump();
      final typingDots = find.byKey(const Key('askTypingDots'));
      expect(typingDots, findsOneWidget);
      final live = find.ancestor(of: typingDots, matching: find.byWidgetPredicate(isLiveRegion));
      expect(live, findsOneWidget);
      expect(tester.widget<Semantics>(live).properties.label, 'Searching parish information…');
      pending.complete('Friday at 7:00 AM');
      await tester.pumpAndSettle();
    });

    testWidgets('ActionChipButton exposes its semantic label as a button', (tester) async {
      final handle = tester.ensureSemantics();
      var taps = 0;
      await tester.pumpWidget(_adminApp(ActionChipButton(
        icon: Icons.call,
        label: 'Call',
        color: AppColors.burgundy,
        semanticLabel: 'Call — Church office',
        onTap: () => taps++,
      )));
      expect(find.bySemanticsLabel('Call — Church office'), findsOneWidget);
      await tester.tap(find.text('Call'));
      expect(taps, 1);
      handle.dispose();
    });

    testWidgets('SkeletonBox is static when the OS asks for reduced motion', (tester) async {
      await tester.pumpWidget(const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Directionality(textDirection: TextDirection.ltr, child: SkeletonBox(height: 20, width: 80)),
      ));
      // A running animation would make pumpAndSettle time out.
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(SkeletonBox), matching: find.byType(AnimatedBuilder)), findsNothing);
    });

    void expectAllSemanticLinksHaveUrl(WidgetTester tester, {required String route}) {
      final linkSemantics = find.byWidgetPredicate((w) => w is Semantics && w.properties.link == true);
      expect(linkSemantics, findsWidgets, reason: 'Expected at least one semantic link on $route');
      for (final element in linkSemantics.evaluate()) {
        final widget = element.widget as Semantics;
        final uri = widget.properties.linkUrl;
        expect(uri, isNotNull, reason: 'Semantics(link: true) on $route must set linkUrl');
        expect(uri!.path, isNotEmpty, reason: 'Semantics(link: true) linkUrl on $route must have a non-empty path');
        final node = tester.getSemantics(find.byWidget(widget));
        expect(node.linkUrl, uri, reason: 'Rendered SemanticsNode on $route should expose linkUrl=$uri');
      }
    }

    testWidgets('AppShell logo link exposes linkUrl "/" in semantics tree', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await _pumpApp(tester, size: const Size(1200, 1600));
        expectAllSemanticLinksHaveUrl(tester, route: '/');
        final sealLink = find.ancestor(
          of: find.byKey(const Key('sealTabHome')),
          matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.link == true),
        );
        expect(sealLink, findsOneWidget);
        expect(tester.widget<Semantics>(sealLink).properties.linkUrl, Uri.parse('/'));
        expect(tester.getSemantics(sealLink).linkUrl, Uri.parse('/'));
      } finally {
        handle.dispose();
      }
    });

    testWidgets('DetailsLink exposes matching route linkUrl on /church-education', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        final raw = _raw();
        ((raw['meetings'] as Map)['angels'] as Map)['detailsAr'] = 'تفاصيل إضافية عن مدارس الأحد';
        final (router, _) = await _pumpApp(tester, seed: SeedData(raw), size: const Size(1200, 3000));
        router.go('/church-education');
        await tester.pumpAndSettle();
        expectAllSemanticLinksHaveUrl(tester, route: '/church-education');
        final detailsLinks = find.byType(DetailsLink);
        expect(detailsLinks, findsWidgets);
        for (final element in detailsLinks.evaluate()) {
          final detailsLink = element.widget as DetailsLink;
          final sem = find.descendant(
            of: find.byWidget(detailsLink),
            matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.link == true),
          );
          expect(sem, findsOneWidget);
          expect(tester.widget<Semantics>(sem).properties.linkUrl, Uri.parse(detailsLink.path));
          expect(tester.getSemantics(sem).linkUrl, Uri.parse(detailsLink.path));
        }
      } finally {
        handle.dispose();
      }
    });

    testWidgets('_RelatedLink exposes matching route linkUrl on item detail page', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        final (router, _) = await _pumpApp(tester, size: const Size(1200, 3000));
        router.go('/church-education/angels');
        await tester.pumpAndSettle();
        expectAllSemanticLinksHaveUrl(tester, route: '/church-education/angels');
        final relatedInkWell = find.byKey(const ValueKey('relatedLink-primary'));
        expect(relatedInkWell, findsOneWidget);
        final relatedSem = find.ancestor(
          of: relatedInkWell,
          matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.link == true),
        );
        expect(relatedSem, findsOneWidget);
        expect(tester.widget<Semantics>(relatedSem).properties.linkUrl, Uri.parse('/church-education/primary'));
        expect(tester.getSemantics(relatedSem).linkUrl, Uri.parse('/church-education/primary'));
        await tester.ensureVisible(relatedInkWell);
        await tester.tap(relatedInkWell);
        await tester.pumpAndSettle();
        expect(_location(router), anyOf('/church-education/primary', '/church-education/primary?lang=en'));
      } finally {
        handle.dispose();
      }
    });
  });

  group('content fixes', () {
    testWidgets('departed fathers show their repose date (BUG-08)', (tester) async {
      final (router, _) = await _pumpApp(tester, seed: _seed(fixtures: true), size: const Size(1200, 4000));
      router.go('/about');
      await tester.pumpAndSettle();
      expect(find.textContaining('Departed: '), findsWidgets);
      expect(find.textContaining(RegExp('Departed: .*1990')), findsOneWidget);
      expect(find.textContaining(RegExp('Departed: .*1991')), findsNothing); // serving: no repose date
    });

    testWidgets('alert links to a switched-off section are hidden (BUG-09)', (tester) async {
      Finder learnMore() => find.descendant(of: find.byType(AlertBanner), matching: find.text('Learn more'));
      await _pumpApp(tester, seed: _seed(fixtures: true), size: const Size(1200, 3000));
      expect(learnMore(), findsOneWidget);
      await _pumpApp(tester,
          seed: _seed(fixtures: true, sections: const {'meetings': false}), size: const Size(1200, 3000));
      expect(learnMore(), findsNothing);
    });

    testWidgets('Arabic time range uses single-line Western digits ص/م with RTL direction (Q2)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: TimeRangeText('06:30', '08:30')),
        ),
      );
      final texts = tester
          .widgetList<Text>(find.descendant(of: find.byType(TimeRangeText), matching: find.byType(Text)))
          .toList();
      expect(texts.map((t) => t.data!).toList(), ['\u206706:30 ص – 08:30 ص\u2069']);
      expect(texts.single.textDirection, TextDirection.rtl);
      expect(texts.single.data, isNot(matches(RegExp('[\u0660-\u0669]'))));
    });

    testWidgets('English times use Latin digits only (live check, ADR-038)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: TimeRangeText('06:30', '08:30')),
        ),
      );
      final texts = tester
          .widgetList<Text>(find.descendant(of: find.byType(TimeRangeText), matching: find.byType(Text)))
          .map((t) => t.data!)
          .toList();
      expect(texts, ['\u206606:30 AM – 08:30 AM\u2069']);
      expect(texts.join(), isNot(matches(RegExp('[\u0660-\u0669]'))));
    });

    testWidgets('education shows "Today" on meetings held today (FR-E-03)', (tester) async {
      final raw = _raw();
      final today = (raw['meetings'] as Map).values.where((m) => m['weekday'] == 7 && m['visible'] != false).length;
      final (router, _) = await _pumpApp(tester, size: const Size(1200, 6000));
      router.go('/church-education');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Pill, 'Today'), findsNWidgets(today));
    });

    testWidgets('ChurchMap passes the UI language to the map (BUG-16)', (tester) async {
      final s = SeedData(_raw()).settings;
      expect(mapsEmbedUrl(s), contains('hl=ar'));
      for (final lang in ['ar', 'en']) {
        String? url;
        await tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            locale: Locale(lang),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: SingleChildScrollView(
                child: ChurchMap(settings: s, mapView: (context, embedUrl, fallback) {
                  url = embedUrl;
                  return fallback;
                }),
              ),
            ),
          ),
        ));
        expect(url, contains('hl=$lang'));
      }
    });

    testWidgets('the next-mass season pill lists every active season (no 2-line cut)', (tester) async {
      final source = File('lib/ui/widgets/cards.dart').readAsStringSync();
      expect(source, contains('maxLines: null, // every active season name must stay readable'));
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SizedBox(width: 120, child: Pill('a b c d e f g h i j k l m n o p', maxLines: null))),
      ));
      final text = tester.widget<Text>(find.byType(Text));
      expect(text.maxLines, isNull);
      expect(text.overflow, isNull);
    });
  });

  group('?lang= sync in both directions (BUG-07)', () {
    test('resolveLangSync rules', () {
      Uri u(String s) => Uri.parse(s);
      // Toggle: the URL follows the language.
      expect(resolveLangSync(u('/church-education'), english: true, userToggled: true).redirect, '/church-education?lang=en');
      expect(resolveLangSync(u('/church-education?lang=en'), english: false, userToggled: true).redirect, '/church-education');
      // Explicit lang in the URL: the language follows it, URL kept.
      final deep = resolveLangSync(u('/church-education?lang=en'), english: false);
      expect((deep.english, deep.redirect), (true, null));
      final ar = resolveLangSync(u('/church-education?lang=ar'), english: true);
      expect((ar.english, ar.redirect), (false, '/church-education'));
      // No lang while English: in-app link keeps English, Back means Arabic.
      expect(resolveLangSync(u('/about'), english: true).redirect, '/about?lang=en');
      final back = resolveLangSync(u('/about'), english: true, fromPlatform: true);
      expect((back.english, back.redirect), (false, null));
      // Already in sync.
      final ok = resolveLangSync(u('/about?specialty=x'), english: false);
      expect((ok.english, ok.redirect), (null, null));
    });

    testWidgets('deep link, toggle, in-app links and Back keep URL and language in step', (tester) async {
      final (router, container) = await _pumpApp(tester, size: const Size(1200, 2400), locale: null);
      String lang() => container.read(localeProvider).languageCode;
      expect(lang(), 'ar');

      // Shared / in-app link with ?lang=en switches to English (URL kept).
      router.go('/church-education?lang=en');
      await tester.pumpAndSettle();
      expect((lang(), _location(router)), ('en', '/church-education?lang=en'));

      // In-app navigation keeps English.
      router.go('/about');
      await tester.pumpAndSettle();
      expect((lang(), _location(router)), ('en', '/about?lang=en'));

      // The ع toggle rewrites the URL.
      await tester.tap(find.byTooltip('العربية'));
      await tester.pumpAndSettle();
      expect((lang(), _location(router)), ('ar', '/about'));

      // Browser Back to the English URL brings English back (not stripped).
      await _platformPush(tester, '/about?lang=en');
      expect((lang(), _location(router)), ('en', '/about?lang=en'));

      // Browser Back to an Arabic (parameter-free) URL switches to Arabic.
      await _platformPush(tester, '/church-education');
      expect((lang(), _location(router)), ('ar', '/church-education'));
    });
  });

  group('admin (BUG-12, BUG-13, BUG-18, WCAG 2.5.7)', () {
    test('departed fathers are numbered from 1000', () {
      expect(reorderBase(collectionById('priests')!, status: 'departed'), 1000);
      expect(reorderBase(collectionById('priests')!), 0);
    });

    test('isEchoOfEditor: own save vs. someone else\'s edit', () {
      final shown = {'nameEn': 'A', 'bishopEn': 'X', 'updatedAt': DateTime(2026)};
      final editor = {'nameEn': 'B', 'bishopEn': 'X'};
      expect(isEchoOfEditor(shown, {'nameEn': 'B', 'bishopEn': 'X', 'updatedAt': DateTime(2027)}, editor), isTrue);
      expect(isEchoOfEditor(shown, {'nameEn': 'A', 'bishopEn': 'Y', 'updatedAt': DateTime(2027)}, editor), isFalse);
      expect(isEchoOfEditor(null, {'nameEn': 'B'}, editor), isFalse);
    });

    testWidgets('saving church info keeps the form mounted (no scroll reset)', (tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final church = Map<String, dynamic>.from(_raw()['settings']['church'] as Map)
        ..['updatedAt'] = DateTime.utc(2026, 10, 1);
      final repo = _FakeBackend(docs: {'settings/church': church});
      await tester.pumpWidget(_adminApp(ChurchInfoScreen(repo: repo)));
      await tester.pumpAndSettle();
      final before = tester.state<DocEditorState>(find.byType(DocEditor));
      final scrollable = find.descendant(of: find.byType(DocEditor), matching: find.byType(Scrollable)).first;
      await tester.drag(scrollable, const Offset(0, -400));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.descendant(of: find.byType(DocEditor), matching: find.byType(TextField)).hitTestable().first, 'edited');
      await tester.pumpAndSettle();
      final offset = tester.state<ScrollableState>(scrollable).position.pixels;
      expect(offset, greaterThan(0));
      final saving = before.save();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      expect(await saving, isTrue);
      await tester.pumpAndSettle();
      expect(tester.state<DocEditorState>(find.byType(DocEditor)), same(before));
      expect(tester.state<ScrollableState>(scrollable).position.pixels, offset);
      expect(before.dirty, isFalse);
    });

    testWidgets('saving features keeps the form mounted', (tester) async {
      tester.view.physicalSize = const Size(1200, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _FakeBackend(docs: {
        'settings/features': {...FeatureSettings.defaults.toMap(), 'updatedAt': DateTime.utc(2026, 10, 1)},
      });
      await tester.pumpWidget(_adminApp(FeaturesScreen(repo: repo)));
      await tester.pumpAndSettle();
      final before = tester.state<FeaturesEditorState>(find.byType(FeaturesEditor));
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('features-heroMotion')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(tester.state<FeaturesEditorState>(find.byType(FeaturesEditor)), same(before));
    });

    testWidgets('saving page headers and the footer keeps the form mounted; a reset page is removed', (tester) async {
      tester.view.physicalSize = const Size(1200, 9000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final stored = FeatureSettings.defaults.copyWith(
        pageHeaders: {'ask': const PageCustom(titleEn: 'Ask us'), 'about': const PageCustom(titleAr: 'عنا')},
      );
      final repo = _FakeBackend(docs: {
        'settings/features': {...stored.toMap(), 'updatedAt': DateTime.utc(2026, 10, 1)},
      });
      await tester.pumpWidget(_adminApp(FeaturesScreen(repo: repo)));
      await tester.pumpAndSettle();
      final before = tester.state<FeaturesEditorState>(find.byType(FeaturesEditor));
      await tester.tap(find.byKey(const ValueKey('features-tab-pages')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('page-ask')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pageReset-ask')));
      await tester.tap(find.byKey(const ValueKey('footer-showQuickLinks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(tester.state<FeaturesEditorState>(find.byType(FeaturesEditor)), same(before));
      expect(before.dirty, isFalse);
      final saved = repo.stored('settings/features')!;
      expect(saved['pageHeaders'], {'about': const PageCustom(titleAr: 'عنا').toMap()});
      expect((saved['footer'] as Map)['showQuickLinks'], isFalse);
    });

    testWidgets('home blocks can be reordered with single taps', (tester) async {
      tester.view.physicalSize = const Size(1200, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      FeatureSettings? saved;
      await tester.pumpWidget(_adminApp(
        FeaturesEditor(initial: FeatureSettings.defaults, onSave: (f) async => saved = f),
      ));
      final order = FeatureSettings.defaults.homeOrder;
      final second = order[1];
      final up = tester.widget<IconButton>(find.byKey(ValueKey('home-${order.first}-up')));
      expect(up.onPressed, isNull);
      await tester.tap(find.byKey(ValueKey('home-$second-up')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saved!.homeOrder.first, second);
    });

    testWidgets('overview and church info re-subscribe when the backend changes', (tester) async {
      final a = _FakeBackend(), b = _FakeBackend();
      await tester.pumpWidget(_adminApp(OverviewScreen(repo: a, role: 'owner', onOpen: (_) {})));
      expect(b.watched, isEmpty);
      await tester.pumpWidget(_adminApp(OverviewScreen(repo: b, role: 'owner', onOpen: (_) {})));
      expect(b.watched, containsAll(['settings/features', 'contact_messages']));

      Map<String, Map<String, dynamic>> church(String by) => {
            'settings/church': {
              ...Map<String, dynamic>.from(_raw()['settings']['church'] as Map),
              'updatedAt': DateTime.utc(2026, 10, 1),
              'updatedBy': by,
            },
          };
      final c = _FakeBackend(docs: church('old-church@x.test')), d = _FakeBackend(docs: church('new-church@x.test'));
      await tester.pumpWidget(_adminApp(ChurchInfoScreen(repo: c)));
      await tester.pumpAndSettle();
      expect(find.textContaining('old-church@x.test'), findsOneWidget);
      await tester.pumpWidget(_adminApp(ChurchInfoScreen(repo: d)));
      await tester.pumpAndSettle();
      expect(d.watched, contains('settings/church'));
      // The new backend's document is rendered, not the old backend's last snapshot.
      expect(find.textContaining('new-church@x.test'), findsOneWidget);
      expect(find.textContaining('old-church@x.test'), findsNothing);

      // Same path, different fields (settings/features): the form is rebuilt
      // for the new definition instead of reusing the old editor state.
      final f = _FakeBackend(docs: {'settings/features': <String, dynamic>{}});
      await tester.pumpWidget(_adminApp(ChurchInfoScreen(repo: f, doc: todaySettingsDoc)));
      await tester.pumpAndSettle();
      await tester.pumpWidget(_adminApp(ChurchInfoScreen(repo: f, doc: seasonSettingsDoc)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Venues / halls'), findsOneWidget);
    });

    testWidgets('dashboard: Today -> Season settings -> Today rebuilds each form (CHURCH-PORTAL-9)', (tester) async {
      // Both menu entries edit settings/features with different fields. The
      // dashboard used to reuse one ChurchInfoScreen, so the Season form read
      // Today's per-field state and threw on _rows['venues']!.
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _FakeBackend(docs: {'settings/features': <String, dynamic>{}});
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: AdminDashboard(
              repo: repo, uid: 'u', email: 'admin@example.org', role: AdminRoles.owner, onSignOut: () {}, initial: 'today'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('Venues / halls'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('nav-seasonSettings')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Venues / halls'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nav-today')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Venues / halls'), findsNothing);
    });

    test('open on site keeps the dashboard language', () {
      final def = collectionById('meetings')!;
      expect(publicPathFor(def, english: false), '/church-education');
      expect(publicPathFor(def, english: true), '/church-education?lang=en');
    });

    testWidgets('collection list at 320 px: move buttons on their own row, title keeps its width', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _ListBackend([
        AdminDoc('a', {'name': 'Fr. Abraam Example', 'status': 'serving', 'order': 10, 'visible': true}),
        AdminDoc('b', {'name': 'Fr. Bishoy Example', 'status': 'serving', 'order': 20, 'visible': true}),
      ]);
      await tester.pumpWidget(_adminApp(CollectionListScreen(repo: repo, def: collectionById('priests')!)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final title = find.text('Fr. Abraam Example');
      // Same room as before the move buttons existed (only hide + delete trail).
      expect(tester.getSize(title).width, greaterThanOrEqualTo(100));
      final up = find.byKey(const ValueKey('moveDown-a'));
      expect(tester.getTopLeft(up).dy, greaterThanOrEqualTo(tester.getBottomLeft(title).dy));
      await tester.tap(up);
      await tester.pumpAndSettle();
      expect(repo.reordered, ['b', 'a']);
      expect(repo.reorderedBase, 0);
    });

    testWidgets('collection list: move up/down buttons and "open on site"', (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _ListBackend([
        AdminDoc('a', {'name': 'Fr. A', 'status': 'departed', 'order': 1010}),
        AdminDoc('b', {'name': 'Fr. B', 'status': 'departed', 'order': 1020}),
      ]);
      await tester.pumpWidget(_adminApp(CollectionListScreen(repo: repo, def: collectionById('priests')!)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('priestFilter-departed')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('admin-openOnSite')), findsOneWidget);
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('moveUp-a'))).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('moveUp-b')));
      await tester.pumpAndSettle();
      expect(repo.reordered, ['b', 'a']);
      expect(repo.reorderedBase, 1000);
    });

    testWidgets('deleting an item keeps inline media in trash until permanent delete cleans up cover and gallery media',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final media = _DeleteOnlyMedia()
        ..refs.addAll({
          'cover1': ['saints/s'],
          'g1': ['saints/s'],
          'g2': ['saints/s'],
        });
      final repo = _ListBackend([
        AdminDoc('s', {
          'nameAr': 'St A',
          'order': 10,
          'image': {'source': 'inline', 'mediaId': 'cover1'},
          'gallery': [
            {'source': 'inline', 'mediaId': 'g1'},
            {'source': 'url', 'url': 'https://x.org/a.jpg'},
            {'source': 'inline', 'mediaId': 'g2'},
          ],
        }),
      ], mediaRepo: media);
      await tester.pumpWidget(_adminApp(CollectionListScreen(repo: repo, def: collectionById('saints')!)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(find.text('St A'), findsNothing);
      expect(repo.deletedIds, isEmpty);
      expect(media.deleted, isEmpty);

      // Even after 10 s, neither doc nor inline media is hard-deleted yet.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, isEmpty);
      expect(media.deleted, isEmpty);

      // Open Recently Deleted and permanently delete -> deletes doc and all inline media.
      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('permDelete-saints-s')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, ['saints/s']);
      expect(media.deleted..sort(), ['cover1', 'g1', 'g2']);
    });

    testWidgets('search clear and admin Home buttons expose tooltips (en + ar)', (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _ListBackend([AdminDoc('a', {'name': 'Fr. A', 'status': 'serving', 'order': 10})]);
      for (final (locale, clear) in [(const Locale('en'), 'Clear search'), (const Locale('ar'), 'مسح البحث')]) {
        await tester.pumpWidget(MaterialApp(
          key: ValueKey(locale),
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: CollectionListScreen(repo: repo, def: collectionById('priests')!)),
        ));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('admin-search')), 'x');
        await tester.pumpAndSettle();
        expect(find.byTooltip(clear), findsOneWidget);
      }

      await tester.pumpWidget(ProviderScope(
        overrides: [adminRepositoryProvider.overrideWithValue(null)],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const AdminPage(),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back to home'), findsOneWidget);
    });

    testWidgets('features and messages screens re-subscribe when the backend changes', (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Map<String, Map<String, dynamic>> features(String by) => {
            'settings/features': {
              ...FeatureSettings.defaults.toMap(),
              'updatedAt': DateTime.utc(2026, 10, 1),
              'updatedBy': by,
            },
          };
      final a = _FakeBackend(docs: features('old-features@x.test')), b = _FakeBackend(docs: features('new-features@x.test'));
      await tester.pumpWidget(_adminApp(FeaturesScreen(repo: a)));
      await tester.pumpAndSettle();
      expect(find.textContaining('old-features@x.test'), findsOneWidget);
      expect(b.watched, isEmpty);
      await tester.pumpWidget(_adminApp(FeaturesScreen(repo: b)));
      await tester.pumpAndSettle();
      expect(b.watched, contains('settings/features'));
      // The new backend's document is what is rendered, not the old stream's.
      expect(find.textContaining('new-features@x.test'), findsOneWidget);
      expect(find.textContaining('old-features@x.test'), findsNothing);

      final c = _ListBackend([AdminDoc('m1', {'name': 'Old Sender', 'message': 'old', 'status': 'new'})]);
      final d = _ListBackend([AdminDoc('m2', {'name': 'New Sender', 'message': 'new', 'status': 'new'})]);
      await tester.pumpWidget(_adminApp(MessagesScreen(repo: c)));
      await tester.pumpAndSettle();
      expect(find.text('Old Sender'), findsOneWidget);
      await tester.pumpWidget(_adminApp(MessagesScreen(repo: d)));
      await tester.pumpAndSettle();
      expect(d.watched, contains('contact_messages'));
      expect(find.text('New Sender'), findsOneWidget);
      expect(find.text('Old Sender'), findsNothing);

      final e = _ListBackend([AdminDoc('e1', {'email': 'old-admin@x.test', 'role': 'editor'})]);
      final g = _ListBackend([AdminDoc('g1', {'email': 'new-admin@x.test', 'role': 'editor'})]);
      await tester.pumpWidget(_adminApp(AdminsScreen(repo: e, selfUid: 'u')));
      await tester.pumpAndSettle();
      expect(find.text(ltrIsolate('old-admin@x.test')), findsOneWidget);
      await tester.pumpWidget(_adminApp(AdminsScreen(repo: g, selfUid: 'u')));
      await tester.pumpAndSettle();
      expect(g.watched, contains('admins'));
      expect(find.text(ltrIsolate('new-admin@x.test')), findsOneWidget);
      expect(find.text(ltrIsolate('old-admin@x.test')), findsNothing);
    });
  });

  group('PR #12: collection rows, new-doc saves & stream switches', () {
    testWidgets('rows with a detail page carry a badge and open the item page; others stay as before', (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _ListBackend([
        AdminDoc('on', {'nameAr': 'St On', 'order': 10, 'detailsEnabled': true}),
        AdminDoc('hidden', {'nameAr': 'St Hidden', 'order': 20, 'detailsEnabled': true, 'visible': false}),
        AdminDoc('off', {'nameAr': 'St Off', 'order': 30, 'detailsEnabled': false}),
        // Untouched item (no field): has a page since PR #14 (opt-out).
        AdminDoc('untouched', {'nameAr': 'St Untouched', 'order': 40}),
      ]);
      await tester.pumpWidget(_adminApp(CollectionListScreen(repo: repo, def: collectionById('saints')!)));
      await tester.pumpAndSettle();
      expect(find.text('Detail page'), findsNWidgets(3));
      expect(find.byKey(const ValueKey('openItem-untouched')), findsOneWidget);
      expect(find.byKey(const ValueKey('openItem-on')), findsOneWidget);
      expect(find.byKey(const ValueKey('openItem-hidden')), findsNothing, reason: 'hidden items have no public page');
      expect(find.byKey(const ValueKey('openItem-off')), findsNothing);
      expect(find.byTooltip('Open detail page on site'), findsNWidgets(2));
    });

    testWidgets('collections without detail pages never show the badge (CodeRabbit review)', (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _ListBackend([
        AdminDoc('l1', {'nameAr': 'قداس', 'weekday': 7, 'start': '08:00', 'order': 10}),
      ]);
      await tester.pumpWidget(_adminApp(CollectionListScreen(repo: repo, def: collectionById('liturgies')!)));
      await tester.pumpAndSettle();
      expect(find.text('Detail page'), findsNothing);
      expect(find.byKey(const ValueKey('openItem-l1')), findsNothing);
    });

    testWidgets('a detail-page row at 320 px x 200% text keeps its open-page button without overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 2000);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final repo = _ListBackend([
        AdminDoc('on', {'nameAr': 'St On with a fairly long name', 'order': 10, 'detailsEnabled': true}),
      ]);
      await tester.pumpWidget(_adminApp(CollectionListScreen(repo: repo, def: collectionById('saints')!)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('openItem-on')), findsOneWidget);
    });

    testWidgets('a new item saved in several writes lands in one document', (tester) async {
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _SaveBackend();
      await tester.pumpWidget(_adminApp(CollectionListScreen(repo: repo, def: collectionById('saints')!)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('admin-add-saints')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القديس');
      await tester.tap(find.byKey(const ValueKey('group-media')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('galleryUrlBtn')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('imageUrlInput')), 'https://img.example.org/a.jpg');
      await tester.tap(find.byKey(const Key('imageUrlOk')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      expect(repo.saves.map((s) => s.$1), [null, 'new-1']);
      expect(repo.saves.last.$2.keys, ['gallery']);
    });

    testWidgets('collection, messages and admins lists drop the old backend while the new one loads', (tester) async {
      final a = _ListBackend([AdminDoc('a', {'nameAr': 'Old Saint', 'order': 10})]);
      final b = _PendingBackend();
      await tester.pumpWidget(_adminApp(CollectionListScreen(repo: a, def: collectionById('saints')!)));
      await tester.pumpAndSettle();
      expect(find.text('Old Saint'), findsOneWidget);
      await tester.pumpWidget(_adminApp(CollectionListScreen(repo: b, def: collectionById('saints')!)));
      expect(find.text('Old Saint'), findsNothing);

      final c = _ListBackend([AdminDoc('m1', {'name': 'Old Sender', 'message': 'old', 'status': 'new'})]);
      await tester.pumpWidget(_adminApp(MessagesScreen(repo: c)));
      await tester.pumpAndSettle();
      expect(find.text('Old Sender'), findsOneWidget);
      await tester.pumpWidget(_adminApp(MessagesScreen(repo: _PendingBackend())));
      expect(find.text('Old Sender'), findsNothing);

      final e = _ListBackend([AdminDoc('e1', {'email': 'old-admin@x.test', 'role': 'editor'})]);
      await tester.pumpWidget(_adminApp(AdminsScreen(repo: e, selfUid: 'u')));
      await tester.pumpAndSettle();
      expect(find.text(ltrIsolate('old-admin@x.test')), findsOneWidget);
      await tester.pumpWidget(_adminApp(AdminsScreen(repo: _PendingBackend(), selfUid: 'u')));
      expect(find.text(ltrIsolate('old-admin@x.test')), findsNothing);
    });

    testWidgets('messages and admins at 320 px x 200% text reflow without overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 3000);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final msgs = _ListBackend([
        AdminDoc('m1', {
          'name': 'A sender with a fairly long name',
          'message': 'Hello there',
          'status': 'new',
          'phone': '01012345678',
          'createdAt': DateTime.utc(2026, 11, 1, 10),
        }),
      ]);
      await tester.pumpWidget(_adminApp(MessagesScreen(repo: msgs)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Delete'), findsOneWidget);
      final admins = _ListBackend([
        AdminDoc('e1', {'email': 'a.very.long.editor.address@example.org', 'role': 'editor'}),
      ]);
      await tester.pumpWidget(_adminApp(AdminsScreen(repo: admins, selfUid: 'u')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(DropdownButton<String>), findsOneWidget);
    });
  });


    group('AppShell < 360 px geometry & drawer language (ADR-061)', () {
      for (final lang in const ['ar', 'en']) {
        final isAr = lang == 'ar';
        for (final scale in const [1.0, 1.3, 2.0]) {
          testWidgets('Home and Subpages at 320 x 640 @ ${scale}x ($lang)', (tester) async {
            final (router, _) = await _pumpApp(
              tester,
              size: const Size(320, 640),
              textScale: scale,
              locale: Locale(lang),
              featuresOverride: {'push': true},
            );

            for (final route in const ['/', '/about', '/notifications']) {
              router.go(route);
              await tester.pumpAndSettle();

              expect(tester.takeException(), isNull, reason: '$route @ ${scale}x ($lang)');

              // Seal tab width is 54.0 and provides an accessible Home link with tap action
              final sealFinder = find.byKey(const Key('sealTabHome'));
              expect(sealFinder, findsOneWidget);
              expect(tester.getSize(sealFinder).width, 54.0);
              final sealSemantics = tester.widget<Semantics>(
                find.ancestor(of: sealFinder, matching: find.byType(Semantics)).first,
              );
              expect(sealSemantics.properties.link, isTrue);
              expect(sealSemantics.properties.onTap, isNotNull);

              // Short title exists, width >= 80.0, does not overlap seal tab, clearance >= 5.9 dp (6.0 dp by design)
              final titleFinder = find.byKey(const Key('appBarShortTitle'));
              expect(titleFinder, findsOneWidget);
              final titleRect = tester.getRect(titleFinder);
              final sealRect = tester.getRect(sealFinder);
              expect(titleRect.width, greaterThanOrEqualTo(80.0),
                  reason: 'Short title readable width must be >= 80.0 dp on $route ($lang)');
              expect(titleRect.overlaps(sealRect), isFalse);

              final clearance = isAr ? sealRect.left - titleRect.right : titleRect.left - sealRect.right;
              expect(clearance, greaterThanOrEqualTo(5.9),
                  reason: 'Clearance between seal and short title must be >= 6.0 dp (with 0.1 tolerance) on $route ($lang)');

              // On mobile viewports (< 600 px), the AppBar language toggle is absent from the AppBar on both Home and subpages.
              expect(find.byKey(const Key('appBarLanguageToggle')), findsNothing,
                  reason: 'AppBar language toggle must be omitted on mobile viewports (< 600 px) on $route ($lang)');

              // Unobstructed horizontal title slot width before trailing AppBar action button is >= 130.0 dp
              final menuFinder = find.byIcon(Icons.menu_rounded);
              expect(menuFinder, findsOneWidget);
              final trailingActionRect = tester.getRect(menuFinder);

              final unobstructedTitleSlotWidth = isAr
                  ? titleRect.right - trailingActionRect.right
                  : trailingActionRect.left - titleRect.left;
              expect(unobstructedTitleSlotWidth, greaterThanOrEqualTo(130.0),
                  reason: 'Unobstructed title slot width before trailing action must be >= 130.0 dp on $route ($lang)');

              // AppBar and SealTab are wrapped with RepaintBoundary
              final appBarFinder = find.byType(AppBar);
              expect(find.ancestor(of: appBarFinder, matching: find.byType(RepaintBoundary)), findsWidgets);
              expect(find.ancestor(of: sealFinder, matching: find.byType(RepaintBoundary)), findsWidgets);
            }
          });
        }

        testWidgets('Subpage /about at 320 x 640 hides bar language toggle & exposes 48+ dp drawer toggle ($lang)', (tester) async {
          final (router, container) = await _pumpApp(
            tester,
            size: const Size(320, 640),
            textScale: 1.0,
            locale: Locale(lang),
          );
          router.go('/about');
          await tester.pumpAndSettle();

          // Bar language toggle is hidden on mobile viewports (< 600 px)
          expect(find.byKey(const Key('appBarLanguageToggle')), findsNothing);

          // Open drawer
          final scaffoldFinder = find.byType(Scaffold);
          expect(scaffoldFinder, findsWidgets);
          tester.state<ScaffoldState>(scaffoldFinder.first).openEndDrawer();
          await tester.pumpAndSettle();

          final drawerToggle = find.byKey(const Key('drawerLanguageToggle'));
          expect(drawerToggle, findsOneWidget);
          await tester.ensureVisible(drawerToggle);
          await tester.pumpAndSettle();
          expect(tester.getSize(drawerToggle).height, greaterThanOrEqualTo(48.0));

          // Tapping it switches locale
          final currentLocale = container.read(localeProvider);
          await tester.tap(drawerToggle);
          await tester.pumpAndSettle();
          expect(container.read(localeProvider).languageCode, isNot(currentLocale.languageCode));
        });

        for (final size in const [Size(600, 800), Size(1024, 768)]) {
          testWidgets('Desktop viewports at ${size.width.toInt()} x ${size.height.toInt()} show bar language toggle ($lang)', (tester) async {
            final (router, _) = await _pumpApp(
              tester,
              size: size,
              textScale: 1.0,
              locale: Locale(lang),
            );
            for (final route in const ['/', '/about']) {
              router.go(route);
              await tester.pumpAndSettle();
              expect(find.byKey(const Key('appBarLanguageToggle')), findsOneWidget,
                  reason: 'AppBar language toggle must be present on desktop viewports (>= 600 px) on $route ($lang)');
            }
          });
        }
      }

      for (final size in const [Size(320, 640), Size(390, 844)]) {
        testWidgets('Drawer header displays full Arabic church name without squeezing at ${size.width.toInt()} px', (tester) async {
          final (_, container) = await _pumpApp(
            tester,
            size: size,
            textScale: 1.0,
            locale: const Locale('ar'),
          );
          final scaffoldFinder = find.byType(Scaffold);
          tester.state<ScaffoldState>(scaffoldFinder.first).openEndDrawer();
          await tester.pumpAndSettle();

          final settings = container.read(settingsProvider).value!;
          final drawer = find.byType(Drawer);
          final titleFinder = find.descendant(of: drawer, matching: find.text(settings.nameAr));
          expect(titleFinder, findsOneWidget);
          final box = tester.renderObject<RenderBox>(titleFinder);
          expect(box.size.width, greaterThanOrEqualTo(170.0),
              reason: 'Church name in drawer header must not be squeezed by inline action buttons at ${size.width.toInt()} px');
          final textWidget = tester.widget<Text>(titleFinder);
          expect(textWidget.maxLines, greaterThanOrEqualTo(4));
          expect(tester.takeException(), isNull);
        });
      }
    });

    group('Landscape < 420 px restraint (ADR-061)', () {
      for (final lang in const ['ar', 'en']) {
        testWidgets('restrains top bar and banner at 740 x 360 vs 740 x 420 ($lang)', (tester) async {
          final env = _FakeInstallEnv();
          final (router, _) = await _pumpApp(
            tester,
            size: const Size(740, 360),
            textScale: 1.0,
            locale: Locale(lang),
            installEnv: env,
          );
          router.go('/');
          await tester.pumpAndSettle();

          // TopUtilityBar is hidden on landscape < 420 px
          expect(find.byType(TopUtilityBar), findsNothing);

          // InstallBanner is deferred and not mounted on landscape < 420 px
          expect(find.byType(InstallBanner), findsNothing);

          // At 740 x 420, TopUtilityBar is shown again
          tester.view.physicalSize = const Size(740, 420);
          await tester.pumpAndSettle();
          expect(find.byType(TopUtilityBar), findsOneWidget);
        });
      }
    });

    group('320 px at 200% text: notifications, battery and readings routes (ADR-061)', () {
      for (final lang in const ['ar', 'en']) {
        testWidgets('routes /notifications, /notifications/battery, /readings/2026-11-08 ($lang)', (tester) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('church_portal_readings_2026-11-08', jsonEncode(_sampleKatamerosFixture));
          final (router, _) = await _pumpApp(
            tester,
            size: const Size(320, 640),
            textScale: 2.0,
            locale: Locale(lang),
            featuresOverride: {'push': true},
          );

          router.go('/notifications');
          for (var i = 0; i < 35; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
          }
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull, reason: '/notifications ($lang)');

          router.go('/notifications/battery');
          for (var i = 0; i < 35; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
          }
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull, reason: '/notifications/battery ($lang)');

          router.go('/readings/2026-11-08');
          for (var i = 0; i < 35; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
          }
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull, reason: '/readings/2026-11-08 ($lang)');
        });
      }
    });

    group('320 px at 1.3x text: liturgical themes sweep across 7 occasions (ADR-061)', () {
      for (final themeKey in ThemePresets.occasions) {
        testWidgets('occasion theme $themeKey on / and /readings/2026-11-08', (tester) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('church_portal_readings_2026-11-08', jsonEncode(_sampleKatamerosFixture));
          final (router, _) = await _pumpApp(
            tester,
            size: const Size(320, 640),
            textScale: 1.3,
            locale: const Locale('ar'),
            theme: themeKey,
          );

          for (final route in const ['/', '/readings/2026-11-08']) {
            router.go(route);
            for (var i = 0; i < 35; i++) {
              await tester.pump(const Duration(milliseconds: 100));
              if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
            }
            await tester.pump(const Duration(milliseconds: 100));
            expect(tester.takeException(), isNull, reason: 'Occasion $themeKey on $route');
          }
        });
      }
    });

    group('Modal bottom sheets & banners at 320 x 568 @ 2.0x with keyboard insets (ADR-061)', () {
      testWidgets('showApkInstallGuide on Android navigates steps without overflow', (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(tester.view.resetViewInsets);

        await tester.pumpWidget(MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('ar'), primary: AppColors.burgundy),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => showApkInstallGuide(ctx, apkSizeMb: 18.5),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final nextBtn = find.text('التالي');
        if (nextBtn.evaluate().isNotEmpty) {
          await tester.tap(nextBtn, warnIfMissed: false);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      });

      testWidgets('showIosInstallSteps renders iOS fallback steps without overflow', (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(tester.view.resetViewInsets);

        await tester.pumpWidget(MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('ar'), primary: AppColors.burgundy),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => showIosInstallSteps(ctx),
                  child: const Text('Open iOS'),
                ),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open iOS'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('UpdateBanner and UpdateSheet render without overflow', (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(tester.view.resetViewInsets);

        const decision = UpdateDecision(
          hasUpdate: true,
          targetVersion: '1.2.0',
          notesAr: 'تحسينات وإصلاحات جديدة للمستخدمين',
          notesEn: 'New improvements and bugfixes for all users',
        );

        await tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar'), primary: AppColors.burgundy),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () => UpdateBanner.showUpdateSheet(ctx, decision),
                    child: const Text('Open Update'),
                  ),
                ),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Update'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('showReminderSheet renders without overflow', (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(tester.view.resetViewInsets);

        await tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar'), primary: AppColors.burgundy),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () => showReminderSheet(
                      ctx,
                      eventKey: 'lit-1',
                      title: {'ar': 'قداس الأحد الأول', 'en': 'First Sunday Liturgy'},
                      startsAt: DateTime.utc(2026, 11, 15, 6, 30),
                      recurring: true,
                    ),
                    child: const Text('Open Reminder'),
                  ),
                ),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Reminder'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('MyRemindersSection renders with reminders at 320 px x 2.0x without overflow', (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final container = ProviderContainer(overrides: [
          userRemindersProvider.overrideWith(() => _FixedReminders([
            Reminder(
              eventKey: 'lit-1',
              title: {'ar': 'قداس الأحد باكر', 'en': 'Sunday Early Liturgy'},
              startsAt: DateTime.utc(2026, 11, 15, 6, 30),
              lead: 60,
              every: true,
              createdAt: DateTime.utc(2026, 11, 1, 10, 0),
            ),
          ])),
          nowProvider.overrideWith((ref) => Stream.value(_now)),
        ]);
        addTearDown(container.dispose);

        await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar'), primary: AppColors.burgundy),
            home: const Scaffold(
              body: SingleChildScrollView(child: MyRemindersSection()),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    });

    group('Admin AppAndNotificationsScreen narrow viewport reflow (ADR-061)', () {
      final viewports = [
        (const Size(390, 844), 1.0),
        (const Size(390, 844), 1.3),
        (const Size(320, 640), 1.0),
        (const Size(320, 640), 1.3),
      ];

      for (final (size, scale) in viewports) {
        for (final lang in const ['ar', 'en']) {
          testWidgets('AppAndNotificationsScreen at ${size.width.toInt()}x${size.height.toInt()} @ ${scale}x ($lang)', (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.view.reset);
            addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

            final repo = _FakeAdminRepo({
              'settings/features': {
                'push': true,
                'pushTypes': ['announcements', 'reminders'],
              },
              'settings/notifications': {
                'sentLog': <String>[],
              },
              'meta/push_plan': <String, dynamic>{},
              'meta/push_topics': <String, dynamic>{},
            });
            addTearDown(repo.dispose);

            await tester.pumpWidget(MaterialApp(
              locale: Locale(lang),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(Locale(lang), primary: AppColors.burgundy),
              home: Scaffold(body: AppAndNotificationsScreen(repo: repo)),
            ));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          });
        }
      }
    });

    group('Admin CollectionListScreen undo SnackBar at 320px / 200%', () {
      for (final lang in const ['ar', 'en']) {
        testWidgets('undo SnackBar is legible, overflow-free, and unobstructed by FAB at 320px / 200% ($lang)', (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final repo = _ListBackend(
            [
              AdminDoc('s1', {'nameAr': 'مارمرقس', 'nameEn': 'St. Mark', 'order': 10}),
              AdminDoc('s2', {'nameAr': 'مارجرجس', 'nameEn': 'St. George', 'order': 20}),
              AdminDoc('s3', {'nameAr': 'مارمينا', 'nameEn': 'St. Mina', 'order': 30}),
            ],
            collectionFilter: 'saints',
          );
          await tester.pumpWidget(ProviderScope(
            child: MaterialApp(
              locale: Locale(lang),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(Locale(lang), primary: AppColors.burgundy),
              home: AdminDashboard(
                repo: repo,
                uid: 'u',
                email: 'admin@example.org',
                role: AdminRoles.owner,
                onSignOut: () {},
                initial: 'saints',
              ),
            ),
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Single delete: SnackBar + Undo button must fit 320px without FAB overlap.
          final del1 = find.byKey(const ValueKey('delete-s1'));
          await tester.scrollUntilVisible(
            del1,
            150,
            scrollable: find
                .descendant(
                  of: find.descendant(of: find.byType(CollectionListScreen), matching: find.byType(CustomScrollView)).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.ensureVisible(del1);
          await tester.pumpAndSettle();
          await tester.tap(del1);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('confirm-ok')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final snackFinder = find.byType(SnackBar);
          final actionFinder = find.byType(SnackBarAction);
          expect(snackFinder, findsOneWidget);
          expect(actionFinder, findsOneWidget);
          expect(find.byType(FloatingActionButton), findsNothing);

          final snackRect = tester.getRect(snackFinder);
          final actionRect = tester.getRect(actionFinder);
          expect(snackRect.left, greaterThanOrEqualTo(0));
          expect(snackRect.right, lessThanOrEqualTo(320));
          expect(snackRect.bottom, lessThanOrEqualTo(640));
          expect(actionRect.left, greaterThanOrEqualTo(0));
          expect(actionRect.right, lessThanOrEqualTo(320));

          // Tapping Undo works cleanly without being intercepted by FAB.
          await tester.tap(actionFinder);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(repo.deletedIds, isEmpty);

          // Consecutive deletes ("تراجع عن الكل" / "Undo all") also fit 320px / 200% unobstructed.
          await tester.ensureVisible(del1);
          await tester.pumpAndSettle();
          await tester.tap(del1);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('confirm-ok')));
          await tester.pumpAndSettle();
          final del2 = find.byKey(const ValueKey('delete-s2'));
          await Scrollable.ensureVisible(tester.element(del2), alignment: 0.0);
          await tester.pumpAndSettle();
          await tester.tap(del2);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('confirm-ok')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text(lang == 'ar' ? 'تراجع عن الكل' : 'Undo all'), findsOneWidget);

          final multiSnackRect = tester.getRect(snackFinder);
          final multiActionRect = tester.getRect(actionFinder);
          expect(multiSnackRect.left, greaterThanOrEqualTo(0));
          expect(multiSnackRect.right, lessThanOrEqualTo(320));
          expect(multiActionRect.left, greaterThanOrEqualTo(0));
          expect(multiActionRect.right, lessThanOrEqualTo(320));
          expect(find.byType(FloatingActionButton), findsNothing);

          await tester.tap(actionFinder);
          await tester.pumpAndSettle();
          expect(repo.deletedIds, isEmpty);
        });

        testWidgets('last card delete button clears FAB when scrolled to bottom at 320px / 200% ($lang)',
            (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final repo = _ListBackend(
            [
              for (var i = 1; i <= 8; i++)
                AdminDoc('s$i', {'nameAr': 'مارمرقس $i', 'nameEn': 'St. Mark $i', 'order': i * 10}),
            ],
            collectionFilter: 'saints',
          );
          await tester.pumpWidget(ProviderScope(
            child: MaterialApp(
              locale: Locale(lang),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(Locale(lang), primary: AppColors.burgundy),
              home: AdminDashboard(
                repo: repo,
                uid: 'u',
                email: 'admin@example.org',
                role: AdminRoles.owner,
                onSignOut: () {},
                initial: 'saints',
              ),
            ),
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final scrollView = tester.widget<CustomScrollView>(
            find.descendant(of: find.byType(CollectionListScreen), matching: find.byType(CustomScrollView)).first,
          );
          final scrollable = tester.state<ScrollableState>(
            find.descendant(of: find.byWidget(scrollView), matching: find.byType(Scrollable)).first,
          );
          scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
          await tester.pumpAndSettle();

          final lastDelete = find.byKey(const ValueKey('delete-s8'));
          expect(lastDelete, findsOneWidget);
          expect(find.byType(FloatingActionButton), findsNothing);

          final deleteRect = tester.getRect(lastDelete);
          expect(deleteRect.bottom, lessThanOrEqualTo(640));

          // Tapping the last card's delete button works directly and shows SnackBar cleanly.
          await tester.tap(lastDelete);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('confirm-ok')));
          await tester.pumpAndSettle();
          final snackRect = tester.getRect(find.byType(SnackBar));
          expect(snackRect.bottom, lessThanOrEqualTo(640));

          // Also verify categories (_categoryTile / _categoriesBody) bottom padding clears FAB.
          final catRepo = _ListBackend(
            [
              for (var i = 1; i <= 6; i++)
                AdminDoc('cat$i', {'nameAr': 'قسم $i', 'nameEn': 'Section $i', 'slug': 'sec-$i', 'order': i * 10}),
            ],
            collectionFilter: 'categories',
          );
          await tester.pumpWidget(ProviderScope(
            child: MaterialApp(
              locale: Locale(lang),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(Locale(lang), primary: AppColors.burgundy),
              home: AdminDashboard(
                key: const ValueKey('categories-dashboard'),
                repo: catRepo,
                uid: 'u',
                email: 'admin@example.org',
                role: AdminRoles.owner,
                onSignOut: () {},
                initial: 'categories',
              ),
            ),
          ));
          await tester.pumpAndSettle();
          final catScroll = tester.state<ScrollableState>(
            find
                .descendant(
                  of: find.descendant(of: find.byType(CollectionListScreen), matching: find.byType(CustomScrollView)).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          catScroll.position.jumpTo(catScroll.position.maxScrollExtent);
          await tester.pumpAndSettle();
          final lastCatDelete = find.byKey(const ValueKey('delete-cat6'));
          expect(lastCatDelete, findsOneWidget);
          expect(find.byType(FloatingActionButton), findsNothing);
          final catDeleteRect = tester.getRect(lastCatDelete);
          expect(catDeleteRect.bottom, lessThanOrEqualTo(640));
        });
      }
    });

    group('Admin NotificationsAdminSection draft errors at 320px / 200%', () {
      for (final lang in const ['ar', 'en']) {
        testWidgets('NotificationsAdminSection draft editor with multiple field errors and expanded English tile has zero overflow at 320px / 200% ($lang)',
            (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final repo = _FakeAdminRepo({
            'settings/features': {
              'push': true,
              'englishEnabled': true,
              'pushTypes': ['announcements', 'reminders'],
            },
            'settings/notifications': {'sentLog': <String>[]},
            'meta/push_plan': <String, dynamic>{},
            'meta/push_topics': <String, dynamic>{},
          });
          addTearDown(repo.dispose);

          await tester.pumpWidget(MaterialApp(
            locale: Locale(lang),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(Locale(lang), primary: AppColors.burgundy),
            home: Scaffold(body: NotificationsAdminSection(repo: repo)),
          ));
          await tester.pumpAndSettle();

          final addBtn = find.byKey(const ValueKey('addScheduledPush'));
          await tester.ensureVisible(addBtn);
          await tester.pumpAndSettle();
          await tester.tap(addBtn);
          await tester.pumpAndSettle();

          // Put invalid English title while tile is collapsed, leave Arabic empty, then tap save.
          final enHeader = find.descendant(
            of: find.byKey(const ValueKey('draft-english')),
            matching: find.byIcon(Icons.translate),
          );
          await tester.ensureVisible(enHeader);
          await tester.pumpAndSettle();
          await tester.tap(enHeader);
          await tester.pumpAndSettle();
          // Use >120 UTF-16 units via emojis so LengthLimitingTextInputFormatter(120) lets it pass to validator.
          await tester.enterText(find.byKey(const ValueKey('draft-titleEn')), '🙏' * 61);
          await tester.ensureVisible(enHeader);
          await tester.pumpAndSettle();
          await tester.tap(enHeader);
          await tester.pumpAndSettle();

          final saveBtn = find.byKey(const ValueKey('save-push'));
          await tester.ensureVisible(saveBtn);
          await tester.pumpAndSettle();
          await tester.tap(saveBtn);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          final titleEn = find.byKey(const ValueKey('draft-titleEn'));
          await tester.ensureVisible(titleEn);
          await tester.pumpAndSettle();
          expect(titleEn, findsOneWidget);
          expect(tester.widget<TextField>(titleEn).decoration?.errorText, isNotNull);
          expect(tester.takeException(), isNull);
        });
      }
    });

    group('Mobile drawer active-item contrast', () {
      testWidgets('selected drawer ListTile paints onto Material above WarmBackdrop with >= 4.5 contrast across widths and locales',
          (tester) async {
        for (final width in [320.0, 390.0, 400.0]) {
          for (final locale in [const Locale('ar'), const Locale('en')]) {
            for (final themeKey in ['burgundy', 'holyWeek']) {
              final (router, _) = await _pumpApp(
                tester,
                size: Size(width, 844),
                locale: locale,
                theme: themeKey,
              );
              router.go('/mass-schedule');
              await tester.pumpAndSettle();

              await tester.tap(find.byIcon(Icons.menu_rounded));
              await tester.pumpAndSettle();

              final drawerFinder = find.byType(Drawer);
              expect(drawerFinder, findsOneWidget);

              final selectedTileFinder = find.descendant(
                of: drawerFinder,
                matching: find.byWidgetPredicate((w) => w is ListTile && w.selected),
              );
              expect(selectedTileFinder, findsOneWidget);

              final selectedTile = tester.widget<ListTile>(selectedTileFinder);
              expect(selectedTile.selectedColor, isNotNull);
              expect(selectedTile.selectedTileColor, isNotNull);
              expect(
                contrast(selectedTile.selectedColor!, selectedTile.selectedTileColor!),
                greaterThanOrEqualTo(4.5),
                reason: 'drawer selected item needs >= 4.5 contrast for $themeKey',
              );

              // The nearest Material ancestor of the selected ListTile must be a transparent Material inside
              // Drawer above WarmBackdrop; otherwise WarmBackdrop paints over selectedTileColor and leaves
              // light onBar text directly over cream paper.
              final transparentDrawerMaterial = find.descendant(
                of: drawerFinder,
                matching: find.ancestor(
                  of: selectedTileFinder,
                  matching: find.byWidgetPredicate((w) => w is Material && w.type == MaterialType.transparency),
                ),
              );
              expect(
                transparentDrawerMaterial,
                findsOneWidget,
                reason: 'ListTile ink must paint on a transparent Material inside Drawer above WarmBackdrop',
              );
              final backdrop = find.descendant(of: drawerFinder, matching: find.byType(WarmBackdrop));
              expect(backdrop, findsOneWidget);
              expect(
                find.descendant(of: transparentDrawerMaterial, matching: backdrop),
                findsNothing,
                reason: 'WarmBackdrop must not cover the Material that selectedTileColor paints on',
              );

              await tester.tapAt(const Offset(10, 10));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
            }
          }
        }
      });
    });

    group('PR 11.2: Admin AppBar, Holy Week contrast & public update buttons', () {
      ThemeData themeFor(String key, [Locale locale = const Locale('en')]) =>
          buildTheme(locale, palette: ThemePresets.palettes[key]!, key: key);

      Color buttonMaterialBg(WidgetTester tester, Finder btnFinder, Color surfaceFallback) {
        final mat = tester.widget<Material>(find.descendant(of: btnFinder, matching: find.byType(Material)).first);
        final c = mat.color ?? surfaceFallback;
        return c.a < 1 ? over(c, surfaceFallback) : c;
      }

      Color buttonTextFg(WidgetTester tester, Finder btnFinder) {
        final label = find.descendant(of: btnFinder, matching: find.byType(Text)).first;
        final t = tester.widget<Text>(label);
        return t.style?.color ?? DefaultTextStyle.of(tester.element(label)).style.color!;
      }

      testWidgets('destructive FilledButtons & unread badge keep >= 4.5:1 contrast across light & holyWeek themes',
          (tester) async {
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        for (final key in const [ThemePresets.goldenHour, ThemePresets.holyWeek]) {
          final pal = OccasionColors(ThemePresets.palettes[key]!, key: key);

          // 1. confirmNamedAction(destructive: true)
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => confirmNamedAction(
                    ctx,
                    summary: 'Delete item?',
                    actionLabel: 'Delete',
                    destructive: true,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ));
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
          final confirmBtn = find.byKey(const ValueKey('confirm-ok'));
          expect(
            contrast(buttonTextFg(tester, confirmBtn), buttonMaterialBg(tester, confirmBtn, pal.surface)),
            greaterThanOrEqualTo(4.5),
            reason: 'confirmNamedAction destructive button in $key',
          );
          await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
          await tester.pumpAndSettle();

          // 2. Category delete dialog FilledButton
          final catRepo = _ListBackend([
            AdminDoc('cat1', {'nameAr': 'قسم', 'nameEn': 'Section', 'slug': 'sec', 'order': 10}),
          ], collectionFilter: 'categories');
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: Scaffold(body: CollectionListScreen(repo: catRepo, def: collectionById('categories')!)),
          ));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('delete-cat1')));
          await tester.pumpAndSettle();
          final catDelBtn = find.descendant(
            of: find.byKey(const Key('deleteCategoryDialog')),
            matching: find.byType(FilledButton),
          );
          expect(
            contrast(buttonTextFg(tester, catDelBtn), buttonMaterialBg(tester, catDelBtn, pal.surface)),
            greaterThanOrEqualTo(4.5),
            reason: 'deleteCategoryDialog FilledButton in $key',
          );
          await tester.tap(find.descendant(of: find.byKey(const Key('deleteCategoryDialog')), matching: find.byType(TextButton)));
          await tester.pumpAndSettle();

          // 3. AdminDashboard unread messages badge
          final msgRepo = _ListBackend(
            [AdminDoc('m1', {'status': 'new', 'name': 'A', 'message': 'Hi'})],
            collectionFilter: 'contact_messages',
          );
          await tester.pumpWidget(ProviderScope(
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: themeFor(key),
              home: AdminDashboard(
                repo: msgRepo,
                uid: 'u',
                email: 'admin@example.org',
                role: AdminRoles.owner,
                onSignOut: () {},
              ),
            ),
          ));
          await tester.pumpAndSettle();
          final badgeFinder = find.byKey(const ValueKey('nav-messages-badge'));
          expect(badgeFinder, findsOneWidget);
          final badgeBox = tester.widget<DecoratedBox>(
            find.descendant(of: badgeFinder, matching: find.byType(DecoratedBox)).first,
          );
          final badgeText = tester.widget<Text>(find.descendant(of: badgeFinder, matching: find.byType(Text)));
          expect(
            contrast(badgeText.style!.color!, (badgeBox.decoration as BoxDecoration).color!),
            greaterThanOrEqualTo(4.5),
            reason: 'nav-messages-badge in $key',
          );

          // 4. MediaSweepCard destructive delete button
          final orphanMedia = _OrphanMediaRepo();
          final sweepRepo = _ListBackend(const [], mediaRepo: orphanMedia);
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: Scaffold(body: SingleChildScrollView(child: MediaSweepCard(key: ValueKey('sweep-$key'), repo: sweepRepo))),
          ));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('adv-media-select-all')));
          await tester.pumpAndSettle();
          final sweepDelBtn = find.byKey(const ValueKey('adv-media-delete'));
          expect(
            contrast(buttonTextFg(tester, sweepDelBtn), buttonMaterialBg(tester, sweepDelBtn, pal.surface)),
            greaterThanOrEqualTo(4.5),
            reason: 'adv-media-delete in $key',
          );
        }
      });

      testWidgets('admin AppBar actions use primary (Save) and ink (Preview & LanguageToggle) with >= 4.5:1 contrast',
          (tester) async {
        addTearDown(tester.view.reset);
        final pagesDef = collectionById('pages')!;
        for (final key in const [ThemePresets.goldenHour, ThemePresets.holyWeek]) {
          final pal = OccasionColors(ThemePresets.palettes[key]!, key: key);
          for (final width in const [400.0, 900.0]) {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1;
            await tester.pumpWidget(MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: themeFor(key),
              home: DocEditor(
                title: 'Edit page',
                help: '',
                fields: pagesDef.fields,
                def: pagesDef,
                popOnSave: true,
                onSave: (_) async {},
              ),
            ));
            await tester.pumpAndSettle();
            final appBarEl = tester.element(find.byType(AppBar).first);
            final barRaw = Theme.of(appBarEl).appBarTheme.backgroundColor!;
            for (final under in [pal.background, pal.surface]) {
              final barGround = over(barRaw, under);
              expect(find.byKey(const Key('editor-save-top')), findsNothing);

              final previewFinder = find.byKey(const Key('editor-preview-top'));
              final previewIcon = tester.widget<Icon>(find.descendant(of: previewFinder, matching: find.byType(Icon)));
              expect(previewIcon.color, pal.ink, reason: 'editor-preview-top icon color in $key @ $width');
              expect(contrast(previewIcon.color!, barGround), greaterThanOrEqualTo(4.5),
                  reason: 'editor-preview-top icon contrast in $key @ $width');
              if (width >= 480) {
                final previewText = tester.widget<Text>(find.descendant(of: previewFinder, matching: find.byType(Text)));
                expect(previewText.style?.color, pal.ink, reason: 'editor-preview-top text in $key');
                expect(contrast(previewText.style!.color!, barGround), greaterThanOrEqualTo(4.5),
                    reason: 'editor-preview-top text contrast in $key');
              }
            }
          }

          // LanguageToggle on admin AppBar
          await tester.pumpWidget(ProviderScope(
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: themeFor(key),
              home: Scaffold(appBar: AppBar(actions: const [LanguageToggle()])),
            ),
          ));
          await tester.pumpAndSettle();
          final langAppBarEl = tester.element(find.byType(AppBar).first);
          final langBarGround = over(Theme.of(langAppBarEl).appBarTheme.backgroundColor!, pal.background);
          final langText = tester.widget<Text>(
              find.descendant(of: find.byType(LanguageToggle), matching: find.byType(Text)));
          expect(langText.style?.color, pal.ink, reason: 'LanguageToggle color in $key');
          expect(contrast(langText.style!.color!, langBarGround), greaterThanOrEqualTo(4.5),
              reason: 'LanguageToggle contrast in $key');

          // PagePreviewScreen preview-lang-toggle
          await tester.pumpWidget(ProviderScope(
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: themeFor(key),
              home: const PagePreviewScreen(
                page: CustomPage(id: 'p1', slug: 'p1', titleAr: 'ص', titleEn: 'P'),
                englishEnabled: true,
              ),
            ),
          ));
          await tester.pumpAndSettle();
          final prevAppBarEl = tester.element(find.byType(AppBar).first);
          final prevBarGround = over(Theme.of(prevAppBarEl).appBarTheme.backgroundColor!, pal.background);
          final prevToggle = find.byKey(const Key('preview-lang-toggle'));
          final prevIcon = tester.widget<Icon>(find.descendant(of: prevToggle, matching: find.byType(Icon)));
          final prevText = tester.widget<Text>(find.descendant(of: prevToggle, matching: find.byType(Text)));
          expect(prevIcon.color, pal.ink, reason: 'preview-lang-toggle icon in $key');
          expect(prevText.style?.color, pal.ink, reason: 'preview-lang-toggle text in $key');
          expect(contrast(prevIcon.color!, prevBarGround), greaterThanOrEqualTo(4.5));
          expect(contrast(prevText.style!.color!, prevBarGround), greaterThanOrEqualTo(4.5));
        }
      });

      testWidgets('disabled FilledButton loading spinners keep >= 3:1 contrast on disabled button surface across themes',
          (tester) async {
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        // 1. /contact disabled send spinner across all 7 occasion themes
        for (final key in ThemePresets.occasions) {
          resetContactRateLimiterForTest();
          final completer = Completer<ContactSubmitResult>();
          final repo = _PendingContactRepo(_seed(theme: key), completer);
          final pal = OccasionColors(ThemePresets.palettes[key]!, key: key);
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('contact-scope-$key'),
            overrides: [
              repositoryProvider.overrideWithValue(repo),
              nowProvider.overrideWith((ref) => Stream.value(_now)),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: themeFor(key),
              home: Scaffold(body: SingleChildScrollView(child: ContactForm(key: ValueKey('contact-$key')))),
            ),
          ));
          await tester.pumpAndSettle();
          final fields = find.byType(TextField);
          await tester.enterText(fields.at(0), 'Mina Adel');
          await tester.enterText(fields.at(1), '01012345678');
          await tester.enterText(fields.at(3), 'Question about liturgy time');
          await tester.tap(find.byType(CheckboxListTile));
          await tester.pump();
          await tester.tap(find.byKey(const Key('contactSendButton')));
          await tester.pump();

          final btnFinder = find.byKey(const Key('contactSendButton'));
          expect(tester.widget<FilledButton>(btnFinder).onPressed, isNull, reason: 'contactSendButton disabled in $key');
          final spinner = tester.widget<CircularProgressIndicator>(
              find.descendant(of: btnFinder, matching: find.byType(CircularProgressIndicator)));
          final spinnerColor = spinner.color ?? Theme.of(tester.element(btnFinder)).colorScheme.primary;
          final btnBg = buttonMaterialBg(tester, btnFinder, pal.surface);
          expect(contrast(spinnerColor, btnBg), greaterThanOrEqualTo(3.0), reason: 'contactSendButton spinner in $key');

          completer.complete(ContactSubmitResult.sent);
          await tester.pumpAndSettle();
        }

        // 2. Admin loading FilledButtons (UnsavedBar, AdminLoginForm, DocEditor, MediaSweepCard, NotificationsAdminSection)
        for (final key in const [ThemePresets.goldenHour, ThemePresets.holyWeek]) {
          final pal = OccasionColors(ThemePresets.palettes[key]!, key: key);

          // UnsavedBar
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            themeAnimationDuration: Duration.zero,
            home: Scaffold(body: UnsavedBar(dirty: true, saving: true, onSave: () {}, onCancel: () {})),
          ));
          final unsavedBtn = find.byKey(const ValueKey('unsaved-bar-save'));
          final unsavedSpinner = tester.widget<CircularProgressIndicator>(
              find.descendant(of: unsavedBtn, matching: find.byType(CircularProgressIndicator)));
          expect(
            contrast(unsavedSpinner.color ?? pal.primary, buttonMaterialBg(tester, unsavedBtn, pal.surface)),
            greaterThanOrEqualTo(3.0),
            reason: 'unsaved-bar-save spinner in $key',
          );

          // AdminLoginForm
          final loginCompleter = Completer<void>();
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: Scaffold(
              body: AdminLoginForm(
                key: ValueKey('login-$key'),
                onSignIn: (_, _, {rememberMe = false}) => loginCompleter.future,
                onResetPassword: (_) async => true,
              ),
            ),
          ));
          await tester.enterText(find.byKey(const ValueKey('login-email')), 'a@example.org');
          await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
          await tester.tap(find.byKey(const ValueKey('login-submit')));
          await tester.pump();
          final loginBtn = find.byKey(const ValueKey('login-submit'));
          final loginSpinner = tester.widget<CircularProgressIndicator>(
              find.descendant(of: loginBtn, matching: find.byType(CircularProgressIndicator)));
          expect(
            contrast(loginSpinner.color ?? pal.primary, buttonMaterialBg(tester, loginBtn, pal.surface)),
            greaterThanOrEqualTo(3.0),
            reason: 'login-submit spinner in $key',
          );
          loginCompleter.complete();
          await tester.pumpAndSettle();

          // DocEditor
          final docCompleter = Completer<void>();
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: DocEditor(
              key: ValueKey('doc-editor-$key'),
              title: 'Edit',
              help: '',
              fields: const [FieldDef('nameAr', 'الاسم', 'Name', FieldType.text, required: true)],
              popOnSave: false,
              onSave: (_) => docCompleter.future,
            ),
          ));
          await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'Test');
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
          await tester.pump();
          final docBtn = find.byKey(const ValueKey('unsaved-bar-save'));
          final docSpinner = tester.widget<CircularProgressIndicator>(
              find.descendant(of: docBtn, matching: find.byType(CircularProgressIndicator)));
          expect(
            contrast(docSpinner.color ?? pal.primary, buttonMaterialBg(tester, docBtn, pal.background)),
            greaterThanOrEqualTo(3.0),
            reason: 'editor-save spinner in $key',
          );
          docCompleter.complete();
          await tester.pumpAndSettle();

          // MediaSweepCard
          final sweepDelCompleter = Completer<void>();
          final sweepRepo = _ListBackend(const [], mediaRepo: _OrphanMediaRepo(deleteCompleter: sweepDelCompleter));
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: Scaffold(body: SingleChildScrollView(child: MediaSweepCard(key: ValueKey('sweep-$key'), repo: sweepRepo))),
          ));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('adv-media-select-all')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('adv-media-delete')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('confirm-ok')));
          await tester.pump();
          final sweepDelBtn = find.byKey(const ValueKey('adv-media-delete'));
          final sweepSpinner = tester.widget<CircularProgressIndicator>(
              find.descendant(of: sweepDelBtn, matching: find.byType(CircularProgressIndicator)));
          expect(
            contrast(sweepSpinner.color ?? pal.primary, buttonMaterialBg(tester, sweepDelBtn, pal.surface)),
            greaterThanOrEqualTo(3.0),
            reason: 'adv-media-delete spinner in $key',
          );
          sweepDelCompleter.complete();
          await tester.pumpAndSettle();

          // NotificationsAdminSection
          final notifSaveCompleter = Completer<void>();
          final notifRepo = _PendingSaveAdminRepo({
            'settings/features': {'push': true, 'pushTypes': ['announcements']},
            'settings/notifications': {'sentLog': <String>[]},
            'meta/push_plan': <String, dynamic>{},
            'meta/push_topics': <String, dynamic>{},
          }, notifSaveCompleter);
          addTearDown(notifRepo.dispose);
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: Scaffold(body: NotificationsAdminSection(key: ValueKey('notif-save-$key'), repo: notifRepo)),
          ));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('addScheduledPush')));
          await tester.pumpAndSettle();
          await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'تنبيه');
          await tester.enterText(find.byKey(const ValueKey('draft-bodyAr')), 'نص التنبيه');
          await tester.tap(find.byKey(const ValueKey('save-push')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('confirm-ok')));
          await tester.pump();
          final savePushBtn = find.byKey(const ValueKey('save-push'));
          final savePushSpinner = tester.widget<CircularProgressIndicator>(
              find.descendant(of: savePushBtn, matching: find.byType(CircularProgressIndicator)));
          expect(
            contrast(savePushSpinner.color ?? pal.primary, buttonMaterialBg(tester, savePushBtn, pal.surface)),
            greaterThanOrEqualTo(3.0),
            reason: 'save-push spinner in $key',
          );
          notifSaveCompleter.complete();
          await tester.pumpAndSettle();
        }
      });

      testWidgets('admin status pills keep >= 4.5:1 contrast across light & holyWeek themes', (tester) async {
        tester.view.physicalSize = const Size(1200, 3000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        for (final key in const [ThemePresets.goldenHour, ThemePresets.holyWeek]) {
          final pal = OccasionColors(ThemePresets.palettes[key]!, key: key);

          // 1. CollectionListScreen _Tag pills (visible, hidden, stopped, expired, sample, detailPage)
          final past = DateTime.now().toUtc().subtract(const Duration(days: 5)).toIso8601String();
          final saintsRepo = _ListBackend([
            AdminDoc('s-vis', {'nameAr': 'St Vis', 'order': 10, 'visible': true, 'detailsEnabled': true}),
            AdminDoc('s-hid', {'nameAr': 'St Hid', 'order': 20, 'visible': false, 'sample': true}),
            AdminDoc('s-stop', {'nameAr': 'St Stop', 'order': 30, 'visible': true, 'active': false}),
            AdminDoc('s-exp', {'nameAr': 'St Exp', 'order': 50, 'visible': true, 'endsAt': past}),
          ]);
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: Scaffold(body: CollectionListScreen(repo: saintsRepo, def: collectionById('saints')!)),
          ));
          await tester.pumpAndSettle();
          for (final tagText in ['Visible', 'Hidden', 'Stopped', 'Expired', 'Sample', 'Detail page']) {
            final textFinder = find.descendant(of: find.byType(Card), matching: find.text(tagText)).first;
            final boxFinder = find.ancestor(
              of: textFinder,
              matching: find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color != null),
            ).first;
            final boxColor = (tester.widget<Container>(boxFinder).decoration! as BoxDecoration).color!;
            final fg = tester.widget<Text>(textFinder).style!.color!;
            for (final base in [pal.surface, pal.surfaceAlt]) {
              expect(contrast(fg, over(boxColor, base)), greaterThanOrEqualTo(4.5),
                  reason: '_Tag "$tagText" in $key on $base');
            }
          }

          // 2. NotificationsAdminSection _phaseLook pills (scheduled, ok, partial, unconfirmed, expired, error)
          final futureAt = DateTime.now().toUtc().add(const Duration(days: 2));
          final pastAt = DateTime.now().toUtc().subtract(const Duration(days: 2));
          final notifRepo = _FakeAdminRepo({
            'settings/features': {'push': true, 'pushTypes': ['announcements']},
            'settings/notifications': {
              'schedule': [
                ScheduledNotification(id: 'n1', atUtc: futureAt, titleAr: 'موعد', bodyAr: 'ب').toRow(),
                ScheduledNotification(id: 'n2', atUtc: pastAt, titleAr: 'تم', bodyAr: 'ب').toRow(),
                ScheduledNotification(id: 'n3', atUtc: pastAt, titleAr: 'جزئي', bodyAr: 'ب').toRow(),
                ScheduledNotification(id: 'n4', atUtc: pastAt, titleAr: 'غير مؤكد', bodyAr: 'ب').toRow(),
                ScheduledNotification(id: 'n5', atUtc: pastAt, titleAr: 'منتهي', bodyAr: 'ب').toRow(),
                ScheduledNotification(id: 'n6', atUtc: pastAt, titleAr: 'خطأ', bodyAr: 'ب').toRow(),
              ],
              'status': {
                'n2': {'state': 'ok'},
                'n3': {'state': 'partial'},
                'n4': {'state': 'unconfirmed'},
                'n5': {'state': 'expired'},
                'n6': {'state': 'error'},
              },
              'sentLog': [
                SentEntry(id: 's1', sentAt: pastAt, titleAr: 'سجل', result: 'ok').toMap(),
              ],
            },
            'meta/push_plan': <String, dynamic>{},
            'meta/push_topics': <String, dynamic>{},
          });
          addTearDown(notifRepo.dispose);
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: Scaffold(body: NotificationsAdminSection(key: ValueKey('notif-save-$key'), repo: notifRepo)),
          ));
          await tester.pumpAndSettle();
          for (final statusText in ['Scheduled', 'Sent', 'Partly sent', 'Unconfirmed', 'Missed', 'Failed']) {
            final textFinder = find.text(statusText).first;
            final boxFinder = find.ancestor(
              of: textFinder,
              matching: find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color != null),
            ).first;
            final boxColor = (tester.widget<Container>(boxFinder).decoration! as BoxDecoration).color!;
            final fg = tester.widget<Text>(textFinder).style!.color!;
            final pillIcon = tester.widget<Icon>(find.descendant(of: boxFinder, matching: find.byType(Icon)));
            for (final base in [pal.surface, pal.surfaceAlt]) {
              expect(contrast(fg, over(boxColor, base)), greaterThanOrEqualTo(4.5),
                  reason: '_phaseLook text "$statusText" in $key');
              expect(contrast(pillIcon.color!, over(boxColor, base)), greaterThanOrEqualTo(4.5),
                  reason: '_phaseLook icon "$statusText" in $key');
            }
          }

          // 3. AdminsScreen self-active pill & MessagesScreen _InfoChip
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: AdminsScreen(
              repo: _ListBackend([AdminDoc('self-1', {'email': 'owner@example.org', 'role': 'owner'})]),
              selfUid: 'self-1',
            ),
          ));
          await tester.pumpAndSettle();
          final selfBadge = find.byKey(const ValueKey('admin-self-active-self-1'));
          final selfBoxColor = (tester.widget<Container>(selfBadge).decoration! as BoxDecoration).color!;
          final selfText = tester.widget<Text>(find.descendant(of: selfBadge, matching: find.byType(Text)));
          expect(contrast(selfText.style!.color!, over(selfBoxColor, pal.surface)), greaterThanOrEqualTo(4.5),
              reason: 'admin-self-active in $key');

          // 4. MediaSweepCard _SweepStatChip (alert chip)
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: themeFor(key),
            home: Scaffold(
              body: SingleChildScrollView(
                child: MediaSweepCard(key: ValueKey('pill-sweep-$key'), repo: _ListBackend(const [], mediaRepo: _OrphanMediaRepo())),
              ),
            ),
          ));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
          await tester.pumpAndSettle();
          final alertChipText = find.textContaining('Unused photos: 1').first;
          final alertChipBox = find.ancestor(
            of: alertChipText,
            matching: find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color != null),
          ).first;
          final alertChipBg = (tester.widget<Container>(alertChipBox).decoration! as BoxDecoration).color!;
          final alertChipFg = tester.widget<Text>(alertChipText).style!.color!;
          expect(contrast(alertChipFg, over(alertChipBg, pal.surface)), greaterThanOrEqualTo(4.5),
              reason: '_SweepStatChip alert in $key');
        }
      });

      testWidgets('Android update buttons keep >= 4.5:1 foreground contrast on pal.primary across all 7 occasions',
          (tester) async {
        const decision = UpdateDecision(
          hasUpdate: true,
          forced: false,
          targetVersion: '2.1.0',
          targetBuild: 210,
          notesAr: 'تحديث',
          notesEn: 'Update',
          asset: ApkAsset(url: 'https://example.com/app.apk', sha256: 'abc', size: 1000),
        );
        for (final key in ThemePresets.occasions) {
          final pal = OccasionColors(ThemePresets.palettes[key]!, key: key);

          // 1. UpdateBanner: updateNowButton
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('upd-banner-$key'),
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: themeFor(key),
              home: const Scaffold(body: UpdateBanner(decision: decision, autoStartDownload: false)),
            ),
          ));
          await tester.pumpAndSettle();
          final updateNowBtn = find.byKey(const Key('updateNowButton'));
          expect(
            contrast(buttonTextFg(tester, updateNowBtn), buttonMaterialBg(tester, updateNowBtn, pal.notice)),
            greaterThanOrEqualTo(4.5),
            reason: 'updateNowButton in $key',
          );

          // 2. UpdateSheet idle: startDownloadButton
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('upd-idle-$key'),
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: themeFor(key),
              home: const Scaffold(body: SingleChildScrollView(child: UpdateSheet(decision: decision, autoStart: false))),
            ),
          ));
          await tester.pumpAndSettle();
          final startBtn = find.byKey(const Key('startDownloadButton'));
          expect(
            contrast(buttonTextFg(tester, startBtn), buttonMaterialBg(tester, startBtn, pal.surface)),
            greaterThanOrEqualTo(4.5),
            reason: 'startDownloadButton in $key',
          );

          // 3. UpdateSheet permissionNeeded: retryInstallButton
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('upd-perm-$key'),
            overrides: [appUpdaterProvider.overrideWithValue(_FakeContrastAppUpdater(canInstall: false))],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: themeFor(key),
              home: const Scaffold(body: SingleChildScrollView(child: UpdateSheet(decision: decision, autoStart: true))),
            ),
          ));
          await tester.pumpAndSettle();
          final retryInstallBtn = find.byKey(const Key('retryInstallButton'));
          expect(
            contrast(buttonTextFg(tester, retryInstallBtn), buttonMaterialBg(tester, retryInstallBtn, pal.surface)),
            greaterThanOrEqualTo(4.5),
            reason: 'retryInstallButton in $key',
          );

          // 4. UpdateSheet readyToInstall: readyInstallButton
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('upd-ready-$key'),
            overrides: [appUpdaterProvider.overrideWithValue(_FakeContrastAppUpdater(canInstall: true))],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: themeFor(key),
              home: const Scaffold(body: SingleChildScrollView(child: UpdateSheet(decision: decision, autoStart: true))),
            ),
          ));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await tester.pumpAndSettle();
          final readyInstallBtn = find.byKey(const Key('readyInstallButton'));
          expect(
            contrast(buttonTextFg(tester, readyInstallBtn), buttonMaterialBg(tester, readyInstallBtn, pal.surface)),
            greaterThanOrEqualTo(4.5),
            reason: 'readyInstallButton in $key',
          );
        }
      });
    });

  _registerReadingsA11yTests();
}

Map<String, OccasionColors> _allReadingsPalettes() => {
      for (final e in ThemePresets.palettes.entries) e.key: OccasionColors(e.value, key: e.key),
      'readingsDark': kDarkReadingColors,
    };

Map<String, dynamic> _epiphanyReadingsFixture() => {
      ..._sampleKatamerosFixture,
      'date': '2026-01-07',
      'coptic': '29/4/1742',
      'titleAr': 'عيد الميلاد المجيد',
      'titleEn': 'Feast of the Nativity',
    };

Future<void> _seedJan7Readings() async {
  final encoded = jsonEncode(_epiphanyReadingsFixture());
  SharedPreferences.setMockInitialValues({'church_portal_readings_2026-01-07': encoded});
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('church_portal_readings_2026-01-07', encoded);
}

void _expectNoScaleDownOrClamp(WidgetTester tester, Key key) {
  final finder = find.byKey(key);
  expect(finder, findsOneWidget, reason: '$key present');
  expect(find.descendant(of: finder, matching: find.byType(FittedBox)), findsNothing, reason: '$key no FittedBox');
  for (final text in tester.widgetList<Text>(find.descendant(of: finder, matching: find.byType(Text)))) {
    expect(text.textScaler, isNull, reason: '$key must not clamp textScaler');
    expect(text.style?.fontSize ?? 14.0, greaterThanOrEqualTo(14.0), reason: '$key fontSize >= 14');
  }
}

Future<void> _verifyReadingsViewportAt200(WidgetTester tester, Size viewport) async {
  await _seedJan7Readings();
  final (router, _) = await _pumpApp(tester, size: viewport, textScale: 2.0, locale: const Locale('ar'));
  router.go('/readings/2026-01-07');
  await tester.pumpAndSettle();

  expect(tester.takeException(), isNull);
  expect(kReadingsMaxWidth, lessThanOrEqualTo(660.0));

  for (final key in const [
    Key('katamerosTabButton'),
    Key('verseTabButton'),
    Key('fontSizeMinus'),
    Key('fontSizeReset'),
    Key('fontSizePlus'),
    Key('readingDarkModeToggle'),
    Key('readingsMoreMenuButton'),
  ]) {
    final size = tester.getSize(find.byKey(key));
    expect(size.width, greaterThanOrEqualTo(48.0), reason: '$key width >= 48 at $viewport');
    expect(size.height, greaterThanOrEqualTo(48.0), reason: '$key height >= 48 at $viewport');
  }

  for (final key in const [
    Key('katamerosTabButton'),
    Key('verseTabButton'),
    Key('fontSizeMinus'),
    Key('fontSizeReset'),
    Key('fontSizePlus'),
  ]) {
    _expectNoScaleDownOrClamp(tester, key);
  }

  for (final key in const [Key('readingsDateHeaderText'), Key('readingsCopticDateText'), Key('readingsFastingStatus')]) {
    final t = tester.widget<Text>(find.byKey(key));
    expect(t.style?.fontSize ?? 0, greaterThanOrEqualTo(14.0), reason: '$key >= 14px');
    expect(t.style?.height ?? 0, greaterThanOrEqualTo(1.45), reason: '$key height >= 1.45');
  }

  final jumpChipText = tester.widget<Text>(
    find.descendant(of: find.byKey(const ValueKey('jumpChip_section_vespers')), matching: find.byType(Text)),
  );
  expect(jumpChipText.maxLines, isNull);
  expect(jumpChipText.overflow, isNull);
  expect(jumpChipText.style?.fontSize ?? 0, greaterThanOrEqualTo(14.0));

  if (viewport.width >= 1000) {
    final cardWidth = tester.getSize(find.byKey(const ValueKey('reading_vespers_0'))).width;
    expect(cardWidth, lessThanOrEqualTo(660.0));
  }
}

Future<void> _verifyDisabledDayCellAcrossPalettes(WidgetTester tester, Map<String, OccasionColors> palettes) async {
  for (final entry in palettes.entries) {
    final p = entry.value;
    await tester.pumpWidget(MaterialApp(
      key: ValueKey('dp-${entry.key}'),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar'), palette: p.palette, key: p.key),
      home: Scaffold(
        body: ReadingsDatePickerDialog(
          initialDate: DateTime.utc(2026, 1, 7),
          firstDate: DateTime.utc(2026, 1, 5),
          lastDate: DateTime.utc(2026, 1, 10),
          pal: p,
          isAr: true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final disabledCell = find.byKey(const ValueKey('copticDay_1'));
    final mat = tester.widget<Material>(find.ancestor(of: disabledCell, matching: find.byType(Material)).first);
    final txt = tester.widget<Text>(find.descendant(of: disabledCell, matching: find.byType(Text)));
    expect(contrast(txt.style!.color!, mat.color!), greaterThanOrEqualTo(4.5), reason: 'disabled day in ${entry.key}');
    expect(txt.style?.decoration, TextDecoration.lineThrough, reason: 'disabled day cue in ${entry.key}');
  }
}

void _registerReadingsA11yTests() {
  group('/readings/2026-01-07 elderly a11y: 200% scaling, borders, >=48px targets, <=660px measure', () {
    for (final viewport in const [Size(390, 844), Size(1366, 900)]) {
      testWidgets('renders at ${viewport.width.toInt()}x${viewport.height.toInt()} RTL with TextScaler.linear(2.0)',
          (tester) => _verifyReadingsViewportAt200(tester, viewport));
    }

    testWidgets('ReadingsToolbar borders are opaque pal.controlBorder (>=3:1) and disabled controls pass >=4.5:1 across all palettes',
        (tester) async {
      await _seedJan7Readings();
      final palettes = _allReadingsPalettes();
      expect(palettes.length, greaterThanOrEqualTo(9));

      for (final entry in palettes.entries) {
        final name = entry.key;
        final pal = entry.value;
        expect(pal.controlBorder.a, 1.0, reason: '$name controlBorder opaque');
        expect(contrast(pal.controlBorder, pal.surface), greaterThanOrEqualTo(3.0), reason: '$name border on surface');
        expect(contrast(pal.controlBorder, pal.background), greaterThanOrEqualTo(3.0), reason: '$name border on bg');
        expect(contrast(pal.muted, pal.surfaceAlt), greaterThanOrEqualTo(4.5), reason: '$name disabled text >= 4.5:1');
      }

      final container = ProviderContainer(overrides: [
        nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 1, 7, 12 * 60).toUtc())),
        dailyVersesProvider.overrideWithValue(const AsyncData([])),
      ]);
      addTearDown(container.dispose);
      container.read(readingTextScaleProvider.notifier).decrease();
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('ar')),
          home: const Scaffold(body: ReadingsPage(dateIso: '2026-01-07')),
        ),
      ));
      await tester.pumpAndSettle();

      final pal = OccasionColors.golden;
      final pillDec = tester.widget<DecoratedBox>(find.byKey(const Key('fontSizeControl'))).decoration as BoxDecoration;
      expect((pillDec.border! as Border).top.color, pal.controlBorder);
      final darkBtn = tester.widget<IconButton>(find.byKey(const Key('readingDarkModeToggle')));
      expect(darkBtn.style?.side?.resolve({})?.color, pal.controlBorder);
      final moreBtn = tester.widget<IconButton>(find.byKey(const Key('readingsMoreMenuButton')));
      expect(moreBtn.style?.side?.resolve({})?.color, pal.controlBorder);

      final minusBtn = tester.widget<IconButton>(find.byKey(const Key('fontSizeMinus')));
      expect(minusBtn.onPressed, isNull);
      final minusText = tester.widget<Text>(find.descendant(of: find.byKey(const Key('fontSizeMinus')), matching: find.byType(Text)));
      final disabledBg = minusBtn.style?.backgroundColor?.resolve({WidgetState.disabled}) ?? pal.surfaceAlt;
      expect(contrast(minusText.style!.color!, disabledBg), greaterThanOrEqualTo(4.5));

      await _verifyDisabledDayCellAcrossPalettes(tester, palettes);
    });
  });
}

class _OrphanMediaRepo implements MediaRepository {
  final Completer<void>? deleteCompleter;
  _OrphanMediaRepo({this.deleteCompleter});

  @override
  Future<Uint8List?> load(String mediaId) async => null;

  @override
  Future<MediaPage> listPage({int limit = 12, String? startAfterId, bool decodePreviews = true}) async => (
        items: [
          MediaListItem(
            id: 'orphan-1',
            w: 100,
            h: 100,
            bytes: 1200,
            createdAt: DateTime.utc(2020, 1, 1),
            refs: const [],
          ),
        ],
        nextCursor: null,
        hasMore: false,
      );

  @override
  Future<void> delete(String mediaId) async {
    if (deleteCompleter != null) await deleteCompleter!.future;
  }

  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  }) async {
    if (deleteCompleter != null) await deleteCompleter!.future;
    return (deleted: mediaIds.toSet(), skippedReferenced: <String>{});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PendingContactRepo extends SeedRepository with ContactSubmitService {
  final Completer<ContactSubmitResult> completer;
  _PendingContactRepo(super.seed, this.completer);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) =>
      completer.future;
}

class _PendingSaveAdminRepo extends _FakeAdminRepo {
  final Completer<void> saveCompleter;
  _PendingSaveAdminRepo(super.initial, this.saveCompleter);

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) => saveCompleter.future;
}

class _FakeContrastAppUpdater extends AppUpdater {
  final bool canInstall;
  _FakeContrastAppUpdater({required this.canInstall});

  @override
  Stream<UpdateDownloadProgress> downloadUpdate(
    ApkAsset asset, {
    required int build,
    void Function()? onCancel,
  }) =>
      Stream.value(const UpdateDownloadProgress(
        downloadedBytes: 1000,
        totalBytes: 1000,
        percent: 1.0,
        isDone: true,
        filePath: '/tmp/church-portal.apk',
      ));

  @override
  Future<bool> canRequestPackageInstalls() async => canInstall;

  @override
  Future<void> installDownloadedUpdate(String filePath, {String? expectedCertSha256}) async {}
}

class _ListBackend extends _FakeBackend {
  final List<AdminDoc> docs;
  final MediaRepository? mediaRepo;
  final String? collectionFilter;
  final deletedIds = <String>[];
  _ListBackend(this.docs, {this.mediaRepo, this.collectionFilter});
  @override
  MediaRepository? get media => mediaRepo;
  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    for (final doc in docs) {
      if (doc.id == id) {
        doc.data.addAll(data);
        if (data.containsKey('deletedAt') && data['deletedAt'] == null) {
          doc.data.remove('deletedAt');
        }
      }
    }
  }
  @override
  Future<void> delete(String collection, String id) async => deletedIds.add('$collection/$id');
  @override
  Stream<List<AdminDoc>> watch(String collection) {
    watched.add(collection);
    if (collectionFilter != null && collection != collectionFilter) {
      return Stream.value(const []);
    }
    return Stream.value(docs);
  }
}

/// Records media deletions & ref-safe releases.
class _DeleteOnlyMedia implements MediaRepository {
  final deleted = <String>[];
  final refs = <String, List<String>>{};
  @override
  Future<void> delete(String mediaId) async {
    deleted.add(mediaId);
    refs.remove(mediaId);
  }

  @override
  Future<bool> releaseDocMediaRef(String mediaId, String docPath) async {
    final list = refs[mediaId];
    if (list == null) return false;
    list.remove(docPath);
    if (list.isEmpty) {
      await delete(mediaId);
      return true;
    }
    return false;
  }

  @override
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath) async {
    final removed = <String>{};
    for (final mediaId in mediaIds) {
      if (await releaseDocMediaRef(mediaId, docPath)) removed.add(mediaId);
    }
    return removed;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Records collection saves; a create returns 'new-1'.
class _SaveBackend extends _ListBackend {
  final saves = <(String?, Map<String, dynamic>)>[];
  _SaveBackend() : super(const []);
  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    saves.add((id, data));
    return id ?? 'new-1';
  }
}

/// A backend whose lists never arrive (still loading).
class _PendingBackend extends _FakeBackend {
  @override
  Stream<List<AdminDoc>> watch(String collection) {
    watched.add(collection);
    return StreamController<List<AdminDoc>>().stream;
  }
}

class _FixedReminders extends UserRemindersNotifier {
  final List<Reminder> _reminders;
  _FixedReminders(this._reminders);
  @override
  List<Reminder> build() => _reminders;
}

class _FakeInstallEnv implements InstallEnv {
  void Function()? installListener;
  @override
  void Function() listenInstallChanges(void Function() onChange) {
    installListener = onChange;
    return () => installListener = null;
  }

  @override
  String userAgent = 'Mozilla/5.0 (Linux; Android 14) Chrome/120.0.0.0 Mobile Safari/537.36';
  @override
  String platform = 'Linux armv8l';
  @override
  int maxTouchPoints = 5;
  @override
  bool isStandalone = false;
  @override
  bool hasDeferredPrompt = false;
  @override
  bool installedEventReceived = false;

  _FakeInstallEnv();

  @override
  void clearInstalledSessionFlag() {
    installedEventReceived = false;
  }

  @override
  Future<bool> promptInstall() async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAdminRepo extends AdminBackend {
  final Map<String, Map<String, dynamic>> docs = {};
  final saves = <String, List<Map<String, dynamic>>>{};
  final _controllers = <String, StreamController<AdminDoc?>>{};

  _FakeAdminRepo([Map<String, Map<String, dynamic>>? initial]) {
    if (initial != null) docs.addAll(initial);
  }

  @override
  String get actor => 'test-admin@example.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _controllers.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) c.add(docs.containsKey(path) ? AdminDoc(path.split('/').last, docs[path]!) : null);
    });
    return c.stream;
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'new';

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    saves.putIfAbsent(path, () => []).add(data);
    docs[path] = {...?docs[path], ...data};
    _controllers[path]?.add(AdminDoc(path.split('/').last, docs[path]!));
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {}
  @override
  Future<void> delete(String collection, String id) async {}
  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {}
  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}
  @override
  Future<void> removeAdmin(String uid) async {}

  void dispose() {
    for (final c in _controllers.values) {
      c.close();
    }
  }
}

class _PendingAssistantModel implements AssistantModel {
  final Completer<String?> pending;
  const _PendingAssistantModel(this.pending);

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
  }) =>
      pending.future;
}
