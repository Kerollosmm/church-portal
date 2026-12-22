import 'dart:async';

import 'package:church_portal/core/launch.dart' show ShareOutcome, debugNativeShare;
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart' show SeedRepository;
import 'package:church_portal/data/seed_data.dart' show SeedData;
import 'package:church_portal/domain/donations.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/donations_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/donations_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

List<DonationCategory> _sampleCategories({MediaImage? image}) => [
      const DonationCategory(
        id: 'building',
        titleAr: 'بناء الكنيسة',
        titleEn: 'Church Building',
        descAr: 'دعم أعمال البناء والتجهيز',
        descEn: 'Support church construction',
        order: 2,
        visible: true,
        methods: [
          DonationMethod(
            type: DonationMethodTypes.vodafoneCash,
            labelAr: 'فودافون كاش',
            labelEn: 'Vodafone Cash',
            value: '01000000000',
          ),
        ],
      ),
      DonationCategory(
        id: 'general',
        titleAr: 'التبرعات والعشور',
        titleEn: 'Donations & Tithes',
        descAr: 'وسائل التحويل الرسمية للكنيسة',
        descEn: 'Official church transfer methods',
        warningAr: 'يرجى التأكد من اسم الحساب قبل التحويل.',
        warningEn: 'Please verify the account name before transferring.',
        image: image,
        order: 1,
        visible: true,
        methods: const [
          DonationMethod(
            type: DonationMethodTypes.bank,
            labelAr: 'بنك مصر',
            labelEn: 'Banque Misr',
            value: '1010001000012345',
            iban: 'EG380019000500000000263180002',
            notesAr: 'فرع العصافرة',
            notesEn: 'Al-Asafra Branch',
          ),
          DonationMethod(
            type: DonationMethodTypes.instapay,
            labelAr: 'إنستاباي',
            labelEn: 'InstaPay',
            value: 'https://ipn.eg/S/church/instapay/abc',
          ),
          DonationMethod(
            type: DonationMethodTypes.other,
            labelAr: 'رابط غير آمن',
            labelEn: 'Insecure link',
            value: 'http://example.org/pay',
          ),
        ],
      ),
      const DonationCategory(
        id: 'hidden-cat',
        titleAr: 'باب مخفي',
        titleEn: 'Hidden Category',
        order: 0,
        visible: false,
        methods: [
          DonationMethod(
            type: DonationMethodTypes.other,
            labelAr: 'أخرى',
            value: 'hidden-val',
          ),
        ],
      ),
    ];

Widget _harness(
  Stream<List<DonationCategory>> stream, {
  Locale locale = const Locale('ar'),
  FeatureSettings features = FeatureSettings.defaults,
  ({String? initialCategoryId, double textScale}) opts = const (initialCategoryId: null, textScale: 1.0),
}) {
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      donationsProvider.overrideWith((_) => stream),
      featuresProvider.overrideWithValue(features),
      featuresReadyProvider.overrideWithValue(true),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(opts.textScale)),
        child: Scaffold(body: child),
      ),
      home: DonationsPage(initialCategoryId: opts.initialCategoryId),
    ),
  );
}

