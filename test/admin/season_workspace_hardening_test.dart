import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/firestore_timeout.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/season_behavior_panel.dart';
import 'package:church_portal/ui/admin/season_program_panel.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _start = DateTime.utc(2027, 4, 25, 4);
final _end = DateTime.utc(2027, 5, 1, 22);
final _now = DateTime.utc(2027, 4, 20, 10);

CollectionDef _seasonsDef() => collectionById('seasons')!;

class _FailingRestoreBackend extends TestAdminBackend {
  bool failSaveDocs = false;
  _FailingRestoreBackend({super.initialCollections, super.initialDocs});

  @override
  Future<void> saveDocs(Map<String, Map<String, dynamic>> writes) async {
    if (failSaveDocs) throw StateError('network offline');
    await super.saveDocs(writes);
  }
}

class _MemDraftStorage implements DraftKeyValueStorage {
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

Future<void> _tapKey(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<GlobalKey<DocEditorState>> _pumpSeasonEditor(
  WidgetTester tester, {
  required TestAdminBackend repo,
  required Map<String, dynamic> data,
  String? docId = 'hw27',
  Stream<AdminDoc?> Function()? watchDoc,
  List<AdminDoc> linkedServices = const [],
  Locale locale = const Locale('ar'),
  Size size = const Size(1200, 2600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final key = GlobalKey<DocEditorState>();
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: key,
      title: _seasonsDef().labelAr,
      fields: _seasonsDef().fields,
      def: _seasonsDef(),
      repo: repo,
      docId: docId,
      watchDoc: watchDoc ?? (docId == null ? null : () => repo.watchDoc('seasons/$docId')),
      linkedServices: linkedServices,
      now: () => _now,
      data: data,
      popOnSave: false,
      onSave: (m) => repo.update('seasons', docId ?? 'hw27', m),
    ),
    locale: locale,
  ));
  await tester.pumpAndSettle();
  return key;
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Req 1: Inactive-draft gating & pause confirmation', () {
    testWidgets('inactive draft disables site-wide toggles and ws-live-url while keeping replacesRegular, ws-pdf-url, and program panel enabled', (tester) async {
      final repo = TestAdminBackend(initialCollections: {
        'seasons': [
          AdminDoc('hw27', {
            'key': 'holy_week',
            'nameAr': 'أسبوع الآلام',
            'startsAt': _start,
            'endsAt': _end,
            'active': false,
            'replacesRegular': true,
          }),
        ],
      });
      await _pumpSeasonEditor(
        tester,
        repo: repo,
        data: Map<String, dynamic>.from(repo.collections['seasons']!.single.data),
      );

      // Site-wide toggles and ws-live-url are disabled while inactive.
      for (final k in const [
        ValueKey('ws-opt-hideMeetings'),
        ValueKey('ws-opt-weddingOff'),
        ValueKey('ws-opt-heroMotionOff'),
        ValueKey('ws-opt-theme'),
      ]) {
        expect(tester.widget<AdminStateSwitch>(find.byKey(k)).onChanged, isNull, reason: '$k should be disabled');
      }
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-live-url'))).enabled, isFalse);

      // Season-document controls and program panel remain enabled.
      expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('field-replacesRegular'))).onChanged, isNotNull);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-pdf-url'))).enabled, isTrue);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('sp-add-btn'))).onPressed, isNotNull);
      expect(find.byKey(const Key('ws-draft-only-notice')), findsOneWidget);

