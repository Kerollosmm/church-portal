import 'package:church_portal/domain/booking_policy.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:flutter_test/flutter_test.dart';

final _bookingCategory = ContactSettings.defaults.bySlot('c2')!;

ContactValidation _validateBooking({
  required String bookingType,
  required String date,
  String today = '2022-01-01',
  List<Season> activeSeasons = const [],
}) =>
    validateContactForm(ContactFormInput(
      name: 'مينا عادل',
      phone: '01223456789',
      message: 'طلب حجز قاعة للمناسبة',
      category: _bookingCategory,
      bookingType: bookingType,
      preferredDate: date,
      preferredTime: '18:00',
      deceasedName: bookingType == ContactSettings.condolenceSubtype ? 'المرحوم فؤاد' : '',
      today: today,
      activeSeasons: activeSeasons,
    ));

void _registerMarianPresetTests() {
  test('SeasonKeys.isFast includes marian and PresetRequest.defaultsFor returns weddingOff', () {
    expect(SeasonKeys.fastFamily, contains(SeasonKeys.marian));
    expect(SeasonKeys.isFast(SeasonKeys.marian), isTrue);
    expect(isFastingSeasonKey(SeasonKeys.marian), isTrue);
    expect(isFastingSeasonKey(SeasonKeys.holyWeek), isTrue);
    expect(isFastingSeasonKey(SeasonKeys.pascha), isFalse);
    expect(PresetRequest.defaultsFor(SeasonKeys.marian), {PresetOption.weddingOff});
  });
}

void _registerWeddingCalendarLockoutTests() {
  test('rejects wedding bookings on all 7 fasting seasons, Paramoun, and regular Wed/Fri', () {
    const forbiddenDates = <String, String>{
      'Great Lent (Mon)': '2027-03-15',
      'Holy Week (Good Friday)': '2027-04-30',
      'Holy Week (Joyous Saturday)': '2027-05-01',
      'Nativity Fast (Thu)': '2026-11-26',
      'Kiahk / Nativity Fast (Tue)': '2026-12-15',
      'Jonah\'s Fast (Mon)': '2027-02-22',
      'Apostles\' Fast (Tue)': '2027-06-22',
      'St. Mary\'s Fast start (Aug 7)': '2026-08-07',
      'St. Mary\'s Fast mid (Mon Aug 10)': '2026-08-10',
      'St. Mary\'s Fast end (Aug 21)': '2026-08-21',
      'Nativity Paramoun (Jan 6)': '2027-01-06',
      'Epiphany Paramoun (Jan 18)': '2027-01-18',
      'Regular Wednesday (Oct 7)': '2026-10-07',
      'Regular Friday (Oct 9)': '2026-10-09',
    };
    for (final entry in forbiddenDates.entries) {
      final v = _validateBooking(bookingType: ContactSettings.weddingSubtype, date: entry.value);
      expect(v.isValid, isFalse, reason: '${entry.key} (${entry.value}) must reject wedding');
      expect(
        v.errors[ContactField.date],
        ContactError.weddingDateForbidden,
        reason: '${entry.key} (${entry.value}) must emit weddingDateForbidden',
      );
    }
  });

  test('accepts wedding bookings on non-fasting days including Holy Fifty Days, Nativity, and Epiphany Wed/Fri', () {
    const allowedDates = <String, String>{
      'Regular Thursday (Oct 8)': '2026-10-08',
      'Regular Sunday (Nov 1)': '2026-11-01',
      'Day after St. Mary\'s Fast (Sat Aug 22)': '2026-08-22',
      'Holy Fifty Days Wednesday (2027-05-05)': '2027-05-05',
      'Holy Fifty Days Friday (2027-05-07)': '2027-05-07',
      'Nativity Jan 7 on Wednesday (2026-01-07)': '2026-01-07',
      'Epiphany on Wednesday (2022-01-19)': '2022-01-19',
    };
    for (final entry in allowedDates.entries) {
      final v = _validateBooking(bookingType: ContactSettings.weddingSubtype, date: entry.value);
      expect(v.isValid, isTrue, reason: '${entry.key} (${entry.value}) must allow wedding: ${v.errors}');
      expect(v.payload?['preferredDate'], entry.value);
    }
  });
}