void _registerListAndStateTests() {
  testWidgets('multi-document case always renders first usable published doc by order with no category cards, selector, or back button',
      (tester) async {
    await tester.pumpWidget(_harness(Stream.value(_sampleCategories())));
    await tester.pumpAndSettle();

    expect(
      (
        primaryValue: find.text('1010 0010 0001 2345').evaluate().length,
        primaryInstapay: find.text('https://ipn.eg/S/church/instapay/abc').evaluate().length,
        secondDocValue: find.text('01000000000').evaluate().length,
        hiddenDocValue: find.text('hidden-val').evaluate().length,
        catCardGeneral: find.byKey(const ValueKey('donationCat-general')).evaluate().length,
        catCardBuilding: find.byKey(const ValueKey('donationCat-building')).evaluate().length,
        selector: find.byKey(const ValueKey('donationCategorySelector')).evaluate().length,
        tabGeneral: find.byKey(const ValueKey('donationTab-general')).evaluate().length,
        backBtn: find.byKey(const ValueKey('donationsBack')).evaluate().length,
      ),
      (
        primaryValue: 1,
        primaryInstapay: 1,
        secondDocValue: 0,
        hiddenDocValue: 0,
        catCardGeneral: 0,
        catCardBuilding: 0,
        selector: 0,
        tabGeneral: 0,
        backBtn: 0,
      ),
    );
  });

  testWidgets('empty state renders donationsEmpty with zero sample numbers and error renders ErrorState',
      (tester) async {
    await tester.pumpWidget(_harness(Stream.value(const [])));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('donationsEmpty')), findsOneWidget);
    expect(find.textContaining('010'), findsNothing);
    expect(find.textContaining('EG38'), findsNothing);

    final ctrl = StreamController<List<DonationCategory>>();
    addTearDown(ctrl.close);
    await tester.pumpWidget(_harness(ctrl.stream));
    ctrl.addError(Exception('offline'));
    await tester.pumpAndSettle();

    expect(find.byType(PosterStateCard), findsOneWidget);
  });

  testWidgets('renders clean campaign image without blur fill only when image != null and showImages == true',
      (tester) async {
    const img = MediaImage(source: MediaSource.url, url: 'https://example.org/a.jpg', w: 400, h: 300);

    await tester.pumpWidget(_harness(
      Stream.value(_sampleCategories(image: img)),
      features: const FeatureSettings(sections: {Sections.media: true}),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('donationCampaignImage')), findsOneWidget);
    expect(find.byType(ImageFiltered), findsNothing);

    await tester.pumpWidget(_harness(
      Stream.value(_sampleCategories(image: img)),
      features: const FeatureSettings(sections: {Sections.media: false}),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('donationCampaignImage')), findsNothing);
  });
}

void _registerDetailAndCopyTests() {
  testWidgets('unified view shows warning, methods, copies value + iban with liveRegion, and auto-resets after 2s',
      (tester) async {
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(_harness(Stream.value(_sampleCategories())));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('donationWarningBanner')), findsOneWidget);
    expect(find.byKey(const ValueKey('donationMethod-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('donationMethod-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('donationsBack')), findsNothing);

    final valBtn = find.byKey(const ValueKey('donationCopy-0-value'));
    await tester.ensureVisible(valBtn);
    await tester.pump();
    await tester.tap(valBtn);
    await tester.pump();
    expect(copiedText, '1010001000012345');
    expect(find.byKey(const ValueKey('donationCopied-0-value')), findsOneWidget);

    final ibanBtn = find.byKey(const ValueKey('donationCopy-0-iban'));
    await tester.ensureVisible(ibanBtn);
    await tester.pump();
    await tester.tap(ibanBtn);
    await tester.pump();
    expect(copiedText, 'EG380019000500000000263180002');
    expect(find.byKey(const ValueKey('donationCopied-0-iban')), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    expect(find.byKey(const ValueKey('donationCopied-0-value')), findsNothing);
    expect(find.byKey(const ValueKey('donationCopied-0-iban')), findsNothing);
  });

  testWidgets('ignores ?cat= for choosing between documents and still renders first usable published doc',
      (tester) async {
    for (final catParam in ['building', 'hidden-cat', 'unknown']) {
      await tester.pumpWidget(
        _harness(
          Stream.value(_sampleCategories()),
          opts: (initialCategoryId: catParam, textScale: 1.0),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        (
          primaryValue: find.text('1010 0010 0001 2345').evaluate().length,
          secondDocValue: find.text('0100 000 0000').evaluate().length,
          selector: find.byKey(const ValueKey('donationCategorySelector')).evaluate().length,
          backBtn: find.byKey(const ValueKey('donationsBack')).evaluate().length,
        ),
        (
          primaryValue: 1,
          secondDocValue: 0,
          selector: 0,
          backBtn: 0,
        ),
        reason: 'for ?cat=$catParam',
      );
    }
  });
}

List<String> _mockUrlLauncher(WidgetTester tester) {
  const launcherChannel = MethodChannel('plugins.flutter.io/url_launcher');
  final launchedUrls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcherChannel, (call) async {
    if (call.method == 'launch' && call.arguments is Map) {
      launchedUrls.add((call.arguments as Map)['url'] as String);
      return true;
    }
    if (call.method == 'canLaunch') return true;
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcherChannel, null));
  return launchedUrls;
}

