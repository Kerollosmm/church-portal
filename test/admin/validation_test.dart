import 'package:firebase_core/firebase_core.dart';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:flutter_test/flutter_test.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('field validation', () {
    test(
      'validateScheduledNotificationFields maps each invalid field to its exact key and preserves wrapper precedence',
      _testScheduledNotificationFieldValidation,
    );
    test('validateHeadingBlock and heading in validateDocument', _testHeadingBlockValidation);
    test('validateListBlock and list blocks in validateDocument', _testListBlockValidation);
    test('validateDocument blocks a cover image with an invalid link', _testCoverImageValidation);
    test('formatAdminError handles FirebaseException and generic errors', _testFormatAdminError);
    test('required and length', _testRequiredAndLength);
    test('time, dates and loose dates', _testTimeDatesAndLooseDates);
    test('numbers with ranges (Arabic digits accepted)', _testNumericRanges);
    test('urls and phones', _testUrlsAndPhones);
    test('cross-field document checks', _testCrossFieldDocumentChecks);
    test(
      'seasons validation: replaceDates in window, duplicate active key, and overlapping active windows',
      _testSeasonsValidation,
    );
  });

  group('changed fields', () {
    test('only differing keys are written (deep compare)', _testChangedFieldsDeepCompare);
  });
}

ScheduledNotification _notifWith(Map<String, String> overrides) => ScheduledNotification(
      id: overrides['id'] ?? 'n1',
      atUtc: DateTime.utc(2026, 12, 1, 9, 0),
      targets: overrides['targets'] ?? 'all',
      titleAr: overrides['titleAr'] ?? 'عنوان تجربة',
      titleEn: overrides['titleEn'] ?? '',
      bodyAr: overrides['bodyAr'] ?? 'نص تجربة',
      bodyEn: overrides['bodyEn'] ?? '',
      link: overrides['link'] ?? '/',
      eventKey: overrides['eventKey'] ?? '',
    );

void _testScheduledNotificationFieldValidation() {
  final cases = <(ScheduledNotification, Map<String, String>, String?)>[
    // Simultaneous empty Arabic title and body -> both mapped, wrapper returns title required
    (_notifWith({'titleAr': '   ', 'bodyAr': ''}), {'titleAr': 'err_title_required', 'bodyAr': 'err_body_required'}, 'err_title_required'),
    // Surrogate-pair emoji / UTF-16 > 120 in titleEn maps ONLY to titleEn (never titleAr)
    (_notifWith({'titleEn': '🙏' * 61}), {'titleEn': 'err_title_length'}, 'err_title_length'),
    // bodyEn > 300 maps ONLY to bodyEn (never bodyAr)
    (_notifWith({'bodyEn': 'a' * 301}), {'bodyEn': 'err_body_length'}, 'err_body_length'),
    // Separator \u001f in bodyEn and titleAr maps to each offending field
    (_notifWith({'titleAr': 'أ\u001fب', 'bodyEn': 'x\u001fy'}), {'titleAr': 'err_bad_char', 'bodyEn': 'err_bad_char'}, 'err_bad_char'),
    (_notifWith({'bodyEn': 'x\u001fy'}), {'bodyEn': 'err_bad_char'}, 'err_bad_char'),
    // Link & eventKey
    (_notifWith({'link': 'https://evil.com'}), {'link': 'err_bad_link'}, 'err_bad_link'),
    (_notifWith({'eventKey': 'bad-key'}), {'link': 'err_invalid_event_key'}, 'err_invalid_event_key'),
    // Targets & ID
    (_notifWith({'targets': 'sms'}), {'targets': 'err_invalid_targets'}, 'err_invalid_targets'),
    (_notifWith({'id': 'BAD ID!'}), {'id': 'err_invalid_id'}, 'err_invalid_id'),
    // Valid row -> empty map and null wrapper
    (_notifWith(const {}), const {}, null),
  ];

  for (final (doc, expectedFields, expectedSingle) in cases) {
    expect(validateScheduledNotificationFields(doc), expectedFields);
    expect(validateScheduledNotification(doc), expectedSingle);
  }
  // Precedence when length error in EN co-occurs with bad char in AR
  expect(validateScheduledNotification(_notifWith({'titleAr': 'أ\u001fب', 'titleEn': 'e' * 121})), 'err_title_length');
}

