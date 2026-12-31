import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/appearance_editor.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_doc_shell.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

/// Backend whose writes can be paused with a [Completer] or forced to fail,
/// while recording exact invocation counts for double-submit assertions.
class GatedAdminBackend extends TestAdminBackend {
  final Map<String, AdminRevision> revisions;
  Completer<void>? writeGate;
  Object? writeError;
  int saveDocCalls = 0;
  int saveDocsCalls = 0;
  int saveDocsFreshCalls = 0;
  int revertCalls = 0;
  int updateCalls = 0;
  int deleteCalls = 0;
  int setAdminCount = 0;
  int removeAdminCount = 0;

  GatedAdminBackend({
    super.initialCollections,
    super.initialDocs,
    Map<String, AdminRevision>? revisions,
  }) : revisions = revisions == null ? {} : Map<String, AdminRevision>.of(revisions);

  Future<void> _awaitGate() async {
    final gate = writeGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    if (writeError != null) {
      throw writeError!;
    }
  }

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async =>
      revisions['$collection/$docId'];

  @override
  Future<AdminRevision?> saveRevision(
    AdminRevision revision, {
    DateTime? expectedDocUpdatedAt,
  }) async {
    revisions[revision.docPath] = revision;
    return revision;
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    saveDocCalls++;
    await _awaitGate();
    await super.saveDoc(path, data);
  }

  @override
  Future<void> saveDocs(Map<String, Map<String, dynamic>> writes) async {
    saveDocsCalls++;
    await _awaitGate();
    await super.saveDocs(writes);
  }

  @override
  Future<void> saveDocsFresh(
    List<String> paths,
    Map<String, Map<String, dynamic>> Function(Map<String, Map<String, dynamic>?> current) build,
  ) async {
    saveDocsFreshCalls++;
    await _awaitGate();
    await super.saveDocsFresh(paths, build);
  }

  @override
  Future<RevertResult> revertWithRevision({
    required AdminRevision revision,
    required List<Map<String, dynamic>> docWriteChunks,
    required Map<String, dynamic> currentDocData,
    required DateTime? expectedDocUpdatedAt,
    required DateTime? expectedRevSavedAt,
    required AdminRevision? Function(Map<String, dynamic> preRevertDoc, AdminRevision currentRev) buildSwappedRevision,
    RevertExtraPlan? extraPlan,
  }) async {
    revertCalls++;
    await _awaitGate();
    return super.revertWithRevision(
      revision: revision,
      docWriteChunks: docWriteChunks,
      currentDocData: currentDocData,
      expectedDocUpdatedAt: expectedDocUpdatedAt,
      expectedRevSavedAt: expectedRevSavedAt,
      buildSwappedRevision: buildSwappedRevision,
      extraPlan: extraPlan,
    );
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    updateCalls++;
    await _awaitGate();
    await super.update(collection, id, data);
  }

  @override
  Future<void> delete(String collection, String id) async {
    deleteCalls++;
    await _awaitGate();
    await super.delete(collection, id);
  }

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {
    setAdminCount++;
    await _awaitGate();
    await super.setAdmin(uid, email: email, role: role);
  }

  @override
  Future<void> removeAdmin(String uid) async {
    removeAdminCount++;
    await _awaitGate();
  }
}

class _StubFeaturesChild extends StatefulWidget {
  final bool canRevert;
  final bool reverting;
  final VoidCallback? onRevert;
  const _StubFeaturesChild({
    super.key,
    required this.canRevert,
    required this.reverting,
    required this.onRevert,
  });

  @override
  State<_StubFeaturesChild> createState() => _StubFeaturesChildState();
}

class _StubFeaturesChildState extends State<_StubFeaturesChild> {
  @override
  Widget build(BuildContext context) {
    return Center(
      child: OutlinedButton(
        key: const ValueKey('test-revert-btn'),
        onPressed: widget.canRevert && !widget.reverting ? widget.onRevert : null,
        child: const Text('Revert'),
      ),
    );
  }
}

Map<String, dynamic> _featuresDocData() => {
      ...FeatureSettings.defaults.toMap(),
      'bannerEnabled': true,
      'theme': 'navy',
      'heroTitleAr': 'العنوان الحالي',
      'updatedAt': DateTime.utc(2026, 11, 2),
    };