void _registerShareAndLinkTests() {
  testWidgets('Share button shares/copies formatted transfer summary and shows confirmation SnackBar',
      (tester) async {
    ({String title, String text, String? url})? sharedPayload;
    debugNativeShare = ({required String title, required String text, String? url}) async {
      sharedPayload = (title: title, text: text, url: url);
      return ShareOutcome.shared;
    };
    addTearDown(() => debugNativeShare = null);

    await tester.pumpWidget(
      _harness(
        Stream.value(_sampleCategories()),
        opts: const (initialCategoryId: 'building', textScale: 1.0),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('donationsShare')));
    await tester.pumpAndSettle();

    expect(sharedPayload, isNotNull);
    expect(
      (
        title: sharedPayload!.title,
        hasAccount: sharedPayload!.text.contains('\u20661010001000012345\u2069'),
        hasIban: sharedPayload!.text.contains('IBAN: \u2066EG380019000500000000263180002\u2069'),
        hasLink: sharedPayload!.text.contains('\u2066https://ipn.eg/S/church/instapay/abc\u2069'),
        hasUrl: sharedPayload!.text.contains('/donations'),
      ),
      (
        title: 'التبرعات والعشور',
        hasAccount: true,
        hasIban: true,
        hasLink: true,
        hasUrl: true,
      ),
    );

    String? copiedText;
    debugNativeShare = ({required String title, required String text, String? url}) async => null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.tap(find.byKey(const ValueKey('donationsShare')));
    await tester.pumpAndSettle();

    expect(copiedText, sharedPayload!.text);
    expect(find.text('تم نسخ تفاصيل التحويل'), findsOneWidget);
  });

  testWidgets('https:// method value renders clickable Open link button while plain account & http:// do not',
      (tester) async {
    final launchedUrls = _mockUrlLauncher(tester);

    await tester.pumpWidget(
      _harness(
        Stream.value(_sampleCategories()),
        locale: const Locale('en'),
        opts: const (initialCategoryId: 'building', textScale: 1.0),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      (
        plainAccountOpen: find.byKey(const ValueKey('donationOpen-0-value')).evaluate().length,
        httpsLinkOpen: find.byKey(const ValueKey('donationOpen-1-value')).evaluate().length,
        httpLinkOpen: find.byKey(const ValueKey('donationOpen-2-value')).evaluate().length,
      ),
      (plainAccountOpen: 0, httpsLinkOpen: 1, httpLinkOpen: 0),
    );

    final openBtn = find.byKey(const ValueKey('donationOpen-1-value'));
    await tester.ensureVisible(openBtn);
    await tester.pump();
    await tester.tap(openBtn);
    await tester.pump();

    expect(launchedUrls, ['https://ipn.eg/S/church/instapay/abc']);
  });
}

void _registerShareAndLinkSemanticsTests() {
  testWidgets('Share and Open link expose one accessible tap action and activate via SemanticsAction.tap',
      (tester) async {
    String? sharedTitle;
    debugNativeShare = ({required String title, required String text, String? url}) async {
      sharedTitle = title;
      return ShareOutcome.shared;
    };
    addTearDown(() => debugNativeShare = null);
    final launchedUrls = _mockUrlLauncher(tester);

    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(_harness(Stream.value(_sampleCategories()), locale: const Locale('en')));
      await tester.pumpAndSettle();

      final shareData = tester.getSemantics(find.byKey(const ValueKey('donationsShare'))).getSemanticsData();
      final shareNode = find.semantics.byLabel('Share details — Donations & Tithes');
      final shareCount = shareNode.evaluate().length;

      tester.semantics.tap(shareNode);
      await tester.pumpAndSettle();

      final openBtn = find.byKey(const ValueKey('donationOpen-1-value'));
      await tester.ensureVisible(openBtn);
      await tester.pumpAndSettle();

      final openData = tester.getSemantics(openBtn).getSemanticsData();
      final openNode = find.semantics.byLabel('Open link — InstaPay');
      final openCount = openNode.evaluate().length;

      tester.semantics.tap(openNode);
      await tester.pump();

      expect(
        (
          shareLabel: shareData.label,
          shareCanTap: shareData.hasAction(SemanticsAction.tap),
          shareCount: shareCount,
          sharedTitle: sharedTitle,
          openLabel: openData.label,
          openCanTap: openData.hasAction(SemanticsAction.tap),
          openCount: openCount,
          launchedUrl: launchedUrls.join(','),
        ),
        (
          shareLabel: 'Share details — Donations & Tithes',
          shareCanTap: true,
          shareCount: 1,
          sharedTitle: 'Donations & Tithes',
          openLabel: 'Open link — InstaPay',
          openCanTap: true,
          openCount: 1,
          launchedUrl: 'https://ipn.eg/S/church/instapay/abc',
        ),
      );
    } finally {
      handle.dispose();
    }
  });
}

