import 'dart:async' show TimeoutException;

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart' show Season;
import 'package:church_portal/domain/push.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);
  group('Group 1 — Slugs & Trash Restore', _registerSlugAndRestoreTests);
  group('Group 2 — Duplication & Cairo Year-Shift', _registerDuplicationTests);
  group('Group 3 — Scalar Parsers & Formatters', _registerScalarParserTests);
  group('Group 4 — Row & Page-Block Validators', _registerRowAndBlockTests);
  group('Group 5 — validateDocument per Collection & Precedence', _registerValidateDocumentTests);
  group('Group 6 — Editor State, Save Split, Notifications & Errors', _registerEditorAndNotifyTests);
  group('Group 7 — ADR-174 Liturgy Validation & Overlap Warnings', _registerLiturgyValidationAndOverlapTests);
}

FieldDef _numField(FieldType type, {num? min, num? max}) => FieldDef('k', 'ك', 'k', type, min: min, max: max);

ScheduledNotification _notifyText({
  String titleAr = 'عنوان',
  String bodyAr = 'نص الإشعار',
  String titleEn = '',
  String bodyEn = '',
}) =>
    ScheduledNotification(
      id: 'n1',
      atUtc: DateTime.utc(2026, 6, 1, 10, 0),
      titleAr: titleAr,
      titleEn: titleEn,
      bodyAr: bodyAr,
      bodyEn: bodyEn,
    );

ScheduledNotification _notifyMeta({
  String link = '/',
  String eventKey = '',
  String targets = 'all',
  String id = 'n1',
}) =>
    ScheduledNotification(
      id: id,
      atUtc: DateTime.utc(2026, 6, 1, 10, 0),
      targets: targets,
      titleAr: 'عنوان',
      bodyAr: 'نص الإشعار',
      link: link,
      eventKey: eventKey,
    );

void _registerSlugAndRestoreTests() {
  test('slugFromTitle transliterates Arabic, strips diacritics, and normalizes digits', () {
    final cases = [
      ('قداس ٢٥ يناير', 'qdas-25-ynayr'),
      ('مَرْحَبًاـ بك', 'mrhba-bk'),
      ('   --- !!!   ', 'page'),
    ];
    for (final (input, expected) in cases) {
      expect(slugFromTitle(input, taken: const {}), expected);
    }
  });

  test('slugFromTitle truncates cleanly to slugMaxLength', () {
    final longSlug = slugFromTitle('a' * (slugMaxLength + 15), taken: const {});
    expect(longSlug.length, slugMaxLength);
    expect(isValidSlug(longSlug), isTrue);
  });

  test('slugFromTitle appends -2/-3 suffixes while honoring slugMaxLength', () {
    expect(slugFromTitle('Youth Trip', taken: {'youth-trip'}), 'youth-trip-2');
    expect(slugFromTitle('Youth Trip', taken: {'youth-trip', 'youth-trip-2'}), 'youth-trip-3');

    final maxBase = 'b' * slugMaxLength;
    final capped = slugFromTitle(maxBase, taken: {maxBase});
    expect(capped.length, slugMaxLength);
    expect(capped.endsWith('-2'), isTrue);
  });

  test('resolveRestoreSlug keeps valid free slug and proposes -2 on collision', () {
    final free = resolveRestoreSlug({'slug': ' about-us ', 'titleAr': 'عن الكنيسة'}, takenSlugs: const {});
    expect((free.collided, free.originalSlug, free.proposedSlug), (false, 'about-us', 'about-us'));

    final taken = resolveRestoreSlug({'slug': 'about-us'}, takenSlugs: {'about-us'});
    expect((taken.collided, taken.proposedSlug), (true, 'about-us-2'));
  });

  test('resolveRestoreSlug falls back across titleAr, nameAr, titleEn, nameEn when invalid', () {
    final cases = [
      ({'slug': 'BAD SLUG', 'titleAr': 'خدمة', 'nameEn': 'Service'}, 'khdmt'),
      ({'slug': '', 'nameAr': 'مارمينا', 'titleEn': 'St Mina'}, 'marmyna'),
      ({'titleEn': '   ', 'nameEn': ' Choir '}, 'choir'),
    ];
    for (final (doc, expected) in cases) {
      expect(resolveRestoreSlug(doc, takenSlugs: const {}).proposedSlug, expected);
    }
  });

  test('collectTakenSlugs respects excludeId, soft-deletes, pending-delete, and trims whitespace', () {
    final docs = [
      const AdminDoc('d1', {'slug': ' live-one ', 'visible': false}),
      const AdminDoc('d2', {'slug': 'excluded', 'visible': true}),
      AdminDoc('d3', {'slug': 'trashed', 'deletedAt': DateTime.utc(2026, 1, 1)}),
      AdminDoc('d4', {'slug': 'pending', 'deletedAt': DateTime.utc(2026, 1, 2)}),
      const AdminDoc('d5', {'slug': '   '}),
    ];
    final slugs = collectTakenSlugs(docs, excludeId: 'd2', isPendingDelete: (id) => id == 'd4');
    expect(slugs, {'live-one', 'pending'});
  });
}

