import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/appearance_editor.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Split admin features into focused domain screens', () {
    test('AdminGroup.announcements displays alerts, banner, and app; AdminGroup.pages displays features and appearance',
        () {
      for (final role in [AdminRoles.editor, AdminRoles.owner]) {
        final dests = adminDestinations(role);
        final announcements = dests.where((d) => d.group == AdminGroup.announcements).map((d) => d.id).toList();
        expect(announcements, ['alerts', 'banner', 'app']);

        final pages = dests.where((d) => d.group == AdminGroup.pages).map((d) => d.id).toList();
        expect(pages, ['features', 'appearance', 'pages', 'categories']);
      }
    });

    test('featuresSaveWrites scoped to bannerFeatureRevisionKeys writes only changed banner keys', () {
      final stored = {
        ...FeatureSettings.defaults.toMap(),
        'theme': 'navy',
        'heroTitleAr': 'كنيستنا',
      };
      final next = FeatureSettings.fromMap(stored).copyWith(
        bannerEnabled: true,
        bannerAr: 'كل عام وأنتم بخير',
        bannerLink: '/mass-schedule',
      );
      final writes = featuresSaveWrites(next, stored, allowedKeys: bannerFeatureRevisionKeys);
      expect(writes, hasLength(1));
      expect(writes.single, {
        'bannerEnabled': true,
        'bannerAr': 'كل عام وأنتم بخير',
        'bannerLink': '/mass-schedule',
      });
    });

    test('featuresSaveWrites scoped to appearanceFeatureRevisionKeys chunks occasions and themeColors cleanly', () {
      final stored = FeatureSettings.defaults.toMap();
      final next = FeatureSettings.fromMap(stored).copyWith(
        theme: 'navy',
        heroSeasonTint: false,
        occasions: OccasionConfig.defaults.copyWith(auto: true),
      );
      final writes = featuresSaveWrites(next, stored, allowedKeys: appearanceFeatureRevisionKeys);
      expect(writes, hasLength(2));
      expect(writes[0], {'theme': 'navy', 'heroSeasonTint': false});
      expect(writes[1].keys, ['occasions']);
    });

    testWidgets('BannerScreen writes only banner keys to settings/features and has no idle FAB', (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/features': {
          ...FeatureSettings.defaults.toMap(),
          'theme': 'navy',
          'heroTitleAr': 'العنوان المحفوظ',
          'updatedAt': DateTime.utc(2026, 11, 1),
        },
      });

      await tester.pumpWidget(adminTestApp(Scaffold(body: BannerScreen(repo: repo)), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      // Clean state: no idle FAB, UnsavedBar hidden.
      expect(find.byKey(const Key('features-save-idle')), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byKey(const Key('features-save')), findsNothing);

      // Toggle banner on and enter text.
      await tester.tap(find.byKey(const ValueKey('features-bannerEnabled')));
      await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'مواعيد العيد');
      await tester.enterText(find.byKey(const ValueKey('features-bannerLink')), '/mass-schedule');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('features-save')), findsOneWidget);
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      // Verify only banner keys were sent to settings/features.
      expect(repo.docSaves, hasLength(1));
      expect(repo.docSaves.single.$1, 'settings/features');
      expect(repo.docSaves.single.$2.keys.toSet(), {'bannerEnabled', 'bannerAr', 'bannerLink'});
      expect(repo.docSaves.single.$2['bannerEnabled'], isTrue);
      expect(repo.docSaves.single.$2['bannerAr'], 'مواعيد العيد');
      expect(repo.docSaves.single.$2['bannerLink'], '/mass-schedule');
    });

    testWidgets('FeaturesScreen shows unified Hero including heroImageUrl and omits banner/theme/imageStyles',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/features': {
          ...FeatureSettings.defaults.toMap(),
          'heroTitleAr': 'كنيسة القديسين',
          'updatedAt': DateTime.utc(2026, 11, 1),
        },
        'settings/church': {
          'nameAr': 'كنيسة القديسين',
          'addressAr': 'شارع ٤٥',
          'heroImageUrl': 'https://example.com/old-hero.jpg',
          'updatedAt': DateTime.utc(2026, 11, 1),
        },
      });

      await tester.pumpWidget(adminTestApp(Scaffold(body: FeaturesScreen(repo: repo)), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      // Banner, theme, and image display cards are absent from FeaturesScreen.
      expect(find.byKey(const ValueKey('features-bannerEnabled')), findsNothing);
      expect(find.byKey(const ValueKey('theme-goldenHour')), findsNothing);
      expect(find.byKey(const ValueKey('features-heroSeasonTint')), findsNothing);
      expect(find.byKey(const ValueKey('imageStyle-priests')), findsNothing);
      expect(find.byKey(const Key('features-save-idle')), findsNothing);

      // Unified Hero card contains heroTitleAr and heroImageUrl hydrated from settings/church.
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('features-heroTitleAr')), findsOneWidget);
      final heroUrlField = tester.widget<TextFormField>(find.byKey(const ValueKey('features-heroImageUrl')));
      expect(heroUrlField.controller!.text, 'https://example.com/old-hero.jpg');
      expect(find.byKey(const ValueKey('features-heroImagePreview')), findsOneWidget);

      // Update both heroTitleAr (settings/features) and heroImageUrl (settings/church) in one save.
      await tester.enterText(find.byKey(const ValueKey('features-heroTitleAr')), 'كنيسة مكسيموس ودوماديوس');
      await tester.enterText(find.byKey(const ValueKey('features-heroImageUrl')), 'https://example.com/new-hero.jpg');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      // Both changes appear in the single confirmation diff dialog.
      final diffList = find.byKey(const ValueKey('save-diff-list'));
      expect(diffList, findsOneWidget);
      expect(find.descendant(of: diffList, matching: find.text('صورة الواجهة (رابط)')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      final featuresSave = repo.docSaves.where((e) => e.$1 == 'settings/features').toList();
      final churchSave = repo.docSaves.where((e) => e.$1 == 'settings/church').toList();
      expect(featuresSave, hasLength(1));
      expect(featuresSave.single.$2, {'heroTitleAr': 'كنيسة مكسيموس ودوماديوس'});
      expect(churchSave, hasLength(1));
      expect(churchSave.single.$2, {'heroImageUrl': 'https://example.com/new-hero.jpg'});
    });

    testWidgets('AppearanceScreen hosts OccasionThemeEditor (colors collapsed), heroSeasonTint, and imageStyles',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/features': {
          ...FeatureSettings.defaults.toMap(),
          'updatedAt': DateTime.utc(2026, 11, 1),
        },
      });

      await tester.pumpWidget(adminTestApp(Scaffold(body: AppearanceScreen(repo: repo)), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('features-save-idle')), findsNothing);
      expect(find.byKey(const ValueKey('theme-goldenHour')), findsOneWidget);
      expect(find.byKey(const ValueKey('occasions-followSeason')), findsOneWidget);
      expect(find.byKey(const ValueKey('features-heroSeasonTint')), findsOneWidget);
      expect(find.byKey(const ValueKey('imageStyle-priests')), findsOneWidget);

      // Custom #RRGGBB color inputs are collapsed by default.
      expect(find.byKey(const ValueKey('occasions-colors')), findsOneWidget);
      expect(find.byKey(const ValueKey('occasions-hex-primary')), findsNothing);
    });

    testWidgets('reverting a text edit clears dirty state, hides UnsavedBar, and allows navigation without dialog',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/features': {
          ...FeatureSettings.defaults.toMap(),
          'heroSubtitleAr': 'النص الأصلي',
          'bannerAr': 'إعلان قديم',
          'updatedAt': DateTime.utc(2026, 11, 1),
        },
      });

      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repo,
            uid: 'u1',
            email: 'editor@church.org',
            role: AdminRoles.editor,
            initial: 'features',
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();

      // Edit heroSubtitleAr -> dirty becomes true, UnsavedBar appears.
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('features-heroSubtitleAr')), 'تعديل مؤقت');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('features-save')), findsOneWidget);

      // Restore original text -> dirty becomes false, UnsavedBar hides.
      await tester.enterText(find.byKey(const ValueKey('features-heroSubtitleAr')), 'النص الأصلي');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('features-save')), findsNothing);

      // Navigating via sidebar to Top banner triggers NO discard dialog!
      await tester.tap(find.byKey(const ValueKey('nav-banner')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(BannerScreen), findsOneWidget);

      // Same dirty-revert check on BannerScreen.
      await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان جديد');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('features-save')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان قديم');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('features-save')), findsNothing);

      // Navigate to AppearanceScreen with no discard dialog.
      await tester.tap(find.byKey(const ValueKey('nav-appearance')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(AppearanceScreen), findsOneWidget);
    });

    for (final width in [320.0, 400.0, 1400.0]) {
      for (final locale in [const Locale('ar'), const Locale('en')]) {
        testWidgets('BannerScreen, AppearanceScreen, and FeaturesScreen have zero overflow at ${width.toInt()}px @ 200% (${locale.languageCode})',
            (tester) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final repo = TestAdminBackend(initialDocs: {
            'settings/features': {
              ...FeatureSettings.defaults.toMap(),
              'updatedAt': DateTime.utc(2026, 11, 1),
            },
            'settings/church': {
              'nameAr': 'كنيسة القديسين',
              'addressAr': 'شارع ٤٥',
              'heroImageUrl': 'https://example.com/hero.jpg',
              'updatedAt': DateTime.utc(2026, 11, 1),
            },
          });

          for (final screen in [
            BannerScreen(repo: repo),
            AppearanceScreen(repo: repo),
            FeaturesScreen(repo: repo),
          ]) {
            await tester.pumpWidget(adminTestApp(Scaffold(body: screen), locale: locale));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '${screen.runtimeType} ${width.toInt()}px ${locale.languageCode}');
          }
        });
      }
    }

    testWidgets('late settings/church load while dirty reconciles after save and after discard', (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // 1. Reconcile after saving settings/features when settings/church loaded late.
      final churchCtrl1 = StreamController<AdminDoc?>.broadcast();
      addTearDown(churchCtrl1.close);
      final repo1 = _StreamingChurchBackend(
        churchStream: churchCtrl1.stream,
        initialDocs: {
          'settings/features': {
            ...FeatureSettings.defaults.toMap(),
            'heroTitleAr': 'العنوان القديم',
            'updatedAt': DateTime.utc(2026, 11, 1),
          },
        },
      );

      await tester.pumpWidget(adminTestApp(Scaffold(body: FeaturesScreen(repo: repo1)), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      // Edit heroTitleAr before settings/church emits -> form becomes dirty.
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('features-heroTitleAr')), 'العنوان الجديد');
      await tester.pumpAndSettle();

      // Now settings/church loads late while dirty.
      churchCtrl1.add(AdminDoc('church', {
        'heroImageUrl': 'https://example.com/late-after-save.jpg',
        'updatedAt': DateTime.utc(2026, 11, 1, 12),
      }));
      await tester.pumpAndSettle();

      // Save heroTitleAr (heroImageUrl was untouched).
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      // After save, the late heroImageUrl must be reconciled into the field (not blank/stale).
      final heroField1 = tester.widget<TextFormField>(find.byKey(const ValueKey('features-heroImageUrl')));
      expect(heroField1.controller!.text, 'https://example.com/late-after-save.jpg');
      expect(repo1.docSaves.where((e) => e.$1 == 'settings/church'), isEmpty);

      // Dismiss the Saved SnackBar before mounting the second scenario.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 2. Reconcile after discarding edits when settings/church loaded late.
      final churchCtrl2 = StreamController<AdminDoc?>.broadcast();
      addTearDown(churchCtrl2.close);
      final repo2 = _StreamingChurchBackend(
        churchStream: churchCtrl2.stream,
        initialDocs: {
          'settings/features': {
            ...FeatureSettings.defaults.toMap(),
            'heroTitleAr': 'العنوان القديم',
            'updatedAt': DateTime.utc(2026, 11, 1),
          },
        },
      );

      await tester.pumpWidget(adminTestApp(Scaffold(body: FeaturesScreen(repo: repo2)), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('features-heroTitleAr')), 'تعديل سيتم إلغاؤه');
      await tester.pumpAndSettle();

      churchCtrl2.add(AdminDoc('church', {
        'heroImageUrl': 'https://example.com/late-after-discard.jpg',
        'updatedAt': DateTime.utc(2026, 11, 1, 13),
      }));
      await tester.pumpAndSettle();

      // Tap Discard in UnsavedBar and confirm.
      await tester.tap(find.byKey(const Key('unsaved-bar-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();

      final heroField2 = tester.widget<TextFormField>(find.byKey(const ValueKey('features-heroImageUrl')));
      expect(heroField2.controller!.text, 'https://example.com/late-after-discard.jpg');
    });

    testWidgets('standalone FeaturesEditor reconciles initialHeroImageUrl arriving while dirty or saving',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final saveCompleter = Completer<void>();
      Widget buildEditor(String heroUrl) => adminTestApp(
            Scaffold(
              body: FeaturesEditor(
                initial: FeatureSettings.defaults,
                initialHeroImageUrl: heroUrl,
                onSave: (_) => saveCompleter.future,
              ),
            ),
            locale: const Locale('ar'),
          );

      await tester.pumpWidget(buildEditor(''));
      await tester.pumpAndSettle();

      // Edit heroTitleAr and start saving.
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('features-heroTitleAr')), 'عنوان محفوظ');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();

      // While _saving == true, initialHeroImageUrl updates from parent.
      await tester.pumpWidget(buildEditor('https://example.com/arrived-while-saving.jpg'));
      await tester.pump();

      // Complete save -> heroImageUrl reconciles once saving finishes.
      saveCompleter.complete();
      await tester.pumpAndSettle();

      final heroField = tester.widget<TextFormField>(find.byKey(const ValueKey('features-heroImageUrl')));
      expect(heroField.controller!.text, 'https://example.com/arrived-while-saving.jpg');
    });

    testWidgets('remote settings/church update while dirty preserves snapshotted expectedUpdatedAt for concurrency check',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final t1 = DateTime.utc(2026, 11, 1, 10);
      final t2 = DateTime.utc(2026, 11, 1, 11);
      final churchCtrl = StreamController<AdminDoc?>.broadcast();
      addTearDown(churchCtrl.close);

      final repo = _StreamingChurchBackend(
        churchStream: churchCtrl.stream,
        serverChurchUpdatedAt: t1,
        initialDocs: {
          'settings/features': {
            ...FeatureSettings.defaults.toMap(),
            'updatedAt': t1,
          },
        },
      );

      await tester.pumpWidget(adminTestApp(Scaffold(body: FeaturesScreen(repo: repo)), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      // Initial settings/church arrives at t1.
      churchCtrl.add(AdminDoc('church', {
        'heroImageUrl': 'https://example.com/v1.jpg',
        'updatedAt': t1,
      }));
      await tester.pumpAndSettle();

      // Admin A starts editing heroImageUrl (form becomes dirty).
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('features-heroImageUrl')), 'https://example.com/admin-a.jpg');
      await tester.pumpAndSettle();

      // Remote Admin B updates settings/church to t2 while Admin A has unsaved edits.
      repo.serverChurchUpdatedAt = t2;
      churchCtrl.add(AdminDoc('church', {
        'heroImageUrl': 'https://example.com/admin-b.jpg',
        'updatedAt': t2,
      }));
      await tester.pumpAndSettle();

      // Admin A tries to save -> must pass expectedUpdatedAt == t1 and hit StaleDocumentException.
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo.churchExpectedUpdatedAts, [t1]);
      expect(repo.docSaves.where((e) => e.$1 == 'settings/church'), isEmpty);

      // Dismiss the error SnackBar so UnsavedBar is unobstructed.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Admin A discards edits -> field reconciles to Admin B's v2 and snapshot advances to t2.
      await tester.tap(find.byKey(const Key('unsaved-bar-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();

      final heroField = tester.widget<TextFormField>(find.byKey(const ValueKey('features-heroImageUrl')));
      expect(heroField.controller!.text, 'https://example.com/admin-b.jpg');

      // Subsequent edit now uses expectedUpdatedAt == t2 and succeeds.
      await tester.enterText(find.byKey(const ValueKey('features-heroImageUrl')), 'https://example.com/admin-a-v2.jpg');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo.churchExpectedUpdatedAts, [t1, t2]);
      expect(repo.docSaves.where((e) => e.$1 == 'settings/church'), hasLength(1));
    });

    testWidgets(
      'AppearanceScreen reads current widget.onSave after confirmSaveDiff when matching echo advances updatedAt',
      _testAppearanceDeferredOnSaveAfterEcho,
    );
    testWidgets(
      'BannerScreen reads current widget.onSave after confirmSaveDiff when matching echo advances updatedAt',
      _testBannerDeferredOnSaveAfterEcho,
    );
  });
}

