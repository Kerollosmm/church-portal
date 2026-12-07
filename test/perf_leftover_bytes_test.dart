import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_verses.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _allowedAppFontFamilies = {
  AppFonts.body,
  AppFonts.display,
  AppFonts.accent,
};

const _iconFontFamilies = {
  'MaterialIcons',
  'CupertinoIcons',
};

void _collectSpanFontFamilies(
  InlineSpan span,
  TextStyle? parentStyle,
  List<(String text, String? fontFamily)> out,
) {
  final effective = parentStyle == null ? span.style : parentStyle.merge(span.style);
  if (span is TextSpan) {
    final text = span.text ?? '';
    if (text.trim().isNotEmpty) {
      out.add((text, effective?.fontFamily));
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      _collectSpanFontFamilies(child, effective, out);
    }
  }
}

List<(String text, String? fontFamily)> _renderedTextFontFamilies(WidgetTester tester) {
  final found = <(String text, String? fontFamily)>[];
  for (final ro in tester.allRenderObjects) {
    final InlineSpan? span = switch (ro) {
      RenderParagraph(:final text) => text,
      RenderEditable(:final text) => text,
      _ => null,
    };
    if (span == null) continue;
    final items = <(String, String?)>[];
    _collectSpanFontFamilies(span, null, items);
    for (final item in items) {
      if (!_iconFontFamilies.contains(item.$2)) {
        found.add(item);
      }
    }
  }
  return found;
}

class _FixedLocale extends LocaleNotifier {
  final Locale _locale;
  _FixedLocale(this._locale);
  @override
  Locale build() => _locale;
}

class _FakeInstallEnv implements InstallEnv {
  @override
  String userAgent = 'TestAgent';
  @override
  String platform = 'Linux x86_64';
  @override
  int maxTouchPoints = 0;
  @override
  bool isStandalone = false;
  @override
  bool hasDeferredPrompt = false;
  @override
  bool installedEventReceived = false;
  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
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
}

