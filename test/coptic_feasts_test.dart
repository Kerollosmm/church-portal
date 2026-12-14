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
      expect(copticFastOn(DateTime(2027, 3, 7)), isNull);
      expect(copticFastOn(DateTime(2027, 3, 8))?.en, 'Great Lent and Holy Week');
      expect(copticFastOn(DateTime(2027, 4, 24))?.en, 'Great Lent and Holy Week');
      expect(copticFastOn(DateTime(2027, 4, 25))?.en, 'Great Lent and Holy Week');
      expect(copticFastOn(DateTime(2027, 5, 1))?.en, 'Great Lent and Holy Week');
      expect(copticFastOn(DateTime(2027, 5, 2)), isNull);
    });

    test("Apostles' Fast covers +50..Abib 4 and does not leak into autumn", () {
      // 2027 Easter = May 2 -> Pentecost (+49) = Jun 20, Apostles' Fast starts Jun 21, ends Jul 11 (Abib 4).
      expect(copticFastOn(DateTime(2027, 6, 20)), isNull);
      expect(copticFastOn(DateTime(2027, 6, 21))?.en, "Apostles' Fast");
      expect(copticFastOn(DateTime(2027, 7, 11))?.en, "Apostles' Fast");
      expect(copticFastOn(DateTime(2027, 7, 12)), isNull); // Feast of the Apostles (Abib 5)
      // Autumn non-Wed/Fri day after Nayrouz must not match Apostles' Fast.
      expect(copticFastOn(DateTime(2027, 9, 16)), isNull);
    });

    test('Virgin Mary Fast covers Mesra 1..15 (Aug 7..21)', () {
      // 2026-08-06 is Thursday (non-fast day before Mesra 1).
      expect(copticFastOn(DateTime(2026, 8, 6)), isNull);
      expect(copticFastOn(DateTime(2026, 8, 7))?.en, 'Fast of the Virgin Mary');
      expect(copticFastOn(DateTime(2026, 8, 21))?.en, 'Fast of the Virgin Mary');
      expect(copticFastOn(DateTime(2026, 8, 22)), isNull);
    });

    test('Nativity Fast covers Hatour 16..Jan 6 (non-leap and leap-eve)', () {
      expect(copticFastOn(DateTime(2026, 11, 24)), isNull);
      expect(copticFastOn(DateTime(2026, 11, 25))?.en, 'Nativity Fast');
      expect(copticFastOn(DateTime(2027, 1, 6))?.en, 'Nativity Fast');
      expect(copticFastOn(DateTime(2027, 1, 7)), isNull);
    });
  });

  group('copticFastOn — weekly Wednesday/Friday fasts & exclusions', () {
    test('normal Wednesday and Friday return weekly fast; Thursday returns null', () {
      expect(copticFastOn(DateTime(2026, 10, 7))?.en, 'Wednesday/Friday weekly fast');
      expect(copticFastOn(DateTime(2026, 10, 8)), isNull);
      expect(copticFastOn(DateTime(2026, 10, 9))?.en, 'Wednesday/Friday weekly fast');
    });

    test('excludes Wednesday/Friday during Holy Fifty Days, Nativity, and Theophany', () {
      // Holy Fifty Days (2027 Easter May 2): May 5 is Wed, May 7 is Fri.
      expect(copticFastOn(DateTime(2027, 5, 5)), isNull);
      expect(copticFastOn(DateTime(2027, 5, 7)), isNull);
      // Nativity Jan 7, 2026 is Wednesday.
      expect(copticFastOn(DateTime(2026, 1, 7)), isNull);
      // Theophany Jan 19, 2022 is Wednesday (11 Toba 1738).
      expect(copticFastOn(DateTime(2022, 1, 19)), isNull);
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

      expect(model.calls, hasLength(1));
      expect(model.calls.first.instruction, contains('Commemoration of the Saints'));
      expect(model.calls.first.instruction, contains('Active fast: Great Lent and Holy Week'));
      expect(model.calls.first.prompt, startsWith('[Current Cairo time: 2027-03-15 12:00 (Monday)]'));
      expect(model.calls.first.history, 0);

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
