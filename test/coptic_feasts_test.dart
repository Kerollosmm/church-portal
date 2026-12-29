import 'dart:async';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/coptic_feasts.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/readings_widgets.dart' show formatReadingsFastStatus;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RecordingModel implements AssistantModel {
  final calls = <({String instruction, int history, String prompt})>[];

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async {}

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async {
    calls.add((instruction: instruction, history: history.length, prompt: prompt));
    return 'Answer.';
  }
}

class _DynamicAlertsRepo extends SeedRepository {
  _DynamicAlertsRepo(super.seed, this._alerts);
  final Stream<List<Alert>> _alerts;

  @override
  Stream<List<Alert>> alerts() => _alerts;
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('copticFastOn — multi-day fast boundaries', () {
    test('Jonah Fast covers -69..-67 before Orthodox Easter (2027 Easter = May 2)', () {
      expect(copticFastOn(DateTime(2027, 2, 21)), isNull);
      for (final day in [22, 23, 24]) {
        final fast = copticFastOn(DateTime(2027, 2, day));
        expect(fast?.en, 'Fast of Nineveh (Jonah)');
        expect(fast?.ar, 'صوم يونان (نينوى)');
      }
      expect(copticFastOn(DateTime(2027, 2, 25)), isNull);
    });

    test('Great Lent and Holy Week cover -55..-1 before Easter', () {
      const lent = 'Great Lent and Holy Week';
      final actual = [
        DateTime(2027, 3, 7),
        DateTime(2027, 3, 8),
        DateTime(2027, 4, 24),
        DateTime(2027, 4, 25),
        DateTime(2027, 5, 1),
        DateTime(2027, 5, 2),
      ].map((d) => copticFastOn(d)?.en).toList();
      expect(actual, [null, lent, lent, lent, lent, null]);
    });

    test("Apostles' Fast covers +50..Abib 4 and does not leak into autumn", () {
      // 2027 Easter = May 2 -> Pentecost (+49) = Jun 20, Apostles' Fast starts Jun 21, ends Jul 11 (Abib 4).
      // Also checks Feast of the Apostles (Abib 5 = Jul 12) and an autumn non-Wed/Fri day after Nayrouz.
      final actual = [
        DateTime(2027, 6, 20),
        DateTime(2027, 6, 21),
        DateTime(2027, 7, 11),
        DateTime(2027, 7, 12),
        DateTime(2027, 9, 16),
      ].map((d) => copticFastOn(d)?.en).toList();
      expect(actual, [null, "Apostles' Fast", "Apostles' Fast", null, null]);
    });

    test('Virgin Mary Fast covers Mesra 1..15 (Aug 7..21)', () {
      // 2026-08-06 is Thursday (non-fast day before Mesra 1).
      final actual = [
        DateTime(2026, 8, 6),
        DateTime(2026, 8, 7),
        DateTime(2026, 8, 21),
        DateTime(2026, 8, 22),
      ].map((d) => copticFastOn(d)?.en).toList();
      expect(actual, [null, 'Fast of the Virgin Mary', 'Fast of the Virgin Mary', null]);
    });

    test('Nativity Fast covers Hatour 16..Jan 5 before Nativity Paramoun on Jan 6', () {
      final actual = [
        DateTime(2026, 11, 24),
        DateTime(2026, 11, 25),
        DateTime(2027, 1, 5),
        DateTime(2027, 1, 6),
        DateTime(2027, 1, 7),
      ].map((d) => copticFastOn(d)?.en).toList();
      expect(actual, [null, 'Nativity Fast', 'Nativity Fast', 'Nativity Paramoun', null]);
    });
  });