Future<void> _releaseGateAndWaitForVerses(
  WidgetTester tester,
  ProviderContainer container,
  Completer<void> gate, {
  bool awaitAssetLoad = true,
}) async {
  gate.complete();
  if (awaitAssetLoad) {
    for (var i = 0; i < 200; i++) {
      await tester.pump();
      final state = container.read(dailyVersesProvider);
      if (state.hasValue || state.hasError) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  group('No Roboto / FallbackFontService font gaps', () {
    testWidgets('ActionChipButton resolves to AppFonts.body (Roboto -> IBMPlexSansArabic), never null', (tester) async {
      for (final useAppTheme in [true, false]) {
        for (final enabled in [true, false]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('$useAppTheme-$enabled'),
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: appLocalizationsDelegates,
              theme: useAppTheme ? buildTheme(const Locale('ar')) : null,
              home: Scaffold(
                body: ActionChipButton(
                  icon: Icons.chat_rounded,
                  label: 'واتساب',
                  color: whatsappGreen,
                  onTap: enabled ? () {} : null,
                ),
              ),
            ),
          );
          final textFinder = find.descendant(of: find.byType(ActionChipButton), matching: find.text('واتساب'));
          expect(textFinder, findsOneWidget);
          final el = tester.element(textFinder);
          expect(
            DefaultTextStyle.of(el).style.fontFamily,
            AppFonts.body,
            reason: 'useAppTheme=$useAppTheme enabled=$enabled',
          );
          final para = tester.renderObject<RenderParagraph>(textFinder);
          expect(
            para.text.style?.fontFamily,
            AppFonts.body,
            reason: 'RenderParagraph fontFamily useAppTheme=$useAppTheme enabled=$enabled',
          );
        }
      }
    });

    testWidgets('buildTheme and MaterialApp localized themes always expose bundled font families', (tester) async {
      for (final lang in const ['ar', 'en']) {
        for (final presetKey in const [ThemePresets.goldenHour, ThemePresets.holyWeek]) {
          final locale = Locale(lang);
          final palette = ThemePresets.palettes[presetKey]!;
          late ThemeData effectiveTheme;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('$lang-$presetKey'),
              locale: locale,
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: appLocalizationsDelegates,
              theme: buildTheme(locale, palette: palette, key: presetKey),
              home: Builder(
                builder: (context) {
                  effectiveTheme = Theme.of(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          );

          void checkTextTheme(TextTheme tt, String label) {
            final slots = <String, TextStyle?>{
              'displayLarge': tt.displayLarge,
              'displayMedium': tt.displayMedium,
              'displaySmall': tt.displaySmall,
              'headlineLarge': tt.headlineLarge,
              'headlineMedium': tt.headlineMedium,
              'headlineSmall': tt.headlineSmall,
              'titleLarge': tt.titleLarge,
              'titleMedium': tt.titleMedium,
              'titleSmall': tt.titleSmall,
              'bodyLarge': tt.bodyLarge,
              'bodyMedium': tt.bodyMedium,
              'bodySmall': tt.bodySmall,
              'labelLarge': tt.labelLarge,
              'labelMedium': tt.labelMedium,
              'labelSmall': tt.labelSmall,
            };
            for (final entry in slots.entries) {
              final family = entry.value?.fontFamily;
              expect(
                _allowedAppFontFamilies.contains(family),
                isTrue,
                reason: '$lang/$presetKey $label.${entry.key} has fontFamily=$family',
              );
            }
          }

          checkTextTheme(effectiveTheme.textTheme, 'textTheme');
          checkTextTheme(effectiveTheme.primaryTextTheme, 'primaryTextTheme');
          expect(effectiveTheme.appBarTheme.titleTextStyle?.fontFamily, AppFonts.body);
          expect(effectiveTheme.filledButtonTheme.style?.textStyle?.resolve(const {})?.fontFamily, AppFonts.body);
          expect(effectiveTheme.outlinedButtonTheme.style?.textStyle?.resolve(const {})?.fontFamily, AppFonts.body);
          expect(effectiveTheme.textButtonTheme.style?.textStyle?.resolve(const {})?.fontFamily, AppFonts.body);
          expect(effectiveTheme.chipTheme.labelStyle?.fontFamily, AppFonts.body);
          expect(effectiveTheme.chipTheme.secondaryLabelStyle?.fontFamily, AppFonts.body);
        }
      }
    });

    testWidgets('public routes render zero TextSpans with null or unbundled fontFamily (AR and EN)', (tester) async {
      final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode({
          'date': '2026-11-08',
          'coptic': '29/2/1743',
          'titleAr': 'تذكار',
          'titleEn': 'Feast',
          'sections': const [],
        }),
      });
      final fixedNow = CairoTime.at(2026, 11, 8, 12 * 60).toUtc();

      for (final lang in const ['ar', 'en']) {
        tester.view.physicalSize = const Size(1400, 3000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final container = ProviderContainer(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(raw))),
            nowProvider.overrideWith((ref) => Stream.value(fixedNow)),
            localeProvider.overrideWith(() => _FixedLocale(Locale(lang))),
            installEnvProvider.overrideWithValue(_FakeInstallEnv()),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const ChurchPortalApp(),
          ),
        );
        await tester.pumpAndSettle();

        final router = container.read(routerProvider);
        for (final route in const ['/', '/mass-schedule', '/about', '/contact', '/readings/2026-11-08']) {
          router.go(route);
          await tester.pumpAndSettle();
          final bad = _renderedTextFontFamilies(tester)
              .where((e) => e.$2 == null || !_allowedAppFontFamilies.contains(e.$2))
              .toList();
          expect(bad, isEmpty, reason: 'route=$route lang=$lang bad spans=$bad');
        }
      }
    });

    test('pubspec.yaml maps Roboto uniquely to bundled IBMPlexSansArabic Regular and Bold with zero duplicate assets', () {
      final lines = File('pubspec.yaml').readAsLinesSync();
      final robotoIdx = lines.indexWhere((l) => RegExp(r'^\s*-\s*family:\s*Roboto\s*$').hasMatch(l));
      expect(robotoIdx, greaterThanOrEqualTo(0), reason: 'Roboto family declaration missing in pubspec.yaml');

      final block = <String>[];
      for (var i = robotoIdx + 1; i < lines.length; i++) {
        final line = lines[i];
        if (RegExp(r'^\s*-\s*family:').hasMatch(line) || RegExp(r'^\s{0,2}\S').hasMatch(line)) break;
        block.add(line);
      }
      final body = block.join('\n');
      expect(body, contains('assets/fonts/IBMPlexSansArabic-Regular.ttf'));
      expect(body, contains('assets/fonts/IBMPlexSansArabic-Bold.ttf'));
      expect(body, contains('weight: 700'));
      final declaredAssets = RegExp(r'^\s*-\s*asset:\s*(\S+)\s*$', multiLine: true)
          .allMatches(lines.join('\n'))
          .map((m) => m.group(1)!)
          .toList();
      expect(declaredAssets.toSet().length, declaredAssets.length, reason: 'duplicate font assets cause parallel downloads');
    });
  });

  group('Deferred daily_verses.json until after app-content-ready', () {
    test('dailyVersesProvider does not invoke rootBundle.load until dailyVersesIdleGateProvider completes', () async {
      rootBundle.evict(dailyVersesAsset);
      final assetRequests = <String>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMessageHandler('flutter/assets', (ByteData? message) async {
        final key = utf8.decode(message!.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes));
        assetRequests.add(key);
        final file = File(Uri.decodeFull(key));
        if (!file.existsSync()) return null;
        final bytes = file.readAsBytesSync();
        return ByteData.sublistView(bytes);
      });
      addTearDown(() {
        messenger.setMockMessageHandler('flutter/assets', null);
        rootBundle.evict(dailyVersesAsset);
      });

      final gate = Completer<void>();
      final container = ProviderContainer(
        overrides: [
          dailyVersesIdleGateProvider.overrideWithValue(() => gate.future),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(dailyVersesProvider, (_, _) {});
      addTearDown(sub.close);

      await Future<void>.delayed(Duration.zero);
      expect(assetRequests, isNot(contains(dailyVersesAsset)));
      expect(container.read(dailyVersesProvider).isLoading, isTrue);

      gate.complete();
      final verses = await container.read(dailyVersesProvider.future);
      expect(verses, hasLength(366));
      expect(assetRequests.where((k) => k == dailyVersesAsset), hasLength(1));
    });

    testWidgets(
        'HeroVerse shows heroVerseLoading until dailyVersesIdleGateProvider releases across 320/400/1400 AR/EN and toggle',
        (tester) async {
      for (final width in [320.0, 400.0, 1400.0]) {
        for (final localeCode in ['ar', 'en']) {
          for (final enabled in [true, false]) {
            rootBundle.evict(dailyVersesAsset);
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            final gate = Completer<void>();
            final features = FeatureSettings.defaults.copyWith(
              sections: {
                ...FeatureSettings.defaults.sections,
                Sections.dailyVerse: enabled,
              },
            );

            final container = ProviderContainer(
              overrides: [
                repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
                settingsProvider.overrideWithValue(
                  const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
                ),
                featuresStreamProvider.overrideWithValue(AsyncData(features)),
                nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 26, 10 * 60))),
                dailyVersesIdleGateProvider.overrideWithValue(() => gate.future),
              ],
            );
            addTearDown(container.dispose);

            await tester.pumpWidget(
              UncontrolledProviderScope(
                key: ValueKey('gate-$width-$localeCode-$enabled'),
                container: container,
                child: MaterialApp(
                  locale: Locale(localeCode),
                  supportedLocales: const [Locale('ar'), Locale('en')],
                  localizationsDelegates: appLocalizationsDelegates,
                  theme: buildTheme(Locale(localeCode)),
                  home: Scaffold(
                    body: Consumer(
                      builder: (context, ref, _) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('ready=${ref.watch(contentReadyProvider)}'),
                          const HeroVerse(),
                          const SizedBox(height: 16),
                          FilledButton(
                            key: const Key('heroCtaButton'),
                            onPressed: () {},
                            child: const Text('CTA'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();

            expect(find.text('ready=true'), findsOneWidget);
            expect(find.byKey(const Key('heroVerse')), findsNothing);
            expect(find.byKey(const Key('heroVerseLoading')), enabled ? findsOneWidget : findsNothing);
            expect(tester.takeException(), isNull);

            await _releaseGateAndWaitForVerses(
              tester,
              container,
              gate,
              awaitAssetLoad: enabled,
            );

            expect(tester.takeException(), isNull);
            expect(find.byKey(const Key('heroVerseLoading')), findsNothing);
            expect(find.byKey(const Key('heroVerse')), enabled ? findsOneWidget : findsNothing);
          }
        }
      }
    });

    testWidgets('ReadingsPage renders cleanly while dailyVersesIdleGateProvider is pending and reveals verse once released',
        (tester) async {
      rootBundle.evict(dailyVersesAsset);
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode({
          'date': '2026-11-08',
          'coptic': '29/2/1743',
          'titleAr': 'تذكار',
          'titleEn': 'Feast',
          'sections': const [],
        }),
      });
      final gate = Completer<void>();
      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(_FakeInstallEnv()),
          nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 8, 12 * 60))),
          dailyVersesIdleGateProvider.overrideWithValue(() => gate.future),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(
              body: ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('لا توجد آية محددة لهذا اليوم'), findsNothing);

      await _releaseGateAndWaitForVerses(tester, container, gate);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('verseWhatsappShare')), findsOneWidget);
    });

    testWidgets(
        'ReadingsPage shows loading while seasonsProvider is pending even when dailyVersesProvider is loaded, then reveals seasonal verse',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode({
          'date': '2026-11-08',
          'coptic': '29/2/1743',
          'titleAr': 'تذكار',
          'titleEn': 'Feast',
          'sections': const [],
        }),
      });
      final seasonsController = StreamController<List<Season>>();
      addTearDown(seasonsController.close);

      const features = FeatureSettings(
        seasonVerses: SeasonVerses({
          'nativity': [
            Verse(textAr: 'ولد لنا ولد', refAr: 'إشعياء ٩: ٦'),
          ],
        }),
      );

      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(_FakeInstallEnv()),
          nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 8, 12 * 60))),
          featuresStreamProvider.overrideWithValue(const AsyncData(features)),
          seasonsProvider.overrideWith((ref) => seasonsController.stream),
          dailyVersesProvider.overrideWith(
            (ref) async => const [
              Verse(textAr: 'آية عامة', refAr: 'مزمور ١: ١'),
            ],
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(
              body: ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('آية عامة'), findsNothing);
      expect(find.byKey(const Key('verseWhatsappShare')), findsNothing);

      seasonsController.add([
        Season(
          id: 'nativity',
          key: 'nativity',
          nameAr: 'صوم الميلاد',
          nameEn: 'Nativity Fast',
          startsAt: CairoTime.at(2026, 11, 1, 0),
          endsAt: CairoTime.at(2026, 11, 30, 23 * 60),
        ),
      ]);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('ولد لنا ولد'), findsOneWidget);
      expect(find.text('آية عامة'), findsNothing);

      // When no season applies, falls back cleanly to the general verse.
      seasonsController.add(const []);
      await tester.pumpAndSettle();

      expect(find.text('آية عامة'), findsOneWidget);
      expect(find.text('ولد لنا ولد'), findsNothing);
    });

    testWidgets(
        'ReadingsPage renders fixed verse immediately even while seasonsProvider and dailyVersesIdleGateProvider are pending',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode({
          'date': '2026-11-08',
          'coptic': '29/2/1743',
          'titleAr': 'تذكار',
          'titleEn': 'Feast',
          'sections': const [],
        }),
      });
      final gate = Completer<void>();
      final seasonsController = StreamController<List<Season>>();
      addTearDown(seasonsController.close);

      const features = FeatureSettings(
        dailyVerse: DailyVerseConfig(
          mode: DailyVerseConfig.fixed,
          textAr: 'آية ثابتة',
          refAr: 'يوحنا ٣: ١٦',
        ),
        seasonVerses: SeasonVerses({
          'nativity': [
            Verse(textAr: 'ولد لنا ولد', refAr: 'إشعياء ٩: ٦'),
          ],
        }),
      );

      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(_FakeInstallEnv()),
          nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 8, 12 * 60))),
          featuresStreamProvider.overrideWithValue(const AsyncData(features)),
          seasonsProvider.overrideWith((ref) => seasonsController.stream),
          dailyVersesIdleGateProvider.overrideWithValue(() => gate.future),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(
              body: ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('آية ثابتة'), findsOneWidget);
      expect(find.byKey(const Key('verseWhatsappShare')), findsOneWidget);
    });

    testWidgets(
        'ReadingsPage renders seasonal verse immediately once seasonsProvider resolves even while dailyVersesIdleGateProvider is pending',
        (tester) async {
      rootBundle.evict(dailyVersesAsset);
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode({
          'date': '2026-11-08',
          'coptic': '29/2/1743',
          'titleAr': 'تذكار',
          'titleEn': 'Feast',
          'sections': const [],
        }),
      });
      final gate = Completer<void>();
      const features = FeatureSettings(
        seasonVerses: SeasonVerses({
          'nativity': [
            Verse(textAr: 'ولد لنا ولد', refAr: 'إشعياء ٩: ٦'),
          ],
        }),
      );

      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(_FakeInstallEnv()),
          nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 8, 12 * 60))),
          featuresStreamProvider.overrideWithValue(const AsyncData(features)),
          seasonsProvider.overrideWithValue(
            AsyncData([
              Season(
                id: 'nativity',
                key: 'nativity',
                nameAr: 'صوم الميلاد',
                nameEn: 'Nativity Fast',
                startsAt: CairoTime.at(2026, 11, 1, 0),
                endsAt: CairoTime.at(2026, 11, 30, 23 * 60),
              ),
            ]),
          ),
          dailyVersesIdleGateProvider.overrideWithValue(() => gate.future),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(
              body: ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('ولد لنا ولد'), findsOneWidget);
      expect(find.byKey(const Key('verseWhatsappShare')), findsOneWidget);
    });
  });
}