Future<void> _testAppearanceDeferredOnSaveAfterEcho(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final t0 = DateTime.utc(2026, 11, 1, 10);
  final t1 = DateTime.utc(2026, 11, 1, 11);
  final repo = _StrictFeaturesDocBackend(initialDocs: {
    'settings/features': {
      ...FeatureSettings.defaults.toMap(),
      'theme': 'goldenHour',
      'heroSeasonTint': true,
      'updatedAt': t0,
    },
  });
  addTearDown(repo.dispose);

  await tester.pumpWidget(adminTestApp(Scaffold(body: AppearanceScreen(repo: repo)), locale: const Locale('ar')));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('theme-navy')));
  await tester.tap(find.byKey(const ValueKey('features-heroSeasonTint')));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('features-save')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('save-diff-list')), findsOneWidget);

  // While confirmSaveDiff is open, another admin saves one matching edit (`heroSeasonTint: false`).
  repo.emitDoc('settings/features', {
    ...repo.docs['settings/features']!,
    'heroSeasonTint': false,
    'updatedAt': t1,
  });
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('confirm-ok')));
  await tester.pumpAndSettle();

  expect(repo.saveDocFreshExpectedAts, [t1]);
  expect(repo.docs['settings/features']!['theme'], 'navy');
  expect(find.byType(SnackBar), findsOneWidget);
}

