import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/confirm_named.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/save_diff.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeBackend extends AdminBackend {
  final Map<String, Map<String, dynamic>> docs;
  int saveCalls = 0;

  _FakeBackend({Map<String, Map<String, dynamic>>? docs})
      : docs = {
          for (final e in (docs ?? const {}).entries) e.key: Map<String, dynamic>.from(e.value),
        };

  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(
        docs[path] == null ? null : AdminDoc(path.split('/').last, docs[path]!),
      );

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    saveCalls++;
    docs[path] = {...?docs[path], ...data};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrap(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: child,
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('buildSaveDiffRows unit tests', () {
    test('formats booleans, short strings, numbers, dates, and long/complex fields using FieldDef labels', () {
      final initial = <String, dynamic>{
        'nameAr': 'كنيسة قديمة',
        'sample': true,
        'lat': 31.26,
        'historyAr': 'تاريخ قديم',
        'phones': <Map<String, dynamic>>[],
      };
      final current = <String, dynamic>{
        'nameAr': 'كنيسة جديدة',
        'sample': false,
        'lat': 31.30,
        'historyAr': 'تاريخ محدث',
        'phones': [
          {'labelAr': 'المكتب', 'number': '01012345678'},
        ],
      };

      final en = buildSaveDiffRows(churchInfoDoc.fields, initial, current, isAr: false);
      expect(en.overflowCount, 0);
      expect(en.rows.map((r) => r.label).toList(), [
        'Church name (Arabic)',
        'Unconfirmed data',
        'Latitude',
        'Phone numbers',
        'History (Arabic)',
      ]);
      expect(en.rows[0].oldValue, 'كنيسة قديمة');
      expect(en.rows[0].newValue, 'كنيسة جديدة');
      expect(en.rows[1].oldValue, adminStrings['switch_sample']![1]);
      expect(en.rows[1].newValue, adminStrings['switch_confirmed']![1]);
      expect(en.rows[2].oldValue, '31.26');
      expect(en.rows[2].newValue, '31.3');
      expect(en.rows[3].changedOnly, isTrue);
      expect(en.rows[4].changedOnly, isTrue);

      final ar = buildSaveDiffRows(churchInfoDoc.fields, initial, current, isAr: true);
      expect(ar.rows[0].label, 'اسم الكنيسة (عربي)');
      expect(ar.rows[1].oldValue, adminStrings['switch_sample']![0]);
      expect(ar.rows[1].newValue, adminStrings['switch_confirmed']![0]);
    });

    test('treats long single-line text (>36 chars) as changedOnly and resolves choices via tr', () {
      final initial = <String, dynamic>{
        'copticStrip': 'all',
        'liveUrl': '',
        'liveEndsAt': null,
      };
      final current = <String, dynamic>{
        'copticStrip': 'home',
        'liveUrl': 'https://youtube.com/watch?v=very-long-stream-identifier-12345',
        'liveEndsAt': DateTime.utc(2027, 4, 29, 18, 0),
      };
      String tr(String k) => switch (k) {
            'opt_all' => 'Every page',
            'opt_home' => 'Home only',
            _ => adminStrings[k]?[1] ?? k,
          };

      final diff = buildSaveDiffRows(todaySettingsDoc.fields, initial, current, isAr: false, tr: tr);
      expect(diff.rows.length, 3);
      expect(diff.rows[0].label, 'Coptic date strip');
      expect(diff.rows[0].oldValue, 'Every page');
      expect(diff.rows[0].newValue, 'Home only');
      expect(diff.rows[1].label, 'Stream link (YouTube / Facebook)');
      expect(diff.rows[1].changedOnly, isTrue);
      expect(diff.rows[2].label, 'Switch off automatically at (optional)');
      expect(diff.rows[2].oldValue, '—');
      expect(diff.rows[2].newValue, '2027-04-29 20:00');
    });

    test('caps rows at 12 and reports overflowCount', () {
      final fields = [
        for (var i = 0; i < 15; i++) FieldDef('f$i', 'حقل $i', 'Field $i', FieldType.text),
      ];
      final initial = {for (var i = 0; i < 15; i++) 'f$i': 'a$i'};
      final current = {for (var i = 0; i < 15; i++) 'f$i': 'b$i'};

      final diff = buildSaveDiffRows(fields, initial, current, isAr: false);
      expect(diff.rows.length, maxSaveDiffRows);
      expect(diff.overflowCount, 3);
      expect(diff.rows.first.label, 'Field 0');
      expect(diff.rows.last.label, 'Field 11');
    });

    test('reserves space for extraRows within the 12-row cap when 12+ fields change', () {
      final fields = [
        for (var i = 0; i < maxSaveDiffRows; i++) FieldDef('f$i', 'حقل $i', 'Field $i', FieldType.text),
      ];
      final initial = {for (var i = 0; i < maxSaveDiffRows; i++) 'f$i': 'a$i'};
      final current = {for (var i = 0; i < maxSaveDiffRows; i++) 'f$i': 'b$i'};
      const sideEffect = SaveDiffRow(
        label: 'Staged seasonal live stream',
        oldValue: 'Staged live-stream link',
        newValue: 'Cleared',
      );

      final diff = buildSaveDiffRows(
        fields,
        initial,
        current,
        isAr: false,
        extraRows: const [sideEffect],
      );
      expect(diff.rows.length, maxSaveDiffRows);
      expect(diff.overflowCount, 1);
      expect(diff.rows.first.label, 'Field 0');
      expect(diff.rows[maxSaveDiffRows - 2].label, 'Field 10');
      expect(diff.rows.last.label, 'Staged seasonal live stream');
      expect(diff.rows.last.newValue, 'Cleared');
    });

    test('formats FieldType.weekday and FieldType.time in Arabic and English with dash for null/empty', () {
      final litFields = collectionById('liturgies')!.fields;
      final initial = <String, dynamic>{
        'weekday': 7,
        'start': '07:00',
        'end': '',
      };
      final current = <String, dynamic>{
        'weekday': 5,
        'start': '18:00',
        'end': '20:30',
      };

      final ar = buildSaveDiffRows(litFields, initial, current, isAr: true);
      final arByLabel = {for (final r in ar.rows) r.label: r};
      expect(arByLabel['يوم الأسبوع (للجدول الأسبوعي)']?.oldValue, 'الأحد');
      expect(arByLabel['يوم الأسبوع (للجدول الأسبوعي)']?.newValue, 'الجمعة');
      expect(arByLabel['من']?.oldValue, '07:00 ص');
      expect(arByLabel['من']?.newValue, '06:00 م');
      expect(arByLabel['إلى']?.oldValue, '—');
      expect(arByLabel['إلى']?.newValue, '08:30 م');

      final en = buildSaveDiffRows(litFields, initial, current, isAr: false);
      final enByLabel = {for (final r in en.rows) r.label: r};
      expect(enByLabel['Weekday (weekly schedule)']?.oldValue, 'Sunday');
      expect(enByLabel['Weekday (weekly schedule)']?.newValue, 'Friday');
      expect(enByLabel['From']?.oldValue, '07:00 AM');
      expect(enByLabel['From']?.newValue, '06:00 PM');
      expect(enByLabel['To']?.oldValue, '—');
      expect(enByLabel['To']?.newValue, '08:30 PM');

      final cleared = buildSaveDiffRows(
        litFields,
        {'weekday': 5, 'start': '18:00'},
        {'weekday': null, 'start': null},
        isAr: true,
      );
      expect(cleared.rows[0].oldValue, 'الجمعة');
      expect(cleared.rows[0].newValue, '—');
      expect(cleared.rows[1].oldValue, '06:00 م');
      expect(cleared.rows[1].newValue, '—');
    });

    test('formats dynamic FieldType.choice (venue, audience, categoryId) and falls back to static adminStrings', () {
      final litFields = collectionById('liturgies')!.fields;
      final dynamicChoices = <String, List<(String, String)>>{
        'venues': [('main', 'الكنيسة الكبرى'), ('chapel', 'كنيسة الملاك')],
        'audiences': [('youth', 'الشباب'), ('all', 'للجميع')],
        'categories': [('cat-donations', 'التبرعات'), ('cat-youth', 'خدمة الشباب')],
      };

      final litDiff = buildSaveDiffRows(
        litFields,
        {'venue': 'main', 'audience': 'youth'},
        {'venue': 'chapel', 'audience': 'all'},
        isAr: true,
        dynamicChoices: dynamicChoices,
      );
      expect(litDiff.rows.map((r) => (r.oldValue, r.newValue)).toList(), [
        ('الكنيسة الكبرى', 'كنيسة الملاك'),
        ('الشباب', 'للجميع'),
      ]);

      final pagesFields = collectionById('pages')!.fields;
      final pageDiff = buildSaveDiffRows(
        pagesFields,
        {'categoryId': 'cat-donations'},
        {'categoryId': 'cat-youth'},
        isAr: true,
        dynamicChoices: dynamicChoices,
      );
      expect(pageDiff.rows.single.oldValue, 'التبرعات');
      expect(pageDiff.rows.single.newValue, 'خدمة الشباب');

      // Falls back to static adminStrings when dynamic option is not in dynamicChoices.
      final fallbackDiff = buildSaveDiffRows(
        pagesFields,
        {'placement': 'link'},
        {'placement': 'nav'},
        isAr: false,
      );
      expect(fallbackDiff.rows.single.oldValue, adminStrings['opt_placement_link']![1]);
      expect(fallbackDiff.rows.single.newValue, adminStrings['opt_placement_nav']![1]);
    });

    test('buildFallbackRevertDiffRows resolves FieldDef, feature keys, and maps unknown camelCase to confirmSaveOtherField',
        () {
      final ar = buildFallbackRevertDiffRows(
        ['nameAr', 'heroImageUrl', 'bannerEnabled', 'internalSecretFlag'],
        fields: churchInfoDoc.fields,
        isAr: true,
      );
      expect(ar.rows.map((r) => r.label).toList(), [
        'اسم الكنيسة (عربي)',
        adminStrings['heroImageUrl']![0],
        adminStrings['showBanner']![0],
        adminStrings['confirmSaveOtherField']![0],
      ]);
      expect(ar.rows.every((r) => r.changedOnly), isTrue);

      final en = buildFallbackRevertDiffRows(
        ['heroImageUrl', 'unknownCamelKey'],
        isAr: false,
      );
      expect(en.rows.map((r) => r.label).toList(), [
        adminStrings['heroImageUrl']![1],
        adminStrings['confirmSaveOtherField']![1],
      ]);
    });
  });

  group('buildFeaturesSaveDiffRows unit tests', () {
    test('reports section toggles, home order/hidden, theme, and caps overflow', () {
      final before = FeatureSettings.defaults;
      final after = before.copyWith(
        sections: {
          ...before.sections,
          Sections.meetings: false,
        },
        homeOrder: [
          HomeBlocks.alerts,
          HomeBlocks.banner,
          ...HomeBlocks.defaultOrder.skip(2),
        ],
        homeHidden: {HomeBlocks.map},
        theme: 'navy',
        heroTitleEn: 'Welcome',
      );

      String tr(String k) => switch (k) {
            'heroTitleEn' => 'Hero title (English)',
            _ => adminStrings[k]?[1] ?? k,
          };
      final diff = buildFeaturesSaveDiffRows(before, after, isAr: false, tr: tr);
      final labels = diff.rows.map((r) => r.label).toList();
      expect(labels, contains('Sunday school & meetings'));
      expect(labels, contains('Home page layout'));
      expect(labels, contains('Home page layout — Church map'));
      expect(labels, contains('Hero title (English)'));
      expect(labels, contains('Site theme & occasions'));

      final meetingsRow = diff.rows.firstWhere((r) => r.label == 'Sunday school & meetings');
      expect(meetingsRow.oldValue, 'Enabled');
      expect(meetingsRow.newValue, 'Off');

      final mapRow = diff.rows.firstWhere((r) => r.label == 'Home page layout — Church map');
      expect(mapRow.oldValue, 'Visible');
      expect(mapRow.newValue, 'Hidden');

      final themeRow = diff.rows.firstWhere((r) => r.label == 'Site theme & occasions');
      expect(themeRow.newValue, 'Navy');
    });

    test('caps features diff at 12 rows when more than 12 sections change', () {
      final before = FeatureSettings.defaults;
      final after = before.copyWith(
        sections: {for (final s in Sections.all) s: false},
      );
      final diff = buildFeaturesSaveDiffRows(before, after, isAr: true);
      expect(diff.rows.length, maxSaveDiffRows);
      expect(diff.overflowCount, Sections.all.length - maxSaveDiffRows);
    });
  });

  group('Save diff confirmation dialog widget tests', () {
    testWidgets('dirty FeaturesEditor shows diff; Cancel does not save; Confirm saves', (tester) async {
      tester.view.physicalSize = const Size(1000, 9000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      FeatureSettings? saved;
      await tester.pumpWidget(_wrap(
        Scaffold(
          body: FeaturesEditor(
            initial: FeatureSettings.defaults,
            onSave: (f) async => saved = f,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('features-heroMotion')));
      await tester.tap(find.byKey(const ValueKey('features-heroMotion')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();

      final diffList = find.byKey(const ValueKey('save-diff-list'));
      expect(diffList, findsOneWidget);
      expect(find.text('Confirm saving changes'), findsOneWidget);
      expect(find.descendant(of: diffList, matching: find.text('Hero motion & video')), findsOneWidget);
      expect(
        find.descendant(of: diffList, matching: find.text('${firstStrongIsolate('Enabled')} → ${firstStrongIsolate('Off')}')),
        findsOneWidget,
      );

      // Tap targets meet 48x48 dp accessibility minimum.
      expect(tester.getSize(find.byKey(const ValueKey('confirm-cancel'))).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(find.byKey(const ValueKey('confirm-ok'))).height, greaterThanOrEqualTo(48));

      // Cancel must not write.
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(find.byKey(const ValueKey('save-diff-list')), findsNothing);

      // Re-open and confirm writes.
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saved?.heroMotion, isFalse);
    });

    testWidgets('dirty Today DocEditor shows diff; Cancel does not write; Confirm saves', (tester) async {
      tester.view.physicalSize = const Size(1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _FakeBackend(docs: {
        'settings/features': {'copticStrip': 'all', 'liveEnabled': false},
      });
      await tester.pumpWidget(_wrap(ChurchInfoScreen(repo: repo, doc: todaySettingsDoc)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('field-liveEnabled')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      final diffList = find.byKey(const ValueKey('save-diff-list'));
      expect(diffList, findsOneWidget);
      expect(find.descendant(of: diffList, matching: find.text('Live-stream banner')), findsOneWidget);
      expect(
        find.descendant(of: diffList, matching: find.text('${firstStrongIsolate('Off')} → ${firstStrongIsolate('Enabled')}')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.saveCalls, 0);

      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.saveCalls, 1);
      expect(repo.docs['settings/features']!['liveEnabled'], isTrue);
    });

    testWidgets('ADR-141 Night-2: editing Stream link clears the staged liveUrl in the same save', (tester) async {
      tester.view.physicalSize = const Size(1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final endsAt = DateTime.utc(2027, 5, 1, 22);
      final repo = _FakeBackend(docs: {
        'settings/features': {
          'liveUrl': 'https://youtube.com/old',
          'seasonPreset': {
            'seasonId': 'hw',
            'seasonKey': 'holy_week',
            'appliedAt': DateTime.utc(2027, 4, 22),
            'startsAt': DateTime.utc(2027, 4, 25, 4),
            'endsAt': endsAt,
            'options': ['live'],
            'previous': {'seasonActive': false},
            'staged': {'liveUrl': 'https://youtu.be/staged', 'liveEndsAt': endsAt},
          },
        },
      });
      await tester.pumpWidget(_wrap(ChurchInfoScreen(repo: repo, doc: todaySettingsDoc)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-liveUrl')), 'https://youtube.com/new');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      final saved = repo.docs['settings/features']!;
      expect(saved['liveUrl'], 'https://youtube.com/new');
      final staged = (saved['seasonPreset'] as Map)['staged'] as Map;
      expect(staged.containsKey('liveUrl'), isFalse, reason: 'manual edit wins over the staged copy');
      expect(staged['liveEndsAt'], endsAt, reason: 'the untouched staged end stays');
    });

    testWidgets('dirty Church DocEditor shows diff at 320px x 200% and Cancel does not write', (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final repo = _FakeBackend(docs: {
        'settings/church': {
          'nameAr': 'كنيسة قديمة',
          'nameEn': 'Old Church',
          'addressAr': 'شارع ٤٥',
          'sample': true,
        },
      });
      await tester.pumpWidget(_wrap(ChurchInfoScreen(repo: repo, doc: churchInfoDoc)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'كنيسة جديدة');
      await tester.pump();
      final saveBtn = find.byKey(const ValueKey('unsaved-bar-save'));
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final diffList = find.byKey(const ValueKey('save-diff-list'));
      expect(diffList, findsOneWidget);
      expect(find.descendant(of: diffList, matching: find.text('Church name (Arabic)')), findsOneWidget);
      expect(
        find.descendant(
          of: diffList,
          matching: find.text('${firstStrongIsolate('كنيسة قديمة')} → ${firstStrongIsolate('كنيسة جديدة')}'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.saveCalls, 0);
    });

    testWidgets('more than 12 changed fields shows capped list and "and N more" line', (tester) async {
      tester.view.physicalSize = const Size(1000, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
        Scaffold(
          body: FeaturesEditor(
            initial: FeatureSettings.defaults,
            onSave: (_) async {},
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // Toggle 14 sections off (assistant is omitted from FeaturesEditor).
      for (final s in Sections.all.where((k) => k != Sections.assistant).take(14)) {
        await tester.tap(find.descendant(
          of: find.byKey(ValueKey('section-$s')),
          matching: find.byType(Switch),
        ));
      }
      await tester.pump();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('save-diff-list')), findsOneWidget);
      expect(find.byKey(const ValueKey('save-diff-more')), findsOneWidget);
      expect(find.text('and 2 more'), findsOneWidget);
    });

    testWidgets('confirmSaveDiff wraps values with FSI/PDI in RTL and uses localized confirmSaveFromTo Semantics',
        (tester) async {
      const diff = SaveDiffSummary(
        rows: [
          SaveDiffRow(label: 'الساعة الثابتة', oldValue: '06:00 م', newValue: '07:00 م'),
          SaveDiffRow(label: 'اسم الكنيسة (إنجليزي)', oldValue: 'Old Church', newValue: 'New Church'),
          SaveDiffRow(label: 'صورة الواجهة (رابط)', oldValue: 'https://ex.co/a.jpg', newValue: 'https://ex.co/b.jpg'),
          SaveDiffRow(label: 'اسم الكنيسة (عربي)', oldValue: 'كنيسة قديمة', newValue: 'كنيسة جديدة'),
        ],
      );

      await tester.pumpWidget(_wrap(
        Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              key: const ValueKey('open-rtl-diff'),
              onPressed: () => confirmSaveDiff(ctx, diff),
              child: const Text('Open'),
            ),
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.tap(find.byKey(const ValueKey('open-rtl-diff')));
      await tester.pumpAndSettle();

      expect(find.text('\u206806:00 م\u2069 ← \u206807:00 م\u2069'), findsOneWidget);
      expect(find.text('\u2068Old Church\u2069 ← \u2068New Church\u2069'), findsOneWidget);
      expect(find.text('\u2068https://ex.co/a.jpg\u2069 ← \u2068https://ex.co/b.jpg\u2069'), findsOneWidget);
      expect(find.text('\u2068كنيسة قديمة\u2069 ← \u2068كنيسة جديدة\u2069'), findsOneWidget);

      final semanticsWidgets = tester.widgetList<Semantics>(
        find.descendant(of: find.byKey(const ValueKey('save-diff-list')), matching: find.byType(Semantics)),
      );
      final labels = semanticsWidgets.map((s) => s.properties.label).whereType<String>().toList();
      expect(labels, contains('الساعة الثابتة: من 06:00 م إلى 07:00 م'));
      expect(labels, contains('اسم الكنيسة (إنجليزي): من Old Church إلى New Church'));
      expect(labels.any((l) => l.contains('->')), isFalse);
    });

    testWidgets('confirmSaveDiff uses English confirmSaveFromTo Semantics without literal ->', (tester) async {
      const diff = SaveDiffSummary(
        rows: [
          SaveDiffRow(label: 'Fixed time', oldValue: '06:00 PM', newValue: '07:00 PM'),
        ],
      );

      await tester.pumpWidget(_wrap(
        Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              key: const ValueKey('open-en-diff'),
              onPressed: () => confirmSaveDiff(ctx, diff),
              child: const Text('Open'),
            ),
          ),
        ),
        locale: const Locale('en'),
      ));
      await tester.tap(find.byKey(const ValueKey('open-en-diff')));
      await tester.pumpAndSettle();

      expect(find.text('\u206806:00 PM\u2069 → \u206807:00 PM\u2069'), findsOneWidget);
      final semanticsWidgets = tester.widgetList<Semantics>(
        find.descendant(of: find.byKey(const ValueKey('save-diff-list')), matching: find.byType(Semantics)),
      );
      final labels = semanticsWidgets.map((s) => s.properties.label).whereType<String>().toList();
      expect(labels, contains('Fixed time: from 06:00 PM to 07:00 PM'));
      expect(labels.any((l) => l.contains('->')), isFalse);
    });
  });

  group('confirmRevisionRevertDiff widget tests', () {
    testWidgets('empty diff delegates to buildFallbackRevertDiffRows, formats metadata, and confirms',
        _testRevertConfirmFallbackAndMeta);
    testWidgets('dirty state uses discard-unsaved summary, em-dash for null savedAt, and cancel returns false',
        _testRevertConfirmDirtyAndCancel);
    testWidgets('omits revert-meta-line when savedBy is empty and savedAt is null',
        _testRevertConfirmOmitsEmptyMeta);
  });
}

Future<List<bool>> _openRevertConfirm(
  WidgetTester tester,
  SaveDiffSummary diff,
  RevisionRevertMeta meta, {
  List<FieldDef> fields = const [],
}) async {
  final results = <bool>[];
  await tester.pumpWidget(_wrap(
    Scaffold(
      body: Builder(
        builder: (ctx) => TextButton(
          key: const ValueKey('open-revert-diff'),
          onPressed: () async {
            results.add(await confirmRevisionRevertDiff(ctx, diff, meta, fields: fields));
          },
          child: const Text('Open'),
        ),
      ),
    ),
    locale: const Locale('en'),
  ));
  await tester.tap(find.byKey(const ValueKey('open-revert-diff')));
  await tester.pumpAndSettle();
  return results;
}

Future<void> _testRevertConfirmFallbackAndMeta(WidgetTester tester) async {
  final results = await _openRevertConfirm(
    tester,
    const SaveDiffSummary(rows: []),
    (
      affectedKeys: const ['nameAr', 'themeColors', 'unknownInternalKey'],
      savedBy: 'admin@church.org',
      savedAt: DateTime.utc(2027, 4, 29, 18, 0),
      isDirty: false,
    ),
    fields: churchInfoDoc.fields,
  );

  expect(find.text('Church name (Arabic)'), findsOneWidget);
  expect(find.text(adminStrings['themeOccasionsDiff']![1]), findsOneWidget);
  expect(find.text(adminStrings['confirmSaveOtherField']![1]), findsOneWidget);
  expect(find.text('unknownInternalKey'), findsNothing);
  expect(find.text(adminStrings['revertConfirmSummary']![1]), findsOneWidget);
  final metaText = tester.widget<Text>(find.byKey(const ValueKey('revert-meta-line'))).data!;
  expect(metaText, allOf(contains('admin@church.org'), contains(ltrIsolate('2027-04-29 20:00'))));

  await tester.tap(find.byKey(const ValueKey('confirm-ok')));
  await tester.pumpAndSettle();
  expect(results, [true]);
}

Future<void> _testRevertConfirmDirtyAndCancel(WidgetTester tester) async {
  final results = await _openRevertConfirm(
    tester,
    const SaveDiffSummary(rows: [SaveDiffRow(label: 'Title', oldValue: 'A', newValue: 'B')]),
    (
      affectedKeys: const ['ignoredKey'],
      savedBy: 'editor@church.org',
      savedAt: null,
      isDirty: true,
    ),
  );

  expect(find.text('Title'), findsOneWidget);
  expect(find.text(adminStrings['revertConfirmSummaryDiscardUnsaved']![1]), findsOneWidget);
  final metaText = tester.widget<Text>(find.byKey(const ValueKey('revert-meta-line'))).data!;
  expect(metaText, allOf(contains('editor@church.org'), contains('—')));

  await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
  await tester.pumpAndSettle();
  expect(results, [false]);
}

Future<void> _testRevertConfirmOmitsEmptyMeta(WidgetTester tester) async {
  await _openRevertConfirm(
    tester,
    const SaveDiffSummary(rows: []),
    (
      affectedKeys: const ['bannerEnabled'],
      savedBy: '',
      savedAt: null,
      isDirty: false,
    ),
  );

  expect(find.byKey(const ValueKey('revert-meta-line')), findsNothing);
  expect(find.text(adminStrings['showBanner']![1]), findsOneWidget);
}
