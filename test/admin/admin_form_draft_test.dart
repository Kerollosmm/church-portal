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

Future<void> _pumpArabic(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(adminTestApp(child, locale: const Locale('ar')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(registerAdminStrings);

  group('AdminDraftRestoreBanner Arabic RTL layout', _registerRestoreBannerTests);
  group('AdminFormDraftHelper lifecycle & save-active guards', _registerHelperGuardTests);

  group('Standalone admin form draft recovery', () {
    testWidgets(
      'BannerEditor persists on debounce & beforeunload, restores with dirty state, and clears on save/discard',
      _testBannerEditorDraftRecovery,
    );
    testWidgets(
      'AppearanceEditor persists on debounce and restores with dirty state',
      _testAppearanceEditorDraftRecovery,
    );
    testWidgets(
      'FeaturesEditor persists allow-listed fields only, excludes heroImageUrl, and restores dirty',
      _testFeaturesEditorDraftRecovery,
    );
    testWidgets(
      'FeaturesEditor clears draft after settings/features save even if onSaveHeroImage fails',
      _testFeaturesEditorPartialSaveFailureClearsDraft,
    );
    testWidgets(
      'FeaturesEditor heroImageUrl-only edit marks dirty without persisting a draft',
      _testFeaturesEditorHeroImageOnlyDoesNotPersistDraft,
    );
    testWidgets(
      'ContactCategoriesScreen persists edits, restores with dirty state, and clears on discard',
      _testContactAdminDraftRecovery,
    );
    testWidgets(
      'NotificationsAdminSection persists composer _Draft only, never pushVapidKey, and restores dirty',
      _testNotificationsComposerDraftRecovery,
    );
  });
}

void _registerRestoreBannerTests() {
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
      await _pumpArabic(
        tester,
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: AdminDraftRestoreBanner(
              onRestore: () => restored++,
              onDiscard: () => discarded++,
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
      for (final label in const [
        'وجدنا مسودة غير محفوظة من جلستك الأخيرة. هل تريد استرجاعها؟',
        'استرجاع المسودة',
        'تجاهل المسودة',
      ]) {
        expect(find.text(label), findsOneWidget);
      }

      await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
      await tester.pump();
      expect(restored, 1);

      await tester.tap(find.byKey(const ValueKey('draft-discard-btn')));
      await tester.pump();
      expect(discarded, 1);
    });
  }
}

Future<void> _testBannerEditorDraftRecovery(WidgetTester tester) async {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  const initial = FeatureSettings(bannerEnabled: false, bannerAr: 'قديم');

  await _pumpArabic(
    tester,
    BannerEditor(initial: initial, onSave: (_) async {}, draftStore: store, draftUid: 'u-banner'),
  );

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
  await _pumpArabic(
    tester,
    BannerEditor(
      key: const ValueKey('reloaded-banner'),
      initial: initial,
      onSave: (_) async {},
      draftStore: store,
      draftUid: 'u-banner',
    ),
  );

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
  final confirmBtn = find.byKey(const ValueKey('confirm-ok'));
  if (confirmBtn.evaluate().isNotEmpty) {
    await tester.tap(confirmBtn);
    await tester.pumpAndSettle();
  }
  expect(storage.data.containsKey(key), isFalse);
}

Future<void> _testAppearanceEditorDraftRecovery(WidgetTester tester) async {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  const initial = FeatureSettings(heroSeasonTint: true);

  await _pumpArabic(
    tester,
    AppearanceEditor(initial: initial, onSave: (_) async {}, draftStore: store, draftUid: 'u-appearance'),
  );

  final tintSwitch = find.byKey(const ValueKey('features-heroSeasonTint'));
  await tester.scrollUntilVisible(tintSwitch, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(tintSwitch);
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

  final key = formDraftStorageKey('u-appearance', 'appearance_editor');
  expect(storage.data.containsKey(key), isTrue);

  // Simulate reload.
  await _pumpArabic(
    tester,
    AppearanceEditor(
      key: const ValueKey('reloaded-appearance'),
      initial: initial,
      onSave: (_) async {},
      draftStore: store,
      draftUid: 'u-appearance',
    ),
  );

  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();

  expect(tester.widget<UnsavedBar>(find.byType(UnsavedBar)).dirty, isTrue);
  final state = tester.state<AppearanceEditorState>(find.byType(AppearanceEditor));
  expect(state.collect().heroSeasonTint, isFalse);
}

Future<void> _testFeaturesEditorDraftRecovery(WidgetTester tester) async {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  const initial = FeatureSettings(heroTitleAr: 'كنيسة القديسين');

  await _pumpArabic(
    tester,
    FeaturesEditor(
      initial: initial,
      initialHeroImageUrl: '/media/orig.webp',
      onSave: (_) async {},
      draftStore: store,
      draftUid: 'u-features',
    ),
  );

  await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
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
  // Gate 3: settings/church.heroImageUrl must NEVER be persisted.
  expect(
    storage.data[key],
    allOf(
      contains('عنوان جديد للكنيسة'),
      isNot(contains('heroImageUrl')),
      isNot(contains('secret-church.webp')),
    ),
  );

  // Simulate reload.
  await _pumpArabic(
    tester,
    FeaturesEditor(
      key: const ValueKey('reloaded-features'),
      initial: initial,
      initialHeroImageUrl: '/media/orig.webp',
      onSave: (_) async {},
      draftStore: store,
      draftUid: 'u-features',
    ),
  );

  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();

  expect(tester.widget<UnsavedBar>(find.byType(UnsavedBar)).dirty, isTrue);
  final state = tester.state<FeaturesEditorState>(find.byType(FeaturesEditor));
  expect(state.collect().heroTitleAr, 'عنوان جديد للكنيسة');
}

Future<void> _enterFeaturesHeroField(WidgetTester tester, String fieldKey, String text) async {
  final field = find.byKey(ValueKey(fieldKey));
  await tester.scrollUntilVisible(field, 300, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.enterText(field, text);
}

Future<void> _testFeaturesEditorPartialSaveFailureClearsDraft(WidgetTester tester) async {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  const initial = FeatureSettings(heroTitleAr: 'كنيسة القديسين');

  await _pumpArabic(
    tester,
    FeaturesEditor(
      initial: initial,
      initialHeroImageUrl: '/media/orig.webp',
      onSave: (_) async {},
      onSaveHeroImage: (_) async => throw Exception('hero upload failed'),
      draftStore: store,
      draftUid: 'u-features-partial',
    ),
  );

  await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
  await tester.pumpAndSettle();
  await _enterFeaturesHeroField(tester, 'features-heroTitleAr', 'عنوان محفوظ');
  await _enterFeaturesHeroField(tester, 'features-heroImageUrl', '/media/new-hero.webp');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

  final key = formDraftStorageKey('u-features-partial', 'features_editor');
  expect(storage.data.containsKey(key), isTrue);

  await tester.tap(find.byKey(const Key('features-save')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('confirm-ok')));
  await tester.pumpAndSettle();

  expect(storage.data.containsKey(key), isFalse);
  expect(tester.widget<UnsavedBar>(find.byType(UnsavedBar)).dirty, isTrue);

  // Neither beforeunload nor debounce should re-persist an unchanged baseline draft.
  debugTriggerBeforeUnload();
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
  expect(storage.data.containsKey(key), isFalse);
}

Future<void> _testFeaturesEditorHeroImageOnlyDoesNotPersistDraft(WidgetTester tester) async {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  const initial = FeatureSettings(heroTitleAr: 'كنيسة القديسين');

  await _pumpArabic(
    tester,
    FeaturesEditor(
      initial: initial,
      initialHeroImageUrl: '/media/orig.webp',
      onSave: (_) async {},
      onSaveHeroImage: (_) async {},
      draftStore: store,
      draftUid: 'u-features-hero-only',
    ),
  );

  await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
  await tester.pumpAndSettle();
  await _enterFeaturesHeroField(tester, 'features-heroImageUrl', '/media/only-hero.webp');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
  debugTriggerBeforeUnload();

  final key = formDraftStorageKey('u-features-hero-only', 'features_editor');
  expect(tester.widget<UnsavedBar>(find.byType(UnsavedBar)).dirty, isTrue);
  expect(storage.data.containsKey(key), isFalse);

  // Simulate reload: no restore banner should appear.
  await _pumpArabic(
    tester,
    FeaturesEditor(
      key: const ValueKey('reloaded-features-hero-only'),
      initial: initial,
      initialHeroImageUrl: '/media/orig.webp',
      onSave: (_) async {},
      onSaveHeroImage: (_) async {},
      draftStore: store,
      draftUid: 'u-features-hero-only',
    ),
  );
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
}

Future<void> _testContactAdminDraftRecovery(WidgetTester tester) async {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  final repo = TestAdminBackend();

  await _pumpArabic(tester, ContactCategoriesScreen(repo: repo, draftStore: store, draftUid: 'u-contact'));

  final catField = find.byKey(const ValueKey('catLabelAr-c1-1'));
  await tester.ensureVisible(catField);
  await tester.enterText(catField, 'استفسار رعوي معدل');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

  final key = formDraftStorageKey('u-contact', 'contact_admin');
  expect(storage.data.containsKey(key), isTrue);
  expect(storage.data[key], contains('استفسار رعوي معدل'));

  // Simulate reload.
  await _pumpArabic(
    tester,
    ContactCategoriesScreen(key: const ValueKey('reloaded-contact'), repo: repo, draftStore: store, draftUid: 'u-contact'),
  );

  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();

  expect(find.text('استفسار رعوي معدل'), findsOneWidget);
  expect(tester.widget<UnsavedBar>(find.byType(UnsavedBar)).dirty, isTrue);

  // Remount again and verify Discard removes draft from storage.
  await _pumpArabic(
    tester,
    ContactCategoriesScreen(key: const ValueKey('reloaded-contact-2'), repo: repo, draftStore: store, draftUid: 'u-contact'),
  );

  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('draft-discard-btn')));
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  expect(storage.data.containsKey(key), isFalse);
}

Future<void> _testNotificationsComposerDraftRecovery(WidgetTester tester) async {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  final repo = TestAdminBackend(
    initialDocs: {
      'settings/features': {'pushEnabled': true, 'pushVapidKey': 'EXISTING_VAPID_SECRET'},
      'settings/notifications': {'schedule': const []},
    },
  );

  await _pumpArabic(
    tester,
    NotificationsAdminSection(repo: repo, role: 'owner', showTechnical: true, draftStore: store, draftUid: 'u-notif'),
  );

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
  expect(
    storage.data[key],
    allOf(
      contains('قداس عيد الميلاد'),
      contains('القداس الساعة 7 مساءً'),
      isNot(contains('pushVapidKey')),
      isNot(contains('EXISTING_VAPID_SECRET')),
    ),
  );

  // Simulate reload: remount section and verify restore banner appears in scheduled section.
  await _pumpArabic(
    tester,
    NotificationsAdminSection(
      key: const ValueKey('reloaded-notif'),
      repo: repo,
      role: 'owner',
      showTechnical: true,
      draftStore: store,
      draftUid: 'u-notif',
    ),
  );

  final restoreBanner = find.byKey(const ValueKey('draft-restore-banner'));
  expect(restoreBanner, findsOneWidget);
  await tester.ensureVisible(restoreBanner);
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  expect(tester.widget<UnsavedGuard>(find.byType(UnsavedGuard)).dirty, isTrue);
  for (final text in const ['قداس عيد الميلاد', 'القداس الساعة 7 مساءً']) {
    expect(find.text(text), findsWidgets);
  }
}

void _registerHelperGuardTests() {
  test('flushNow persists dirty draft while saving and blocks restore/discard during save', _testHelperSaveActiveGuards);
  test('flushNow does not overwrite pending recovered draft when dirty until restored or discarded', _testPendingDraftNotOverwrittenBeforeResolve);
  test('disposed helper clear() does not delete a newer editor draft', _testDisposedHelperClear);
  testWidgets('AdminDraftRestoreBanner disables buttons when enabled is false', _testDisabledRestoreBanner);
}

void _testHelperSaveActiveGuards() {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  var saving = true;
  var restored = 0;

  final helper = AdminFormDraftHelper(
    formId: 'banner_editor',
    store: store,
    draftUid: 'u-guard',
    isMounted: () => true,
    isDirty: () => true,
    isSaving: () => saving,
    collect: () => {'bannerAr': 'مسودة أثناء الحفظ'},
    onRestore: (_) => restored++,
  )..init();
  addTearDown(helper.dispose);

  helper.flushNow();
  final key = formDraftStorageKey('u-guard', 'banner_editor');
  expect(storage.data[key], contains('مسودة أثناء الحفظ'));

  helper.loadPending();
  helper.restorePending();
  helper.discardPending();
  expect(restored, 0);
  expect(helper.hasPendingDraft, isTrue);

  saving = false;
  helper.restorePending();
  expect(restored, 1);
}

void _testPendingDraftNotOverwrittenBeforeResolve() {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  const key = 'banner_editor';
  store.saveFormDraft(uid: 'u-pend', formId: key, values: {'bannerAr': 'المسودة المستردة'});

  var dirty = false;
  var currentBanner = '';
  Map<String, dynamic>? restoredValues;
  final helper = AdminFormDraftHelper(
    formId: key,
    store: store,
    draftUid: 'u-pend',
    isMounted: () => true,
    isDirty: () => dirty,
    isSaving: () => false,
    collect: () => {'bannerAr': currentBanner},
    onRestore: (v) {
      restoredValues = v;
      currentBanner = '${v['bannerAr'] ?? ''}';
    },
  )..init();
  addTearDown(helper.dispose);

  expect(helper.hasPendingDraft, isTrue);

  // Admin edits a field while banner is unresolved; autosave must NOT clobber stored draft.
  dirty = true;
  currentBanner = 'تعديل مؤقت قبل القرار';
  helper.flushNow();
  final stillStored = store.loadFormDraft(uid: 'u-pend', formId: key);
  expect(stillStored?.values['bannerAr'], 'المسودة المستردة');
  expect(helper.hasPendingDraft, isTrue);

  // Clicking Restore recovers the original stored draft.
  helper.restorePending();
  expect(helper.hasPendingDraft, isFalse);
  expect(restoredValues?['bannerAr'], 'المسودة المستردة');

  // Subsequent edit after banner resolution resumes autosave.
  currentBanner = 'تعديل بعد الاسترداد';
  helper.flushNow();
  expect(store.loadFormDraft(uid: 'u-pend', formId: key)?.values['bannerAr'], 'تعديل بعد الاسترداد');

  // Also test Discard while dirty: discards old recovered draft and saves current dirty edits.
  store.saveFormDraft(uid: 'u-pend2', formId: key, values: {'bannerAr': 'مسودة قديمة'});
  var dirty2 = true;
  final helper2 = AdminFormDraftHelper(
    formId: key,
    store: store,
    draftUid: 'u-pend2',
    isMounted: () => true,
    isDirty: () => dirty2,
    isSaving: () => false,
    collect: () => {'bannerAr': 'تعديل جديد يُحفظ بعد التجاهل'},
    onRestore: (_) {},
  )..init();
  addTearDown(helper2.dispose);
  expect(helper2.hasPendingDraft, isTrue);
  helper2.discardPending();
  expect(helper2.hasPendingDraft, isFalse);
  expect(store.loadFormDraft(uid: 'u-pend2', formId: key)?.values['bannerAr'], 'تعديل جديد يُحفظ بعد التجاهل');
}

void _testDisposedHelperClear() {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  final key = formDraftStorageKey('u-owner', 'banner_editor');

  final oldHelper = AdminFormDraftHelper(
    formId: 'banner_editor',
    store: store,
    draftUid: 'u-owner',
    isMounted: () => false,
    isDirty: () => false,
    isSaving: () => false,
    collect: () => const {},
    onRestore: (_) {},
  )..init();
  oldHelper.dispose();

  store.saveFormDraft(uid: 'u-owner', formId: 'banner_editor', values: {'bannerAr': 'مسودة المحرر الجديد'});
  oldHelper.clear();
  expect(storage.data[key], contains('مسودة المحرر الجديد'));
}

Future<void> _testDisabledRestoreBanner(WidgetTester tester) async {
  var clicks = 0;
  await _pumpArabic(
    tester,
    Scaffold(
      body: AdminDraftRestoreBanner(
        enabled: false,
        onRestore: () => clicks++,
        onDiscard: () => clicks++,
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.tap(find.byKey(const ValueKey('draft-discard-btn')));
  await tester.pump();
  expect(clicks, 0);
}