void _registerDuplicationTests() {
  test('duplicatableCollections contains all 6 expected collection ids', () {
    expect(duplicatableCollections, {'pages', 'liturgies', 'meetings', 'alerts', 'seasons', 'entries'});
  });

  test('stripDocMeta drops identity/audit keys and deep-copies nested structures', () {
    final nested = <String, dynamic>{'list': [1, 2], 'map': {'a': 1}};
    final source = {
      'id': 'doc1',
      'updatedAt': DateTime.utc(2026, 1, 1),
      'updatedBy': 'admin@test',
      'createdAt': DateTime.utc(2025, 1, 1),
      'deletedAt': null,
      'title': 'Keep',
      'nested': nested,
    };
    final copy = stripDocMeta(source);
    (copy['nested'] as Map)['map']['a'] = 99;
    expect(copy.keys, {'title', 'nested'});
    expect((nested['map'] as Map)['a'], 1);
  });

  test('shiftCairoYear preserves Cairo wall time across DST and clamps Feb 29', () {
    final winter = DateTime.utc(2025, 1, 15, 7, 30); // 09:30 Cairo
    final cWinter = CairoTime.fromInstant(shiftCairoYear(winter)!);
    expect((cWinter.year, cWinter.month, cWinter.day, cWinter.hour, cWinter.minute), (2026, 1, 15, 9, 30));

    final leap = DateTime.utc(2024, 2, 29, 8, 15);
    final shiftedLeap = CairoTime.fromInstant(shiftCairoYear(leap.toIso8601String())!);
    expect((shiftedLeap.year, shiftedLeap.month, shiftedLeap.day), (2025, 2, 28));
    expect(shiftCairoYear('not-a-date'), isNull);
  });

  test('shiftReplaceDatesYear clamps Feb 29, deduplicates, sorts, and drops invalid items', () {
    final out = shiftReplaceDatesYear(['2024-03-01', '٢٠٢٤-٠٢-٢٩', '2024-02-28', '2024-02-30', 42]);
    expect(out, ['2025-02-28', '2025-03-01']);
    expect(shiftReplaceDatesYear('invalid'), isEmpty);
  });

  test('buildDuplicatePageDefaults avoids double prefixing and resets visibility flags', () {
    final res = buildDuplicatePageDefaults(
      {
        'titleAr': 'نسخة من التبرعات',
        'titleEn': 'Donations',
        'showInNav': true,
        'featured': true,
        'visible': true,
        'slug': 'donations',
        'order': 7,
        'blocks': ['b1', {'type': 'paragraph', 'textAr': 'hi'}],
      },
      takenSlugs: {'donations-copy', 'donations-copy-2'},
    );
    expect((res.defaults['titleAr'], res.defaults['titleEn']), ('نسخة من التبرعات', 'Copy of Donations'));
    expect((res.defaults['visible'], res.defaults['featured'], res.defaults['placement']), (false, false, PagePlacements.nav));
    expect((res.defaults['slug'], res.defaults['order'], res.droppedOwnedImage), ('donations-copy-3', 7, false));
  });

  test('buildDuplicatePageDefaults retains URL cover and drops inline cover', () {
    final urlCopy = buildDuplicatePageDefaults(
      {'titleAr': 'أ', 'image': {'source': MediaSource.url, 'url': 'https://example.com/a.jpg'}},
      takenSlugs: const {},
    );
    expect((urlCopy.droppedOwnedImage, (urlCopy.defaults['image'] as Map)['url']), (false, 'https://example.com/a.jpg'));

    final inlineCopy = buildDuplicatePageDefaults(
      {'titleAr': 'أ', 'image': {'source': MediaSource.inline, 'mediaId': 'm1'}},
      takenSlugs: const {},
    );
    expect((inlineCopy.droppedOwnedImage, inlineCopy.defaults['image']), (true, null));
  });

  test('buildDuplicatePageDefaults drops storage cover while flagging droppedOwnedImage', () {
    final storageCopy = buildDuplicatePageDefaults(
      {'titleAr': 'أ', 'image': {'source': MediaSource.storage, 'url': 'https://example.com/s.jpg'}},
      takenSlugs: const {},
    );
    expect((storageCopy.droppedOwnedImage, storageCopy.defaults['image']), (true, null));
  });

  test('buildDuplicateDocDefaults handles pages, liturgies, meetings, and alerts', () {
    final page = buildDuplicateDocDefaults('pages', {'titleAr': 'صفحة'}, takenSlugs: const {});
    final liturgy = buildDuplicateDocDefaults('liturgies', {
      'nameAr': 'قداس باكر',
      'nameEn': 'Morning Mass (copy)',
      'visible': true,
      'image': {'source': MediaSource.url, 'url': 'https://example.com/x.jpg'},
    });
    expect((page.defaults['titleAr'], liturgy.defaults['nameAr'], liturgy.defaults['nameEn']),
        ('نسخة من صفحة', 'قداس باكر (نسخة)', 'Morning Mass (copy)'));
    expect(liturgy.defaults.containsKey('image'), isFalse);

    final meeting = buildDuplicateDocDefaults('meetings', {'nameAr': 'اجتماع', 'visible': true});
    final alert = buildDuplicateDocDefaults('alerts', {'titleAr': 'تنويه', 'visible': true, 'active': true});
    expect((meeting.defaults['visible'], alert.defaults['visible'], alert.defaults['active']), (false, false, false));
  });

  test('buildDuplicateDocDefaults shifts season dates, handles categories slugs, and filters entry gallery', () {
    final season = buildDuplicateDocDefaults('seasons', {
      'nameAr': 'صوم الميلاد',
      'active': true,
      'announceUpcoming': true,
      'announceFrom': DateTime.utc(2025, 11, 10, 6, 0),
      'startsAt': DateTime.utc(2025, 11, 25, 4, 0),
      'endsAt': DateTime.utc(2026, 1, 7, 10, 0),
      'replaceDates': ['2026-01-06'],
      'image': {'source': MediaSource.url, 'url': 'https://example.com/s.jpg'},
    });
    expect((season.defaults['active'], season.defaults['announceUpcoming']), (false, false));
    expect(((season.defaults['announceFrom'] as DateTime).year, (season.defaults['startsAt'] as DateTime).year), (2026, 2026));
    expect(season.defaults['replaceDates'], ['2027-01-06']);

    final cat = buildDuplicateDocDefaults('categories', {'titleAr': 'خدمات', 'slug': 'services'}, takenSlugs: {'services-copy'});
    expect(cat.defaults['slug'], 'services-copy-2');

    final entry = buildDuplicateDocDefaults('entries', {
      'titleAr': 'رحلة',
      'slug': 'should-be-stripped',
      'gallery': [
        {'source': MediaSource.url, 'url': 'https://example.com/1.jpg'},
        {'source': MediaSource.inline, 'mediaId': 'm2'},
      ],
    });
    expect((entry.droppedOwnedImage, entry.defaults.containsKey('slug'), (entry.defaults['gallery'] as List).length), (true, false, 1));
  });
}

