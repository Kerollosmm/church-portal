import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/news_page.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  _registerNewsCardReflowTests();
  _registerPhoneRowReflowTests();
  _registerSearchTileReflowTests();
  _registerTopUtilityBarReflowTests();
}

typedef _ViewportConfig = ({Size size, double textScale, Locale locale});

const _mobile1x = (size: Size(390, 844), textScale: 1.0, locale: Locale('ar'));
const _mobile2x = (size: Size(390, 844), textScale: 2.0, locale: Locale('ar'));
const _desktop1x = (size: Size(1024, 800), textScale: 1.0, locale: Locale('ar'));

Map<String, dynamic> _seedRaw() =>
    jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;

class _FrameOptions {
  const _FrameOptions({
    this.cfg = _mobile2x,
    this.repo,
    this.features = FeatureSettings.defaults,
  });

  final _ViewportConfig cfg;
  final ContentRepository? repo;
  final FeatureSettings features;
}

Future<void> _pumpFramed(
  WidgetTester tester,
  Widget child, [
  _FrameOptions opts = const _FrameOptions(),
]) async {
  tester.view.physicalSize = opts.cfg.size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      repositoryProvider.overrideWithValue(opts.repo ?? SeedRepository(SeedData(_seedRaw()))),
      featuresProvider.overrideWithValue(opts.features),
      featuresReadyProvider.overrideWithValue(true),
      connectivityProvider.overrideWith((_) => Stream.value(true)),
      nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 12, 24, 10))),
    ],
    child: MaterialApp(
      locale: opts.cfg.locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(opts.cfg.locale),
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(opts.cfg.textScale)),
        child: inner!,
      ),
      home: child,
    ),
  ));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(tester.takeException(), isNull);
}

void _registerNewsCardReflowTests() {
  testWidgets('_NewsCard moves share actions to bottom footer with 48dp targets at 390px 1x and 2x', (tester) async {
    final seed = SeedData({
      'alerts': {
        'a-nativity': {
          'titleAr': 'موعد قداس عيد الميلاد المجيد',
          'titleEn': 'Nativity Liturgy Schedule',
          'bodyAr': 'تحتفل الكنيسة بقداس عيد الميلاد المجيد مساء يوم الأربعاء 6 يناير في تمام الساعة السادسة مساءً.',
          'bodyEn': 'Nativity liturgy begins Wednesday 6 January at 6:00 PM.',
          'link': '/mass-schedule',
          'active': true,
          'visible': true,
          'updatedAt': '2026-12-24T16:00:00Z',
        },
      },
    });
    for (final cfg in [_mobile1x, _mobile2x]) {
      await _pumpFramed(
        tester,
        const Scaffold(body: NewsPage()),
        _FrameOptions(cfg: cfg, repo: SeedRepository(seed)),
      );
      await tester.scrollUntilVisible(find.byKey(const Key('newsCard-a-nativity')), 200);
      final titleRect = tester.getRect(find.text('موعد قداس عيد الميلاد المجيد'));
      final waRect = tester.getRect(find.byKey(const ValueKey('newsWhatsappShare-a-nativity')));
      final shareRect = tester.getRect(find.byKey(const ValueKey('newsShare-a-nativity')));
      final learnMoreRect = tester.getRect(find.byKey(const Key('newsLearnMore-a-nativity')));
      final dateText = tester.widget<Text>(find.textContaining('2026').last);
      expect({
        'waBelowTitle': waRect.top > titleRect.bottom,
        'shareBelowTitle': shareRect.top > titleRect.bottom,
        'waTargetOk': waRect.width >= 48 && waRect.height >= 48,
        'shareTargetOk': shareRect.width >= 48 && shareRect.height >= 48,
        'learnMoreTargetOk': learnMoreRect.width >= 48 && learnMoreRect.height >= 48,
        'dateFontSize': dateText.style?.fontSize,
      }, {
        'waBelowTitle': true,
        'shareBelowTitle': true,
        'waTargetOk': true,
        'shareTargetOk': true,
        'learnMoreTargetOk': true,
        'dateFontSize': 13.0,
      });
    }
  });
}

