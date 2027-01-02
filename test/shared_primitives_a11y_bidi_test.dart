import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/pages/notifications_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/install_banner.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:church_portal/ui/widgets/reminder_sheet.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:church_portal/ui/widgets/update_banner_io.dart' as update_banner_io;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _TestInstallEnv extends InstallEnv {
  const _TestInstallEnv();
  @override
  String get userAgent => 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/126.0.0.0 Mobile';
  @override
  String get platform => 'Linux armv8l';
  @override
  int get maxTouchPoints => 5;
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

SeedData _loadSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

BoxDecoration _focusRingDecoration(WidgetTester tester, Finder root) {
  final ring = find.descendant(
    of: root,
    matching: find.byWidgetPredicate(
      (w) => w is DecoratedBox && w.position == DecorationPosition.foreground,
    ),
  );
  expect(ring, findsOneWidget);
  return tester.widget<DecoratedBox>(ring).decoration as BoxDecoration;
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('1. Desktop web chip tap targets >= 48x48dp', () {
    testWidgets(
      'ChoiceChip, FilterChip, and ActionChip measure >= 48x48dp on desktop target platform',
      variant: const TargetPlatformVariant({TargetPlatform.linux}),
      (tester) async {
        tester.view.physicalSize = const Size(1366, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(
              body: Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    key: const Key('testChoiceChip'),
                    label: const Text('أ'),
                    selected: true,
                    onSelected: (_) {},
                  ),
                  FilterChip(
                    key: const Key('testFilterChip'),
                    label: const Text('ب'),
                    selected: false,
                    onSelected: (_) {},
                  ),
                  ActionChip(
                    key: const Key('testActionChip'),
                    label: const Text('ج'),
                    onPressed: () {},
                  ),
                ],
              ),
            ),
          ),
        );

        for (final key in const [Key('testChoiceChip'), Key('testFilterChip'), Key('testActionChip')]) {
          final size = tester.getSize(find.byKey(key));
          expect(size.width, greaterThanOrEqualTo(48.0), reason: '$key width');
          expect(size.height, greaterThanOrEqualTo(48.0), reason: '$key height');
        }
      },
    );

    testWidgets(
      'Public pages (/mass-schedule, /church-education, /activities, /contact) and ReminderSheet render chips >= 48x48dp on desktop',
      variant: const TargetPlatformVariant({TargetPlatform.linux}),
      (tester) async {
        tester.view.physicalSize = const Size(1366, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final seed = _loadSeed();
        final now = CairoTime.at(2026, 11, 8, 9 * 60);

        Future<void> pumpPage(Widget page) async {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                repositoryProvider.overrideWithValue(SeedRepository(seed)),
                featuresProvider.overrideWithValue(FeatureSettings.defaults),
                featuresReadyProvider.overrideWithValue(true),
                nowProvider.overrideWith((ref) => Stream.value(now)),
              ],
              child: MaterialApp(
                locale: const Locale('ar'),
                supportedLocales: const [Locale('ar'), Locale('en')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                theme: buildTheme(const Locale('ar')),
                home: Scaffold(body: page),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        void assertAllChipsAtLeast48(String label) {
          final chips = find.byWidgetPredicate(
            (w) => w is ChoiceChip || w is FilterChip || w is ActionChip || w is PosterFilterPill,
          );
          expect(chips, findsWidgets, reason: 'Expected chips on $label');
          for (final element in chips.evaluate()) {
            final size = tester.getSize(find.byWidget(element.widget));
            expect(size.width, greaterThanOrEqualTo(48.0), reason: '$label chip width');
            expect(size.height, greaterThanOrEqualTo(48.0), reason: '$label chip height');
          }
        }

        await pumpPage(const MassSchedulePage());
        assertAllChipsAtLeast48('/mass-schedule');

        await pumpPage(const EducationPage());
        assertAllChipsAtLeast48('/church-education');

        await pumpPage(const ActivitiesPage());
        assertAllChipsAtLeast48('/activities');

        await pumpPage(const ContactPage());
        assertAllChipsAtLeast48('/contact');

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              repositoryProvider.overrideWithValue(SeedRepository(seed)),
              featuresProvider.overrideWithValue(FeatureSettings.defaults),
              featuresReadyProvider.overrideWithValue(true),
              nowProvider.overrideWith((ref) => Stream.value(now)),
            ],
            child: MaterialApp(
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(const Locale('ar')),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      key: const Key('openReminderSheetBtn'),
                      onPressed: () => showReminderSheet(
                        context,
                        eventKey: 'liturgy:test',
                        title: const {'ar': 'القداس الأول', 'en': 'First Liturgy'},
                        startsAt: now.add(const Duration(days: 2)),
                        recurring: true,
                        isWeb: true,
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('openReminderSheetBtn')));
        await tester.pumpAndSettle();
        assertAllChipsAtLeast48('ReminderSheet');
      },
    );
  });

  group('2. High-contrast foreground focus rings on shared primitives', () {
    testWidgets('PosterSurfaceCard(onTap), PosterDateTab, and DetailsLink paint focus border only when focused and activate on Enter/Space',
        (tester) async {
      var cardTapped = 0;
      var tabTapped = 0;
      var routerPushed = '';

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PosterSurfaceCard(
                    key: const Key('focusCard'),
                    onTap: () => cardTapped++,
                    child: const Text('بطاقة تفاعلية'),
                  ),
                  const SizedBox(height: 12),
                  PosterDateTab(
                    key: const Key('focusTab'),
                    label: '2026-12-21',
                    selected: true,
                    onTap: () => tabTapped++,
                  ),
                  const SizedBox(height: 12),
                  const DetailsLink(
                    path: '/item/activity/test-1',
                    title: 'نشاط الكنيسة',
                    id: 'test-1',
                  ),
                ],
              ),
            ),
          ),
          GoRoute(
            path: '/item/activity/test-1',
            builder: (_, _) {
              routerPushed = '/item/activity/test-1';
              return const Scaffold(body: Text('DetailPage'));
            },
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cardFinder = find.byKey(const Key('focusCard'));
      final tabFinder = find.byKey(const Key('focusTab'));
      final linkFinder = find.byKey(const ValueKey('detailsLink-test-1'));

      // Unfocused: foreground DecoratedBox paints no border.
      expect(_focusRingDecoration(tester, cardFinder).border, isNull);
      expect(_focusRingDecoration(tester, tabFinder).border, isNull);
      expect(_focusRingDecoration(tester, linkFinder).border, isNull);

      // Focus PosterSurfaceCard via Tab and activate via Enter.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focusRingDecoration(tester, cardFinder).border, isA<Border>());
      expect(_focusRingDecoration(tester, tabFinder).border, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(cardTapped, 1);

      // Move focus to PosterDateTab via Tab and activate via Space.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focusRingDecoration(tester, cardFinder).border, isNull);
      expect(_focusRingDecoration(tester, tabFinder).border, isA<Border>());
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(tabTapped, 1);

      // Move focus to DetailsLink via Tab and activate via Enter.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focusRingDecoration(tester, tabFinder).border, isNull);
      expect(_focusRingDecoration(tester, linkFinder).border, isA<Border>());
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(routerPushed, '/item/activity/test-1');

      // Zero GPU bloat widgets.
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ShaderMask), findsNothing);
    });

    testWidgets('LiveStreamBanner paints foreground focus border only when focused', (tester) async {
      final now = CairoTime.at(2026, 11, 8, 9 * 60);
      const liveSettings = TodaySettings(
        liveEnabled: true,
        liveUrl: 'https://example.com/live',
        liveLabelAr: 'بث مباشر الآن',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            todaySettingsProvider.overrideWithValue(liveSettings),
            nowProvider.overrideWith((ref) => Stream.value(now)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: LiveStreamBanner(location: '/')),
          ),
        ),
      );
      await tester.pump();

      final bannerFinder = find.byKey(const Key('liveStreamBanner'));
      expect(bannerFinder, findsOneWidget);
      expect(_focusRingDecoration(tester, bannerFinder).border, isNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focusRingDecoration(tester, bannerFinder).border, isA<Border>());
    });
  });

  group('3. Keyboard-accessible drawer-seal-open-notifications', () {
    testWidgets('exposes Semantics(button: true), receives focus with border, and navigates to /notifications on Enter',
        (tester) async {
      final semHandle = tester.ensureSemantics();
      try {

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final router = GoRouter(
        initialLocation: '/',
        routes: [
          ShellRoute(
            builder: (context, state, child) => AppShell(
              location: state.uri.path,
              isWeb: true,
              child: child,
            ),
            routes: [
              GoRoute(path: '/', builder: (_, _) => const Center(child: Text('HomeScreen'))),
              GoRoute(path: '/notifications', builder: (_, _) => const Center(child: Text('NotificationsScreen'))),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 8, 9 * 60))),
          ],
          child: MaterialApp.router(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open drawer via the AppShell menu button.
      await tester.tap(find.byIcon(Icons.menu_rounded));
      await tester.pumpAndSettle();

      final sealFinder = find.byKey(const ValueKey('drawer-seal-open-notifications'));
      expect(sealFinder, findsOneWidget);

      // Verify Semantics(button: true).
      final semantics = tester.getSemantics(sealFinder);
      expect(semantics.flagsCollection.isButton, isTrue);

      // Verify unfocused has no foreground border.
      expect(_focusRingDecoration(tester, sealFinder).border, isNull);

      // Tab through drawer header controls until the seal receives keyboard focus.
      var focused = false;
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        if (_focusRingDecoration(tester, sealFinder).border is Border) {
          focused = true;
          break;
        }
      }
      expect(focused, isTrue, reason: 'Expected drawer-seal-open-notifications to receive keyboard focus via Tab');

      // Activate with Enter key and confirm navigation to /notifications.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('NotificationsScreen'), findsOneWidget);
      } finally {
        semHandle.dispose();
      }
    });
  });

  group('4. Dynamic metadata BiDi isolation in Arabic RTL', () {
    testWidgets('ActivitiesPage isolates ageRange and schedule phone numbers in wide and narrow RTL layouts',
        (tester) async {
      const activity = Activity(
        id: 'bidi-act',
        titleAr: 'فريق الكشافة',
        titleEn: 'Scouts',
        category: 'scouts',
        scheduleAr: 'الجمعة 5 م للاستعلام 01234567890',
        scheduleEn: 'Friday 5 PM call 01234567890',
        ageRange: '12-18',
        descAr: 'نشاط كشفي للشباب',
        descEn: 'Youth scouts',
      );

      final seed = _loadSeed();
      for (final width in const [1366.0, 390.0]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('act-$width'),
            overrides: [
              repositoryProvider.overrideWithValue(SeedRepository(seed)),
              activitiesProvider.overrideWith((ref) => Stream.value(const [activity])),
              featuresProvider.overrideWithValue(FeatureSettings.defaults),
              featuresReadyProvider.overrideWithValue(true),
            ],
            child: MaterialApp(
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(const Locale('ar')),
              home: const Scaffold(body: ActivitiesPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('\u206612-18\u2069'), findsOneWidget, reason: 'width=$width ageRange');
        expect(find.textContaining('\u206601234567890\u2069'), findsOneWidget, reason: 'width=$width schedule phone');
      }
      tester.view.reset();
    });

    testWidgets('ItemDetailPage isolates activity ageRange/schedule phone and facility hours phone in Arabic RTL',
        (tester) async {
      const activity = Activity(
        id: 'act-detail',
        titleAr: 'فريق الكشافة',
        titleEn: 'Scouts',
        category: 'scouts',
        scheduleAr: 'السبت للاستعلام 01098765432',
        scheduleEn: 'Saturday call 01098765432',
        ageRange: '10-16',
        descAr: 'وصف النشاط',
        descEn: 'Desc',
      );
      const facility = Facility(
        id: 'fac-detail',
        nameAr: 'قاعة المناسبات',
        nameEn: 'Events Hall',
        type: 'hall',
        hoursAr: 'يوميًا من 9 ص للاستعلام 035368888',
        hoursEn: 'Daily from 9 AM call 035368888',
        descAr: 'وصف القاعة',
        descEn: 'Hall desc',
      );

      final seed = _loadSeed();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            activitiesProvider.overrideWith((ref) => Stream.value(const [activity])),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: ItemDetailPage(kind: DetailKind.activity, id: 'act-detail')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('\u206610-16\u2069'), findsOneWidget);
      expect(find.textContaining('\u206601098765432\u2069'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('fac-scope'),
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            facilitiesProvider.overrideWith((ref) => Stream.value(const [facility])),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: ItemDetailPage(kind: DetailKind.facility, id: 'fac-detail')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('\u2066035368888\u2069'), findsOneWidget);
    });

    testWidgets('InstallBanner and UpdateBanner isolate version and MB tokens with LRI/PDI in Arabic RTL',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installEnvProvider.overrideWithValue(const _TestInstallEnv()),
            installSettingsProvider.overrideWithValue(
              const InstallSettings(enabled: true, titleAr: 'تطبيق الكنيسة', bodyAr: 'حمل التطبيق'),
            ),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            appReleaseManifestProvider.overrideWith(
              (ref) async => const UpdateManifest(
                schema: 1,
                version: '2.3.4',
                build: 30,
                minSupportedBuild: 1,
                publishedAt: '2026-12-23T12:00:00Z',
                notesAr: '',
                notesEn: '',
                certSha256: '',
                apks: {
                  'arm64-v8a': ApkAsset(url: 'https://example.com/app.apk', sha256: '', size: 15728640),
                },
              ),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(
              body: Column(
                children: [
                  update_banner_io.UpdateBanner(
                    decision: UpdateDecision(
                      hasUpdate: true,
                      forced: false,
                      targetVersion: '2.4.0',
                      targetBuild: 31,
                      notesAr: '',
                      notesEn: '',
                      asset: ApkAsset(url: 'https://example.com/u.apk', sha256: '', size: 15728640),
                    ),
                  ),
                  InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('\u20662.3.4\u2069'), findsOneWidget);
      expect(find.textContaining('\u206615.0\u2069'), findsOneWidget);
      expect(find.textContaining('\u20662.4.0\u2069'), findsOneWidget);
    });

    test('notificationsPageStrings wraps all Latin OS/browser tokens in Arabic copy with LRI/PDI', () {
      const requiredTokens = [
        '\u2066iPhone\u2069',
        '\u2066iOS 16.4\u2069',
        '\u2066Focus Mode\u2069',
        '\u2066Focus\u2069',
        '\u2066Safari\u2069',
        '\u2066Chrome\u2069',
        '\u2066Facebook\u2069',
        '\u2066WhatsApp\u2069',
        '\u2066Share\u2069',
        '\u2066Add to Home Screen\u2069',
      ];
      final allArabic = notificationsPageStrings.values.map((pair) => pair.first).join('\n');
      for (final token in requiredTokens) {
        expect(allArabic, contains(token), reason: 'Missing isolated token $token');
      }

      // Every Latin word across all Arabic entries must be inside \u2066...\u2069.
      final isolatedSpan = RegExp(r'\u2066[^\u2069]+\u2069');
      final latinWord = RegExp(r'[A-Za-z]{2,}');
      for (final entry in notificationsPageStrings.entries) {
        final ar = entry.value.first;
        final stripped = ar.replaceAll(isolatedSpan, '');
        expect(
          latinWord.hasMatch(stripped),
          isFalse,
          reason: 'Unisolated Latin token found in ${entry.key}: "$stripped"',
        );
      }
    });
  });
}
