import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/ui/widgets/map_embed.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(Widget body, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(body: body),
    );

void main() {
  group('MapInteractionGuard lazy activeChildBuilder facade', () {
    testWidgets('renders static facade initially and defers activeChildBuilder until tapped', (tester) async {
      var activeBuilds = 0;
      await tester.pumpWidget(_wrapApp(
        SizedBox(
          width: 400,
          height: 300,
          child: MapInteractionGuard(
            activeChildBuilder: (_) {
              activeBuilds++;
              return const ColoredBox(key: Key('activeInteractiveMap'), color: Colors.green);
            },
            child: const ColoredBox(key: Key('staticMapFacade'), color: Colors.blue),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(activeBuilds, 0);
      expect(find.byKey(const Key('staticMapFacade')), findsOneWidget);
      expect(find.byKey(const Key('activeInteractiveMap')), findsNothing);
      expect(find.byKey(const Key('mapInteractShield')), findsOneWidget);

      await tester.tap(find.byKey(const Key('mapInteractShield')));
      await tester.pumpAndSettle();

      expect(activeBuilds, 1);
      expect(find.byKey(const Key('activeInteractiveMap')), findsOneWidget);
      expect(find.byKey(const Key('staticMapFacade')), findsNothing);
    });

    testWidgets('unmounts active child on lock button and remounts cleanly on second tap', (tester) async {
      var activeBuilds = 0;
      await tester.pumpWidget(_wrapApp(
        SizedBox(
          width: 400,
          height: 300,
          child: MapInteractionGuard(
            activeChildBuilder: (_) {
              activeBuilds++;
              return const ColoredBox(key: Key('activeInteractiveMap'), color: Colors.green);
            },
            child: const ColoredBox(key: Key('staticMapFacade'), color: Colors.blue),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('mapInteractShield')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('activeInteractiveMap')), findsOneWidget);

      await tester.tap(find.byKey(const Key('mapLockScrollBtn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('activeInteractiveMap')), findsNothing);
      expect(find.byKey(const Key('staticMapFacade')), findsOneWidget);

      await tester.tap(find.byKey(const Key('mapInteractShield')));
      await tester.pumpAndSettle();
      expect(activeBuilds, 2);
      expect(find.byKey(const Key('activeInteractiveMap')), findsOneWidget);
    });

    testWidgets('mounts active child on keyboard Enter activation', (tester) async {
      var activeBuilds = 0;
      await tester.pumpWidget(_wrapApp(
        SizedBox(
          width: 400,
          height: 300,
          child: MapInteractionGuard(
            activeChildBuilder: (_) {
              activeBuilds++;
              return const ColoredBox(key: Key('activeInteractiveMap'), color: Colors.green);
            },
            child: const ColoredBox(key: Key('staticMapFacade'), color: Colors.blue),
          ),
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect(activeBuilds, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(activeBuilds, 1);
      expect(find.byKey(const Key('activeInteractiveMap')), findsOneWidget);
      expect(find.byKey(const Key('mapLockScrollBtn')), findsOneWidget);
    });

    testWidgets('unmounts active child on tap outside TapRegion', (tester) async {
      await tester.pumpWidget(_wrapApp(
        Column(
          children: [
            const SizedBox(width: 200, height: 60, child: ColoredBox(key: Key('outsideArea'), color: Colors.transparent)),
            SizedBox(
              width: 400,
              height: 300,
              child: MapInteractionGuard(
                activeChildBuilder: (_) => const ColoredBox(key: Key('activeInteractiveMap'), color: Colors.green),
                child: const ColoredBox(key: Key('staticMapFacade'), color: Colors.blue),
              ),
            ),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('mapInteractShield')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('activeInteractiveMap')), findsOneWidget);

      await tester.tap(find.byKey(const Key('outsideArea')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('activeInteractiveMap')), findsNothing);
      expect(find.byKey(const Key('staticMapFacade')), findsOneWidget);
    });

    testWidgets('unmounts active child when resetToken changes (e.g. locale switch)', (tester) async {
      var token = 'embed-ar';
      await tester.pumpWidget(_wrapApp(
        StatefulBuilder(
          builder: (context, setState) => Column(
            children: [
              ElevatedButton(
                key: const Key('switchLocaleBtn'),
                onPressed: () => setState(() => token = 'embed-en'),
                child: const Text('Switch'),
              ),
              SizedBox(
                width: 400,
                height: 300,
                child: MapInteractionGuard(
                  resetToken: token,
                  activeChildBuilder: (_) => const ColoredBox(key: Key('activeInteractiveMap'), color: Colors.green),
                  child: const ColoredBox(key: Key('staticMapFacade'), color: Colors.blue),
                ),
              ),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('mapInteractShield')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('activeInteractiveMap')), findsOneWidget);

      await tester.tap(find.byKey(const Key('switchLocaleBtn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('activeInteractiveMap')), findsNothing);
      expect(find.byKey(const Key('staticMapFacade')), findsOneWidget);
      expect(find.byKey(const Key('mapInteractShield')), findsOneWidget);
    });

    for (final width in [320.0, 400.0, 1400.0]) {
      for (final locale in [const Locale('ar'), const Locale('en')]) {
        testWidgets('spaces mapFacadeIcon cleanly above pill at width $width (${locale.languageCode})',
            (tester) async {
          await tester.pumpWidget(_wrapApp(
            Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: width,
                height: 300,
                child: MapInteractionGuard(
                  activeChildBuilder: (_) => const ColoredBox(color: Colors.green),
                  child: const ColoredBox(key: Key('mapLazyBackdrop'), color: Colors.blue),
                ),
              ),
            ),
            locale: locale,
          ));
          await tester.pumpAndSettle();

          final iconFinder = find.byKey(const Key('mapFacadeIcon'));
          final pillLabelFinder = find.text(locale.languageCode == 'ar'
              ? 'اضغط للتفاعل مع الخريطة'
              : 'Click to interact with map');
          expect(iconFinder, findsOneWidget);
          expect(pillLabelFinder, findsOneWidget);
          final iconRect = tester.getRect(iconFinder);
          final pillRect = tester.getRect(pillLabelFinder);
          expect(iconRect.bottom, lessThan(pillRect.top));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('map_embed_web.dart lazy platform view contract', () {
    test('defers registerViewFactory and HtmlElementView to activeChildBuilder and keeps localized title', () {
      final src = File('lib/ui/widgets/map_embed_web.dart').readAsStringSync();
      final buildFnStart = src.indexOf('Widget buildMapView(');
      final buildFnEnd = src.indexOf('\n}', buildFnStart);
      expect(buildFnStart, greaterThanOrEqualTo(0));
      expect(buildFnEnd, greaterThan(buildFnStart));

      final buildMapViewBody = src.substring(buildFnStart, buildFnEnd);
      expect(buildMapViewBody, contains('activeChildBuilder:'));
      expect(buildMapViewBody, contains("Key('mapLazyBackdrop')"));
      expect(buildMapViewBody, isNot(contains('child: fallback')));
      expect(buildMapViewBody, isNot(contains('registerViewFactory')));
      expect(buildMapViewBody, isNot(contains('HtmlElementView')));
      expect(src, contains('registerViewFactory'));
      expect(src, contains('HtmlElementView'));
      expect(src, contains("context.pick('خريطة موقع الكنيسة', 'Church location map')"));
    });

    test('sets credentialless attribute on the keyless Google Maps iframe for COEP isolation', () {
      final src = File('lib/ui/widgets/map_embed_web.dart').readAsStringSync();
      expect(src, contains("..setAttribute('credentialless', '')"));
    });
  });
}