void _registerScalarParserTests() {
  test('isCalendarDate, isValidDate, and isValidDateTime reject invalid calendar dates', () {
    final checks = [
      (isCalendarDate(2024, 2, 29), true),
      (isCalendarDate(2025, 2, 29), false),
      (isValidDate('2026-04-15'), true),
      (isValidDate('2026-02-30'), false),
      (isValidDateTime('2026-04-15T00:00'), true),
      (isValidDateTime('2026-04-15 24:00'), false),
    ];
    for (final (actual, expected) in checks) {
      expect(actual, expected);
    }
  });

  test('formatPickedTime, Date, DateTime, two, fmtDateTime, and fmtDate format Cairo values', () {
    expect((formatPickedTime(9, 5), formatPickedTime(-2, 75), formatPickedTime(99, 0)), ('09:05', '00:59', '23:00'));
    expect((formatPickedDate(85, 3, 4), formatPickedDateTime(DateTime.utc(2026, 4, 5, 7, 8))), ('0085-03-04', '2026-04-05 07:08'));
    // Characterization: formatPickedDateTime(DateTime) matches prior 5-arg zero-padding.
    expect(
      (
        formatPickedDateTime(DateTime.utc(85, 3, 4, 7, 8)),
        formatPickedDateTime(DateTime.utc(2027, 4, 25, 0, 0)),
        formatPickedDateTime(DateTime.utc(2027, 5, 1, 23, 59)),
      ),
      ('0085-03-04 07:08', '2027-04-25 00:00', '2027-05-01 23:59'),
    );
    expect((two(5), fmtDateTime(DateTime.utc(2026, 1, 15, 7, 5)), fmtDate(DateTime.utc(2026, 1, 15, 22, 0))),
        ('05', '2026-01-15 09:05', '2026-01-16'));
  });

  test('parseFieldTime and parseFieldDateTime normalize Arabic-Indic digits and reject blanks', () {
    expect((parseFieldTime('٩:٠٥'), parseFieldTime('23:59'), parseFieldTime('24:00')), ((9, 5), (23, 59), null));
    expect((parseFieldDateTime('2026-04-15T14:30'), parseFieldDateTime('٢٠٢٦-٠٤-١٥'), parseFieldDateTime('2026-02-30')),
        ((2026, 4, 15, 14, 30), (2026, 4, 15, 0, 0), null));
    expect(
      (
        parseFieldDateTime('\u200F١٥/٠٤/٢٠٢٦'),
        parseFieldDateTime('\u200E١٥/٠٤/٢٠٢٦ ١٩:٣٠'),
        isValidDateTime('\u200F١٥/٠٤/٢٠٢٦'),
        isValidDateTime('\u200E١٥/٠٤/٢٠٢٦ ٢٤:٠٠'),
      ),
      ((2026, 4, 15, 0, 0), (2026, 4, 15, 19, 30), false, false),
    );
  });

  test('looseDate helpers validate, parse, clamp month days, and format partial dates', () {
    expect((daysInMonth(2024, 2), daysInMonth(2025, 2)), (29, 28));
    expect(
      (
        isValidLooseDate('2026'),
        isValidLooseDate('999'),
        isValidLooseDate('2025-02-29'),
        isValidLooseDate('٢٠٢٥-٠٢-٢٩'),
        isValidLooseDate('\u200F٢٠٢٦-٠٤-١٥'),
        isValidLooseDate('21/03/1998'),
      ),
      (true, false, false, false, true, false),
    );
    expect(
      (parseLooseDate('٢٠٢٤-٠٢'), formatLooseDateValue(2025), formatLooseDateValue(2025, 2), formatLooseDateValue(2025, 2, 31)),
      ((year: 2024, month: 2, day: null), '2025', '2025-02', '2025-02-28'),
    );
  });

  test('isValidUrl, normalizePhoneInput, and isValidPhone validate links and phone digits', () {
    expect((isValidUrl('https://example.com/a'), isValidUrl('https://localhost')), (true, false));
    expect((isValidUrl('/about', allowPath: true), isValidUrl('//evil.com', allowPath: true)), (true, false));
    expect((normalizePhoneInput('٠١٠-١٢٣ (٤٥٦) ٧٨'), isValidPhone('+20 100 123 4567'), isValidPhone('1234')),
        ('01012345678', true, false));
  });

  test('validateFieldValue enforces required, phone maxLength, slug, and regex pattern', () {
    final cases = [
      (const FieldDef('k', 'ك', 'k', FieldType.text, required: true), '  ', 'required'),
      (const FieldDef('k', 'ك', 'k', FieldType.phone, maxLength: 11), '010-1234-5678', null),
      (const FieldDef('k', 'ك', 'k', FieldType.text, slug: true), 'Bad Slug', 'invalidSlug'),
      (const FieldDef('k', 'ك', 'k', FieldType.text, pattern: r'[a-z]+'), 'ABC', 'invalid'),
    ];
    for (final (def, raw, expected) in cases) {
      expect(validateFieldValue(def, raw), expected);
    }
  });

  test('validateFieldValue covers time, integer, decimal, date, looseDate, url, and phone', () {
    final cases = [
      (const FieldDef('k', 'ك', 'k', FieldType.time), '25:00', 'invalidTime'),
      (_numField(FieldType.integer, min: 1, max: 10), '١١', 'outOfRange'),
      (_numField(FieldType.decimal, min: 0), 'NaN', 'invalid'),
      (const FieldDef('k', 'ك', 'k', FieldType.looseDate), '2025-13', 'invalidDate'),
      (const FieldDef('k', 'ك', 'k', FieldType.url, allowPath: true), '//bad', 'invalidUrl'),
      (const FieldDef('k', 'ك', 'k', FieldType.phone), '12', 'invalidPhone'),
    ];
    for (final (def, raw, expected) in cases) {
      expect(validateFieldValue(def, raw), expected);
    }
  });

  test('validateFieldValue allowMediaPath accepts /media paths and rejects non-media paths', () {
    final heroField = churchInfoDoc.fields.firstWhere((f) => f.key == 'heroImageUrl');
    final blocksField = collectionById('pages')!.fields.firstWhere((f) => f.key == 'blocks');
    final imageUrlField = blocksField.subFields.firstWhere((f) => f.key == 'imageUrl');
    final facebookField = churchInfoDoc.fields.firstWhere((f) => f.key == 'facebook');
    const firstParty = 'https://maximos-domadios-church.web.app/media/hero/banner.webp';

    expect({
      'heroRel': validateFieldValue(heroField, '/media/hero/banner.webp'),
      'heroNoSlash': validateFieldValue(heroField, 'media/hero/banner.webp'),
      'heroFirstParty': validateFieldValue(heroField, firstParty),
      'heroExtHttps': validateFieldValue(heroField, 'https://cdn.example.com/banner.webp'),
      'heroExtHttp': validateFieldValue(heroField, 'http://cdn.example.com/banner.webp'),
      'heroEmpty': validateFieldValue(heroField, ''),
      'heroAbout': validateFieldValue(heroField, '/about'),
      'heroTraversal': validateFieldValue(heroField, '/media/../secret'),
      'heroJs': validateFieldValue(heroField, 'javascript:alert(1)'),
      'blockRel': validateFieldValue(imageUrlField, '/media/pages/p.webp'),
      'blockNoSlash': validateFieldValue(imageUrlField, 'media/pages/p.webp'),
      'blockFirstParty': validateFieldValue(imageUrlField, firstParty),
      'blockEmpty': validateFieldValue(imageUrlField, ''),
      'blockAbout': validateFieldValue(imageUrlField, '/about'),
      'stdUrlMedia': validateFieldValue(facebookField, '/media/hero/banner.webp'),
    }, {
      'heroRel': null,
      'heroNoSlash': null,
      'heroFirstParty': null,
      'heroExtHttps': null,
      'heroExtHttp': null,
      'heroEmpty': null,
      'heroAbout': 'invalidUrl',
      'heroTraversal': 'invalidUrl',
      'heroJs': 'invalidUrl',
      'blockRel': null,
      'blockNoSlash': null,
      'blockFirstParty': null,
      'blockEmpty': 'required',
      'blockAbout': 'invalidUrl',
      'stdUrlMedia': 'invalidUrl',
    });
  });

  test('parseFieldValue converts every FieldType including Cairo UTC instants', () {
    final cases = [
      (FieldType.time, '9:05', '09:05'),
      (FieldType.integer, '٤٢', 42),
      (FieldType.decimal, '٣.٥', 3.5),
      (FieldType.dateTime, '2026-01-15 09:05', DateTime.utc(2026, 1, 15, 7, 5)),
      (FieldType.dateTime, '\u200E١٥/٠١/٢٠٢٦ ٠٩:٠٥', DateTime.utc(2026, 1, 15, 7, 5)),
      (FieldType.date, '2026-01-15', DateTime.utc(2026, 1, 14, 22, 0)),
      (FieldType.date, '\u200F١٥/٠١/٢٠٢٦', DateTime.utc(2026, 1, 14, 22, 0)),
      (FieldType.looseDate, '\u200F٢٠٢٦-٠١-١٥', '2026-01-15'),
      (FieldType.phone, '٠١٠-٩٩٩٩٩', '01099999'),
    ];
    for (final (type, raw, expected) in cases) {
      expect(parseFieldValue(FieldDef('k', 'ك', 'k', type), raw), expected);
    }
  });
}

