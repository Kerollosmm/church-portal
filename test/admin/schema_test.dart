import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('schema', () {
    test('every public content collection has an editor, with visibility where it is shown publicly', () {
      final names = adminCollections.map((c) => c.name).toSet();
      expect(names, containsAll(['alerts', 'seasons', 'liturgies', 'meetings', 'activities', 'facilities', //
        'priests', 'milestones', 'saints']));
      for (final c in adminCollections.where((c) => c.name != 'seasons')) {
        expect(c.hasVisible, isTrue, reason: c.id);
      }
      for (final colId in ['alerts', 'seasons']) {
        final active = collectionById(colId)!.fields.firstWhere((f) => f.key == 'active');
        expect(active.newBool, isFalse, reason: colId);
        expect(active.missingBool, isFalse, reason: colId);
        expect(active.hintAr, contains('فعّله'), reason: colId);
        expect(active.hintEn, isNotEmpty, reason: colId);
      }
      expect({for (final c in adminCollections) c.id}.length, adminCollections.length, reason: 'unique ids');
      for (final c in adminCollections.where((c) => c.orderable)) {
        expect(c.fields.any((f) => f.key == 'order'), isTrue, reason: c.id);
      }
    });

    test('church info exposes instagram, bishop, phones and altars', () {
      final keys = churchInfoDoc.fields.map((f) => f.key);
      expect(keys, containsAll(['instagram', 'bishopAr', 'bishopEn', 'phones', 'altars', 'lat', 'lng', 'facebook']));
    });

    test('priests collection includes serving & departed; departedPriests is merged', () {
      expect(collectionById('departedPriests'), isNull);
      final priests = collectionById('priests')!;
      expect(priests.matches({'status': 'departed'}), isTrue);
      expect(priests.matches({'status': 'serving'}), isTrue);
      expect(priests.matches(const {}), isTrue);
      expect(priests.fields.firstWhere((f) => f.key == 'status').defaultOption, 'serving');
      expect(priestStatus({'status': 'departed'}), 'departed');
      expect(priestStatus(const {}), 'serving');
      expect(reorderBase(priests), 0);
      expect(reorderBase(priests, status: 'departed'), 1000);
    });

    test('firestore.rules allow-lists cover every admin field and every seed key', () {
      final rules = File('firestore.rules').readAsStringSync();
      final seed = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
      for (final col in _contentCollections) {
        final adminKeys = adminCollections.where((c) => c.name == col).expand((c) => c.fields).map((f) => f.key);
        expect(_missingFromAllowList(rules, col, adminKeys), isEmpty, reason: '$col (admin fields)');
        final seedKeys = (seed[col] as Map).values.expand((doc) => (doc as Map).keys.cast<String>());
        expect(_missingFromAllowList(rules, col, seedKeys), isEmpty, reason: '$col (seed)');
      }
      expect(
        _missingFromAllowList(rules, 'settings/church', churchInfoDoc.fields.map((f) => f.key)),
        isEmpty,
        reason: 'settings/church (admin fields)',
      );
      expect(
        _missingFromAllowList(rules, 'settings/church', (seed['settings']['church'] as Map).keys.cast<String>()),
        isEmpty,
        reason: 'settings/church (seed)',
      );
      // settings/features: every key the app writes.
      final featuresBlock = rules.substring(rules.indexOf('function validFeatures('));
      expect(
        _missingQuotedKeys(featuresBlock, FeatureSettings.defaults.toMap().keys),
        isEmpty,
        reason: 'settings/features',
      );
      final sectionKeys =
          rules.substring(rules.indexOf('function sectionKeys()'), rules.indexOf('function validSections('));
      expect(_missingQuotedKeys(sectionKeys, Sections.all), isEmpty, reason: 'sections');
      expect(_missingQuotedKeys(featuresBlock, ThemePresets.all.keys), isEmpty, reason: 'themes');
    });

    testWidgets('DocEditor defaults active to false with hint on new alerts and seasons without changing missingBool',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      for (final colId in ['alerts', 'seasons']) {
        final def = collectionById(colId)!;
        // New doc starts inactive with the readiness hint
        await tester.pumpWidget(adminTestApp(
          DocEditor(title: def.labelAr, fields: def.fields, def: def, onSave: (_) async {}),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();
        final newEditor = tester.state<DocEditorState>(find.byType(DocEditor));
        expect(newEditor.collect()['active'], isFalse, reason: '$colId new active');
        expect(find.textContaining('فعّله'), findsOneWidget, reason: '$colId hint');

        // Existing doc missing `active` keeps missingBool (false)
        await tester.pumpWidget(KeyedSubtree(
          key: ValueKey('existing-$colId'),
          child: adminTestApp(
            DocEditor(
              title: def.labelAr,
              fields: def.fields,
              def: def,
              data: colId == 'alerts' ? {'titleAr': 'تنويه'} : {'key': 'lent', 'nameAr': 'الصوم'},
              onSave: (_) async {},
            ),
            locale: const Locale('ar'),
          ),
        ));
        await tester.pumpAndSettle();
        final existingEditor = tester.state<DocEditorState>(find.byType(DocEditor));
        expect(existingEditor.collect()['active'], isFalse, reason: '$colId missingBool');
      }
    });
  });

  group('PR #12: customization schema', () {
    const detailCols = ['meetings', 'activities', 'facilities', 'priests', 'milestones', 'saints'];

    test('imageList type, field groups and the image collections', () {
      expect(FieldType.values, contains(FieldType.imageList));
      expect(FieldGroup.values, [
        FieldGroup.basic,
        FieldGroup.program,
        FieldGroup.details,
        FieldGroup.media,
        FieldGroup.location,
        FieldGroup.contacts,
        FieldGroup.hero,
        FieldGroup.history,
      ]);
      expect(const FieldDef('x', 'x', 'x', FieldType.text).group, FieldGroup.basic);
      expect(imageCollections,
          ['alerts', 'seasons', 'meetings', 'activities', 'facilities', 'priests', 'milestones', 'saints',
            'entries', 'pages']);
      for (final c in adminCollections) {
        expect(c.fields.any((f) => f.key == 'image'), imageCollections.contains(c.name), reason: c.id);
      }
    });

    test('the 6 detail collections carry grouped details, media and contacts fields', () {
      for (final c in adminCollections.where((c) => detailCols.contains(c.name))) {
        final keys = c.fields.map((f) => f.key).toList();
        expect(keys.toSet().length, keys.length, reason: '${c.id}: duplicate keys');
        expect(_missingDetailFields(c), isEmpty, reason: '${c.id}: missing detail fields');
        _expectDetailAndMediaSpecs(c);
        _expectDetailContactsGroup(c);
        _expectDetailContactTypes(c, keys);
      }
      for (final c in adminCollections.where((c) => !detailCols.contains(c.name))) {
        // Liturgies / seasons also carry the programme group (ADR-041).
        expect(c.fields.every((f) => f.group == FieldGroup.basic || f.group == FieldGroup.program), isTrue, reason: c.id);
        expect(c.fields.map((f) => f.key), isNot(contains('detailsEnabled')), reason: c.id);
      }
    });

    test("BR-11: meetings' image and gallery warn about children's photos", () {
      final m = collectionById('meetings')!;
      for (final k in ['image', 'gallery']) {
        expect(_fieldDef(m, k).hintAr, contains('خصوصية الأطفال'), reason: k);
        expect(_fieldDef(m, k).hintEn, contains("Children's privacy"), reason: k);
      }
      expect(_fieldDef(collectionById('saints')!, 'gallery').hintEn, isEmpty);
    });

    test('image lists need no text validation', () {
      expect(validateFieldValue(const FieldDef('gallery', 'g', 'g', FieldType.imageList), null), isNull);
    });
  });

  group('PR #12: save split & detail links', () {
    final img = {'source': 'inline', 'mediaId': 'g1'};
    final row = {'titleAr': 'ع', 'titleEn': '', 'valueAr': 'ق', 'valueEn': ''};

    test('gallery and extraFields go in their own writes (rules expression budget)', () {
      expect(splitSavePayload(const {}), isEmpty);
      expect(splitSavePayload({'nameAr': 'x'}), [
        {'nameAr': 'x'}
      ]);
      expect(splitSavePayload({'nameAr': 'x', 'gallery': [img], 'extraFields': [row], 'detailsAr': 'd'}), [
        {'nameAr': 'x', 'detailsAr': 'd'},
        {'gallery': [img]},
        {'extraFields': [row]},
      ]);
      expect(splitSavePayload({'gallery': [img]}), [
        {'gallery': [img]}
      ]);
      expect(splitSavePayload({'extraFields': [row], 'gallery': [img]}), [
        {'gallery': [img]},
        {'extraFields': [row]},
      ]);
      // Today form (ADR-044): 20 church events go after the other Today keys.
      expect(splitSavePayload({'liveEnabled': true, 'dayEvents': ['e'], 'liveBadgeHideOnHome': false}), [
        {'liveEnabled': true, 'liveBadgeHideOnHome': false},
        {'dayEvents': ['e']},
      ]);
      expect(splitSavePayload({'liveEnabled': false, 'dayEvents': []}), [
        {'liveEnabled': false, 'dayEvents': []}
      ]);
      // Empty or cleared lists cost almost nothing: they stay in the first write.
      expect(splitSavePayload({'nameAr': 'x', 'gallery': [], 'extraFields': null}), [
        {'nameAr': 'x', 'gallery': [], 'extraFields': null}
      ]);
    });

    test('an extra-field row needs a title in Arabic or English, not both', () {
      final extra = collectionById('saints')!.fields.firstWhere((f) => f.key == 'extraFields');
      expect(validateRowAnyOf(extra, {'titleAr': 'ع', 'titleEn': ''}), isNull);
      expect(validateRowAnyOf(extra, {'titleAr': '', 'titleEn': 'Feast'}), isNull);
      expect(validateRowAnyOf(extra, {'titleAr': ' ', 'titleEn': '  ', 'valueAr': 'ق'}), 'requiredTitleAnyLang');
      expect(validateRowAnyOf(extra, const {}), 'requiredTitleAnyLang');
      expect(validateRowAnyOf(const FieldDef('phones', 'p', 'p', FieldType.objectList), const {}), isNull);
    });

    test('rows with a detail page open the item detail URL', () {
      String? path(String id, String col, Map<String, dynamic> data, {bool english = false}) =>
          itemPublicPathFor(collectionById(col)!, id, data, english: english);
      const on = {'detailsEnabled': true};
      expect(path('m1', 'meetings', on), '/church-education/m1');
      expect(path('a1', 'activities', on), '/church-activities/a1');
      expect(path('m1', 'meetings', on, english: true), '/church-education/m1?lang=en');
      expect(path('f1', 'facilities', {...on, 'descAr': 'وصف'}), '/public-services/f1');
      expect(path('f-empty', 'facilities', on), isNull);
      expect(path('p1', 'priests', on), '/about/priests/p1');
      expect(path('p2', 'priests', {...on, 'status': 'departed'}), '/about/priests/p2');
      expect(path('s1', 'saints', on), '/about/saints/s1');
      expect(path('h1', 'milestones', on), '/about/milestones/h1');
      // Untouched items (no field) have a page since PR #14.
      expect(path('m1', 'meetings', const {}), '/church-education/m1');
      // No detail page (switched off, hidden, or a collection without one): no link.
      expect(path('m1', 'meetings', const {'detailsEnabled': false}), isNull);
      expect(path('m1', 'meetings', const {'detailsEnabled': true, 'visible': false}), isNull);
      expect(path('l1', 'liturgies', on), isNull);
      expect(path('x/y', 'meetings', on), '/church-education/x%2Fy');
    });
  });

  group('admin list helpers', () {
    final def = collectionById('facilities')!;
    final docs = [
      const AdminDoc('a', {'nameEn': 'Nursery', 'nameAr': 'الحضانة', 'order': 20, 'visible': false}),
      const AdminDoc('b', {'nameEn': 'Library', 'nameAr': 'المكتبة', 'order': 10, 'sample': true}),
      const AdminDoc('c', {'nameEn': 'Halls', 'nameAr': 'القاعات'}),
    ];

    test('sorts orderable collections by order, unordered last', () {
      expect(sortAdminDocs(def, docs).map((d) => d.id), ['b', 'a', 'c']);
    });

    test('search and filters', () {
      expect(filterAdminDocs(def, docs, query: 'nursery').map((d) => d.id), ['a']);
      expect(filterAdminDocs(def, docs, query: 'المكتبة').map((d) => d.id), ['b']);
      expect(filterAdminDocs(def, docs, filter: ListFilter.hidden).map((d) => d.id), ['a']);
      expect(filterAdminDocs(def, docs, filter: ListFilter.visible).map((d) => d.id), ['b', 'c']);
      expect(filterAdminDocs(def, docs, filter: ListFilter.unconfirmed).map((d) => d.id), ['b']);
    });

    test('admin UIDs are validated', () {
      expect(isValidAdminUid('kD3x9Qa1bC2dE3fG4hI5jK6lM7n2'), isTrue);
      expect(isValidAdminUid('a/b'), isFalse);
      expect(isValidAdminUid(''), isFalse);
    });

    test('owners get the Admins screen, editors do not', () {
      expect(adminDestinations(AdminRoles.owner).map((d) => d.id), contains('admins'));
      expect(adminDestinations(AdminRoles.editor).map((d) => d.id), isNot(contains('admins')));
      expect(adminDestinations(AdminRoles.editor).map((d) => d.id), containsAll(['features', 'church', 'messages']));
    });
  });

  group('Phase 4 PR4B: details block validator & snippet summary', () {
    test('validateDetailsBlock enforces required AR summary/body and length bounds', () {
      expect(
        validateDetailsBlock(summaryAr: 'ملخص', bodyAr: 'نص التفاصيل'),
        isEmpty,
      );
      expect(
        validateDetailsBlock(
          summaryAr: 'أ' * detailsSummaryMax,
          bodyAr: 'ب' * detailsBodyMax,
          summaryEn: 'S' * detailsSummaryMax,
          bodyEn: 'E' * detailsBodyMax,
        ),
        isEmpty,
      );

      final missingBoth = validateDetailsBlock(summaryAr: '  \u001f ', bodyAr: '\u001e  ');
      expect(missingBoth.map((e) => (e.field, e.isEn, e.code)).toList(), [
        ('summary', false, 'blockDetailsSummaryRequired'),
        ('body', false, 'blockDetailsBodyRequired'),
      ]);

      final tooLongAll = validateDetailsBlock(
        summaryAr: 'أ' * (detailsSummaryMax + 1),
        bodyAr: 'ب' * (detailsBodyMax + 1),
        summaryEn: 'S' * (detailsSummaryMax + 1),
        bodyEn: 'E' * (detailsBodyMax + 1),
      );
      expect(tooLongAll.map((e) => (e.field, e.isEn, e.code)).toList(), [
        ('summary', false, 'blockDetailsSummaryTooLong'),
        ('body', false, 'blockDetailsBodyTooLong'),
        ('summary', true, 'blockDetailsSummaryTooLong'),
        ('body', true, 'blockDetailsBodyTooLong'),
      ]);

      // Partial EN is allowed by validator (public UI performs block-level AR fallback).
      expect(
        validateDetailsBlock(summaryAr: 'ملخص', bodyAr: 'نص', summaryEn: 'Only summary'),
        isEmpty,
      );
      expect(
        validateDetailsBlock(summaryAr: 'ملخص', bodyAr: 'نص', bodyEn: 'Only body'),
        isEmpty,
      );
    });

    test('validateDocument checks BlockTypes.details blocks on pages', () {
      final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
      Map<String, dynamic> pageWith(PageBlock b) => {
            'slug': 'details-check',
            'titleAr': 'عنوان',
            'blocks': [b.toMap()],
          };

      expect(
        validateDocument(
          pagesDef,
          pageWith(PageBlock.details(
            summaryAr: 'سؤال',
            bodyAr: 'إجابة',
            summaryEn: 'Question',
            bodyEn: 'Answer',
          )),
        ),
        isNull,
      );
      expect(
        validateDocument(pagesDef, pageWith(PageBlock.details(summaryAr: '', bodyAr: 'إجابة'))),
        'blockDetailsSummaryRequired',
      );
      expect(
        validateDocument(pagesDef, pageWith(PageBlock.details(summaryAr: 'سؤال', bodyAr: '   '))),
        'blockDetailsBodyRequired',
      );
      expect(
        validateDocument(
          pagesDef,
          pageWith(PageBlock.details(
            summaryAr: 'سؤال',
            bodyAr: 'إجابة',
            bodyEn: 'E' * (detailsBodyMax + 1),
          )),
        ),
        'blockDetailsBodyTooLong',
      );
    });

    test('blockSnippetSummary handles BlockTypes.details fallback order and clipping', () {
      expect(blockSnippetSummary(type: BlockTypes.details), '');
      expect(blockSnippetSummary(type: BlockTypes.details, textAr: '  \u001e  ', textEn: '\u001e'), '');
      expect(
        blockSnippetSummary(
          type: BlockTypes.details,
          textAr: 'ملخص عربي\u001eتفاصيل عربية',
          textEn: 'English summary\u001eEnglish body',
        ),
        'ملخص عربي',
      );
      expect(
        blockSnippetSummary(
          type: BlockTypes.details,
          textAr: '\u001eتفاصيل عربية',
          textEn: 'English summary\u001eEnglish body',
        ),
        'English summary',
      );
      expect(
        blockSnippetSummary(
          type: BlockTypes.details,
          textAr: '\u001eتفاصيل عربية',
          textEn: '\u001eEnglish body',
        ),
        'تفاصيل عربية',
      );
      expect(
        blockSnippetSummary(
          type: BlockTypes.details,
          textAr: '',
          textEn: '\u001eEnglish body only',
        ),
        'English body only',
      );
      final clipped = blockSnippetSummary(
        type: BlockTypes.details,
        textAr: 'تجربة ملخص طويل جداً يتجاوز أربعين حرفاً في المعاينة\u001eنص',
      );
      expect(clipped, isNotNull);
      expect(clipped!.endsWith('…'), isTrue);
      expect(clipped.length, 41);
    });
  });

  group('appInstallDoc schema & DocEditor', () {
    test('schema defines all 13 app install & APK fields', () {
      expect(appInstallDoc.fields.length, 13);
      final keys = appInstallDoc.fields.map((f) => f.key).toSet();
      expect(
        keys,
        containsAll([
          'installPrompt',
          'installTitleAr',
          'installTitleEn',
          'installBodyAr',
          'installBodyEn',
          'installAndroidUrl',
          'installAndroidUrl32',
          'installApkVersion',
          'installApkBuild',
          'installApkSizeMb',
          'installApkSize32Mb',
          'installReshowDays',
          'installRemindDays',
        ]),
      );
    });

    testWidgets('DocEditor renders appInstallDoc with initial values and saves only changed fields', (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      final initialData = <String, dynamic>{
        'installPrompt': true,
        'installTitleAr': 'تطبيق الكنيسة',
        'installTitleEn': 'Church App',
        'installBodyAr': 'نص الشريط',
        'installBodyEn': 'Banner text',
        'installAndroidUrl': 'https://example.com/app.apk',
        'installApkVersion': '1.1.0',
        'installApkBuild': 12,
        'installApkSizeMb': 18.4,
        'installReshowDays': 14,
        'installRemindDays': 3,
      };

      await tester.pumpWidget(adminTestApp(DocEditor(
        title: appInstallDoc.labelAr,
        fields: appInstallDoc.fields,
        data: initialData,
        popOnSave: false,
        onSave: (d) async => saved = d,
      )));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('editor-save')), findsOneWidget);
      for (final f in appInstallDoc.fields) {
        expect(find.byKey(ValueKey('field-${f.key}')), findsOneWidget, reason: 'Field ${f.key} must be rendered');
      }

      await tester.enterText(find.byKey(const ValueKey('field-installApkVersion')), '1.2.0');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!['installApkVersion'], '1.2.0');
      expect(saved!.containsKey('installApkBuild'), isFalse);
      expect(saved!.containsKey('installApkSizeMb'), isFalse);
      expect(saved!.containsKey('installPrompt'), isFalse);
    });
  });
}

