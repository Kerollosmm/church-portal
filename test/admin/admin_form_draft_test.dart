import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_action_guard.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:church_portal/ui/admin/admin_form_draft.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/appearance_editor.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/unsaved_bar.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _MemoryDraftStorage implements DraftKeyValueStorage {
  final Map<String, String> data = {};
  bool throwQuota = false;

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) {
    if (throwQuota) throw StateError('QuotaExceededError');
    data[key] = value;
  }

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
  group('AdminDraftSaveWarningBanner Arabic RTL layout', _registerSaveWarningBannerTests);
  group('AdminFormDraftHelper lifecycle & save-active guards', _registerHelperGuardTests);
  group('Dirty draft restore confirmation dialog', _registerDirtyRestoreConfirmTests);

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
  test('flushNow toggles hasSaveWarning on quota failure, clears on recovery/clear/dismiss, and ignores empty forms', _testHelperSaveWarningLifecycle);
  testWidgets('AdminDraftRestoreBanner disables buttons when enabled is false', _testDisabledRestoreBanner);
  testWidgets('BannerEditor surfaces AdminDraftSaveWarningBanner on quota failure and clears on recovery', _testBannerEditorSaveWarning);
  testWidgets('DocEditor surfaces save warning on eligible quota failure without triggering on donation pages', _testDocEditorSaveWarningEligibility);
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

void _registerSaveWarningBannerTests() {
  for (final viewport in const [
    ('mobile-320', Size(320, 640)),
    ('mobile-390', Size(390, 844)),
    ('desktop-1280', Size(1280, 800)),
  ]) {
    testWidgets('renders Arabic RTL without overflow on ${viewport.$1}', (tester) async {
      tester.view.physicalSize = viewport.$2;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var dismissed = 0;
      await _pumpArabic(
        tester,
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: AdminDraftSaveWarningBanner(
              onDismiss: () => dismissed++,
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('draft-save-warning-banner')), findsOneWidget);
      expect(
        find.text('تعذّر حفظ المسودة تلقائيًا في المتصفح (قد تكون مساحة التخزين ممتلئة). احفظ تغييراتك مباشرة على الخادم لتجنب فقدانها.'),
        findsOneWidget,
      );
      expect(find.text('إخفاء'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('draft-save-warning-dismiss-btn')));
      await tester.pump();
      expect(dismissed, 1);
    });
  }
}

void _testHelperSaveWarningLifecycle() {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage);
  var dirty = true;
  var changes = 0;
  var values = <String, dynamic>{'bannerAr': 'إعلان'};

  final helper = AdminFormDraftHelper(
    formId: 'banner_editor',
    store: store,
    draftUid: 'u-warn',
    isMounted: () => true,
    isDirty: () => dirty,
    isSaving: () => false,
    collect: () => values,
    onRestore: (_) {},
    onChanged: () => changes++,
  )..init();
  addTearDown(helper.dispose);

  expect(helper.hasSaveWarning, isFalse);

  // Empty/disallowed collected values must NOT raise a spurious warning even when quota throws.
  storage.throwQuota = true;
  values = const {};
  helper.flushNow();
  expect(helper.hasSaveWarning, isFalse);
  expect(changes, 0);

  // Eligible values + quota error raises warning and triggers onChanged.
  values = const {'bannerAr': 'نص جديد'};
  helper.flushNow();
  expect(helper.hasSaveWarning, isTrue);
  expect(changes, 1);

  // Repeated failure does not redundantly fire onChanged.
  helper.flushNow();
  expect(changes, 1);

  // Dismiss clears warning and fires onChanged.
  helper.dismissSaveWarning();
  expect(helper.hasSaveWarning, isFalse);
  expect(changes, 2);

  // Subsequent quota failure raises warning again, then recovery clears it.
  helper.flushNow();
  expect(helper.hasSaveWarning, isTrue);
  expect(changes, 3);

  storage.throwQuota = false;
  helper.flushNow();
  expect(helper.hasSaveWarning, isFalse);
  expect(changes, 4);

  // clear() also clears an active save warning and notifies onChanged.
  storage.throwQuota = true;
  helper.flushNow();
  expect(helper.hasSaveWarning, isTrue);
  expect(changes, 5);

  helper.clear();
  expect(helper.hasSaveWarning, isFalse);
  expect(changes, 6);
}

Future<void> _testBannerEditorSaveWarning(WidgetTester tester) async {
  final storage = _MemoryDraftStorage()..throwQuota = true;
  final store = AdminDraftStore(storage: storage);
  const initial = FeatureSettings(bannerEnabled: false, bannerAr: 'قديم');

  await _pumpArabic(
    tester,
    BannerEditor(initial: initial, onSave: (_) async {}, draftStore: store, draftUid: 'u-banner-warn'),
  );

  await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان يتجاوز الحصة');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
  await tester.pump();

  expect(find.byKey(const ValueKey('draft-save-warning-banner')), findsOneWidget);

  // Dismissing hides the warning banner.
  await tester.tap(find.byKey(const ValueKey('draft-save-warning-dismiss-btn')));
  await tester.pump();
  expect(find.byKey(const ValueKey('draft-save-warning-banner')), findsNothing);

  // Another failed write shows it again; recovery clears it automatically.
  await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان ثانٍ');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
  await tester.pump();
  expect(find.byKey(const ValueKey('draft-save-warning-banner')), findsOneWidget);

  storage.throwQuota = false;
  await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان محفوظ');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
  await tester.pump();
  expect(find.byKey(const ValueKey('draft-save-warning-banner')), findsNothing);
}