void _registerRowAndBlockTests() {
  test('validateRowAnyOf, validateRowOrder, and validateRowUnique check row rules', () {
    const anyDef = FieldDef('k', 'ك', 'k', FieldType.objectList, rowRequireAnyOf: ['labelAr', 'labelEn']);
    expect((validateRowAnyOf(anyDef, {'labelAr': ' '}), validateRowAnyOf(anyDef, {'labelEn': 'Info'})), ('requiredTitleAnyLang', null));

    const ordDef = FieldDef('k', 'ك', 'k', FieldType.objectList, rowNotBefore: MapEntry('end', 'start'));
    expect(validateRowOrder(ordDef, {'start': '2026-05-10', 'end': '٢٠٢٦-٠٥-٠٩'}), 'endDateBeforeStart');

    const uniqDef = FieldDef('k', 'ك', 'k', FieldType.objectList, rowUniqueKey: 'venue');
    expect(validateRowUnique(uniqDef, ['main ', 'side', ' main'], 2), 'duplicateKey');
  });

  test('validateHeadingBlock and invalidImageUrl check headings and https cover links', () {
    expect((validateHeadingBlock({'textAr': '  '}, BlockTypes.heading), validateHeadingBlock({'textAr': ''}, BlockTypes.paragraph)),
        ('required', null));
    expect((invalidImageUrl({'source': MediaSource.inline, 'url': 'http://bad'}), invalidImageUrl({'source': MediaSource.storage, 'url': 'https://ok.com/a.jpg'})),
        (null, null));
    expect(invalidImageUrl({'source': MediaSource.url, 'url': 'http://not-https.com/a.jpg'}), 'http://not-https.com/a.jpg');
  });

  test('validateImageBlockUrl normalizes first-party/relative media paths and rejects external http', () {
    expect({
      'rel': validateImageBlockUrl('/media/pages/p.webp'),
      'noSlash': validateImageBlockUrl('media/pages/p.webp'),
      'firstParty': validateImageBlockUrl('https://maximos-domadios-church.web.app/media/pages/p.webp'),
      'extHttps': validateImageBlockUrl('https://cdn.example.com/p.webp'),
      'extHttp': validateImageBlockUrl('http://cdn.example.com/p.webp'),
      'about': validateImageBlockUrl('/about'),
      'traversal': validateImageBlockUrl('/media/../secret'),
      'empty': validateImageBlockUrl(''),
    }, {
      'rel': null,
      'noSlash': null,
      'firstParty': null,
      'extHttps': null,
      'extHttp': 'blockImageUrl',
      'about': 'blockImageUrl',
      'traversal': 'blockImageUrl',
      'empty': 'blockImageUrl',
    });
  });

  test('validateListBlock enforces empty, maxItems, item limits, and valid style', () {
    expect(validateListBlock(arItems: const []).single.code, 'blockListEmpty');
    expect(validateListBlock(arItems: List.filled(listBlockMaxItems + 1, 'x')).first.code, 'blockListTooMany');
    expect(validateListBlock(arItems: ['ok', PageBlock.separator]).single.itemIndex, 1);

    final tooLongEn = validateListBlock(arItems: const ['ok'], enItems: ['e' * (listItemMax + 1)]).single;
    expect((tooLongEn.isEn, tooLongEn.code), (true, 'blockListItemTooLong'));
  });

  test('validateListBlock accepts numbered style and validateDetailsBlock checks length caps', () {
    expect(validateListBlock(arItems: const ['أ', 'ب'], style: ListStyles.numbered), isEmpty);
    expect(validateDetailsBlock(summaryAr: 'سؤال', bodyAr: 'جواب'), isEmpty);
    expect((validateListBlock(arItems: const ['ok'], style: 'fancy').single.code, validateDetailsBlock(summaryAr: '', bodyAr: 'body').single.code),
        ('invalid', 'blockDetailsSummaryRequired'));
  });

  test('validateDetailsBlock enforces Arabic body required and bilingual max lengths', () {
    expect(validateDetailsBlock(summaryAr: 'sum', bodyAr: ' ').single.code, 'blockDetailsBodyRequired');
    final longAr = validateDetailsBlock(summaryAr: 's' * (detailsSummaryMax + 1), bodyAr: 'b' * (detailsBodyMax + 1));
    final longEn = validateDetailsBlock(
      summaryAr: 's',
      bodyAr: 'b',
      summaryEn: 's' * (detailsSummaryMax + 1),
      bodyEn: 'b' * (detailsBodyMax + 1),
    );
    expect(longAr.map((e) => e.code).toList(), ['blockDetailsSummaryTooLong', 'blockDetailsBodyTooLong']);
    expect(longEn.map((e) => (e.code, e.isEn)).toList(), [('blockDetailsSummaryTooLong', true), ('blockDetailsBodyTooLong', true)]);
  });
}

