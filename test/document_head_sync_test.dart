import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/document_lang.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SeedData _loadSeed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

Future<ProviderContainer> _pumpPortal(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
    nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
    assistantVisibleProvider.overrideWithValue(true),
    featuresProvider.overrideWithValue(const FeatureSettings(pushSettings: PushSettings(enabled: true))),
  ]);
  addTearDown(container.dispose);
  final router = container.read(routerProvider);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: router,
    ),
  ));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  group('DocumentHeadSpec & sanitizeOgImageUrl', () {
    test('sanitizeOgImageUrl allows approved HTTPS hosts and relative portal paths', () {
      expect(
        (
          sanitizeOgImageUrl('https://maximos-domadios-church.web.app/art/saint-moses-black.webp'),
          sanitizeOgImageUrl('/media/milestones/pope-visit-9703.webp'),
          sanitizeOgImageUrl('https://firebasestorage.googleapis.com/v0/b/x/o/img.jpg'),
        ),
        (
          'https://maximos-domadios-church.web.app/art/saint-moses-black.webp',
          'https://maximos-domadios-church.web.app/media/milestones/pope-visit-9703.webp',
          'https://firebasestorage.googleapis.com/v0/b/x/o/img.jpg',
        ),
      );
    });

    test('sanitizeOgImageUrl rejects unapproved hosts, insecure schemes, and credentials', () {
      expect(
        (
          sanitizeOgImageUrl('https://st-takla.org/Gallery/moses.jpg'),
          sanitizeOgImageUrl('https://media.elwatannews.com/pope.jpg'),
          sanitizeOgImageUrl('http://maximos-domadios-church.web.app/a.jpg'),
          sanitizeOgImageUrl('https://user:pass@maximos-domadios-church.web.app/a.jpg'),
          sanitizeOgImageUrl('//evil.example/a.jpg'),
          sanitizeOgImageUrl(null),
        ),
        (
          kDefaultOgImageUrl,
          kDefaultOgImageUrl,
          kDefaultOgImageUrl,
          kDefaultOgImageUrl,
          kDefaultOgImageUrl,
          kDefaultOgImageUrl,
        ),
      );
    });

    test('routeHeadSpec populates route-specific title, description, ogUrl, and ogImage', () {
      final schedule = routeHeadSpec(path: '/mass-schedule', indexable: true);
      expect(
        (schedule.canonicalUrl, schedule.noIndex, schedule.ogUrl, schedule.ogImage),
        (
          'https://maximos-domadios-church.web.app/mass-schedule',
          false,
          'https://maximos-domadios-church.web.app/mass-schedule',
          kDefaultOgImageUrl,
        ),
      );
      expect(schedule.title, contains('مواعيد القداسات والعشيات'));
      expect(schedule.description, contains('القداسات'));

      final notifications = routeHeadSpec(path: '/notifications', indexable: false);
      expect(
        (notifications.canonicalUrl, notifications.noIndex, notifications.ogUrl),
        (null, true, 'https://maximos-domadios-church.web.app/notifications'),
      );
      expect(notifications.title, contains('الإشعارات'));
    });

    test('routeHeadSpec accepts dynamic overrides and sanitizes custom imageUrl', () {
      final detail = routeHeadSpec(
        path: '/about/saints/moses-black',
        indexable: true,
        title: 'الأنبا موسى الأسود',
        description: 'سيرة القوي الأنبا موسى الأسود',
        imageUrl: 'https://st-takla.org/legacy.jpg',
      );
      expect(
        (detail.canonicalUrl, detail.ogUrl, detail.ogImage),
        (
          'https://maximos-domadios-church.web.app/about/saints/moses-black',
          'https://maximos-domadios-church.web.app/about/saints/moses-black',
          kDefaultOgImageUrl,
        ),
      );
      expect(detail.title, contains('الأنبا موسى الأسود'));
      expect(detail.description, 'سيرة القوي الأنبا موسى الأسود');
    });
  });

  group('client route navigation head sync', () {
    testWidgets('updates canonical, robots, description, og:*, and twitter:* across routes', (tester) async {
      final applied = <DocumentHeadSpec>[];
      debugOnRouteMeta = applied.add;
      addTearDown(() => debugOnRouteMeta = null);

      final container = await _pumpPortal(tester);
      final router = container.read(routerProvider);

      router.go('/mass-schedule');
      await tester.pumpAndSettle();
      expect(
        (applied.last.canonicalUrl, applied.last.noIndex, applied.last.ogUrl, applied.last.ogImage),
        (
          'https://maximos-domadios-church.web.app/mass-schedule',
          false,
          'https://maximos-domadios-church.web.app/mass-schedule',
          kDefaultOgImageUrl,
        ),
      );
      expect(applied.last.title, contains('مواعيد القداسات'));

      router.go('/notifications');
      await tester.pumpAndSettle();
      expect(
        (applied.last.canonicalUrl, applied.last.noIndex, applied.last.ogUrl),
        (null, true, 'https://maximos-domadios-church.web.app/notifications'),
      );
      expect(applied.last.title, contains('الإشعارات'));

      router.go('/search');
      await tester.pumpAndSettle();
      expect(
        (applied.last.canonicalUrl, applied.last.noIndex, applied.last.ogUrl),
        (null, true, 'https://maximos-domadios-church.web.app/search'),
      );
      expect(applied.last.title, contains('بحث'));
    });

    testWidgets('detail route propagates item title and description into DocumentHeadSpec', (tester) async {
      final applied = <DocumentHeadSpec>[];
      debugOnRouteMeta = applied.add;
      addTearDown(() => debugOnRouteMeta = null);

      final container = await _pumpPortal(tester);
      container.read(routerProvider).go('/about/saints/moses-black');
      await tester.pumpAndSettle();

      expect(
        (applied.last.canonicalUrl, applied.last.noIndex, applied.last.ogUrl, applied.last.ogImage),
        (
          'https://maximos-domadios-church.web.app/about/saints/moses-black',
          false,
          'https://maximos-domadios-church.web.app/about/saints/moses-black',
          kDefaultOgImageUrl,
        ),
      );
      expect(applied.last.title, isNot(equals(kDefaultDocumentTitle)));
      expect(applied.last.description, isNotEmpty);
    });
  });
}