void _testHeadingBlockValidation() {
  for (final (textAr, type, expected) in const [
    ('', BlockTypes.heading, 'required'),
    ('   ', BlockTypes.heading, 'required'),
    ('عنوان', BlockTypes.heading, null),
    ('', BlockTypes.paragraph, null),
  ]) {
    expect(validateHeadingBlock({'textAr': textAr}, type), expected);
  }

  final pagesDef = collectionById('pages')!;
  for (final (textAr, expected) in const [('', 'blockHeadingRequired'), ('عنوان', null)]) {
    expect(
      validateDocument(pagesDef, {
        'blocks': [
          {'type': 'heading', 'textAr': textAr}
        ]
      }),
      expected,
    );
  }
}

void _testListBlockValidation() {
  _verifyListBlockRules();
  _verifyDocumentListBlocks(collectionById('pages')!);
}

void _verifyListBlockRules() {
  expect(
    validateListBlock(arItems: const ['تجربة أولى', 'تجربة ثانية'], enItems: const ['First', 'Second'], style: ListStyles.bullet),
    isEmpty,
  );
  expect(validateListBlock(arItems: const ['تجربة أولى'], style: ListStyles.numbered), isEmpty);
  expect(validateListBlock(arItems: const []), [(itemIndex: null, isEn: false, code: 'blockListEmpty')]);
  expect(
    validateListBlock(arItems: const ['تجربة', '   ', '\u001e\u001f']),
    [(itemIndex: 1, isEn: false, code: 'blockListItemRequired'), (itemIndex: 2, isEn: false, code: 'blockListItemRequired')],
  );
  expect(validateListBlock(arItems: List.filled(listBlockMaxItems + 1, 'تجربة')).first.code, 'blockListTooMany');
  expect(
    validateListBlock(arItems: const ['تجربة'], enItems: List.filled(listBlockMaxItems + 1, 'Test')).first.code,
    'blockListTooMany',
  );
  expect(validateListBlock(arItems: ['أ' * (listItemMax + 1)]), [(itemIndex: 0, isEn: false, code: 'blockListItemTooLong')]);
  expect(
    validateListBlock(arItems: const ['تجربة'], enItems: ['a' * (listItemMax + 1)]),
    [(itemIndex: 0, isEn: true, code: 'blockListItemTooLong')],
  );
  expect(validateListBlock(arItems: const ['تجربة'], style: 'square'), [(itemIndex: null, isEn: false, code: 'invalid')]);
}

void _verifyDocumentListBlocks(CollectionDef pagesDef) {
  final validEncoded = PageBlock.list(
    items: const [(ar: 'تجربة أولى', en: 'First'), (ar: 'تجربة ثانية', en: 'Second')],
    style: ListStyles.numbered,
  ).encode();

  final docCases = <(Object, String?)>[
    (validEncoded, null),
    (const PageBlock(type: BlockTypes.list, textAr: '').encode(), 'blockListEmpty'),
    (const PageBlock(type: BlockTypes.list, textAr: 'تجربة\u001e   ').encode(), 'blockListItemRequired'),
    (
      {'type': BlockTypes.list, 'textAr': List.filled(listBlockMaxItems + 1, 'تجربة').join(PageBlock.listSeparator)},
      'blockListTooMany',
    ),
    (PageBlock.list(items: [(ar: 'أ' * (listItemMax + 1), en: '')]).encode(), 'blockListItemTooLong'),
    (
      PageBlock.list(items: const [(ar: 'تجربة', en: '')], style: ListStyles.bullet).toMap()
        ..['textEn'] = 'a' * (listItemMax + 1),
      'blockListItemTooLong',
    ),
    (const PageBlock(type: BlockTypes.list, textAr: 'تجربة', account: 'bad').encode(), 'invalid'),
    (const PageBlock(type: BlockTypes.list, textAr: 'تجربة', url: 'https://example.org').encode(), 'invalid'),
    (const PageBlock(type: BlockTypes.list, textAr: 'تجربة', instapay: 'x@instapay').encode(), 'invalid'),
    (const PageBlock(type: BlockTypes.list, textAr: 'تجربة', wallet: '01000000000').encode(), 'invalid'),
  ];

  for (final (block, expected) in docCases) {
    expect(validateDocument(pagesDef, {'blocks': [block]}), expected);
  }
}

