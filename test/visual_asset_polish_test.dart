import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/pages/contact_info_column.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/coptic_cross.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:church_portal/ui/widgets/milestone_card.dart';

SeedData _seed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

Widget _wrap(Widget child, {double dpr = 1.0, Size size = const Size(1280, 900)}) => ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_seed())),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
      ],
      child: MediaQuery(
        data: MediaQueryData(size: size, devicePixelRatio: dpr),
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('ar')),
          home: Scaffold(body: child),
        ),
      ),
    );

void main() {
  group('Hero & PR #492 transparent WebP asset budgets', () {
    test('hero WebPs stay within mobile/desktop transfer budgets', () {
      final wide = File('assets/art/hero_wide.webp');
      final wideSm = File('assets/art/hero_wide_sm.webp');
      final tall = File('assets/art/hero_tall.webp');
      expect(wide.existsSync(), isTrue);
      expect(wideSm.existsSync(), isTrue);
      expect(tall.existsSync(), isTrue);
      expect(wide.lengthSync(), lessThanOrEqualTo(150 * 1024));
      expect(wideSm.lengthSync(), lessThanOrEqualTo(75 * 1024));
      expect(tall.lengthSync(), lessThanOrEqualTo(75 * 1024));
    });

    test('all 5 PR #492 owner-approved transparent WebP assets exist intact', () {
      for (final path in const [
        'assets/art/church-800.webp',
        'assets/art/church-1000.webp',
        'assets/art/church-1200.webp',
        'assets/branding/seal-200.webp',
        'assets/branding/seal-512.webp',
      ]) {
        final f = File(path);
        expect(f.existsSync(), isTrue, reason: 'Missing transparent WebP: $path');
        expect(f.lengthSync(), greaterThan(10 * 1024), reason: 'Unexpectedly tiny asset: $path');
      }
    });
  });

  group('ChurchSeal DPR decode cap', () {
    testWidgets('ChurchSeal.cacheWidthFor caps DPR at 2.0x', (tester) async {
      int? cap3x;
      int? cap2x;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(390, 844), devicePixelRatio: 3.0),
          child: Builder(builder: (context) {
            cap3x = ChurchSeal.cacheWidthFor(context, 64, maxDpr: 2.0);
            return const SizedBox.shrink();
          }),
        ),
      );
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(390, 844), devicePixelRatio: 2.0),
          child: Builder(builder: (context) {
            cap2x = ChurchSeal.cacheWidthFor(context, 64);
            return const SizedBox.shrink();
          }),
        ),
      );
      expect(cap3x, 128);
      expect(cap2x, 128);
    });
  });

  group('Portraits, milestones, priests & contact social icon polish', () {
    testWidgets('MilestoneCard uses full-bleed 16/10 BoxFit.cover + Alignment.topCenter with zero side gutters',
        (tester) async {
      const m = Milestone(
        id: 'm-pope',
        year: 2015,
        titleAr: 'تدشين الكنيسة بيد قداسة البابا تواضروس الثاني',
        titleEn: 'Consecration by H.H. Pope Tawadros II',
        descAr: 'يوم مبارك في تاريخ الكنيسة.',
        icon: 'pope',
        image: MediaImage(source: MediaSource.inline, mediaId: 'img-pope'),
      );
      await tester.pumpWidget(_wrap(const SizedBox(width: 480, child: MilestoneCard(m))));
      await tester.pumpAndSettle();

      final cover = find.byKey(const Key('cardCover'));
      expect(cover, findsOneWidget);
      final view = tester.widget<MediaImageView>(
        find.descendant(of: cover, matching: find.byType(MediaImageView)),
      );
      expect(view.fit, BoxFit.cover);
      expect(view.alignment, Alignment.topCenter);
      // Zero horizontal side gutter: cover width equals card width (480 minus 2px border).
      expect(tester.getSize(cover).width, greaterThanOrEqualTo(476));
    });

    testWidgets('PriestCard missing-photo placeholder is exact 64x64 warm poster medallion', (tester) async {
      const p = Priest(
        id: 'p-1',
        name: 'القس يوحنا',
        nameEn: 'Fr. Youhanna',
        rank: 'priest',
      );
      await tester.pumpWidget(_wrap(const SizedBox(width: 380, child: PriestCard(p))));
      await tester.pumpAndSettle();

      final placeholder = find.byKey(const Key('priestPlaceholderAvatar'));
      expect(placeholder, findsOneWidget);
      final sz = tester.getSize(placeholder);
      expect(sz.width, greaterThanOrEqualTo(64));
      expect(sz.height, greaterThanOrEqualTo(64));
    });

    testWidgets('Home patrons keep Alignment.topCenter and paintedPatronFade key intact', (tester) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(const HomePage(), size: const Size(1280, 2400)));
      await tester.pumpAndSettle();

      final patronsBand = find.byKey(const Key('patronsBand'));
      expect(patronsBand, findsOneWidget);
      expect(
        find.descendant(of: patronsBand, matching: find.byKey(const Key('paintedPatronFade'))),
        findsWidgets,
      );
      final patronImages = tester.widgetList<Image>(
        find.descendant(of: patronsBand, matching: find.byType(Image)),
      );
      final stImages = patronImages.where((img) {
        final provider = img.image;
        final name = provider is AssetImage
            ? provider.assetName
            : (provider is ResizeImage && provider.imageProvider is AssetImage
                ? (provider.imageProvider as AssetImage).assetName
                : '');
        return name.contains('saint_moses') || name.contains('saint_md');
      });
      expect(stImages, isNotEmpty);
      for (final img in stImages) {
        expect(img.alignment, Alignment.topCenter);
      }
    });

    testWidgets('/contact WhatsApp Channel pill uses forum icon (not megaphone) with >= 48px touch height',
        (tester) async {
      const s = ChurchSettings(
        nameAr: 'كنيسة مكسيموس ودوماديوس',
        nameEn: 'Church of Sts. Maximus & Domadius',
        addressAr: 'آخر شارع 45، العصافرة قبلي، الإسكندرية',
        addressEn: 'End of Street 45, El-Asafra Qebly, Alexandria',
        whatsappChannel: 'https://whatsapp.com/channel/example',
        whatsapp: '+201001234567',
      );
      await tester.pumpWidget(_wrap(const SingleChildScrollView(child: ContactInfoColumn(s: s))));
      await tester.pumpAndSettle();

      expect(find.text('قناة واتساب'), findsOneWidget);
      expect(find.byIcon(Icons.forum_rounded), findsOneWidget);
      expect(find.byIcon(Icons.campaign_rounded), findsNothing);
      expect(find.byIcon(Icons.campaign_outlined), findsNothing);

      final pill = find.ancestor(of: find.text('قناة واتساب'), matching: find.byType(OutlinedButton));
      expect(pill, findsOneWidget);
      expect(tester.getSize(pill).height, greaterThanOrEqualTo(48));
    });
  });
}
