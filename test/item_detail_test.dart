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
}