void _testCoverImageValidation() {
  final pagesDef = collectionById('pages')!;
  for (final (url, expected) in const [
    ('https://example.org/cover.jpg', null),
    ('http://example.org/cover.jpg', 'invalidCoverImage'),
    ('https://localhost/cover.jpg', 'invalidCoverImage'),
    ('https://example.org/cover image.jpg', 'invalidCoverImage'),
  ]) {
    expect(validateDocument(pagesDef, {'image': {'source': 'url', 'url': url}}), expected);
  }
  expect(validateDocument(pagesDef, {'image': null}), isNull);
  expect(validateDocument(pagesDef, {}), isNull);
}

void _testFormatAdminError() {
  final cases = <(Object, bool, String)>[
    (
      FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Missing or insufficient permissions.'),
      true,
      'صلاحيات غير كافية لتنفيذ هذه العملية',
    ),
    (
      FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: null),
      false,
      'Insufficient permissions for this action',
    ),
    (
      FirebaseException(plugin: 'cloud_firestore', code: 'unavailable', message: 'Backend offline'),
      true,
      'تعذّر الاتصال بالخادم مؤقتًا',
    ),
    (
      FirebaseException(plugin: 'cloud_firestore', code: 'unavailable', message: 'Backend offline'),
      false,
      'Service is temporarily unavailable',
    ),
    (
      FirebaseException(plugin: 'cloud_firestore', code: 'unauthenticated', message: 'Auth expired'),
      true,
      'انتهت جلسة تسجيل الدخول — أعد تسجيل الدخول',
    ),
    (
      FirebaseException(plugin: 'cloud_firestore', code: 'unauthenticated', message: 'Auth expired'),
      false,
      'Sign-in session expired — please sign in again',
    ),
    (
      FirebaseException(plugin: 'cloud_firestore', code: 'not-found', message: 'Doc missing'),
      true,
      'العنصر المطلوب غير موجود أو تم حذفه',
    ),
    (
      FirebaseException(plugin: 'cloud_firestore', code: 'not-found', message: null),
      false,
      'The requested item was not found or was deleted',
    ),
    (
      FirebaseException(plugin: 'cloud_firestore', code: '', message: 'Something went wrong'),
      true,
      'حدث خطأ غير متوقع — حاول مرة أخرى بعد قليل',
    ),
    (
      FirebaseException(plugin: 'cloud_firestore', code: '', message: ''),
      false,
      'An unexpected error occurred — please try again shortly',
    ),
    (
      Exception('custom error'),
      true,
      'حدث خطأ غير متوقع — حاول مرة أخرى بعد قليل',
    ),
  ];
  for (final (error, isAr, expected) in cases) {
    expect(formatAdminError(error, isAr: isAr), expected);
  }
}

void _testRequiredAndLength() {
  final cases = <(FieldDef, String, String?)>[
    (testTextField(required: true), '  ', 'required'),
    (testField(FieldType.text), '', null),
    (testTextField(maxLength: 3), 'abcd', 'tooLong'),
    (testField(FieldType.multiline), 'x' * 5000, null),
    (testField(FieldType.multiline), 'x' * 5001, 'tooLong'),
  ];
  for (final (field, value, expected) in cases) {
    expect(validateFieldValue(field, value), expected);
  }
}