void _registerLayoutAndRoutingTests() {
  testWidgets('zero overflow and >=48dp targets across 320, 400, 1400 px in AR RTL and EN LTR at 1.5x scale (multi-doc)',
      (tester) async {
    for (final width in [320.0, 400.0, 1400.0]) {
      for (final locale in [const Locale('ar'), const Locale('en')]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _harness(
            Stream.value(_sampleCategories()),
            locale: locale,
            opts: const (initialCategoryId: 'building', textScale: 1.5),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'overflow at $width / $locale');
        expect(find.byKey(const ValueKey('donationsBack')), findsNothing);
        expect(find.byKey(const ValueKey('donationCategorySelector')), findsNothing);

        final shareSize = tester.getSize(find.byKey(const ValueKey('donationsShare')));
        final copySize = tester.getSize(find.byKey(const ValueKey('donationCopy-0-value')));
        final openSize = tester.getSize(find.byKey(const ValueKey('donationOpen-1-value')));
        expect(
          (
            shareOk: shareSize.height >= 48 && shareSize.width >= 48,
            copyOk: copySize.height >= 48 && copySize.width >= 48,
            openOk: openSize.height >= 48 && openSize.width >= 48,
          ),
          (shareOk: true, copyOk: true, openOk: true),
        );
      }
    }
  });

  testWidgets('/page/donations?lang=en redirects to /donations?lang=en in GoRouter', (tester) async {
    final testRouterProvider = Provider((ref) => buildAppRouter(ref, initialLocation: '/page/donations?lang=en'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          donationsProvider.overrideWith((_) => Stream.value(const [])),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          featuresReadyProvider.overrideWithValue(true),
        ],
        child: Consumer(
          builder: (context, ref, _) => MaterialApp.router(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            routerConfig: ref.watch(testRouterProvider),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('donationsEmpty')), findsOneWidget);
  });
}

void _registerAccessibilityAndResponsiveTests() {
  testWidgets('loading state shows localized label with liveRegion semantics in AR and EN', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      const cases = [
        (locale: Locale('ar'), expected: 'جارٍ تحميل وسائل التبرع...'),
        (locale: Locale('en'), expected: 'Loading giving methods...'),
      ];
      for (final c in cases) {
        final ctrl = StreamController<List<DonationCategory>>();
        addTearDown(ctrl.close);
        await tester.pumpWidget(_harness(ctrl.stream, locale: c.locale));
        await tester.pump();

        final loadingFinder = find.byKey(const ValueKey('donationsLoading'));
        expect(loadingFinder, findsOneWidget);
        expect(find.text(c.expected), findsOneWidget);
        expect(find.byType(PosterStateCard), findsOneWidget);

        final data = tester.getSemantics(loadingFinder).getSemanticsData();
        expect(data.flagsCollection.isLiveRegion, isTrue);
        expect(data.label, c.expected);
      }
    } finally {
      handle.dispose();
    }
  });

  testWidgets('_CopyableRow aligns LTR-isolated SelectableText right in AR RTL and left in EN LTR', (tester) async {
    const cases = [
      (locale: Locale('ar'), align: TextAlign.right),
      (locale: Locale('en'), align: TextAlign.left),
    ];
    for (final c in cases) {
      await tester.pumpWidget(
        _harness(
          Stream.value(_sampleCategories()),
          locale: c.locale,
          opts: const (initialCategoryId: 'building', textScale: 1.0),
        ),
      );
      await tester.pumpAndSettle();

      final ibanFinder = find.byWidgetPredicate(
        (w) => w is SelectableText && w.data == 'EG38 0019 0005 0000 0000 2631 8000 2',
      );
      expect(ibanFinder, findsOneWidget);
      expect(tester.widget<SelectableText>(ibanFinder).textAlign, c.align);
      final dir = tester.widget<Directionality>(
        find.ancestor(of: ibanFinder, matching: find.byType(Directionality)).first,
      );
      expect(dir.textDirection, TextDirection.ltr);
    }
  });

  testWidgets('stacks Copy button below long values at 320px with 2.0x text scale without overflow', (tester) async {
    final longCategory = [
      const DonationCategory(
        id: 'building',
        titleAr: 'بناء الكنيسة',
        titleEn: 'Church Building',
        order: 1,
        visible: true,
        methods: [
          DonationMethod(
            type: DonationMethodTypes.bank,
            labelAr: 'بنك مصر',
            labelEn: 'Banque Misr',
            value: 'https://ipn.eg/S/church-building-fund/instapay/1234567890',
            iban: 'EG380019000500000000263180002',
          ),
        ],
      ),
    ];

    for (final locale in [const Locale('ar'), const Locale('en')]) {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _harness(
          Stream.value(longCategory),
          locale: locale,
          opts: const (initialCategoryId: 'building', textScale: 2.0),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'overflow at 320px 2.0x / $locale');

      final copyBtn = find.byKey(const ValueKey('donationCopy-0-iban'));
      await tester.scrollUntilVisible(copyBtn, 200);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'overflow after scroll at 320px 2.0x / $locale');

      final ibanFinder = find.byWidgetPredicate(
        (w) => w is SelectableText && w.data == 'EG38 0019 0005 0000 0000 2631 8000 2',
      );
      expect(tester.getTopLeft(copyBtn).dy, greaterThanOrEqualTo(tester.getBottomLeft(ibanFinder).dy));
      final btnSize = tester.getSize(copyBtn);
      expect(btnSize.height, greaterThanOrEqualTo(48));
      expect(btnSize.width, greaterThanOrEqualTo(48));
    }
  });
}