const _contentCollections = [
  'alerts',
  'seasons',
  'liturgies',
  'meetings',
  'activities',
  'facilities',
  'priests',
  'milestones',
  'saints',
];

const _allowListFns = {
  'alerts': 'validAlert',
  'seasons': 'validSeason',
  'liturgies': 'validLiturgy',
  'meetings': 'validMeeting',
  'activities': 'validActivity',
  'facilities': 'validFacility',
  'priests': 'validPriest',
  'milestones': 'validMilestone',
  'saints': 'validSaint',
  'settings/church': 'validChurch',
};

String _ruleFunctionBody(String rules, String fnName) {
  final start = rules.indexOf('function $fnName(');
  expect(start, greaterThan(0), reason: fnName);
  return rules.substring(start, rules.indexOf('}', start));
}

Iterable<String> _quotedNames(String source) =>
    RegExp(r"'([A-Za-z]+)'").allMatches(source).map((m) => m.group(1)!);

Set<String> _allowedRuleKeys(String rules, String fnName) {
  final body = _ruleFunctionBody(rules, fnName);
  final list = RegExp(r'(?:keysAllowed\(|changed\.hasOnly\()\[([^\]]*)\]').firstMatch(body)!.group(1)!;
  final keys = _quotedNames(list).toSet();
  if (body.contains('concat(meta())')) {
    keys.addAll(const ['visible', 'sample', 'order', 'deletedAt', 'updatedAt', 'updatedBy']);
  }
  // PR #11: detail-page collections allow shared detail keys; ADR-041: programme keys.
  for (final shared in const ['programKeys', 'detailKeys']) {
    if (body.contains('concat($shared())')) {
      keys.addAll(_quotedNames(_ruleFunctionBody(rules, shared)));
    }
  }
  return keys;
}