void _testTimeDatesAndLooseDates() {
  final cases = <(FieldDef, String, String?)>[
    (testField(FieldType.time), '06:30', null),
    (testField(FieldType.time), '6:30', null),
    (testField(FieldType.time), '٠٩:٣٠', null),
    (testField(FieldType.time), '\u200F٠٩:٣٠\u200E', null),
    (testField(FieldType.time), '24:00', 'invalidTime'),
    (testField(FieldType.time), '25:00', 'invalidTime'),
    (testField(FieldType.date), '2027-02-30', 'invalidDate'),
    (testField(FieldType.date), '2027-01-06', null),
    (testField(FieldType.date), '٢٠٢٧-٠١-٠٦', null),
    (testField(FieldType.date), '15/04/2026', null),
    (testField(FieldType.date), '\u200F١٥/٠٤/٢٠٢٦', null),
    (testField(FieldType.date), '29/02/2025', 'invalidDate'),
    (testField(FieldType.dateTime), '2027-01-06 20:00', null),
    (testField(FieldType.dateTime), '٢٠٢٧-٠١-٠٦ ٢٠:٠٠', null),
    (testField(FieldType.dateTime), '\u200E١٥/٠٤/٢٠٢٦ ١٩:٣٠', null),
    (testField(FieldType.dateTime), '15/04/2026 19:30', null),
    (testField(FieldType.dateTime), '15/04/2026', 'invalidDate'),
    (testField(FieldType.dateTime), '2026-04-15', 'invalidDate'),
    (testField(FieldType.dateTime), '2027-01-06 24:00', 'invalidDate'),
    (testField(FieldType.dateTime), '2027-01-06 25:00', 'invalidDate'),
  ];
  for (final (field, value, expected) in cases) {
    expect(validateFieldValue(field, value), expected, reason: value);
  }
  expect(parseFieldValue(testField(FieldType.time), '6:30'), '06:30');
  expect(parseFieldValue(testField(FieldType.time), '٠٩:٣٠'), '09:30');
  expect(
    parseFieldValue(testField(FieldType.date), '\u200F١٥/٠٤/٢٠٢٦'),
    CairoTime.at(2026, 4, 15, 0).toUtc(),
  );
  expect(
    parseFieldValue(testField(FieldType.dateTime), '\u200E١٥/٠٤/٢٠٢٦ ١٩:٣٠'),
    CairoTime.at(2026, 4, 15, 19 * 60 + 30).toUtc(),
  );
  expect(parseFieldValue(testField(FieldType.dateTime), '15/04/2026'), isNull);
  for (final ok in ['1998', '1998-03', '1998-03-21', '١٩٩٨', '١٩٩٨-٠٣', '\u200F١٩٩٨-٠٣-٢١\u200E']) {
    expect(validateFieldValue(testField(FieldType.looseDate), ok), isNull, reason: ok);
  }
  expect(parseFieldValue(testField(FieldType.looseDate), '١٩٩٨'), '1998');
  expect(parseFieldValue(testField(FieldType.looseDate), '١٩٩٨-٠٣'), '1998-03');
  expect(parseFieldValue(testField(FieldType.looseDate), '\u200F١٩٩٨-٠٣-٢١\u200E'), '1998-03-21');
  for (final bad in ['98', '1998-13', '1998-02-30', '21/03/1998', '٢١/٠٣/١٩٩٨', '٢٠٢٥-٠٢-٢٩']) {
    expect(validateFieldValue(testField(FieldType.looseDate), bad), 'invalidDate', reason: bad);
  }
  const ordDef = FieldDef('k', 'ك', 'k', FieldType.objectList, rowNotBefore: MapEntry('end', 'start'));
  expect(validateRowOrder(ordDef, {'start': '10/05/2026', 'end': '09/06/2026'}), isNull);
  expect(validateRowOrder(ordDef, {'start': '10/05/2026', 'end': '09/05/2026'}), 'endDateBeforeStart');
  expect(
    validateRowOrder(ordDef, {'start': '\u200F١٠/٠٥/٢٠٢٦', 'end': '\u200E٠٩/٠٥/٢٠٢٦'}),
    'endDateBeforeStart',
  );
}