  group('Nativity & Epiphany Paramoun', () {
    test('Epiphany Paramoun 1-day (Mon 2027-01-18) returns fast, feast, and /readings fasting status', () {
      final d = DateTime(2027, 1, 18);
      expect(copticFastOn(d), const CopticFast('برمون عيد الغطاس المجيد', 'Epiphany Paramoun'));
      expect(
        copticFeastsOn(d),
        contains(const CopticFeast('برمون عيد الغطاس المجيد', 'Epiphany Paramoun', FeastRank.fast)),
      );
      final ar = formatReadingsFastStatus(d, isAr: true, nonFastingLabel: 'فطر', weeklyFastLabel: 'صوم أسبوعي');
      final en = formatReadingsFastStatus(d, isAr: false, nonFastingLabel: 'Non-fasting', weeklyFastLabel: 'Weekly fast');
      expect((ar.isFasting, ar.label, en.isFasting, en.label), (true, 'برمون عيد الغطاس المجيد', true, 'Epiphany Paramoun'));
    });

    test('Epiphany Paramoun covers 2-day, 3-day, and leap-year 10 Touba while 11 Touba is not a fast', () {
      const ep = 'Epiphany Paramoun';
      final actual = [
        // 2-day (Sun 2025-01-19): Fri Jan 17, Sat Jan 18
        DateTime(2025, 1, 16), DateTime(2025, 1, 17), DateTime(2025, 1, 18), DateTime(2025, 1, 19),
        // 3-day (Mon 2026-01-19): Fri Jan 16, Sat Jan 17, Sun Jan 18
        DateTime(2026, 1, 15), DateTime(2026, 1, 16), DateTime(2026, 1, 17), DateTime(2026, 1, 18), DateTime(2026, 1, 19),
        // Leap-year 11 Touba 1744 = Thu 2028-01-20: 1-day Paramoun on Wed Jan 19
        DateTime(2028, 1, 18), DateTime(2028, 1, 19), DateTime(2028, 1, 20),
      ].map((d) => copticFastOn(d)?.en).toList();
      expect(actual, [
        null, ep, ep, null,
        null, ep, ep, ep, null,
        null, ep, null,
      ]);
    });

    test('Nativity Paramoun covers 1-day, 2-day, and 3-day ahead of general Nativity Fast', () {
      const np = 'Nativity Paramoun';
      const nf = 'Nativity Fast';
      final actual = [
        // 1-day (Thu 2027-01-07): Jan 6
        DateTime(2027, 1, 5), DateTime(2027, 1, 6), DateTime(2027, 1, 7),
        // 2-day (Sun 2024-01-07): Jan 5..6
        DateTime(2024, 1, 4), DateTime(2024, 1, 5), DateTime(2024, 1, 6), DateTime(2024, 1, 7),
        // 3-day (Mon 2030-01-07): Jan 4..6
        DateTime(2030, 1, 3), DateTime(2030, 1, 4), DateTime(2030, 1, 5), DateTime(2030, 1, 6), DateTime(2030, 1, 7),
      ].map((d) => copticFastOn(d)?.en).toList();
      expect(actual, [
        nf, np, null,
        nf, np, np, null,
        nf, np, np, np, null,
      ]);
      expect(
        copticFeastsOn(DateTime(2030, 1, 4)),
        contains(const CopticFeast('برمون عيد الميلاد المجيد', 'Nativity Paramoun', FeastRank.fast)),
      );
    });

    test('post-Coptic-leap years recognize 28–29 Kiahk Nativity and Paramoun before 28 Kiahk', () {
      const np = 'Nativity Paramoun';
      const nf = 'Nativity Fast';
      // 1744 AM (after leap 1743 AM): 28 Kiahk = Fri 2028-01-07, 29 Kiahk = Sat 2028-01-08.
      // 1-day Paramoun on Thu 2028-01-06 (27 Kiahk); Nativity on both Jan 7 and Jan 8.
      expect(
        [
          DateTime(2028, 1, 5),
          DateTime(2028, 1, 6),
          DateTime(2028, 1, 7),
          DateTime(2028, 1, 8),
        ].map((d) => copticFastOn(d)?.en).toList(),
        [nf, np, null, null],
      );
      expect(copticFeastsOn(DateTime(2028, 1, 6)).single.en, np);
      expect(copticFeastsOn(DateTime(2028, 1, 7)).single.en, contains('Nativity'));
      expect(copticFeastsOn(DateTime(2028, 1, 8)).single.en, contains('Nativity'));

      // 1752 AM (after leap 1751 AM): 28 Kiahk = Mon 2036-01-07 -> 3-day Paramoun Fri..Sun Jan 4..6.
      expect(
        [
          DateTime(2036, 1, 3),
          DateTime(2036, 1, 4),
          DateTime(2036, 1, 5),
          DateTime(2036, 1, 6),
          DateTime(2036, 1, 7),
          DateTime(2036, 1, 8),
        ].map((d) => copticFastOn(d)?.en).toList(),
        [nf, np, np, np, null, null],
      );
    });
  });

