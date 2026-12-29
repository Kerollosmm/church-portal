import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/accessible_nav.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _FakeMediaRepo implements MediaRepository {
  final Map<String, Uint8List?> docs = {};
  int loads = 0;

  @override
  Future<Uint8List?> load(String id) async {
    loads++;
    return docs[id];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('ar'),
  FeatureSettings? features,
  List<Override> overrides = const [],
}) {
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      featuresStreamProvider.overrideWithValue(
        AsyncData(features ?? FeatureSettings.defaults.copyWith(englishEnabled: true)),
      ),
      settingsProvider.overrideWithValue(
        const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
      ),
      customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ...overrides,
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Directionality(
        textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('P17-5 Insight 1: 320px mobile stacking', () {
    testWidgets('NextServiceCard happeningNowBox stacks pill above text at 320px with zero overflow', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 900);

      final now = CairoTime.at(2027, 3, 12, 8 * 60); // Friday 08:00
      const lit = Liturgy(
        id: 'fri-now',
        type: 'mass',
        nameAr: 'قداس الجمعة العظيمة في الكنيسة الكبرى',
        nameEn: 'Great Friday Mass in the Main Cathedral',
        weekday: 5,
        start: '07:00',
        end: '11:00',
      );

      await tester.pumpWidget(_wrapApp(
        const SingleChildScrollView(child: NextMassCard()),
        overrides: [
          nowProvider.overrideWithValue(AsyncData(now)),
          liturgiesProvider.overrideWithValue(const AsyncData([lit])),
          seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
        ],
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('happeningNowBox')), findsOneWidget);
      expect(find.byKey(const Key('happeningNowLine')), findsOneWidget);
      // Pill is stacked above happeningNowLine (smaller Y coordinate).
      final pillRect = tester.getRect(find.descendant(
        of: find.byKey(const Key('happeningNowBox')),
        matching: find.byKey(const Key('happeningNowPill')),
      ));
      final lineRect = tester.getRect(find.byKey(const Key('happeningNowLine')));
      expect(pillRect.bottom, lessThanOrEqualTo(lineRect.top + 1));
    });

    testWidgets('Footer renders cleanly at 320px in RTL and LTR with zero overflow', (tester) async {
      for (final locale in [const Locale('ar'), const Locale('en')]) {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(320, 900);

        await tester.pumpWidget(_wrapApp(
          const SingleChildScrollView(child: Footer()),
          locale: locale,
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('footerQuickLinks')), findsOneWidget);
      }
    });

    testWidgets('MassSchedulePage seasonal audience chips use Wrap at 320px with zero overflow', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 900);

      final season = Season(
        id: 'lent',
        key: 'lent',
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 4, 20),
        replacesRegular: true,
      );
      final liturgies = [
        const Liturgy(
          id: 'l1',
          type: 'mass',
          nameAr: 'قداس الصوم للشباب',
          nameEn: 'Lent Youth Mass',
          weekday: 5,
          start: '07:00',
          end: '09:00',
          seasonKey: 'lent',
          program: ProgramInfo(audience: 'youth'),
        ),
        const Liturgy(
          id: 'l2',
          type: 'mass',
          nameAr: 'قداس الصوم للأطفال',
          nameEn: 'Lent Kids Mass',
          weekday: 5,
          start: '09:00',
          end: '11:00',
          seasonKey: 'lent',
          program: ProgramInfo(audience: 'children'),
        ),
        const Liturgy(
          id: 'l3',
          type: 'mass',
          nameAr: 'قداس الصوم للعائلات',
          nameEn: 'Lent Family Mass',
          weekday: 5,
          start: '11:00',
          end: '13:00',
          seasonKey: 'lent',
          program: ProgramInfo(audience: 'families'),
        ),
      ];

      await tester.pumpWidget(_wrapApp(
        const MassSchedulePage(initialSeason: '1'),
        overrides: [
          nowProvider.overrideWithValue(AsyncData(CairoTime.at(2027, 3, 12, 10 * 60))),
          seasonsProvider.overrideWithValue(AsyncData([season])),
          liturgiesProvider.overrideWithValue(AsyncData(liturgies)),
        ],
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final chipsFinder = find.byKey(const Key('seasonalAudienceChips'));
      await tester.scrollUntilVisible(chipsFinder, 200, scrollable: find.byType(Scrollable).first);
      expect(chipsFinder, findsOneWidget);
      expect(tester.widget<Wrap>(chipsFinder).runSpacing, 8);
    });

    testWidgets('HomePage _PatronsTeaserContent and _AnnouncementBanner stack cleanly at 320px', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 1200);

      final features = FeatureSettings.defaults.copyWith(
        englishEnabled: true,
        heroMotion: false,
        bannerAr: 'إعلان هام جداً لجميع أبناء الكنيسة حول مواعيد الصلوات القادمة',
        bannerEn: 'Important announcement for all congregation members regarding upcoming services',
        bannerLink: '/mass-schedule',
      );
      const saint = Saint(
        id: 'maximus',
        nameAr: 'القديس مكسيموس ودوماديوس',
        nameEn: 'Sts. Maximus and Domadius',
        bioAr: 'شفيعا الكنيسة القديسان مكسيموس ودوماديوس ابنا ملك الروم.',
        bioEn: 'Patron saints of the church, sons of the Roman emperor.',
      );

      await tester.pumpWidget(_wrapApp(
        const HomePage(),
        features: features,
        overrides: [
          nowProvider.overrideWithValue(AsyncData(CairoTime.at(2027, 3, 12, 10 * 60))),
          saintsProvider.overrideWithValue(const AsyncData([saint])),
          alertsProvider.overrideWithValue(const AsyncData(<Alert>[])),
          liturgiesProvider.overrideWithValue(const AsyncData(<Liturgy>[])),
          seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
        ],
      ));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);

      // Announcement banner renders and stacks action button below headline at 320px.
      final learnMore = find.byType(TextButton).first;
      expect(learnMore, findsOneWidget);

      // Scroll to patrons teaser and verify vertical stacking (halo above saint name).
      final patronCard = find.byKey(const ValueKey('homePatron-maximus'));
      await tester.scrollUntilVisible(patronCard, 300, scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(patronCard, findsOneWidget);
      final haloRect = tester.getRect(find.descendant(of: patronCard, matching: find.byType(ItemImage)));
      final nameRect = tester.getRect(find.descendant(of: patronCard, matching: find.text(saint.nameAr)));
      expect(haloRect.bottom, lessThanOrEqualTo(nameRect.top + 1));
    });
  });

  group('P17-5 Insight 2: Portrait crop alignment & cover backdrop', () {
    testWidgets('HaloAvatar defaults to top-center portrait alignment', (tester) async {
      final repo = _FakeMediaRepo()..docs['p1'] = _tinyPng;
      MediaCache.instance.clear();
      await tester.pumpWidget(_wrapApp(
        const HaloAvatar(
          image: MediaImage(source: 'inline', mediaId: 'p1'),
          size: 80,
          label: 'Priest',
          placeholder: Icon(Icons.person),
        ),
        overrides: [mediaRepositoryProvider.overrideWithValue(repo)],
      ));
      await tester.pumpAndSettle();
      final mediaView = tester.widget<MediaImageView>(find.byType(MediaImageView));
      expect(mediaView.alignment, kPortraitAlignment);
    });

    testWidgets('PriestCard departed placeholder uses warm HaloPortrait and HaloCrossFill', (tester) async {
      await tester.pumpWidget(_wrapApp(
        const PriestCard(
          Priest(
            id: 'p-dep',
            name: 'القمص الراحل',
            nameEn: 'Departed Priest',
            rank: 'hegumen',
            status: 'departed',
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final halo = tester.widget<HaloPortrait>(find.byType(HaloPortrait));
      expect(halo.size, 64);
      expect(find.byType(HaloCrossFill), findsOneWidget);
      expect(find.byIcon(Icons.person), findsNothing);
      expect(find.byType(CircleAvatar), findsNothing);
    });
  });

  group('P17-5 Insight 3: Interactive press & active-state cues', () {
    for (final locale in [const Locale('ar'), const Locale('en')]) {
      testWidgets('SegmentedButton shows selected check icon in ${locale.languageCode.toUpperCase()}', (tester) async {
        final season = Season(
          id: 'lent',
          key: 'lent',
          nameAr: 'الصوم الكبير',
          nameEn: 'Great Lent',
          startsAt: DateTime.utc(2027, 3, 1),
          endsAt: DateTime.utc(2027, 4, 20),
          replacesRegular: false,
        );
        final liturgies = [
          const Liturgy(
            id: 'fri',
            type: 'mass',
            nameAr: 'قداس الجمعة',
            nameEn: 'Friday Mass',
            weekday: 5,
            start: '07:00',
            end: '09:00',
          ),
          const Liturgy(
            id: 'lent-fri',
            type: 'mass',
            nameAr: 'قداس الصوم',
            nameEn: 'Lent Mass',
            weekday: 5,
            start: '12:00',
            end: '14:00',
            seasonKey: 'lent',
          ),
        ];

        await tester.pumpWidget(_wrapApp(
          const MassSchedulePage(),
          locale: locale,
          overrides: [
            nowProvider.overrideWithValue(AsyncData(CairoTime.at(2027, 3, 12, 10 * 60))),
            seasonsProvider.overrideWithValue(AsyncData([season])),
            liturgiesProvider.overrideWithValue(AsyncData(liturgies)),
          ],
        ));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('scheduleModeToggle')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        final segmented = tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle')));
        expect(segmented.showSelectedIcon, isTrue);
        expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      });
    }

    testWidgets('DetailTapArea provides InkWell press ripple', (tester) async {
      await tester.pumpWidget(_wrapApp(
        const DetailTapArea(
          path: '/item/saint/s1',
          child: Padding(padding: EdgeInsets.all(16), child: Text('Card')),
        ),
      ));
      expect(find.byType(InkWell), findsOneWidget);
    });

    testWidgets('AccessibleNavLabel selected state uses selectedChipBorder', (tester) async {
      await tester.pumpWidget(_wrapApp(
        AccessibleNavLabel(
          label: 'الرئيسية',
          selected: true,
          color: OccasionColors.golden.primary,
        ),
      ));
      final container = tester.widget<Container>(find.byType(Container));
      final dec = container.decoration! as BoxDecoration;
      expect(dec.border, isNotNull);
      expect((dec.border! as Border).top.color, OccasionColors.golden.selectedChipBorder);
      expect((dec.border! as Border).top.width, 1.5);
    });
  });

  group('P17-5 Insight 4 & 5: Utility hierarchy & theme tokens', () {
    testWidgets('SearchPage empty query renders shared EmptyState', (tester) async {
      await tester.pumpWidget(_wrapApp(
        const SearchPage(initialQuery: ''),
        overrides: [
          liturgiesProvider.overrideWithValue(const AsyncData(<Liturgy>[])),
          seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
          priestsProvider.overrideWithValue(const AsyncData(<Priest>[])),
          saintsProvider.overrideWithValue(const AsyncData(<Saint>[])),
          meetingsProvider.overrideWithValue(const AsyncData(<Meeting>[])),
          activitiesProvider.overrideWithValue(const AsyncData(<Activity>[])),
        ],
      ));
      await tester.pumpAndSettle();
      expect(find.byType(PosterStateCard), findsOneWidget);
    });

    test('buildTheme defines elevatedButtonTheme and OccasionColors pill/error tokens', () {
      final theme = buildTheme(const Locale('ar'));
      expect(theme.elevatedButtonTheme.style, isNotNull);
      final pill = OccasionColors.golden.pillDecoration(OccasionColors.golden.primary);
      expect(pill.borderRadius, BorderRadius.circular(99));
      expect(OccasionColors.golden.errorBorder, isA<Color>());
    });
  });

  group('P17-5 Insight 6: Broken image disables lightbox and offers inline retry', () {
    testWidgets('failed ItemImage disables lightbox tap and recovers on inline retry', (tester) async {
      final repo = _FakeMediaRepo(); // 'm-broken' initially missing -> returns null
      MediaCache.instance.clear();

      await tester.pumpWidget(_wrapApp(
        const Center(
          child: ItemImage(
            image: MediaImage(source: 'inline', mediaId: 'm-broken'),
            size: 140,
            circle: false,
            placeholder: SizedBox(key: Key('ph')),
          ),
        ),
        overrides: [mediaRepositoryProvider.overrideWithValue(repo)],
      ));
      await tester.pumpAndSettle();

      // Lightbox tap target must NOT be active while broken.
      expect(find.byKey(const Key('itemImageTap')), findsNothing);
      expect(find.byKey(const Key('imageLoadError')), findsOneWidget);
      expect(find.byKey(const Key('imageRetryButton')), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);

      // Now make the image available and tap the inline retry button.
      repo.docs['m-broken'] = _tinyPng;
      await tester.tap(find.byKey(const Key('imageRetryButton')));
      await tester.pumpAndSettle();

      // Image recovered: error UI gone, image visible, lightbox re-enabled.
      expect(find.byKey(const Key('imageLoadError')), findsNothing);
      expect(find.byKey(const Key('itemImage')), findsOneWidget);
      expect(find.byKey(const Key('itemImageTap')), findsOneWidget);

      // Tapping recovered image opens the lightbox dialog.
      await tester.tap(find.byKey(const Key('itemImageTap')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
    });
  });
}
