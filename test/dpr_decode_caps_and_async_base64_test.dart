import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/app_install.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/media_picker_dialog.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/coptic_cross.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/install_banner.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:church_portal/ui/widgets/styled_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

SeedData _seedData() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

class _FakeMediaRepo implements MediaRepository {
  final List<MediaListItem> items;
  final Map<String, Uint8List> bytesById;
  final List<({int limit, String? startAfterId, bool decodePreviews})> listPageCalls = [];
  final List<String> loadCalls = [];

  _FakeMediaRepo({this.items = const [], Map<String, Uint8List>? bytesById})
      : bytesById = bytesById ?? {};

  @override
  String get source => MediaSource.inline;

  @override
  Future<Uint8List?> load(String mediaId) async {
    loadCalls.add(mediaId);
    return bytesById[mediaId] ?? _tinyPng;
  }

  @override
  Future<MediaPage> listPage({
    int limit = 12,
    String? startAfterId,
    bool decodePreviews = true,
  }) async {
    listPageCalls.add((limit: limit, startAfterId: startAfterId, decodePreviews: decodePreviews));
    return (
      items: [
        for (final item in items.take(limit))
          MediaListItem(
            id: item.id,
            w: item.w,
            h: item.h,
            bytes: item.bytes,
            createdAt: item.createdAt,
            createdBy: item.createdBy,
            refs: item.refs,
            previewBytes: decodePreviews ? (bytesById[item.id] ?? _tinyPng) : null,
          ),
      ],
      nextCursor: null,
      hasMore: false,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeInstallEnv implements InstallEnv {
  @override
  final String userAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36';
  @override
  final String platform = 'Linux armv8l';
  @override
  final int maxTouchPoints = 5;
  @override
  final bool isStandalone = false;
  @override
  final bool hasDeferredPrompt = true;
  @override
  final bool installedEventReceived = false;

  final Map<String, dynamic> _storage = {};

  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};

  @override
  void clearInstalledSessionFlag() {}

  @override
  Future<bool> promptInstall() async => true;

  @override
  Map<String, dynamic>? readJson(String key) => _storage[key] as Map<String, dynamic>?;

  @override
  void writeJson(String key, Map<String, dynamic> data) => _storage[key] = data;

  @override
  void remove(String key) => _storage.remove(key);
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
  });

  setUp(() {
    MediaCache.instance.clear();
  });

  group('ArtAssets intrinsic widths and slotCacheWidth', () {
    test('ArtAssets.pixelWidth defines intrinsic widths for nile and painted saints', () {
      expect(ArtAssets.pixelWidth(ArtAssets.nile), 1440);
      expect(ArtAssets.pixelWidth(ArtAssets.saintMoses), 720);
      expect(ArtAssets.pixelWidth(ArtAssets.saintMaximusDomadius), 720);
    });
  });

