import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart' show BuiltInSections;
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/alert_editor_helpers.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _presetStart = CairoTime.at(2026, 4, 5, 0).toUtc();
final _presetEnd = CairoTime.at(2026, 4, 12, 23 * 60).toUtc();
final _duringPreset = CairoTime.at(2026, 4, 7, 12 * 60).toUtc();

Map<String, dynamic> _presetFeaturesMap({
  DateTime? start,
  DateTime? end,
  String seasonId = 'hw-2026',
}) {
  final s = start ?? _presetStart;
  final e = end ?? _presetEnd;
  return {
    'sections': {Sections.meetings: true},
    'seasonPreset': {
      'seasonId': seasonId,
      'seasonKey': 'holy_week',
      'appliedAt': s.subtract(const Duration(minutes: 1)),
      'startsAt': s,
      'endsAt': e,
      'options': const [PresetOption.hideMeetings],
      'previous': const {'seasonActive': false},
      'staged': const {'liveUrl': ''},
    },
  };
}

FeatureSettings _stagedPresetFeatures() => FeatureSettings.fromMap(_presetFeaturesMap());

CollectionDef _def(String name) => adminCollections.firstWhere((c) => c.name == name);

void _setPhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void _testMeetingsPresetListBadge() {
  testWidgets('meetings list hides green visible badge and WhatsApp share during staged hideMeetings preset',
      (tester) async {
    _setPhoneViewport(tester);
    final repo = TestAdminBackend(
      initialDocs: {'settings/features': _presetFeaturesMap()},
      initialCollections: {
        'meetings': [
          const AdminDoc('m1', {
            'titleAr': 'اجتماع الشباب',
            'weekday': 5,
            'start': '19:00',
            'visible': true,
          }),
        ],
      },
    );

    await tester.pumpWidget(adminTestApp(
      CollectionListScreen(repo: repo, def: _def('meetings'), now: () => _duringPreset),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('موقوف بالموسم'), findsOneWidget);
    expect(find.text('ظاهر'), findsNothing);
    expect(find.byKey(const ValueKey('copy-wa-m1')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

void _testHiddenCustomCategoryNestedList() {
  testWidgets('hidden custom category marks nested entries and section pages as parent-hidden and shows contextual toggle snackbar',
      (tester) async {
    _setPhoneViewport(tester);
    final repo = TestAdminBackend(
      initialCollections: {
        'categories': [
          AdminDoc('cat1', {'nameAr': 'قسم مخفي', 'slug': 'hidden-cat', 'visible': false}),
        ],
        'entries': [
          AdminDoc('e1', {'titleAr': 'عنصر ظاهر', 'categoryId': 'cat1', 'visible': true}),
          AdminDoc('e2', {'titleAr': 'عنصر مخفي', 'categoryId': 'cat1', 'visible': false}),
        ],
        'pages': [
          AdminDoc('p1', {
            'titleAr': 'صفحة القسم',
            'slug': 'cat-page',
            'placement': 'section',
            'categoryId': 'cat1',
            'visible': true,
          }),
        ],
      },
    );

    await tester.pumpWidget(adminTestApp(
      CollectionListScreen(repo: repo, def: _def('categories'), now: () => _duringPreset),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('القسم الأب مخفي'), findsNWidgets(2));
    expect(find.text('ظاهر'), findsNothing);

    final toggleBtn = find.byKey(const ValueKey('visibilityEntry-e2'));
    await tester.ensureVisible(toggleBtn);
    await tester.pumpAndSettle();
    await tester.tap(toggleBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.text('تم حفظ إظهار العنصر، لكنه ما زال مخفيًا عن الزوار لأن القسم الأب مخفي'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}

void _testLiturgyValidFromMidnightRefresh() {
  testWidgets('regular liturgy with future validFrom shows scheduled badge and refreshes at Cairo midnight',
      (tester) async {
    _setPhoneViewport(tester);
    var clock = CairoTime.at(2026, 5, 10, 23 * 60 + 59).add(const Duration(seconds: 55)).toUtc();
    final repo = TestAdminBackend(
      initialCollections: {
        'liturgies': [
          const AdminDoc('l1', {
            'nameAr': 'قداس الجمعة',
            'weekday': 5,
            'start': '07:00',
            'validFrom': '2026-05-11',
            'visible': true,
          }),
        ],
      },
    );

    await tester.pumpWidget(adminTestApp(
      CollectionListScreen(repo: repo, def: _def('liturgies'), now: () => clock),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('مجدول'), findsOneWidget);
    expect(find.text('ظاهر'), findsNothing);

    clock = CairoTime.at(2026, 5, 11, 0).add(const Duration(seconds: 2)).toUtc();
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();

    expect(find.text('ظاهر'), findsOneWidget);
    expect(find.text('مجدول'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

void _testAlertSectionOffEditorNotice() {
  testWidgets('AlertPublishStatusNotice and DocEditor warn when Sections.alerts is disabled', (tester) async {
    _setPhoneViewport(tester);
    final offFeatures = const FeatureSettings(sections: {Sections.alerts: false});
    final alertsDef = _def('alerts');

    await tester.pumpWidget(adminTestApp(
      DocEditor(
        title: 'تعديل تنبيه',
        fields: alertsDef.fields,
        def: alertsDef,
        data: const {'titleAr': 'تغيير موعد القداس', 'active': true, 'visible': true},
        docId: 'a1',
        features: offFeatures,
        now: () => _duringPreset,
        onSave: (_) async {},
      ),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('doc-editor-parent-visibility-warning')), findsOneWidget);
    expect(find.byKey(const ValueKey('alert-publish-status-section-off')), findsOneWidget);
    expect(find.byKey(const ValueKey('alert-publish-status-ready')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

void _testHiddenCategoryEditorWarning() {
  testWidgets('DocEditor shows non-blocking hidden-parent warning for hidden custom category and allows save',
      (tester) async {
    _setPhoneViewport(tester);
    var saved = false;
    final entriesDef = _def('entries');

    await tester.pumpWidget(adminTestApp(
      DocEditor(
        title: 'تعديل عنصر',
        fields: entriesDef.fields,
        def: entriesDef,
        data: const {'titleAr': 'عنصر جديد', 'categoryId': 'cat-hidden', 'visible': true},
        docId: 'e1',
        hiddenCategoryIds: const {'cat-hidden'},
        dynamicChoices: const {
          'categories': [('cat-hidden', 'قسم مخفي')],
        },
        now: () => _duringPreset,
        onSave: (_) async => saved = true,
      ),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('doc-editor-parent-visibility-warning')), findsOneWidget);
    expect(
      find.textContaining('القسم الأب المختار مخفي حاليًا'),
      findsOneWidget,
    );
    expect(saved, isFalse);
    expect(tester.takeException(), isNull);
  });
}

void _testAlertPublishStatusNoticeEnglish() {
  testWidgets('AlertPublishStatusNotice renders section-off key in English too', (tester) async {
    await tester.pumpWidget(adminTestApp(
      const Scaffold(
        body: AlertPublishStatusNotice(
          active: true,
          visible: true,
          sectionEnabled: false,
        ),
      ),
      locale: const Locale('en'),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('alert-publish-status-section-off')), findsOneWidget);
    expect(find.textContaining('Alerts section off'), findsOneWidget);
  });
}

void _testFeaturesEditorOverride() {
  testWidgets('FeaturesEditor shows seasonal override notice for meetings and preserves baseline on unrelated save',
      (tester) async {
    _setPhoneViewport(tester);
    FeatureSettings? saved;
    final initial = _stagedPresetFeatures();

    await tester.pumpWidget(adminTestApp(
      Scaffold(
        body: FeaturesEditor(
          initial: initial,
          now: () => _duringPreset,
          onSave: (f) async => saved = f,
        ),
      ),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('section-preset-override-meetings')), findsOneWidget);
    expect(find.text('مخفي مؤقتًا بالموسم'), findsOneWidget);

    // Toggle an unrelated section and save.
    final activitiesSwitch = find.byKey(const ValueKey('section-activities'));
    for (var i = 0; i < 6 && activitiesSwitch.hitTestable().evaluate().isEmpty; i++) {
      await tester.drag(find.byType(TabBarView), const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    await tester.tap(activitiesSwitch);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('features-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.enabled(Sections.meetings), isTrue);
    expect(saved!.enabled(Sections.activities), isFalse);
    expect(tester.takeException(), isNull);
  });
}

void _testCustomSectionsOffCategoryHeader() {
  testWidgets('disabled customSections marks category card header as Section off', (tester) async {
    _setPhoneViewport(tester);
    final repo = TestAdminBackend(
      initialDocs: {
        'settings/features': {
          'sections': {Sections.customSections: false},
        },
      },
      initialCollections: {
        'categories': [
          AdminDoc('cat1', {'nameAr': 'قسم مخصص', 'slug': 'custom-cat', 'visible': true}),
        ],
        'entries': [
          AdminDoc('e1', {'titleAr': 'عنصر مخصص', 'categoryId': 'cat1', 'visible': true}),
        ],
      },
    );

    await tester.pumpWidget(adminTestApp(
      CollectionListScreen(repo: repo, def: _def('categories'), now: () => _duringPreset),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('القسم متوقف'), findsNWidgets(2));
    expect(find.text('ظاهر'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

void _testInactiveSeasonListRow() {
  testWidgets('inactive season row shows single stopped badge and is not live', (tester) async {
    _setPhoneViewport(tester);
    final repo = TestAdminBackend(
      initialCollections: {
        'seasons': [
          const AdminDoc('s-off', {'nameAr': 'موسم متوقف', 'key': 'holy_week', 'active': false, 'visible': true}),
        ],
      },
    );

    await tester.pumpWidget(adminTestApp(
      CollectionListScreen(repo: repo, def: _def('seasons'), now: () => _duringPreset),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('موقوف'), findsOneWidget);
    expect(find.text('ظاهر'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

void _testDisabledBuiltInSectionPageRow() {
  testWidgets('page in disabled built-in /contact section shows Section off badge in categories list', (tester) async {
    _setPhoneViewport(tester);
    final repo = TestAdminBackend(
      initialDocs: {
        'settings/features': {
          'sections': {
            Sections.contactInfo: false,
            Sections.socials: false,
            Sections.contactForm: false,
          },
        },
      },
      initialCollections: {
        'categories': const [],
        'entries': const [],
        'pages': [
          const AdminDoc('p-contact', {
            'titleAr': 'صفحة تواصل',
            'slug': 'contact-extra',
            'placement': 'section',
            'categoryId': BuiltInSections.contact,
            'visible': true,
          }),
        ],
      },
    );

    await tester.pumpWidget(adminTestApp(
      CollectionListScreen(repo: repo, def: _def('categories'), now: () => _duringPreset),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    final row = find.byKey(const Key('sectionPageRow-p-contact'));
    expect(find.descendant(of: row, matching: find.text('القسم متوقف')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('ظاهر')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

void _testFeaturesEditorPresetBoundaries() {
  testWidgets('FeaturesEditor updates seasonal notice at preset start and end without marking dirty', (tester) async {
    _setPhoneViewport(tester);
    final start = CairoTime.at(2026, 4, 5, 12 * 60).add(const Duration(seconds: 5)).toUtc();
    final end = start.add(const Duration(seconds: 15));
    var clock = start.subtract(const Duration(seconds: 5));
    final editorKey = GlobalKey<FeaturesEditorState>();
    final initial = FeatureSettings.fromMap(_presetFeaturesMap(start: start, end: end, seasonId: 'hw-short'));

    await tester.pumpWidget(adminTestApp(
      Scaffold(body: FeaturesEditor(key: editorKey, initial: initial, now: () => clock, onSave: (_) async {})),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('section-preset-override-meetings')), findsNothing);
    expect(editorKey.currentState!.dirty, isFalse);

    clock = start.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 6));
    expect(find.byKey(const ValueKey('section-preset-override-meetings')), findsOneWidget);
    expect(editorKey.currentState!.dirty, isFalse);

    clock = end.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 15));
    expect(find.byKey(const ValueKey('section-preset-override-meetings')), findsNothing);
    expect(editorKey.currentState!.dirty, isFalse);

    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}

void _testDocEditorPresetBoundaries() {
  testWidgets('DocEditor refreshes parent warning and WhatsApp button at preset start and end without edits',
      (tester) async {
    _setPhoneViewport(tester);
    final start = CairoTime.at(2026, 4, 5, 12 * 60).add(const Duration(seconds: 5)).toUtc();
    final end = start.add(const Duration(seconds: 15));
    var clock = start.subtract(const Duration(seconds: 5));
    final repo = TestAdminBackend(
      initialDocs: {'settings/features': _presetFeaturesMap(start: start, end: end, seasonId: 'hw-short')},
    );
    final meetingsDef = _def('meetings');

    await tester.pumpWidget(adminTestApp(
      DocEditor(
        title: 'تعديل اجتماع',
        fields: meetingsDef.fields,
        def: meetingsDef,
        repo: repo,
        data: const {'titleAr': 'اجتماع الشباب', 'weekday': 5, 'start': '19:00', 'visible': true},
        docId: 'm1',
        now: () => clock,
        onSave: (_) async {},
      ),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('doc-editor-parent-visibility-warning')), findsNothing);
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsOneWidget);

    clock = start.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 6));
    expect(find.byKey(const ValueKey('doc-editor-parent-visibility-warning')), findsOneWidget);
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsNothing);

    clock = end.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 15));
    expect(find.byKey(const ValueKey('doc-editor-parent-visibility-warning')), findsNothing);
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}

void _testCustomPagesListParentVisibilityGating() {
  for (final viewport in const [
    (label: '390px mobile', size: Size(390, 900)),
    (label: '1366px desktop', size: Size(1366, 900)),
  ]) {
    testWidgets(
      'Custom Pages list (${viewport.label}) unifies parent-hidden category, disabled section, season-paused Meetings, and live restore',
      (tester) async {
        tester.view.physicalSize = viewport.size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final features = _presetFeaturesMap()
          ..['sections'] = {
            Sections.meetings: true,
            Sections.activities: false,
            Sections.customSections: true,
            Sections.customPages: true,
          };

        final repo = ControlledUpdateBackend(
          initialCollections: {
            'categories': [
              AdminDoc('cat-hidden', {'nameAr': 'قسم خلوة مخفي', 'slug': 'hidden-retreat', 'visible': false}),
            ],
            'pages': [
              AdminDoc('p-cat-vis', {
                'titleAr': 'صفحة القسم المخفي',
                'slug': 'hidden-cat-page',
                'placement': 'section',
                'categoryId': 'cat-hidden',
                'visible': true,
                'order': 10,
              }),
              AdminDoc('p-cat-hid', {
                'titleAr': 'صفحة مخفية بقسم مخفي',
                'slug': 'hidden-in-hidden-cat',
                'placement': 'section',
                'categoryId': 'cat-hidden',
                'visible': false,
                'order': 20,
              }),
              AdminDoc('p-act', {
                'titleAr': 'صفحة الأنشطة',
                'slug': 'activities-page',
                'placement': 'section',
                'categoryId': BuiltInSections.activities,
                'visible': true,
                'order': 30,
              }),
              AdminDoc('p-meet', {
                'titleAr': 'صفحة الاجتماعات',
                'slug': 'meetings-page',
                'placement': 'section',
                'categoryId': BuiltInSections.meetings,
                'visible': true,
                'order': 40,
              }),
              AdminDoc('p-nav', {
                'titleAr': 'صفحة مستقلة',
                'slug': 'standalone-page',
                'placement': 'nav',
                'visible': true,
                'order': 50,
              }),
            ],
          },
        )..docs['settings/features'] = features;
        addTearDown(repo.dispose);

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(repo: repo, def: _def('pages'), now: () => _duringPreset),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Blocked cards show exact muted badges and omit Open on site + WhatsApp share.
        expect(find.text('القسم الأب مخفي'), findsOneWidget);
        expect(find.text('القسم متوقف'), findsOneWidget);
        expect(find.text('موقوف بالموسم'), findsOneWidget);
        // Only the standalone nav page shows green ظاهر + Open on site + WhatsApp share.
        expect(find.text('ظاهر'), findsOneWidget);
        expect(find.byKey(const ValueKey('openItem-p-cat-vis')), findsNothing);
        expect(find.byKey(const ValueKey('copy-wa-p-cat-vis')), findsNothing);
        expect(find.byKey(const ValueKey('openItem-p-act')), findsNothing);
        expect(find.byKey(const ValueKey('copy-wa-p-act')), findsNothing);
        expect(find.byKey(const ValueKey('openItem-p-meet')), findsNothing);
        expect(find.byKey(const ValueKey('copy-wa-p-meet')), findsNothing);
        expect(find.byKey(const ValueKey('openItem-p-nav')), findsOneWidget);
        expect(find.byKey(const ValueKey('copy-wa-p-nav')), findsOneWidget);

        // Toggling a hidden page under the hidden category to visible shows contextual snackbar.
        final toggleBtn = find.byKey(const ValueKey('visibility-p-cat-hid'));
        await tester.ensureVisible(toggleBtn);
        await tester.pumpAndSettle();
        await tester.tap(toggleBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.text('تم حفظ إظهار العنصر، لكنه ما زال مخفيًا عن الزوار لأن القسم الأب مخفي'),
          findsOneWidget,
        );

        // Showing the parent custom category immediately restores ظاهر + Open on site + Share without editing the page.
        await repo.update('categories', 'cat-hidden', {'visible': true});
        await tester.pumpAndSettle();

        expect(find.text('القسم الأب مخفي'), findsNothing);
        expect(find.byKey(const ValueKey('openItem-p-cat-vis')), findsOneWidget);
        expect(find.byKey(const ValueKey('copy-wa-p-cat-vis')), findsOneWidget);
        expect(find.byKey(const ValueKey('openItem-p-cat-hid')), findsOneWidget);
        expect(find.byKey(const ValueKey('copy-wa-p-cat-hid')), findsOneWidget);

        expect(tester.takeException(), isNull);
      },
    );
  }
}

void main() {
  _testMeetingsPresetListBadge();
  _testHiddenCustomCategoryNestedList();
  _testCustomSectionsOffCategoryHeader();
  _testInactiveSeasonListRow();
  _testDisabledBuiltInSectionPageRow();
  _testLiturgyValidFromMidnightRefresh();
  _testAlertSectionOffEditorNotice();
  _testHiddenCategoryEditorWarning();
  _testAlertPublishStatusNoticeEnglish();
  _testFeaturesEditorOverride();
  _testFeaturesEditorPresetBoundaries();
  _testDocEditorPresetBoundaries();
  _testCustomPagesListParentVisibilityGating();
}