  group('Glorious Cross & Holy Week Annunciation suppression', () {
    test('29 Baramhat during Holy Week (Bright Saturday 2029-04-07) suppresses Annunciation and monthly 29th', () {
      final brightSatFeasts = copticFeastsOn(DateTime(2029, 4, 7));
      expect(brightSatFeasts.map((f) => f.en).toList(), ['Joyous Saturday']);
      final normalAnnunciation = copticFeastsOn(DateTime(2027, 4, 7));
      expect(normalAnnunciation.map((f) => (f.en, f.rank)).toList(), [('Feast of the Annunciation', FeastRank.major)]);
    });

    test('Feast of the Glorious Cross spans 17–19 Tout (major), excludes 20 Tout, and keeps 10 Baramhat minor', () {
      final crossDays = [
        DateTime(2026, 9, 27), // 17 Tout
        DateTime(2026, 9, 28), // 18 Tout
        DateTime(2026, 9, 29), // 19 Tout
      ].map((d) => copticFeastsOn(d).single).toList();
      expect(
        crossDays,
        everyElement(const CopticFeast('عيد الصليب المجيد', 'Feast of the Glorious Cross', FeastRank.major)),
      );
      expect(copticFeastsOn(DateTime(2026, 9, 30)), isEmpty); // 20 Tout
      expect(
        copticFeastsOn(DateTime(2027, 3, 19)).single, // 10 Baramhat
        const CopticFeast('تذكار الصليب المجيد', 'Commemoration of the Glorious Cross', FeastRank.minor),
      );
    });
  });

  group('copticFastOn — weekly Wednesday/Friday fasts & exclusions', () {
    test('normal Wednesday and Friday return weekly fast; Thursday returns null', () {
      final actual = [
        DateTime(2026, 10, 7),
        DateTime(2026, 10, 8),
        DateTime(2026, 10, 9),
      ].map((d) => copticFastOn(d)?.en).toList();
      expect(actual, ['Wednesday/Friday weekly fast', null, 'Wednesday/Friday weekly fast']);
    });

    test('excludes Wednesday/Friday during Holy Fifty Days, Nativity, and Theophany', () {
      // Holy Fifty Days (2027 Easter May 2: May 5 Wed, May 7 Fri), Nativity (Jan 7, 2026 Wed),
      // post-Coptic-leap 29 Kiahk Nativity (Fri 2044-01-08 / 1760 AM, Wed 2048-01-08 / 1764 AM),
      // and Theophany (Jan 19, 2022 Wed).
      final excluded = [
        DateTime(2027, 5, 5),
        DateTime(2027, 5, 7),
        DateTime(2026, 1, 7),
        DateTime(2044, 1, 8),
        DateTime(2048, 1, 8),
        DateTime(2022, 1, 19),
      ].map(copticFastOn).toList();
      expect(excluded, everyElement(isNull));
      // Normal year Jan 8 (30 Kiahk 1743 = Fri 2027-01-08) is not Nativity and remains a weekly fast.
      expect(copticFastOn(DateTime(2027, 1, 8))?.en, 'Wednesday/Friday weekly fast');
    });
  });

