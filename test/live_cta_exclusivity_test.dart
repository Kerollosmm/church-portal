import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Map<String, dynamic> _liveFeaturesMap({bool hideBadgeOnHome = true}) => {
      'liveEnabled': true,
      'liveUrl': 'https://www.youtube.com/live/divine-liturgy',
      'liveEndsAt': CairoTime.at(2026, 12, 19, 22 * 60),
      'liveBadgeHideOnHome': hideBadgeOnHome,
    };

Future<void> _pumpRoute(WidgetTester tester, String location, FeatureSettings f) async {
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      featuresProvider.overrideWithValue(f),
      featuresReadyProvider.overrideWithValue(true),
      nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 12, 19, 19 * 60))),
    ],
    child: MaterialApp(
      locale: const Locale('ar'),
      theme: buildTheme(const Locale('ar')),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: AppShell(location: location, child: const SizedBox.expand()),
    ),
  ));
  await tester.pump();
}

void main() {
  test('liveBannerOn and liveBadgeOn enforce single-CTA exclusivity across routes', () {
    final now = CairoTime.at(2026, 12, 19, 19 * 60);
    final t = FeatureSettings.fromMap(_liveFeaturesMap()).today;
    expect(
      {
        for (final r in const ['/', '/mass-schedule', '/readings', '/contact'])
          r: (banner: t.liveBannerOn(now, r), badge: t.liveBadgeOn(now, r)),
      },
      {
        '/': (banner: true, badge: false),
        '/mass-schedule': (banner: false, badge: true),
        '/readings': (banner: false, badge: true),
        '/contact': (banner: false, badge: true),
      },
    );
  });

  testWidgets('AppShell renders only LiveStreamBanner on / and only TopUtilityBar live badge on non-Home routes',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final f = FeatureSettings.fromMap(_liveFeaturesMap());
    final observed = <String, ({int banner, int badge})>{};
    for (final route in const ['/', '/mass-schedule', '/readings', '/contact']) {
      await _pumpRoute(tester, route, f);
      observed[route] = (
        banner: find.byKey(const Key('liveStreamBanner')).evaluate().length,
        badge: find.byKey(const Key('topBarLiveBadge')).evaluate().length,
      );
    }

    expect(
      observed,
      {
        '/': (banner: 1, badge: 0),
        '/mass-schedule': (banner: 0, badge: 1),
        '/readings': (banner: 0, badge: 1),
        '/contact': (banner: 0, badge: 1),
      },
    );
  });
}