List<String> _missingFromAllowList(String rules, String collection, Iterable<String> keys) {
  final fn = _allowListFns[collection];
  if (fn == null) throw ArgumentError.value(collection, 'collection');
  final allowed = _allowedRuleKeys(rules, fn);
  return {
    for (final k in keys)
      if (!allowed.contains(k)) k,
  }.toList();
}

List<String> _missingQuotedKeys(String block, Iterable<String> keys) => {
      for (final k in keys)
        if (!block.contains("'$k'")) k,
    }.toList();

FieldDef _fieldDef(CollectionDef c, String key) =>
    c.fields.firstWhere((f) => f.key == key, orElse: () => throw key);

String _detailPhoneKey(CollectionDef def) => def.name == 'facilities' ? 'phone' : 'contactPhone';

String _detailLinkKey(CollectionDef def) => def.name == 'activities' ? 'link' : 'externalUrl';

const _detailSocialUrlKeys = ['whatsappUrl', 'facebookUrl', 'youtubeUrl', 'instagramUrl'];

List<String> _missingDetailFields(CollectionDef def) {
  final expected = [
    'detailsEnabled',
    'detailsAr',
    'detailsEn',
    'extraFields',
    'image',
    'showDetailImages',
    'gallery',
    'showContacts',
    'showSocials',
    _detailPhoneKey(def),
    'whatsapp',
    ..._detailSocialUrlKeys,
    _detailLinkKey(def),
    'externalLabelAr',
    'externalLabelEn',
    'contactNoteAr',
    'contactNoteEn',
  ];
  final present = def.fields.map((f) => f.key).toSet();
  return [
    for (final k in expected)
      if (!present.contains(k)) k,
  ];
}

