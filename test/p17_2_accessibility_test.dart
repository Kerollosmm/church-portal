import 'dart:io';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/semantics.dart' show LocaleStringAttribute, SemanticsNode;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:church_portal/core/motion_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/contact_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/a11y.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:church_portal/ui/widgets/map_embed.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';

const _church = ChurchSettings(
  nameAr: 'كنيسة',
  nameEn: 'Church',
  addressAr: 'العصافرة',
  addressEn: 'El-Asafra',
  phones: [PhoneEntry(labelAr: 'المكتب', labelEn: 'Office', number: '035368888')],
);

Widget _wrapMaterialApp(Widget child, Locale locale) {
  return MaterialApp(
    locale: locale,
    theme: buildTheme(locale),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Scaffold(body: child),
  );
}

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('ar'),
  FeatureSettings features = FeatureSettings.defaults,
  List<dynamic> overrides = const [],
}) {
  return ProviderScope(
    overrides: [
      connectivityProvider.overrideWithValue(const AsyncData(false)),
      featuresProvider.overrideWithValue(features),
      featuresReadyProvider.overrideWithValue(true),
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      ...overrides.cast(),
    ],
    child: _wrapMaterialApp(child, locale),
  );
}

bool _hasLiveRegion(WidgetTester tester, Finder finder) {
  final semantics = find.ancestor(of: finder, matching: find.byType(Semantics));
  for (final e in semantics.evaluate()) {
    final widget = e.widget as Semantics;
    if (widget.properties.liveRegion == true) return true;
  }
  return false;
}

bool _hasLocaleAttribute(SemanticsNode node, String languageCode) {
  final attrs = node.getSemanticsData().attributedLabel.attributes;
  return attrs.any((a) => a is LocaleStringAttribute && a.locale.languageCode == languageCode);
}