  group('localLiturgicalSeasonKey — fixed & movable liturgical periods', () {
    test('detects Nativity from 29 Kiahk (or 28 Kiahk post-leap) through 1 Tobi', () {
      // Normal year (1743 AM): Jan 6 = 28 Kiahk (kiahk), Jan 7..9 = 29 Kiahk..1 Tobi (nativity), Jan 10 = 2 Tobi (null).
      expect(
        [
          DateTime(2027, 1, 6),
          DateTime(2027, 1, 7),
          DateTime(2027, 1, 8),
          DateTime(2027, 1, 9),
          DateTime(2027, 1, 10),
        ].map(localLiturgicalSeasonKey).toList(),
        [SeasonKeys.kiahk, SeasonKeys.nativity, SeasonKeys.nativity, SeasonKeys.nativity, null],
      );

      // Post-Coptic-leap year (1744 AM): Jan 6 = 27 Kiahk (kiahk), Jan 7..10 = 28 Kiahk..1 Tobi (nativity), Jan 11 = 2 Tobi (null).
      expect(
        [
          DateTime(2028, 1, 6),
          DateTime(2028, 1, 7),
          DateTime(2028, 1, 8),
          DateTime(2028, 1, 9),
          DateTime(2028, 1, 10),
          DateTime(2028, 1, 11),
        ].map(localLiturgicalSeasonKey).toList(),
        [SeasonKeys.kiahk, SeasonKeys.nativity, SeasonKeys.nativity, SeasonKeys.nativity, SeasonKeys.nativity, null],
      );
    });

    test('detects Epiphany Paramoun and 10–12 Tobi (including multi-day Paramoun and post-leap)', () {
      // 2027 (1-day Paramoun on Mon Jan 18 = 10 Tobi, Tue Jan 19 = 11 Tobi, Wed Jan 20 = 12 Tobi).
      expect(
        [
          DateTime(2027, 1, 17),
          DateTime(2027, 1, 18),
          DateTime(2027, 1, 19),
          DateTime(2027, 1, 20),
          DateTime(2027, 1, 21),
        ].map(localLiturgicalSeasonKey).toList(),
        [null, SeasonKeys.epiphany, SeasonKeys.epiphany, SeasonKeys.epiphany, null],
      );

      // 2026 (3-day Paramoun Fri Jan 16..Sun Jan 18 = 8..10 Tobi, feast Jan 19 = 11 Tobi, Jan 20 = 12 Tobi).
      expect(
        [
          DateTime(2026, 1, 15),
          DateTime(2026, 1, 16),
          DateTime(2026, 1, 17),
          DateTime(2026, 1, 18),
          DateTime(2026, 1, 19),
          DateTime(2026, 1, 20),
          DateTime(2026, 1, 21),
        ].map(localLiturgicalSeasonKey).toList(),
        [
          null,
          SeasonKeys.epiphany,
          SeasonKeys.epiphany,
          SeasonKeys.epiphany,
          SeasonKeys.epiphany,
          SeasonKeys.epiphany,
          null,
        ],
      );

      // Post-leap 2028 (10..12 Tobi = Jan 19..21).
      expect(
        [
          DateTime(2028, 1, 18),
          DateTime(2028, 1, 19),
          DateTime(2028, 1, 20),
          DateTime(2028, 1, 21),
          DateTime(2028, 1, 22),
        ].map(localLiturgicalSeasonKey).toList(),
        [null, SeasonKeys.epiphany, SeasonKeys.epiphany, SeasonKeys.epiphany, null],
      );
    });

    test('detects Nayrouz (1–17 Tout) and excludes 5 Nasie and 18 Tout', () {
      // 1743 AM: 1 Tout = Sep 11, 2026; 17 Tout = Sep 27, 2026.
      expect(
        [
          DateTime(2026, 9, 10),
          DateTime(2026, 9, 11),
          DateTime(2026, 9, 27),
          DateTime(2026, 9, 28),
        ].map(localLiturgicalSeasonKey).toList(),
        [null, SeasonKeys.nayrouz, SeasonKeys.nayrouz, null],
      );
    });

    test("detects Jonah's Fast and Passover (-69..-66 before Orthodox Easter)", () {
      // 2027 Orthodox Easter = May 2 -> -69..-66 = Mon Feb 22..Thu Feb 25.
      expect(
        [
          DateTime(2027, 2, 21),
          DateTime(2027, 2, 22),
          DateTime(2027, 2, 23),
          DateTime(2027, 2, 24),
          DateTime(2027, 2, 25),
          DateTime(2027, 2, 26),
        ].map(localLiturgicalSeasonKey).toList(),
        [null, SeasonKeys.jonahFast, SeasonKeys.jonahFast, SeasonKeys.jonahFast, SeasonKeys.jonahFast, null],
      );
    });

    test('detects pre-Kiahk Nativity Fast (16–30 Hatour) and transitions to Kiahk on 1 Kiahk', () {
      // 1743 AM: 15 Hatour = Nov 24, 2026; 16 Hatour = Nov 25; 30 Hatour = Dec 9; 1 Kiahk = Dec 10.
      expect(
        [
          DateTime(2026, 11, 24),
          DateTime(2026, 11, 25),
          DateTime(2026, 12, 9),
          DateTime(2026, 12, 10),
        ].map(localLiturgicalSeasonKey).toList(),
        [null, SeasonKeys.fast, SeasonKeys.fast, SeasonKeys.kiahk],
      );
    });
  });

