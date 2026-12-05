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
    test('validateScheduledNotificationFields maps each invalid field to its exact key and preserves wrapper precedence',
        () {
      ScheduledNotification row({
        String id = 'n1',
        String targets = 'all',
        String titleAr = 'عنوان تجربة',
        String titleEn = '',
        String bodyAr = 'نص تجربة',
        String bodyEn = '',
        String link = '/',
        String eventKey = '',
      }) =>
          ScheduledNotification(
            id: id,
            atUtc: DateTime.utc(2026, 12, 1, 9, 0),
            targets: targets,
            titleAr: titleAr,
            titleEn: titleEn,
            bodyAr: bodyAr,
            bodyEn: bodyEn,
            link: link,
            eventKey: eventKey,
          );

      // Simultaneous empty Arabic title and body -> both mapped, wrapper returns title required
      final emptyBoth = row(titleAr: '   ', bodyAr: '');
      expect(
        validateScheduledNotificationFields(emptyBoth),
        {'titleAr': 'err_title_required', 'bodyAr': 'err_body_required'},
      );
      expect(validateScheduledNotification(emptyBoth), 'err_title_required');

      // Surrogate-pair emoji / UTF-16 > 120 in titleEn maps ONLY to titleEn (never titleAr)
      final longTitleEn = row(titleEn: '🙏' * 61); // 122 UTF-16 code units, 61 grapheme clusters
      expect(validateScheduledNotificationFields(longTitleEn), {'titleEn': 'err_title_length'});
      expect(validateScheduledNotification(longTitleEn), 'err_title_length');

      // bodyEn > 300 maps ONLY to bodyEn (never bodyAr)
      final longBodyEn = row(bodyEn: 'a' * 301);
      expect(validateScheduledNotificationFields(longBodyEn), {'bodyEn': 'err_body_length'});
      expect(validateScheduledNotification(longBodyEn), 'err_body_length');

      // Separator \u001f in bodyEn and titleAr maps to each offending field
      expect(
        validateScheduledNotificationFields(row(titleAr: 'أ\u001fب', bodyEn: 'x\u001fy')),
        {'titleAr': 'err_bad_char', 'bodyEn': 'err_bad_char'},
      );
      expect(validateScheduledNotification(row(bodyEn: 'x\u001fy')), 'err_bad_char');

      // Link & eventKey
      expect(validateScheduledNotificationFields(row(link: 'https://evil.com')), {'link': 'err_bad_link'});
      expect(validateScheduledNotification(row(link: 'https://evil.com')), 'err_bad_link');
      expect(validateScheduledNotificationFields(row(eventKey: 'bad-key')), {'link': 'err_invalid_event_key'});
      expect(validateScheduledNotification(row(eventKey: 'bad-key')), 'err_invalid_event_key');

      // Targets & ID
      expect(validateScheduledNotificationFields(row(targets: 'sms')), {'targets': 'err_invalid_targets'});
      expect(validateScheduledNotification(row(targets: 'sms')), 'err_invalid_targets');
      expect(validateScheduledNotificationFields(row(id: 'BAD ID!')), {'id': 'err_invalid_id'});
      expect(validateScheduledNotification(row(id: 'BAD ID!')), 'err_invalid_id');

      // Precedence when length error in EN co-occurs with bad char in AR
      final mixed = row(titleAr: 'أ\u001fب', titleEn: 'e' * 121);
      expect(validateScheduledNotification(mixed), 'err_title_length');

      // Valid row -> empty map and null wrapper
      expect(validateScheduledNotificationFields(row()), isEmpty);
      expect(validateScheduledNotification(row()), isNull);
    });

    test('validateHeadingBlock and heading in validateDocument', () {
      expect(validateHeadingBlock({'textAr': ''}, BlockTypes.heading), 'required');
      expect(validateHeadingBlock({'textAr': '   '}, BlockTypes.heading), 'required');
      expect(validateHeadingBlock({'textAr': 'عنوان'}, BlockTypes.heading), isNull);
      expect(validateHeadingBlock({'textAr': ''}, BlockTypes.paragraph), isNull);

      final pagesDef = collectionById('pages')!;
      expect(
        validateDocument(pagesDef, {
          'blocks': [
            {'type': 'heading', 'textAr': ''}
          ]
        }),
        'blockHeadingRequired',
      );
      expect(
        validateDocument(pagesDef, {
          'blocks': [
            {'type': 'heading', 'textAr': 'عنوان'}
          ]
        }),
        isNull,
      );
    });

    test('validateListBlock and list blocks in validateDocument', () {
      expect(
        validateListBlock(
          arItems: const ['تجربة أولى', 'تجربة ثانية'],
          enItems: const ['First', 'Second'],
          style: ListStyles.bullet,
        ),
        isEmpty,
      );
      expect(
        validateListBlock(
          arItems: const ['تجربة أولى'],
          style: ListStyles.numbered,
        ),
        isEmpty,
      );

      // 0 items -> blockListEmpty
      expect(
        validateListBlock(arItems: const []),
        [(itemIndex: null, isEn: false, code: 'blockListEmpty')],
      );

      // Blank / whitespace / separator-only item -> blockListItemRequired with index
      expect(
        validateListBlock(arItems: const ['تجربة', '   ', '\u001e\u001f']),
        [
          (itemIndex: 1, isEn: false, code: 'blockListItemRequired'),
          (itemIndex: 2, isEn: false, code: 'blockListItemRequired'),
        ],
      );

      // > 20 items -> blockListTooMany (both AR and EN)
      expect(
        validateListBlock(arItems: List.filled(listBlockMaxItems + 1, 'تجربة')).first.code,
        'blockListTooMany',
      );
      expect(
        validateListBlock(arItems: const ['تجربة'], enItems: List.filled(listBlockMaxItems + 1, 'Test')).first.code,
        'blockListTooMany',
      );

      // > 200 chars -> blockListItemTooLong (AR and EN)
      expect(
        validateListBlock(arItems: ['أ' * (listItemMax + 1)]),
        [(itemIndex: 0, isEn: false, code: 'blockListItemTooLong')],
      );
      expect(
        validateListBlock(arItems: const ['تجربة'], enItems: ['a' * (listItemMax + 1)]),
        [(itemIndex: 0, isEn: true, code: 'blockListItemTooLong')],
      );

      // Bad style -> invalid
      expect(
        validateListBlock(arItems: const ['تجربة'], style: 'square'),
        [(itemIndex: null, isEn: false, code: 'invalid')],
      );

      // validateDocument integration on encoded and map blocks
      final pagesDef = collectionById('pages')!;
      final validEncoded = PageBlock.list(
        items: const [(ar: 'تجربة أولى', en: 'First'), (ar: 'تجربة ثانية', en: 'Second')],
        style: ListStyles.numbered,
      ).encode();
      expect(validateDocument(pagesDef, {'blocks': [validEncoded]}), isNull);

      expect(
        validateDocument(pagesDef, {
          'blocks': [const PageBlock(type: BlockTypes.list, textAr: '').encode()]
        }),
        'blockListEmpty',
      );
      expect(
        validateDocument(pagesDef, {
          'blocks': [const PageBlock(type: BlockTypes.list, textAr: 'تجربة\u001e   ').encode()]
        }),
        'blockListItemRequired',
      );
      expect(
        validateDocument(pagesDef, {
          'blocks': [
            {
              'type': BlockTypes.list,
              'textAr': List.filled(listBlockMaxItems + 1, 'تجربة').join(PageBlock.listSeparator),
            }
          ]
        }),
        'blockListTooMany',
      );
      expect(
        validateDocument(pagesDef, {
          'blocks': [
            PageBlock.list(items: [(ar: 'أ' * (listItemMax + 1), en: '')]).encode()
          ]
        }),
        'blockListItemTooLong',
      );
      expect(
        validateDocument(pagesDef, {
          'blocks': [
            PageBlock.list(items: const [(ar: 'تجربة', en: '')], style: ListStyles.bullet)
                .toMap()
              ..['textEn'] = 'a' * (listItemMax + 1),
          ]
        }),
        'blockListItemTooLong',
      );
      expect(
        validateDocument(pagesDef, {
          'blocks': [const PageBlock(type: BlockTypes.list, textAr: 'تجربة', account: 'bad').encode()]
        }),
        'invalid',
      );
      expect(
        validateDocument(pagesDef, {
          'blocks': [const PageBlock(type: BlockTypes.list, textAr: 'تجربة', url: 'https://example.org').encode()]
        }),
        'invalid',
      );
      expect(
        validateDocument(pagesDef, {
          'blocks': [const PageBlock(type: BlockTypes.list, textAr: 'تجربة', instapay: 'x@instapay').encode()]
        }),
        'invalid',
      );
      expect(
        validateDocument(pagesDef, {
          'blocks': [const PageBlock(type: BlockTypes.list, textAr: 'تجربة', wallet: '01000000000').encode()]
        }),
        'invalid',
      );
    });

    test('validateDocument blocks a cover image with an invalid link', () {
      final pagesDef = collectionById('pages')!;
      // A usable https link is fine.
      expect(
        validateDocument(pagesDef, {
          'image': {'source': 'url', 'url': 'https://example.org/cover.jpg'},
        }),
        isNull,
      );
      // http, a host without a dot, and a link with a space all block the save.
      expect(
        validateDocument(pagesDef, {
          'image': {'source': 'url', 'url': 'http://example.org/cover.jpg'},
        }),
        'invalidCoverImage',
      );
      expect(
        validateDocument(pagesDef, {
          'image': {'source': 'url', 'url': 'https://localhost/cover.jpg'},
        }),
        'invalidCoverImage',
      );
      expect(
        validateDocument(pagesDef, {
          'image': {'source': 'url', 'url': 'https://example.org/cover image.jpg'},
        }),
        'invalidCoverImage',
      );
      // No image at all is fine (images are optional everywhere).
      expect(validateDocument(pagesDef, {'image': null}), isNull);
      expect(validateDocument(pagesDef, {}), isNull);
    });

    test('formatAdminError handles FirebaseException and generic errors', () {
      final fbe = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message: 'Missing or insufficient permissions.',
      );
      expect(formatAdminError(fbe), '[permission-denied] Missing or insufficient permissions.');

      final codeOnly = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message: null,
      );
      expect(formatAdminError(codeOnly), '[permission-denied]');

      final msgOnly = FirebaseException(
        plugin: 'cloud_firestore',
        code: '',
        message: 'Something went wrong',
      );
      expect(formatAdminError(msgOnly), 'Something went wrong');

      final emptyFbe = FirebaseException(
        plugin: 'cloud_firestore',
        code: '',
        message: '',
      );
      expect(formatAdminError(emptyFbe), '[cloud_firestore]');

      expect(formatAdminError(Exception('custom error')), 'Exception: custom error');
    });
    test('required and length', () {
      expect(validateFieldValue(testField(FieldType.text, required: true), '  '), 'required');
      expect(validateFieldValue(testField(FieldType.text), ''), isNull);
      expect(validateFieldValue(testField(FieldType.text, maxLength: 3), 'abcd'), 'tooLong');
      expect(validateFieldValue(testField(FieldType.multiline), 'x' * 5000), isNull);
      expect(validateFieldValue(testField(FieldType.multiline), 'x' * 5001), 'tooLong');
    });

    test('time, dates and loose dates', () {
      expect(validateFieldValue(testField(FieldType.time), '06:30'), isNull);
      expect(validateFieldValue(testField(FieldType.time), '6:30'), isNull);
      expect(parseFieldValue(testField(FieldType.time), '6:30'), '06:30');
      expect(validateFieldValue(testField(FieldType.time), '٠٩:٣٠'), isNull);
      expect(parseFieldValue(testField(FieldType.time), '٠٩:٣٠'), '09:30');
      expect(validateFieldValue(testField(FieldType.time), '24:00'), 'invalidTime');
      expect(validateFieldValue(testField(FieldType.time), '25:00'), 'invalidTime');
      expect(validateFieldValue(testField(FieldType.date), '2027-02-30'), 'invalidDate');
      expect(validateFieldValue(testField(FieldType.date), '2027-01-06'), isNull);
      expect(validateFieldValue(testField(FieldType.date), '٢٠٢٧-٠١-٠٦'), isNull);
      expect(validateFieldValue(testField(FieldType.dateTime), '2027-01-06 20:00'), isNull);
      expect(validateFieldValue(testField(FieldType.dateTime), '٢٠٢٧-٠١-٠٦ ٢٠:٠٠'), isNull);
      expect(validateFieldValue(testField(FieldType.dateTime), '2027-01-06 25:00'), 'invalidDate');
      for (final ok in ['1998', '1998-03', '1998-03-21']) {
        expect(validateFieldValue(testField(FieldType.looseDate), ok), isNull, reason: ok);
      }
      for (final bad in ['98', '1998-13', '1998-02-30', '21/03/1998']) {
        expect(validateFieldValue(testField(FieldType.looseDate), bad), 'invalidDate', reason: bad);
      }
    });

    test('numbers with ranges (Arabic digits accepted)', () {
      expect(validateFieldValue(testField(FieldType.integer, min: 1, max: 7), '٣'), isNull);
      expect(parseFieldValue(testField(FieldType.integer), '٣'), 3);
      expect(validateFieldValue(testField(FieldType.integer, min: 1, max: 7), '9'), 'outOfRange');
      expect(validateFieldValue(testField(FieldType.integer), '1.5'), 'invalid');
      expect(validateFieldValue(testField(FieldType.decimal, min: -90, max: 90), '31.260138'), isNull);
      expect(validateFieldValue(testField(FieldType.decimal, min: -90, max: 90), '91'), 'outOfRange');
      expect(parseFieldValue(testField(FieldType.decimal), ' 30.01129 '), 30.01129);
      expect(parseFieldValue(testField(FieldType.integer), ''), isNull);
    });

    test('urls and phones', () {
      expect(validateFieldValue(testField(FieldType.url), 'https://www.facebook.com/x'), isNull);
      expect(validateFieldValue(testField(FieldType.url), 'facebook.com/x'), 'invalidUrl');
      expect(validateFieldValue(testField(FieldType.url), 'javascript:alert(1)'), 'invalidUrl');
      expect(validateFieldValue(testField(FieldType.url), '/church-education'), 'invalidUrl');
      expect(validateFieldValue(testField(FieldType.url, allowPath: true), '/church-education'), isNull);
      expect(validateFieldValue(testField(FieldType.url, allowPath: true), '//evil.com'), 'invalidUrl');
      expect(validateFieldValue(testField(FieldType.phone), '03 536 8888'), isNull);
      expect(validateFieldValue(testField(FieldType.phone), '٠١٠١٢٣٤٥٦٧٨'), isNull);
      expect(parseFieldValue(testField(FieldType.phone), '+20 100-123 4567'), '+201001234567');
      expect(validateFieldValue(testField(FieldType.phone), 'call me'), 'invalidPhone');
      // Length is measured on the stored (normalized) digits, not the separators.
      expect(validateFieldValue(testField(FieldType.phone), '+20 (100) 123-4567-89'), isNull);
    });

    test('cross-field document checks', () {
      final lit = collectionById('liturgies')!;
      expect(validateDocument(lit, {'weekday': null, 'date': null}), 'needWeekdayOrDate');
      expect(validateDocument(lit, {'weekday': 5, 'start': '07:00', 'end': '07:00'}), 'endSameAsStart');
      expect(validateDocument(lit, {'weekday': 5, 'start': '23:00', 'end': '01:00'}), isNull); // crosses midnight
      expect(validateDocument(lit, {'weekday': 5, 'start': '07:00', 'end': '08:30'}), isNull);
      final meeting = collectionById('meetings')!;
      expect(validateDocument(meeting, {'start': '07:00', 'end': '07:00'}), 'endBeforeStart');
      expect(validateDocument(meeting, {'start': '20:00', 'end': '16:00'}), 'endBeforeStart');
      expect(validateDocument(meeting, {'start': '16:00', 'end': '20:00'}), isNull);
      final alert = collectionById('alerts')!;
      expect(
          validateDocument(alert, {'startsAt': DateTime.utc(2027, 1, 2), 'endsAt': DateTime.utc(2027, 1, 1)}),
          'endBeforeStart');
    });

    test('seasons validation: replaceDates in window, duplicate active key, and overlapping active windows', () {
      final seasonsDef = collectionById('seasons')!;
      final sStart = CairoTime.at(2027, 3, 8, 0).toUtc();
      final sEnd = CairoTime.at(2027, 4, 23, 23 * 60 + 59).toUtc();

      // (a) replaceDates outside [startsAt, endsAt]
      expect(
        validateDocument(seasonsDef, {
          'key': 'great_lent',
          'startsAt': sStart,
          'endsAt': sEnd,
          'replaceDates': ['2027-03-07'],
        }),
        'seasonReplaceDateOutsideWindow',
      );
      expect(
        validateDocument(seasonsDef, {
          'key': 'great_lent',
          'startsAt': sStart,
          'endsAt': sEnd,
          'replaceDates': ['2027-04-24'],
        }),
        'seasonReplaceDateOutsideWindow',
      );
      expect(
        validateDocument(seasonsDef, {
          'key': 'great_lent',
          'startsAt': sStart,
          'endsAt': sEnd,
          'replaceDates': ['2027-03-08', '2027-04-23'],
        }),
        isNull,
      );
      // Open-ended window allows replaceDates when startsAt & endsAt are absent.
      expect(
        validateDocument(seasonsDef, {
          'key': 'apostles',
          'replaceDates': ['2027-07-12'],
        }),
        isNull,
      );

      // (b) Duplicate active non-deleted key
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
      expect(
        validateDocument(
          seasonsDef,
          {'key': 'great_lent', 'active': true, 'startsAt': sStart, 'endsAt': sEnd},
          existingDocs: siblings,
        ),
        'seasonDuplicateActiveKey',
      );
      // Same key in a later, non-overlapping year (e.g. nativity-2027 / -2028) is allowed.
      expect(
        validateDocument(
          seasonsDef,
          {
            'key': 'great_lent',
            'active': true,
            'startsAt': CairoTime.at(2099, 3, 1, 0).toUtc(),
            'endsAt': CairoTime.at(2099, 4, 1, 0).toUtc(),
          },
          existingDocs: siblings,
        ),
        isNull,
      );
      // Editing the same season (matching docId) or inactive draft/sibling is allowed.
      expect(
        validateDocument(
          seasonsDef,
          {'key': 'great_lent', 'active': true, 'startsAt': sStart, 'endsAt': sEnd},
          existingDocs: siblings,
          docId: 's1',
        ),
        isNull,
      );
      expect(
        validateDocument(
          seasonsDef,
          {'key': 'great_lent', 'active': false},
          existingDocs: siblings,
        ),
        isNull,
      );
      expect(
        validateDocument(
          seasonsDef,
          {'key': 'holy_week', 'active': true},
          existingDocs: siblings,
        ),
        isNull,
      );
      expect(
        validateDocument(
          seasonsDef,
          {'key': 'pascha', 'active': true},
          existingDocs: siblings,
        ),
        isNull,
      );

      // (c) overlappingActiveSeasons
      expect(
        overlappingActiveSeasons(
          {
            'key': 'revival_moses',
            'active': true,
            'startsAt': CairoTime.at(2027, 4, 20, 0).toUtc(),
            'endsAt': CairoTime.at(2027, 4, 25, 23 * 60).toUtc(),
          },
          existingDocs: siblings,
        ).map((d) => d.id),
        ['s1'],
      );
      // Exact boundary (s2 starts when s1 ends) does not overlap.
      expect(
        overlappingActiveSeasons(
          {
            'key': 'holy_week',
            'active': true,
            'startsAt': sEnd,
            'endsAt': CairoTime.at(2027, 5, 1, 18 * 60).toUtc(),
          },
          existingDocs: siblings,
        ),
        isEmpty,
      );
      // Inactive draft, inactive sibling, soft-deleted sibling, or same docId are ignored.
      expect(
        overlappingActiveSeasons(
          {'key': 'revival_moses', 'active': false, 'startsAt': sStart, 'endsAt': sEnd},
          existingDocs: siblings,
        ),
        isEmpty,
      );
      expect(
        overlappingActiveSeasons(
          {'key': 'great_lent', 'active': true, 'startsAt': sStart, 'endsAt': sEnd},
          existingDocs: siblings,
          docId: 's1',
        ),
        isEmpty,
      );
    });
  });

  group('changed fields', () {
    test('only differing keys are written (deep compare)', () {
      final initial = {
        'name': 'a', 'days': [1, 2], 'visible': true, 'when': DateTime.utc(2027), //
        'phones': [{'number': '1'}],
      };
      expect(changedFields(initial, {...initial}), isEmpty);
      expect(changedFields(initial, {...initial, 'days': [1, 2, 3]}), {'days': [1, 2, 3]});
      expect(changedFields(initial, {...initial, 'phones': [{'number': '2'}]}).keys, ['phones']);
      expect(changedFields(initial, {...initial, 'when': DateTime.utc(2028)}).keys, ['when']);
      expect(sameValue([{'a': 1}], [{'a': 1}]), isTrue);
    });
  });
}
