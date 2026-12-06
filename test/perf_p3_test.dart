import 'dart:typed_data';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/coptic_feasts.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/sun.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('copticFeastsOn returns memoised unmodifiable list per day', () {
    final a = copticFeastsOn(DateTime.utc(2026, 9, 11));
    final b = copticFeastsOn(DateTime.utc(2026, 9, 11));
    expect(identical(a, b), isTrue);
    expect(a, isNotEmpty);
    expect(() => a.add(a.first), throwsUnsupportedError);
  });

  test('sunsetUtc returns memoised instant per date and coordinates', () {
    final a = sunsetUtc(DateTime.utc(2026, 6, 21));
    final b = sunsetUtc(DateTime.utc(2026, 6, 21));
    expect(a, isNotNull);
    expect(identical(a, b), isTrue);
  });

  testWidgets('ItemImage sets cacheWidth on MediaImageView', (tester) async {
    final fakeBytes = Uint8List.fromList([1, 2, 3]);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ItemImage(
              image: const MediaImage.url('https://example.com/photo.webp'),
              placeholder: const SizedBox.shrink(),
              size: 80,
              enlargeOnTap: false,
            ),
          ),
        ),
      ),
    );
    final view = tester.widget<MediaImageView>(find.byType(MediaImageView));
    expect(view.cacheWidth, isNotNull);
    expect(view.cacheWidth, greaterThan(0));
    expect(fakeBytes, isNotEmpty);
  });

  testWidgets('Home patron band skips bundled painting when saint has uploaded admin image', (tester) async {
    final seed = await tester.runAsync(SeedData.load);
    final saintsWithAdminImage = [
      const Saint(
        id: 'moses-black',
        order: 1,
        nameAr: 'الأنبا موسى',
        nameEn: 'St Moses',
        bioAr: 'سيرة',
        bioEn: 'Bio',
        image: MediaImage.inline('moses1'),
      ),
      const Saint(
        id: 'maximus-domadius',
        order: 2,
        nameAr: 'مكسيموس ودوماديوس',
        nameEn: 'Maximus & Domadius',
        bioAr: 'سيرة',
        bioEn: 'Bio',
      ),
    ];

    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(seed!)),
          featuresProvider.overrideWithValue(seed.features),
          saintsProvider.overrideWith((ref) => Stream.value(saintsWithAdminImage)),
        ],
        child: const MaterialApp(home: Scaffold(body: HomePage())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // moses-black has an uploaded image -> bundled saintMoses asset must not render.
    final assetImages = tester.widgetList<Image>(find.byType(Image)).map((w) => w.image).whereType<AssetImage>();
    final assetNames = assetImages.map((a) => a.assetName).toSet();
    expect(assetNames.contains(ArtAssets.saintMoses), isFalse);
  });
}