  group('HaloAvatar DPR-scaled coverCacheSize', () {
    testWidgets('passes DPR-scaled coverCacheSize clamped to [1, 720] to MediaImageView', (tester) async {
      final repo = _FakeMediaRepo(bytesById: {'m-avatar': _tinyPng});

      Future<CoverResizeImage> pumpAvatar(double size, double dpr) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [mediaRepositoryProvider.overrideWithValue(repo)],
            child: MediaQuery(
              data: MediaQueryData(size: const Size(400, 800), devicePixelRatio: dpr),
              child: MaterialApp(
                home: Scaffold(
                  body: HaloAvatar(
                    image: MediaImage.inline('m-avatar'),
                    size: size,
                    label: 'Saint',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final img = tester.widget<Image>(find.byKey(const Key('itemImage')));
        expect(img.image, isA<CoverResizeImage>());
        return img.image as CoverResizeImage;
      }

      expect((await pumpAvatar(64, 1.0)).minSide, 64);
      expect((await pumpAvatar(64, 2.0)).minSide, 128);
      expect((await pumpAvatar(180, 2.0)).minSide, 360);
      expect((await pumpAvatar(300, 3.0)).minSide, 720);
    });
  });

  group('Footer and HeroStage ImageCache key sharing', () {
    testWidgets('Footer and HeroStage produce equal ImageProvider keys for wide and narrow viewports',
        (tester) async {
      final seed = _seedData();

      Future<void> verifySharedKey({
        required double width,
        required double dpr,
        required String expectedAsset,
        required int? expectedCacheWidth,
      }) async {
        late ImageProvider heroStillProvider;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [repositoryProvider.overrideWithValue(SeedRepository(seed))],
            child: MediaQuery(
              data: MediaQueryData(size: Size(width, 900), devicePixelRatio: dpr),
              child: MaterialApp(
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: Column(
                      children: [
                        Builder(
                          builder: (ctx) {
                            heroStillProvider = heroStillImageProvider(ctx, expectedAsset);
                            return SizedBox(
                              height: 240,
                              child: HeroStage(image: expectedAsset, motion: false),
                            );
                          },
                        ),
                        const Footer(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final heroImg = tester.widget<Image>(find.byKey(const Key('heroStill')));
        final footerImgs = tester
            .widgetList<Image>(find.descendant(of: find.byKey(const Key('footerStage')), matching: find.byType(Image)))
            .where((img) {
              final base = img.image is ResizeImage ? (img.image as ResizeImage).imageProvider : img.image;
              return base is AssetImage && base.assetName == expectedAsset;
            })
            .toList();
        expect(footerImgs, hasLength(1));
        final footerProvider = footerImgs.single.image;

        if (expectedCacheWidth != null) {
          expect(footerProvider, isA<ResizeImage>());
          expect((footerProvider as ResizeImage).width, expectedCacheWidth);
        } else {
          expect(footerProvider, isA<AssetImage>());
        }

        expect(footerProvider, equals(heroImg.image));
        expect(footerProvider, equals(heroStillProvider));

        final footerKey = await footerProvider.obtainKey(ImageConfiguration.empty);
        final heroKey = await heroImg.image.obtainKey(ImageConfiguration.empty);
        expect(footerKey, equals(heroKey));
      }

      // Desktop wide (< 1920 physical px)
      await verifySharedKey(
        width: 1000,
        dpr: 1.0,
        expectedAsset: ArtAssets.heroWide,
        expectedCacheWidth: 1000,
      );

      // Mobile narrow (< 1024 physical px)
      await verifySharedKey(
        width: 400,
        dpr: 2.0,
        expectedAsset: ArtAssets.heroWideSmall,
        expectedCacheWidth: 800,
      );

      // High-DPR desktop (>= 1920 physical px -> omits ResizeImage, never upscales)
      await verifySharedKey(
        width: 1200,
        dpr: 2.0,
        expectedAsset: ArtAssets.heroWide,
        expectedCacheWidth: null,
      );
    });
  });

  group('Seal asset DPR-scaled decode caps', () {
    testWidgets('ChurchSeal passes DPR-scaled cacheWidth and never upscales past 384 px', (tester) async {
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(size: Size(400, 800), devicePixelRatio: 2.0),
          child: MaterialApp(home: Scaffold(body: ChurchSeal(size: 48))),
        ),
      );
      final smallImg = tester.widget<Image>(find.byType(Image));
      expect(smallImg.image, isA<ResizeImage>());
      expect((smallImg.image as ResizeImage).width, 96);

      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(size: Size(400, 800), devicePixelRatio: 2.0),
          child: MaterialApp(home: Scaffold(body: ChurchSeal(size: 200))),
        ),
      );
      final largeImg = tester.widget<Image>(find.byType(Image));
      expect(largeImg.image, isA<AssetImage>());
    });

    testWidgets('SealTab passes DPR-scaled cacheWidth, enables gaplessPlayback, and never upscales past 384 px',
        (tester) async {
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(size: Size(400, 800), devicePixelRatio: 2.0),
          child: MaterialApp(home: Scaffold(body: SealTab(width: 88))),
        ),
      );
      final smallImg = tester.widget<Image>(find.descendant(of: find.byType(SealTab), matching: find.byType(Image)));
      expect(smallImg.gaplessPlayback, isTrue);
      expect(smallImg.image, isA<ResizeImage>());
      expect((smallImg.image as ResizeImage).width, (88 * 0.76 * 2.0).round());

      // maxSealWidth keeps ResizeImage.width stable even when rendered width shrinks.
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(size: Size(400, 800), devicePixelRatio: 2.0),
          child: MaterialApp(home: Scaffold(body: SealTab(width: 58, height: 68, maxSealWidth: 88))),
        ),
      );
      final pinnedImg = tester.widget<Image>(find.descendant(of: find.byType(SealTab), matching: find.byType(Image)));
      expect(pinnedImg.gaplessPlayback, isTrue);
      expect(pinnedImg.image, isA<ResizeImage>());
      expect((pinnedImg.image as ResizeImage).width, (88 * 0.76 * 2.0).round());

      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(size: Size(400, 800), devicePixelRatio: 2.0),
          child: MaterialApp(home: Scaffold(body: SealTab(width: 260, height: 300))),
        ),
      );
      final largeImg = tester.widget<Image>(find.descendant(of: find.byType(SealTab), matching: find.byType(Image)));
      expect(largeImg.image, isA<AssetImage>());
    });

