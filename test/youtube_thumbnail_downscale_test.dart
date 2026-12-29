import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:church_portal/ui/widgets/styled_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

const _ytMaxres = 'https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg';
const _ytMq = 'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg';

Widget _wrap(Widget child, {Size size = const Size(1280, 800), double dpr = 1.0}) => ProviderScope(
      overrides: [
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        mediaRepositoryProvider.overrideWithValue(null),
      ],
      child: MediaQuery(
        data: MediaQueryData(size: size, devicePixelRatio: dpr),
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: child),
        ),
      ),
    );

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await preloadImageViewerForTest();
  });

  group('Size-aware YouTube thumbnail downscaling in MediaImageView', _registerMediaImageViewTests);
  group('FittedCover width cap and IntrinsicHeight compatibility', _registerFittedCoverTests);
}

void _registerMediaImageViewTests() {
  testWidgets(
    'bounded slots request mqdefault.jpg while unbounded showImageViewer requests maxresdefault.jpg',
    _testBoundedVsUnboundedRequests,
  );
  testWidgets(
    'HaloAvatar (64px) and ItemImage (56px) pass bounded coverCacheSize that downscales YouTube URLs',
    _testAvatarAndItemImageCacheSize,
  );
  testWidgets(
    'showImageViewer opens MediaImageView without bounded cache targets so maxresdefault.jpg is kept',
    _testShowImageViewerUnbounded,
  );
  testWidgets(
    'falls back once from mqdefault.jpg to original maxresdefault.jpg when null bytes are returned',
    _testNullBytesFallback,
  );
  testWidgets(
    'falls back once via errorBuilder when mqdefault.jpg returns corrupt image bytes',
    _testCorruptBytesFallback,
  );
  testWidgets(
    'stalled downscaled YouTube thumbnail falls back to original URL on loadTimeout',
    _testTimeoutFallsBackToOriginalUrl,
  );
  testWidgets(
    'does not enter infinite retry loop when both mqdefault and original fail; retry resets fallback',
    _testRetryResetsFallbackWithoutLoop,
  );
  testWidgets(
    'resets fallback state when cacheWidth crosses threshold or image changes',
    _testCacheWidthThresholdResetsFallback,
  );
}

void _registerFittedCoverTests() {
  testWidgets(
    'caps cacheWidth to maxWidth and retains viewport bound when maxWidth is omitted inside IntrinsicHeight',
    _testFittedCoverCapsAndIntrinsicHeight,
  );
  testWidgets(
    'does not undersample or downscale a 500px FittedCover without maxWidth when maxHeight * aspectRatio is smaller',
    _testFittedCoverWithoutMaxWidthNoUndersample,
  );
  testWidgets(
    'wide _ActivityCard passes maxWidth: 220 to FittedCover on ActivitiesPage',
    _testWideActivityCardPassesMaxWidth,
  );
}