Future<void> _testBannerDeferredOnSaveAfterEcho(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final t0 = DateTime.utc(2026, 11, 1, 10);
  final t1 = DateTime.utc(2026, 11, 1, 11);
  final repo = _StrictFeaturesDocBackend(initialDocs: {
    'settings/features': {
      ...FeatureSettings.defaults.toMap(),
      'bannerEnabled': false,
      'bannerAr': '',
      'updatedAt': t0,
    },
  });
  addTearDown(repo.dispose);

  await tester.pumpWidget(adminTestApp(Scaffold(body: BannerScreen(repo: repo)), locale: const Locale('ar')));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('features-bannerEnabled')));
  await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان العيد');
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('features-save')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('save-diff-list')), findsOneWidget);

  // While confirmSaveDiff is open, another admin saves the matching `bannerEnabled: true`.
  repo.emitDoc('settings/features', {
    ...repo.docs['settings/features']!,
    'bannerEnabled': true,
    'updatedAt': t1,
  });
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('confirm-ok')));
  await tester.pumpAndSettle();

  expect(repo.saveDocFreshExpectedAts, [t1]);
  expect(repo.docs['settings/features']!['bannerAr'], 'إعلان العيد');
  expect(find.byType(SnackBar), findsOneWidget);
}

class _StrictFeaturesDocBackend extends StreamingDocBackend {
  final List<DateTime?> saveDocFreshExpectedAts = [];

