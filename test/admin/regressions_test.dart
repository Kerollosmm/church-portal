import 'dart:async';

import 'package:firebase_core/firebase_core.dart';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/admin/assistant_admin.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('PR #83 follow-up fixes and regressions', () {
    testWidgets('CollectionListScreen(categories) creates a new category from scratch (englishEnabled: false and true)', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      for (final englishEnabled in [false, true]) {
        final repo = TestAdminBackend(
          initialCollections: {
            'categories': [],
            'entries': [],
            'pages': [],
          },
          initialDocs: {
            'settings/features': {'englishEnabled': englishEnabled},
          },
        );

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(repo: repo, def: collectionById('categories')!),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Tap Add
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();

        // Fill Arabic name
        await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'رحلات الشباب');
        await tester.pumpAndSettle();

        // Tap Save
        await tester.tap(find.byKey(const Key('editor-save-top')));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(repo.savedDocs, isNotEmpty);
        final saved = repo.savedDocs.last.data;

        expect(saved['nameAr'], 'رحلات الشباب');
        expect(saved['slug'], 'rhlat-alshbab');
        expect(saved['icon'], 'star');
        expect(saved['showInNav'], isTrue);
        expect(saved['visible'], isTrue);
        expect(saved['order'], isNull);
        expect(saved['nameEn'], '');
        expect(saved['introEn'], '');
        expect(saved['introAr'], '');
        expect(saved.containsKey('imageStyle'), isFalse);
      }
    });

    testWidgets('DocEditor surfaces Firebase error code when repo.save throws FirebaseException', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = PermissionDeniedBackend();
      final catDef = collectionById('categories')!;

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: DocEditor(
            title: 'إضافة فسم',
            fields: catDef.fields,
            def: catDef,
            popOnSave: true,
            onSave: (data) => repo.save('categories', null, data),
            newDefaults: const {
              'nameAr': 'قسم ممنوع',
            },
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('editor-save-top')));
      await tester.pumpAndSettle();

      final errorBanner = find.byKey(const Key('editor-save-error'));
      expect(errorBanner, findsOneWidget);
      expect(find.descendant(of: errorBanner, matching: find.textContaining('permission-denied')), findsOneWidget);

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.descendant(of: find.byType(SnackBar), matching: find.textContaining('permission-denied')), findsOneWidget);
    });

    testWidgets('CollectionListScreen Undo SnackBar auto-dismisses after 10 seconds cleanly', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'liturgies': [
          AdminDoc('lit-1', {
            'titleAr': 'قداس الأحد',
            'weekday': 7,
            'start': '06:30',
            'end': '08:30',
            'visible': true,
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('liturgies')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final deleteBtn = find.byKey(const ValueKey('delete-lit-1'));
      expect(deleteBtn, findsOneWidget);
      await confirmDeleteTap(tester, deleteBtn);
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, 'تراجع'), findsOneWidget);

      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
      expect(find.widgetWithText(SnackBarAction, 'تراجع'), findsNothing);
      expect(find.text('تراجع'), findsNothing);
    });

    testWidgets('Empty heading block validation fails, summary expands collapsed block on tap, filling text allows save to succeed', (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      final pagesDef = collectionById('pages')!;
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: DocEditor(
            title: 'صفحة جد،دة',
            fields: pagesDef.fields,
            def: pagesDef,
            popOnSave: true,
            onSave: (d) async => saved = d,
            newDefaults: const {
              'titleAr': 'صفحة تجريبية',
              'blocks': [
                'heading',
                'paragraphفقرة نصية',
              ],
            },
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Tap Save -> fails because heading textAr is empty
      await tester.tap(find.byKey(const Key('editor-save-top')));
      await tester.pumpAndSettle();

      expect(saved, isNull);
      final errorSummary = find.byKey(const Key('editor-error-summary'));
      expect(errorSummary, findsOneWidget);

      // Tap the error entry in summary
      final errorEntry = find.descendant(of: errorSummary, matching: find.byType(InkWell)).first;
      await tester.tap(errorEntry);
      await tester.pumpAndSettle();

      // Heading block (row 0) should now be expanded!
      final textArFields = find.byKey(const ValueKey('field-textAr'));
      expect(textArFields, findsWidgets);
      await tester.enterText(textArFields.first, 'عنوان رئيسي');
      await tester.pumpAndSettle();

      // Tap Save again -> should succeed!
      await tester.tap(find.byKey(const Key('editor-save-top')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      final savedBlocks = saved!['blocks'] as List;
      expect(savedBlocks.first, contains('عنوان رئيسي'));
    });
  });

  group('Audit #158: formatted stream errors & AssistantSwitches error state', () {
    testWidgets('ContactCategoriesScreen, FeaturesScreen, and AdvancedOwnerScreen format stream errors with formatAdminError',
        (tester) async {
      final err = FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Missing permissions');

      final contactRepo = SilentOverviewBackend(
        onWatchDoc: (path) => path == 'settings/contact' ? Stream<AdminDoc?>.error(err) : null,
      );
      await tester.pumpWidget(adminTestApp(Scaffold(body: ContactCategoriesScreen(repo: contactRepo))));
      await tester.pumpAndSettle();
      expect(find.text('[permission-denied] Missing permissions'), findsOneWidget);

      final featuresRepo = SilentOverviewBackend(
        onWatchDoc: (path) => path == 'settings/features' ? Stream<AdminDoc?>.error(err) : null,
      );
      await tester.pumpWidget(adminTestApp(Scaffold(body: FeaturesScreen(repo: featuresRepo))));
      await tester.pumpAndSettle();
      expect(find.text('[permission-denied] Missing permissions'), findsOneWidget);

      final advRepo = SilentOverviewBackend(
        onWatchDoc: (path) => path == 'settings/features' ? Stream<AdminDoc?>.error(err) : null,
      );
      await tester.pumpWidget(
        adminTestApp(Scaffold(body: AdvancedOwnerScreen(repo: advRepo, onSendTestError: () async => true))),
      );
      await tester.pumpAndSettle();
      expect(find.text('[permission-denied] Missing permissions'), findsOneWidget);
    });

    testWidgets('AssistantSwitches shows error state with retry on stream error instead of default ON/OFF switches',
        (tester) async {
      var failFeatures = true;
      final repo = SilentOverviewBackend(
        initialDocs: {
          'settings/church': {'assistantEnabled': true},
          'settings/features': {
            'sections': {'assistant': false},
          },
        },
        onWatchDoc: (path) {
          if (path == 'settings/features' && failFeatures) {
            return Stream<AdminDoc?>.error(
              FirebaseException(plugin: 'cloud_firestore', code: 'unavailable', message: 'Backend offline'),
            );
          }
          return null;
        },
      );

      await tester.pumpWidget(adminTestApp(Scaffold(body: AssistantSwitches(repo: repo))));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('assistantSwitchesError')), findsOneWidget);
      expect(find.text('[unavailable] Backend offline'), findsOneWidget);
      expect(find.byKey(const Key('assistantSectionSwitch')), findsNothing);
      expect(find.byKey(const Key('assistantEnabledSwitch')), findsNothing);

      // Retry after stream recovers renders switches with actual values (section=false, enabled=true).
      failFeatures = false;
      await tester.tap(find.byKey(const Key('assistantSwitchesRetry')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('assistantSwitchesError')), findsNothing);
      final sectionSwitch = tester.widget<AdminStateSwitch>(find.byKey(const Key('assistantSectionSwitch')));
      final enabledSwitch = tester.widget<AdminStateSwitch>(find.byKey(const Key('assistantEnabledSwitch')));
      expect(sectionSwitch.value, isFalse);
      expect(enabledSwitch.value, isTrue);
    });
  });
}
