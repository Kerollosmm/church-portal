import 'package:church_portal/domain/admin_freshness.dart';
import 'package:church_portal/domain/admin_whatsapp.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('appendWhatsAppAttribution', () {
    test('resolves relative path against canonical origin and appends ?src=wa', () {
      expect(
        appendWhatsAppAttribution('/mass-schedule'),
        'https://maximos-domadios-church.web.app/mass-schedule?src=wa',
      );
    });

    test('preserves existing query parameters and fragments', () {
      expect(
        appendWhatsAppAttribution('/mass-schedule?lang=en#tonight'),
        'https://maximos-domadios-church.web.app/mass-schedule?lang=en&src=wa#tonight',
      );
      expect(
        appendWhatsAppAttribution('https://maximos-domadios-church.web.app/about?lang=en'),
        'https://maximos-domadios-church.web.app/about?lang=en&src=wa',
      );
    });

    test('returns empty string for empty input', () {
      expect(appendWhatsAppAttribution('   '), '');
    });
  });

  group('adminSectionShareUrl', () {
    test('returns null when target section is disabled', () {
      const offSchedule = FeatureSettings(sections: {Sections.schedule: false});
      expect(adminSectionShareUrl(offSchedule, const AdminShareItem(collection: 'liturgies')), isNull);

      const offAlerts = FeatureSettings(sections: {Sections.alerts: false});
      expect(adminSectionShareUrl(offAlerts, const AdminShareItem(collection: 'alerts')), isNull);

      const offMeetings = FeatureSettings(sections: {Sections.meetings: false});
      expect(
        adminSectionShareUrl(offMeetings, const AdminShareItem(collection: 'meetings', docId: 'm1')),
        isNull,
      );
      expect(
        adminSectionShareUrl(offSchedule, const AdminShareItem(collection: '/mass-schedule?lang=en#tonight')),
        isNull,
      );

      const offPriestsOnly = FeatureSettings(sections: {Sections.priests: false, Sections.history: true});
      expect(
        adminSectionShareUrl(offPriestsOnly, const AdminShareItem(collection: 'priests')),
        isNull,
      );
    });

    test('returns ?src=wa URL when section is enabled', () {
      const features = FeatureSettings();
      expect(
        adminSectionShareUrl(features, const AdminShareItem(collection: 'liturgies')),
        'https://maximos-domadios-church.web.app/mass-schedule?src=wa',
      );
      expect(
        adminSectionShareUrl(features, const AdminShareItem(collection: 'liturgies', arabic: false)),
        'https://maximos-domadios-church.web.app/mass-schedule?lang=en&src=wa',
      );
      expect(
        adminSectionShareUrl(features, const AdminShareItem(collection: 'alerts')),
        'https://maximos-domadios-church.web.app/?src=wa',
      );
    });

    test('uses valid alert link when its route is enabled, and falls back if disabled', () {
      const allOn = FeatureSettings();
      expect(
        adminSectionShareUrl(
          allOn,
          const AdminShareItem(collection: 'alerts', data: {'link': '/mass-schedule'}),
        ),
        'https://maximos-domadios-church.web.app/mass-schedule?src=wa',
      );

      const scheduleOff = FeatureSettings(sections: {Sections.schedule: false});
      expect(
        adminSectionShareUrl(
          scheduleOff,
          const AdminShareItem(collection: 'alerts', data: {'link': '/mass-schedule'}),
        ),
        'https://maximos-domadios-church.web.app/?src=wa',
      );
    });
  });

  group('formatAdminWhatsAppMessage', () {
    test('formats Arabic alert with title, body, and ?src=wa link', () {
      final msg = formatAdminWhatsAppMessage(
        const AdminShareItem(
          collection: 'alerts',
          data: {
            'titleAr': 'تنبيه مهم',
            'bodyAr': 'تغيير موعد القداس غداً',
            'link': '/mass-schedule',
          },
        ),
        features: const FeatureSettings(),
      );
      expect(msg, contains('تنبيه مهم'));
      expect(msg, contains('تغيير موعد القداس غداً'));
      expect(msg, contains('https://maximos-domadios-church.web.app/mass-schedule?src=wa'));
    });

    test('formats liturgy schedule item with day, time, venue, and ?src=wa link', () {
      final msg = formatAdminWhatsAppMessage(
        const AdminShareItem(
          collection: 'liturgies',
          data: {
            'nameAr': 'القداس الإلهي الأول',
            'weekday': 5,
            'start': '07:00',
            'end': '09:00',
            'placeAr': 'الكنيسة الكبرى',
          },
        ),
        features: const FeatureSettings(),
      );
      expect(msg, contains('القداس الإلهي الأول'));
      expect(msg, contains('الجمعة'));
      expect(msg, contains('الكنيسة الكبرى'));
      expect(msg, contains('https://maximos-domadios-church.web.app/mass-schedule?src=wa'));
    });

    test('converts Cairo-midnight UTC one-off liturgy date and reads priest name/bioAr and facility descAr', () {
      final oneOffLiturgy = formatAdminWhatsAppMessage(
        AdminShareItem(
          collection: 'liturgies',
          data: {
            'nameAr': 'قداس العيد',
            'date': CairoTime.at(2026, 12, 10).toUtc(),
            'start': '08:00',
            'end': '10:00',
          },
        ),
        features: const FeatureSettings(),
      );
      expect(oneOffLiturgy, contains('١٠ ديسمبر ٢٠٢٦'));

      final priestMsg = formatAdminWhatsAppMessage(
        const AdminShareItem(
          collection: 'priests',
          data: {'name': 'أبونا فلان', 'bioAr': 'كاهن الكنيسة'},
        ),
        features: const FeatureSettings(),
      );
      expect(priestMsg, contains('أبونا فلان'));
      expect(priestMsg, contains('كاهن الكنيسة'));

      final facilityMsg = formatAdminWhatsAppMessage(
        const AdminShareItem(
          collection: 'facilities',
          data: {'nameAr': 'دار الضيافة', 'descAr': 'مفتوحة يومياً'},
        ),
        features: const FeatureSettings(),
      );
      expect(facilityMsg, contains('دار الضيافة'));
      expect(facilityMsg, contains('مفتوحة يومياً'));
    });

    test('omits share link when section is disabled', () {
      final msg = formatAdminWhatsAppMessage(
        const AdminShareItem(
          collection: 'liturgies',
          data: {
            'nameAr': 'قداس الجمعة',
            'weekday': 5,
            'start': '07:00',
            'end': '09:00',
          },
        ),
        features: const FeatureSettings(sections: {Sections.schedule: false}),
      );
      expect(msg, contains('قداس الجمعة'));
      expect(msg, isNot(contains('src=wa')));
      expect(msg, isNot(contains('https://')));
    });

    test('formats ScheduledNotification with ?src=wa and respects disabled route', () {
      final row = ScheduledNotification(
        id: 'n1',
        atUtc: DateTime.utc(2026, 12, 10, 10),
        titleAr: 'نهضة السيدة العذراء',
        bodyAr: 'تبدأ اليوم الساعة ٦ مساءً',
        link: '/mass-schedule',
      );
      final enabledMsg = formatScheduledPushWhatsAppMessage(
        row,
        features: const FeatureSettings(),
      );
      expect(enabledMsg, contains('نهضة السيدة العذراء'));
      expect(enabledMsg, contains('تبدأ اليوم الساعة ٦ مساءً'));
      expect(enabledMsg, contains('https://maximos-domadios-church.web.app/mass-schedule?src=wa'));

      final disabledMsg = formatScheduledPushWhatsAppMessage(
        row,
        features: const FeatureSettings(sections: {Sections.schedule: false}),
      );
      expect(disabledMsg, contains('نهضة السيدة العذراء'));
      expect(disabledMsg, isNot(contains('https://')));
    });
  });

  group('adminFreshnessOf & sectionFreshnessOf', () {
    final nowCairo = CairoTime.at(2026, 12, 9, 12 * 60);

    test('null updatedAt is undated and never stale', () {
      expect(adminFreshnessOf(null, nowCairo: nowCairo), AdminFreshness.undated);
      expect(adminAgeDays(null, nowCairo: nowCairo), isNull);
    });

    test('<= 30 Cairo calendar days is fresh', () {
      final thirtyDaysAgo = CairoTime.at(2026, 11, 9, 8 * 60).toUtc();
      expect(adminAgeDays(thirtyDaysAgo, nowCairo: nowCairo), 30);
      expect(adminFreshnessOf(thirtyDaysAgo, nowCairo: nowCairo), AdminFreshness.fresh);
    });

    test('> 30 Cairo calendar days is stale', () {
      final thirtyOneDaysAgo = CairoTime.at(2026, 11, 8, 23 * 60).toUtc();
      expect(adminAgeDays(thirtyOneDaysAgo, nowCairo: nowCairo), 31);
      expect(adminFreshnessOf(thirtyOneDaysAgo, nowCairo: nowCairo), AdminFreshness.stale);
    });

    test('sectionFreshnessOf picks latest non-null date and treats all-null as undated', () {
      final undated = sectionFreshnessOf([null, null], nowCairo: nowCairo);
      expect(undated.latestUpdatedAt, isNull);
      expect(undated.freshness, AdminFreshness.undated);

      final dOld = CairoTime.at(2026, 10, 1, 10 * 60).toUtc();
      final dFresh = CairoTime.at(2026, 12, 1, 10 * 60).toUtc();
      final freshSec = sectionFreshnessOf([null, dOld, dFresh], nowCairo: nowCairo);
      expect(freshSec.latestUpdatedAt, dFresh);
      expect(freshSec.freshness, AdminFreshness.fresh);
      expect(freshSec.ageDays, 8);

      final staleSec = sectionFreshnessOf([null, dOld], nowCairo: nowCairo);
      expect(staleSec.latestUpdatedAt, dOld);
      expect(staleSec.freshness, AdminFreshness.stale);
    });
  });
}