void _testNumericRanges() {
  final validationCases = <(FieldDef, String, String?)>[
    (testNumField(FieldType.integer, min: 1, max: 7), '٣', null),
    (testNumField(FieldType.integer, min: 1, max: 7), '9', 'outOfRange'),
    (testField(FieldType.integer), '1.5', 'invalid'),
    (testField(FieldType.integer), '1,5', 'invalid'),
    (testField(FieldType.integer), '1٫5', 'invalid'),
    (testNumField(FieldType.decimal, min: -90, max: 90), '31.260138', null),
    (testNumField(FieldType.decimal, min: -90, max: 90), '٣١٫٢٦٠١٣٨', null),
    (testNumField(FieldType.decimal, min: -90, max: 90), '31,260138', null),
    (testNumField(FieldType.decimal, min: -90, max: 90), '\u200F-30٫01129\u200E', null),
    (testNumField(FieldType.decimal, min: -90, max: 90), '1,2,3', 'invalid'),
    (testNumField(FieldType.decimal, min: -90, max: 90), '1٫2,3', 'invalid'),
    (testNumField(FieldType.decimal, min: -90, max: 90), '91', 'outOfRange'),
  ];
  for (final (field, value, expected) in validationCases) {
    expect(validateFieldValue(field, value), expected, reason: value);
  }
  expect(parseFieldValue(testField(FieldType.integer), '٣'), 3);
  expect(parseFieldValue(testField(FieldType.integer), '1,5'), isNull);
  expect(parseFieldValue(testField(FieldType.decimal), ' 30.01129 '), 30.01129);
  expect(parseFieldValue(testField(FieldType.decimal), '٣١٫٢٦٠١٣٨'), 31.260138);
  expect(parseFieldValue(testField(FieldType.decimal), '31,260138'), 31.260138);
  expect(parseFieldValue(testField(FieldType.decimal), '\u200F-30٫01129\u200E'), -30.01129);
  expect(parseFieldValue(testField(FieldType.decimal), '1,2,3'), isNull);
  expect(parseFieldValue(testField(FieldType.integer), ''), isNull);
}

void _testUrlsAndPhones() {
  final programAttachmentField = collectionById('liturgies')!.fields.firstWhere((f) => f.key == 'attachmentUrl');
  final dayEventAttachmentField = todaySettingsDoc.fields
      .firstWhere((f) => f.key == 'dayEvents')
      .subFields
      .firstWhere((f) => f.key == 'attachmentUrl');

  final cases = <(FieldDef, String, String?)>[
    (testField(FieldType.url), 'https://www.facebook.com/x', null),
    (testField(FieldType.url), 'facebook.com/church', null),
    (testField(FieldType.url), 'www.youtube.com/@church', null),
    (testField(FieldType.url), '\u200Ffacebook.com/church\u200E', null),
    (testField(FieldType.url), 'javascript:alert(1)', 'invalidUrl'),
    (testField(FieldType.url), 'data:text/html,hi', 'invalidUrl'),
    (testField(FieldType.url), 'mailto:office@church.org', 'invalidUrl'),
    (testField(FieldType.url), 'ftp://files.church.org/a.pdf', 'invalidUrl'),
    (testField(FieldType.url), 'localhost/test', 'invalidUrl'),
    (testField(FieldType.url), 'not a link', 'invalidUrl'),
    (testField(FieldType.url), '/church-education', 'invalidUrl'),
    (testUrlField(allowPath: true), '/church-education', null),
    (testUrlField(allowPath: true), '//evil.com', 'invalidUrl'),
    (testField(FieldType.url), '//evil.com', 'invalidUrl'),
    // Both attachmentUrl schema fields enforce httpsOnly and report invalidUrl (not invalid).
    (programAttachmentField, 'http://drive.google.com/file', 'invalidUrl'),
    (programAttachmentField, 'not a link', 'invalidUrl'),
    (programAttachmentField, 'drive.google.com/file/d/abc', null),
    (programAttachmentField, 'https://drive.google.com/file/d/abc', null),
    (dayEventAttachmentField, 'http://drive.google.com/file', 'invalidUrl'),
    (dayEventAttachmentField, 'not a link', 'invalidUrl'),
    (dayEventAttachmentField, 'drive.google.com/file/d/abc', null),
    (dayEventAttachmentField, 'https://drive.google.com/file/d/abc', null),
    // Phones with ASCII separators, Arabic digits, BiDi marks, and Unicode dashes.
    (testField(FieldType.phone), '03 536 8888', null),
    (testField(FieldType.phone), '٠١٠١٢٣٤٥٦٧٨', null),
    (testField(FieldType.phone), '+20 100\u2013123\u20144567', null),
    (testField(FieldType.phone), '\u2066+20 100 123 4567\u2069', null),
    (testField(FieldType.phone), '\u200F+20\u200E 100\u2010123\u22124567', null),
    (testField(FieldType.phone), 'call me', 'invalidPhone'),
    // Length is measured on the stored (normalized) digits, not the separators or BiDi marks.
    (testField(FieldType.phone), '+20 (100) 123-4567-89', null),
    (testField(FieldType.phone), '\u2066\u200F+20\u2013100\u2014123\u22124567\u201289\u200E\u2069', null),
  ];
  for (final (field, value, expected) in cases) {
    expect(validateFieldValue(field, value), expected, reason: '${field.key}: $value');
  }
  expect(parseFieldValue(testField(FieldType.url), 'facebook.com/church'), 'https://facebook.com/church');
  expect(parseFieldValue(testField(FieldType.url), 'www.youtube.com/@church'), 'https://www.youtube.com/@church');
  expect(parseFieldValue(testField(FieldType.url), '\u200Ffacebook.com/church\u200E'), 'https://facebook.com/church');
  expect(parseFieldValue(testUrlField(allowPath: true), '/church-education'), '/church-education');
  expect(parseFieldValue(testField(FieldType.url), '  '), '');
  expect(parseFieldValue(programAttachmentField, 'drive.google.com/file/d/abc'), 'https://drive.google.com/file/d/abc');
  expect(
    parseFieldValue(dayEventAttachmentField, 'drive.google.com/file/d/abc'),
    'https://drive.google.com/file/d/abc',
  );
  expect(parseFieldValue(testField(FieldType.phone), '+20 100-123 4567'), '+201001234567');
  expect(parseFieldValue(testField(FieldType.phone), '+20 100\u2013123\u20144567'), '+201001234567');
  expect(parseFieldValue(testField(FieldType.phone), '\u2066+20 100 123 4567\u2069'), '+201001234567');
}