Future<void> _testDocEditorSaveWarningEligibility(WidgetTester tester) async {
  final storage = _MemoryDraftStorage()..throwQuota = true;
  final store = AdminDraftStore(storage: storage);

  // Eligible document (priests) surfaces the warning on quota failure.
  final priestsDef = collectionById('priests')!;
  await _pumpArabic(
    tester,
    DocEditor(
      title: 'الكهنة',
      help: '',
      fields: priestsDef.fields,
      def: priestsDef,
      docId: 'p-quota',
      data: const {'name': 'أبونا الأصلي', 'status': 'serving'},
      draftUid: 'u-doc',
      draftStore: store,
      onSave: (_) async {},
      popOnSave: false,
    ),
  );

  await tester.enterText(find.byKey(const Key('field-name')), 'أبونا المعدّل');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
  await tester.pump();
  expect(find.byKey(const ValueKey('draft-save-warning-banner')), findsOneWidget);

  // Recovery clears the warning.
  storage.throwQuota = false;
  await tester.enterText(find.byKey(const Key('field-name')), 'أبونا المعدّل 2');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
  await tester.pump();
  expect(find.byKey(const ValueKey('draft-save-warning-banner')), findsNothing);

  // Ineligible donation page must NEVER show a storage warning even when quota throws.
  storage.throwQuota = true;
  final pagesDef = collectionById('pages')!;
  await _pumpArabic(
    tester,
    DocEditor(
      key: const ValueKey('donation-page-editor'),
      title: 'صفحة التبرعات',
      help: '',
      fields: pagesDef.fields,
      def: pagesDef,
      docId: 'donations',
      data: const {'titleAr': 'التبرعات', 'slug': 'donations'},
      draftUid: 'u-doc',
      draftStore: store,
      onSave: (_) async {},
      popOnSave: false,
    ),
  );

  await tester.enterText(find.byKey(const Key('field-titleAr')), 'تبرعات الكنيسة');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
  await tester.pump();
  expect(find.byKey(const ValueKey('draft-save-warning-banner')), findsNothing);
}

void _registerDirtyRestoreConfirmTests() {
  testWidgets('clean restore invokes callback immediately without dialog', _testCleanRestoreSkipsDialog);
  testWidgets('dirty restore shows Arabic RTL dialog with >=48px buttons and cancels cleanly', _testDirtyRestoreCancelAndDismiss);
  testWidgets('dirty restore confirms overwrite and falls back to AdminActionGuardScope', _testDirtyRestoreConfirmAndScopeFallback);
  testWidgets('rapid double-taps do not stack dialogs and mid-dialog disable blocks restore', _testDirtyRestoreReentryAndDisabledMidDialog);
  testWidgets('BannerEditor dirty restore preserves edits on cancel and restores on confirm', _testBannerEditorDirtyRestoreCancelAndConfirm);
  testWidgets('ContactCategoriesScreen dirty restore confirms via shared dialog and restores', _testContactAdminDirtyRestoreCancelAndConfirm);
}

