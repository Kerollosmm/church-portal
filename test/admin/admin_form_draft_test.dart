import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:church_portal/ui/admin/admin_form_draft.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/appearance_editor.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/unsaved_bar.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _MemoryDraftStorage implements DraftKeyValueStorage {
  final Map<String, String> data = {};

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) => data[key] = value;

  @override
  void removeItem(String key) => data.remove(key);

  @override
  List<String> keys() => data.keys.toList();
}

void main() {
  setUpAll(registerAdminStrings);

  group('AdminDraftRestoreBanner Arabic RTL layout', () {
    for (final viewport in const [
      ('mobile-320', Size(320, 640)),
      ('mobile-390', Size(390, 844)),
      ('desktop-1280', Size(1280, 800)),
    ]) {
      testWidgets('renders Arabic RTL without overflow on ${viewport.$1}', (tester) async {
        tester.view.physicalSize = viewport.$2;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var restored = 0;
        var discarded = 0;
        await tester.pumpWidget(
          adminTestApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: AdminDraftRestoreBanner(
                  onRestore: () => restored++,
                  onDiscard: () => discarded++,
                ),
              ),
            ),
            locale: const Locale('ar'),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
        expect(find.text('وجدنا مسودة غير محفوظة من جلستك الأخيرة. هل تريد استرجاعها؟'), findsOneWidget);
        expect(find.text('استرجاع المسودة'), findsOneWidget);
        expect(find.text('تجاهل المسودة'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
        await tester.pump();
        expect(restored, 1);

        await tester.tap(find.byKey(const ValueKey('draft-discard-btn')));
        await tester.pump();
        expect(discarded, 1);
      });
    }
  });

  group('Standalone admin form draft recovery', () {
    testWidgets('BannerEditor persists on debounce & beforeunload, restores with dirty state, and clears on save/discard', (tester) async {
      final storage = _MemoryDraftStorage();
      final store = AdminDraftStore(storage: storage);
      const initial = FeatureSettings(bannerEnabled: false, bannerAr: 'قديم');

      await tester.pumpWidget(
        adminTestApp(
          BannerEditor(
            initial: initial,
            onSave: (_) async {},
            draftStore: store,
            draftUid: 'u-banner',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان عيد القيامة');
      await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

      final key = formDraftStorageKey('u-banner', 'banner_editor');
      expect(storage.data.containsKey(key), isTrue);
      expect(storage.data[key], contains('إعلان عيد القيامة'));

      // Also verify beforeunload flush updates draft immediately before debounce fires.
      await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان محدّث قبل الإغلاق');
      await tester.pump();
      debugTriggerBeforeUnload();
      expect(storage.data[key], contains('إعلان محدّث قبل الإغلاق'));

      // Simulate reload: remount editor with same Firestore baseline.
      await tester.pumpWidget(
        adminTestApp(
          BannerEditor(
            key: const ValueKey('reloaded-banner'),
            initial: initial,
            onSave: (_) async {},
            draftStore: store,
            draftUid: 'u-banner',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
      expect(tester.widget<UnsavedBar>(find.byType(UnsavedBar)).dirty, isFalse);

      await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
      expect(find.text('إعلان محدّث قبل الإغلاق'), findsWidgets);
      expect(tester.widget<UnsavedBar>(find.byType(UnsavedBar)).dirty, isTrue);

      // Save clears draft from storage.
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      // Confirm save diff dialog.
      final confirmBtn = find.byKey(const ValueKey('confirm-ok'));
      if (confirmBtn.evaluate().isNotEmpty) {
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();
      }
      expect(storage.data.containsKey(key), isFalse);
    });

    testWidgets('AppearanceEditor persists on debounce and restores with dirty state', (tester) async {
      final storage = _MemoryDraftStorage();
      final store = AdminDraftStore(storage: storage);
      const initial = FeatureSettings(heroSeasonTint: true);

      await tester.pumpWidget(
        adminTestApp(
          AppearanceEditor(
            initial: initial,
            onSave: (_) async {},
            draftStore: store,
            draftUid: 'u-appearance',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      final tintSwitch = find.byKey(const ValueKey('features-heroSeasonTint'));
      await tester.scrollUntilVisible(tintSwitch, 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(tintSwitch);
      await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

      final key = formDraftStorageKey('u-appearance', 'appearance_editor');
      expect(storage.data.containsKey(key), isTrue);

      // Simulate reload.
      await tester.pumpWidget(
        adminTestApp(
          AppearanceEditor(
            key: const ValueKey('reloaded-appearance'),
            initial: initial,
            onSave: (_) async {},
            draftStore: store,
            draftUid: 'u-appearance',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
      await tester.pumpAndSettle();

      expect(tester.widget<UnsavedBar>(find.byType(UnsavedBar)).dirty, isTrue);
      final state = tester.state<AppearanceEditorState>(find.byType(AppearanceEditor));
      expect(state.collect().heroSeasonTint, isFalse);
    });

    testWidgets('FeaturesEditor persists allow-listed fields only, excludes heroImageUrl, and restores dirty', (tester) async {
      final storage = _MemoryDraftStorage();
      final store = AdminDraftStore(storage: storage);
      const initial = FeatureSettings(heroTitleAr: 'كنيسة القديسين');

      await tester.pumpWidget(
        adminTestApp(
          FeaturesEditor(
            initial: initial,
            initialHeroImageUrl: '/media/orig.webp',
            onSave: (_) async {},
            draftStore: store,
            draftUid: 'u-features',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      final heroTitleField = find.byKey(const ValueKey('features-heroTitleAr'));
      await tester.scrollUntilVisible(heroTitleField, 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.enterText(heroTitleField, 'عنوان جديد للكنيسة');
      final heroImgField = find.byKey(const ValueKey('features-heroImageUrl'));
      await tester.scrollUntilVisible(heroImgField, 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.enterText(heroImgField, '/media/secret-church.webp');
      await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

      final key = formDraftStorageKey('u-features', 'features_editor');
      expect(storage.data.containsKey(key), isTrue);
      expect(storage.data[key], contains('عنوان جديد للكنيسة'));
      // Gate 3: settings/church.heroImageUrl must NEVER be persisted.
      expect(storage.data[key], isNot(contains('heroImageUrl')));
      expect(storage.data[key], isNot(contains('secret-church.webp')));

      // Simulate reload.
      await tester.pumpWidget(
        adminTestApp(
          FeaturesEditor(
            key: const ValueKey('reloaded-features'),
            initial: initial,
            initialHeroImageUrl: '/media/orig.webp',
            onSave: (_) async {},
            draftStore: store,
            draftUid: 'u-features',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
      await tester.pumpAndSettle();

      expect(tester.widget<UnsavedBar>(find.byType(UnsavedBar)).dirty, isTrue);
      final state = tester.state<FeaturesEditorState>(find.byType(FeaturesEditor));
      expect(state.collect().heroTitleAr, 'عنوان جديد للكنيسة');
    });

    testWidgets('ContactCategoriesScreen persists edits, restores with dirty state, and clears on discard', (tester) async {
      final storage = _MemoryDraftStorage();
      final store = AdminDraftStore(storage: storage);
      final repo = TestAdminBackend();

      await tester.pumpWidget(
        adminTestApp(
          ContactCategoriesScreen(
            repo: repo,
            draftStore: store,
            draftUid: 'u-contact',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      final catField = find.byKey(const ValueKey('catLabelAr-c1-1'));
      await tester.ensureVisible(catField);
      await tester.enterText(catField, 'استفسار رعوي معدل');
      await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

      final key = formDraftStorageKey('u-contact', 'contact_admin');
      expect(storage.data.containsKey(key), isTrue);
      expect(storage.data[key], contains('استفسار رعوي معدل'));

      // Simulate reload.
      await tester.pumpWidget(
        adminTestApp(
          ContactCategoriesScreen(
            key: const ValueKey('reloaded-contact'),
            repo: repo,
            draftStore: store,
            draftUid: 'u-contact',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
      await tester.pumpAndSettle();

      expect(find.text('استفسار رعوي معدل'), findsOneWidget);
      expect(tester.widget<UnsavedBar>(find.byType(UnsavedBar)).dirty, isTrue);

      // Remount again and verify Discard removes draft from storage.
      await tester.pumpWidget(
        adminTestApp(
          ContactCategoriesScreen(
            key: const ValueKey('reloaded-contact-2'),
            repo: repo,
            draftStore: store,
            draftUid: 'u-contact',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-discard-btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
      expect(storage.data.containsKey(key), isFalse);
    });

    testWidgets('NotificationsAdminSection persists composer _Draft only, never pushVapidKey, and restores dirty', (tester) async {
      final storage = _MemoryDraftStorage();
      final store = AdminDraftStore(storage: storage);
      final repo = TestAdminBackend(
        initialDocs: {
          'settings/features': {'pushEnabled': true, 'pushVapidKey': 'EXISTING_VAPID_SECRET'},
          'settings/notifications': {'schedule': const []},
        },
      );

      await tester.pumpWidget(
        adminTestApp(
          NotificationsAdminSection(
            repo: repo,
            role: 'owner',
            showTechnical: true,
            draftStore: store,
            draftUid: 'u-notif',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      // Open composer and enter title + body.
      final addBtn = find.byKey(const ValueKey('addScheduledPush'));
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      final titleField = find.byKey(const ValueKey('draft-titleAr'));
      await tester.ensureVisible(titleField);
      await tester.enterText(titleField, 'قداس عيد الميلاد');
      final bodyField = find.byKey(const ValueKey('draft-bodyAr'));
      await tester.ensureVisible(bodyField);
      await tester.enterText(bodyField, 'القداس الساعة 7 مساءً');
      await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

      final key = formDraftStorageKey('u-notif', 'notifications_composer');
      expect(storage.data.containsKey(key), isTrue);
      final raw = storage.data[key]!;
      expect(raw, contains('قداس عيد الميلاد'));
      expect(raw, contains('القداس الساعة 7 مساءً'));
      expect(raw, isNot(contains('pushVapidKey')));
      expect(raw, isNot(contains('EXISTING_VAPID_SECRET')));

      // Simulate reload: remount section and verify restore banner appears in scheduled section.
      await tester.pumpWidget(
        adminTestApp(
          NotificationsAdminSection(
            key: const ValueKey('reloaded-notif'),
            repo: repo,
            role: 'owner',
            showTechnical: true,
            draftStore: store,
            draftUid: 'u-notif',
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      final restoreBanner = find.byKey(const ValueKey('draft-restore-banner'));
      expect(restoreBanner, findsOneWidget);
      await tester.ensureVisible(restoreBanner);
      await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
      expect(find.text('قداس عيد الميلاد'), findsWidgets);
      expect(find.text('القداس الساعة 7 مساءً'), findsWidgets);
      expect(tester.widget<UnsavedGuard>(find.byType(UnsavedGuard)).dirty, isTrue);
    });
  });
}
