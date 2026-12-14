import 'dart:async';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/coptic_feasts.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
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
  Stream<AssistantSettings> assistantSettings() => Stream.value(AssistantSettings.defaults);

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

    test('Nativity Fast covers Hatour 16..Jan 6 (non-leap and leap-eve)', () {
      final actual = [
        DateTime(2026, 11, 24),
        DateTime(2026, 11, 25),
        DateTime(2027, 1, 6),
        DateTime(2027, 1, 7),
      ].map((d) => copticFastOn(d)?.en).toList();
      expect(actual, [null, 'Nativity Fast', 'Nativity Fast', null]);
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
      // Holy Fifty Days (2027 Easter May 2: May 5 Wed, May 7 Fri), Nativity (Jan 7, 2026 Wed), Theophany (Jan 19, 2022 Wed).
      final excluded = [
        DateTime(2027, 5, 5),
        DateTime(2027, 5, 7),
        DateTime(2026, 1, 7),
        DateTime(2022, 1, 19),
      ].map(copticFastOn).toList();
      expect(excluded, everyElement(isNull));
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
      expect(prompt, contains('direct visitors to /readings (or /readings/YYYY-MM-DD for a specific date)'));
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
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(model.calls, hasLength(3));
      expect(model.calls[2].instruction, contains('New Parish Alert'));
      expect(model.calls[2].history, 0);
    });
  });
}
