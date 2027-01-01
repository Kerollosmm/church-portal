import 'package:church_portal/domain/admin_freshness.dart';
import 'package:church_portal/domain/admin_whatsapp.dart';
import 'package:church_portal/domain/share.dart' as share;
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart' show BuiltInSections, PagePlacements;
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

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

      expect(
        adminSectionShareUrl(offSchedule, const AdminShareItem(collection: 'seasons')),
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
        adminSectionShareUrl(features, const AdminShareItem(collection: 'seasons')),
        'https://maximos-domadios-church.web.app/mass-schedule?src=wa',
      );
      expect(
        adminSectionShareUrl(features, const AdminShareItem(collection: 'seasons', arabic: false)),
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

    test('enforces isValidSlug and visible != false for pages and categories', () {
      const features = FeatureSettings();
      final invalidSlugs = ['', 'Upper', 'has space', 'عربي', 'a' * 61];
      for (final slug in invalidSlugs) {
        expect(
          adminSectionShareUrl(features, AdminShareItem(collection: 'pages', data: {'slug': slug, 'visible': true})),
          isNull,
          reason: 'Expected invalid page slug "$slug" to be rejected',
        );
        expect(
          adminSectionShareUrl(
            features,
            AdminShareItem(collection: 'categories', data: {'slug': slug, 'visible': true}),
          ),
          isNull,
          reason: 'Expected invalid category slug "$slug" to be rejected',
        );
      }

      expect(
        adminSectionShareUrl(
          features,
          const AdminShareItem(collection: 'pages', data: {'slug': 'easter-2026', 'visible': false}),
        ),
        isNull,
      );
      expect(
        adminSectionShareUrl(
          features,
          const AdminShareItem(collection: 'categories', data: {'slug': 'youth-group', 'visible': false}),
        ),
        isNull,
      );
      expect(
        adminSectionShareUrl(
          features,
          const AdminShareItem(collection: 'pages', data: {'slug': 'easter-2026', 'visible': true}),
        ),
        'https://maximos-domadios-church.web.app/page/easter-2026?src=wa',
      );
      expect(
        formatAdminWhatsAppMessage(
          const AdminShareItem(
            collection: 'pages',
            data: {'titleAr': 'صفحة غير صالحة', 'slug': 'Bad Slug', 'visible': true},
          ),
          features: features,
        ),
        allOf(contains('صفحة غير صالحة'), isNot(contains('https://'))),
      );
    });

    test('enforces inclusive startsAt/endsAt schedule window on pages when now is supplied', () {
      const features = FeatureSettings();
      final startsAt = CairoTime.at(2026, 12, 10, 8 * 60).toUtc();
      final endsAt = CairoTime.at(2026, 12, 20, 18 * 60).toUtc();
      final pageData = {'slug': 'nativity-vigil', 'visible': true, 'startsAt': startsAt, 'endsAt': endsAt};

      expect(
        adminSectionShareUrl(
          features,
          AdminShareItem(collection: 'pages', data: pageData, now: startsAt.subtract(const Duration(seconds: 1))),
        ),
        isNull,
      );
      expect(
        adminSectionShareUrl(
          features,
          AdminShareItem(collection: 'pages', data: pageData, now: endsAt.add(const Duration(seconds: 1))),
        ),
        isNull,
      );
      expect(
        adminSectionShareUrl(features, AdminShareItem(collection: 'pages', data: pageData, now: startsAt)),
        'https://maximos-domadios-church.web.app/page/nativity-vigil?src=wa',
      );
      expect(
        adminSectionShareUrl(features, AdminShareItem(collection: 'pages', data: pageData, now: endsAt)),
        'https://maximos-domadios-church.web.app/page/nativity-vigil?src=wa',
      );
      // Backward compatibility: omitting now does not reject scheduled pages.
      expect(
        adminSectionShareUrl(features, AdminShareItem(collection: 'pages', data: pageData)),
        'https://maximos-domadios-church.web.app/page/nativity-vigil?src=wa',
      );
    });

    test('enforces categoryHasContent on categories while keeping omitted state backward-compatible', () {
      const features = FeatureSettings();
      const catData = {'nameAr': 'اجتماعات الشباب', 'slug': 'youth-meetings', 'visible': true};

      expect(
        adminSectionShareUrl(
          features,
          const AdminShareItem(collection: 'categories', data: catData, categoryHasContent: false),
        ),
        isNull,
      );
      expect(
        formatAdminWhatsAppMessage(
          const AdminShareItem(collection: 'categories', data: catData, categoryHasContent: false),
          features: features,
        ),
        allOf(contains('اجتماعات الشباب'), isNot(contains('https://'))),
      );
      expect(
        adminSectionShareUrl(
          features,
          const AdminShareItem(collection: 'categories', data: catData, categoryHasContent: true),
        ),
        'https://maximos-domadios-church.web.app/section/youth-meetings?src=wa',
      );
      expect(
        adminSectionShareUrl(features, const AdminShareItem(collection: 'categories', data: catData)),
        'https://maximos-domadios-church.web.app/section/youth-meetings?src=wa',
      );
    });

    test('suppresses share URL for section-placed pages blocked by built-in section, season preset, or custom category',
        () {
      final presetStart = CairoTime.at(2026, 4, 5, 0).toUtc();
      final presetEnd = CairoTime.at(2026, 4, 12, 23 * 60).toUtc();
      final duringPreset = CairoTime.at(2026, 4, 7, 12 * 60).toUtc();
      final pausedMeetings = FeatureSettings(
        sections: const {Sections.meetings: true},
        seasonPreset: SeasonPreset(
          seasonId: 'hw-2026',
          seasonKey: 'holy_week',
          startsAt: presetStart,
          endsAt: presetEnd,
          options: const [PresetOption.hideMeetings],
          isStaged: true,
        ),
      );
      const meetingsPage = {
        'slug': 'youth-notes',
        'placement': PagePlacements.section,
        'categoryId': BuiltInSections.meetings,
        'visible': true,
      };
      const catPage = {
        'slug': 'retreat-info',
        'placement': PagePlacements.section,
        'categoryId': 'cat-retreat',
        'visible': true,
      };
      const navPage = {
        'slug': 'standalone-nav',
        'placement': PagePlacements.nav,
        'visible': true,
      };

      // Built-in section manually disabled
      expect(
        adminSectionShareUrl(
          const FeatureSettings(sections: {Sections.meetings: false}),
          const AdminShareItem(collection: 'pages', data: meetingsPage),
        ),
        isNull,
      );
      // Built-in Meetings paused by active staged season preset
      expect(
        adminSectionShareUrl(
          pausedMeetings,
          AdminShareItem(collection: 'pages', data: meetingsPage, now: duringPreset),
        ),
        isNull,
      );
      // Re-enabled outside preset window
      expect(
        adminSectionShareUrl(
          pausedMeetings,
          AdminShareItem(collection: 'pages', data: meetingsPage, now: presetEnd.add(const Duration(hours: 1))),
        ),
        'https://maximos-domadios-church.web.app/page/youth-notes?src=wa',
      );
      // Custom category hidden
      expect(
        adminSectionShareUrl(
          const FeatureSettings(),
          const AdminShareItem(collection: 'pages', data: catPage, parentCategoryVisible: false),
        ),
        isNull,
      );
      // Custom sections disabled
      expect(
        adminSectionShareUrl(
          const FeatureSettings(sections: {Sections.customSections: false}),
          const AdminShareItem(collection: 'pages', data: catPage, parentCategoryVisible: true),
        ),
        isNull,
      );
      // Custom category visible + customSections enabled
      expect(
        adminSectionShareUrl(
          const FeatureSettings(),
          const AdminShareItem(collection: 'pages', data: catPage, parentCategoryVisible: true),
        ),
        'https://maximos-domadios-church.web.app/page/retreat-info?src=wa',
      );
      // Standalone nav page unaffected even when customSections is off
      expect(
        adminSectionShareUrl(
          const FeatureSettings(sections: {Sections.customSections: false}),
          const AdminShareItem(collection: 'pages', data: navPage),
        ),
        'https://maximos-domadios-church.web.app/page/standalone-nav?src=wa',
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
      expect(oneOffLiturgy, contains('10 ديسمبر 2026'));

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

    test('includes localized speaker and topic metadata for liturgies and meetings with clean fallback', () {
      final liturgyAr = formatAdminWhatsAppMessage(
        const AdminShareItem(
          collection: 'liturgies',
          data: {
            'nameAr': 'عشية النهضة',
            'nameEn': 'Revival Vespers',
            'weekday': 3,
            'start': '18:30',
            'end': '21:00',
            'placeAr': 'الكنيسة الكبرى',
            'placeEn': 'Main Church',
            'speakerAr': 'القمص بولا',
            'speakerEn': 'Fr. Paula',
            'topicAr': 'قوة التوبة',
            'topicEn': 'Power of Repentance',
          },
        ),
        features: const FeatureSettings(),
      );
      expect(liturgyAr, contains('المتكلم: القمص بولا'));
      expect(liturgyAr, contains('الموضوع: قوة التوبة'));

      final liturgyEn = formatAdminWhatsAppMessage(
        const AdminShareItem(
          collection: 'liturgies',
          arabic: false,
          data: {
            'nameAr': 'عشية النهضة',
            'nameEn': 'Revival Vespers',
            'weekday': 3,
            'start': '18:30',
            'end': '21:00',
            'placeAr': 'الكنيسة الكبرى',
            'placeEn': 'Main Church',
            'speakerAr': 'القمص بولا',
            'speakerEn': 'Fr. Paula',
            'topicAr': 'قوة التوبة',
            'topicEn': 'Power of Repentance',
          },
        ),
        features: const FeatureSettings(),
      );
      expect(liturgyEn, contains('Speaker: Fr. Paula'));
      expect(liturgyEn, contains('Topic: Power of Repentance'));
      expect(liturgyEn, contains('/mass-schedule?lang=en&src=wa'));

      // Single-language fallback when only Arabic speaker/topic is populated
      final meetingEnFallback = formatAdminWhatsAppMessage(
        const AdminShareItem(
          collection: 'meetings',
          arabic: false,
          data: {
            'nameEn': 'Youth Meeting',
            'weekday': 5,
            'start': '19:00',
            'hallEn': 'Youth Hall',
            'speakerAr': 'أبونا يوحنا',
            'topicAr': 'حياة الصلاة',
          },
        ),
        features: const FeatureSettings(),
      );
      expect(meetingEnFallback, contains('Youth Meeting'));
      expect(meetingEnFallback, contains('Speaker: أبونا يوحنا'));
      expect(meetingEnFallback, contains('Topic: حياة الصلاة'));
    });

    test('formats seasons document with localized name, date range, speaker/topic, and ?src=wa link', () {
      final seasonAr = formatAdminWhatsAppMessage(
        AdminShareItem(
          collection: 'seasons',
          data: {
            'nameAr': 'نهضة السيدة العذراء',
            'nameEn': "St. Mary's Revival",
            'startsAt': CairoTime.at(2027, 8, 7).toUtc(),
            'endsAt': CairoTime.at(2027, 8, 21).toUtc(),
            'speakerAr': 'الأنبا إرميا',
            'topicAr': 'العذراء قدوة الطهارة',
          },
        ),
        features: const FeatureSettings(),
      );
      expect(seasonAr, contains('نهضة السيدة العذراء'));
      expect(seasonAr, contains('7 أغسطس 2027 – 20 أغسطس 2027'));
      expect(seasonAr, contains('المتكلم: الأنبا إرميا'));
      expect(seasonAr, contains('الموضوع: العذراء قدوة الطهارة'));
      expect(seasonAr, contains('https://maximos-domadios-church.web.app/mass-schedule?src=wa'));

      final seasonEnDisabled = formatAdminWhatsAppMessage(
        AdminShareItem(
          collection: 'seasons',
          arabic: false,
          data: {
            'nameAr': 'نهضة السيدة العذراء',
            'nameEn': "St. Mary's Revival",
            'startsAt': CairoTime.at(2027, 8, 7).toUtc(),
            'endsAt': CairoTime.at(2027, 8, 21).toUtc(),
          },
        ),
        features: const FeatureSettings(sections: {Sections.schedule: false}),
      );
      expect(seasonEnDisabled, contains("St. Mary's Revival"));
      expect(seasonEnDisabled, contains('7 Aug 2027 – 20 Aug 2027'));
      expect(seasonEnDisabled, isNot(contains('https://')));
    });

    test('resolves inclusive end date for midnight, single-day, April DST spring-forward, and non-midnight seasons', () {
      // Single-day midnight-to-midnight ending on April DST spring-forward Friday (2026-04-24 01:00 EEST) collapses to one date.
      final singleDstAr = formatAdminWhatsAppMessage(
        AdminShareItem(
          collection: 'seasons',
          data: {
            'nameAr': 'عيد البشارة',
            'nameEn': 'Annunciation',
            'startsAt': CairoTime.at(2026, 4, 23).toUtc(),
            'endsAt': DateTime.utc(2026, 4, 23, 22, 0),
          },
        ),
        features: const FeatureSettings(),
      );
      expect(singleDstAr, contains('23 أبريل 2026'));
      expect(singleDstAr, isNot(contains('24 أبريل 2026')));
      expect(singleDstAr, isNot(contains('–')));

      final multiDstEn = formatAdminWhatsAppMessage(
        AdminShareItem(
          collection: 'seasons',
          arabic: false,
          data: {
            'nameEn': 'Great Lent',
            'startsAt': CairoTime.at(2026, 4, 15).toUtc(),
            'endsAt': DateTime.utc(2026, 4, 23, 22, 0),
          },
        ),
        features: const FeatureSettings(),
      );
      expect(multiDstEn, contains('15 Apr 2026 – 23 Apr 2026'));

      // Non-midnight end times (01:01 EEST on spring-forward Friday and 23:59) keep their calendar date.
      final afterStartEn = formatAdminWhatsAppMessage(
        AdminShareItem(
          collection: 'seasons',
          arabic: false,
          data: {
            'nameEn': 'Great Lent',
            'startsAt': CairoTime.at(2026, 4, 15).toUtc(),
            'endsAt': CairoTime.at(2026, 4, 24, 61).toUtc(),
          },
        ),
        features: const FeatureSettings(),
      );
      expect(afterStartEn, contains('15 Apr 2026 – 24 Apr 2026'));
    });
  });

  group('formatSeasonProgramWhatsAppMessage & checkWhatsAppShareUri', () {
    final baseDay = CairoTime.at(2027, 8, 7);
    final drafts = [
      SeasonPrayerDraft(
        uid: 'd3',
        nameAr: 'صلاة اليوم الثالث',
        date: CairoTime.at(2027, 8, 9),
        start: '18:30',
        end: '21:00',
        placeAr: 'الكنيسة الكبرى',
        speakerAr: 'القمص مرقس',
        topicAr: 'الإيمان الحي',
        order: 30,
      ),
      SeasonPrayerDraft(
        uid: 'd1_late',
        nameAr: 'عشية اليوم الأول',
        date: baseDay,
        start: '18:30',
        end: '21:00',
        placeAr: 'الكنيسة الكبرى',
        speakerAr: 'القمص بولا',
        topicAr: 'قوة التوبة',
        order: 20,
      ),
      SeasonPrayerDraft(
        uid: 'd1_early',
        nameAr: 'قداس اليوم الأول',
        date: baseDay,
        start: '07:00',
        end: '09:30',
        placeAr: 'مذبح العذراء',
        order: 10,
      ),
      SeasonPrayerDraft(
        uid: 'd_hidden',
        nameAr: 'بروفة داخلية مخفية',
        date: baseDay,
        start: '15:00',
        visible: false,
        order: 15,
      ),
      SeasonPrayerDraft(
        uid: 'd10',
        nameAr: 'صلاة اليوم العاشر',
        date: CairoTime.at(2027, 8, 16),
        start: '18:30',
        order: 40,
      ),
    ];

    final header = SeasonWhatsAppHeader(
      nameAr: 'نهضة السيدة العذراء',
      nameEn: "St. Mary's Revival",
      startsAt: CairoTime.at(2027, 8, 7),
      endsAt: CairoTime.at(2027, 8, 21),
    );

    test('filters hidden entries, orders chronologically, and includes metadata and ?src=wa link', () {
      final msg = formatSeasonProgramWhatsAppMessage(
        header: header,
        items: drafts,
        features: const FeatureSettings(),
        now: baseDay,
      );
      expect(msg, contains('نهضة السيدة العذراء'));
      expect(msg, contains('7 أغسطس 2027 – 20 أغسطس 2027'));
      expect(msg, isNot(contains('بروفة داخلية مخفية')));
      expect(msg, contains('المتكلم: القمص بولا'));
      expect(msg, contains('الموضوع: قوة التوبة'));
      expect(msg, contains('الكنيسة الكبرى'));
      expect(msg, contains('https://maximos-domadios-church.web.app/mass-schedule?src=wa'));

      final idxEarly = msg.indexOf('قداس اليوم الأول');
      final idxLate = msg.indexOf('عشية اليوم الأول');
      final idxDay3 = msg.indexOf('صلاة اليوم الثالث');
      final idxDay10 = msg.indexOf('صلاة اليوم العاشر');
      expect(idxEarly, greaterThan(-1));
      expect(idxEarly, lessThan(idxLate));
      expect(idxLate, lessThan(idxDay3));
      expect(idxDay3, lessThan(idxDay10));
    });

    test('applies day-window filter (today / next 3 days) and omits link when schedule disabled', () {
      final todayOnly = formatSeasonProgramWhatsAppMessage(
        header: header,
        items: drafts,
        features: const FeatureSettings(),
        upcomingDays: 1,
        now: baseDay,
      );
      expect(todayOnly, contains('قداس اليوم الأول'));
      expect(todayOnly, contains('عشية اليوم الأول'));
      expect(todayOnly, isNot(contains('صلاة اليوم الثالث')));
      expect(todayOnly, isNot(contains('صلاة اليوم العاشر')));

      final next3En = formatSeasonProgramWhatsAppMessage(
        header: header,
        items: drafts,
        features: const FeatureSettings(sections: {Sections.schedule: false}),
        arabic: false,
        upcomingDays: 3,
        now: baseDay,
      );
      expect(next3En, contains("St. Mary's Revival"));
      expect(next3En, contains('صلاة اليوم الثالث'));
      expect(next3En, isNot(contains('صلاة اليوم العاشر')));
      expect(next3En, contains('Speaker: القمص بولا'));
      expect(next3En, isNot(contains('https://')));
    });

    test('formatSeasonProgramWhatsAppMessage collapses single-day midnight season and handles April DST end', () {
      final dstSingle = formatSeasonProgramWhatsAppMessage(
        header: SeasonWhatsAppHeader(
          nameAr: 'نهضة يوم واحد',
          nameEn: 'One-Day Vigil',
          startsAt: CairoTime.at(2026, 4, 23),
          endsAt: DateTime.utc(2026, 4, 23, 22, 0), // 2026-04-24 01:00 EEST
        ),
        items: const [],
        features: const FeatureSettings(),
        arabic: false,
        now: CairoTime.at(2026, 4, 23),
      );
      expect(dstSingle, contains('23 Apr 2026'));
      expect(dstSingle, isNot(contains('24 Apr 2026')));
      expect(dstSingle, isNot(contains('–')));
    });

    test('checkWhatsAppShareUri enforces safe encoded URI length threshold', () {
      final shortCheck = checkWhatsAppShareUri('نهضة السيدة العذراء\nhttps://maximos-domadios-church.web.app/mass-schedule?src=wa');
      expect(shortCheck.exceedsLimit, isFalse);
      expect(shortCheck.uri.host, 'wa.me');
      expect(shortCheck.uri.queryParameters['text'], contains('نهضة السيدة العذراء'));

      final longDrafts = [
        for (var i = 0; i < 15; i++)
          SeasonPrayerDraft(
            uid: 'rev_$i',
            nameAr: 'صلاة نهضة السيدة العذراء مريم — اليوم ${i + 1}',
            date: CairoTime.at(2027, 8, 7 + i),
            start: '18:30',
            end: '21:00',
            placeAr: 'الكنيسة الكبرى بالعصافرة قبلي',
            speakerAr: 'القمص بولا كاهن كنيسة القديسين مكسيموس ودوماديوس',
            topicAr: 'تأملات روحية عميقة في فضائل السيدة العذراء وحياة الصلاة اليومية',
            order: (i + 1) * 10,
          ),
      ];
      final longMsg = formatSeasonProgramWhatsAppMessage(
        header: header,
        items: longDrafts,
        features: const FeatureSettings(),
        now: baseDay,
      );
      final longCheck = checkWhatsAppShareUri(longMsg);
      expect(longCheck.exceedsLimit, isTrue);
      expect(longCheck.encodedLength, greaterThan(kWhatsAppSafeUriLength));
      expect(kWhatsAppSafeUriLength, share.kWhatsAppSafeUriLength);
      expect(
        share.checkWhatsAppShareUri(longMsg).encodedLength,
        longCheck.encodedLength,
      );
    });

    test('scopes multi-year holy_week drafts to header [startsAt, endsAt) in full-season and upcoming-days modes', () {
      final hw27Header = SeasonWhatsAppHeader(
        nameAr: 'أسبوع الآلام 2027',
        startsAt: CairoTime.at(2027, 4, 24),
        endsAt: CairoTime.at(2027, 5, 2),
      );
      final mixedDrafts = [
        SeasonPrayerDraft(uid: 'hw26_palm', nameAr: 'أحد الشعانين 2026', date: CairoTime.at(2026, 4, 5), start: '07:00', order: 10),
        SeasonPrayerDraft(uid: 'hw27_laz', nameAr: 'سبت لعازر 2027', date: CairoTime.at(2027, 4, 24), start: '07:00', order: 20),
        SeasonPrayerDraft(uid: 'hw27_easter', nameAr: 'قداس عيد القيامة 2027', date: CairoTime.at(2027, 5, 1), start: '19:00', order: 30),
        SeasonPrayerDraft(uid: 'hw27_after', nameAr: 'شم النسيم خارج النافذة', date: CairoTime.at(2027, 5, 2), start: '08:00', order: 40),
        const SeasonPrayerDraft(uid: 'hw_undated', nameAr: 'تسبحة البصخة الأسبوعية', weekday: 6, start: '18:00', order: 50),
      ];

      final fullMsg = formatSeasonProgramWhatsAppMessage(
        header: hw27Header,
        items: mixedDrafts,
        features: const FeatureSettings(),
        now: CairoTime.at(2027, 4, 24),
      );
      expect(
        fullMsg,
        allOf(
          contains('سبت لعازر 2027'),
          contains('قداس عيد القيامة 2027'),
          contains('تسبحة البصخة الأسبوعية'),
          isNot(contains('أحد الشعانين 2026')),
          isNot(contains('شم النسيم خارج النافذة')),
        ),
      );

      final upcomingMsg = formatSeasonProgramWhatsAppMessage(
        header: hw27Header,
        items: mixedDrafts,
        features: const FeatureSettings(),
        upcomingDays: 3,
        now: CairoTime.at(2027, 4, 24),
      );
      expect(
        upcomingMsg,
        allOf(
          contains('سبت لعازر 2027'),
          contains('تسبحة البصخة الأسبوعية'),
          isNot(contains('أحد الشعانين 2026')),
          isNot(contains('قداس عيد القيامة 2027')),
        ),
      );

      // Unbounded season (null startsAt and endsAt) preserves all visible drafts.
      final unbounded = selectSeasonProgramDrafts(
        mixedDrafts,
        window: const SeasonDateWindow(),
      );
      expect(unbounded.map((d) => d.uid).toList(), hasLength(5));
    });

    test('anchors non-UTC, UTC, and Cairo instants on Africa/Cairo day across 1/3/7-day windows', () {
      final est = tz.Location(
        'America/Fixed_EST',
        [tz.minTime],
        [0],
        [const tz.TimeZone(Duration(hours: -5), isDst: false, abbreviation: 'EST')],
      );
      // 2027-01-06 22:30 UTC == 2027-01-06 17:30 EST == 2027-01-07 00:30 EET (Nativity Feast).
      final nativityHeader = SeasonWhatsAppHeader(
        nameAr: 'عيد الميلاد المجيد',
        startsAt: CairoTime.at(2027, 1, 6),
        endsAt: CairoTime.at(2027, 1, 16),
      );
      final nativityDrafts = [
        SeasonPrayerDraft(uid: 'jan6', nameAr: 'قداس برمون الميلاد', date: DateTime(2027, 1, 6), start: '07:00', order: 1),
        SeasonPrayerDraft(uid: 'jan7', nameAr: 'قداس عيد الميلاد', date: DateTime(2027, 1, 7), start: '08:00', order: 2),
        SeasonPrayerDraft(uid: 'jan9', nameAr: 'قداس اليوم الثالث', date: DateTime(2027, 1, 9), start: '08:00', order: 3),
        SeasonPrayerDraft(uid: 'jan13', nameAr: 'قداس اليوم السابع', date: DateTime(2027, 1, 13), start: '08:00', order: 4),
        SeasonPrayerDraft(uid: 'jan14', nameAr: 'قداس اليوم الثامن', date: DateTime(2027, 1, 14), start: '08:00', order: 5),
      ];
      final equivalents = <DateTime>[
        tz.TZDateTime(est, 2027, 1, 6, 17, 30),
        DateTime.utc(2027, 1, 6, 22, 30).toLocal(),
        DateTime.utc(2027, 1, 6, 22, 30),
        CairoTime.at(2027, 1, 7, 30),
      ];
      final expectedByDays = {
        1: ['jan7'],
        3: ['jan7', 'jan9'],
        7: ['jan7', 'jan9', 'jan13'],
      };

      for (final entry in expectedByDays.entries) {
        final baselineMsg = formatSeasonProgramWhatsAppMessage(
          header: nativityHeader,
          items: nativityDrafts,
          features: const FeatureSettings(),
          upcomingDays: entry.key,
          now: CairoTime.at(2027, 1, 7, 30),
        );
        final selectedIds = [
          for (final instant in equivalents)
            selectSeasonProgramDrafts(nativityDrafts, upcomingDays: entry.key, now: instant).map((d) => d.uid).toList(),
        ];
        final messages = [
          for (final instant in equivalents)
            formatSeasonProgramWhatsAppMessage(
              header: nativityHeader,
              items: nativityDrafts,
              features: const FeatureSettings(),
              upcomingDays: entry.key,
              now: instant,
            ),
        ];
        expect(selectedIds, everyElement(equals(entry.value)));
        expect(messages, everyElement(equals(baselineMsg)));
      }

      // Summer EEST (+03:00) crossing: 2027-08-06 21:30 UTC == 2027-08-07 00:30 EEST.
      final eestNonCairo = tz.TZDateTime(est, 2027, 8, 6, 16, 30);
      final eestSelected = selectSeasonProgramDrafts(drafts, upcomingDays: 1, now: eestNonCairo);
      expect(eestSelected.map((d) => d.uid).toList(), ['d1_early', 'd1_late']);
    });

    test('selectSeasonProgramDrafts defaults to CairoTime.now() deterministically when now is omitted', () {
      final items = [
        SeasonPrayerDraft(uid: 'jan6', nameAr: 'قداس برمون الميلاد', date: DateTime(2027, 1, 6), start: '07:00', order: 1),
        SeasonPrayerDraft(uid: 'jan7', nameAr: 'قداس عيد الميلاد', date: DateTime(2027, 1, 7), start: '08:00', order: 2),
      ];
      // Step across Cairo midnight (22:00 UTC in EET): Jan 6 23:59 EET -> Jan 7 00:01 EET.
      var clock = DateTime.utc(2027, 1, 6, 21, 59);
      CairoTime.withClock(() => clock, () {
        final beforeOmitted = selectSeasonProgramDrafts(items, upcomingDays: 1).map((d) => d.uid).toList();
        final beforeExplicit = selectSeasonProgramDrafts(items, upcomingDays: 1, now: CairoTime.now()).map((d) => d.uid).toList();
        clock = DateTime.utc(2027, 1, 6, 22, 1);
        final afterOmitted = selectSeasonProgramDrafts(items, upcomingDays: 1).map((d) => d.uid).toList();
        final afterExplicit = selectSeasonProgramDrafts(items, upcomingDays: 1, now: CairoTime.now()).map((d) => d.uid).toList();
        expect([beforeOmitted, beforeExplicit], [['jan6'], ['jan6']]);
        expect([afterOmitted, afterExplicit], [['jan7'], ['jan7']]);
      });
    });

    test('selectSeasonProgramDrafts & formatSeasonProgramWhatsAppMessage suppress sample drafts when visible real drafts exist (ADR-045)', () {
      final header = SeasonWhatsAppHeader(
        nameAr: 'أسبوع الآلام 2027',
        startsAt: CairoTime.at(2027, 4, 24),
        endsAt: CairoTime.at(2027, 5, 2),
      );
      final mixed = [
        const SeasonPrayerDraft(uid: 's1', nameAr: 'بصخة تجريبية', weekday: 6, start: '18:00', end: '21:00', sample: true, order: 10),
        SeasonPrayerDraft(uid: 'r1', nameAr: 'قداس عيد القيامة الحقيقي', date: CairoTime.at(2027, 5, 1), start: '19:00', end: '23:00', order: 20),
      ];
      final fullMsg = formatSeasonProgramWhatsAppMessage(
        header: header,
        items: mixed,
        features: const FeatureSettings(),
        now: CairoTime.at(2027, 4, 24),
      );
      final upcomingOnly = selectSeasonProgramDrafts(
        mixed,
        upcomingDays: 3,
        now: CairoTime.at(2027, 4, 24),
        window: SeasonDateWindow(startsAt: header.startsAt, endsAt: header.endsAt),
      );
      expect(
        fullMsg,
        allOf(contains('قداس عيد القيامة الحقيقي'), isNot(contains('بصخة تجريبية'))),
      );
      expect(upcomingOnly, isEmpty);
    });

    test('selectSeasonProgramDrafts keeps sample drafts when no visible in-window real drafts exist', () {
      final window = SeasonDateWindow(startsAt: CairoTime.at(2027, 4, 24), endsAt: CairoTime.at(2027, 5, 2));
      const sampleDraft = SeasonPrayerDraft(uid: 's1', nameAr: 'بصخة تجريبية', weekday: 6, start: '18:00', sample: true, order: 10);
      final hiddenReal = SeasonPrayerDraft(uid: 'r_hid', nameAr: 'قداس مخفي', date: CairoTime.at(2027, 4, 24), start: '07:00', visible: false, order: 20);
      final priorYearReal = SeasonPrayerDraft(uid: 'r_old', nameAr: 'قداس العام الماضي', date: CairoTime.at(2026, 4, 5), start: '07:00', order: 30);

      final samplesOnly = selectSeasonProgramDrafts([sampleDraft], window: window);
      final withHiddenReal = selectSeasonProgramDrafts([sampleDraft, hiddenReal], window: window);
      final withOutOfWindowReal = selectSeasonProgramDrafts([sampleDraft, priorYearReal], window: window);

      expect(
        [
          samplesOnly.map((d) => d.uid).toList(),
          withHiddenReal.map((d) => d.uid).toList(),
          withOutOfWindowReal.map((d) => d.uid).toList(),
        ],
        [
          ['s1'],
          ['s1'],
          ['s1'],
        ],
      );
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

  test('selectSeasonProgramDrafts ignores out-of-window or invalid-start real drafts when suppressing samples', () {
    final window = SeasonDateWindow(
      startsAt: CairoTime.at(2026, 4, 24, 18 * 60),
      endsAt: CairoTime.at(2026, 4, 25),
    );
    final earlyReal = SeasonPrayerDraft(
      uid: 'u1',
      docId: 'real-early',
      date: CairoTime.at(2026, 4, 24),
      start: '07:00',
      nameAr: 'قداس صباحي',
      sample: false,
      visible: true,
    );
    final invalidStartReal = SeasonPrayerDraft(
      uid: 'u2',
      docId: 'real-bad-time',
      date: CairoTime.at(2026, 4, 24),
      start: '',
      nameAr: 'بلا موعد',
      sample: false,
      visible: true,
    );
    final eveningSample = SeasonPrayerDraft(
      uid: 'u3',
      docId: 'sample-evening',
      date: CairoTime.at(2026, 4, 24),
      start: '19:00',
      nameAr: 'عشية نموذجية',
      sample: true,
      visible: true,
    );

    final selected = selectSeasonProgramDrafts(
      [earlyReal, invalidStartReal, eveningSample],
      window: window,
      now: CairoTime.at(2026, 4, 24, 18 * 60),
    );
    expect(selected.map((d) => d.docId), contains('sample-evening'));
  });
}