void _testCrossFieldDocumentChecks() {
  final lit = collectionById('liturgies')!;
  final meeting = collectionById('meetings')!;
  final alert = collectionById('alerts')!;
  final cases = <(CollectionDef, Map<String, dynamic>, String?)>[
    (lit, {'weekday': null, 'date': null}, 'needWeekdayOrDate'),
    (lit, {'weekday': 5, 'start': '07:00', 'end': '07:00'}, 'endSameAsStart'),
    (lit, {'weekday': 5, 'start': '23:00', 'end': '01:00'}, null), // crosses midnight
    (lit, {'weekday': 5, 'start': '07:00', 'end': '08:30'}, null),
    (meeting, {'start': '07:00', 'end': '07:00'}, 'endBeforeStart'),
    (meeting, {'start': '20:00', 'end': '16:00'}, 'endBeforeStart'),
    (meeting, {'start': '16:00', 'end': '20:00'}, null),
    (alert, {'startsAt': DateTime.utc(2027, 1, 2), 'endsAt': DateTime.utc(2027, 1, 1)}, 'endBeforeStart'),
  ];
  for (final (def, doc, expected) in cases) {
    expect(validateDocument(def, doc), expected);
  }
}

void _testSeasonsValidation() {
  final seasonsDef = collectionById('seasons')!;
  final sStart = CairoTime.at(2027, 3, 8, 0).toUtc();
  final sEnd = CairoTime.at(2027, 4, 23, 23 * 60 + 59).toUtc();
  final siblings = [
    AdminDoc('s1', {
      'key': 'great_lent',
      'nameAr': 'الصوم الكبير',
      'nameEn': 'Great Lent',
      'startsAt': sStart,
      'endsAt': sEnd,
      'active': true,
    }),
    AdminDoc('s2', {
      'key': 'holy_week',
      'nameAr': 'أسبوع الآلام القديم',
      'startsAt': CairoTime.at(2026, 4, 6, 0).toUtc(),
      'endsAt': CairoTime.at(2026, 4, 11, 18 * 60).toUtc(),
      'active': false,
    }),
    AdminDoc('s3', {
      'key': 'pascha',
      'nameAr': 'محذوف',
      'startsAt': CairoTime.at(2027, 5, 1, 18 * 60).toUtc(),
      'endsAt': CairoTime.at(2027, 5, 2, 23 * 60 + 59).toUtc(),
      'active': true,
      'deletedAt': DateTime.utc(2027, 1, 1),
    }),
  ];

  _verifySeasonReplaceDates(seasonsDef, sStart, sEnd);
  _verifySeasonDuplicateActiveKey(seasonsDef, siblings, sStart, sEnd);
  _verifyOverlappingActiveSeasons(siblings, sStart, sEnd);
}