void _registerActiveSeasonAndCondolenceTests() {
  test('rejects wedding bookings when covered by an active admin fasting Season', () {
    final customFast = Season(
      id: 's-fast',
      key: SeasonKeys.fast,
      nameAr: 'صوم خاص',
      nameEn: 'Special Fast',
      startsAt: CairoTime.at(2026, 10, 10).toUtc(),
      endsAt: CairoTime.at(2026, 10, 12).toUtc(),
      active: true,
    );
    // 2026-10-10 is a Saturday (normally allowed), blocked by active admin fasting season.
    final blocked = _validateBooking(
      bookingType: ContactSettings.weddingSubtype,
      date: '2026-10-10',
      activeSeasons: [customFast],
    );
    expect(blocked.errors[ContactField.date], ContactError.weddingDateForbidden);
    expect(weddingBlockedFastOn(DateTime(2026, 10, 10), activeSeasons: [customFast])?.ar, 'صوم خاص');
  });

  test('accepts condolence bookings on Good Friday, Great Lent, St. Mary\'s Fast, and Wed/Fri with zero lockout', () {
    const dates = [
      '2027-04-30', // Good Friday
      '2027-03-15', // Great Lent
      '2026-08-10', // St. Mary's Fast
      '2026-10-07', // Regular Wednesday
      '2026-10-09', // Regular Friday
      '2026-12-15', // Nativity Fast / Kiahk
    ];
    for (final date in dates) {
      final v = _validateBooking(bookingType: ContactSettings.condolenceSubtype, date: date);
      expect(v.isValid, isTrue, reason: 'Condolence must never be locked out on $date: ${v.errors}');
      expect(v.payload?['preferredDate'], date);
    }
  });
}

void _registerNextAllowedDateTests() {
  test('skips regular Wednesdays and Fridays to the next allowed day', () {
    expect(nextAllowedWeddingDate(DateTime(2026, 10, 7), DateTime(2026, 12, 31)), DateTime(2026, 10, 8));
    expect(nextAllowedWeddingDate(DateTime(2026, 10, 9), DateTime(2026, 12, 31)), DateTime(2026, 10, 10));
    expect(nextAllowedWeddingDate(DateTime(2026, 10, 8), DateTime(2026, 12, 31)), DateTime(2026, 10, 8));
  });

  test('skips cleanly across multi-day fasts (Great Lent, St. Mary\'s Fast, Jonah\'s Fast)', () {
    // Great Lent 2027 starts Mar 8, Easter is May 2.
    expect(nextAllowedWeddingDate(DateTime(2027, 3, 8), DateTime(2027, 12, 31)), DateTime(2027, 5, 2));
    // St. Mary's Fast 2026 is Aug 7..21 -> Aug 22 (Saturday).
    expect(nextAllowedWeddingDate(DateTime(2026, 8, 7), DateTime(2026, 12, 31)), DateTime(2026, 8, 22));
    // Jonah's Fast 2027 is Feb 22..24 -> Feb 25 (Thursday).
    expect(nextAllowedWeddingDate(DateTime(2027, 2, 22), DateTime(2027, 12, 31)), DateTime(2027, 2, 25));
  });

  test('returns null when no allowed wedding date exists within [from, lastDate]', () {
    expect(nextAllowedWeddingDate(DateTime(2027, 3, 8), DateTime(2027, 3, 20)), isNull);
  });
}