void _expectDetailAndMediaSpecs(CollectionDef c) {
  final enabled = _fieldDef(c, 'detailsEnabled');
  expect([enabled.group, enabled.type, enabled.missingBool, enabled.newBool],
      [FieldGroup.details, FieldType.boolean, true, true], reason: c.id); // opt-out (PR #14)
  expect(enabled.hintAr, isNotEmpty, reason: c.id);
  expect(enabled.hintEn, contains('On by default'), reason: c.id);
  for (final k in const ['detailsAr', 'detailsEn']) {
    final f = _fieldDef(c, k);
    expect([f.group, f.type, f.effectiveMaxLength], [FieldGroup.details, FieldType.multiline, 10000],
        reason: '${c.id}.$k');
  }
  final extra = _fieldDef(c, 'extraFields');
  expect([extra.group, extra.type, extra.maxRows], [FieldGroup.details, FieldType.objectList, 15], reason: c.id);
  expect(extra.subFields.map((f) => f.key), ['titleAr', 'titleEn', 'valueAr', 'valueEn']);
  expect(extra.subFields.map((f) => f.effectiveMaxLength), [150, 150, 2000, 2000]);
  // A title in either language (validExtraField in firestore.rules).
  expect(extra.subFields.map((f) => f.required), [false, false, false, false]);
  expect(extra.rowRequireAnyOf, ['titleAr', 'titleEn'], reason: c.id);
  expect(extra.subFields.skip(2).map((f) => f.type), everyElement(FieldType.multiline));

  expect(_fieldDef(c, 'image').group, FieldGroup.basic, reason: c.id);
  final show = _fieldDef(c, 'showDetailImages');
  expect([show.group, show.missingBool, show.newBool], [FieldGroup.media, true, true], reason: c.id);
  final gallery = _fieldDef(c, 'gallery');
  expect([gallery.group, gallery.type, gallery.maxRows], [FieldGroup.media, FieldType.imageList, 8], reason: c.id);

  // Everything else stays in the always-open basic group.
  for (final f in c.fields.where((f) => f.group == FieldGroup.basic)) {
    expect(f.type, isNot(FieldType.imageList), reason: '${c.id}.${f.key}');
  }
}