  _StrictFeaturesDocBackend({super.initialDocs});

  @override
  Future<DateTime?> saveDocFresh(
    String path,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
  }) async {
    saveDocFreshExpectedAts.add(expectedUpdatedAt);
    final current = docs[path];
    if (isStaleDoc(current, expectedExists: current != null, expectedUpdatedAt: expectedUpdatedAt)) {
      throw StaleDocumentException(path);
    }
    final nextAt = (expectedUpdatedAt ?? DateTime.utc(2026, 11, 1)).add(const Duration(minutes: 1));
    await super.saveDoc(path, {...data, 'updatedAt': nextAt});
    return nextAt;
  }
}

class _StreamingChurchBackend extends TestAdminBackend {
  final Stream<AdminDoc?> churchStream;
  DateTime? serverChurchUpdatedAt;
  final List<DateTime?> churchExpectedUpdatedAts = [];

  _StreamingChurchBackend({
    required this.churchStream,
    this.serverChurchUpdatedAt,
    super.initialDocs,
  });

  @override
  Stream<AdminDoc?> watchDoc(String path) => path == 'settings/church' ? churchStream : super.watchDoc(path);

  @override
  Future<DateTime?> saveDocFresh(
    String path,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
  }) async {
    if (path == 'settings/church') {
      churchExpectedUpdatedAts.add(expectedUpdatedAt);
      if (serverChurchUpdatedAt != null && expectedUpdatedAt != serverChurchUpdatedAt) {
        throw StaleDocumentException(path);
      }
    }
    return super.saveDocFresh(path, data, expectedUpdatedAt: expectedUpdatedAt, allowCreate: allowCreate);
  }
}