void _registerValidateDocumentTests() {
  test('validateDocument liturgies rejects equal start/end, allows midnight crossing, and requires weekday or date', () {
    final def = collectionById('liturgies');
    expect(validateDocument(def, {'start': '08:00', 'end': '10:00'}), 'needWeekdayOrDate');
    expect(validateDocument(def, {'weekday': 1, 'start': '07:00', 'end': '07:00'}), 'endSameAsStart');
    expect(validateDocument(def, {'weekday': 1, 'start': '7:00', 'end': '07:00'}), 'endSameAsStart');
    expect(validateDocument(def, {'weekday': 1, 'start': '٧:٠٠', 'end': '07:00'}), 'endSameAsStart');
    expect(validateDocument(def, {'weekday': 1, 'start': '12:99', 'end': '12:99'}), 'endSameAsStart');
    expect(validateDocument(def, {'weekday': 1, 'start': '23:00', 'end': '01:00'}), isNull);
    expect(validateDocument(def, {'weekday': 1, 'start': '07:00', 'end': '08:30'}), isNull);
    expect(validateDocument(def, {'weekday': 1, 'validFrom': '2026-05-10', 'validUntil': '2026-05-09'}), 'endDateBeforeStart');
  });

  test('validateDocument rejects endBeforeStart across time and datetime collections', () {
    for (final col in ['meetings', 'activities', 'facilities', 'priests', 'saints', 'milestones', 'categories', 'entries']) {
      expect(validateDocument(collectionById(col), {'start': '18:00', 'end': '17:00'}), 'endBeforeStart');
      expect(validateDocument(collectionById(col), {'start': '07:00', 'end': '07:00'}), 'endBeforeStart');
    }
    expect(validateDocument(collectionById('meetings'), {'start': '9:00', 'end': '10:00'}), isNull);
    expect(validateDocument(collectionById('meetings'), {'start': '10:00', 'end': '09:99'}), 'endBeforeStart');
    expect(validateDocument(collectionById('meetings'), {'start': '10:00', 'end': '12:99'}), isNull);
    final t = DateTime.utc(2026, 5, 10, 10, 0);
    expect(validateDocument(collectionById('alerts'), {'startsAt': t, 'endsAt': t}), 'endBeforeStart');
  });

  test('validateDocument checks seasons announceAfterStart, replaceDates window, and active key', () {
    final def = collectionById('seasons');
    final s = DateTime.utc(2026, 11, 25, 0, 0);
    final e = DateTime.utc(2027, 1, 7, 0, 0);
    expect(validateDocument(def, {'startsAt': s, 'endsAt': e, 'announceFrom': e}), 'announceAfterStart');
    expect(validateDocument(def, {'startsAt': s, 'endsAt': e, 'replaceDates': ['2026-11-24']}), 'seasonReplaceDateOutsideWindow');

    final dup = validateDocument(
      def,
      {'key': 'nativity', 'active': true, 'startsAt': s, 'endsAt': e},
      existingDocs: [AdminDoc('other', {'key': 'nativity', 'active': true, 'startsAt': s, 'endsAt': e})],
      docId: 'self',
    );
    expect(dup, 'seasonDuplicateActiveKey');
  });

  test('overlappingActiveSeasons handles boundaries, inactive/deleted docs, and self docId', () {
    final s1 = DateTime.utc(2026, 1, 1), e1 = DateTime.utc(2026, 1, 10);
    final existing = [
      AdminDoc('self', {'active': true, 'startsAt': s1, 'endsAt': e1}),
      AdminDoc('touching', {'active': true, 'startsAt': e1, 'endsAt': DateTime.utc(2026, 1, 20)}),
      AdminDoc('deleted', {'active': true, 'deletedAt': DateTime.utc(2026, 1, 2)}),
      const AdminDoc('inactive', {'active': false}),
      AdminDoc('hit', {'active': true, 'startsAt': DateTime.utc(2026, 1, 5), 'endsAt': DateTime.utc(2026, 1, 12)}),
    ];
    final hits = overlappingActiveSeasons({'active': true, 'startsAt': s1, 'endsAt': e1}, existingDocs: existing, docId: 'self');
    expect(hits.map((d) => d.id).toList(), ['hit']);
    expect(overlappingActiveSeasons({'active': false}, existingDocs: existing), isEmpty);
  });

  test('validateDocument checks settings/features leads and pages blocks + cover image', () {
    final pagesDef = collectionById('pages');
    final cases = [
      (null, {'reminderLeads': [15, 30], 'reminderDefaultLead': 60}, 'reminderDefaultLeadNotOffered'),
      (pagesDef, {'blocks': [{'type': BlockTypes.heading, 'textAr': '  '}]}, 'blockHeadingRequired'),
      (pagesDef, {'blocks': [{'type': BlockTypes.image, 'url': 'http://x.com/a.jpg'}]}, 'blockImageUrl'),
      (pagesDef, {'blocks': [{'type': BlockTypes.list, 'url': '/bad'}]}, 'invalid'),
      (pagesDef, {'blocks': [{'type': BlockTypes.details, 'textAr': 'no-sep'}]}, 'invalid'),
    ];
    for (final (def, doc, expected) in cases) {
      expect(validateDocument(def, doc), expected);
    }
  });

  test('validateDocument enforces cross-rule precedence from requireAnyOf down to cover image', () {
    final lit = collectionById('liturgies'), meetings = collectionById('meetings'), pages = collectionById('pages');
    final badCover = {'source': MediaSource.url, 'url': 'http://bad.com/a.jpg'};
    final cases = [
      (lit, {'start': '07:00', 'end': '07:00', 'validFrom': '2026-05-10', 'validUntil': '2026-05-01'}, 'needWeekdayOrDate'),
      (lit, {'weekday': 1, 'start': '09:00', 'end': '9:00', 'startsAt': 8640000000000001}, 'endSameAsStart'),
      (lit, {'weekday': 1, 'start': '07:00', 'end': '07:00', 'validFrom': '2026-05-10', 'validUntil': '2026-05-01'}, 'endSameAsStart'),
      (meetings, {'start': '12:00', 'end': '11:00', 'validFrom': '2026-05-10', 'validUntil': '2026-05-01'}, 'endBeforeStart'),
      (pages, {'reminderLeads': [15], 'reminderDefaultLead': 30, 'image': badCover}, 'reminderDefaultLeadNotOffered'),
      (pages, {'image': badCover}, 'invalidCoverImage'),
    ];
    for (final (def, doc, expected) in cases) {
      expect(validateDocument(def, doc), expected);
    }
  });
}

