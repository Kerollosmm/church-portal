import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('PR 3G: P2-27a & P2-27b — error summary banner & English switch', () {
    testWidgets('P2-27a: two invalid fields show summary of 2, tap opens card + focuses field, fixing clears summary',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final priestDef = collectionById('priests')!;
      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('err-summary-editor'),
          title: 'الآباء',
          fields: priestDef.fields,
          def: priestDef,
          popOnSave: false,
          data: const {'name': '', 'rank': 'priest', 'status': 'serving', 'order': 'not-int'},
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();

      expect(saved, isNull);
      expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
      expect(find.text('فيه حقلين محتاجين تصحيح'), findsOneWidget);
      expect(find.byKey(const ValueKey('error-summary-name')), findsOneWidget);
      expect(find.byKey(const ValueKey('error-summary-order')), findsOneWidget);

      // Tapping the order entry expands the closed advanced card and focuses field-order.
      await tester.tap(find.byKey(const ValueKey('error-summary-order')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-order')).hitTestable(), findsOneWidget);
      final orderFocus = FocusManager.instance.primaryFocus;
      expect(orderFocus, isNotNull);
      expect(
        find.ancestor(of: find.byWidgetPredicate((w) => w is Focus && w.focusNode == orderFocus), matching: find.byKey(const ValueKey('field-order'))),
        findsOneWidget,
      );

      // Fixing both invalid fields clears the error summary automatically.
      await tester.enterText(find.byKey(const ValueKey('field-order')), '5');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
      expect(find.text('فيه حقل واحد محتاج تصحيح'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('field-name')));
      await tester.enterText(find.byKey(const ValueKey('field-name')), 'أبونا يوحنا');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-error-summary')), findsNothing);
    });

    testWidgets('P2-27b: FeaturesEditor shows englishEnabled switch for owner only and saves only when changed',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      FeatureSettings? saved;
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: FeaturesEditor(
            key: const ValueKey('feat-editor-role'),
            initial: FeatureSettings.defaults,
            isOwner: false,
            onSave: (f) async => saved = f,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('features-englishEnabled')), findsNothing);

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: FeaturesEditor(
            key: const ValueKey('feat-owner-role'),
            initial: FeatureSettings.defaults,
            isOwner: true,
            onSave: (f) async => saved = f,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      final swFinder = find.byKey(const ValueKey('features-englishEnabled'));
      expect(swFinder, findsOneWidget);
      expect(tester.widget<AdminStateSwitch>(swFinder).value, isTrue);

      await tester.ensureVisible(swFinder);
      await tester.tap(swFinder);
      await tester.pumpAndSettle();
      expect(tester.widget<AdminStateSwitch>(swFinder).value, isFalse);

      // English text fields in FeaturesEditor disappear when englishEnabled is toggled off.
      expect(find.text('عنوان الصفحة الرئيسية (إنجليزي)'), findsNothing);

      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saved?.englishEnabled, isFalse);

      // featuresSaveWrites omits englishEnabled when unchanged from stored doc (safe for editors).
      final editorWrites = featuresSaveWrites(
        FeatureSettings.defaults.copyWith(theme: 'navy'),
        FeatureSettings.defaults.toMap(),
      );
      expect(editorWrites.first.containsKey('englishEnabled'), isFalse);

      final ownerWrites = featuresSaveWrites(
        FeatureSettings.defaults.copyWith(englishEnabled: false),
        FeatureSettings.defaults.toMap(),
      );
      expect(ownerWrites.first['englishEnabled'], isFalse);
    });

    testWidgets('P2-27b: DocEditor(englishEnabled: false) hides EN fields, saves Arabic-only, & preserves stored EN',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      final existingChurch = <String, dynamic>{
        'nameAr': 'كنيسة القديسين',
        'nameEn': 'St. Maximus Church',
        'addressAr': 'شارع ٤٥، العصافرة',
        'verseAr': 'الرب نوري',
        'verseEn': 'The Lord is my light',
        'verseRefAr': 'مز ٢٧: ١',
        'verseRef': 'Ps 27:1',
        'phones': [
          {'labelAr': 'المكتب', 'labelEn': 'Office', 'number': '035368888'},
        ],
        'altars': [
          {'nameAr': 'مذبح العذراء', 'nameEn': 'St. Mary Altar'},
        ],
      };

      // 1. Arabic-only new church info doc saves even though nameEn is marked required in schema.
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('church-ar-only'),
          title: churchInfoDoc.labelAr,
          fields: churchInfoDoc.fields,
          popOnSave: false,
          englishEnabled: false,
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-nameEn')), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'كنيسة العصافرة');
      await tester.enterText(find.byKey(const ValueKey('field-addressAr')), 'شارع ٤٥، العصافرة');
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!['nameAr'], 'كنيسة العصافرة');

      // 2. Editing an existing doc while englishEnabled is false preserves stored EN fields & subfields untouched.
      saved = null;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('church-preserve-en'),
          title: churchInfoDoc.labelAr,
          fields: churchInfoDoc.fields,
          data: existingChurch,
          popOnSave: false,
          englishEnabled: false,
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-nameEn')), findsNothing);
      expect(find.text('Office'), findsNothing);
      expect(find.text('St. Mary Altar'), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')).first, 'كنيسة القديسين الجديدة');
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saved, {'nameAr': 'كنيسة القديسين الجديدة'});

      // 3. Reopening with englishEnabled: true restores stored English values.
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('church-restored-en'),
          title: churchInfoDoc.labelAr,
          fields: churchInfoDoc.fields,
          data: {...existingChurch, ...?saved},
          popOnSave: false,
          englishEnabled: true,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      for (final gKey in const ['group-contacts', 'group-history']) {
        final tile = find.byKey(ValueKey(gKey));
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const ValueKey('field-nameEn')), findsNWidgets(2));
      expect(find.text('St. Maximus Church'), findsOneWidget);
      expect(find.text('Office'), findsOneWidget);
      expect(find.text('St. Mary Altar'), findsOneWidget);
    });

    testWidgets('P2-27b: _groupCard excludes EN fields so invalid stored EN does not block Arabic save',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      final meetingsDef = collectionById('meetings')!;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('meeting-ar-only-groups'),
          title: meetingsDef.labelAr,
          fields: meetingsDef.fields,
          def: meetingsDef,
          data: {
            'stage': 'youth',
            'nameAr': 'اجتماع الشباب',
            'speakerEn': 'S' * 250, // > 200 max when English enabled
            'detailsEn': 'D' * 10050, // > 10000 max when English enabled
            'contactNoteEn': 'N' * 600, // > 500 max when English enabled
          },
          popOnSave: false,
          englishEnabled: false,
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Grouped English fields must not be mounted inside group cards (even after expanding them).
      for (final gKey in const ['group-program', 'group-details', 'group-contacts']) {
        final tile = find.byKey(ValueKey(gKey));
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const ValueKey('field-speakerEn')), findsNothing);
      expect(find.byKey(const ValueKey('field-detailsEn')), findsNothing);
      expect(find.byKey(const ValueKey('field-contactNoteEn')), findsNothing);

      final nameAr = find.byKey(const ValueKey('field-nameAr'));
      await tester.ensureVisible(nameAr);
      await tester.enterText(nameAr, 'اجتماع الشباب الجديد');
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-error-summary')), findsNothing);
      expect(saved, {'nameAr': 'اجتماع الشباب الجديد'});
    });

    testWidgets('P2-27b: DocEditor.collect excludes hidden EN drafts when englishEnabled flips false',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      Widget buildEditor(bool en) => adminTestApp(
            DocEditor(
              key: const ValueKey('church-en-flip'),
              title: churchInfoDoc.labelAr,
              fields: churchInfoDoc.fields,
              data: const {
                'nameAr': 'كنيسة',
                'nameEn': 'St. Maximus',
                'addressAr': 'شارع ٤٥',
                'phones': [
                  {'number': '01223344556', 'labelAr': 'المكتب', 'labelEn': 'Office'},
                ],
              },
              popOnSave: false,
              englishEnabled: en,
              onSave: (d) async => saved = d,
            ),
            locale: const Locale('ar'),
          );

      await tester.pumpWidget(buildEditor(true));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-nameEn')), 'X' * 350);
      await tester.tap(find.byKey(const ValueKey('group-contacts')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-labelEn')).first, 'Draft Office');
      await tester.pumpAndSettle();

      await tester.pumpWidget(buildEditor(false));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('field-nameEn')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'كنيسة محدثة');
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(saved, {'nameAr': 'كنيسة محدثة'});
    });

    testWidgets('P2-27a: pending error focus clears after expansion/edit so subsequent typing keeps focus',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final meetingsDef = collectionById('meetings')!;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('meeting-focus-clear'),
          title: meetingsDef.labelAr,
          fields: meetingsDef.fields,
          def: meetingsDef,
          data: const {'stage': 'youth', 'nameAr': 'اجتماع', 'contactPhone': 'bad'},
          popOnSave: false,
          englishEnabled: false,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('editor-save'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      final errEntry = find.byKey(const ValueKey('error-summary-contactPhone'));
      expect(errEntry, findsOneWidget);

      await tester.ensureVisible(errEntry);
      await tester.tap(errEntry);
      await tester.pumpAndSettle();

      // Now focus nameAr and type multiline/long text; focus must stay on nameAr.
      final nameField = find.byKey(const ValueKey('field-nameAr'));
      await tester.ensureVisible(nameField);
      await tester.tap(nameField);
      await tester.pump();
      await tester.enterText(nameField, 'اجتماع محدث');
      await tester.pumpAndSettle();
      final editable = tester.widget<EditableText>(
        find.descendant(of: nameField, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue);
    });

    testWidgets('P2-27b: FeaturesEditor preserves stored EN fields and pageReset clears only AR when englishEnabled is false',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      FeatureSettings? saved;
      final initial = FeatureSettings.defaults.copyWith(
        heroTitleAr: 'كنيستنا',
        heroTitleEn: 'Our Church',
        bannerAr: 'أهلا',
        bannerEn: 'Welcome',
        footer: const FooterConfig(noteAr: 'ملحوظة', noteEn: 'Footer note'),
        dailyVerse: const DailyVerseConfig(
          mode: DailyVerseConfig.fixed,
          textAr: 'آية',
          refAr: 'مرجع',
          textEn: 'Verse EN',
          refEn: 'Ref EN',
        ),
        pageHeaders: const {
          'about': PageCustom(titleAr: 'عن الكنيسة', titleEn: 'About Church'),
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: FeaturesEditor(
            key: const ValueKey('feat-preserve-en'),
            initial: initial,
            isOwner: true,
            onSave: (v) async => saved = v,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // User edits EN hero title draft, then turns English off and resets the 'about' page header.
      await tester.enterText(find.byKey(const ValueKey('features-heroTitleEn')), 'Changed Draft');
      final swFinder = find.byKey(const ValueKey('features-englishEnabled'));
      await tester.ensureVisible(swFinder);
      await tester.tap(swFinder);
      await tester.pumpAndSettle();

      final aboutTile = find.byKey(const ValueKey('page-about'));
      await tester.ensureVisible(aboutTile);
      await tester.tap(aboutTile);
      await tester.pumpAndSettle();
      final resetBtn = find.byKey(const ValueKey('pageReset-about'));
      await tester.ensureVisible(resetBtn);
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('features-save'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.englishEnabled, isFalse);
      expect(saved!.heroTitleEn, 'Our Church');
      expect(saved!.bannerEn, 'Welcome');
      expect(saved!.footer.noteEn, 'Footer note');
      expect(saved!.dailyVerse.textEn, 'Verse EN');
      expect(saved!.pageHeader('about').titleAr, isEmpty);
      expect(saved!.pageHeader('about').titleEn, 'About Church');
    });

    testWidgets('P2-27b: OverviewScreen counts missing English only when englishEnabled is true', (tester) async {
      final opened = <String>[];
      final cols = <String, List<AdminDoc>>{
        'liturgies': [
          AdminDoc('l1', {'nameAr': 'قداس أول', 'nameEn': '', 'sample': false}),
        ],
      };

      final repoOn = TestAdminBackend(
        initialDocs: {
          'settings/features': {'liveEnabled': false, 'englishEnabled': true},
        },
        initialCollections: cols,
      );
      await tester.pumpWidget(adminTestApp(
        OverviewScreen(
          key: const ValueKey('ov-en-on'),
          repo: repoOn,
          role: AdminRoles.editor,
          onOpen: opened.add,
          now: () => DateTime.utc(2026, 11, 14, 12, 0),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      final tile = find.byKey(const ValueKey('attention-missingEnglish'));
      expect(tile, findsOneWidget);
      await tester.tap(tile);
      expect(opened, ['liturgies']);

      final repoOff = TestAdminBackend(
        initialDocs: {
          'settings/features': {'liveEnabled': false, 'englishEnabled': false},
        },
        initialCollections: cols,
      );
      await tester.pumpWidget(adminTestApp(
        OverviewScreen(
          key: const ValueKey('ov-en-off'),
          repo: repoOff,
          role: AdminRoles.editor,
          onOpen: (_) {},
          now: () => DateTime.utc(2026, 11, 14, 12, 0),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('attention-missingEnglish')), findsNothing);
      expect(find.byKey(const ValueKey('attention-all-clear')), findsOneWidget);
    });

    testWidgets('P2-27a/b: 320px at 200% RTL/LTR without overflow & Criterion S3 check for non-owner', (tester) async {
      tester.view.physicalSize = const Size(320, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final priestDef = collectionById('priests')!;
      for (final locale in [const Locale('ar'), const Locale('en')]) {
        await tester.pumpWidget(adminTestApp(
          DocEditor(
            key: ValueKey('err-320-${locale.languageCode}'),
            title: priestDef.labelAr,
            fields: priestDef.fields,
            def: priestDef,
            popOnSave: false,
            englishEnabled: false,
            data: const {'name': '', 'rank': 'priest', 'status': 'serving', 'order': 'bad'},
            onSave: (_) async {},
          ),
          locale: locale,
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('editor-save')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'DocEditor summary locale=${locale.languageCode}');

        await tester.pumpWidget(adminTestApp(
          Scaffold(
            body: FeaturesEditor(
              key: ValueKey('feat-320-${locale.languageCode}'),
              initial: FeatureSettings.defaults,
              isOwner: true,
              onSave: (_) async {},
            ),
          ),
          locale: locale,
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'FeaturesEditor locale=${locale.languageCode}');
      }

      // Criterion S3: no technical English terms in Arabic non-owner FeaturesEditor or DocEditor.
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: FeaturesEditor(
            key: const ValueKey('feat-s3'),
            initial: FeatureSettings.defaults.copyWith(englishEnabled: false),
            isOwner: false,
            onSave: (_) async {},
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      final allText = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
          .join(' ');
      for (final banned in ['Firebase', 'UID', 'App Check', 'Sentry', 'APK', 'HH:mm']) {
        expect(allText, isNot(contains(banned)));
      }
    });
  });
}