AdminRevision _featuresRevision() => AdminRevision(
      docPath: 'settings/features',
      collection: 'settings',
      docId: 'features',
      previous: const {'bannerEnabled': false},
      removedKeys: const [],
      savedAt: DateTime.utc(2026, 11, 1, 10),
      savedBy: 'admin@church.org',
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => AdminEnvGuard.debugOverride = true);
  tearDown(() => AdminEnvGuard.debugOverride = null);

  group('1. FeaturesDocShell (_handleRevert)', () {
    testWidgets('rapid double tap opens 1 dialog, issues 1 revert, cancel shows no spinner, error releases lock',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = GatedAdminBackend(
        initialDocs: {'settings/features': _featuresDocData()},
        revisions: {'settings/features': _featuresRevision()},
      );
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: FeaturesDocShell<_StubFeaturesChildState>(
            repo: repo,
            allowedKeys: bannerFeatureRevisionKeys,
            builder: (
              context, {
              required editorKey,
              required initial,
              required exists,
              required updatedAt,
              required updatedBy,
              required canRevert,
              required reverting,
              required onRevert,
              required onSave,
              required onClean,
            }) =>
                _StubFeaturesChild(
              key: editorKey,
              canRevert: canRevert,
              reverting: reverting,
              onRevert: onRevert,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // Rapid double tap before dialog settles -> only 1 dialog opens.
      final btn = find.byKey(const ValueKey('test-revert-btn'));
      await tester.tap(btn);
      await tester.tap(btn, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      // No write spinner during confirmation dialog.
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Cancel releases lock without calling revertWithRevision.
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.revertCalls, 0);

      // Retry and fail -> lock releases and snackbar appears.
      repo.writeError = StateError('network down');
      await tester.tap(btn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.revertCalls, 1);
      expect(find.byType(SnackBar), findsOneWidget);

      // Retry and succeed with gated write -> only 1 call while in-flight.
      repo.writeError = null;
      final gate = Completer<void>();
      repo.writeGate = gate;
      await tester.tap(btn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();
      expect(repo.revertCalls, 2);

      gate.complete();
      await tester.pumpAndSettle();
      expect(repo.revertCalls, 2);
    });
  });

  group('2. FeaturesEditor (_save, _cancelEdits)', () {
    testWidgets('rapid double tap on Save opens 1 dialog and writes once; cancel shows no spinner and releases lock',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = GatedAdminBackend(
        initialDocs: {'settings/features': _featuresDocData()},
        revisions: {'settings/features': _featuresRevision()},
      );
      await tester.pumpWidget(adminTestApp(
        Scaffold(body: FeaturesScreen(repo: repo, isOwner: true)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final sw = find.descendant(
        of: find.byKey(const ValueKey('features-englishEnabled')),
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(sw);
      await tester.tap(sw);
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('features-save'));
      expect(saveBtn, findsOneWidget);

      // Rapid double tap on Save -> only 1 confirm dialog, no spinner during dialog.
      await tester.tap(saveBtn);
      await tester.tap(saveBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Cancel releases lock without writing.
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.saveDocCalls + repo.saveDocsFreshCalls, 0);

      // Confirm save -> writes once.
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.saveDocCalls + repo.saveDocsFreshCalls, 1);
    });
  });

  group('3. BannerEditor (_save, _cancelEdits)', () {
    testWidgets('rapid double tap on Save opens 1 dialog and writes once; cancel releases lock', (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = GatedAdminBackend(
        initialDocs: {'settings/features': _featuresDocData()},
        revisions: {'settings/features': _featuresRevision()},
      );
      await tester.pumpWidget(adminTestApp(
        Scaffold(body: BannerScreen(repo: repo)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان مهم');
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('features-save'));
      await tester.tap(saveBtn);
      await tester.tap(saveBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.saveDocCalls + repo.saveDocsFreshCalls, 0);

      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.saveDocCalls + repo.saveDocsFreshCalls, 1);
    });
  });

  group('4. AppearanceEditor (_save, _cancelEdits)', () {
    testWidgets('rapid double tap on Save opens 1 dialog and writes once; cancel releases lock', (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = GatedAdminBackend(
        initialDocs: {'settings/features': _featuresDocData()},
        revisions: {'settings/features': _featuresRevision()},
      );
      await tester.pumpWidget(adminTestApp(
        Scaffold(body: AppearanceScreen(repo: repo)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('features-heroSeasonTint')));
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('features-save'));
      await tester.tap(saveBtn);
      await tester.tap(saveBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.saveDocCalls + repo.saveDocsFreshCalls, 0);

      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.saveDocCalls + repo.saveDocsFreshCalls, 1);
    });
  });

  group('5. DocEditor (save, _handleRevert, _handleCancel)', () {
    testWidgets('rapid double tap on Save opens 1 dialog, cancel shows no spinner, error releases lock with snackbar',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var saveCalls = 0;
      Object? saveError;

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: DocEditor(
            title: 'Test Doc',
            fields: [FieldDef('titleAr', 'العنوان', 'Title', FieldType.text)],
            data: const {'titleAr': 'القديم'},
            isOwner: true,
            confirmSave: true,
            onSave: (_) async {
              saveCalls++;
              if (saveError != null) throw saveError;
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, 'الجديد');
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const ValueKey('unsaved-bar-save'));
      await tester.tap(saveBtn);
      await tester.tap(saveBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Cancel dialog -> no write, lock released.
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(saveCalls, 0);

      // Error on write -> snackbar shown and lock released for retry.
      saveError = StateError('write failed');
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saveCalls, 1);
      expect(find.byType(SnackBar), findsOneWidget);

      // Dismiss error snackbar so bottom UnsavedBar save button is unobstructed, then retry.
      ScaffoldMessenger.of(tester.element(saveBtn)).clearSnackBars();
      await tester.pumpAndSettle();

      // Retry succeeds.
      saveError = null;
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saveCalls, 2);
    });
  });

  group('6. SeasonPresetScreen (including expired dual-card mode)', () {
    testWidgets('tapping Restore in expired dual-card mode disables both cards, opens 1 dialog, and handles cancel/error',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2027, 5, 10, 12);
      final expiredStart = DateTime.utc(2027, 4, 25, 4);
      final expiredEnd = DateTime.utc(2027, 5, 1, 22);
      final nextStart = DateTime.utc(2027, 6, 1, 4);
      final nextEnd = DateTime.utc(2027, 6, 15, 22);

      final repo = GatedAdminBackend(
        initialDocs: {
          'settings/today': const <String, dynamic>{},
          'settings/features': {
            ...FeatureSettings.defaults.toMap(),
            'seasonPreset': {
              'seasonId': 'hw-old',
              'seasonNameAr': 'أسبوع الآلام',
              'seasonNameEn': 'Holy Week',
              'startsAt': expiredStart,
              'endsAt': expiredEnd,
              'appliedAt': expiredStart,
              'appliedBy': 'admin@church.org',
              'options': ['banner'],
              'before': {'bannerEnabled': false},
            },
          },
        },
        initialCollections: {
          'seasons': [
            AdminDoc('hw-old', {
              'key': 'holy_week',
              'nameAr': 'أسبوع الآلام',
              'nameEn': 'Holy Week',
              'startsAt': expiredStart,
              'endsAt': expiredEnd,
            }),
            AdminDoc('fast-next', {
              'key': 'apostles_fast',
              'nameAr': 'صوم الرسل',
              'nameEn': 'Apostles Fast',
              'startsAt': nextStart,
              'endsAt': nextEnd,
              'replacesRegular': false,
            }),
          ],
          'liturgies': const [],
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: SeasonPresetScreen(repo: repo, now: () => now)),
      ));
      await tester.pumpAndSettle();

      // Expired dual-card mode renders both Restore card and Apply card's season picker.
      final restoreBtn = find.byKey(const Key('presetRestore'));
      expect(restoreBtn, findsOneWidget);

      // Select upcoming season so Apply button appears and is enabled before Restore is tapped.
      await tester.tap(find.byKey(const Key('presetSeason')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Apostles Fast').last);
      await tester.pumpAndSettle();
      final applyBtn = find.byKey(const Key('presetApply'));
      expect(applyBtn, findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(applyBtn).onPressed, isNotNull);

      // Rapid double tap Restore -> 1 dialog, both Restore and Apply disabled while dialog open.
      await tester.tap(restoreBtn);
      await tester.tap(restoreBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(restoreBtn).onPressed, isNull);
      expect(tester.widget<ButtonStyleButton>(applyBtn).onPressed, isNull);

      // Cancel dialog -> both buttons re-enabled, 0 writes.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.saveDocsCalls + repo.saveDocsFreshCalls, 0);
      expect(tester.widget<ButtonStyleButton>(restoreBtn).onPressed, isNotNull);
      expect(tester.widget<ButtonStyleButton>(applyBtn).onPressed, isNotNull);

      // Error on restore -> releases lock and shows snackbar.
      repo.writeError = StateError('restore failed');
      await tester.tap(restoreBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('presetConfirm')));
      await tester.pumpAndSettle();
      expect(repo.saveDocsCalls + repo.saveDocsFreshCalls, 1);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(restoreBtn).onPressed, isNotNull);
    });
  });

  group('7. NotificationsAdminSection (_saveDraft, _deleteRow, _clearSentLog)', () {
    testWidgets('rapid double taps on deleteRow and clearSentLog open 1 dialog, issue 1 write, and recover on error',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final futureUtc = DateTime.now().toUtc().add(const Duration(days: 2));
      final row = ScheduledNotification(
        id: 'n1',
        atUtc: futureUtc,
        targets: 'all',
        titleAr: 'إعلان قداس',
        titleEn: 'Liturgy Notice',
        bodyAr: 'تفاصيل الإعلان',
        bodyEn: 'Details',
        link: '/',
      );
      final repo = GatedAdminBackend(initialDocs: {
        'settings/features': FeatureSettings.defaults.toMap(),
        'settings/notifications': {
          'schedule': [row.toRow()],
          'sentLog': ['2026-11-01T08:00:00Z\u001fannouncements\u001fok\u001f1\u001f0\u001fإعلان قديم'],
        },
      });

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: NotificationsAdminSection(repo: repo, role: 'owner')),
      ));
      await tester.pumpAndSettle();

      // Rapid double tap on Delete Row -> 1 dialog, no spinner during dialog.
      final delBtn = find.byKey(const ValueKey('delete-n1'));
      await tester.ensureVisible(delBtn);
      await tester.tap(delBtn);
      await tester.tap(delBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Cancel releases lock without writing.
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.saveDocsFreshCalls, 0);

      // Error on delete -> lock released + snackbar.
      repo.writeError = StateError('delete failed');
      await tester.tap(delBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.saveDocsFreshCalls, 1);
      expect(find.byType(SnackBar), findsOneWidget);

      // Clear Sent Log rapid double tap -> 1 dialog, 1 write.
      repo.writeError = null;
      final clearBtn = find.byKey(const ValueKey('clear-log'));
      await tester.ensureVisible(clearBtn);
      await tester.tap(clearBtn);
      await tester.tap(clearBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      // saveDocsFresh delegates to saveDocs -> saveDoc on TestAdminBackend (failed delete threw before super).
      expect(repo.saveDocCalls, 1);
      expect(repo.saveDocsFreshCalls, 2);
    });
  });

  group('8. MessagesScreen (_update, _editNotes, _delete)', () {
    testWidgets('row controls disable during in-flight write, double tap issues 1 update, and error releases lock',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = GatedAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m1', {'name': 'بيشوي', 'message': 'رسالة 1', 'status': 'new'}),
          AdminDoc('m2', {'name': 'مريم', 'message': 'رسالة 2', 'status': 'new'}),
        ],
      });
      final gate = Completer<void>();
      repo.writeGate = gate;

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      // Rapid double tap on m1 status toggle -> 1 update call, m1 button disabled while in-flight.
      final toggleM1 = find.byKey(const ValueKey('msgToggleStatus-m1'));
      final toggleM2 = find.byKey(const ValueKey('msgToggleStatus-m2'));
      await tester.tap(toggleM1);
      await tester.tap(toggleM1, warnIfMissed: false);
      await tester.pump();
      expect(repo.updateCalls, 1);
      expect(tester.widget<ButtonStyleButton>(toggleM1).onPressed, isNull);
      // Distinct row m2 remains enabled while m1 is updating.
      expect(tester.widget<ButtonStyleButton>(toggleM2).onPressed, isNotNull);

      gate.complete();
      await tester.pumpAndSettle();

      // Error on update releases lock and shows snackbar.
      repo.writeGate = null;
      repo.writeError = StateError('update failed');
      await tester.tap(toggleM2);
      await tester.pumpAndSettle();
      expect(repo.updateCalls, 2);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(toggleM2).onPressed, isNotNull);

      // Rapid double tap on Notes button opens only 1 dialog.
      repo.writeError = null;
      final notesM2 = find.byKey(const ValueKey('notes-m2'));
      await tester.tap(notesM2);
      await tester.tap(notesM2, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
    });
  });

  group('9. AdminsScreen (_addDialog, _toggleActive)', () {
    testWidgets('rapid double tap on toggleActive and Add Admin prevents duplicate writes/dialogs and releases lock on error',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = GatedAdminBackend(initialCollections: {
        'admins': [
          AdminDoc('owner-1', {'email': 'admin@church.org', 'role': 'owner', 'active': true}),
          AdminDoc('editor-1', {'email': 'editor@church.org', 'role': 'editor', 'active': true}),
        ],
      });
      final gate = Completer<void>();
      repo.writeGate = gate;

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: AdminsScreen(repo: repo, selfUid: 'owner-1')),
      ));
      await tester.pumpAndSettle();

      // Rapid double tap on active switch -> 1 confirmation dialog, 1 update call.
      final activeSwitch = find.descendant(
        of: find.byKey(const ValueKey('admin-active-editor-1')),
        matching: find.byType(Switch),
      );
      await tester.tap(activeSwitch);
      await tester.tap(activeSwitch, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();
      expect(repo.updateCalls, 1);

      gate.complete();
      await tester.pumpAndSettle();

      // Error releases lock and shows snackbar.
      repo.writeGate = null;
      repo.writeError = StateError('toggle failed');
      await tester.tap(activeSwitch);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.updateCalls, 2);
      expect(find.byType(SnackBar), findsOneWidget);

      // Rapid double tap on Add Admin opens only 1 dialog.
      repo.writeError = null;
      final addBtn = find.byKey(const ValueKey('admin-add-admin'));
      await tester.tap(addBtn);
      await tester.tap(addBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });
  });

  group('10. AdminLoginForm (_resetPassword, _signIn)', () {
    testWidgets('rapid double tap on Forgot Password issues 1 call, disables Sign In during flight, and recovers on error',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var resetCalls = 0;
      var signInCalls = 0;
      var resetGate = Completer<void>();
      Object? resetError;

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdminLoginForm(
            onSignIn: (_, _, {bool rememberMe = false}) async {
              signInCalls++;
            },
            onResetPassword: (_) async {
              resetCalls++;
              await resetGate.future;
              if (resetError != null) throw resetError;
              return true;
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('login-email')), 'admin@church.org');
      await tester.pump();

      final forgotBtn = find.widgetWithText(TextButton, 'Forgot password?');
      final signInBtn = find.byKey(const ValueKey('login-submit'));

      // Rapid double tap on Forgot Password -> 1 call, both Forgot Password and Sign In disabled.
      await tester.tap(forgotBtn);
      await tester.tap(forgotBtn, warnIfMissed: false);
      await tester.pump();
      expect(resetCalls, 1);
      expect(tester.widget<ButtonStyleButton>(forgotBtn).onPressed, isNull);
      expect(tester.widget<ButtonStyleButton>(signInBtn).onPressed, isNull);
      // No spinner on Sign In button while only password reset is running.
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Fail reset -> error message shown, lock released, buttons re-enabled.
      resetError = StateError('reset failed');
      resetGate.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<ButtonStyleButton>(forgotBtn).onPressed, isNotNull);
      expect(tester.widget<ButtonStyleButton>(signInBtn).onPressed, isNotNull);
      expect(signInCalls, 0);

      // Retry succeeds.
      resetError = null;
      resetGate = Completer<void>()..complete();
      await tester.tap(forgotBtn);
      await tester.pumpAndSettle();
      expect(resetCalls, 2);
      expect(find.byType(SnackBar), findsOneWidget);
    });
  });
}