Future<void> _testBoundedVsUnboundedRequests(WidgetTester tester) async {
  final boundedRequests = <String>[];
  await tester.pumpWidget(
    _wrap(
      MediaImageView(
        image: const MediaImage.url(_ytMaxres),
        coverCacheSize: 64,
        urlLoader: (url) async {
          boundedRequests.add(url);
          return _tinyPng;
        },
        placeholder: const SizedBox(key: Key('ph')),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(boundedRequests, [_ytMq]);

  final unboundedRequests = <String>[];
  await tester.pumpWidget(
    _wrap(
      MediaImageView(
        image: const MediaImage.url(_ytMaxres),
        urlLoader: (url) async {
          unboundedRequests.add(url);
          return _tinyPng;
        },
        placeholder: const SizedBox(key: Key('ph')),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(unboundedRequests, [_ytMaxres]);
}

Future<void> _testAvatarAndItemImageCacheSize(WidgetTester tester) async {
  await tester.pumpWidget(
    _wrap(
      const Column(
        children: [
          HaloAvatar(
            key: Key('testHalo'),
            image: MediaImage.url(_ytMaxres),
            size: 64,
            label: 'Fr. Test',
          ),
          ItemImage(
            key: Key('testItemImage'),
            image: MediaImage.url(_ytMaxres),
            placeholder: Icon(Icons.event),
            size: 56,
            label: 'Activity',
          ),
        ],
      ),
      dpr: 2.0,
    ),
  );
  await tester.pump();

  final haloView = tester.widget<MediaImageView>(
    find.descendant(of: find.byKey(const Key('testHalo')), matching: find.byType(MediaImageView)),
  );
  expect(haloView.coverCacheSize, 128);
  expect(downscaleYoutubeThumbnailUrl(haloView.image.url, targetPhysicalPx: haloView.coverCacheSize), _ytMq);

  final itemView = tester.widget<MediaImageView>(
    find.descendant(of: find.byKey(const Key('testItemImage')), matching: find.byType(MediaImageView)),
  );
  expect(itemView.coverCacheSize, 112);
  expect(downscaleYoutubeThumbnailUrl(itemView.image.url, targetPhysicalPx: itemView.coverCacheSize), _ytMq);
}

Future<void> _testShowImageViewerUnbounded(WidgetTester tester) async {
  await tester.pumpWidget(
    _wrap(
      Builder(
        builder: (context) => TextButton(
          key: const Key('openViewer'),
          onPressed: () => showImageViewer(context, const MediaImage.url(_ytMaxres), label: 'Full Photo'),
          child: const Text('Open'),
        ),
      ),
    ),
  );

  await tester.tap(find.byKey(const Key('openViewer')));
  await tester.pumpAndSettle();

  final viewerImage = tester.widget<MediaImageView>(
    find.descendant(of: find.byType(Dialog), matching: find.byType(MediaImageView)),
  );
  expect(viewerImage.coverCacheSize, isNull);
  expect(viewerImage.cacheWidth, isNull);
  expect(viewerImage.cacheHeight, isNull);
  expect(downscaleYoutubeThumbnailUrl(viewerImage.image.url, targetPhysicalPx: null), _ytMaxres);
}

Future<void> _testNullBytesFallback(WidgetTester tester) async {
  final requested = <String>[];
  final errorEvents = <bool>[];
  await tester.pumpWidget(
    _wrap(
      MediaImageView(
        image: const MediaImage.url(_ytMaxres),
        cacheWidth: 220,
        showRetryOnError: true,
        onErrorChanged: errorEvents.add,
        urlLoader: (url) async {
          requested.add(url);
          if (url == _ytMq) return null;
          return _tinyPng;
        },
        placeholder: const SizedBox(key: Key('ph')),
      ),
    ),
  );
  await tester.pumpAndSettle();

  expect(requested, [_ytMq, _ytMaxres]);
  expect(find.byKey(const Key('itemImage')), findsOneWidget);
  expect(find.byKey(const Key('imageLoadError')), findsNothing);
  expect(errorEvents, isNot(contains(true)));
}

Future<void> _testCorruptBytesFallback(WidgetTester tester) async {
  final requested = <String>[];
  final evicted = <String>[];
  await tester.pumpWidget(
    _wrap(
      MediaImageView(
        image: const MediaImage.url(_ytMaxres),
        cacheWidth: 220,
        urlLoader: (url) async {
          requested.add(url);
          if (url == _ytMq) {
            return Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0, 1, 2, 3]);
          }
          return _tinyPng;
        },
        urlEvictor: (url) async => evicted.add(url),
        placeholder: const SizedBox(key: Key('ph')),
      ),
    ),
  );
  await tester.pumpAndSettle();

  expect(requested, [_ytMq, _ytMaxres]);
  expect(evicted, [_ytMq]);
  expect(find.byKey(const Key('itemImage')), findsOneWidget);
}

Future<void> _testTimeoutFallsBackToOriginalUrl(WidgetTester tester) async {
  final requested = <String>[];
  final errorEvents = <bool>[];
  final mqStall = Completer<Uint8List?>();
  await tester.pumpWidget(
    _wrap(
      MediaImageView(
        image: const MediaImage.url(_ytMaxres),
        cacheWidth: 220,
        loadTimeout: const Duration(milliseconds: 500),
        showRetryOnError: true,
        onErrorChanged: errorEvents.add,
        urlLoader: (url) {
          requested.add(url);
          if (url == _ytMq) return mqStall.future;
          return Future<Uint8List?>.value(_tinyPng);
        },
        placeholder: const SizedBox(key: Key('ph')),
      ),
    ),
  );
  await tester.pump();
  expect(requested, [_ytMq]);

  // Timeout fires on stalled downscaled URL -> should fall back to original URL instead of showing retry error.
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();

  expect(requested, [_ytMq, _ytMaxres]);
  expect(find.byKey(const Key('itemImage')), findsOneWidget);
  expect(find.byKey(const Key('imageRetryButton')), findsNothing);
  expect(errorEvents, isNot(contains(true)));
}

Future<void> _testRetryResetsFallbackWithoutLoop(WidgetTester tester) async {
  final requested = <String>[];
  final errorEvents = <bool>[];
  var failOriginal = true;
  await tester.pumpWidget(
    _wrap(
      SizedBox(
        width: 220,
        height: 160,
        child: MediaImageView(
          image: const MediaImage.url(_ytMaxres),
          cacheWidth: 220,
          showRetryOnError: true,
          onErrorChanged: errorEvents.add,
          urlLoader: (url) async {
            requested.add(url);
            if (url == _ytMq) return null;
            return failOriginal ? null : _tinyPng;
          },
          urlEvictor: (_) async {},
          placeholder: const SizedBox(key: Key('ph')),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  expect(requested, [_ytMq, _ytMaxres]);
  expect(errorEvents, contains(true));
  expect(find.byKey(const Key('imageRetryButton')), findsOneWidget);

  failOriginal = false;
  await tester.tap(find.byKey(const Key('imageRetryButton')));
  await tester.pumpAndSettle();

  expect(requested, [_ytMq, _ytMaxres, _ytMq, _ytMaxres]);
  expect(find.byKey(const Key('itemImage')), findsOneWidget);
  expect(errorEvents.last, isFalse);
}

Future<void> _testCacheWidthThresholdResetsFallback(WidgetTester tester) async {
  final requested = <String>[];
  var failMq = true;

  Widget buildView({required String url, required int cacheWidth}) => _wrap(
        MediaImageView(
          image: MediaImage.url(url),
          cacheWidth: cacheWidth,
          urlLoader: (u) async {
            requested.add(u);
            if (u == _ytMq && failMq) return null;
            return _tinyPng;
          },
          placeholder: const SizedBox(key: Key('ph')),
        ),
      );

  await tester.pumpWidget(buildView(url: _ytMaxres, cacheWidth: 220));
  await tester.pumpAndSettle();
  expect(requested, [_ytMq, _ytMaxres]);

  // Updating cacheWidth resets fallback state and tries mqdefault again.
  failMq = false;
  await tester.pumpWidget(buildView(url: _ytMaxres, cacheWidth: 240));
  await tester.pumpAndSettle();
  expect(requested, [_ytMq, _ytMaxres, _ytMq]);

  // Crossing > 480 threshold switches to maxresdefault.jpg.
  await tester.pumpWidget(buildView(url: _ytMaxres, cacheWidth: 640));
  await tester.pumpAndSettle();
  expect(requested, [_ytMq, _ytMaxres, _ytMq, _ytMaxres]);
}

Future<void> _testFittedCoverCapsAndIntrinsicHeight(WidgetTester tester) async {
  await tester.pumpWidget(
    _wrap(
      const IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 220,
              child: FittedCover(
                key: Key('cappedCover'),
                image: MediaImage.url(_ytMaxres),
                label: 'Wide Activity',
                aspectRatio: 16 / 10,
                maxHeight: 160,
                maxWidth: 220,
              ),
            ),
            SizedBox(
              width: 300,
              child: FittedCover(
                key: Key('defaultBoundCover'),
                image: MediaImage.url(_ytMaxres),
                label: 'Default Bound Cover',
                aspectRatio: 4 / 3,
                maxHeight: 280,
              ),
            ),
          ],
        ),
      ),
      size: const Size(1280, 800),
      dpr: 1.0,
    ),
  );
  await tester.pump();
  expect(tester.takeException(), isNull);

  final cappedView = tester.widget<MediaImageView>(
    find.descendant(of: find.byKey(const Key('cappedCover')), matching: find.byType(MediaImageView)),
  );
  expect(cappedView.cacheWidth, 220);
  expect(downscaleYoutubeThumbnailUrl(cappedView.image.url, targetPhysicalPx: cappedView.cacheWidth), _ytMq);

  final defaultBoundView = tester.widget<MediaImageView>(
    find.descendant(of: find.byKey(const Key('defaultBoundCover')), matching: find.byType(MediaImageView)),
  );
  expect(defaultBoundView.cacheWidth, 960);
  expect(downscaleYoutubeThumbnailUrl(defaultBoundView.image.url, targetPhysicalPx: defaultBoundView.cacheWidth), _ytMaxres);
}

Future<void> _testFittedCoverWithoutMaxWidthNoUndersample(WidgetTester tester) async {
  await tester.pumpWidget(
    _wrap(
      const SizedBox(
        width: 500,
        child: FittedCover(
          key: Key('wideStretchedCover'),
          image: MediaImage.url(_ytMaxres),
          label: 'Meeting Card Cover',
          aspectRatio: 4 / 3,
          maxHeight: 280,
        ),
      ),
      size: const Size(500, 800),
      dpr: 1.0,
    ),
  );
  await tester.pump();
  expect(tester.takeException(), isNull);

  final view = tester.widget<MediaImageView>(
    find.descendant(of: find.byKey(const Key('wideStretchedCover')), matching: find.byType(MediaImageView)),
  );
  expect(view.cacheWidth, 500);
  expect(downscaleYoutubeThumbnailUrl(view.image.url, targetPhysicalPx: view.cacheWidth), _ytMaxres);
}

Future<void> _testWideActivityCardPassesMaxWidth(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final activity = Activity.fromMap('act-1', const {
    'titleAr': 'نشاط تجريبي',
    'titleEn': 'Sample Activity',
    'category': 'youth',
    'image': {'source': 'url', 'url': _ytMaxres},
  });

  final seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(seed)),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        mediaRepositoryProvider.overrideWithValue(null),
        activitiesProvider.overrideWith((ref) => Stream.value([activity])),
      ],
      child: const MaterialApp(
        locale: Locale('en'),
        supportedLocales: [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ActivitiesPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();

  final wideCard = find.byKey(const ValueKey('activityWideCard-act-1'));
  expect(wideCard, findsOneWidget);

  final cover = tester.widget<FittedCover>(
    find.descendant(of: wideCard, matching: find.byType(FittedCover)),
  );
  expect(cover.maxWidth, 220);

  final view = tester.widget<MediaImageView>(
    find.descendant(of: wideCard, matching: find.byType(MediaImageView)),
  );
  expect(view.cacheWidth, 220);
  expect(downscaleYoutubeThumbnailUrl(view.image.url, targetPhysicalPx: view.cacheWidth), _ytMq);
}