void main() {
  setUp(() {
    userMotionPaused.value = false;
  });

  tearDown(() {
    userMotionPaused.value = false;
    MotionEnv.debugIsTestOverride = null;
    debugDefaultTargetPlatformOverride = null;
  });

  group('Motion pause & reduced motion', () {
    testWidgets('HeroStage hides pause button under OS disableAnimations', (tester) async {
      MotionEnv.debugIsTestOverride = false;
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      try {
        await tester.pumpWidget(_wrapApp(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: const SizedBox(
                width: 800,
                height: 400,
                child: HeroStage(image: ArtAssets.heroWide),
              ),
            ),
          ),
        ));
        await tester.pump();
        expect(find.byKey(const Key('heroMotionToggle')), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        MotionEnv.debugIsTestOverride = null;
      }
    });

    testWidgets('HeroStage pause button toggles userMotionPaused and updates icon', (tester) async {
      MotionEnv.debugIsTestOverride = false;
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      try {
        await tester.pumpWidget(_wrapApp(
          const SizedBox(width: 800, height: 400, child: HeroStage(image: ArtAssets.heroWide)),
          locale: const Locale('en'),
        ));
        await tester.pump();

        final toggle = find.byKey(const Key('heroMotionToggle'));
        expect(toggle, findsOneWidget);
        expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
        expect(tester.getSize(toggle).width, greaterThanOrEqualTo(48));

        await tester.tap(toggle);
        await tester.pump();
        expect(userMotionPaused.value, isTrue);
        expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

        await tester.tap(toggle);
        await tester.pump();
        expect(userMotionPaused.value, isFalse);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        MotionEnv.debugIsTestOverride = null;
      }
    });

    test('hero_ambient_web.dart includes @media (prefers-reduced-motion: reduce)', () {
      final src = File('lib/ui/widgets/hero_ambient_web.dart').readAsStringSync();
      expect(src, contains('@media (prefers-reduced-motion: reduce)'));
    });
  });

  group('SearchPage live regions & persistent label', () {
    testWidgets('exposes persistent labelText and liveRegion on empty and results states', (tester) async {
      const meeting = Meeting(
        id: 'm1',
        stage: 'youth',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth meeting',
        weekday: 5,
        start: '19:00',
        end: '20:30',
        hallAr: 'القاعة',
        hallEn: 'Hall',
        order: 1,
      );
      final router = GoRouter(
        initialLocation: '/search?q=الشباب',
        routes: [
          GoRoute(
            path: '/search',
            builder: (_, state) => Scaffold(
              body: SearchPage(initialQuery: state.uri.queryParameters['q'] ?? ''),
            ),
          ),
        ],
      );
      await tester.pumpWidget(ProviderScope(
        overrides: [
          connectivityProvider.overrideWithValue(const AsyncData(false)),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          featuresReadyProvider.overrideWithValue(true),
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          meetingsProvider.overrideWith((_) => Stream.value([meeting])),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
        ),
      ));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(find.byKey(const Key('site-search-field')));
      expect(field.decoration?.labelText, isNotNull);
      expect(_hasLiveRegion(tester, find.byKey(const Key('site-search-total-count'))), isTrue);

      await tester.enterText(find.byKey(const Key('site-search-field')), 'غيرموجود123');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(_hasLiveRegion(tester, find.byKey(const Key('site-search-empty'))), isTrue);
    });

    testWidgets('exposes liveRegion on full loading and full error states', (tester) async {
      final f = FeatureSettings.fromMap({
        for (final s in Sections.all) s: s == Sections.meetings,
      });
      await tester.pumpWidget(KeyedSubtree(
        key: const ValueKey('loading'),
        child: _wrapApp(
          const SearchPage(initialQuery: 'test'),
          features: f,
          overrides: [
            meetingsProvider.overrideWith((_) => const Stream<List<Meeting>>.empty()),
          ],
        ),
      ));
      await tester.pump();
      expect(_hasLiveRegion(tester, find.byKey(const Key('site-search-loading'))), isTrue);

      await tester.pumpWidget(KeyedSubtree(
        key: const ValueKey('error'),
        child: _wrapApp(
          const SearchPage(initialQuery: 'test'),
          features: f,
          overrides: [
            meetingsProvider.overrideWith((_) => Stream<List<Meeting>>.error(Exception('fail'))),
          ],
        ),
      ));
      await tester.pumpAndSettle();
      expect(_hasLiveRegion(tester, find.byKey(const Key('site-search-error'))), isTrue);
    });
  });

  group('AssistantPage live regions & persistent label', () {
    testWidgets('exposes persistent labelText and liveRegion on replies and quota', (tester) async {
      final fakeModel = _FakeAssistantModel(['القداس الساعة ٧ صباحًا']);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          connectivityProvider.overrideWithValue(const AsyncData(true)),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          featuresReadyProvider.overrideWithValue(true),
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          assistantVisibleProvider.overrideWithValue(true),
          assistantClientGroundingProvider.overrideWithValue(false),
          assistantModelProvider.overrideWithValue(fakeModel),
          assistantUsageStoreProvider.overrideWithValue(AsyncData(MemoryUsageStore())),
          settingsProvider.overrideWithStream((_) => Stream.value(_church)),
        ],
        child: _wrapMaterialApp(const AssistantPage(), const Locale('ar')),
      ));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(find.byKey(const Key('askInput')));
      expect(field.decoration?.labelText, isNotNull);
      expect(_hasLiveRegion(tester, find.byKey(const Key('askQuotaCaption'))), isTrue);

      await tester.enterText(find.byKey(const Key('askInput')), 'متى القداس؟');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      expect(_hasLiveRegion(tester, find.textContaining('القداس الساعة')), isTrue);
    });
  });

  group('ContactForm focus-on-error & live regions', () {
    testWidgets('focuses first invalid field and marks contactMethodError as liveRegion', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrapApp(
        const SingleChildScrollView(child: ContactForm()),
        overrides: [
          contactSettingsProvider.overrideWith((_) => Stream.value(ContactSettings.defaults)),
        ],
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(_hasLiveRegion(tester, find.byKey(const Key('contactMethodError'))), isTrue);
      final nameField = tester.widget<TextField>(find.byType(TextField).first);
      expect(nameField.focusNode?.hasFocus, isTrue);
    });
  });

  group('Bilingual language tags', () {
    testWidgets('AppBar language toggle carries LocaleStringAttribute for opposite locale', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(_wrapApp(
          const AppShell(location: '/', child: Text('home')),
          locale: const Locale('ar'),
          features: FeatureSettings.fromMap({'englishEnabled': true}),
        ));
        await tester.pumpAndSettle();

        final toggleNode = tester.getSemantics(find.byKey(const Key('appBarLanguageToggle')));
        expect(_hasLocaleAttribute(toggleNode, 'en'), isTrue);
      } finally {
        handle.dispose();
      }
    });

    testWidgets('LocaleTaggedText tags opposite-language fallbacks', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(_wrapApp(
          const LocaleTaggedText('الرب نوري', locale: Locale('ar')),
          locale: const Locale('en'),
        ));
        await tester.pump();
        final node = tester.getSemantics(find.byType(LocaleTaggedText));
        expect(_hasLocaleAttribute(node, 'ar'), isTrue);
      } finally {
        handle.dispose();
      }
    });

    test('web/boot_splash.js and web/index.html tag Arabic splash text with lang="ar"', () {
      final splashJs = File('web/boot_splash.js').readAsStringSync();
      final indexHtml = File('web/index.html').readAsStringSync();
      expect(splashJs, contains('<span lang="ar" dir="rtl">'));
      expect(indexHtml, contains('id="splash" dir="rtl" lang="ar"'));
    });
  });

  group('Map shield focus & semantics', () {
    testWidgets('MapInteractionGuard exposes button semantics, focus ring, and activates on Enter', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        var active = false;
        await tester.pumpWidget(_wrapApp(
          SizedBox(
            width: 400,
            height: 300,
            child: MapInteractionGuard(
              onActiveChanged: (v) => active = v,
              child: const ColoredBox(color: Colors.grey),
            ),
          ),
          locale: const Locale('en'),
        ));
        await tester.pump();

        final shieldFinder = find.byKey(const Key('mapInteractShield'));
        final semData = tester.getSemantics(shieldFinder).getSemanticsData();
        expect(semData.flagsCollection.isButton, isTrue);
        expect(semData.label, contains('Click to interact with map'));

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final outerContainer = tester.widget<Container>(
          find.descendant(of: shieldFinder, matching: find.byType(Container)).first,
        );
        expect((outerContainer.decoration as BoxDecoration?)?.border, isNotNull);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(active, isTrue);
        expect(find.byKey(const Key('mapLockScrollBtn')), findsOneWidget);
      } finally {
        handle.dispose();
      }
    });

    test('map_embed_web.dart does not hardcode English-only Google Map title', () {
      final src = File('lib/ui/widgets/map_embed_web.dart').readAsStringSync();
      expect(src, isNot(contains("..title = 'Google Map'")));
    });
  });

  group('Pointer zoom & live badge sizing', () {
    testWidgets('showImageViewer provides 48x48 single-pointer zoom in, out, and reset buttons', (tester) async {
      await tester.pumpWidget(_wrapApp(
        Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => showImageViewer(
              ctx,
              const MediaImage.url('https://example.com/a.jpg'),
            ),
            child: const Text('open'),
          ),
        ),
        locale: const Locale('en'),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final zoomIn = find.byKey(const Key('imageViewerZoomIn'));
      final zoomOut = find.byKey(const Key('imageViewerZoomOut'));
      final zoomReset = find.byKey(const Key('imageViewerZoomReset'));
      expect(tester.getSize(zoomIn).height, greaterThanOrEqualTo(48));

      InteractiveViewer viewer() => tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      expect(viewer().transformationController!.value.getMaxScaleOnAxis(), closeTo(1.0, 0.01));

      await tester.tap(zoomIn);
      await tester.pump();
      expect(viewer().transformationController!.value.getMaxScaleOnAxis(), closeTo(1.5, 0.01));

      await tester.tap(zoomOut);
      await tester.pump();
      expect(viewer().transformationController!.value.getMaxScaleOnAxis(), closeTo(1.0, 0.01));

      await tester.tap(zoomIn);
      await tester.pump();
      await tester.tap(zoomReset);
      await tester.pump();
      expect(viewer().transformationController!.value.getMaxScaleOnAxis(), closeTo(1.0, 0.01));
    });

    testWidgets('_LiveBadge meets minimum 48x24 target size and >= 12dp text', (tester) async {
      final live = FeatureSettings.fromMap({
        'liveEnabled': true,
        'liveUrl': 'https://www.youtube.com/live/abc',
        'liveBadgeHideOnHome': false,
      });
      await tester.pumpWidget(_wrapApp(
        const TopUtilityBar(location: '/mass-schedule'),
        features: live,
      ));
      await tester.pump();

      final badgeFinder = find.byKey(const Key('topBarLiveBadge'));
      final size = tester.getSize(badgeFinder);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(24));
      final text = tester.widget<Text>(
        find.descendant(of: badgeFinder, matching: find.byType(Text)),
      );
      expect(text.style?.fontSize, greaterThanOrEqualTo(12));
    });
  });
}

class _FakeAssistantModel implements AssistantModel {
  final List<String> _replies;
  int _idx = 0;
  _FakeAssistantModel(this._replies);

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
  }) async {
    return _replies[_idx++ % _replies.length];
  }
}
