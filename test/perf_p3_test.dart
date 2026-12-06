import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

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
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

Uint8List _pngBytes(int width, int height) {
  final pic = img.Image(width: width, height: height);
  img.fill(pic, color: img.ColorRgb8(180, 120, 60));
  return Uint8List.fromList(img.encodePng(pic));
}

Future<ui.Image> _decodeCover(Uint8List bytes, int minSide) {
  final completer = Completer<ui.Image>();
  final stream = CoverResizeImage(MemoryImage(bytes), minSide: minSide).resolve(ImageConfiguration.empty);
  late ImageStreamListener listener;
  listener = ImageStreamListener(
    (ImageInfo info, bool _) {
      stream.removeListener(listener);
      completer.complete(info.image);
    },
    onError: (Object error, StackTrace? stack) {
      stream.removeListener(listener);
      completer.completeError(error, stack);
    },
  );
  stream.addListener(listener);
  return completer.future;
}

Set<String> _assetNames(WidgetTester tester) => tester
    .widgetList<Image>(find.byType(Image))
    .map((w) => w.image)
    .map((p) => p is ResizeImage ? p.imageProvider : p)
    .whereType<AssetImage>()
    .map((a) => a.assetName)
    .toSet();

EdgeInsets _patronsBandPadding(WidgetTester tester) {
  final band = find.byKey(const Key('patronsBand'));
  final paddings = tester.widgetList<Padding>(find.descendant(of: band, matching: find.byType(Padding)));
  for (final p in paddings) {
    final resolved = p.padding.resolve(Directionality.of(tester.element(band)));
    if (resolved.top == 36 && resolved.bottom == 28) return resolved;
  }
  fail('Could not find patronsBand content padding');
}

List<Saint> _twoSaints({MediaImage? mosesImage, MediaImage? maximusImage}) => [
      Saint(
        id: 'moses-black',
        order: 1,
        nameAr: 'الأنبا موسى',
        nameEn: 'St Moses',
        bioAr: 'سيرة',
        bioEn: 'Bio',
        image: mosesImage,
      ),
      Saint(
        id: 'maximus-domadius',
        order: 2,
        nameAr: 'مكسيموس ودوماديوس',
        nameEn: 'Maximus & Domadius',
        bioAr: 'سيرة',
        bioEn: 'Bio',
        image: maximusImage,
      ),
    ];

Future<void> _pumpHomeWithSaints(
  WidgetTester tester, {
  required SeedData seed,
  required List<Saint> saints,
  TextDirection textDirection = TextDirection.ltr,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(seed)),
        featuresProvider.overrideWithValue(seed.features),
        saintsProvider.overrideWith((ref) => Stream.value(saints)),
      ],
      child: MaterialApp(
        home: Directionality(
          textDirection: textDirection,
          child: const Scaffold(body: HomePage()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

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

  test('CoverResizeImage.targetSize constrains shorter side and never upscales', () {
    final landscape = CoverResizeImage.targetSize(1600, 900, 128);
    expect(landscape.width, isNull);
    expect(landscape.height, 128);

    final portrait = CoverResizeImage.targetSize(900, 1600, 128);
    expect(portrait.width, 128);
    expect(portrait.height, isNull);

    final smallLandscape = CoverResizeImage.targetSize(80, 40, 128);
    expect(smallLandscape.width, isNull);
    expect(smallLandscape.height, 40);

    final smallPortrait = CoverResizeImage.targetSize(40, 80, 128);
    expect(smallPortrait.width, 40);
    expect(smallPortrait.height, isNull);
  });

  testWidgets('ItemImage sets coverCacheSize and CoverResizeImage decodes landscape & portrait without upscaling',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(devicePixelRatio: 1.0),
            child: Scaffold(
              body: ItemImage(
                image: const MediaImage.url('https://example.com/photo.webp'),
                placeholder: const SizedBox.shrink(),
                size: 80,
                enlargeOnTap: false,
              ),
            ),
          ),
        ),
      ),
    );
    final view = tester.widget<MediaImageView>(find.byType(MediaImageView));
    expect(view.coverCacheSize, 80);

    final landscape = await tester.runAsync(() => _decodeCover(_pngBytes(200, 100), 80));
    expect(landscape!.width, 160);
    expect(landscape.height, 80);

    final portrait = await tester.runAsync(() => _decodeCover(_pngBytes(100, 200), 80));
    expect(portrait!.width, 80);
    expect(portrait.height, 160);

    final small = await tester.runAsync(() => _decodeCover(_pngBytes(40, 20), 80));
    expect(small!.width, 40);
    expect(small.height, 20);
  });

  testWidgets('Home patron band skips bundled painting when saint has uploaded admin image and uses RTL padding',
      (tester) async {
    final seed = await tester.runAsync(SeedData.load);
    tester.view.physicalSize = const Size(1400, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // Control: with no uploaded images, the unwrapped ResizeImage inspection finds saintMoses.
    await _pumpHomeWithSaints(tester, seed: seed!, saints: _twoSaints());
    expect(_assetNames(tester), contains(ArtAssets.saintMoses));
    expect(_assetNames(tester), contains(ArtAssets.saintMaximusDomadius));

    // Moses has an uploaded image; Maximus does not -> RTL start (right) shrinks, end (left) stays 190.
    await _pumpHomeWithSaints(
      tester,
      seed: seed,
      saints: _twoSaints(mosesImage: const MediaImage.inline('moses1')),
      textDirection: TextDirection.rtl,
    );
    expect(_assetNames(tester), isNot(contains(ArtAssets.saintMoses)));
    expect(_assetNames(tester), contains(ArtAssets.saintMaximusDomadius));
    final rtlOnlyMaximus = _patronsBandPadding(tester);
    expect(rtlOnlyMaximus.right, 24);
    expect(rtlOnlyMaximus.left, 190);

    // Maximus has an uploaded image; Moses does not -> RTL start (right) stays 190, end (left) shrinks.
    await _pumpHomeWithSaints(
      tester,
      seed: seed,
      saints: _twoSaints(maximusImage: const MediaImage.inline('max1')),
      textDirection: TextDirection.rtl,
    );
    expect(_assetNames(tester), contains(ArtAssets.saintMoses));
    expect(_assetNames(tester), isNot(contains(ArtAssets.saintMaximusDomadius)));
    final rtlOnlyMoses = _patronsBandPadding(tester);
    expect(rtlOnlyMoses.right, 190);
    expect(rtlOnlyMoses.left, 24);
  });
}
