import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart' show SeedRepository;
import 'package:church_portal/data/seed_data.dart' show SeedData;
import 'package:church_portal/domain/donations.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/donations_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/styled_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

List<DonationCategory> _sampleCategories({MediaImage? image}) => [
      DonationCategory(
        id: 'building',
        titleAr: 'بناء الكنيسة',
        titleEn: 'Church Building',
        descAr: 'دعم أعمال البناء والتجهيز',
        descEn: 'Support church construction',
        warningAr: 'يرجى التأكد من اسم الحساب قبل التحويل.',
        warningEn: 'Please verify the account name before transferring.',
        image: image,
        order: 2,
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
            value: 'church@instapay',
          ),
        ],
      ),
      const DonationCategory(
        id: 'general',
        titleAr: 'تبرعات عامة للكنيسة',
        titleEn: 'General Church Donations',
        descAr: 'احتياجات الكنيسة والخدمة',
        descEn: 'General parish needs',
        order: 1,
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
  testWidgets('renders published categories in order and hides hidden ones', (tester) async {
    await tester.pumpWidget(_harness(Stream.value(_sampleCategories())));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('donationCat-general')), findsOneWidget);
    expect(find.byKey(const ValueKey('donationCat-building')), findsOneWidget);
    expect(find.byKey(const ValueKey('donationCat-hidden-cat')), findsNothing);

    final generalTop = tester.getTopLeft(find.byKey(const ValueKey('donationCat-general'))).dy;
    final buildingTop = tester.getTopLeft(find.byKey(const ValueKey('donationCat-building'))).dy;
    expect(generalTop, lessThanOrEqualTo(buildingTop));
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

    expect(find.byType(ErrorState), findsOneWidget);
  });

  testWidgets('renders FittedCover only when image != null and showImages == true', (tester) async {
    const img = MediaImage(source: MediaSource.url, url: 'https://example.org/a.jpg', w: 400, h: 300);

    await tester.pumpWidget(_harness(
      Stream.value(_sampleCategories(image: img)),
      features: const FeatureSettings(sections: {Sections.media: true}),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(FittedCover), findsOneWidget);

    await tester.pumpWidget(_harness(
      Stream.value(_sampleCategories(image: img)),
      features: const FeatureSettings(sections: {Sections.media: false}),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(FittedCover), findsNothing);
  });
}

void _registerDetailAndCopyTests() {
  testWidgets('detail view shows warning, methods, copies value + iban with liveRegion, and auto-resets after 2s',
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

    await tester.tap(find.byKey(const ValueKey('donationCat-building')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('donationWarningBanner')), findsOneWidget);
    expect(find.byKey(const ValueKey('donationMethod-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('donationMethod-1')), findsOneWidget);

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

    final backBtn = find.byKey(const ValueKey('donationsBack'));
    await tester.ensureVisible(backBtn);
    await tester.pump();
    await tester.tap(backBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('donationCat-general')), findsOneWidget);
  });

  testWidgets('unknown or hidden ?cat= falls back to categories view', (tester) async {
    await tester.pumpWidget(
      _harness(
        Stream.value(_sampleCategories()),
        opts: const (initialCategoryId: 'hidden-cat', textScale: 1.0),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('donationCat-general')), findsOneWidget);
    expect(find.byKey(const ValueKey('donationsBack')), findsNothing);
  });
}

void _registerLayoutAndRoutingTests() {
  testWidgets('zero overflow and >=48dp targets across 320, 400, 1400 px in AR RTL and EN LTR at 1.5x scale',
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

        final backSize = tester.getSize(find.byKey(const ValueKey('donationsBack')));
        expect(backSize.height, greaterThanOrEqualTo(48));
        final copySize = tester.getSize(find.byKey(const ValueKey('donationCopy-0-value')));
        expect(copySize.height, greaterThanOrEqualTo(48));
        expect(copySize.width, greaterThanOrEqualTo(48));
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

  testWidgets('RTL category card chevron uses matchTextDirection icon without double-mirroring and inline selector switches docs',
      (tester) async {
    await tester.pumpWidget(_harness(Stream.value(_sampleCategories())));
    await tester.pumpAndSettle();

    expect(
      (
        rightChevrons: find.byIcon(Icons.chevron_right_rounded).evaluate().length,
        leftChevrons: find.byIcon(Icons.chevron_left_rounded).evaluate().length,
      ),
      (rightChevrons: 2, leftChevrons: 0),
    );

    await tester.tap(find.byKey(const ValueKey('donationCat-building')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('donationCategorySelector')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('donationTab-general')));
    await tester.pumpAndSettle();

    expect(
      (
        vodafoneValue: find.text('01000000000').evaluate().length,
        buildingValue: find.text('1010001000012345').evaluate().length,
      ),
      (vodafoneValue: 1, buildingValue: 0),
    );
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

void main() {
  group('DonationsPage', () {
    _registerListAndStateTests();
    _registerDetailAndCopyTests();
    _registerLayoutAndRoutingTests();
    _registerUnifiedAndPluralizationTests();
    _registerAutoDisplayedCopyResetTests();
  });
}