void _registerPhoneRowReflowTests() {
  const mobilePhone = PhoneEntry(
    labelAr: 'مكتب الكنيسة',
    labelEn: 'Church office',
    number: '0122 345 6789',
    isMobile: true,
  );

  testWidgets('PhoneRow stacks full-width LTR number above end-aligned 48dp buttons at 390px 2x', (tester) async {
    await _pumpFramed(
      tester,
      const Scaffold(body: Padding(padding: EdgeInsets.all(16), child: PhoneRow(phone: mobilePhone))),
    );
    final numFinder = find.text(mobilePhone.number);
    final buttons = find.descendant(of: find.byType(PhoneRow), matching: find.byType(IconButton));
    final numRect = tester.getRect(numFinder);
    final callRect = tester.getRect(buttons.at(0));
    final waRect = tester.getRect(buttons.at(1));
    final dir = tester.widget<Directionality>(find.ancestor(of: numFinder, matching: find.byType(Directionality)).first);
    expect({
      'ltrDigits': dir.textDirection == TextDirection.ltr,
      'buttonsBelowNumber': callRect.top >= numRect.bottom && waRect.top >= numRect.bottom,
      'callTargetOk': callRect.width >= 48 && callRect.height >= 48,
      'waTargetOk': waRect.width >= 48 && waRect.height >= 48,
      'gapBetweenButtons': (callRect.left - waRect.right).abs(),
    }, {
      'ltrDigits': true,
      'buttonsBelowNumber': true,
      'callTargetOk': true,
      'waTargetOk': true,
      'gapBetweenButtons': 8.0,
    });
  });

  testWidgets('PhoneRow stays compatible with desktop IntrinsicHeight rows at width >= 900', (tester) async {
    await _pumpFramed(
      tester,
      const Scaffold(
        body: IntrinsicHeight(
          child: Row(children: [
            Expanded(child: PhoneRow(phone: mobilePhone)),
            Expanded(child: PhoneRow(phone: PhoneEntry(labelAr: 'السكرتارية', labelEn: 'Office', number: '03 555 1234', isMobile: false))),
          ]),
        ),
      ),
      const _FrameOptions(cfg: _desktop1x),
    );
    expect(find.byType(PhoneRow), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}

void _registerSearchTileReflowTests() {
  testWidgets('SearchPage result tiles expand snippet maxLines to 2 at 1x and 3 at 2x at 13px', (tester) async {
    for (final cfg in [_mobile1x, _mobile2x]) {
      await _pumpFramed(
        tester,
        const Scaffold(body: SearchPage(initialQuery: 'كورنيش')),
        _FrameOptions(cfg: cfg),
      );
      final snippetFinder = find.byKey(const ValueKey('search-snippet-churchInfo-church-contact'));
      await tester.scrollUntilVisible(
        snippetFinder,
        200,
        scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
      );
      expect(snippetFinder, findsOneWidget);
      final snippetText = tester.widget<Text>(snippetFinder);
      final hitTile = tester.widget<ListTile>(find.byKey(const ValueKey('search-hit-churchInfo-church-contact')));
      final titleText = hitTile.title! as Text;
      final expectedLines = cfg.textScale >= 1.5 ? 3 : 2;
      expect({
        'snippetMaxLines': snippetText.maxLines,
        'snippetFontSize': snippetText.style?.fontSize,
        'snippetHeight': snippetText.style?.height,
        'titleMaxLines': titleText.maxLines,
        'minTileHeight': hitTile.minTileHeight,
      }, {
        'snippetMaxLines': expectedLines,
        'snippetFontSize': 13.0,
        'snippetHeight': 1.35,
        'titleMaxLines': expectedLines,
        'minTileHeight': 48.0,
      });
    }
  });
}

void _registerTopUtilityBarReflowTests() {
  final liveFeatures = FeatureSettings.fromMap({
    'liveEnabled': true,
    'liveUrl': 'https://www.youtube.com/live/abc',
    'liveEndsAt': DateTime.utc(2026, 12, 24, 20),
    'liveBadgeHideOnHome': false,
  });

  testWidgets('TopUtilityBar scales to 2.0x with two-line Coptic date and AppShell aligns SealTab cleanly', (tester) async {
    for (final withLive in [false, true]) {
      await _pumpFramed(
        tester,
        const AppShell(location: '/mass-schedule', child: Text('content')),
        _FrameOptions(features: withLive ? liveFeatures : FeatureSettings.defaults),
      );
      final stripRect = tester.getRect(find.byKey(const Key('copticDateStrip')));
      final dateLinkRect = tester.getRect(find.byKey(const Key('copticDateLink')));
      final sealRect = tester.getRect(find.byKey(const Key('sealTabHome')));
      final dateLabel = tester.widget<Text>(find.byKey(const Key('copticDateLabel')));
      final badgeOk = !withLive ||
          (tester.getSize(find.byKey(const Key('topBarLiveBadge'))).width >= 48 &&
              tester.getSize(find.byKey(const Key('topBarLiveBadge'))).height >= 48);
      expect({
        'maxTextScale': TopUtilityBar.maxTextScale,
        'dateMaxLines': dateLabel.maxLines,
        'stripTallEnough': stripRect.height >= 76,
        'dateTargetOk': dateLinkRect.width >= 48 && dateLinkRect.height >= 48,
        'sealAlignedBelowStrip': (sealRect.top - stripRect.bottom).abs() <= 1.0,
        'badgeOk': badgeOk,
      }, {
        'maxTextScale': 2.0,
        'dateMaxLines': 2,
        'stripTallEnough': true,
        'dateTargetOk': true,
        'sealAlignedBelowStrip': true,
        'badgeOk': true,
      });
    }
  });
}
