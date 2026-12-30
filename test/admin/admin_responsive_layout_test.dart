import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/occasion_editor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void _setNarrowRtl(WidgetTester tester, {double width = 320, double height = 844, double textScale = 2.0}) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Admin responsive layout at 320px @ 200% Arabic RTL', () {
    testWidgets('_LinkPickerDialog renders without overflow and preserves custom-link key', (tester) async {
      _setNarrowRtl(tester);
      final repo = TestAdminBackend(initialDocs: {
        'settings/notifications': {'updatedAt': DateTime.utc(2026, 11, 1)},
      });
      await tester.pumpWidget(
        adminTestApp(Scaffold(body: NotificationsAdminSection(repo: repo)), locale: const Locale('ar')),
      );
      await tester.pumpAndSettle();

      final addBtn = find.byKey(const ValueKey('addScheduledPush'));
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      final pickBtn = find.byKey(const ValueKey('pick-link'));
      await tester.ensureVisible(pickBtn);
      await tester.tap(pickBtn);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsOneWidget);
      final customLink = find.byKey(const ValueKey('custom-link'));
      await tester.ensureVisible(customLink);
      expect(customLink, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AdminsScreen._addDialog renders without overflow at 320px @ 200% and scrolls with keyboard insets',
        (tester) async {
      _setNarrowRtl(tester, height: 640);
      final repo = TestAdminBackend(initialCollections: {
        'admins': [
          AdminDoc('owner-1', {'email': 'owner@church.org', 'role': 'owner', 'active': true}),
        ],
      });
      await tester.pumpWidget(adminTestApp(
        Scaffold(body: AdminsScreen(repo: repo, selfUid: 'owner-1')),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final addBtn = find.byKey(const Key('admin-add-admin'));
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsOneWidget);

      // Simulate an open mobile software keyboard taking half the viewport.
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final dialogScrollable = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SingleChildScrollView),
      );
      expect(dialogScrollable, findsAtLeastNWidgets(1));
      await tester.drag(dialogScrollable.first, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('ContactCategoriesScreen stacks bilingual subtype fields vertically at 320px @ 200% with 48x48 remove',
        (tester) async {
      _setNarrowRtl(tester, height: 1200);
      final booking = ContactSettings.defaults.categories.firstWhere((c) => c.subtypes.isNotEmpty);
      final repo = TestAdminBackend(initialDocs: {
        'settings/features': {...FeatureSettings.defaults.toMap(), 'englishEnabled': true},
        'settings/contact': ContactSettings.defaults.toMap(),
      });
      await tester.pumpWidget(
        adminTestApp(Scaffold(body: ContactCategoriesScreen(repo: repo)), locale: const Locale('ar')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final sub = booking.subtypes.first;
      final subAr = find.byKey(ValueKey('subAr-${booking.slot}-${sub.key}-1'));
      final subEn = find.byKey(ValueKey('subEn-${booking.slot}-${sub.key}-1'));
      await tester.scrollUntilVisible(subEn, 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(tester.getTopLeft(subEn).dy, greaterThan(tester.getTopLeft(subAr).dy));
      final actionKey = sub.isProtected
          ? ValueKey('subProtected-${booking.slot}-${sub.key}')
          : ValueKey('removeSub-${booking.slot}-${sub.key}');
      final actionSize = tester.getSize(find.byKey(actionKey));
      expect(actionSize.width, greaterThanOrEqualTo(48));
      expect(actionSize.height, greaterThanOrEqualTo(48));
    });

    testWidgets('CollectionListScreen liturgies toolbar stacks search above wrapped actions at 320px @ 200%',
        (tester) async {
      _setNarrowRtl(tester);
      final repo = TestAdminBackend(initialCollections: {
        'liturgies': [
          AdminDoc('lit-1', {'titleAr': 'القداس الأول', 'days': [5], 'start': '07:00', 'end': '09:00', 'active': true}),
        ],
      });
      final def = collectionById('liturgies')!;
      await tester.pumpWidget(
        adminTestApp(Scaffold(body: CollectionListScreen(repo: repo, def: def)), locale: const Locale('ar')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final search = find.byKey(const Key('admin-search'));
      final selectBtn = find.byKey(const Key('admin-selectMode'));
      final previewBtn = find.byKey(const Key('admin-previewScheduleDate'));
      final openBtn = find.byKey(const Key('admin-openOnSite'));
      expect(search, findsOneWidget);
      expect(selectBtn, findsOneWidget);
      expect(previewBtn, findsOneWidget);
      expect(openBtn, findsOneWidget);

      expect(tester.getTopLeft(selectBtn).dy, greaterThan(tester.getTopLeft(search).dy));
      expect(tester.getSize(previewBtn).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(openBtn).height, greaterThanOrEqualTo(48));
    });

    testWidgets('OccasionThemeEditor stacks season label above full-width dropdown at 320px @ 200%', (tester) async {
      _setNarrowRtl(tester, height: 1200);
      final initial = FeatureSettings.defaults.copyWith(
        occasions: const OccasionConfig(followSeason: true),
      );
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: OccasionThemeEditor(value: initial, onChanged: (_) {}),
            ),
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final seasonMap = find.byKey(const ValueKey('occasions-seasonMap'));
      await tester.ensureVisible(seasonMap);
      await tester.tap(seasonMap);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final seasonRow = find.byKey(const ValueKey('occasions-season-fast'));
      final dropdown = find.byKey(const ValueKey('occasions-season-fast-theme'));
      await tester.ensureVisible(seasonRow);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(dropdown, findsOneWidget);

      final label = find.descendant(of: seasonRow, matching: find.byType(Text)).first;
      expect(tester.getTopLeft(dropdown).dy, greaterThan(tester.getTopLeft(label).dy));
    });

    testWidgets('FeaturesEditor renders all 3 tabs at 320px @ 200% Arabic RTL with zero overflow', (tester) async {
      _setNarrowRtl(tester);
      await tester.pumpWidget(adminTestApp(
        Scaffold(body: FeaturesEditor(initial: FeatureSettings.defaults, onSave: (_) async {})),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Scroll the header so the pinned TabBar sits inside the 320x844 viewport.
      await tester.drag(find.byType(NestedScrollView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      for (final tabKey in const [
        ValueKey('features-tab-sections'),
        ValueKey('features-tab-hero'),
        ValueKey('features-tab-pages'),
      ]) {
        final tab = find.byKey(tabKey);
        await tester.ensureVisible(tab);
        expect(tester.getSize(tab).height, greaterThanOrEqualTo(48));
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'overflow on $tabKey');
      }
    });
  });

  group('FeaturesEditor 3-tab state preservation and validation jump', () {
    testWidgets('preserves unsaved edits across all 3 tabs and jumps to invalid required field on Save',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      FeatureSettings? saved;
      await tester.pumpWidget(adminTestApp(
        Scaffold(body: FeaturesEditor(initial: FeatureSettings.defaults, onSave: (f) async => saved = f)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Tab 1 (Hero & Verse): edit heroTitleAr and switch daily verse to fixed with empty required text.
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('features-heroTitleAr')), 'كنيسة مكسيموس ودوماديوس');
      final fixedChip = find.byKey(const ValueKey('dailyVerse-mode-fixed'));
      for (var i = 0; i < 6 && fixedChip.hitTestable().evaluate().isEmpty; i++) {
        await tester.drag(find.byType(TabBarView), const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      await tester.tap(fixedChip);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('features-verseTextAr')), findsOneWidget);

      // Tab 2 (Pages & Footer): edit footerNoteAr.
      await tester.tap(find.byKey(const ValueKey('features-tab-pages')));
      await tester.pumpAndSettle();
      final footerNote = find.byKey(const ValueKey('footer-noteAr'));
      for (var i = 0; i < 6 && footerNote.hitTestable().evaluate().isEmpty; i++) {
        await tester.drag(find.byType(TabBarView), const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      await tester.enterText(footerNote, 'ملاحظة التذييل');
      await tester.pumpAndSettle();

      // Switch back to Tab 0 (Sections & Layout) and tap Save -> must jump to Tab 1 (invalid required verseTextAr).
      await tester.tap(find.byKey(const ValueKey('features-tab-sections')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();

      expect(saved, isNull);
      final verseText = find.byKey(const ValueKey('features-verseTextAr'));
      for (var i = 0; i < 6 && verseText.hitTestable().evaluate().isEmpty; i++) {
        await tester.drag(find.byType(TabBarView), const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      expect(verseText.hitTestable(), findsOneWidget);
      final heroCtrl = tester.widget<TextFormField>(find.byKey(const ValueKey('features-heroTitleAr'))).controller!;
      expect(heroCtrl.text, 'كنيسة مكسيموس ودوماديوس');

      // Fill required verseTextAr, save, and verify edits from BOTH Tab 1 and Tab 2 persisted.
      await tester.enterText(verseText, 'الرب راعي فلا يعوزني شيء');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.heroTitleAr, 'كنيسة مكسيموس ودوماديوس');
      expect(saved!.dailyVerse.mode, DailyVerseConfig.fixed);
      expect(saved!.dailyVerse.textAr, 'الرب راعي فلا يعوزني شيء');
      expect(saved!.footer.noteAr, 'ملاحظة التذييل');
    });
  });
}