  group('churchCalendarLine & /readings grounding', () {
    test('churchCalendarLine includes Active fast on fast days and omits on plain days', () {
      final lentLine = churchCalendarLine(FeatureSettings.defaults, DateTime.utc(2027, 3, 15, 10));
      expect(lentLine, contains('Active fast: Great Lent and Holy Week (الصوم الكبير وأسبوع الآلام)'));

      final plainLine = churchCalendarLine(FeatureSettings.defaults, DateTime.utc(2026, 10, 8, 10));
      expect(plainLine, isNot(contains('Active fast:')));
    });

    test('buildAssistantInstruction grounds /readings page and Katameros/Synaxarium topic', () {
      final prompt = buildAssistantInstruction(AssistantPromptData(
        settings: const ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'العصافرة', addressEn: 'Asafra'),
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: DateTime.utc(2027, 3, 15, 10),
      ));
      expect(prompt, contains('Daily Bible readings (Katameros) and Synaxarium (page /readings)'));
      expect(prompt, contains('direct visitors to /readings/2027-03-15 for today'));
      expect(prompt, contains('never /reading'));
    });
  });

  group('AssistantPage eager Synaxarium, clock alignment & history invalidation', () {
    testWidgets('cold mount on /ask awaits synaxariumProvider, aligns clock, and resets history on alert change',
        (tester) async {
      final usage = MemoryUsageStore();
      final model = _RecordingModel();
      final alertsCtrl = StreamController<List<Alert>>.broadcast();
      addTearDown(alertsCtrl.close);
      final synaxCompleter = Completer<SynaxariumData>();
      final clock = DateTime.utc(2027, 3, 15, 10, 0);

      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(_DynamicAlertsRepo(SeedData(const {}), alertsCtrl.stream)),
          assistantVisibleProvider.overrideWithValue(true),
          firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
          assistantModelProvider.overrideWithValue(model),
          assistantUsageStoreProvider.overrideWith((ref) async => usage),
          nowProvider.overrideWith((ref) => Stream.value(clock)),
          synaxariumProvider.overrideWith((ref) => synaxCompleter.future),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: AssistantPage()),
        ),
      ));
      alertsCtrl.add(const []);
      await tester.pump();

      await tester.enterText(find.byKey(const Key('askInput')), 'What is today feast?');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();

      // Complete synaxariumProvider while Send is awaiting content.
      synaxCompleter.complete(const SynaxariumData(
        days: {
          '2027-03-15': SynaxariumDay(
            coptic: '6/7/1743',
            feastAr: 'تذكار القديسين',
            feastEn: 'Commemoration of the Saints',
          ),
        },
      ));
      await tester.pumpAndSettle();

      final first = model.calls.single;
      expect(
        (
          first.instruction.contains('Commemoration of the Saints'),
          first.instruction.contains('Active fast: Great Lent and Holy Week'),
          first.prompt.startsWith('[Current Cairo time: 2027-03-15 12:00 (Monday)]'),
          first.history,
        ),
        (true, true, true, 0),
      );

      // Same grounding -> conversation history carries forward.
      await tester.enterText(find.byKey(const Key('askInput')), 'Follow up?');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(model.calls, hasLength(2));
      expect(model.calls[1].history, 2);

      // Alert change mutates built instruction -> historyKey changes -> history resets to 0.
      alertsCtrl.add([
        const Alert(
          id: 'a1',
          active: true,
          titleAr: 'تنبيه جديد',
          titleEn: 'New Parish Alert',
          bodyAr: 'تغيير الموعد',
          bodyEn: 'Schedule updated',
        ),
      ]);
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('askInput')), 'Any alert?');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(model.calls, hasLength(3));
      expect(model.calls[2].instruction, contains('New Parish Alert'));
      expect(model.calls[2].history, 0);
    });
  });
}