Future<void> _testCleanRestoreSkipsDialog(WidgetTester tester) async {
  var restored = 0;
  await _pumpArabic(
    tester,
    Scaffold(
      body: AdminDraftRestoreBanner(
        confirmOverwrite: false,
        onRestore: () => restored++,
        onDiscard: () {},
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pump();
  expect(find.byKey(const ValueKey('draft-restore-confirm-dialog')), findsNothing);
  expect(restored, 1);
}

Future<void> _testDirtyRestoreCancelAndDismiss(WidgetTester tester) async {
  final guard = AdminActionGuard();
  addTearDown(guard.dispose);
  var restored = 0;

  await _pumpArabic(
    tester,
    Scaffold(
      body: AdminDraftRestoreBanner(
        confirmOverwrite: true,
        actionGuard: guard,
        onRestore: () => restored++,
        onDiscard: () {},
      ),
    ),
  );

  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('draft-restore-confirm-dialog')), findsOneWidget);
  expect(guard.isDialogOpen, isTrue);
  expect(await guard.runExclusive(() async => 'blocked'), isNull);

  final keepFinder = find.byKey(const ValueKey('draft-restore-keep'));
  final confirmFinder = find.byKey(const ValueKey('draft-restore-confirm'));
  expect(tester.widget(keepFinder), isA<FilledButton>());
  expect(tester.widget(confirmFinder), isA<TextButton>());
  final keepSize = tester.getSize(keepFinder);
  final confirmSize = tester.getSize(confirmFinder);
  expect(keepSize.width, greaterThanOrEqualTo(48));
  expect(keepSize.height, greaterThanOrEqualTo(48));
  expect(confirmSize.width, greaterThanOrEqualTo(48));
  expect(confirmSize.height, greaterThanOrEqualTo(48));

  await tester.tap(keepFinder);
  await tester.pumpAndSettle();
  expect(restored, 0);
  expect(guard.isDialogOpen, isFalse);

  // Barrier dismiss also returns false and keeps edits.
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
  await tester.tapAt(const Offset(5, 5));
  await tester.pumpAndSettle();
  expect(restored, 0);
}

Future<void> _testDirtyRestoreConfirmAndScopeFallback(WidgetTester tester) async {
  final guard = AdminActionGuard();
  addTearDown(guard.dispose);
  var restored = 0;

  await _pumpArabic(
    tester,
    AdminActionGuardScope(
      guard: guard,
      child: Scaffold(
        body: AdminDraftRestoreBanner(
          confirmOverwrite: true,
          onRestore: () => restored++,
          onDiscard: () {},
        ),
      ),
    ),
  );

  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
  expect(guard.isDialogOpen, isTrue);

  await tester.tap(find.byKey(const ValueKey('draft-restore-confirm')));
  await tester.pumpAndSettle();
  expect(restored, 1);
  expect(guard.isDialogOpen, isFalse);
}

Future<void> _testDirtyRestoreReentryAndDisabledMidDialog(WidgetTester tester) async {
  final guard = AdminActionGuard();
  final enabled = ValueNotifier<bool>(true);
  addTearDown(guard.dispose);
  addTearDown(enabled.dispose);
  var restored = 0;

  await _pumpArabic(
    tester,
    Scaffold(
      body: ValueListenableBuilder<bool>(
        valueListenable: enabled,
        builder: (_, isEnabled, _) => AdminDraftRestoreBanner(
          enabled: isEnabled,
          confirmOverwrite: true,
          actionGuard: guard,
          onRestore: () => restored++,
          onDiscard: () {},
        ),
      ),
    ),
  );

  final btn = find.byKey(const ValueKey('draft-restore-btn'));
  await tester.tap(btn);
  await tester.pump();
  expect(tester.widget<FilledButton>(btn).onPressed, isNull);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-confirm-dialog')), findsOneWidget);

  // If a save/revert disables the banner while the dialog is open, confirming must not restore.
  enabled.value = false;
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('draft-restore-confirm')));
  await tester.pumpAndSettle();
  expect(restored, 0);
}

Future<void> _testBannerEditorDirtyRestoreCancelAndConfirm(WidgetTester tester) async {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage)
    ..saveFormDraft(uid: 'u-dirty-banner', formId: 'banner_editor', values: const {'bannerAr': 'مسودة الشريط'});

  await _pumpArabic(
    tester,
    BannerEditor(
      initial: const FeatureSettings(bannerEnabled: true, bannerAr: 'الأصل'),
      onSave: (_) async {},
      draftStore: store,
      draftUid: 'u-dirty-banner',
    ),
  );

  await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'تعديل جديد');
  await tester.pump();

  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-confirm-dialog')), findsOneWidget);

  await tester.tap(find.byKey(const ValueKey('draft-restore-keep')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  expect(find.text('تعديل جديد'), findsWidgets);
  expect(store.loadFormDraft(uid: 'u-dirty-banner', formId: 'banner_editor')?.values['bannerAr'], 'مسودة الشريط');

  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('draft-restore-confirm')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  expect(find.text('مسودة الشريط'), findsWidgets);
}

Future<void> _testContactAdminDirtyRestoreCancelAndConfirm(WidgetTester tester) async {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage)
    ..saveFormDraft(
      uid: 'u-dirty-contact',
      formId: 'contact_admin',
      values: const {
        'categories': {
          'c1': {'labelAr': 'تصنيف المسودة', 'labelEn': '', 'order': 10, 'visible': true},
        },
      },
    );
  final repo = TestAdminBackend(initialDocs: {
    'settings/contact': {
      'categories': {
        'c1': {'labelAr': 'تصنيف أصلي', 'labelEn': '', 'order': 10, 'visible': true},
      },
    },
  });

  await _pumpArabic(
    tester,
    ContactCategoriesScreen(repo: repo, draftStore: store, draftUid: 'u-dirty-contact'),
  );

  final catField = find.byKey(const ValueKey('catLabelAr-c1-1'));
  await tester.ensureVisible(catField);
  await tester.enterText(catField, 'تعديل تصنيف جديد');
  await tester.pump();

  final restoreBtn = find.byKey(const ValueKey('draft-restore-btn'));
  await tester.ensureVisible(restoreBtn);
  await tester.pumpAndSettle();
  await tester.tap(restoreBtn);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-confirm-dialog')), findsOneWidget);

  await tester.tap(find.byKey(const ValueKey('draft-restore-keep')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  expect(find.text('تعديل تصنيف جديد'), findsOneWidget);

  await tester.ensureVisible(restoreBtn);
  await tester.pumpAndSettle();
  await tester.tap(restoreBtn);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('draft-restore-confirm')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  expect(find.text('تصنيف المسودة'), findsWidgets);
}