void _registerEffectivelyOffTests() {
  test('combines manual flag, active fasting seasons (including marian), and multi-day Coptic fasts', () {
    final nonFastingDay = CairoTime.at(2026, 10, 8, 12 * 60).toUtc(); // Thu Oct 8
    final regularWed = CairoTime.at(2026, 10, 7, 12 * 60).toUtc(); // Wed Oct 7
    final stMaryFastDay = CairoTime.at(2026, 8, 10, 12 * 60).toUtc(); // Mon Aug 10

    expect(isWeddingBookingEffectivelyOff(weddingBookingOff: false, now: nonFastingDay), isFalse);
    // Regular Wed/Fri does NOT hide wedding option (visitor can book for a future non-fasting date).
    expect(isWeddingBookingEffectivelyOff(weddingBookingOff: false, now: regularWed), isFalse);
    // Manual flag hides weddings.
    expect(isWeddingBookingEffectivelyOff(weddingBookingOff: true, now: nonFastingDay), isTrue);
    // Multi-day fast on Cairo today hides weddings automatically.
    expect(isWeddingBookingEffectivelyOff(weddingBookingOff: false, now: stMaryFastDay), isTrue);
    // Active admin marian season hides weddings even if dates were shifted.
    final activeMarian = Season(
      id: 'm1',
      key: SeasonKeys.marian,
      nameAr: 'صوم السيدة العذراء',
      nameEn: 'St. Mary\'s Fast',
      startsAt: CairoTime.at(2026, 10, 1).toUtc(),
      endsAt: CairoTime.at(2026, 10, 15).toUtc(),
      active: true,
    );
    expect(
      isWeddingBookingEffectivelyOff(weddingBookingOff: false, seasons: [activeMarian], now: nonFastingDay),
      isTrue,
    );
  });

  test('effectiveContactSettings applies condolence safety and strips weddings on fasts/flags/active seasons', () {
    final nonFastingThu = CairoTime.at(2026, 10, 8, 12 * 60).toUtc();
    final regularWed = CairoTime.at(2026, 10, 7, 12 * 60).toUtc();
    final stMaryFastDay = CairoTime.at(2026, 8, 10, 12 * 60).toUtc();
    final activeMarian = Season(
      id: 'm1',
      key: SeasonKeys.marian,
      nameAr: 'صوم السيدة العذراء',
      nameEn: 'St. Mary\'s Fast',
      startsAt: CairoTime.at(2026, 10, 1).toUtc(),
      endsAt: CairoTime.at(2026, 10, 15).toUtc(),
      active: true,
    );
    const legacyHiddenWithWedding = ContactSettings([
      ContactCategory(
        slot: 'c2',
        labelAr: 'حجز قاعة',
        labelEn: 'Hall booking',
        kind: ContactKinds.booking,
        on: false,
        order: 10,
        subtypes: [
          ContactSubtype('wedding', 'فرح', 'Wedding'),
          ContactSubtype('condolence', 'عزاء', 'Condolence'),
        ],
      ),
      ContactCategory(
        slot: 'c3',
        labelAr: 'أفراح فقط',
        labelEn: 'Weddings only',
        kind: ContactKinds.booking,
        order: 20,
        subtypes: [ContactSubtype('wedding', 'فرح', 'Wedding')],
      ),
    ]);

    // Normal non-fasting Thursday: condolence forced ON, wedding kept.
    final normal = effectiveContactSettings(stored: legacyHiddenWithWedding, weddingBookingOff: false, now: nonFastingThu);
    expect(normal.bySlot('c2')!.on, isTrue);
    expect(normal.bySlot('c2')!.subtypes.map((s) => s.key).toList(), ['wedding', 'condolence']);
    expect(normal.bySlot('c3'), isNotNull);

    // Regular Wed/Fri does not hide wedding choice.
    final wed = effectiveContactSettings(stored: legacyHiddenWithWedding, weddingBookingOff: false, now: regularWed);
    expect(wed.bySlot('c2')!.subtypes.map((s) => s.key).toList(), ['wedding', 'condolence']);

    // Manual flag, multi-day fast, and active fasting season all strip weddings and drop wedding-only c3.
    for (final cfg in [
      effectiveContactSettings(stored: legacyHiddenWithWedding, weddingBookingOff: true, now: nonFastingThu),
      effectiveContactSettings(stored: legacyHiddenWithWedding, weddingBookingOff: false, now: stMaryFastDay),
      effectiveContactSettings(stored: legacyHiddenWithWedding, weddingBookingOff: false, seasons: [activeMarian], now: nonFastingThu),
    ]) {
      expect(cfg.bySlot('c2')!.on, isTrue);
      expect(cfg.bySlot('c2')!.subtypes.map((s) => s.key).toList(), ['condolence']);
      expect(cfg.bySlot('c3'), isNull);
    }

    // Null stored falls back to defaults.
    expect(effectiveContactSettings(weddingBookingOff: true, now: nonFastingThu).bySlot('c2')!.subtypes.map((s) => s.key).toList(), ['condolence']);
  });
}

void _registerCondolenceVisibilitySafetyTests() {
  test('withCondolenceSafety and visible keep condolence booking category visible even when stored on == false', () {
    const legacyHidden = ContactSettings([
      ContactCategory(slot: 'c1', labelAr: 'استفسار عام', labelEn: 'General', on: true, order: 10),
      ContactCategory(
        slot: 'c2',
        labelAr: 'حجز قاعة',
        labelEn: 'Hall booking',
        kind: ContactKinds.booking,
        on: false,
        order: 20,
        subtypes: [
          ContactSubtype('wedding', 'فرح', 'Wedding'),
          ContactSubtype('condolence', 'عزاء', 'Condolence'),
        ],
      ),
      ContactCategory(
        slot: 'c3',
        labelAr: 'قاعة أفراح فقط',
        labelEn: 'Weddings only',
        kind: ContactKinds.booking,
        on: false,
        order: 30,
        subtypes: [ContactSubtype('wedding', 'فرح', 'Wedding')],
      ),
    ]);

    expect(legacyHidden.bySlot('c2')!.isCondolenceProtected, isTrue);
    expect(legacyHidden.bySlot('c3')!.isCondolenceProtected, isFalse);

    // Even before calling withCondolenceSafety(), visible keeps c2 visible and c3 hidden.
    expect(legacyHidden.visible.map((c) => c.slot).toList(), ['c1', 'c2']);

    final safe = legacyHidden.withCondolenceSafety();
    expect(safe.bySlot('c2')!.on, isTrue);
    expect(safe.bySlot('c3')!.on, isFalse);
    expect(safe.withoutWedding().visible.map((c) => c.slot).toList(), ['c1', 'c2']);
    expect(safe.withoutWedding().bySlot('c2')!.subtypes.map((s) => s.key).toList(), ['condolence']);
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('St. Mary\'s Fast (marian) preset parity', _registerMarianPresetTests);
  group('validateContactForm liturgical wedding lockout', () {
    _registerWeddingCalendarLockoutTests();
    _registerActiveSeasonAndCondolenceTests();
  });
  group('nextAllowedWeddingDate', _registerNextAllowedDateTests);
  group('isWeddingBookingEffectivelyOff', _registerEffectivelyOffTests);
  group('Condolence visibility safety (ContactSettings)', _registerCondolenceVisibilitySafetyTests);
}