void _expectDetailContactsGroup(CollectionDef c) {
  for (final k in const ['showContacts', 'showSocials']) {
    final f = _fieldDef(c, k);
    expect([f.group, f.missingBool, f.newBool], [FieldGroup.contacts, true, true], reason: '${c.id}.$k');
  }
  // One input per stored key: the collection's own phone / link field
  // doubles as the primary phone / external link (ItemDetails.fromMap).
  final phone = _detailPhoneKey(c);
  final link = _detailLinkKey(c);
  final phoneGroup = ['saints', 'milestones'].contains(c.name) ? FieldGroup.contacts : FieldGroup.basic;
  expect(_fieldDef(c, phone).group, phoneGroup, reason: '${c.id}.$phone');
  for (final k in [
    'whatsapp',
    ..._detailSocialUrlKeys,
    link,
    'externalLabelAr',
    'externalLabelEn',
    'contactNoteAr',
    'contactNoteEn',
  ]) {
    expect(_fieldDef(c, k).group, FieldGroup.contacts, reason: '${c.id}.$k');
  }
}

void _expectDetailContactTypes(CollectionDef c, List<String> keys) {
  const excludedPrimaryKey = {'facilities': 'contactPhone', 'activities': 'externalUrl'};
  final skipped = excludedPrimaryKey[c.name];
  if (skipped != null) {
    expect(keys, isNot(contains(skipped)));
  }
  final phone = _detailPhoneKey(c);
  final link = _detailLinkKey(c);
  for (final k in [phone, 'whatsapp']) {
    expect(_fieldDef(c, k).type, FieldType.phone, reason: '${c.id}.$k');
  }
  for (final k in [..._detailSocialUrlKeys, link]) {
    expect(_fieldDef(c, k).type, FieldType.url, reason: '${c.id}.$k');
  }
  expect(
    [_fieldDef(c, 'externalLabelAr').effectiveMaxLength, _fieldDef(c, 'contactNoteEn').effectiveMaxLength],
    [80, 500],
  );
}
