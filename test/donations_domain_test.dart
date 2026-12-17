import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/admin_repository.dart' show withPresenceKeys;
import 'package:church_portal/data/content_repository.dart' show SeedRepository, publicCollectionLimits;
import 'package:church_portal/data/seed_data.dart' show SeedData;
import 'package:church_portal/domain/donations.dart';
import 'package:church_portal/domain/media.dart'
    show MediaImage, MediaSource, mediaContentCollections, ownerMediaContentCollections;
import 'package:church_portal/state/providers.dart' show donationsProvider, repositoryProvider;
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
        expect(decoded!.type, type);
        expect(decoded.labelAr, 'تسمية $type');
        expect(decoded.labelEn, 'Label $type');
        expect(decoded.value, 'VAL-$type-123');
        expect(decoded.iban, method.iban);
        expect(decoded.notesAr, 'ملاحظة بالعربي');
        expect(decoded.notesEn, 'English note');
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
      expect(decoded!.labelAr, 'إنستاباي');
      expect(decoded.labelEn, 'InstaPay');
      expect(decoded.value, 'church@instapay');
      expect(decoded.iban, 'EG123');
      expect(decoded.notesAr, 'نصمهم');
      expect(decoded.notesEn, 'note1');
    });

    test('rejects unknown type or blank value in fromStored and fromMap', () {
      expect(DonationMethod.fromStored('crypto\u001f\u001f\u001f0x123\u001f\u001f\u001f'), isNull);
      expect(DonationMethod.fromStored('bank\u001f\u001f\u001f   \u001f\u001f\u001f'), isNull);
      expect(DonationMethod.fromStored('bank\u001fonly-two-parts'), isNull);
      expect(DonationMethod.fromStored(123), isNull);
      expect(DonationMethod.fromMap({'type': 'unknown', 'value': '123'}), isNull);
      expect(DonationMethod.fromMap({'type': 'bank', 'value': '  '}), isNull);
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
      expect(cat.id, 'cat-1');
      expect(cat.titleAr, 'بناء الكنيسة');
      expect(cat.titleEn, 'Church Building');
      expect(cat.descAr, 'وصف بالعربي');
      expect(cat.descEn, 'English desc');
      expect(cat.warningAr, 'تحذير مهم');
      expect(cat.warningEn, 'Important warning');
      expect(cat.image, isA<MediaImage>());
      expect(cat.image!.source, MediaSource.url);
      expect(cat.methods, hasLength(1));
      expect(cat.methods.first.value, '123456');
      expect(cat.visible, isTrue);
      expect(cat.order, 3);
      expect(cat.isUsable, isTrue);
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
        iban: 'E' * donationMethodIbanMax,
        notesAr: 'ن' * donationMethodNotesMax,
        notesEn: 'n' * donationMethodNotesMax,
      ).encode();
      final list = List.filled(donationMaxMethods, maxMethod);
      expect(validateDonationMethods(list), isNull);
    });

    test('rejects >12 methods, >4000 chars, unknown type, blank value, and over-limit fields', () {
      final valid = const DonationMethod(type: DonationMethodTypes.wallet, value: '01000000000').encode();
      expect(validateDonationMethods(List.filled(13, valid)), isNotNull);
      expect(validateDonationMethods(['a' * (donationMethodEncodedMax + 1)]), isNotNull);
      expect(validateDonationMethods(['crypto\u001f\u001f\u001f123\u001f\u001f\u001f']), isNotNull);
      expect(validateDonationMethods(['bank\u001f\u001f\u001f   \u001f\u001f\u001f']), isNotNull);
      expect(
        validateDonationMethods([
          DonationMethod(type: DonationMethodTypes.bank, value: '1' * (donationMethodValueMax + 1)).encode(),
        ]),
        isNotNull,
      );
      expect(
        validateDonationMethods([
          DonationMethod(
            type: DonationMethodTypes.bank,
            value: '123',
            iban: 'E' * (donationMethodIbanMax + 1),
          ).encode(),
        ]),
        isNotNull,
      );
      expect(
        validateDonationMethods([
          DonationMethod(
            type: DonationMethodTypes.bank,
            labelAr: 'أ' * (donationMethodLabelMax + 1),
            value: '123',
          ).encode(),
        ]),
        isNotNull,
      );
      expect(
        validateDonationMethods([
          DonationMethod(
            type: DonationMethodTypes.bank,
            value: '123',
            notesAr: 'ن' * (donationMethodNotesMax + 1),
          ).encode(),
        ]),
        isNotNull,
      );
    });
  });

  group('Starter templates & wiring invariants', () {
    test('donationCategoryTemplates returns 3 exact Arabic titles with empty methods and zero numbers', () {
      final templates = donationCategoryTemplates();
      expect(templates, hasLength(3));
      expect(
        templates.map((t) => t['titleAr']).toList(),
        ['تبرعات عامة للكنيسة', 'بناء الكنيسة', 'خدمة إخوة الرب'],
      );
      for (final t in templates) {
        expect(t['methods'], isEmpty);
        final serialized = jsonEncode(t);
        expect(RegExp(r'\d{4,}').hasMatch(serialized), isFalse);
      }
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
    test('SeedRepository.donations() emits empty list and publicCollectionLimits[donations] == 50', () async {
      final repo = SeedRepository(SeedData(const {}));
      expect(await repo.donations().first, isEmpty);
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
  });
}

class _FakeDonationsRepo extends SeedRepository {
  final List<DonationCategory> _items;
  _FakeDonationsRepo(this._items) : super(SeedData(const {}));

  @override
  Stream<List<DonationCategory>> donations() => Stream.value(_items);
}