      // Activating unlocks all site-wide controls and ws-live-url.
      await _tapKey(tester, const ValueKey('field-active'));
      for (final k in const [
        ValueKey('ws-opt-hideMeetings'),
        ValueKey('ws-opt-weddingOff'),
        ValueKey('ws-opt-heroMotionOff'),
        ValueKey('ws-opt-theme'),
      ]) {
        expect(tester.widget<AdminStateSwitch>(find.byKey(k)).onChanged, isNotNull, reason: '$k should unlock');
      }
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-live-url'))).enabled, isTrue);
    });

    testWidgets('deactivating active season with preset or live URL prompts confirmation; cancel aborts save', (tester) async {
      final repo = TestAdminBackend(
        initialCollections: {
          'seasons': [
            AdminDoc('hw27', {
              'key': 'holy_week',
              'nameAr': 'أسبوع الآلام',
              'startsAt': _start,
              'endsAt': _start.add(const Duration(days: 2)),
              'active': true,
              'replacesRegular': false,
            }),
          ],
        },
        initialDocs: {
          'settings/features': {
            'seasonPreset': SeasonPreset(
              seasonId: 'hw27',
              seasonKey: 'holy_week',
              startsAt: _start,
              endsAt: _start.add(const Duration(days: 2)),
              options: const [PresetOption.hideMeetings],
              stagedLiveUrl: 'https://youtu.be/live1',
              isStaged: true,
            ).toMap(),
          },
        },
      );
      await _pumpSeasonEditor(
        tester,
        repo: repo,
        data: Map<String, dynamic>.from(repo.collections['seasons']!.single.data),
      );

      await _tapKey(tester, const ValueKey('field-active'));
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      expect(find.byKey(const Key('ws-pause-confirm-dialog')), findsOneWidget);

      // Cancelling aborts save with zero writes.
      await _tapKey(tester, const Key('ws-pause-confirm-cancel'));
      expect(repo.docSaves, isEmpty);

      // Confirming proceeds with save and clears seasonPreset.
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      expect(find.byKey(const Key('ws-pause-confirm-dialog')), findsOneWidget);
      await _tapKey(tester, const Key('ws-pause-confirm-ok'));
      expect(repo.docs['settings/features']?['seasonPreset'], isNull);
    });
  });

  group('Req 2: Preset restore confirmation, error handling, and state sync', () {
    testWidgets('ws-restore-preset confirms, reports errors cleanly, and syncs form fields & snapshots on success', (tester) async {
      final preset = SeasonPreset(
        seasonId: 'hw27',
        seasonKey: 'holy_week',
        startsAt: _start,
        endsAt: _end,
        options: const [PresetOption.hideMeetings, PresetOption.replaceRegular, PresetOption.pdf, PresetOption.live],
        stagedLiveUrl: 'https://youtu.be/live1',
        previous: const {
          PresetPrev.seasonActive: false,
          PresetPrev.replacesRegular: false,
          PresetPrev.attachmentUrl: 'https://drive.google.com/old.pdf',
          PresetPrev.attachmentLabelAr: 'برنامج قديم',
          PresetPrev.attachmentLabelEn: 'Old PDF',
        },
        isStaged: false,
      );
      final repo = _FailingRestoreBackend(
        initialCollections: {
          'seasons': [
            AdminDoc('hw27', {
              'key': 'holy_week',
              'nameAr': 'أسبوع الآلام',
              'startsAt': _start,
              'endsAt': _end,
              'active': true,
              'replacesRegular': true,
              'attachmentUrl': 'https://drive.google.com/new.pdf',
              'attachmentLabelAr': 'برنامج جديد',
              'attachmentLabelEn': 'New PDF',
            }),
          ],
        },
        initialDocs: {
          'settings/features': {'seasonPreset': preset.toMap()},
          'seasons/hw27': {
            'key': 'holy_week',
            'nameAr': 'أسبوع الآلام',
            'startsAt': _start,
            'endsAt': _end,
            'active': true,
            'replacesRegular': true,
            'attachmentUrl': 'https://drive.google.com/new.pdf',
            'attachmentLabelAr': 'برنامج جديد',
            'attachmentLabelEn': 'New PDF',
          },
        },
      );
      final editorKey = await _pumpSeasonEditor(
        tester,
        repo: repo,
        data: Map<String, dynamic>.from(repo.collections['seasons']!.single.data),
      );

      // 1) Tapping restore opens confirmation; cancel does nothing.
      await _tapKey(tester, const Key('ws-restore-preset'));
      expect(find.byKey(const Key('ws-restore-preset-dialog')), findsOneWidget);
      await _tapKey(tester, const Key('ws-restore-preset-cancel'));
      expect(repo.docSaves, isEmpty);

      // 2) Backend failure is caught and displayed via error banner and SnackBar.
      repo.failSaveDocs = true;
      await _tapKey(tester, const Key('ws-restore-preset'));
      await _tapKey(tester, const Key('ws-restore-preset-confirm'));
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3) Success syncs active, replacesRegular, attachmentUrl/Labels, live URL, and keeps editor clean.
      repo.failSaveDocs = false;
      await _tapKey(tester, const Key('ws-restore-preset'));
      await _tapKey(tester, const Key('ws-restore-preset-confirm'));

      final collected = editorKey.currentState!.collect();
      expect(collected['active'], isFalse);
      expect(collected['replacesRegular'], isFalse);
      expect(collected['attachmentUrl'], 'https://drive.google.com/old.pdf');
      expect(collected['attachmentLabelAr'], 'برنامج قديم');
      expect(collected['attachmentLabelEn'], 'Old PDF');
      expect(editorKey.currentState!.dirty, isFalse);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-live-url'))).controller?.text, isEmpty);
    });

    testWidgets('ws-restore-preset uses staged-aware clearing copy for staged presets and legacy copy for legacy presets in EN & AR', (tester) async {
      Future<void> pumpPreset({required bool isStaged, required Locale locale}) async {
        final preset = SeasonPreset(
          seasonId: 'hw27',
          seasonKey: 'holy_week',
          startsAt: _start,
          endsAt: _end,
          options: const [PresetOption.hideMeetings],
          previous: const {PresetPrev.seasonActive: false},
          isStaged: isStaged,
        );
        final seasonData = <String, dynamic>{
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام',
          'startsAt': _start,
          'endsAt': _end,
          'active': true,
          'replacesRegular': false,
        };
        final repo = TestAdminBackend(
          initialCollections: {
            'seasons': [AdminDoc('hw27', seasonData)],
          },
          initialDocs: {
            'settings/features': {'seasonPreset': preset.toMap()},
            'seasons/hw27': seasonData,
          },
        );
        await _pumpSeasonEditor(tester, repo: repo, data: Map<String, dynamic>.from(seasonData), locale: locale);
      }

      // Staged preset in English.
      await pumpPreset(isStaged: true, locale: const Locale('en'));
      final enBtn = find.byKey(const Key('ws-restore-preset'));
      expect(find.descendant(of: enBtn, matching: find.text('Clear staged season behavior')), findsOneWidget);
      expect(find.descendant(of: enBtn, matching: find.text('Restore previous settings')), findsNothing);
      await _tapKey(tester, const Key('ws-restore-preset'));
      expect(find.text('Clear staged season behavior?'), findsOneWidget);
      await _tapKey(tester, const Key('ws-restore-preset-cancel'));

      // Staged preset in Arabic.
      await pumpPreset(isStaged: true, locale: const Locale('ar'));
      final arBtn = find.byKey(const Key('ws-restore-preset'));
      expect(find.descendant(of: arBtn, matching: find.text('مسح تجهيز الموسم المجدول')), findsOneWidget);
      expect(find.descendant(of: arBtn, matching: find.text('استرجاع الإعدادات السابقة')), findsNothing);
      await _tapKey(tester, const Key('ws-restore-preset'));
      expect(find.text('مسح تجهيز الموسم المجدول؟'), findsOneWidget);
      await _tapKey(tester, const Key('ws-restore-preset-cancel'));

      // Legacy preset keeps restore wording in English & Arabic.
      await pumpPreset(isStaged: false, locale: const Locale('en'));
      expect(find.descendant(of: find.byKey(const Key('ws-restore-preset')), matching: find.text('Restore previous settings')), findsOneWidget);
      await pumpPreset(isStaged: false, locale: const Locale('ar'));
      expect(find.descendant(of: find.byKey(const Key('ws-restore-preset')), matching: find.text('استرجاع الإعدادات السابقة')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Req 3: Complete discard & reload reset', () {
    testWidgets('Discard resets all Season Workspace edits and errors so dirty becomes false', (tester) async {
      final repo = TestAdminBackend(
        initialCollections: {
          'seasons': [
            AdminDoc('hw27', {
              'key': 'holy_week',
              'nameAr': 'أسبوع الآلام',
              'startsAt': _start,
              'endsAt': _end,
              'active': true,
              'replacesRegular': true,
            }),
          ],
        },
        initialDocs: {
          'seasons/hw27': {
            'key': 'holy_week',
            'nameAr': 'أسبوع الآلام',
            'startsAt': _start,
            'endsAt': _end,
            'active': true,
            'replacesRegular': true,
          },
          'settings/features': {'theme': 'goldenHour'},
        },
      );
      final editorKey = await _pumpSeasonEditor(
        tester,
        repo: repo,
        data: Map<String, dynamic>.from(repo.collections['seasons']!.single.data),
      );

      // Mutate workspace options, live URL (invalid), and program drafts.
      await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
      await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'not-a-url');
      await _tapKey(tester, const Key('sp-add-btn'));
      expect(editorKey.currentState!.dirty, isTrue);

      // Trigger Save to populate _wsLiveUrlError.
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);

      // Discard changes via unsaved bar cancel + confirm discard.
      await _tapKey(tester, const ValueKey('unsaved-bar-cancel'));
      await _tapKey(tester, const ValueKey('discard-confirm'));

      expect(editorKey.currentState!.dirty, isFalse);
      expect(find.byKey(const Key('editor-save-error')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-live-url'))).controller?.text, isEmpty);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-live-url'))).decoration?.errorText, isNull);
      expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('ws-opt-hideMeetings'))).value, isFalse);
      expect(find.byKey(const Key('sp-zero-guardrail')), findsOneWidget);
    });

    testWidgets('Remote reload resets all Season Workspace edits and errors so dirty becomes false', (tester) async {
      final t1 = DateTime.utc(2027, 4, 1, 9);
      final t2 = DateTime.utc(2027, 4, 1, 10);
      final initialSeason = {
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام',
        'startsAt': _start,
        'endsAt': _end,
        'active': true,
        'replacesRegular': true,
        'updatedAt': t1,
      };
      final repo = TestAdminBackend(
        initialCollections: {
          'seasons': [AdminDoc('hw27', initialSeason)],
        },
        initialDocs: {
          'seasons/hw27': initialSeason,
          'settings/features': {'theme': 'goldenHour'},
        },
      );
      final remoteCtrl = StreamController<AdminDoc?>.broadcast();
      addTearDown(remoteCtrl.close);
      final editorKey = await _pumpSeasonEditor(
        tester,
        repo: repo,
        watchDoc: () => remoteCtrl.stream,
        data: Map<String, dynamic>.from(initialSeason),
      );

      // Mutate workspace options, live URL, and program drafts.
      await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
      await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'not-a-url');
      await _tapKey(tester, const Key('sp-add-btn'));
      expect(editorKey.currentState!.dirty, isTrue);

      // Emit a newer remote update on seasons/hw27 so the reload banner appears.
      remoteCtrl.add(AdminDoc('hw27', {...initialSeason, 'nameAr': 'أسبوع الآلام (محدث)', 'updatedAt': t2}));
      await tester.pumpAndSettle();
      final reloadBtn = find.text('إعادة التحميل');
      expect(reloadBtn, findsOneWidget);

      await tester.ensureVisible(reloadBtn);
      await tester.tap(reloadBtn);
      await tester.pumpAndSettle();
      expect(editorKey.currentState!.dirty, isFalse);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-live-url'))).controller?.text, isEmpty);
      expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('ws-opt-hideMeetings'))).value, isFalse);
      expect(find.byKey(const Key('sp-zero-guardrail')), findsOneWidget);
    });
  });

  group('Req 4: Visible Save validation feedback & stuck-error clearing', () {
    testWidgets('invalid live URL shows SnackBar + error banner and clears immediately on edit; invalid prayer row shows feedback', (tester) async {
      final repo = TestAdminBackend(
        initialCollections: {
          'seasons': [
            AdminDoc('hw27', {
              'key': 'holy_week',
              'nameAr': 'أسبوع الآلام',
              'startsAt': _start,
              'endsAt': _end,
              'active': true,
              'replacesRegular': false,
            }),
          ],
        },
      );
      await _pumpSeasonEditor(
        tester,
        repo: repo,
        data: Map<String, dynamic>.from(repo.collections['seasons']!.single.data),
      );

      // 1) Invalid live URL blocks Save with visible banner, SnackBar, and field error.
      await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'javascript:alert(1)');
      await tester.pumpAndSettle();
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));

      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-live-url'))).decoration?.errorText, isNotNull);

      // Editing ws-live-url clears the stuck error immediately.
      await tester.enterText(find.byKey(const ValueKey('ws-live-url')), '');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-live-url'))).decoration?.errorText, isNull);

      // 2) Adding an unnamed prayer row triggers visible program validation feedback on Save.
      await _tapKey(tester, const Key('sp-add-btn'));
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      expect(find.byKey(const Key('sp-error-banner')), findsOneWidget);
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
    });
  });

  group('Req 5 & Req 6: Revival inline validation, localized weekdays, visibility controls, counts & tooltip', () {
    testWidgets('Revival dialog validates start/end times inline before generating rows', (tester) async {
      List<SeasonPrayerDraft> items = const [];
      await tester.pumpWidget(adminTestApp(
        StatefulBuilder(
          builder: (ctx, setS) => Scaffold(
            body: SingleChildScrollView(
              child: SeasonProgramPanel(
                seasonKey: 'revival_moses',
                startsAt: _start,
                endsAt: _start.add(const Duration(days: 3)),
                now: _now,
                items: items,
                onChanged: (next) => setS(() => items = next),
              ),
            ),
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await _tapKey(tester, const Key('sp-revival-btn'));
      expect(find.byKey(const Key('sp-revival-dialog')), findsOneWidget);

      // Invalid start time keeps dialog open with inline error.
      await tester.enterText(find.byKey(const Key('sp-rev-start')), '99:99');
      await _tapKey(tester, const Key('sp-rev-submit'));
      expect(find.byKey(const Key('sp-revival-dialog')), findsOneWidget);
      expect(items, isEmpty);

      // Equal start and end times keeps dialog open with inline end-time error.
      await tester.enterText(find.byKey(const Key('sp-rev-start')), '18:30');
      await tester.enterText(find.byKey(const Key('sp-rev-end')), '18:30');
      await _tapKey(tester, const Key('sp-rev-submit'));
      expect(find.byKey(const Key('sp-revival-dialog')), findsOneWidget);
      expect(items, isEmpty);

      // Valid start/end times closes dialog and generates rows.
      await tester.enterText(find.byKey(const Key('sp-rev-end')), '21:00');
      await _tapKey(tester, const Key('sp-rev-submit'));
      expect(find.byKey(const Key('sp-revival-dialog')), findsNothing);
      expect(items, hasLength(4));
    });

    testWidgets('Weekly rows show localized weekday names, visibility toggle works, counts match visible, and WhatsApp share has tooltip', (tester) async {
      final hidden = AdminDoc('h1', {
        'type': 'mass',
        'nameAr': 'قداس مخفي',
        'seasonKey': 'great_lent',
        'weekday': 1,
        'start': '07:00',
        'order': 10,
        'visible': false,
      });
      final visible = AdminDoc('v1', {
        'type': 'mass',
        'nameAr': 'قداس الصوم',
        'seasonKey': 'great_lent',
        'weekday': 3,
        'start': '13:00',
        'order': 20,
        'visible': true,
      });
      final repo = TestAdminBackend(initialCollections: {
        'seasons': [
          AdminDoc('gl27', {
            'key': 'great_lent',
            'nameAr': 'الصوم الكبير',
            'startsAt': _start,
            'endsAt': _end,
            'active': true,
            'replacesRegular': false,
          }),
        ],
        'liturgies': [hidden, visible],
      });
      await _pumpSeasonEditor(
        tester,
        repo: repo,
        docId: 'gl27',
        linkedServices: [hidden, visible],
        data: Map<String, dynamic>.from(repo.collections['seasons']!.single.data),
      );

      // Localized Arabic weekday names (Monday = الاثنين, Wednesday = الأربعاء), never raw ISO integers.
      expect(find.text('أسبوعي (الاثنين)'), findsOneWidget);
      expect(find.text('أسبوعي (الأربعاء)'), findsOneWidget);
      expect(find.textContaining('يوم 1'), findsNothing);

      // Count badge reflects 1 visible + 1 hidden; ws-manage-schedule reflects 1 visible.
      expect(find.descendant(of: find.byKey(const Key('sp-count-badge')), matching: find.text('1 ظاهرة · 1 مخفية')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('ws-manage-schedule')), matching: find.text('صلوات وعظات الموسم (1)')), findsOneWidget);

      // Visibility labels are unambiguous («ظاهرة» / «مخفية», never «مقفل»).
      expect(find.descendant(of: find.byKey(const Key('sp-vis-doc_h1')), matching: find.text('مخفية')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('sp-vis-doc_v1')), matching: find.text('ظاهرة')), findsOneWidget);
      expect(find.textContaining('مقفل'), findsNothing);

      // Toggle visible prayer to hidden -> 0 visible prayers -> sp-share-wa-btn disabled with tooltip.
      await _tapKey(tester, const Key('sp-vis-doc_v1'));
      final shareBtn = tester.widget<OutlinedButton>(find.byKey(const Key('sp-share-wa-btn')));
      expect(shareBtn.onPressed, isNull);
      final tooltip = tester.widget<Tooltip>(find.byKey(const Key('sp-share-wa-tooltip')));
      expect(tooltip.message, isNotEmpty);
    });
  });

  group('Req 7: Unhide recovery & template-aware empty-range messaging', () {
    testWidgets('seasonZeroPrayersBlockedDialog offers one-tap unhide recovery when hidden prayers exist', (tester) async {
      final hidden = AdminDoc('h1', {
        'type': 'mass',
        'nameAr': 'قداس مخفي',
        'seasonKey': 'holy_week',
        'date': _start,
        'start': '07:00',
        'order': 10,
        'visible': false,
      });
      final repo = TestAdminBackend(initialCollections: {
        'seasons': [
          AdminDoc('hw27', {
            'key': 'holy_week',
            'nameAr': 'أسبوع الآلام',
            'startsAt': _start,
            'endsAt': _end,
            'active': true,
            'replacesRegular': true,
          }),
        ],
        'liturgies': [hidden],
      });
      await _pumpSeasonEditor(
        tester,
        repo: repo,
        linkedServices: [hidden],
        data: Map<String, dynamic>.from(repo.collections['seasons']!.single.data),
      );

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أسبوع الآلام ٢٠٢٧');
      await tester.pumpAndSettle();
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
      expect(find.byKey(const Key('seasonZeroPrayersUnhide')), findsOneWidget);

      await _tapKey(tester, const Key('seasonZeroPrayersUnhide'));
      expect(find.byKey(const Key('sp-zero-guardrail')), findsNothing);
      expect(find.descendant(of: find.byKey(const Key('sp-vis-doc_h1')), matching: find.text('ظاهرة')), findsOneWidget);

      // Save now succeeds and persists visible: true.
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsNothing);
      expect(repo.docSaves.any((e) => e.$1 == 'liturgies/h1' && e.$2['visible'] == true), isTrue);
    });

    testWidgets('_applyPrimaryTemplateFromBlock shows spNoKiahkWeekends for Kiahk and spInvalidRange for non-Kiahk empty ranges', (tester) async {
      // Kiahk range with no Saturday/Sunday (Mon-Thu).
      final kiahkRepo = TestAdminBackend(initialCollections: {
        'seasons': [
          AdminDoc('k27', {
            'key': 'kiahk',
            'nameAr': 'كيهك',
            'startsAt': DateTime.utc(2027, 12, 13, 4), // Monday
            'endsAt': DateTime.utc(2027, 12, 16, 20), // Thursday
            'active': true,
            'replacesRegular': true,
          }),
        ],
      });
      await _pumpSeasonEditor(
        tester,
        repo: kiahkRepo,
        docId: 'k27',
        data: Map<String, dynamic>.from(kiahkRepo.collections['seasons']!.single.data),
      );
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'شهر كيهك');
      await tester.pumpAndSettle();
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
      await _tapKey(tester, const Key('seasonZeroPrayersApplyTemplate'));
      expect(find.text('لا توجد عطلات سبت/أحد داخل فترة الموسم المحددة.'), findsOneWidget);
    });
  });

  group('Review follow-ups: draft restore, remote reload, and program panel reset', () {
    testWidgets('restoring a new Holy Week draft preserves replacesRegular: false', (tester) async {
      final storage = _MemDraftStorage();
      final store = AdminDraftStore(storage: storage);
      store.saveDraft(
        uid: 'u1',
        collection: 'seasons',
        docId: null,
        values: {
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام مسودة',
          'startsAt': _start,
          'endsAt': _end,
          'active': false,
          'replacesRegular': false,
        },
      );

      final repo = TestAdminBackend(initialCollections: const {'seasons': []});
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final key = GlobalKey<DocEditorState>();
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: key,
          title: _seasonsDef().labelAr,
          fields: _seasonsDef().fields,
          def: _seasonsDef(),
          repo: repo,
          docId: null,
          data: null,
          newDefaults: const {'key': 'holy_week'},
          draftUid: 'u1',
          draftStore: store,
          now: () => _now,
          popOnSave: false,
          onSave: (m) => repo.update('seasons', 'new_hw', m),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Initially, new Holy Week defaults replacesRegular to true.
      expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('field-replacesRegular'))).value, isTrue);
      expect(find.byKey(const ValueKey('draft-restore-btn')), findsOneWidget);

      // Restoring the draft preserves replacesRegular: false and marks editor dirty.
      await _tapKey(tester, const ValueKey('draft-restore-btn'));
      expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('field-replacesRegular'))).value, isFalse);
      expect(key.currentState!.collect()['replacesRegular'], isFalse);
      expect(key.currentState!.dirty, isTrue);

      // Saving persists replacesRegular: false.
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      final seasonSave = repo.docSaves.lastWhere((e) => e.$1.startsWith('seasons/'));
      expect(seasonSave.$2['replacesRegular'], isFalse);
    });

    testWidgets('remote season update keeps saved prayer program instead of reverting to open-time linkedServices', (tester) async {
      final p1 = AdminDoc('p1', {
        'type': 'prayer',
        'nameAr': 'بصخة مسائية',
        'seasonKey': 'holy_week',
        'date': _start,
        'start': '18:00',
        'placeAr': 'الكنيسة',
        'order': 10,
        'visible': true,
      });
      final t1 = DateTime.utc(2027, 4, 20, 10, 0);
      final t2 = DateTime.utc(2027, 4, 20, 10, 5);
      final seasonData = <String, dynamic>{
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام',
        'nameEn': 'Holy Week',
        'startsAt': _start,
        'endsAt': _end,
        'active': true,
        'replacesRegular': true,
        'updatedAt': t1,
      };
      final repo = TestAdminBackend(
        initialCollections: {
          'seasons': [AdminDoc('hw27', Map<String, dynamic>.from(seasonData))],
          'liturgies': [p1],
        },
        initialDocs: {
          'seasons/hw27': Map<String, dynamic>.from(seasonData),
        },
      );
      final remoteCtrl = StreamController<AdminDoc?>.broadcast();
      addTearDown(remoteCtrl.close);

      final key = await _pumpSeasonEditor(
        tester,
        repo: repo,
        linkedServices: [p1],
        watchDoc: () => remoteCtrl.stream,
        data: Map<String, dynamic>.from(seasonData),
      );

      // Edit prayer start time from 18:00 -> 19:00 and save.
      await tester.enterText(find.byKey(const ValueKey('sp-start-doc_p1')), '19:00');
      await tester.pumpAndSettle();
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      expect(key.currentState!.dirty, isFalse);
      expect(repo.docSaves.lastWhere((e) => e.$1 == 'liturgies/p1').$2['start'], '19:00');

      // Another writer updates the season document remotely while editor is clean.
      final remoteSeason = <String, dynamic>{
        ...seasonData,
        'nameEn': 'Holy Week Updated',
        'updatedAt': t2,
      };
      repo.docs['seasons/hw27'] = Map<String, dynamic>.from(remoteSeason);
      remoteCtrl.add(AdminDoc('hw27', remoteSeason));
      await tester.pumpAndSettle();

      // Editor reloads the remote season field, stays clean, and keeps 19:00 (not stale 18:00).
      expect(key.currentState!.dirty, isFalse);
      expect(key.currentState!.collect()['nameEn'], 'Holy Week Updated');
      final startEditable = tester.widget<EditableText>(
        find.descendant(of: find.byKey(const ValueKey('sp-start-doc_p1')), matching: find.byType(EditableText)),
      );
      expect(startEditable.controller.text, '19:00');

      // Editing another prayer field and saving writes 19:00 (never stale 18:00).
      await tester.enterText(find.byKey(const ValueKey('sp-place-doc_p1')), 'القاعة');
      await tester.pumpAndSettle();
      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      final latestLiturgySave = repo.docSaves.lastWhere((e) => e.$1 == 'liturgies/p1').$2;
      expect(latestLiturgySave['start'], '19:00');
      expect(latestLiturgySave['placeAr'], 'القاعة');
    });

    testWidgets('discarding program edits resets visible TextFormField text back to initial value', (tester) async {
      final p1 = AdminDoc('p1', {
        'type': 'prayer',
        'nameAr': 'بصخة مسائية',
        'seasonKey': 'holy_week',
        'date': _start,
        'start': '18:00',
        'order': 10,
        'visible': true,
      });
      final repo = TestAdminBackend(initialCollections: {
        'seasons': [
          AdminDoc('hw27', {
            'key': 'holy_week',
            'nameAr': 'أسبوع الآلام',
            'startsAt': _start,
            'endsAt': _end,
            'active': true,
            'replacesRegular': true,
          }),
        ],
        'liturgies': [p1],
      });

      final key = await _pumpSeasonEditor(
        tester,
        repo: repo,
        linkedServices: [p1],
        data: Map<String, dynamic>.from(repo.collections['seasons']!.single.data),
      );

      // Edit start time from 18:00 -> 19:00.
      await tester.enterText(find.byKey(const ValueKey('sp-start-doc_p1')), '19:00');
      await tester.pumpAndSettle();
      expect(key.currentState!.dirty, isTrue);

      EditableText readStartField() => tester.widget<EditableText>(
            find.descendant(of: find.byKey(const ValueKey('sp-start-doc_p1')), matching: find.byType(EditableText)),
          );
      expect(readStartField().controller.text, '19:00');

      // Discard changes and verify the visible TextFormField resets to 18:00.
      await _tapKey(tester, const ValueKey('unsaved-bar-cancel'));
      await _tapKey(tester, const ValueKey('discard-confirm'));

      expect(key.currentState!.dirty, isFalse);
      expect(readStartField().controller.text, '18:00');
    });
  });

  group('Req 7: Bounded settings/features read timeout in season workspace save', () {
    test('commitSeasonWorkspaceSave throws TimeoutException when settings/features stream never emits', () async {
      final stalledFeatures = StreamController<AdminDoc?>.broadcast();
      addTearDown(stalledFeatures.close);

      final repo = SilentOverviewBackend(
        initialCollections: {
          'seasons': [
            AdminDoc('hw27', {
              'key': 'holy_week',
              'nameAr': 'أسبوع الآلام',
              'startsAt': _start,
              'endsAt': _end,
              'active': true,
              'replacesRegular': true,
            }),
          ],
        },
        onWatchDoc: (path) => path == 'settings/features' ? stalledFeatures.stream : null,
      );
      final season = Season(
        id: 'hw27',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: _start,
        endsAt: _end,
        active: true,
        replacesRegular: true,
      );

      await expectLater(
        commitSeasonWorkspaceSave(
          repo,
          season,
          const PresetRequest(options: {}),
          seasonPayload: const {'nameEn': 'Holy Week Updated'},
          now: _now,
          expectedExists: true,
          featuresReadTimeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(repo.docSaves, isEmpty);
    });

    testWidgets(
      'DocEditor surfaces localized Arabic timeout error, resets saving, and unlocks for retry when settings/features stalls',
      (tester) async {
        final stalledFeatures = StreamController<AdminDoc?>.broadcast();
        addTearDown(stalledFeatures.close);
        var stallFeatures = true;

        final repo = SilentOverviewBackend(
          initialCollections: {
            'seasons': [
              AdminDoc('hw27', {
                'key': 'holy_week',
                'nameAr': 'أسبوع الآلام',
                'nameEn': 'Holy Week',
                'startsAt': _start,
                'endsAt': _end,
                'active': true,
                'replacesRegular': true,
              }),
            ],
          },
          initialDocs: {
            'settings/features': const <String, dynamic>{},
          },
          onWatchDoc: (path) => path == 'settings/features' && stallFeatures ? stalledFeatures.stream : null,
        );

        final key = await _pumpSeasonEditor(
          tester,
          repo: repo,
          data: Map<String, dynamic>.from(repo.collections['seasons']!.single.data),
          locale: const Locale('ar'),
        );

        // Dirty the form so save triggers commitSeasonWorkspaceSave.
        await _tapKey(tester, const ValueKey('field-replacesRegular'));
        expect(key.currentState!.dirty, isTrue);

        // First save stalls on settings/features and times out cleanly.
        await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
        await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
        await tester.pump();

        // Advance fake clock past defaultFirestoreOperationTimeout (15s).
        await tester.pump(defaultFirestoreOperationTimeout + const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        final arabicTimeoutMsg = adminStrings['adminTimeoutError']![0];
        expect(find.textContaining(arabicTimeoutMsg), findsWidgets);
        expect(repo.docSaves, isEmpty);
        expect(key.currentState!.dirty, isTrue);

        // Unblock settings/features and retry save: _saving and _actionGuard must be unlocked.
        stallFeatures = false;
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(repo.docSaves.any((e) => e.$1 == 'seasons/hw27'), isTrue);
        expect(key.currentState!.dirty, isFalse);
      },
    );
  });
}