void _verifySeasonReplaceDates(CollectionDef seasonsDef, DateTime sStart, DateTime sEnd) {
  final cases = <(Map<String, dynamic>, String?)>[
    ({'key': 'great_lent', 'startsAt': sStart, 'endsAt': sEnd, 'replaceDates': ['2027-03-07']}, 'seasonReplaceDateOutsideWindow'),
    ({'key': 'great_lent', 'startsAt': sStart, 'endsAt': sEnd, 'replaceDates': ['2027-04-24']}, 'seasonReplaceDateOutsideWindow'),
    ({'key': 'great_lent', 'startsAt': sStart, 'endsAt': sEnd, 'replaceDates': ['2027-03-08', '2027-04-23']}, null),
    // Open-ended window allows replaceDates when startsAt & endsAt are absent.
    ({'key': 'apostles', 'replaceDates': ['2027-07-12']}, null),
  ];
  for (final (doc, expected) in cases) {
    expect(validateDocument(seasonsDef, doc), expected);
  }
}

void _verifySeasonDuplicateActiveKey(
  CollectionDef seasonsDef,
  List<AdminDoc> siblings,
  DateTime sStart,
  DateTime sEnd,
) {
  final cases = <(Map<String, dynamic>, String?, String?)>[
    ({'key': 'great_lent', 'active': true, 'startsAt': sStart, 'endsAt': sEnd}, null, 'seasonDuplicateActiveKey'),
    // Same key in a later, non-overlapping year (e.g. nativity-2027 / -2028) is allowed.
    (
      {'key': 'great_lent', 'active': true, 'startsAt': CairoTime.at(2099, 3, 1, 0).toUtc(), 'endsAt': CairoTime.at(2099, 4, 1, 0).toUtc()},
      null,
      null,
    ),
    // Editing the same season (matching docId) or inactive draft/sibling is allowed.
    ({'key': 'great_lent', 'active': true, 'startsAt': sStart, 'endsAt': sEnd}, 's1', null),
    ({'key': 'great_lent', 'active': false}, null, null),
    ({'key': 'holy_week', 'active': true}, null, null),
    ({'key': 'pascha', 'active': true}, null, null),
  ];
  for (final (doc, docId, expected) in cases) {
    expect(validateDocument(seasonsDef, doc, existingDocs: siblings, docId: docId), expected);
  }
}

void _verifyOverlappingActiveSeasons(List<AdminDoc> siblings, DateTime sStart, DateTime sEnd) {
  expect(
    overlappingActiveSeasons(
      {'key': 'revival_moses', 'active': true, 'startsAt': CairoTime.at(2027, 4, 20, 0).toUtc(), 'endsAt': CairoTime.at(2027, 4, 25, 23 * 60).toUtc()},
      existingDocs: siblings,
    ).map((d) => d.id),
    ['s1'],
  );
  // Exact boundary (s2 starts when s1 ends), inactive draft, or same docId are ignored.
  final emptyCases = <(Map<String, dynamic>, String?)>[
    ({'key': 'holy_week', 'active': true, 'startsAt': sEnd, 'endsAt': CairoTime.at(2027, 5, 1, 18 * 60).toUtc()}, null),
    ({'key': 'revival_moses', 'active': false, 'startsAt': sStart, 'endsAt': sEnd}, null),
    ({'key': 'great_lent', 'active': true, 'startsAt': sStart, 'endsAt': sEnd}, 's1'),
  ];
  for (final (doc, docId) in emptyCases) {
    expect(overlappingActiveSeasons(doc, existingDocs: siblings, docId: docId), isEmpty);
  }
}

void _testChangedFieldsDeepCompare() {
  final initial = {
    'name': 'a',
    'days': [1, 2],
    'visible': true,
    'when': DateTime.utc(2027),
    'phones': [
      {'number': '1'}
    ],
  };
  expect(changedFields(initial, {...initial}), isEmpty);
  expect(changedFields(initial, {...initial, 'days': [1, 2, 3]}), {'days': [1, 2, 3]});
  expect(
    [
      changedFields(initial, {...initial, 'phones': [{'number': '2'}]}).keys.toList(),
      changedFields(initial, {...initial, 'when': DateTime.utc(2028)}).keys.toList(),
    ],
    [
      ['phones'],
      ['when'],
    ],
  );
  expect(sameValue([{'a': 1}], [{'a': 1}]), isTrue);
}