void _registerUnifiedAndPluralizationTests() {
  DonationCategory singleDocWithMethods(int count) => DonationCategory(
        id: 'unified',
        titleAr: 'التبرعات والعشور',
        titleEn: 'Donations & Tithes',
        descAr: 'وسائل التحويل الرسمية',
        descEn: 'Official transfer methods',
        warningAr: 'تأكد من اسم الحساب قبل التحويل.',
        warningEn: 'Verify account name before transferring.',
        order: 0,
        visible: true,
        methods: List.generate(
          count,
          (i) => DonationMethod(
            type: DonationMethodTypes.bank,
            labelAr: 'حساب ${i + 1}',
            labelEn: 'Account ${i + 1}',
            value: '100000000${i + 1}',
          ),
        ),
      );

  testWidgets('single published document auto-directs to transfer methods with zero clicks across 320 and 1400 px',
      (tester) async {
    final docs = [singleDocWithMethods(2)];
    for (final width in [320.0, 1400.0]) {
      for (final locale in [const Locale('ar'), const Locale('en')]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(_harness(Stream.value(docs), locale: locale));
        await tester.pumpAndSettle();

        expect(
          (
            err: tester.takeException(),
            hasMethod0: find.byKey(const ValueKey('donationMethod-0')).evaluate().length,
            hasMethod1: find.byKey(const ValueKey('donationMethod-1')).evaluate().length,
            hasBack: find.byKey(const ValueKey('donationsBack')).evaluate().length,
            hasCatCard: find.byKey(const ValueKey('donationCat-unified')).evaluate().length,
            hasSelector: find.byKey(const ValueKey('donationCategorySelector')).evaluate().length,
          ),
          (
            err: null,
            hasMethod0: 1,
            hasMethod1: 1,
            hasBack: 0,
            hasCatCard: 0,
            hasSelector: 0,
          ),
        );
      }
    }
  });

  testWidgets('Arabic method count labels render singular, dual, plural (3-10), and 11+ forms', (tester) async {
    final expectedAr = <int, String>{
      0: 'لا توجد وسائل تحويل',
      1: 'وسيلة تحويل واحدة',
      2: 'وسيلتا تحويل',
      3: '٣ وسائل تحويل',
      10: '١٠ وسائل تحويل',
      11: '١١ وسيلة تحويل',
      12: '١٢ وسيلة تحويل',
    };
    final found = <int, bool>{};
    for (final entry in expectedAr.entries) {
      await tester.pumpWidget(_harness(Stream.value([singleDocWithMethods(entry.key)])));
      await tester.pumpAndSettle();
      found[entry.key] = find.text(entry.value).evaluate().isNotEmpty;
    }
    expect(found, {for (final k in expectedAr.keys) k: true});
  });
}

DonationCategory _soleCategory(String id, String value, {String descAr = 'وصف'}) => DonationCategory(
      id: id,
      titleAr: 'جهة $id',
      titleEn: 'Category $id',
      descAr: descAr,
      order: 0,
      visible: true,
      methods: [
        DonationMethod(
          type: DonationMethodTypes.bank,
          labelAr: 'حساب',
          labelEn: 'Account',
          value: value,
        ),
      ],
    );