    testWidgets('InstallBanner passes DPR-scaled cacheWidth for 44 dp seal and never upscales past 384 px',
        (tester) async {
      Future<Image> pumpBanner(double dpr) async {
        final env = _FakeInstallEnv();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              installEnvProvider.overrideWithValue(env),
              installSettingsProvider.overrideWithValue(const InstallSettings(
                enabled: true,
                androidUrl: 'https://example.com/app.apk',
              )),
              contentReadyProvider.overrideWith((ref) => true),
              connectivityProvider.overrideWith((ref) => Stream.value(true)),
            ],
            child: MediaQuery(
              data: MediaQueryData(size: const Size(400, 800), devicePixelRatio: dpr),
              child: const MaterialApp(
                home: Scaffold(
                  body: InstallBanner(
                    currentPath: '/',
                    delay: Duration.zero,
                    isWeb: true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return tester.widget<Image>(find.descendant(of: find.byType(InstallBanner), matching: find.byType(Image)));
      }

      final normalImg = await pumpBanner(2.0);
      expect(normalImg.image, isA<ResizeImage>());
      expect((normalImg.image as ResizeImage).width, 88);

      final hugeDprImg = await pumpBanner(10.0);
      expect(hugeDprImg.image, isA<AssetImage>());
    });
  });

  group('Home patrons and ItemDetailPage saint fallback decode caps', () {
    testWidgets('HomePage patrons band caps nile and painted patron decode widths without upscaling', (tester) async {
      final seed = _seedData();

      Future<List<Image>> pumpHomePatrons(double width, double dpr) async {
        tester.view.physicalSize = Size(width * dpr, 2400 * dpr);
        tester.view.devicePixelRatio = dpr;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              repositoryProvider.overrideWithValue(SeedRepository(seed)),
              nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
            ],
            child: const MaterialApp(home: Scaffold(body: HomePage())),
          ),
        );
        await tester.pumpAndSettle();

        final patronsFinder = find.byKey(const Key('patronsBand'));
        await tester.scrollUntilVisible(patronsFinder, 500, scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();

        return tester
            .widgetList<Image>(find.descendant(of: patronsFinder, matching: find.byType(Image)))
            .toList();
      }

      final images = await pumpHomePatrons(1200, 1.0);
      final nileImg = images.firstWhere((img) {
        final base = img.image is ResizeImage ? (img.image as ResizeImage).imageProvider : img.image;
        return base is AssetImage && base.assetName == ArtAssets.nile;
      });
      expect(nileImg.image, isA<ResizeImage>());
      expect((nileImg.image as ResizeImage).width, 1200);

      final paintedSideImgs = images.where((img) {
        final base = img.image is ResizeImage ? (img.image as ResizeImage).imageProvider : img.image;
        return base is AssetImage &&
            (base.assetName == ArtAssets.saintMoses || base.assetName == ArtAssets.saintMaximusDomadius) &&
            img.image is ResizeImage &&
            (img.image as ResizeImage).width == 230;
      }).toList();
      expect(paintedSideImgs.length, greaterThanOrEqualTo(2));

      // High DPR: nile (1200 * 4 >= 1440) and painted side (230 * 4 >= 720) do not upscale.
      final highDprImages = await pumpHomePatrons(1200, 4.0);
      final highDprNile = highDprImages.firstWhere((img) {
        final base = img.image is ResizeImage ? (img.image as ResizeImage).imageProvider : img.image;
        return base is AssetImage && base.assetName == ArtAssets.nile;
      });
      expect(highDprNile.image, isA<AssetImage>());

      final highDprPainted = highDprImages.where((img) {
        final base = img.image is ResizeImage ? (img.image as ResizeImage).imageProvider : img.image;
        return base is AssetImage &&
            (base.assetName == ArtAssets.saintMoses || base.assetName == ArtAssets.saintMaximusDomadius) &&
            img.image is AssetImage;
      }).toList();
      expect(highDprPainted.length, greaterThanOrEqualTo(2));
    });

    testWidgets('ItemDetailPage saint fallback caps painted portrait and nile backdrop without upscaling',
        (tester) async {
      final seed = _seedData();

      Future<({ImageProvider portrait, ImageProvider backdrop})> pumpSaintDetail(double width, double dpr) async {
        tester.view.physicalSize = Size(width * dpr, 1200 * dpr);
        tester.view.devicePixelRatio = dpr;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              repositoryProvider.overrideWithValue(SeedRepository(seed)),
              nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
            ],
            child: const MaterialApp(
              home: ItemDetailPage(kind: DetailKind.saint, id: 'moses-black'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final portraitImg = tester.widget<Image>(
          find.descendant(of: find.byKey(const Key('saintHalo')), matching: find.byType(Image)),
        );
        final backdropImg = tester.widget<Image>(find.byKey(const Key('heroStill')));
        return (portrait: portraitImg.image, backdrop: backdropImg.image);
      }

      // Narrow: 200 dp slot * 2.0 DPR = 400 px; nile backdrop 400 * 2.0 = 800 px
      final narrow = await pumpSaintDetail(400, 2.0);
      expect(narrow.portrait, isA<ResizeImage>());
      expect((narrow.portrait as ResizeImage).width, 400);
      expect(narrow.backdrop, isA<ResizeImage>());
      expect((narrow.backdrop as ResizeImage).width, 800);

      // Wide: 270 dp slot * 2.0 DPR = 540 px
      final wide = await pumpSaintDetail(1000, 2.0);
      expect(wide.portrait, isA<ResizeImage>());
      expect((wide.portrait as ResizeImage).width, 540);

      // Wide high DPR: 270 * 3.0 = 810 >= 720 -> bare AssetImage (no upscale)
      final highDpr = await pumpSaintDetail(1000, 3.0);
      expect(highDpr.portrait, isA<AssetImage>());
    });
  });

