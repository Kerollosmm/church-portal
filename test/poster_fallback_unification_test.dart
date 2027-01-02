import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/contact_form_fields.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(
  Widget child, {
  Locale locale = const Locale('ar'),
  FeatureSettings features = FeatureSettings.defaults,
  List<Object> overrides = const [],
}) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => Scaffold(body: child)),
      GoRoute(path: '/mass-schedule', builder: (_, _) => const Scaffold(body: Text('mass'))),
      GoRoute(path: '/readings', builder: (_, _) => const Scaffold(body: Text('readings'))),
      GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('contact'))),
    ],
  );
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      featuresProvider.overrideWithValue(features),
      ...overrides.cast(),
    ],
    child: MaterialApp.router(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      routerConfig: router,
    ),
  );
}

void main() {
  group('EmptyState & ErrorState Poster System unification', () {
    testWidgets('EmptyState renders framed 18px PosterStateCard in parchment and espresso variants', (tester) async {
      await tester.pumpWidget(_wrap(
        Column(
          children: [
            EmptyState(
              message: 'لا يوجد محتوى هنا حاليًا',
              detail: 'الموسم القادم: صوم الميلاد',
              action: TextButton(onPressed: () {}, child: const Text('إجراء')),
            ),
            const EmptyState(
              message: 'لا توجد قداسات قادمة',
              onEspresso: true,
            ),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      final cards = tester.widgetList<PosterSurfaceCard>(find.byType(PosterSurfaceCard)).toList();
      expect(cards.length, 2);
      expect(cards[0].variant, PosterSurfaceVariant.parchment);
      expect(cards[0].radius, kPosterRadius);
      expect(cards[1].variant, PosterSurfaceVariant.espresso);
      expect(cards[1].radius, kPosterRadius);
      expect(find.byType(PosterStateCard), findsNWidgets(2));
      expect(find.byKey(const Key('emptyStateDetail')), findsOneWidget);
      expect(find.text('إجراء'), findsOneWidget);
    });

    testWidgets('ErrorState renders framed 18px PosterStateCard with >=48dp retry target', (tester) async {
      var retried = 0;
      await tester.pumpWidget(_wrap(
        Column(
          children: [
            ErrorState(onRetry: () => retried++),
            ErrorState(onRetry: () => retried++, onEspresso: true),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      final cards = tester.widgetList<PosterSurfaceCard>(find.byType(PosterSurfaceCard)).toList();
      expect(cards.length, 2);
      expect(cards[0].variant, PosterSurfaceVariant.parchment);
      expect(cards[0].radius, kPosterRadius);
      expect(cards[1].variant, PosterSurfaceVariant.espresso);
      expect(cards[1].radius, kPosterRadius);

      final retryButtons = find.byType(TextButton);
      expect(retryButtons, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        final size = tester.getSize(retryButtons.at(i));
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      await tester.tap(retryButtons.first);
      expect(retried, 1);
    });
  });

  group('MediaImageView warm poster fallback and 48dp touch target', () {
    for (final (label, size) in [
      ('normal 140x140', const Size(140, 140)),
      ('compact 80x80', const Size(80, 80)),
      ('minimum 48x48', const Size(48, 48)),
    ]) {
      testWidgets('enforces >=48x48dp hittable retry target without overflow at $label', (tester) async {
        var calls = 0;
        Future<Uint8List?> loader(String id) {
          calls++;
          return Completer<Uint8List?>().future;
        }

        await tester.pumpWidget(_wrap(
          Center(
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: MediaImageView(
                image: const MediaImage.inline('broken-poster-slot'),
                cache: MediaCache(),
                loader: loader,
                showRetryOnError: true,
                loadTimeout: const Duration(milliseconds: 20),
                placeholder: const SizedBox.expand(),
              ),
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 40));

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('imageLoadError')), findsOneWidget);
        expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
        if (size.width >= 110 && size.height >= 96) {
          expect(find.byIcon(Icons.image_outlined), findsOneWidget);
        }

        final retryFinder = find.byKey(const Key('imageRetryButton'));
        expect(retryFinder, findsOneWidget);
        final btnSize = tester.getSize(retryFinder);
        expect(btnSize.width, greaterThanOrEqualTo(48));
        expect(btnSize.height, greaterThanOrEqualTo(48));

        final iconBtn = tester.widget<IconButton>(retryFinder);
        expect(iconBtn.tooltip, isNotNull);
        expect(iconBtn.tooltip, isNotEmpty);

        await tester.tap(retryFinder);
        await tester.pump();
        expect(calls, 2);

        // Wait for retry timeout so the retry button reappears, then tap near the 48dp edge (radius 20 < 24dp).
        await tester.pump(const Duration(milliseconds: 40));
        expect(retryFinder, findsOneWidget);
        await tester.tapAt(tester.getCenter(retryFinder) + const Offset(20, 0));
        await tester.pump();
        expect(calls, 3);
      });
    }

    testWidgets('lays out 48x48dp retry button via OverflowBox without overflow in sub-48dp 36x36 slot',
        (tester) async {
      var calls = 0;
      Future<Uint8List?> loader(String id) {
        calls++;
        return Completer<Uint8List?>().future;
      }

      await tester.pumpWidget(_wrap(
        Center(
          child: SizedBox(
            width: 36,
            height: 36,
            child: MediaImageView(
              image: const MediaImage.inline('broken-tiny-slot'),
              cache: MediaCache(),
              loader: loader,
              showRetryOnError: true,
              loadTimeout: const Duration(milliseconds: 20),
              placeholder: const SizedBox.expand(),
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 40));

      expect(tester.takeException(), isNull);
      final retryFinder = find.byKey(const Key('imageRetryButton'));
      expect(retryFinder, findsOneWidget);
      final btnSize = tester.getSize(retryFinder);
      expect(btnSize.width, greaterThanOrEqualTo(48));
      expect(btnSize.height, greaterThanOrEqualTo(48));

      // Sub-48dp parent slots clip hit testing to parent bounds (18dp half-width < 20dp).
      await tester.tapAt(tester.getCenter(retryFinder) + const Offset(20, 0));
      await tester.pump();
      expect(calls, 1);

      await tester.tap(retryFinder);
      await tester.pump();
      expect(calls, 2);
    });
  });

  group('Public banners migrated to PosterSurfaceCard', () {
    const church = ChurchSettings(
      nameAr: 'كنيسة مكسيموس ودوماديوس',
      nameEn: 'Sts. Maximus & Domadius Church',
      addressAr: 'نهاية شارع 45، العصافرة قبلي، الإسكندرية',
      addressEn: 'End of Street 45, El-Asafra Qebly, Alexandria',
    );

    testWidgets('Home _AnnouncementBanner uses 18px PosterSurfaceCard', (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final features = FeatureSettings.defaults.copyWith(
        bannerEnabled: true,
        bannerAr: 'إعلان هام لخدمة الكنيسة',
        bannerEn: 'Important parish announcement',
        bannerLink: '/mass-schedule',
      );
      await tester.pumpWidget(_wrap(
        const HomePage(isWebOverride: false),
        features: features,
        overrides: [
          featuresReadyProvider.overrideWithValue(true),
          settingsProvider.overrideWithStream((_) => Stream.value(church)),
          liturgiesProvider.overrideWith((_) => Stream.value(const <Liturgy>[])),
          seasonsProvider.overrideWith((_) => Stream.value(const <Season>[])),
        ],
      ));
      await tester.pumpAndSettle();

      final bannerText = find.text('إعلان هام لخدمة الكنيسة');
      expect(bannerText, findsOneWidget);
      final surface = find.ancestor(of: bannerText, matching: find.byType(PosterSurfaceCard));
      expect(surface, findsOneWidget);
      expect(tester.widget<PosterSurfaceCard>(surface).radius, kPosterRadius);
    });

    testWidgets('ContactConfirmationReceipt uses 18px PosterSurfaceCard with liveRegion semantics', (tester) async {
      await tester.pumpWidget(_wrap(
        ContactConfirmationReceipt(
          receiptKey: GlobalKey(),
          title: 'تم استلام طلبك',
          confirmationCopy: 'سيتواصل معك مكتب الكنيسة قريبًا.',
          anonymous: false,
          categoryLabel: 'حجز قاعة',
          occasionLabel: 'عزاء',
          dateTimeLabel: '2026-12-01 · 10:00 ص',
          onSendAnother: () {},
        ),
      ));
      await tester.pumpAndSettle();

      final receipt = find.byKey(const Key('contactConfirmationReceipt'));
      expect(receipt, findsOneWidget);
      final card = tester.widget<PosterSurfaceCard>(receipt);
      expect(card.radius, kPosterRadius);
      expect(card.variant, PosterSurfaceVariant.parchment);

      final semantics = tester.widgetList<Semantics>(
        find.ancestor(of: receipt, matching: find.byType(Semantics)),
      );
      expect(semantics.any((s) => s.properties.liveRegion == true), isTrue);
    });

    testWidgets('AssistantPage _limitReachedBanner uses 18px PosterSurfaceCard with liveRegion', (tester) async {
      CairoTime.ensureInitialized();
      final usage = MemoryUsageStore(usage: DailyUsage(cairoDayKey(DateTime.now()), 99));
      await tester.pumpWidget(_wrap(
        const AssistantPage(),
        overrides: [
          connectivityProvider.overrideWithValue(const AsyncData(true)),
          featuresReadyProvider.overrideWithValue(true),
          assistantVisibleProvider.overrideWithValue(true),
          assistantClientGroundingProvider.overrideWithValue(false),
          assistantUsageStoreProvider.overrideWithValue(AsyncData(usage)),
          settingsProvider.overrideWithStream((_) => Stream.value(church)),
        ],
      ));
      await tester.pumpAndSettle();

      final banner = find.byKey(const Key('askQuotaExhaustedBanner'));
      expect(banner, findsOneWidget);
      final card = tester.widget<PosterSurfaceCard>(banner);
      expect(card.radius, kPosterRadius);
      expect(card.variant, PosterSurfaceVariant.parchment);

      final semantics = tester.widgetList<Semantics>(
        find.ancestor(of: banner, matching: find.byType(Semantics)),
      );
      expect(semantics.any((s) => s.properties.liveRegion == true), isTrue);
      expect(find.byKey(const Key('askQuotaCaption')), findsOneWidget);
    });

    test('assistant_page.dart does not import or watch seasonsProvider', () {
      final src = File('lib/ui/pages/assistant_page.dart').readAsStringSync();
      expect(src.contains('seasonsProvider'), isFalse);
    });
  });
}
