import 'dart:convert' show utf8;

import 'package:flutter_test/flutter_test.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/calendar_ics.dart';

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
  });

  group('RFC 5545 calendar_ics', () {
    test('escapeIcsText escapes special characters and newlines', () {
      expect(escapeIcsText('Hello, world; with \\ backslash\nand newline'),
          r'Hello\, world\; with \\ backslash\nand newline');
      expect(escapeIcsText('Clean text 123'), 'Clean text 123');
    });

    test('foldIcsLine folds lines > 75 UTF-8 octets without breaking characters', () {
      // Long ASCII line
      final longAscii = 'SUMMARY:${'A' * 80}';
      final folded = foldIcsLine(longAscii);
      final lines = folded.split('\r\n');
      expect(lines.length, greaterThan(1));
      for (var i = 0; i < lines.length; i++) {
        final lineBytes = utf8.encode(lines[i]).length;
        expect(lineBytes, lessThanOrEqualTo(75), reason: 'Line $i exceeds 75 octets: ${lines[i]}');
        if (i > 0) {
          expect(lines[i].startsWith(' '), isTrue, reason: 'Continuation line must start with space');
        }
      }

      // Long Arabic line (Arabic characters are multi-byte UTF-8, typically 2 bytes each)
      const arabicText = 'SUMMARY:صلوات البصخة المقدسة ليوم الجمعة العظيمة بكنيسة القديسين مكسيموس ودوماديوس';
      final foldedArabic = foldIcsLine(arabicText);
      final arabicLines = foldedArabic.split('\r\n');
      for (var i = 0; i < arabicLines.length; i++) {
        final lineBytes = utf8.encode(arabicLines[i]).length;
        expect(lineBytes, lessThanOrEqualTo(75), reason: 'Arabic line $i exceeds 75 octets');
        if (i > 0) {
          expect(arabicLines[i].startsWith(' '), isTrue);
        }
      }
    });

    test('buildReminderIcs generates valid one-off event with VALARM', () {
      final startsAt = DateTime.utc(2026, 11, 15, 8, 30);
      final nowUtc = DateTime.utc(2026, 11, 9, 12, 0);

      final ics = buildReminderIcs(
        uid: 'rem-lit-1-20261115',
        title: 'قداس الأحد الأول',
        startsAt: startsAt,
        leadMinutes: 60,
        description: 'القداس الإلهي',
        location: 'المذبح الأوسط',
        nowUtc: nowUtc,
      );

      expect(ics, contains('BEGIN:VCALENDAR\r\n'));
      expect(ics, contains('VERSION:2.0\r\n'));
      expect(ics, contains('PRODID:-//Maximos Domadios Church//Portal//AR\r\n'));
      expect(ics, contains('CALSCALE:GREGORIAN\r\n'));
      expect(ics, contains('METHOD:PUBLISH\r\n'));
      expect(ics, contains('BEGIN:VEVENT\r\n'));
      expect(ics, contains('UID:rem-lit-1-20261115\r\n'));
      expect(ics, contains('DTSTAMP:20261109T120000Z\r\n'));
      expect(ics, contains('DTSTART:20261115T083000Z\r\n'));
      expect(ics, contains('DTEND:20261115T093000Z\r\n'));
      expect(ics, contains('SUMMARY:قداس الأحد الأول\r\n'));
      expect(ics, contains('DESCRIPTION:القداس الإلهي\r\n'));
      expect(ics, contains('LOCATION:المذبح الأوسط\r\n'));
      expect(ics, contains('BEGIN:VALARM\r\n'));
      expect(ics, contains('ACTION:DISPLAY\r\n'));
      expect(ics, contains('TRIGGER:-PT60M\r\n'));
      expect(ics, contains('END:VALARM\r\n'));
      expect(ics, contains('END:VEVENT\r\n'));
      expect(ics, contains('END:VCALENDAR\r\n'));
      expect(ics, isNot(contains('BEGIN:VTIMEZONE')));
    });

    test('buildReminderIcs embeds Africa/Cairo VTIMEZONE (Law 24/2023) on recurring exports with <= 75-octet folding',
        () {
      // 2026-11-06 is Friday (weekday 5 -> BYDAY=FR).
      final startsAtCairo = CairoTime.at(2026, 11, 6, 8 * 60);
      final endsAtCairo = CairoTime.at(2026, 11, 6, 10 * 60);
      final ics = buildReminderIcs(
        uid: 'rem-weekly-fri-vtz',
        title: 'قداس الجمعة الأسبوعي بكنيسة القديسين مكسيموس ودوماديوس',
        startsAt: startsAtCairo,
        endsAt: endsAtCairo,
        leadMinutes: 60,
        recurringWeekly: true,
        location: 'الكنيسة الكبيرة، الدور الثاني; العصافرة قبلي',
        description: 'تفاصيل القداس\nhttps://maximos-domadios-church.web.app/mass-schedule?highlight=lit-fri',
        nowUtc: DateTime.utc(2026, 11, 1, 10, 0),
      );

      // VTIMEZONE precedes VEVENT and encodes Egypt Law No. 24 of 2023 DST rules.
      final vtzIndex = ics.indexOf('BEGIN:VTIMEZONE\r\n');
      final veventIndex = ics.indexOf('BEGIN:VEVENT\r\n');
      expect(vtzIndex, greaterThan(0));
      expect(veventIndex, greaterThan(vtzIndex));
      expect(ics, contains('TZID:Africa/Cairo\r\n'));
      expect(ics, contains('BEGIN:DAYLIGHT\r\n'));
      expect(ics, contains('TZOFFSETFROM:+0200\r\n'));
      expect(ics, contains('TZOFFSETTO:+0300\r\n'));
      expect(ics, contains('TZNAME:EEST\r\n'));
      expect(ics, contains('RRULE:FREQ=YEARLY;BYMONTH=4;BYDAY=-1FR\r\n'));
      expect(ics, contains('END:DAYLIGHT\r\n'));
      expect(ics, contains('BEGIN:STANDARD\r\n'));
      expect(ics, contains('TZOFFSETFROM:+0300\r\n'));
      expect(ics, contains('TZOFFSETTO:+0200\r\n'));
      expect(ics, contains('TZNAME:EET\r\n'));
      expect(ics, contains('RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1TH\r\n'));
      expect(ics, contains('END:STANDARD\r\n'));
      expect(ics, contains('END:VTIMEZONE\r\n'));

      // Custom VALARM lead time and escaped LOCATION/DESCRIPTION (unfolded for content check).
      final unfolded = ics.replaceAll('\r\n ', '');
      expect(unfolded, contains('DTSTART;TZID=Africa/Cairo:20261106T080000\r\n'));
      expect(unfolded, contains('DTEND;TZID=Africa/Cairo:20261106T100000\r\n'));
      expect(unfolded, contains('RRULE:FREQ=WEEKLY;BYDAY=FR\r\n'));
      expect(unfolded, contains('TRIGGER:-PT60M\r\n'));
      expect(unfolded, contains(r'LOCATION:الكنيسة الكبيرة، الدور الثاني\; العصافرة قبلي'));
      expect(
        unfolded,
        contains(r'DESCRIPTION:تفاصيل القداس\nhttps://maximos-domadios-church.web.app/mass-schedule?highlight=lit-fri'),
      );

      // Every folded physical line must be <= 75 UTF-8 octets.
      for (final line in ics.split('\r\n')) {
        expect(utf8.encode(line).length, lessThanOrEqualTo(75), reason: 'Line exceeds 75 octets: $line');
      }
    });

    test('buildReminderIcs uses -PT0S trigger when leadMinutes <= 0', () {
      final startsAt = DateTime.utc(2026, 11, 15, 8, 30);
      final ics = buildReminderIcs(
        uid: 'rem-0',
        title: 'القداس',
        startsAt: startsAt,
        leadMinutes: 0,
      );
      expect(ics, contains('TRIGGER:-PT0S\r\n'));
    });

    test('buildReminderIcs generates weekly recurring event with Cairo wall time & RRULE', () {
      // 2026-11-15 is Sunday (weekday 7 in ISO, so BYDAY=SU)
      final startsAtCairo = CairoTime.at(2026, 11, 15, 8 * 60 + 30);
      final ics = buildReminderIcs(
        uid: 'rem-weekly-sun',
        title: 'قداس الأحد الأسبوعي',
        startsAt: startsAtCairo,
        leadMinutes: 15,
        recurringWeekly: true,
      );

      expect(ics, contains('DTSTART;TZID=Africa/Cairo:20261115T083000\r\n'));
      expect(ics, contains('DTEND;TZID=Africa/Cairo:20261115T093000\r\n'));
      expect(ics, contains('RRULE:FREQ=WEEKLY;BYDAY=SU\r\n'));
      expect(ics, contains('TRIGGER:-PT15M\r\n'));
    });

    test('buildReminderIcs appends UTC UNTIL at 23:59:59 Cairo when recurUntil is set (winter & DST summer)', () {
      // Winter (EET, UTC+2): 2026-11-29 23:59:59 Cairo = 2026-11-29T21:59:59Z
      final winterStart = CairoTime.at(2026, 11, 15, 8 * 60 + 30);
      final winterIcsDate = buildReminderIcs(
        uid: 'rem-winter-date',
        title: 'قداس شتوي',
        startsAt: winterStart,
        leadMinutes: 15,
        recurringWeekly: true,
        recurUntil: DateTime(2026, 11, 29),
      );
      expect(winterIcsDate, contains('RRULE:FREQ=WEEKLY;BYDAY=SU;UNTIL=20261129T215959Z\r\n'));

      // Stored as UTC midnight Cairo (2026-11-28T22:00:00Z = 2026-11-29 00:00 Cairo)
      final winterIcsUtc = buildReminderIcs(
        uid: 'rem-winter-utc',
        title: 'قداس شتوي',
        startsAt: winterStart,
        leadMinutes: 15,
        recurringWeekly: true,
        recurUntil: DateTime.utc(2026, 11, 28, 22, 0),
      );
      expect(winterIcsUtc, contains('RRULE:FREQ=WEEKLY;BYDAY=SU;UNTIL=20261129T215959Z\r\n'));

      // Summer DST (EEST, UTC+3): 2026-07-15 23:59:59 Cairo = 2026-07-15T20:59:59Z
      final summerStart = CairoTime.at(2026, 7, 5, 8 * 60 + 30);
      final summerIcs = buildReminderIcs(
        uid: 'rem-summer',
        title: 'قداس صيفي',
        startsAt: summerStart,
        leadMinutes: 15,
        recurringWeekly: true,
        recurUntil: DateTime.utc(2026, 7, 14, 21, 0),
      );
      expect(summerIcs, contains('RRULE:FREQ=WEEKLY;BYDAY=SU;UNTIL=20260715T205959Z\r\n'));

      // Non-recurring event ignores recurUntil
      final oneOffIcs = buildReminderIcs(
        uid: 'rem-oneoff',
        title: 'قداس خاص',
        startsAt: winterStart,
        leadMinutes: 15,
        recurringWeekly: false,
        recurUntil: DateTime(2026, 11, 29),
      );
      expect(oneOffIcs, isNot(contains('RRULE:')));
      expect(oneOffIcs, isNot(contains('UNTIL=')));
    });

    test('singleCalendarUrl formats Google Calendar template link in Cairo time', () {
      final startsAt = DateTime.utc(2026, 11, 15, 6, 30); // 08:30 Cairo winter (UTC+2)
      final url = singleCalendarUrl(
        title: 'قداس خاص',
        startsAt: startsAt,
        details: 'تفاصيل الخدمة',
        location: 'الكنيسة الرئيسية',
      );

      expect(url, startsWith('https://calendar.google.com/calendar/render?'));
      expect(url, contains('action=TEMPLATE'));
      expect(url, contains('text=%D9%82%D8%AF%D8%A7%D8%B3+%D8%AE%D8%A7%D8%B5'));
      expect(url, contains('dates=20261115T083000%2F20261115T093000'));
      expect(url, contains('ctz=Africa%2FCairo'));
      expect(url, isNot(contains('recur=')));
      expect(url, contains('details='));
      expect(url, contains('location='));
    });

    test('singleCalendarUrl includes weekly RRULE when recurringWeekly is true', () {
      // 2026-11-15 is Sunday (Cairo UTC+2 -> 08:30 Cairo).
      final startsAt = DateTime.utc(2026, 11, 15, 6, 30);
      final url = singleCalendarUrl(
        title: 'قداس الأحد',
        startsAt: startsAt,
        recurringWeekly: true,
      );

      final parsed = Uri.parse(url);
      expect(parsed.queryParameters['recur'], 'RRULE:FREQ=WEEKLY;BYDAY=SU');
    });

    test('singleCalendarUrl appends UTC UNTIL when recurringWeekly and recurUntil are set', () {
      final winterStarts = DateTime.utc(2026, 11, 15, 6, 30);
      final winterUrl = singleCalendarUrl(
        title: 'قداس شتوي',
        startsAt: winterStarts,
        recurringWeekly: true,
        recurUntil: DateTime(2026, 11, 29),
      );
      expect(Uri.parse(winterUrl).queryParameters['recur'], 'RRULE:FREQ=WEEKLY;BYDAY=SU;UNTIL=20261129T215959Z');

      final summerStarts = CairoTime.at(2026, 7, 5, 8 * 60 + 30);
      final summerUrl = singleCalendarUrl(
        title: 'قداس صيفي',
        startsAt: summerStarts,
        recurringWeekly: true,
        recurUntil: DateTime.utc(2026, 7, 14, 21, 0),
      );
      expect(Uri.parse(summerUrl).queryParameters['recur'], 'RRULE:FREQ=WEEKLY;BYDAY=SU;UNTIL=20260715T205959Z');

      // Non-recurring ignores recurUntil
      final oneOffUrl = singleCalendarUrl(
        title: 'قداس خاص',
        startsAt: winterStarts,
        recurringWeekly: false,
        recurUntil: DateTime(2026, 11, 29),
      );
      expect(Uri.parse(oneOffUrl).queryParameters['recur'], isNull);
    });
  });
}