void _registerEditorAndNotifyTests() {
  test('sameValue, isEchoOfEditor, changedFields, and searchableText track diffs cleanly', () {
    expect((sameValue({'a': [1, 2]}, {'a': [1, 2]}), sameValue({'a': [1]}, {'a': [2]})), (true, false));
    final utcInstant = DateTime.utc(2027, 5, 1, 22);
    final cairoInstant = CairoTime.fromInstant(utcInstant);
    expect(sameValue(cairoInstant, utcInstant), isTrue);
    expect(isEchoOfEditor({'liveEndsAt': DateTime.utc(2027, 5, 1, 20)}, {'liveEndsAt': utcInstant}, {'liveEndsAt': cairoInstant}), isTrue);
    final shown = {'titleAr': 'قديم', 'updatedBy': 'a@x'};
    expect((isEchoOfEditor(shown, {'titleAr': 'جديد', 'updatedBy': 'b@x'}, {'titleAr': 'جديد'}), isEchoOfEditor(shown, {'titleAr': 'غيره'}, {'titleAr': 'جديد'})),
        (true, false));
    expect(changedFields({'a': 1, 'b': [2]}, {'a': 1, 'b': [2], 'c': 3}), {'c': 3});
    expect(searchableText({'titleAr': 'مَرْحَبًا', 'count': 5}), contains('مرحبا'));
  });

  test('splitSavePayload separates non-empty heavy lists in canonical order', () {
    final writes = splitSavePayload({
      'titleAr': 'x',
      'altars': ['a'],
      'phones': ['p'],
      'dayEvents': ['d'],
      'blocks': [],
      'extraFields': ['e'],
      'gallery': ['g'],
    });
    expect(
      writes.map((m) => m.keys.singleOrNull ?? 'base').toList(),
      ['base', 'gallery', 'extraFields', 'dayEvents', 'phones', 'altars'],
    );
    expect(writes.first.containsKey('blocks'), isTrue);
    expect(splitSavePayload({'gallery': ['g']}), [{'gallery': ['g']}]);
  });

  test('validateNotifyTemplate, validNotificationLink, eventKey, Hm, and VAPID key', () {
    expect((validateNotifyTemplate('announcements', '   '), validateNotifyTemplate('announcements', 'a' * 301), validateNotifyTemplate('announcements', '{verse}')),
        (null, 'err_max_length', 'err_unknown_placeholder'));
    expect((validNotificationLink('/'), validNotificationLink('/a b'), isValidPushEventKey('lit-morning-1')), (true, false, true));
    expect(validNotificationLink('/mass-schedule'), isTrue);
    expect(validNotificationLink('/church-education/id?ref=1&q=%20#hash'), isTrue);
    expect(validNotificationLink('//example.org'), isFalse);
    expect(validNotificationLink(r'/\example.org/canary'), isFalse);
    expect(validNotificationLink(r'/foo\bar'), isFalse);
    expect(validNotificationLink('/foo\x00bar'), isFalse);
    expect(
      (isValidHm('23:59'), isValidHm('٠٨:٠٠'), isValidHm('\u200F٠٨:٠٠\u200E'), isValidHm('24:00'), isValidHm('٢٤:٠٠'), isValidVapidKey('A' * 80), isValidVapidKey('A' * 79)),
      (true, true, true, false, false, true, false),
    );
  });

  test('validateScheduledNotificationFields and validateScheduledNotification report exact keys & precedence', () {
    expect(validateScheduledNotification(_notifyText()), isNull);
    final many = ScheduledNotification(id: 'BAD ID', atUtc: DateTime.utc(2026, 6, 1), targets: 'sms', titleAr: ' ', bodyAr: ' ', link: 'bad');
    expect(validateScheduledNotificationFields(many).keys, {'titleAr', 'bodyAr', 'link', 'targets', 'id'});
    expect((validateScheduledNotification(many), validateScheduledNotification(_notifyText(bodyAr: ''))), ('err_title_required', 'err_body_required'));
  });

  test('validateScheduledNotification preserves length, separator, link, targets, and id precedence', () {
    final cases = [
      (_notifyText(titleAr: 'a' * 121, bodyAr: 'b' * 301), 'err_title_length'),
      (_notifyText(bodyEn: 'b' * 301, titleEn: 'a\u001fb'), 'err_body_length'),
      (_notifyText(bodyAr: 'نص\u001fسيء'), 'err_bad_char'),
      (_notifyText(bodyEn: 'ok\u001f'), 'err_bad_char'),
      (_notifyMeta(link: '/ok', eventKey: 'bad_key'), 'err_invalid_event_key'),
    ];
    for (final (n, expected) in cases) {
      expect(validateScheduledNotification(n), expected);
    }
  });

  test('formatAdminError formats stale, timeout, FirebaseException, and fallback errors', () {
    final cases = [
      (formatAdminError(const StaleDocumentException('p/1'), isAr: true), adminStrings['staleDocError']![0]),
      (formatAdminError(const StaleDocumentException('p/1'), isAr: false), adminStrings['staleDocError']![1]),
      (formatAdminError(TimeoutException('t'), isAr: true), adminStrings['adminTimeoutError']![0]),
      (formatAdminError(TimeoutException('t'), isAr: false), adminStrings['adminTimeoutError']![1]),
      (
        formatAdminError(FirebaseException(plugin: 'cf', code: 'permission-denied', message: 'no')),
        adminStrings['adminErrPermissionDenied']![0],
      ),
      (
        formatAdminError(FirebaseException(plugin: 'cf', code: 'permission-denied', message: 'no'), isAr: false),
        adminStrings['adminErrPermissionDenied']![1],
      ),
      (
        formatAdminError(FirebaseException(plugin: 'cf', code: 'unauthenticated', message: 'expired')),
        adminStrings['adminErrUnauthenticated']![0],
      ),
      (
        formatAdminError(FirebaseException(plugin: 'cf', code: 'resource-exhausted', message: 'quota')),
        adminStrings['adminErrResourceExhausted']![0],
      ),
      (
        formatAdminError(FirebaseException(plugin: 'cf', code: 'deadline-exceeded', message: 'slow'), isAr: false),
        adminStrings['adminErrDeadlineExceeded']![1],
      ),
    ];
    for (final (actual, expected) in cases) {
      expect(actual, expected);
    }
  });

  test('formatAdminError covers mapped and unmapped FirebaseException fields and arbitrary errors', () {
    final cases = [
      (FirebaseException(plugin: 'cf', code: 'unavailable'), adminStrings['adminErrUnavailable']![0]),
      (FirebaseException(plugin: 'cf', code: 'aborted'), adminStrings['adminErrAborted']![0]),
      (FirebaseException(plugin: 'cf', code: 'not-found'), adminStrings['adminErrNotFound']![0]),
      (FirebaseException(plugin: 'cf', code: 'failed-precondition'), adminStrings['adminErrFailedPrecondition']![0]),
      (FirebaseException(plugin: 'cf', code: 'cancelled'), adminStrings['adminErrCancelled']![0]),
      (FirebaseException(plugin: 'cf', code: '', message: 'msg only'), adminStrings['adminErrGeneric']![0]),
      (FirebaseException(plugin: 'firestore', code: ''), adminStrings['adminErrGeneric']![0]),
      (FirebaseException(plugin: '', code: ''), adminStrings['adminErrGeneric']![0]),
      (StateError('oops'), adminStrings['adminErrGeneric']![0]),
    ];
    for (final (err, expected) in cases) {
      expect(formatAdminError(err), expected);
    }
  });
}

