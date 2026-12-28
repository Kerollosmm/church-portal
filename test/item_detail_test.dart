import 'dart:convert';
import 'dart:io';

import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/sitemap.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:flutter_test/flutter_test.dart';

FeatureSettings _allOn() => FeatureSettings();

void main() {
  group('PR 7.4: facilityHasDetailContent & detail gating', () {
    test('live-style placeholder and empty facilities have no detail page', () {
      final nursery = Facility.fromMap('nursery', {
        'type': 'nursery',
        'nameAr': 'حضانة الكنيسة',
        'nameEn': 'Church nursery',
        'descAr': 'حضانة للأطفال — التفاصيل في انتظار تأكيد الكنيسة.',
        'descEn': 'Pending church confirmation.',
        'hoursAr': 'المواعيد في انتظار تأكيد الكنيسة.',
        'hoursEn': 'Awaiting church confirmation',
      });
      final blank = Facility.fromMap('employment', {'type': 'employment', 'nameAr': 'مكتب توظيف'});

      expect(nursery.descAr, isEmpty);
      expect(nursery.descEn, isEmpty);
      expect(nursery.hoursAr, isEmpty);
      expect(nursery.hoursEn, isEmpty);

      for (final f in [nursery, blank]) {
        expect(facilityHasDetailContent(f), isFalse, reason: f.id);
        expect(detailItemOpens(f, _allOn()), isFalse, reason: f.id);
        expect(
          detailStateFor(
            f.details,
            features: _allOn(),
            visible: f.visible,
            hasContent: facilityHasDetailContent(f),
          ),
          DetailState.unavailable,
          reason: f.id,
        );
        expect(
          cardDetailPath(DetailKind.facility, f.id, f.details, hasContent: facilityHasDetailContent(f)),
          isNull,
          reason: f.id,
        );
      }

      final xml = sitemapXml(sitemapPaths(SitemapContent(features: _allOn(), facilities: [nursery, blank])));
      expect(xml, isNot(contains('/public-services/nursery')));
      expect(xml, isNot(contains('/public-services/employment')));
    });

    test('any real qualifying field keeps the facility detail page active', () {
      final cases = <String, Map<String, dynamic>>{
        'desc-ar': {'descAr': 'خدمة رعاية يومية'},
        'desc-en': {'descEn': 'Daily child care'},
        'hours-ar': {'hoursAr': 'يوميًا ٩ ص – ٣ م'},
        'hours-en': {'hoursEn': 'Daily 9 am - 3 pm'},
        'phone': {'phone': '01200000001'},
        'image': {
          'image': {'url': 'https://example.org/fac.webp', 'source': 'url'}
        },
        'details-ar': {'detailsAr': 'تفاصيل إضافية كاملة'},
        'details-en': {'detailsEn': 'Full details'},
        'extra-fields': {
          'extraFields': [
            {'titleAr': 'السن', 'valueAr': '٣–٥ سنوات'}
          ]
        },
        'gallery': {
          'gallery': [
            {'url': 'https://example.org/g1.webp', 'source': 'url'}
          ]
        },
        'whatsapp': {'whatsapp': '01200000002'},
        'whatsapp-url': {'whatsappUrl': 'https://chat.whatsapp.com/abc'},
        'facebook': {'facebookUrl': 'https://facebook.com/church'},
        'youtube': {'youtubeUrl': 'https://youtube.com/@church'},
        'instagram': {'instagramUrl': 'https://instagram.com/church'},
        'external': {'externalUrl': 'https://example.org/register'},
        'contact-note-ar': {'contactNoteAr': 'التسجيل بمكتب الخدمة'},
        'contact-note-en': {'contactNoteEn': 'Register at office'},
      };

      for (final e in cases.entries) {
        final f = Facility.fromMap(e.key, {'nameAr': e.key, ...e.value});
        expect(facilityHasDetailContent(f), isTrue, reason: e.key);
        expect(detailItemOpens(f, _allOn()), isTrue, reason: e.key);
        expect(
          cardDetailPath(DetailKind.facility, f.id, f.details, hasContent: facilityHasDetailContent(f)),
          '/public-services/${e.key}',
          reason: e.key,
        );
        final paths = sitemapPaths(SitemapContent(features: _allOn(), facilities: [f]));
        expect(paths, contains('/public-services/${e.key}'), reason: e.key);
      }
    });

    test('explicit detailsEnabled: false or visible: false still disables even when content exists', () {
      final disabled = Facility.fromMap('lib', {'nameAr': 'مكتبة', 'descAr': 'كتب ومراجع', 'detailsEnabled': false});
      final hidden = Facility.fromMap('lib2', {'nameAr': 'مكتبة', 'descAr': 'كتب ومراجع', 'visible': false});

      expect(facilityHasDetailContent(disabled), isTrue);
      expect(detailItemOpens(disabled, _allOn()), isFalse);
      expect(
        cardDetailPath(DetailKind.facility, disabled.id, disabled.details, hasContent: facilityHasDetailContent(disabled)),
        isNull,
      );
      expect(detailItemOpens(hidden, _allOn()), isFalse);
    });
  });

  group('ADR-190: itemHasDetailOnlyContent across all 6 directory collections', () {
    test('all 44 bundled seed.json directory items have no detail-only content', () {
      final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
      final items = <Object>[
        for (final e in (raw['meetings'] as Map<String, dynamic>).entries)
          Meeting.fromMap(e.key, Map<String, dynamic>.from(e.value as Map)),
        for (final e in (raw['activities'] as Map<String, dynamic>).entries)
          Activity.fromMap(e.key, Map<String, dynamic>.from(e.value as Map)),
        for (final e in (raw['facilities'] as Map<String, dynamic>).entries)
          Facility.fromMap(e.key, Map<String, dynamic>.from(e.value as Map)),
        for (final e in (raw['priests'] as Map<String, dynamic>).entries)
          Priest.fromMap(e.key, Map<String, dynamic>.from(e.value as Map)),
        for (final e in (raw['saints'] as Map<String, dynamic>).entries)
          Saint.fromMap(e.key, Map<String, dynamic>.from(e.value as Map)),
        for (final e in (raw['milestones'] as Map<String, dynamic>).entries)
          Milestone.fromMap(e.key, Map<String, dynamic>.from(e.value as Map)),
      ];
      expect(items, hasLength(44));
      for (final item in items) {
        expect(itemHasDetailOnlyContent(item), isFalse, reason: '${item.runtimeType}/${detailItemId(item)}');
      }
    });

    test('card-visible fields alone do not enable detail links, while detail-only fields do', () {
      final commonDetailOnly = <String, Map<String, dynamic>>{
        'detailsAr': {'detailsAr': 'تفاصيل إضافية'},
        'detailsEn': {'detailsEn': 'Extra details'},
        'extraFields': {
          'extraFields': [
            {'titleAr': 'المسؤول', 'valueAr': 'أ. مينا'},
          ],
        },
        'gallery': {
          'gallery': [
            {'url': 'https://example.org/g1.webp', 'source': 'url'},
          ],
        },
        'contactNoteAr': {'contactNoteAr': 'التسجيل بعد القداس'},
        'contactNoteEn': {'contactNoteEn': 'Register after liturgy'},
        'youtubeUrl': {'youtubeUrl': 'https://youtube.com/@church'},
        'instagramUrl': {'instagramUrl': 'https://instagram.com/church'},
      };

      // Card-only baseline for each collection (fields already shown on list cards).
      final baselines = <String, Object Function(Map<String, dynamic>)>{
        'meeting': (extra) => Meeting.fromMap('m1', {
              'stage': 'youth',
              'nameAr': 'اجتماع',
              'weekday': 5,
              'start': '19:00',
              'facebookUrl': 'https://facebook.com/m',
              'whatsappUrl': 'https://chat.whatsapp.com/m',
              ...extra,
            }),
        'activity': (extra) => Activity.fromMap('a1', {
              'category': 'choir',
              'titleAr': 'نشاط',
              'descAr': 'وصف',
              'contactPhone': '01200000001',
              'link': 'https://facebook.com/a',
              ...extra,
            }),
        'facility': (extra) => Facility.fromMap('f1', {
              'type': 'service',
              'nameAr': 'خدمة',
              'descAr': 'وصف',
              'hoursAr': 'يوميًا',
              'phone': '01200000001',
              'whatsapp': '01200000002',
              'image': {'url': 'https://example.org/f.webp', 'source': 'url'},
              ...extra,
            }),
        'priest': (extra) => Priest.fromMap('p1', {
              'name': 'أبونا',
              'bioAr': 'نبذة',
              'ordinationDate': '2010-01-01',
              ...extra,
            }),
        'saint': (extra) => Saint.fromMap('s1', {
              'nameAr': 'القديس',
              'bioAr': 'سيرة طويلة',
              'feastCopticAr': '١ توت',
              ...extra,
            }),
        'milestone': (extra) => Milestone.fromMap('ms1', {
              'titleAr': 'محطة',
              'descAr': 'وصف المحطة',
              'year': 1980,
              ...extra,
            }),
      };

      for (final entry in baselines.entries) {
        expect(itemHasDetailOnlyContent(entry.value(const {})), isFalse, reason: '${entry.key} baseline');
        for (final field in commonDetailOnly.entries) {
          expect(itemHasDetailOnlyContent(entry.value(field.value)), isTrue,
              reason: '${entry.key} with ${field.key}');
        }
      }

      // Collection-specific non-card contact/link fields:
      expect(itemHasDetailOnlyContent(baselines['meeting']!({'contactPhone': '01200000001'})), isTrue);
      expect(itemHasDetailOnlyContent(baselines['meeting']!({'whatsapp': '01200000001'})), isTrue);
      expect(itemHasDetailOnlyContent(baselines['meeting']!({'externalUrl': 'https://example.org'})), isTrue);

      expect(itemHasDetailOnlyContent(baselines['activity']!({'whatsapp': '01200000002'})), isTrue);
      expect(itemHasDetailOnlyContent(baselines['activity']!({'whatsappUrl': 'https://chat.whatsapp.com/a'})), isTrue);
      expect(itemHasDetailOnlyContent(baselines['activity']!({'facebookUrl': 'https://facebook.com/a2'})), isTrue);

      expect(itemHasDetailOnlyContent(baselines['facility']!({'whatsappUrl': 'https://chat.whatsapp.com/f'})), isTrue);
      expect(itemHasDetailOnlyContent(baselines['facility']!({'facebookUrl': 'https://facebook.com/f'})), isTrue);
      expect(itemHasDetailOnlyContent(baselines['facility']!({'externalUrl': 'https://example.org/f'})), isTrue);

      for (final key in ['priest', 'saint', 'milestone']) {
        expect(itemHasDetailOnlyContent(baselines[key]!({'contactPhone': '01200000001'})), isTrue, reason: key);
        expect(itemHasDetailOnlyContent(baselines[key]!({'whatsapp': '01200000001'})), isTrue, reason: key);
        expect(itemHasDetailOnlyContent(baselines[key]!({'whatsappUrl': 'https://chat.whatsapp.com/x'})), isTrue, reason: key);
        expect(itemHasDetailOnlyContent(baselines[key]!({'facebookUrl': 'https://facebook.com/x'})), isTrue, reason: key);
        expect(itemHasDetailOnlyContent(baselines[key]!({'externalUrl': 'https://example.org/x'})), isTrue, reason: key);
      }

      // Explicit detailsEnabled: false still hides the card detail path even with detail-only content.
      final disabledMeeting = baselines['meeting']!({'detailsAr': 'تفاصيل', 'detailsEnabled': false}) as Meeting;
      expect(itemHasDetailOnlyContent(disabledMeeting), isTrue);
      expect(
        cardDetailPath(
          DetailKind.meeting,
          disabledMeeting.id,
          disabledMeeting.details,
          hasContent: itemHasDetailOnlyContent(disabledMeeting),
        ),
        isNull,
      );
      expect(itemHasDetailOnlyContent('not-an-item'), isFalse);
    });

    test('itemDetailsHasDetailOnlyContent matches Priest/Saint/Milestone detail fields without model switch', () {
      expect(itemDetailsHasDetailOnlyContent(ItemDetails.none), isFalse);
      expect(itemDetailsHasDetailOnlyContent(const ItemDetails(detailsAr: '   ', contactPhone: '  ')), isFalse);
      expect(itemDetailsHasDetailOnlyContent(const ItemDetails(detailsAr: 'تفاصيل')), isTrue);
      expect(itemDetailsHasDetailOnlyContent(const ItemDetails(contactPhone: '0123')), isTrue);
      expect(itemDetailsHasDetailOnlyContent(const ItemDetails(whatsapp: '0123')), isTrue);
      expect(itemDetailsHasDetailOnlyContent(const ItemDetails(whatsappUrl: 'https://wa.me/20123')), isTrue);
      expect(itemDetailsHasDetailOnlyContent(const ItemDetails(facebookUrl: 'https://fb.com/x')), isTrue);
      expect(itemDetailsHasDetailOnlyContent(const ItemDetails(externalUrl: 'https://example.org')), isTrue);
    });
  });
}
