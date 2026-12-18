import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/admin_repository.dart' show withPresenceKeys;
import 'package:church_portal/data/content_repository.dart' show SeedRepository, publicCollectionLimits;
import 'package:church_portal/data/seed_data.dart' show SeedData;
import 'package:church_portal/domain/donations.dart';
import 'package:church_portal/domain/features.dart' show FeatureSettings, Sections;
import 'package:church_portal/domain/media.dart'
    show MediaSource, mediaContentCollections, ownerMediaContentCollections;
import 'package:church_portal/state/donations_providers.dart' show donationsProvider;
import 'package:church_portal/state/providers.dart' show repositoryProvider;
import 'package:church_portal/ui/admin/admin_schema.dart' show CollectionDef;
import 'package:church_portal/ui/admin/validators/admin_doc_validator.dart' show validateDocument;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DonationMethod packing & validation', () {
    test('round-trips encode() and fromStored() across all 5 types', () {
      for (final type in DonationMethodTypes.all) {
        final method = DonationMethod(
          type: type,
          labelAr: 'تسمية $type',
          labelEn: 'Label $type',
          value: 'VAL-$type-123',
          iban: type == DonationMethodTypes.bank ? 'EG380019000500000000263180002' : '',
          notesAr: 'ملاحظة بالعربي',
          notesEn: 'English note',
        );
        final encoded = method.encode();
        expect(encoded.length, lessThanOrEqualTo(donationMethodEncodedMax));
        final decoded = DonationMethod.fromStored(encoded);
        expect(decoded, isNotNull);
        expect(
          (
            encodedOk: encoded.length <= donationMethodEncodedMax,
            type: decoded!.type,
            labelAr: decoded.labelAr,
            labelEn: decoded.labelEn,
            value: decoded.value,
            iban: decoded.iban,
            notesAr: decoded.notesAr,
            notesEn: decoded.notesEn,
          ),
          (
            encodedOk: true,
            type: type,
            labelAr: 'تسمية $type',
            labelEn: 'Label $type',
            value: 'VAL-$type-123',
            iban: method.iban,
            notesAr: 'ملاحظة بالعربي',
            notesEn: 'English note',
          ),
        );
      }
    });

    test('strips U+001F and U+001E separators when encoding', () {
      const method = DonationMethod(
        type: DonationMethodTypes.instapay,
        labelAr: 'إنستا\u001fباي\u001e',
        labelEn: 'Insta\u001fPay',
        value: 'church\u001f@instapay',
        iban: 'EG\u001e123',
        notesAr: 'نص\u001fمهم',
        notesEn: 'note\u001e1',
      );
      final encoded = method.encode();
      final decoded = DonationMethod.fromStored(encoded);
      expect(decoded, isNotNull);
      expect(
        (
          labelAr: decoded!.labelAr,
          labelEn: decoded.labelEn,
          value: decoded.value,
          iban: decoded.iban,
          notesAr: decoded.notesAr,
          notesEn: decoded.notesEn,
        ),
        (
          labelAr: 'إنستاباي',
          labelEn: 'InstaPay',
          value: 'church@instapay',
          iban: 'EG123',
          notesAr: 'نصمهم',
          notesEn: 'note1',
        ),
      );
    });

    test('rejects unknown type or blank value in fromStored and fromMap', () {
      final invalidCases = [
        DonationMethod.fromStored('crypto\u001f\u001f\u001f0x123\u001f\u001f\u001f'),
        DonationMethod.fromStored('bank\u001f\u001f\u001f   \u001f\u001f\u001f'),
        DonationMethod.fromStored('bank\u001fonly-two-parts'),
        DonationMethod.fromStored(123),
        DonationMethod.fromMap({'type': 'unknown', 'value': '123'}),
        DonationMethod.fromMap({'type': 'bank', 'value': '  '}),
      ];
      expect(invalidCases.every((m) => m == null), isTrue);
    });
  });

  group('DonationCategory & publicDonationCategories', () {
    test('fromMap parses valid methods, drops malformed rows, preserves fields', () {
      final cat = DonationCategory.fromMap('cat-1', {
        'titleAr': 'بناء الكنيسة',
        'titleEn': 'Church Building',
        'descAr': 'وصف بالعربي',
        'descEn': 'English desc',
        'warningAr': 'تحذير مهم',
        'warningEn': 'Important warning',
        'image': {'source': 'url', 'url': 'https://example.com/a.jpg', 'alt': 'صورة'},
        'methods': [
          const DonationMethod(
            type: DonationMethodTypes.bank,
            labelAr: 'البنك الأهلي',
            value: '123456',
          ).encode(),
          'invalid\u001frow',
          42,
        ],
        'visible': true,
        'order': 3,
      });
      expect(
        (
          id: cat.id,
          titleAr: cat.titleAr,
          titleEn: cat.titleEn,
          descAr: cat.descAr,
          descEn: cat.descEn,
          warningAr: cat.warningAr,
          warningEn: cat.warningEn,
          imageSource: cat.image?.source,
          methodCount: cat.methods.length,
          firstValue: cat.methods.first.value,
          visible: cat.visible,
          order: cat.order,
          isUsable: cat.isUsable,
        ),
        (
          id: 'cat-1',
          titleAr: 'بناء الكنيسة',
          titleEn: 'Church Building',
          descAr: 'وصف بالعربي',
          descEn: 'English desc',
          warningAr: 'تحذير مهم',
          warningEn: 'Important warning',
          imageSource: MediaSource.url,
          methodCount: 1,
          firstValue: '123456',
          visible: true,
          order: 3,
          isUsable: true,
        ),
      );
    });

    test('publicDonationCategories drops hidden and blank-titleAr and sorts stably by order', () {
      final items = [
        DonationCategory.fromMap('c2', {'titleAr': 'ثاني', 'order': 2, 'visible': true}),
        DonationCategory.fromMap('hidden', {'titleAr': 'مخفي', 'order': 0, 'visible': false}),
        DonationCategory.fromMap('blank', {'titleAr': '   ', 'order': 0, 'visible': true}),
        DonationCategory.fromMap('c1a', {'titleAr': 'أول أ', 'order': 1, 'visible': true}),
        DonationCategory.fromMap('c1b', {'titleAr': 'أول ب', 'order': 1, 'visible': true}),
      ];
      final pub = publicDonationCategories(items);
      expect(pub.map((e) => e.id).toList(), ['c1a', 'c1b', 'c2']);
    });
  });

  group('validateDonationMethods', () {
    test('accepts up to 12 max-length methods', () {
      final maxMethod = DonationMethod(
        type: DonationMethodTypes.bank,
        labelAr: 'أ' * donationMethodLabelMax,
        labelEn: 'a' * donationMethodLabelMax,
        value: '1' * donationMethodValueMax,
        iban: 'EG380019000500000000263180002',
        notesAr: 'ن' * donationMethodNotesMax,
        notesEn: 'n' * donationMethodNotesMax,
      ).encode();
      final list = List.filled(donationMaxMethods, maxMethod);
      expect(validateDonationMethods(list), isNull);
    });

    test('rejects >12 methods, >4000 chars, unknown type, blank value, and over-limit fields', () {
      final valid = const DonationMethod(type: DonationMethodTypes.wallet, value: '01000000000').encode();
      final invalidPayloads = <List<dynamic>>[
        List.filled(13, valid),
        ['a' * (donationMethodEncodedMax + 1)],
        ['crypto\u001f\u001f\u001f123\u001f\u001f\u001f'],
        ['bank\u001f\u001f\u001f   \u001f\u001f\u001f'],
        [DonationMethod(type: DonationMethodTypes.bank, value: '1' * (donationMethodValueMax + 1)).encode()],
        [
          DonationMethod(
            type: DonationMethodTypes.bank,
            value: '123',
            iban: 'E' * (donationMethodIbanMax + 1),
          ).encode(),
        ],
        [
          DonationMethod(
            type: DonationMethodTypes.bank,
            labelAr: 'أ' * (donationMethodLabelMax + 1),
            value: '123',
          ).encode(),
        ],
        [
          DonationMethod(
            type: DonationMethodTypes.bank,
            value: '123',
            notesAr: 'ن' * (donationMethodNotesMax + 1),
          ).encode(),
        ],
      ];
      expect(invalidPayloads.every((p) => validateDonationMethods(p) != null), isTrue);
    });

    test('normalizes Arabic-Indic digits for mobile wallets, bank accounts, and IBANs', () {
      expect(
        (
          wallet: normalizeDonationMethodValue(DonationMethodTypes.vodafoneCash, '٠١٠٠١٢٣٤٥٦٧'),
          withPrefix: normalizeDonationMethodValue(DonationMethodTypes.wallet, '+٢٠ ١١٢-٣٤٥-٦٧٨٩'),
          bankVal: normalizeDonationMethodValue(DonationMethodTypes.bank, '١٢٣٤٥٦٧٨٩'),
          iban: normalizeDonationIban('eg٣٨ ٠٠١٩ ٠٠٠٥ ٠٠٠٠ ٠٠٠٠ ٢٦٣١ ٨٠٠٠ ٢'),
        ),
        (
          wallet: '01001234567',
          withPrefix: '01123456789',
          bankVal: '123456789',
          iban: 'EG380019000500000000263180002',
        ),
      );
    });

    test('validates Egyptian mobile wallets (vodafone_cash and wallet)', () {
      expect(
        (
          arVodafone: validateDonationMethodValue(DonationMethodTypes.vodafoneCash, '٠١٠٠١٢٣٤٥٦٧'),
          etisalat: validateDonationMethodValue(DonationMethodTypes.wallet, '01112345678'),
          orange: validateDonationMethodValue(DonationMethodTypes.wallet, '01212345678'),
          we: validateDonationMethodValue(DonationMethodTypes.vodafoneCash, '01512345678'),
        ),
        (arVodafone: null, etisalat: null, orange: null, we: null),
      );
      expect(
        (
          landline: validateDonationMethodValue(DonationMethodTypes.vodafoneCash, '0223456789'),
          badPrefix: validateDonationMethodValue(DonationMethodTypes.wallet, '01312345678'),
          shortNum: validateDonationMethodValue(DonationMethodTypes.vodafoneCash, '٠١٠٠١٢٣٤٥٦'),
        ),
        (
          landline: 'donationMethodInvalidMobile',
          badPrefix: 'donationMethodInvalidMobile',
          shortNum: 'donationMethodInvalidMobile',
        ),
      );
    });

    test('validates 29-character EG IBAN format and ISO 7064 mod-97 checksum', () {
      expect(
        (
          validAscii: validateDonationMethodIban('EG380019000500000000263180002'),
          validArabicSpaced: validateDonationMethodIban('eg٣٨ ٠٠١٩ ٠٠٠٥ ٠٠٠٠ ٠٠٠٠ ٢٦٣١ ٨٠٠٠ ٢'),
          emptyOptional: validateDonationMethodIban(''),
        ),
        (validAscii: null, validArabicSpaced: null, emptyOptional: null),
      );
      expect(
        (
          short28: validateDonationMethodIban('EG38001900050000000026318000'),
          badChecksum: validateDonationMethodIban('EG390019000500000000263180002'),
          nonEg: validateDonationMethodIban('DE89370400440532013000'),
        ),
        (
          short28: 'donationMethodInvalidIban',
          badChecksum: 'donationMethodInvalidIban',
          nonEg: 'donationMethodInvalidIban',
        ),
      );
    });

    test('validates InstaPay handles, Egyptian mobiles, and https:// links', () {
      expect(
        (
          handle: validateDonationMethodValue(DonationMethodTypes.instapay, 'st.maximos_1@instapay'),
          mobileAr: validateDonationMethodValue(DonationMethodTypes.instapay, '٠١٢٢٣٤٥٦٧٨٩'),
          httpsLink: validateDonationMethodValue(DonationMethodTypes.instapay, 'https://ipn.eg/S/church/instapay/123'),
        ),
        (handle: null, mobileAr: null, httpsLink: null),
      );
      expect(
        (
          wrongDomain: validateDonationMethodValue(DonationMethodTypes.instapay, 'church@gmail.com'),
          emptyHandle: validateDonationMethodValue(DonationMethodTypes.instapay, '@instapay'),
          plainText: validateDonationMethodValue(DonationMethodTypes.instapay, 'church-account'),
        ),
        (
          wrongDomain: 'donationMethodInvalidInstapay',
          emptyHandle: 'donationMethodInvalidInstapay',
          plainText: 'donationMethodInvalidInstapay',
        ),
      );
    });

    test('rejects http://, http:, malformed https:, and javascript: URLs across method types', () {
      expect(
        (
          instapayHttp: validateDonationMethodValue(DonationMethodTypes.instapay, 'http://ipn.eg/S/church'),
          bankHttpNoSlashes: validateDonationMethodValue(DonationMethodTypes.bank, 'http:example.org/pay'),
          otherHttpNoSlashes: validateDonationMethodValue(DonationMethodTypes.other, 'http:example.org/pay'),
          bankHttpsMalformed: validateDonationMethodValue(DonationMethodTypes.bank, 'https:example.org/pay'),
          otherHttpsMalformed: validateDonationMethodValue(DonationMethodTypes.other, 'https:example.org/pay'),
          otherJs: validateDonationMethodValue(DonationMethodTypes.other, 'javascript:alert(1)'),
          cashHttp: validateDonationMethodValue('cash', 'HTTP://evil.example/pay'),
          otherHttps: validateDonationMethodValue(DonationMethodTypes.other, 'https://example.org/donate'),
          otherText: validateDonationMethodValue(DonationMethodTypes.other, 'مكتب الكنيسة: الدور ٢'),
        ),
        (
          instapayHttp: 'donationMethodUnsafeUrl',
          bankHttpNoSlashes: 'donationMethodUnsafeUrl',
          otherHttpNoSlashes: 'donationMethodUnsafeUrl',
          bankHttpsMalformed: 'donationMethodUnsafeUrl',
          otherHttpsMalformed: 'donationMethodUnsafeUrl',
          otherJs: 'donationMethodUnsafeUrl',
          cashHttp: 'donationMethodUnsafeUrl',
          otherHttps: null,
          otherText: null,
        ),
      );
    });

    test('validateDonationMethodIssues returns exact row index, field, and error code', () {
      final issues = validateDonationMethodIssues([
        const DonationMethod(type: DonationMethodTypes.vodafoneCash, value: '٠١٠٠١٢٣٤٥٦٧').encode(),
        const DonationMethod(
          type: DonationMethodTypes.bank,
          value: '123456',
          iban: 'EG390019000500000000263180002',
        ).encode(),
        const DonationMethod(type: DonationMethodTypes.wallet, value: '0223456789').encode(),
      ]);
      expect(issues, [
        (rowIndex: 1, field: 'iban', code: 'donationMethodInvalidIban'),
        (rowIndex: 2, field: 'value', code: 'donationMethodInvalidMobile'),
      ]);
    });
  });

  group('isHttpsPaymentUrl & formatDonationShareSummary', () {
    test('isHttpsPaymentUrl accepts https URLs and rejects http, javascript, data, and plain handles', () {
      final valid = [
        'https://ipn.eg/S/church/instapay/abc123',
        '  HTTPS://pay.example.org/donate?cat=1  ',
      ];
      final invalid = [
        '',
        '   ',
        'http://ipn.eg/S/church',
        'javascript:alert(1)',
        'data:text/html,<script>alert(1)</script>',
        'tel:+201000000000',
        'mailto:giving@example.org',
        'ipn.eg/S/church',
        '//ipn.eg/S/church',
        'https://',
        'https:///only-path',
        'https://ipn.eg/pay extra',
        'church@instapay',
        '1010001000012345',
      ];
      expect(valid.every(isHttpsPaymentUrl), isTrue);
      expect(invalid.any(isHttpsPaymentUrl), isFalse);
    });

    test('formatDonationShareSummary formats Arabic RTL and English LTR with BiDi isolation', () {
      const cat = DonationCategory(
        id: 'building',
        titleAr: 'بناء الكنيسة',
        titleEn: 'Church Building',
        descAr: 'دعم أعمال البناء',
        descEn: 'Support construction',
        warningAr: 'تأكد من اسم الحساب قبل التحويل',
        warningEn: 'Verify account name before transfer',
        methods: [
          DonationMethod(
            type: DonationMethodTypes.bank,
            labelAr: 'بنك مصر',
            labelEn: 'Banque Misr',
            value: '1010001000012345',
            iban: 'EG380019000500000000263180002',
            notesAr: 'فرع العصافرة',
            notesEn: 'Al-Asafra Branch',
          ),
          DonationMethod(
            type: DonationMethodTypes.instapay,
            value: 'https://ipn.eg/S/church/instapay/abc',
          ),
        ],
      );

      final ar = formatDonationShareSummary(
        cat,
        english: false,
        pageUrl: 'https://maximos-domadios-church.web.app/donations?cat=building',
      );
      final en = formatDonationShareSummary(
        cat,
        english: true,
        pageUrl: 'https://maximos-domadios-church.web.app/donations?cat=building&lang=en',
      );

      expect(
        ar,
        'بناء الكنيسة\n'
        'دعم أعمال البناء\n'
        'تأكد من اسم الحساب قبل التحويل\n\n'
        '• بنك مصر: \u20661010001000012345\u2069\n'
        'IBAN: \u2066EG380019000500000000263180002\u2069\n'
        'فرع العصافرة\n\n'
        '• إنستاباي: \u2066https://ipn.eg/S/church/instapay/abc\u2069\n\n'
        '\u2066https://maximos-domadios-church.web.app/donations?cat=building\u2069',
      );
      expect(
        en,
        'Church Building\n'
        'Support construction\n'
        'Verify account name before transfer\n\n'
        '• Banque Misr: \u20661010001000012345\u2069\n'
        'IBAN: \u2066EG380019000500000000263180002\u2069\n'
        'Al-Asafra Branch\n\n'
        '• InstaPay: \u2066https://ipn.eg/S/church/instapay/abc\u2069\n\n'
        '\u2066https://maximos-domadios-church.web.app/donations?cat=building&lang=en\u2069',
      );
    });

    test('formatDonationShareSummary omits empty optional fields and falls back to Arabic title in EN', () {
      const cat = DonationCategory(
        id: 'general',
        titleAr: 'تبرعات عامة',
        methods: [
          DonationMethod(
            type: DonationMethodTypes.vodafoneCash,
            value: '01000000000',
          ),
        ],
      );
      final summary = formatDonationShareSummary(cat, english: true);
      expect(
        summary,
        'تبرعات عامة\n\n'
        '• Vodafone Cash: \u206601000000000\u2069',
      );
      expect(summary.contains('IBAN'), isFalse);
    });
  });

  group('formatDonationDisplayValue & donationRawCopyValue', () {
    test('formats Egyptian mobile numbers as 4-3-4 and copies raw unspaced Latin digits', () {
      expect(
        (
          latin: formatDonationDisplayValue('01001234567'),
          arabicIndic: formatDonationDisplayValue('٠١٢٢٣٤٥٦٧٨٩'),
          withPrefix: formatDonationDisplayValue('+20 112-345-6789'),
          rawLatin: donationRawCopyValue('0100 123 4567'),
          rawArabic: donationRawCopyValue('٠١٠٠ ١٢٣ ٤٥٦٧'),
        ),
        (
          latin: '0100 123 4567',
          arabicIndic: '0122 345 6789',
          withPrefix: '0112 345 6789',
          rawLatin: '01001234567',
          rawArabic: '01001234567',
        ),
      );
    });

    test('formats IBANs and long numeric accounts in groups of 4 while copying raw without spaces', () {
      expect(
        (
          iban: formatDonationDisplayValue('EG380019000500000000263180002', isIban: true),
          ibanAr: formatDonationDisplayValue('eg٣٨٠٠١٩٠٠٠٥٠٠٠٠٠٠٠٠٢٦٣١٨٠٠٠٢', isIban: true),
          account: formatDonationDisplayValue('1010001000012345'),
          accountAr: formatDonationDisplayValue('١٠١٠٠٠١٠٠٠٠١٢٣٤٥'),
          rawIban: donationRawCopyValue('EG38 0019 0005 0000 0000 2631 8000 2', isIban: true),
          rawAccount: donationRawCopyValue('1010 0010 0001 2345'),
        ),
        (
          iban: 'EG38 0019 0005 0000 0000 2631 8000 2',
          ibanAr: 'EG38 0019 0005 0000 0000 2631 8000 2',
          account: '1010 0010 0001 2345',
          accountAr: '1010 0010 0001 2345',
          rawIban: 'EG380019000500000000263180002',
          rawAccount: '1010001000012345',
        ),
      );
    });

    test('preserves https URLs, InstaPay handles, and short numbers verbatim', () {
      expect(
        (
          url: formatDonationDisplayValue('  https://ipn.eg/S/church/instapay/abc  '),
          handle: formatDonationDisplayValue('st.maximos@instapay'),
          shortNum: formatDonationDisplayValue('111111'),
          rawUrl: donationRawCopyValue('  https://ipn.eg/S/church/instapay/abc  '),
          rawHandle: donationRawCopyValue('st.maximos@instapay'),
          empty: formatDonationDisplayValue('   '),
        ),
        (
          url: 'https://ipn.eg/S/church/instapay/abc',
          handle: 'st.maximos@instapay',
          shortNum: '111111',
          rawUrl: 'https://ipn.eg/S/church/instapay/abc',
          rawHandle: 'st.maximos@instapay',
          empty: '',
        ),
      );
    });
  });

  group('Starter templates & wiring invariants', () {
    test('donationCategoryTemplates returns 1 unified church giving starter with empty fields and zero numbers', () {
      final templates = donationCategoryTemplates();
      expect(templates, hasLength(1));
      final tmpl = templates.single;
      final serialized = jsonEncode(tmpl);
      expect(
        (
          titleAr: tmpl['titleAr'],
          titleEn: tmpl['titleEn'],
          descAr: tmpl['descAr'],
          descEn: tmpl['descEn'],
          warningAr: tmpl['warningAr'],
          warningEn: tmpl['warningEn'],
          methodsCount: (tmpl['methods'] as List).length,
          visible: tmpl['visible'],
          order: tmpl['order'],
          hasLongDigits: RegExp(r'\d{4,}').hasMatch(serialized),
        ),
        (
          titleAr: 'التبرعات والعشور',
          titleEn: 'Donations & Tithes',
          descAr: '',
          descEn: '',
          warningAr: '',
          warningEn: '',
          methodsCount: 0,
          visible: true,
          order: 0,
          hasLongDigits: false,
        ),
      );
    });

    test('donationMethodCountKey maps 0, 1, 2, 3-10, and 11+ to Arabic pluralization buckets', () {
      expect(
        {
          for (final n in [-1, 0, 1, 2, 3, 5, 10, 11, 12, 25]) n: donationMethodCountKey(n),
        },
        {
          -1: 'donationsMethodsCountZero',
          0: 'donationsMethodsCountZero',
          1: 'donationsMethodsCountOne',
          2: 'donationsMethodsCountTwo',
          3: 'donationsMethodsCountFew',
          5: 'donationsMethodsCountFew',
          10: 'donationsMethodsCountFew',
          11: 'donationsMethodsCountMany',
          12: 'donationsMethodsCountMany',
          25: 'donationsMethodsCountMany',
        },
      );
    });

    test('seed.json has zero seeded donation entries', () {
      final raw = File('assets/seed/seed.json').readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded.containsKey('donations'), isFalse);
    });

    test('ownerMediaContentCollections contains donations and withPresenceKeys stamps visible + deletedAt', () {
      expect(ownerMediaContentCollections, contains('donations'));
      expect(mediaContentCollections, isNot(contains('donations')));
      final stamped = withPresenceKeys('donations', {'titleAr': 'تبرعات'});
      expect(stamped['visible'], isTrue);
      expect(stamped['deletedAt'], isNull);
    });

    test('validateDocument surfaces donation method validation errors', () {
      const def = CollectionDef('donations', 'التبرعات', 'Donations', [], ['titleAr']);
      expect(validateDocument(def, {'methods': List.filled(13, 'bank\u001f\u001f\u001f1\u001f\u001f\u001f')}), isNotNull);
      expect(
        validateDocument(def, {'methods': ['bank\u001f\u001f\u001f123\u001f\u001f\u001f']}),
        isNull,
      );
    });
  });

  group('Repository & donationsProvider', () {
    test('SeedRepository.watchCustomCollection(donations) emits empty list and publicCollectionLimits[donations] == 50', () async {
      final repo = SeedRepository(SeedData(const {}));
      expect(await repo.watchCustomCollection('donations', DonationCategory.fromMap).first, isEmpty);
      expect(publicCollectionLimits['donations'], 50);
    });

    test('donationsProvider filters hidden categories and sorts by order', () async {
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(_FakeDonationsRepo([
            DonationCategory.fromMap('b', {'titleAr': 'ثاني', 'order': 2, 'visible': true}),
            DonationCategory.fromMap('hid', {'titleAr': 'مخفي', 'order': 0, 'visible': false}),
            DonationCategory.fromMap('a', {'titleAr': 'أول', 'order': 1, 'visible': true}),
          ])),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(donationsProvider, (_, _) {});
      addTearDown(sub.close);
      final list = await container.read(donationsProvider.future);
      expect(list.map((e) => e.id).toList(), ['a', 'b']);
    });

    test('/donations routeEnabled follows Sections.customPages', () {
      expect(
        const FeatureSettings(sections: {Sections.customPages: true}).routeEnabled('/donations'),
        isTrue,
      );
      expect(
        const FeatureSettings(sections: {Sections.customPages: false}).routeEnabled('/donations'),
        isFalse,
      );
    });
  });
}

class _FakeDonationsRepo extends SeedRepository {
  final List<DonationCategory> _items;
  _FakeDonationsRepo(this._items) : super(SeedData(const {}));

  @override
  Stream<List<T>> watchCustomCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap,
  ) =>
      collection == 'donations'
          ? Stream.value(_items as List<T>)
          : super.watchCustomCollection(collection, fromMap);
}