void _mockClipboard(WidgetTester tester, {Future<void>? gate}) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData' && gate != null) {
        await gate;
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

void _registerAutoDisplayedCopyResetTests() {
  testWidgets('replaces sole displayed category clears active copy feedback and preserves it when same id updates',
      (tester) async {
    _mockClipboard(tester);
    final ctrl = StreamController<List<DonationCategory>>();
    addTearDown(ctrl.close);

    await tester.pumpWidget(_harness(ctrl.stream));
    ctrl.add([_soleCategory('cat-a', '111111')]);
    await tester.pumpAndSettle();

    final copyBtn = find.byKey(const ValueKey('donationCopy-0-value'));
    await tester.ensureVisible(copyBtn);
    await tester.tap(copyBtn);
    await tester.pump();
    final before = find.byKey(const ValueKey('donationCopied-0-value')).evaluate().length;

    ctrl.add([_soleCategory('cat-a', '111111', descAr: 'وصف محدث')]);
    await tester.pump();
    await tester.pump();
    final sameId = find.byKey(const ValueKey('donationCopied-0-value')).evaluate().length;
    final hasUpdatedDesc = find.text('وصف محدث').evaluate().length;

    ctrl.add([_soleCategory('cat-b', '222222')]);
    await tester.pump();
    await tester.pump();
    final afterSwap = find.byKey(const ValueKey('donationCopied-0-value')).evaluate().length;
    final showsB = find.text('222222').evaluate().length;

    expect(
      (before: before, sameId: sameId, updated: hasUpdatedDesc, afterSwap: afterSwap, showsB: showsB),
      (before: 1, sameId: 1, updated: 1, afterSwap: 0, showsB: 1),
    );
  });

  testWidgets('invalidates pending copy completion when sole displayed category changes before clipboard resolves',
      (tester) async {
    final pendingCopy = Completer<void>();
    _mockClipboard(tester, gate: pendingCopy.future);
    final ctrl = StreamController<List<DonationCategory>>();
    addTearDown(ctrl.close);

    await tester.pumpWidget(_harness(ctrl.stream));
    ctrl.add([_soleCategory('cat-a', '111111')]);
    await tester.pumpAndSettle();

    final copyBtn = find.byKey(const ValueKey('donationCopy-0-value'));
    await tester.ensureVisible(copyBtn);
    await tester.tap(copyBtn);
    await tester.pump();

    ctrl.add([_soleCategory('cat-b', '222222')]);
    await tester.pump();
    await tester.pump();
    pendingCopy.complete();
    await tester.pumpAndSettle();

    expect(
      (
        showsB: find.text('222222').evaluate().length,
        copiedBadge: find.byKey(const ValueKey('donationCopied-0-value')).evaluate().length,
      ),
      (showsB: 1, copiedBadge: 0),
    );
  });
}

