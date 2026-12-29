import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  test('buildHolyWeekTemplate uses Sunday-start layout when startsAt is omitted and endsAt is Easter Sunday (#26)', () {
    // 2026 Coptic Easter is Sunday April 12, so endsAt = 2026-04-12 23:59 with
    // defaultSpanDays = 7 resolves to Palm Sunday April 5 as the anchor.
    final drafts = buildHolyWeekTemplate(
      HolyWeekConfig(
        endsAt: CairoTime.at(2026, 4, 12, 23 * 60 + 59),
      ),
    );

    final distinctDates = drafts.map((d) => d.date).toSet();
    expect(distinctDates, hasLength(7));
    expect(drafts.first.date, CairoTime.at(2026, 4, 5));
    expect(drafts.first.nameAr, contains('أحد الشعانين'));
    expect(drafts.last.date, CairoTime.at(2026, 4, 11));
  });
}