void _registerLiturgyValidationAndOverlapTests() {
  final liturgiesDef = collectionById('liturgies');

  test('validateDocument rejects liturgies setting both weekday and date', () {
    final err = validateDocument(liturgiesDef, {
      'nameAr': 'قداس',
      'weekday': 7,
      'date': DateTime.utc(2027, 4, 30),
      'start': '07:00',
      'end': '09:00',
    });
    expect(err, 'weekdayAndDateConflict');
    expect(adminStrings.containsKey('weekdayAndDateConflict'), isTrue);
  });

  test('validateDocument enforces bounded season window for dated seasonal liturgies and allows unbounded/unconfigured', () {
    final bounded = Season(
      id: 'hw',
      key: 'holy_week',
      nameAr: 'أسبوع الآلام',
      nameEn: 'Holy Week',
      startsAt: CairoTime.at(2027, 4, 25),
      endsAt: CairoTime.at(2027, 5, 1, 18 * 60),
    );
    final unbounded = Season(
      id: 'open',
      key: 'fast',
      nameAr: 'صوم',
      nameEn: 'Fast',
      startsAt: CairoTime.at(2027, 4, 25),
    );
    final outside = validateDocument(
      liturgiesDef,
      {'nameAr': 'خدمة', 'date': CairoTime.at(2027, 5, 1), 'start': '19:00', 'seasonKey': 'holy_week'},
      seasons: [bounded],
    );
    final inside = validateDocument(
      liturgiesDef,
      {'nameAr': 'خدمة', 'date': CairoTime.at(2027, 5, 1), 'start': '17:00', 'seasonKey': 'holy_week'},
      seasons: [bounded],
    );
    final unconfigured = validateDocument(
      liturgiesDef,
      {'nameAr': 'خدمة', 'date': CairoTime.at(2027, 6, 1), 'start': '09:00', 'seasonKey': 'nativity'},
      seasons: [bounded],
    );
    final openAllowed = validateDocument(
      liturgiesDef,
      {'nameAr': 'خدمة', 'date': CairoTime.at(2027, 6, 1), 'start': '09:00', 'seasonKey': 'fast'},
      seasons: [unbounded],
    );
    expect((outside, inside, unconfigured, openAllowed), ('seasonalLiturgyOutsideWindow', null, null, null));
  });

  test('overlappingLiturgies detects same-day and midnight-crossing overlaps while ignoring hidden/deleted/different seasonKey', () {
    final existing = [
      const AdminDoc('self', {'nameAr': 'ذات', 'weekday': 5, 'start': '08:00', 'end': '10:00'}),
      const AdminDoc('hit', {'nameAr': 'تداخل', 'weekday': 5, 'start': '09:00', 'end': '11:00'}),
      const AdminDoc('hidden', {'nameAr': 'مخفي', 'weekday': 5, 'start': '08:30', 'end': '09:30', 'visible': false}),
      AdminDoc('trashed', {'nameAr': 'محذوف', 'weekday': 5, 'start': '08:30', 'end': '09:30', 'deletedAt': DateTime.utc(2027, 1, 1)}),
      const AdminDoc('other-season', {'nameAr': 'موسم', 'weekday': 5, 'start': '08:30', 'end': '09:30', 'seasonKey': 'holy_week'}),
      const AdminDoc('vigil', {'nameAr': 'تسبحة', 'weekday': 6, 'start': '22:30', 'end': '01:00'}),
      AdminDoc('expired', {'nameAr': 'منتهي', 'weekday': 5, 'start': '08:30', 'end': '09:30', 'validUntil': DateTime.utc(2027, 4, 1)}),
    ];
    final dayHits = overlappingLiturgies(
      {'weekday': 5, 'start': '08:00', 'end': '10:00', 'validFrom': DateTime.utc(2027, 4, 10)},
      existingDocs: existing,
      docId: 'self',
    );
    final vigilHits = overlappingLiturgies(
      {'weekday': 6, 'start': '23:30', 'end': '02:00'},
      existingDocs: existing,
    );
    expect([dayHits.map((d) => d.id).toList(), vigilHits.map((d) => d.id).toList()], [['hit'], ['vigil']]);
    expect(adminStrings.containsKey('liturgyOverlapWarning'), isTrue);
  });
}