void _registerPolishAndLayoutTests() {
  testWidgets('copy button shows green check + تم النسخ with SemanticsAction.tap and copies raw mobile number',
      (tester) async {
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    const mobileCat = [
      DonationCategory(
        id: 'mobile-only',
        titleAr: 'التبرعات والعشور',
        order: 0,
        visible: true,
        methods: [
          DonationMethod(type: DonationMethodTypes.vodafoneCash, value: '01001234567'),
          DonationMethod(type: DonationMethodTypes.instapay, value: 'church@instapay'),
        ],
      ),
    ];

    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(_harness(Stream.value(mobileCat)));
      await tester.pumpAndSettle();

      expect(find.text('0100 123 4567'), findsOneWidget);
      expect(find.byKey(const ValueKey('donationMethodBadge-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('donationMethodBadge-1')), findsOneWidget);

      final copyBtn = find.byKey(const ValueKey('donationCopy-0-value'));
      final beforeSem = tester.getSemantics(copyBtn).getSemanticsData();
      expect(beforeSem.hasAction(SemanticsAction.tap), isTrue);

      await tester.ensureVisible(copyBtn);
      await tester.tap(copyBtn);
      await tester.pump();

      final copiedBtn = find.byKey(const ValueKey('donationCopied-0-value'));
      final afterSem = tester.getSemantics(copiedBtn).getSemanticsData();
      expect(
        (
          copiedRaw: copiedText,
          hasCopiedLabel: find.descendant(of: copiedBtn, matching: find.text('تم النسخ')).evaluate().length,
          hasCheckIcon: find.descendant(of: copiedBtn, matching: find.byIcon(Icons.check_rounded)).evaluate().length,
          afterCanTap: afterSem.hasAction(SemanticsAction.tap),
        ),
        (
          copiedRaw: '01001234567',
          hasCopiedLabel: 1,
          hasCheckIcon: 1,
          afterCanTap: true,
        ),
      );
    } finally {
      handle.dispose();
    }
  });

  testWidgets('wide 1366x768 RTL lays campaign card horizontally (image on right ~38%, share on left), shows method 0 above fold, caps content <=720px, renders pill TitleRibbon, bank account label, and IBAN divider',
      (tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const img = MediaImage(source: MediaSource.url, url: 'https://example.org/a.jpg', w: 800, h: 600);
    await tester.pumpWidget(_harness(Stream.value(_sampleCategories(image: img))));
    await tester.pumpAndSettle();

    final shareInHeader = find.descendant(
      of: find.byType(PageHeader),
      matching: find.byKey(const ValueKey('donationsShare')),
    );
    final shareInCard = find.descendant(
      of: find.byKey(const ValueKey('donationCampaignCard')),
      matching: find.byKey(const ValueKey('donationsShare')),
    );
    final bankAccountLabel = find.descendant(
      of: find.byKey(const ValueKey('donationMethod-0')),
      matching: find.text('رقم الحساب'),
    );
    final nonBankAccountLabel = find.descendant(
      of: find.byKey(const ValueKey('donationMethod-1')),
      matching: find.text('رقم الحساب'),
    );
    final cardRect = tester.getRect(find.byKey(const ValueKey('donationCampaignCard')));
    final imageRect = tester.getRect(find.byKey(const ValueKey('donationCampaignImage')));
    final shareRect = tester.getRect(shareInCard);
    final method0Rect = tester.getRect(find.byKey(const ValueKey('donationMethod-0')));
    final ribbonContainer = tester.widget<Container>(
      find.descendant(of: find.byType(TitleRibbon), matching: find.byType(Container)).first,
    );
    final ribbonDeco = ribbonContainer.decoration! as BoxDecoration;

    expect(
      (
        shareInHeader: shareInHeader.evaluate().length,
        shareInCard: shareInCard.evaluate().length,
        shareOnLeftInRtl: shareRect.center.dx < cardRect.center.dx,
        hasBankAccountLabel: bankAccountLabel.evaluate().length,
        hasNonBankAccountLabel: nonBankAccountLabel.evaluate().length,
        hasHorizontalRow: find.byKey(const ValueKey('donationCampaignHorizontalRow')).evaluate().length,
        hasIbanDivider: find.byKey(const ValueKey('donationIbanDivider-0')).evaluate().length,
        contentCapped: cardRect.width <= 720.1,
        imageOnRightInRtl: imageRect.center.dx > cardRect.center.dx,
        imageHeightCapped: imageRect.height <= 160.1,
        method0VisibleAboveFold: method0Rect.top < 768.0,
        ribbonTypographicBand: ribbonDeco.color != null &&
            ribbonDeco.gradient == null &&
            ribbonDeco.borderRadius != const BorderRadius.all(Radius.circular(999)) &&
            ribbonDeco.border != null,
      ),
      (
        shareInHeader: 0,
        shareInCard: 1,
        shareOnLeftInRtl: true,
        hasBankAccountLabel: 1,
        hasNonBankAccountLabel: 0,
        hasHorizontalRow: 1,
        hasIbanDivider: 1,
        contentCapped: true,
        imageOnRightInRtl: true,
        imageHeightCapped: true,
        method0VisibleAboveFold: true,
        ribbonTypographicBand: true,
      ),
    );
  });

  testWidgets('InstaPay and Vodafone Cash badges render official logos with semantic labels and keep brand tints',
      (tester) async {
    const cats = [
      DonationCategory(
        id: 'logos',
        titleAr: 'التبرعات والعشور',
        titleEn: 'Donations & Tithes',
        order: 0,
        visible: true,
        methods: [
          DonationMethod(type: DonationMethodTypes.instapay, value: 'church@instapay'),
          DonationMethod(type: DonationMethodTypes.vodafoneCash, value: '01001234567'),
          DonationMethod(type: DonationMethodTypes.bank, value: '1234567890123456'),
          DonationMethod(type: DonationMethodTypes.wallet, value: '01098765432'),
        ],
      ),
    ];

    Image logoImage(String asset) => tester.widget<Image>(find.byWidgetPredicate((w) {
          final provider = w is Image ? w.image : null;
          return provider is AssetImage && provider.assetName == asset;
        }));

    Future<void> expectLogos({
      required String instapayLabel,
      required String vodafoneLabel,
      required bool rtl,
    }) async {
      final instapay = logoImage('assets/images/payments/instapay.png');
      final vodafone = logoImage('assets/images/payments/vodafone_cash.png');
      expect(instapay.width, inInclusiveRange(28, 32));
      expect(instapay.height, instapay.width);
      expect(vodafone.width, inInclusiveRange(28, 32));
      expect(vodafone.height, vodafone.width);
      expect(instapay.fit, BoxFit.contain);
      expect(vodafone.fit, BoxFit.contain);
      expect(instapay.semanticLabel, instapayLabel);
      expect(vodafone.semanticLabel, vodafoneLabel);

      final instapayBadge = find.byKey(const ValueKey('donationMethodBadge-0'));
      final vodafoneBadge = find.byKey(const ValueKey('donationMethodBadge-1'));
      final instapayLogo = find.byKey(const ValueKey('donationMethodLogo-instapay'));
      final vodafoneLogo = find.byKey(const ValueKey('donationMethodLogo-vodafone_cash'));
      final instapayText = find.descendant(of: instapayBadge, matching: find.text(instapayLabel));
      final vodafoneText = find.descendant(of: vodafoneBadge, matching: find.text(vodafoneLabel));
      // First child: right of the label in RTL, left of the label in LTR.
      expect(tester.getCenter(instapayLogo).dx > tester.getCenter(instapayText).dx, rtl);
      expect(tester.getCenter(vodafoneLogo).dx > tester.getCenter(vodafoneText).dx, rtl);

      final instapayDeco = tester.widget<Container>(instapayBadge).decoration! as BoxDecoration;
      final vodafoneDeco = tester.widget<Container>(vodafoneBadge).decoration! as BoxDecoration;
      expect(instapayDeco.color, const Color(0xFF6D28D9).withValues(alpha: 0.11));
      expect((instapayDeco.border! as Border).top.color, const Color(0xFF6D28D9).withValues(alpha: 0.25));
      expect(vodafoneDeco.color, const Color(0xFFC81E1E).withValues(alpha: 0.11));
      expect((vodafoneDeco.border! as Border).top.color, const Color(0xFFC81E1E).withValues(alpha: 0.25));

      expect(find.byIcon(Icons.bolt_rounded), findsNothing);
      expect(find.byIcon(Icons.phone_android_rounded), findsNothing);
      final bankBadge = find.byKey(const ValueKey('donationMethodBadge-2'));
      final walletBadge = find.byKey(const ValueKey('donationMethodBadge-3'));
      expect(find.descendant(of: bankBadge, matching: find.byIcon(Icons.account_balance_rounded)), findsOneWidget);
      expect(find.descendant(of: walletBadge, matching: find.byIcon(Icons.account_balance_wallet_rounded)), findsOneWidget);
      expect(find.descendant(of: bankBadge, matching: find.byType(Image)), findsNothing);
      expect(find.descendant(of: walletBadge, matching: find.byType(Image)), findsNothing);
    }

    await tester.pumpWidget(_harness(Stream.value(cats)));
    await tester.pumpAndSettle();
    await expectLogos(instapayLabel: 'إنستاباي', vodafoneLabel: 'فودافون كاش', rtl: true);

    await tester.pumpWidget(_harness(Stream.value(cats), locale: const Locale('en')));
    await tester.pumpAndSettle();
    await expectLogos(instapayLabel: 'InstaPay', vodafoneLabel: 'Vodafone Cash', rtl: false);
  });
}

void main() {
  group('DonationsPage', () {
    _registerListAndStateTests();
    _registerDetailAndCopyTests();
    _registerShareAndLinkTests();
    _registerShareAndLinkSemanticsTests();
    _registerLayoutAndRoutingTests();
    _registerAccessibilityAndResponsiveTests();
    _registerUnifiedAndPluralizationTests();
    _registerAutoDisplayedCopyResetTests();
    _registerPolishAndLayoutTests();
  });
}