  group('decodeMediaDocAsync', () {
    test('matches decodeMediaDoc for payloads below and above offload threshold and invalid inputs', () async {
      final smallBytes = Uint8List.fromList(List<int>.generate(256, (i) => i % 251));
      final smallDoc = <String, dynamic>{
        'dataBase64': base64Encode(smallBytes),
        'contentType': 'image/webp',
      };
      expect((smallDoc['dataBase64'] as String).length, lessThanOrEqualTo(mediaAsyncDecodeCharThreshold));
      expect(await decodeMediaDocAsync(smallDoc), equals(decodeMediaDoc(smallDoc)));
      expect(await decodeMediaDocAsync(smallDoc), equals(smallBytes));

      final largeBytes = Uint8List.fromList(List<int>.generate(48 * 1024, (i) => (i * 31) % 256));
      final largeDoc = <String, dynamic>{
        'dataBase64': base64Encode(largeBytes),
        'contentType': 'image/jpeg',
      };
      expect((largeDoc['dataBase64'] as String).length, greaterThan(mediaAsyncDecodeCharThreshold));
      expect(await decodeMediaDocAsync(largeDoc), equals(decodeMediaDoc(largeDoc)));
      expect(await decodeMediaDocAsync(largeDoc), equals(largeBytes));

      final invalidLarge = '!!!invalid-base64!!!' * 3000;
      expect(invalidLarge.length, greaterThan(mediaAsyncDecodeCharThreshold));
      final invalidCases = <Map<String, dynamic>?>[
        null,
        const {},
        {'dataBase64': '', 'contentType': 'image/png'},
        {'dataBase64': base64Encode(smallBytes), 'contentType': 'application/pdf'},
        {'dataBase64': 'not valid base64@@@', 'contentType': 'image/png'},
        {'dataBase64': invalidLarge, 'contentType': 'image/png'},
      ];
      for (final doc in invalidCases) {
        expect(await decodeMediaDocAsync(doc), isNull);
        expect(decodeMediaDoc(doc), isNull);
      }
    });
  });

  group('MediaPickerDialog lazy thumbnail loading', () {
    testWidgets('calls listPage with decodePreviews: false and renders thumbnails via MediaImageView and media.load',
        (tester) async {
      final now = DateTime.utc(2026, 12, 19, 12, 0);
      final repo = _FakeMediaRepo(
        items: [
          MediaListItem(
            id: 'img-1',
            w: 1200,
            h: 900,
            bytes: 180000,
            createdAt: now.subtract(const Duration(days: 1)),
            refs: const ['saints/moses-black'],
          ),
        ],
        bytesById: {'img-1': _tinyPng},
      );

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(800, 900), devicePixelRatio: 2.0),
          child: MaterialApp(
            home: Scaffold(
              body: MediaPickerDialog(
                media: repo,
                clock: () => now,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(repo.listPageCalls, hasLength(1));
      expect(repo.listPageCalls.single.decodePreviews, isFalse);
      expect(repo.loadCalls, contains('img-1'));

      final tileImg = tester.widget<Image>(
        find.descendant(of: find.byKey(const ValueKey('mediaPickerItem-img-1')), matching: find.byType(Image)),
      );
      expect(tileImg.image, isA<CoverResizeImage>());
      expect((tileImg.image as CoverResizeImage).minSide, inInclusiveRange(1, 720));
    });
  });
}
